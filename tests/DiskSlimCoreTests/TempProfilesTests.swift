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

    @Test func 三种前缀的旧配置目录合成一项_默认勾选_进自动清理() throws {
        let a = profile("cdp-AbC123", days: 2)
        let b = profile("puppeteer_dev_chrome_profile-x1Y2z3", days: 3)
        let c = profile("playwright_chromiumdev_profile-Q9w8e7", days: 10)
        let found = scan()
        #expect(found.count == 1)
        let f = try #require(found.first)
        #expect(Set(f.paths) == Set([a, b, c].map(\.path)))
        #expect(f.paths == f.paths.sorted())
        #expect(f.category == Category.tempProfile && f.kind == .tempProfile)
        #expect(f.title == "测试浏览器留下的临时配置 · 3 个")
        #expect(f.area == .hidden && f.risk == .safe && f.suggested && f.cleanup == .remove && !f.irreplaceable)
        #expect(f.bytes > 0)
        #expect(Alerts.autoCleanPicks(found).count == 1)
    }

    @Test func 一天内动过的_浏览器开着的_打开着的_都不列() throws {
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
        #expect(try #require(found.first).paths == [ok.path])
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
        // 第 2 轮审查 P2-1：进程表最后一行没收尾（被截断）也算查不到
        let psCut = FakeRunner()
        psCut.on(0, "COMMAND\nlogin\nchrom") { a, _ in a.first == "ps" }
        #expect(scan(psCut).isEmpty)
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
        // 第 2 轮审查 P1-3：主机名空的、带路径的、进程号不是纯数字的，都看不懂
        for (i, dest) in ["-999999", "/not-a-host-999999", "host-+999999", "host- 999999", "host-99999999999"].enumerated() {
            let d = profile("cdp-lkbad\(i)", days: 5)
            try FileManager.default.createSymbolicLink(atPath: d.appendingPathComponent("SingletonLock").path, withDestinationPath: dest)
            #expect(TempProfiles.lock(d) == .unknown, "\(dest)")
            try FileManager.default.removeItem(at: d)
        }
        let good = profile("cdp-lkgood", days: 5)
        try FileManager.default.createSymbolicLink(atPath: good.appendingPathComponent("SingletonLock").path, withDestinationPath: "mac.local-999999")
        #expect(TempProfiles.lock(good) == .pid(999_999))
        try FileManager.default.removeItem(at: good)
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
        #expect(found.count == 1 && Set(found.first?.paths ?? []) == [a.path, b.path])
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

    /// 清理一批，第 3 次查进程表（全部挪进暂存目录之后、删之前那次）时先跑 hook；hook 返回的是这次进程表的内容
    func cleanWithFinalHook(_ items: [Finding], _ hook: @escaping (_ c: Cleaner, _ stage: URL) -> String) -> Batch {
        var calls = 0
        var c: Cleaner!
        let run = ScriptedRunner { args in
            guard args.first == "ps" else { return FakeRunner().run(args, cwd: nil) }
            calls += 1
            return (0, calls == 3 ? hook(c, c.tempStaging(self.root)) : "COMMAND\nlogin\n")
        }
        c = cleaner(run)
        return c.clean(items)
    }

    /// 暂存目录里正在核对的那几个
    func checking(_ stage: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(atPath: stage.path)) ?? [])
            .filter { $0.hasPrefix(TempProfiles.checkingPrefix) }.map { stage.appendingPathComponent($0) }
    }

    /// 暂存目录里恰好一个正在核对的；不是一个就记一条失败（暂存命名或暂存步骤回归），不让测试崩掉
    func onlyChecking(_ stage: URL) -> URL? {
        let list = checking(stage)
        if list.count != 1 { Issue.record("暂存目录里应恰好有一个核对中的，实际 \(list.count) 个"); return nil }
        return list[0]
    }

    /// 像另一个清理那样拿着暂存目录的锁；返回的句柄关掉就放开
    func holdLock(_ stage: URL) throws -> Int32 {
        try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: true)
        let fd = open(stage.appendingPathComponent(TempProfiles.lockName).path, O_CREAT | O_RDWR, 0o600)
        #expect(fd >= 0 && flock(fd, LOCK_EX | LOCK_NB) == 0)
        return fd
    }

    @Test func 挪走后浏览器又起来了_放回原处() throws {
        // 第 2 轮审查 P2-2：要真走到「挪走之后」那一步——原处已经空了、暂存目录里有它
        let a = profile("cdp-late01", days: 5)
        var sawStaged = false
        let batch = cleanWithFinalHook([item([a.path])]) { _, stage in
            sawStaged = !FileManager.default.fileExists(atPath: a.path) && self.checking(stage).count == 1
            return "COMMAND\nGoogle Chrome --user-data-dir=/var/folders/x/T/cdp-late01\n"
        }
        #expect(sawStaged, "第 3 次查进程表时已经挪进暂存目录")
        #expect(batch.items.first?.outcome == .skipped, "\(batch.items.first?.message ?? "")")
        #expect(FileManager.default.fileExists(atPath: a.appendingPathComponent("Local State").path))
    }

    @Test func 暂存之后被换成普通目录_不删() throws {
        // 第 2 轮审查 P0-1：挪进暂存目录、核对过之后，暂存的那个被换成了别的目录
        let a = profile("cdp-stsw01", days: 5)
        let aside = t.url.appendingPathComponent("aside")
        let batch = cleanWithFinalHook([item([a.path])]) { _, stage in
            guard let staged = self.onlyChecking(stage) else { return "COMMAND\nlogin\n" }
            try! FileManager.default.moveItem(at: staged, to: aside)
            try! FileManager.default.createDirectory(at: staged, withIntermediateDirectories: false)
            FileManager.default.createFile(atPath: staged.appendingPathComponent("precious.txt").path, contents: Data("x".utf8))
            return "COMMAND\nlogin\n"
        }
        let r = try #require(batch.items.first)
        #expect(r.outcome != .done, "\(r.message)")
        #expect(r.freedBytes == 0)
        let stage = cleaner(FakeRunner()).tempStaging(root)
        #expect(checking(stage).contains { FileManager.default.fileExists(atPath: $0.appendingPathComponent("precious.txt").path) },
                "换进来的普通目录没删、也没被挪进临时目录")
        #expect(FileManager.default.fileExists(atPath: aside.appendingPathComponent("Local State").path))
    }

    @Test func 暂存目录被换成链接_不删链接那头的() throws {
        // 第 2 轮审查 P0-1：暂存目录本身被换成指到别处的链接，别处放着同名的普通目录
        let a = profile("cdp-stln01", days: 5)
        let elsewhere = t.url.appendingPathComponent("elsewhere")
        let batch = cleanWithFinalHook([item([a.path])]) { _, stage in
            guard let name = self.onlyChecking(stage)?.lastPathComponent else { return "COMMAND\nlogin\n" }
            try! FileManager.default.moveItem(at: stage, to: self.t.url.appendingPathComponent("stage-aside"))
            try! FileManager.default.createDirectory(at: elsewhere.appendingPathComponent(name), withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: elsewhere.appendingPathComponent(name + "/precious.txt").path, contents: Data("x".utf8))
            // 链接那头的看着也是好久没动的：只能靠认出暂存目录被换了，才不按那头查的结果删自己那份
            for p in [name + "/precious.txt", name] { self.t.setModified(elsewhere.appendingPathComponent(p), daysAgo(5)) }
            try! FileManager.default.createSymbolicLink(at: stage, withDestinationURL: elsewhere)
            return "COMMAND\nlogin\n"
        }
        #expect(batch.items.first?.outcome != .done, "\(batch.items.first?.message ?? "")")
        let left = try FileManager.default.contentsOfDirectory(atPath: elsewhere.path)
        #expect(left.count == 1 && FileManager.default.fileExists(atPath: elsewhere.appendingPathComponent(left[0] + "/precious.txt").path))
        #expect(FileManager.default.fileExists(atPath: a.appendingPathComponent("Local State").path), "自己那份放回原处")
    }

    @Test func 核对到一半断了_下次补删不碰_放回原处() throws {
        // 第 2 轮审查 P0-2：挪进暂存目录后程序被杀，下次清理的补删不能把没核对完的删掉
        let a = profile("cdp-halt01", days: 5)
        var survived = false
        _ = cleanWithFinalHook([item([a.path])]) { c, stage in
            // 模拟断在这里：两小时后另起一次清理，先跑补删
            let staged = self.checking(stage)
            c.clearStaging(now: Date().addingTimeInterval(7200))
            survived = staged.count == 1 && FileManager.default.fileExists(atPath: staged[0].path)
                || FileManager.default.fileExists(atPath: a.appendingPathComponent("Local State").path)
            // 浏览器又起来了：这次不删，好看清补删有没有动它
            return "COMMAND\nGoogle Chrome --user-data-dir=/x/cdp-halt01\n"
        }
        #expect(survived, "没核对完的不被补删")
        #expect(FileManager.default.fileExists(atPath: a.appendingPathComponent("Default/Cookies").path))
    }

    @Test func 断在暂存目录里的_下次清理放回原处_原处有人占着就留着() throws {
        let a = profile("cdp-left01", days: 5), b = profile("cdp-left02", days: 5)
        let c = cleaner(FakeRunner())
        let stage = c.tempStaging(root)
        try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: true)
        let sa = stage.appendingPathComponent(TempProfiles.stagedName("cdp-left01"))
        let sb = stage.appendingPathComponent(TempProfiles.stagedName("cdp-left02"))
        try FileManager.default.moveItem(at: a, to: sa)
        try FileManager.default.moveItem(at: b, to: sb)
        t.file("tmp/cdp-left02/someone.txt") // 原处又有了同名的
        // 第 3 轮审查 P0-2：另一个清理还在（拿着锁），哪怕放了很久也不动
        let held = try holdLock(stage)
        c.clearStaging(now: Date().addingTimeInterval(7200))
        #expect(FileManager.default.fileExists(atPath: sa.path), "别的清理还在处理，不动")
        close(held)
        c.clearStaging(now: Date())
        #expect(FileManager.default.fileExists(atPath: a.appendingPathComponent("Local State").path), "放回原处")
        #expect(FileManager.default.fileExists(atPath: sb.appendingPathComponent("Local State").path), "原处有人占着：留在暂存目录，不删")
        #expect(FileManager.default.fileExists(atPath: b.appendingPathComponent("someone.txt").path))
    }

    @Test func 暂存目录里不像配置目录的_不放回临时目录() throws {
        // 第 3 轮审查 P1-1：被换成普通目录的，不能凭名字放回去
        profile("cdp-other1", days: 5) // 临时目录得在，恢复才会动手；对照：这个本来就在原处
        let c = cleaner(FakeRunner())
        let stage = c.tempStaging(root)
        let good = stage.appendingPathComponent(TempProfiles.stagedName("cdp-good02"))
        try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: profile("cdp-good02", days: 5), to: good)
        let plain = stage.appendingPathComponent(TempProfiles.stagedName("cdp-forgn1"))
        try FileManager.default.createDirectory(at: plain, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: plain.appendingPathComponent("precious.txt").path, contents: Data("x".utf8))
        c.clearStaging(now: Date())
        #expect(FileManager.default.fileExists(atPath: plain.appendingPathComponent("precious.txt").path))
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("cdp-forgn1").path))
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("cdp-good02/Local State").path), "对照：像配置目录的放回了")
    }

    @Test func 删到一半断了的_不放回也不再自动删() throws {
        // 第 3 轮审查 P1-2：已经开始删的不当成完整配置放回去；第 5 轮：收尾从不删，改成「没删完」留给人看
        let a = profile("cdp-half01", days: 5)
        let c = cleaner(FakeRunner())
        let stage = c.tempStaging(root)
        try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: true)
        let half = stage.appendingPathComponent(TempProfiles.deletingPrefix + "cdp-half01-" + UUID().uuidString)
        try FileManager.default.moveItem(at: a, to: half)
        try FileManager.default.removeItem(at: half.appendingPathComponent("Default"))
        c.clearStaging(now: Date())
        #expect(!FileManager.default.fileExists(atPath: a.path), "不放回临时目录")
        let left = try FileManager.default.contentsOfDirectory(atPath: stage.path).filter { !$0.hasPrefix(".") }
        #expect(left.count == 1 && left.first?.hasPrefix(TempProfiles.unfinishedPrefix) == true, "\(left)")
        #expect(left.contains { FileManager.default.fileExists(atPath: stage.appendingPathComponent($0 + "/Local State").path) }, "没删")
    }

    @Test func 另一个清理拿着锁时_这次不删() throws {
        let a = profile("cdp-lockd1", days: 5)
        let c = cleaner(FakeRunner())
        let held = try holdLock(c.tempStaging(root))
        defer { close(held) }
        let r = try #require(c.clean([item([a.path])]).items.first)
        #expect(r.outcome == .skipped, "\(r.message)")
        #expect(r.message.contains("另一个清理"), "\(r.message)")
        #expect(FileManager.default.fileExists(atPath: a.appendingPathComponent("Local State").path))
    }

    @Test func 删的时候里面的子目录被换成别的_不删换进来的() throws {
        // 第 3 轮审查 P0-1：已经核对、打开了配置目录，读完名字后 Default 被换成一个普通目录
        let a = profile("cdp-subsw1", days: 5)
        let aside = t.url.appendingPathComponent("aside-default")
        var swapped = false
        var c = cleaner(FakeRunner())
        c.beforeRemovingTempItem = { fd, name in
            guard !swapped, name == "Default", let dir = TempProfiles.path(of: fd) else { return }
            swapped = true
            let d = URL(fileURLWithPath: dir).appendingPathComponent("Default")
            try? FileManager.default.moveItem(at: d, to: aside)
            try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: false)
            FileManager.default.createFile(atPath: d.appendingPathComponent("precious.txt").path, contents: Data("x".utf8))
        }
        let r = try #require(c.clean([item([a.path])]).items.first)
        #expect(swapped)
        #expect(r.outcome != .done, "\(r.message)")
        let stage = c.tempStaging(root)
        let left = try FileManager.default.contentsOfDirectory(atPath: stage.path).filter { !$0.hasPrefix(".") }
        #expect(left.contains { FileManager.default.fileExists(atPath: stage.appendingPathComponent($0 + "/Default/precious.txt").path) },
                "换进来的没删：\(left)")
        // 第 4 轮：再收尾两次也不碰
        c.beforeRemovingTempItem = nil
        _ = c.tidyStaging(); _ = c.tidyStaging()
        #expect(left.contains { FileManager.default.fileExists(atPath: stage.appendingPathComponent($0 + "/Default/precious.txt").path) })
    }

    @Test func 上次删到一半的_收尾从不删_改名失败也不删() throws {
        // 第 5 轮审查 P1-1：改成「没删完」失败（暂存目录不可写）时，权限恢复后再收尾也不能接着删
        let a = profile("cdp-rcvfl1", days: 5)
        let c = cleaner(FakeRunner())
        let stage = c.tempStaging(root)
        try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: true)
        close(try holdLock(stage)) // 先把锁文件建好
        let half = stage.appendingPathComponent(TempProfiles.stagedName("cdp-rcvfl1", prefix: TempProfiles.deletingPrefix))
        try FileManager.default.moveItem(at: a, to: half)
        chmod(stage.path, 0o500)
        _ = c.tidyStaging()
        chmod(stage.path, 0o755)
        #expect(FileManager.default.fileExists(atPath: half.appendingPathComponent("Default/Cookies").path), "改名失败：原样留着")
        _ = c.tidyStaging(); _ = c.tidyStaging()
        let left = try FileManager.default.contentsOfDirectory(atPath: stage.path).filter { !$0.hasPrefix(".") }
        #expect(left.count == 1 && left.first?.hasPrefix(TempProfiles.unfinishedPrefix) == true, "\(left)")
        #expect(left.contains { FileManager.default.fileExists(atPath: stage.appendingPathComponent($0 + "/Default/Cookies").path) }, "一直没删")
    }

    @Test func 收尾不跑通用补删_暂存目录上面几层是链接也不动外面() throws {
        // 第 4 轮审查 P0-1：主目录下的 Library 被换成指到外面的链接，外面恰好有补删认得的名字
        t.dir("tmp")
        let outside = t.url.appendingPathComponent("outside/Library")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: t.url.appendingPathComponent("Library"), withDestinationURL: outside)
        let c = cleaner(FakeRunner())
        // 通过链接建，实际落在外面
        let uuidDir = c.staging.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: uuidDir, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: uuidDir.appendingPathComponent("precious.txt").path, contents: Data("x".utf8))
        t.setModified(uuidDir, daysAgo(1))
        let leftover = c.tempStaging(root).appendingPathComponent(TempProfiles.stagedName("cdp-ext002", prefix: TempProfiles.deletingPrefix))
        try FileManager.default.createDirectory(at: leftover, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: leftover.appendingPathComponent("precious.txt").path, contents: Data("x".utf8))
        // 第 5 轮审查 P1-2：外面还有一份坏了的操作记录，收尾不能顺着链接把它改名留底
        let history = c.log.url
        FileManager.default.createFile(atPath: history.path, contents: Data("not json".utf8))
        let note = c.tidyStaging()
        #expect((try? String(contentsOf: history, encoding: .utf8)) == "not json")
        #expect(try FileManager.default.contentsOfDirectory(atPath: history.deletingLastPathComponent().path).filter { $0.hasSuffix(".bak") }.isEmpty)
        #expect(FileManager.default.fileExists(atPath: uuidDir.appendingPathComponent("precious.txt").path), "通用补删不跑")
        #expect(FileManager.default.fileExists(atPath: leftover.appendingPathComponent("precious.txt").path), "暂存目录路径上有链接，不进")
        #expect(note == nil)
    }

    @Test func 收尾动了什么要说() throws {
        let a = profile("cdp-tidy01", days: 5), b = profile("cdp-tidy02", days: 5)
        let c = cleaner(FakeRunner())
        let stage = c.tempStaging(root)
        try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: a, to: stage.appendingPathComponent(TempProfiles.stagedName("cdp-tidy01", prefix: TempProfiles.deletingPrefix)))
        try FileManager.default.moveItem(at: b, to: stage.appendingPathComponent(TempProfiles.stagedName("cdp-tidy02")))
        let note = try #require(c.tidyStaging())
        #expect(note.contains("放回 1 个") && note.contains("1 个上次删到一半"), "\(note)")
        #expect(c.tidyStaging() == nil, "第二次没什么可做")
    }

    @Test func 两个配置目录共用硬链接_释放空间只算一份() throws {
        // 第 4 轮审查 P2-2：先批量量大小，同一批里的硬链接也要去重
        let a = profile("cdp-hard01", days: 5, bytes: 1 << 20), b = profile("cdp-hard02", days: 5, bytes: 4096)
        let shared = a.appendingPathComponent("Default/Shared")
        FileManager.default.createFile(atPath: shared.path, contents: Data(count: 2 << 20))
        try FileManager.default.linkItem(at: shared, to: b.appendingPathComponent("Default/Shared"))
        t.setModified(shared, daysAgo(5)) // 两个名字指向同一个节点，改一次两边都旧
        for d in [a, b] { t.setModified(d.appendingPathComponent("Default"), daysAgo(5)); t.setModified(d, daysAgo(5)) }
        let expected = allocatedSize([a, b])
        let r = try #require(cleaner(FakeRunner()).clean([item([a.path, b.path])]).items.first)
        #expect(r.outcome == .done, "\(r.message)")
        #expect(r.freedBytes == expected, "\(r.freedBytes) vs \(expected)")
    }


    @Test func 挪走后里面又被写过_放回原处() throws {
        // 第 2 轮审查 P1-1：挪走后有程序写了里面的文件、写完关了、退出了，最后一次查时已经看不到它
        let a = profile("cdp-wrcl01", days: 5)
        let batch = cleanWithFinalHook([item([a.path])]) { _, stage in
            guard let staged = self.onlyChecking(stage) else { return "COMMAND\nlogin\n" }
            self.t.setModified(staged.appendingPathComponent("Default/Cookies"), Date())
            return "COMMAND\nlogin\n"
        }
        #expect(batch.items.first?.outcome == .skipped, "\(batch.items.first?.message ?? "")")
        #expect(FileManager.default.fileExists(atPath: a.appendingPathComponent("Local State").path))
    }

    @Test func 放不回原处又一个没删时_不说删了一部分() throws {
        let a = profile("cdp-park01", days: 5)
        let batch = cleanWithFinalHook([item([a.path])]) { _, _ in
            self.t.file("tmp/cdp-park01/someone.txt")
            return "COMMAND\nGoogle Chrome --user-data-dir=/x/cdp-park01\n"
        }
        let r = try #require(batch.items.first)
        #expect(r.outcome == .failed)
        #expect(!r.message.contains("删了"), "\(r.message)")
        #expect(r.message.contains("放不回"), "\(r.message)")
        let stage = cleaner(FakeRunner()).tempStaging(root)
        #expect(checking(stage).count == 1, "留在暂存目录，名字补删不认")
    }

    @Test func 改名不顶掉已经在的目录() throws {
        let from = t.dir("tmp/src01"), to = t.dir("tmp/dst01")
        let fd = open(root.path, O_RDONLY | O_DIRECTORY)
        defer { close(fd) }
        #expect(!TempProfiles.move(fd, "src01", fd, "dst01"), "目标是空目录也不顶掉")
        #expect(FileManager.default.fileExists(atPath: from.path) && FileManager.default.fileExists(atPath: to.path))
        #expect(TempProfiles.move(fd, "src01", fd, "dst02"))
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
