import Foundation
import Testing
@testable import DiskSlimCore

/// 临时目录里自动化脚本启动浏览器时留下的配置目录（issue #45）
@Suite struct TempProfilesTests {
    let t = TempDir()
    /// 沙盒主目录下的临时目录（不是真机的）
    var root: URL { TempProfiles.root(home: t.url)! }

    /// 造一个 Chromium 配置目录：`Local State`、`Default/Cookies`，所有层的修改时间都设成 `days` 天前
    @discardableResult
    func profile(_ name: String, days: Double, bytes: Int = 4096, under base: String = "tmp") -> URL {
        let d = "\(base)/\(name)"
        let files = [t.file(d + "/Local State", bytes: 64), t.file(d + "/Default/Cookies", bytes: bytes)]
        for u in files + [t.url.appendingPathComponent(d + "/Default"), t.url.appendingPathComponent(d)] {
            t.setModified(u, daysAgo(days))
        }
        return URL(fileURLWithPath: realpath(t.url.appendingPathComponent(d).path, nil).map { p in defer { free(p) }; return String(cString: p) }!)
    }

    /// 在配置目录里放 Chrome 的 `SingletonLock`，再把目录的修改时间改回 `days` 天前（放链接会把它刷成现在）
    func lock(_ dir: URL, pid: Int32, days: Double) {
        let link = dir.appendingPathComponent("SingletonLock").path
        try! FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: "mac.local-\(pid)")
        // 链接自己的时间也改回去（真机上它是浏览器启动那一刻建的）
        let sec = Int(daysAgo(days).timeIntervalSince1970)
        var times = [timeval(tv_sec: sec, tv_usec: 0), timeval(tv_sec: sec, tv_usec: 0)]
        #expect(lutimes(link, &times) == 0)
        t.setModified(dir, daysAgo(days))
    }

    func scan(_ run: FakeRunner = FakeRunner()) -> [Finding] {
        TempProfileScanner(root: root, now: now, runner: run, minBytes: 0).scan()
    }

    @Test func 沙盒不碰真机的临时目录() {
        #expect(root.path.hasSuffix("/tmp"))
        #expect(root != TempProfiles.systemRoot())
        let real = FileManager.default.homeDirectoryForCurrentUser
        #expect(TempProfiles.root(home: real) == TempProfiles.systemRoot())
        #expect(TempProfiles.systemRoot()?.path.hasPrefix("/private/var/folders/") == true, "按真实路径，不带 /var 这层链接")
        // 命令行给了 --home 就是沙盒，哪怕给的正是真主目录（审查 P1-4）
        let explicit = TempProfiles.root(home: real, isolated: true)
        #expect(explicit != nil && explicit != TempProfiles.systemRoot() && explicit!.lastPathComponent == "tmp")
    }

    @Test func 系统临时目录不是该有的样子就不认() {
        #expect(TempProfiles.validSystemRoot("/private/var/folders/19/41dqp8kj55x991m3vjqpxthc0000gn/T"))
        for bad in ["/tmp", "/Users/me/T", "/private/var/folders/19/abc/T/x", "/private/var/folders/19/abc/C", "/var/folders/19/abc/T"] {
            #expect(!TempProfiles.validSystemRoot(bad), "\(bad)")
        }
    }

    @Test func 沙盒的tmp是链接时整类不碰() throws {
        // 审查 P0-1：tmp 指到外面，原来会把外面的当成临时目录
        let outside = profile("cdp-ext001", days: 5, bytes: 51 << 20, under: "outside")
        try FileManager.default.createSymbolicLink(atPath: t.url.appendingPathComponent("tmp").path,
                                                   withDestinationPath: outside.deletingLastPathComponent().path)
        #expect(TempProfiles.root(home: t.url) == nil)
        let report = Scan(home: t.url, workRoot: t.url.appendingPathComponent("work"), meta: FakeMetadata(), runner: healthyRunner(), memory: { nil }).run(now: now)
        #expect(!report.findings.contains { $0.kind == .tempProfile })
        let g = SafetyGuard(home: t.url, workRoot: t.url)
        #expect(g.refusal(for: item([outside.path])) != nil)
        #expect(g.refusal(for: item([t.url.appendingPathComponent("tmp/cdp-ext001").path])) != nil)
    }

    @Test func 三种前缀的旧配置目录合成一项_默认勾选_进自动清理() {
        let a = profile("cdp-AbC123", days: 2)
        let b = profile("puppeteer_dev_chrome_profile-x1Y2z3", days: 3)
        let c = profile("playwright_chromiumdev_profile-Q9w8e7", days: 10)
        let found = scan()
        #expect(found.count == 1)
        let f = found[0]
        #expect(Set(f.paths) == Set([a, b, c].map(\.path)))
        #expect(f.paths == f.paths.sorted())
        #expect(f.category == Category.tempProfile && f.kind == .tempProfile)
        #expect(f.title == "测试浏览器留下的临时配置 · 3 个")
        #expect(f.area == .hidden && f.risk == .safe && f.suggested && f.cleanup == .remove && !f.irreplaceable)
        #expect(f.bytes > 0)
        #expect(Alerts.autoCleanPicks(found).count == 1)
    }

    @Test func 一天内动过的_浏览器开着的_打开着的_都不列() {
        profile("cdp-recent", days: 0.5)
        profile("cdp-byname", days: 5)
        let locked = profile("cdp-locked", days: 5)
        lock(locked, pid: ProcessInfo.processInfo.processIdentifier, days: 5)
        let open = profile("cdp-opened", days: 5)
        let ok = profile("cdp-idle01", days: 5)
        let run = FakeRunner()
        // ps 里是 /var/… 的写法，和 /private/var/… 对不上，按目录名认
        run.on(0, "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome --headless=new --user-data-dir=/var/folders/x/T/cdp-byname\n") { a, _ in a.first == "ps" }
        run.on(0, "n/usr/bin/login\nn\(open.path)/Default/Cookies\n") { a, _ in a.first == "/usr/sbin/lsof" }
        let found = scan(run)
        #expect(found.count == 1)
        #expect(found[0].paths == [ok.path])
    }

    @Test func 浏览器早就退了的锁不算在用() {
        let d = profile("cdp-deadlk", days: 5)
        // 锁的写法是「主机名-进程号」；这个进程号不存在
        lock(d, pid: 999_999, days: 5)
        #expect(scan().first?.paths == [d.path])
    }

    @Test func 查不到进程或打开的文件时一个都不列() {
        profile("cdp-a1b2c3", days: 5)
        let noPs = FakeRunner()
        noPs.on(1, "") { a, _ in a.first == "ps" }
        #expect(scan(noPs).isEmpty)
        let noLsof = FakeRunner()
        noLsof.on(1, "") { a, _ in a.first == "/usr/sbin/lsof" }
        #expect(scan(noLsof).isEmpty)
    }

    @Test func 进程表只有表头_打开的文件没收尾_都算查不到() {
        profile("cdp-hdr001", days: 5)
        let header = FakeRunner()
        header.on(0, "COMMAND\n  \n") { a, _ in a.first == "ps" }
        #expect(scan(header).isEmpty)
        let cut = FakeRunner()
        cut.on(0, "n/usr/bin/login\nn/private/var/fold") { a, _ in a.first == "/usr/sbin/lsof" }
        #expect(scan(cut).isEmpty)
        #expect(!scan().isEmpty, "对照：正常时列得出")
    }

    @Test func 看不懂的锁都算在用() throws {
        let plain = profile("cdp-lkfile", days: 5)
        t.file("tmp/cdp-lkfile/SingletonLock", modified: daysAgo(5))
        t.setModified(plain, daysAgo(5))
        let garbage = profile("cdp-lkjunk", days: 5)
        try FileManager.default.createSymbolicLink(atPath: garbage.appendingPathComponent("SingletonLock").path, withDestinationPath: "host-notapid")
        t.setModified(garbage, daysAgo(5))
        let zero = profile("cdp-lkzero", days: 5)
        lock(zero, pid: 0, days: 5)
        #expect(TempProfiles.lock(plain) == .unknown && TempProfiles.lock(garbage) == .unknown && TempProfiles.lock(zero) == .unknown)
        let ok = profile("cdp-lknone", days: 5)
        #expect(TempProfiles.lock(ok) == .none)
        #expect(scan().first?.paths == [ok.path])
    }

    @Test func 修改时间读不全算在用() {
        let d = profile("cdp-sealed", days: 5)
        let sealed = t.dir("tmp/cdp-sealed/Sealed", modified: daysAgo(5))
        t.setModified(d, daysAgo(5))
        chmod(sealed.path, 0)
        defer { chmod(sealed.path, 0o755) }
        #expect(TempProfiles.lastModified(d) == nil)
        #expect(scan().isEmpty)
    }

    @Test func 名字对但不是配置目录的_链接_不在第一层的_都不认() {
        t.file("tmp/cdp-notprof/readme.txt", bytes: 4096, modified: daysAgo(5))
        t.setModified(t.url.appendingPathComponent("tmp/cdp-notprof"), daysAgo(5))
        let elsewhere = profile("cdp-target", days: 5, under: "elsewhere")
        try! FileManager.default.createSymbolicLink(atPath: t.url.appendingPathComponent("tmp/cdp-linked").path, withDestinationPath: elsewhere.path)
        profile("cdp-nested", days: 5, under: "tmp/sub")
        profile("chrome-profile-abc", days: 5)
        profile("cdp-", days: 5)
        profile("cdp-a b", days: 5)
        #expect(scan().isEmpty)
    }

    @Test func 太小的不列() {
        profile("cdp-tiny01", days: 5, bytes: 10)
        #expect(TempProfileScanner(root: root, now: now, runner: FakeRunner(), minBytes: 50 * 1_048_576).scan().isEmpty)
    }

    // MARK: 删除前的安全检查

    func item(_ paths: [String]) -> Finding {
        Finding(area: .hidden, category: Category.tempProfile, title: "x", detail: "", paths: paths, bytes: 1,
                risk: .safe, suggested: true, cleanup: .remove)
    }

    @Test func 安全检查只放行临时目录第一层的配置目录() {
        let g = SafetyGuard(home: t.url, workRoot: t.url.appendingPathComponent("work"))
        let ok = profile("cdp-good01", days: 5)
        #expect(g.refusal(for: item([ok.path])) == nil)
        let nested = profile("cdp-nest01", days: 5, under: "tmp/sub")
        let outside = profile("cdp-out001", days: 5, under: "Library")
        t.file("tmp/cdp-plain1/x.txt")
        let elsewhere = profile("cdp-tgt001", days: 5, under: "elsewhere")
        let link = root.appendingPathComponent("cdp-link01")
        try! FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: elsewhere.path)
        let wrongName = profile("chrome-x12345", days: 5)
        for bad in [nested.path, outside.path, root.appendingPathComponent("cdp-plain1").path, link.path, wrongName.path,
                    root.path, root.appendingPathComponent("cdp-good01/../cdp-good01").path] {
            #expect(g.refusal(for: item([bad])) != nil, "\(bad)")
        }
        #expect(g.refusal(for: item([ok.path, nested.path])) != nil, "一条不对整项拒绝")
    }

    @Test func 安全检查不认真机的临时目录_除非主目录是真的() {
        let g = SafetyGuard(home: t.url, workRoot: t.url)
        let real = TempProfiles.systemRoot()!.appendingPathComponent("cdp-zzzzzz")
        #expect(g.refusal(for: item([real.path])) != nil)
    }

    // MARK: 从扫描到清理

    @Test func 沙盒扫描再清理_只删可以删的() {
        // 整次扫描只列 50 MB 以上的
        let a = profile("cdp-old001", days: 3, bytes: 26 << 20), b = profile("cdp-old002", days: 4, bytes: 26 << 20)
        let keep = profile("cdp-new001", days: 0.2)
        let run = healthyRunner()
        let scan = Scan(home: t.url, workRoot: t.url.appendingPathComponent("work"), meta: FakeMetadata(), runner: run, memory: { nil })
        let found = scan.run(now: now).findings.filter { $0.kind == .tempProfile }
        #expect(found.count == 1 && Set(found[0].paths) == [a.path, b.path])
        let batch = scan.cleaner(sandbox: true).clean(found)
        #expect(batch.items.first?.outcome == .done, "\(batch.items.first?.message ?? "")")
        #expect(!FileManager.default.fileExists(atPath: a.path) && !FileManager.default.fileExists(atPath: b.path))
        #expect(FileManager.default.fileExists(atPath: keep.path))
    }

    // MARK: 清理器：检查和删除之间情况变了

    func cleaner(_ run: CommandRunner, recheck: @escaping (Finding) -> String? = { _ in nil }) -> Cleaner {
        Cleaner(safety: SafetyGuard(home: t.url, workRoot: t.url.appendingPathComponent("work")), runner: run,
                log: .standard(home: t.url), recheck: recheck)
    }

    @Test func 复核之后目录被换成别的_不删() throws {
        // 审查 P0-2：复核过了，删之前被换成一个普通目录
        let a = profile("cdp-swap01", days: 5)
        let aside = t.url.appendingPathComponent("aside")
        let swap: (Finding) -> String? = { _ in
            try! FileManager.default.moveItem(at: a, to: aside)
            self.t.file("tmp/cdp-swap01/precious.txt", bytes: 100)
            return nil
        }
        let batch = cleaner(FakeRunner(), recheck: swap).clean([item([a.path])])
        #expect(batch.items.first?.outcome == .skipped)
        #expect(FileManager.default.fileExists(atPath: a.appendingPathComponent("precious.txt").path))
        #expect(FileManager.default.fileExists(atPath: aside.appendingPathComponent("Local State").path))
    }

    @Test func 挪走后发现有程序打开着里面的文件_放回原处() throws {
        // 审查 P1-1：用真的 ps、lsof，真的打开一个文件
        let suffix = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(10))
        let a = profile("cdp-o" + suffix, days: 5), b = profile("cdp-f" + suffix, days: 5)
        let handle = try #require(FileHandle(forReadingAtPath: a.appendingPathComponent("Default/Cookies").path))
        defer { try? handle.close() }
        let batch = cleaner(ProcessRunner()).clean([item([a.path, b.path])])
        let r = try #require(batch.items.first)
        #expect(r.outcome == .done, "\(r.message)")
        #expect(r.message.contains("1 个还在用"), "\(r.message)")
        #expect(FileManager.default.fileExists(atPath: a.appendingPathComponent("Local State").path), "打开着的放回原处")
        #expect(!FileManager.default.fileExists(atPath: b.path))
    }

    @Test func 挪走后浏览器又起来了_放回原处() throws {
        let a = profile("cdp-late01", days: 5)
        let run = FakeRunner()
        var calls = 0
        let late = ScriptedRunner { args in
            guard args.first == "ps" else { return run.run(args, cwd: nil) }
            calls += 1
            return calls == 1 ? (0, "login\n") : (0, "Google Chrome --user-data-dir=/var/folders/x/T/cdp-late01\n")
        }
        let batch = cleaner(late).clean([item([a.path])])
        #expect(batch.items.first?.outcome == .skipped, "\(batch.items.first?.message ?? "")")
        #expect(FileManager.default.fileExists(atPath: a.appendingPathComponent("Local State").path))
    }

    @Test func 清单外的临时目录扣掉已经列出的_不重复算() throws {
        // 盘点里记的是 /private/var/folders；路径规范化会把存在的 /private/var/… 改成 /var/…，扣不掉就算了两遍（G-38）
        let gb: Int64 = 1 << 30
        let a = profile("cdp-dup001", days: 3, bytes: 51 << 20)
        #expect(a.path.hasPrefix("/private/var/folders/"))
        try InventoryLog.standard(home: t.url).record(Inventory(at: Date(), freeBytes: 0, sizes: ["/private/var/folders": 3 * gb]))
        let report = Scan(home: t.url, workRoot: t.url.appendingPathComponent("work"), meta: FakeMetadata(), runner: healthyRunner(), memory: { nil }).run(now: now)
        let listed = try #require(report.findings.first { $0.kind == .tempProfile })
        let bulk = try #require(report.findings.first { $0.kind == .bulk && $0.paths == ["/private/var/folders"] })
        #expect(bulk.bytes == 3 * gb - listed.bytes)
    }

    @Test func 扫描之后浏览器又用上了_这次不删() {
        let a = profile("cdp-again1", days: 3, bytes: 51 << 20)
        let run = healthyRunner()
        let scan = Scan(home: t.url, workRoot: t.url.appendingPathComponent("work"), meta: FakeMetadata(), runner: run, memory: { nil })
        let found = scan.run(now: now).findings.filter { $0.kind == .tempProfile }
        #expect(found.count == 1)
        // 扫描后又有浏览器拿它起来了：新进程的命令行带着这个名字
        run.replies.insert(((({ a, _ in a.first == "ps" }), 0, "Google Chrome --user-data-dir=/var/folders/x/T/cdp-again1\n")), at: 0)
        let batch = scan.cleaner(sandbox: true).clean(found)
        #expect(batch.items.first?.outcome == .skipped)
        #expect(FileManager.default.fileExists(atPath: a.path))
    }

    @Test func 扫描之后又写过_这次不删() {
        let a = profile("cdp-touch1", days: 3, bytes: 51 << 20)
        let run = healthyRunner()
        let scan = Scan(home: t.url, workRoot: t.url.appendingPathComponent("work"), meta: FakeMetadata(), runner: run, memory: { nil })
        let found = scan.run(now: now).findings.filter { $0.kind == .tempProfile }
        #expect(found.count == 1)
        // 复核按真实时间判「一天内动过」：改成现在就是刚动过
        t.setModified(a.appendingPathComponent("Default/Cookies"), Date())
        let batch = scan.cleaner(sandbox: true).clean(found)
        #expect(batch.items.first?.outcome == .skipped)
        #expect(FileManager.default.fileExists(atPath: a.path))
    }
}

/// 每次调用都现算回复（同一条命令前后两次给不同结果）
final class ScriptedRunner: CommandRunner {
    let reply: ([String]) -> (status: Int32, output: String)
    init(_ reply: @escaping ([String]) -> (status: Int32, output: String)) { self.reply = reply }
    func run(_ args: [String], cwd: URL?) -> (status: Int32, output: String) { reply(args) }
}
