import Foundation
import Testing
@testable import DiskSlimCore

/// 临时目录里自动化脚本启动浏览器时留下的配置目录（issue #45）
@Suite struct TempProfilesTests {
    let t = TempDir()
    /// 沙盒主目录下的临时目录（不是真机的）
    var root: URL { TempProfiles.root(home: t.url) }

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
        #expect(TempProfiles.root(home: t.url).path.hasSuffix("/tmp"))
        #expect(TempProfiles.root(home: t.url) != TempProfiles.systemRoot())
        let real = FileManager.default.homeDirectoryForCurrentUser
        #expect(TempProfiles.root(home: real) == TempProfiles.systemRoot())
        #expect(TempProfiles.systemRoot().path.hasPrefix("/private/var/folders/"), "按真实路径，不带 /var 这层链接")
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
        let real = TempProfiles.systemRoot().appendingPathComponent("cdp-zzzzzz")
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
