import Foundation
import Testing
@testable import DiskSlimCore

/// 全量覆盖这一批（issue #31）的独立对抗审查留下的用例，断言写的是「应该怎样」。
/// 只用临时目录，不碰真实主目录。
@Suite(.serialized) struct FullCoverageAdversarialTests {
    let t = TempDir()
    let gb: Int64 = 1_073_741_824
    var work: URL { t.url.appendingPathComponent("work") }

    func runner(lsof: (Int32, String) = (0, "n/usr/bin/login\n"), ps: (Int32, String) = (0, "login\n"), ignored: Int32 = 0) -> FakeRunner {
        let run = FakeRunner()
        run.on(ignored, "") { a, _ in a.contains("check-ignore") }
        run.on(ps.0, ps.1) { a, _ in a.first == "ps" }
        run.on(lsof.0, lsof.1) { a, _ in a.first == "/usr/sbin/lsof" }
        return run
    }

    @discardableResult
    func build(_ base: String, _ dir: String = ".build", at: Date = daysAgo(10)) -> URL {
        t.file("\(base)/\(dir == "target" ? "Cargo.toml" : "Package.swift")")
        t.file("\(base)/\(dir)/debug/app", bytes: 4096, modified: at)
        t.file("\(base)/\(dir)/CACHEDIR.TAG", modified: at)
        t.setModified(t.url.appendingPathComponent("\(base)/\(dir)/debug"), at)
        t.setModified(t.url.appendingPathComponent("\(base)/\(dir)"), at)
        return t.url.appendingPathComponent("\(base)/\(dir)")
    }

    func scanBuilds(_ run: CommandRunner) -> [Finding] {
        BuildScanner(home: t.url, workRoot: work, now: Date(), runner: run, minBytes: 0).scan()
    }

    func fullScan(_ run: CommandRunner) -> Scan { Scan(home: t.url, workRoot: work, meta: FakeMetadata(), runner: run, memory: { nil }) }

    func inv(_ sizes: [String: Int64], at: Date, free: Int64 = 0, limited: Bool = false) -> Inventory {
        Inventory(at: at, freeBytes: free, sizes: sizes, limited: limited)
    }

    // MARK: 编译产物：查不到就当在用

    @Test func lsof超时或失败_不能当成没有程序从里面运行() {
        build("work/p")
        for status: Int32 in [124, 127] {
            let f = scanBuilds(runner(lsof: (status, ""))).first
            #expect(f?.cleanup == Cleanup.none && f?.suggested == false, "lsof 退出码 \(status)：\(f?.detail ?? "")")
        }
    }

    /// 扫描时正常，执行时 lsof 超时：走真实的「安全核对 → 复核 → 删除」整条链
    @Test func 执行时lsof超时_不该真的删掉() {
        let dir = build("work/p")
        let found = scanBuilds(runner())
        let batch = fullScan(runner(lsof: (124, ""))).cleaner(sandbox: true).clean(found)
        #expect(batch.items.first?.outcome == .skipped, "\(batch.items.map(\.message))")
        #expect(FileManager.default.fileExists(atPath: dir.path), "查不到谁在用，却删掉了")
    }

    /// 复核用的 lsof 结果原来缓存 60 秒：这一分钟里从 .build 里跑起来的程序认不出来
    @Test func 复核刚查过_随后从里面跑起来的程序也要认得出() {
        let dir = build("work/p")
        let f = scanBuilds(runner())[0]
        let later = Date().addingTimeInterval(500_000) // 和别的用例的缓存时间错开
        for (p, at) in [("\(dir.path)/debug/app", daysAgo(10)), ("\(dir.path)/debug", daysAgo(10)), (dir.path, daysAgo(10))] { t.setModified(URL(fileURLWithPath: p), at) }
        _ = fullScan(runner()).recheck(f, now: later)
        let r = fullScan(runner(lsof: (0, "n\(dir.path)/debug/app\n"), ps: (0, "./.build/debug/app\n"))).recheck(f, now: later.addingTimeInterval(30))
        #expect(r != nil, "30 秒前查过一次就不再查，正在运行的程序目录会被删")
    }

    /// git 退出码 128 不只是「不在仓库里」：worktree 指针断了、配置坏了也是 128
    @Test func git仓库坏了_查不了就不能当成没跟踪() {
        build("work/p")
        t.file("work/p/.git")
        try! "gitdir: /nonexistent/x\n".write(to: work.appendingPathComponent("p/.git"), atomically: true, encoding: .utf8)
        struct RealGit: CommandRunner {
            let fake: FakeRunner
            func run(_ a: [String], cwd: URL?) -> (status: Int32, output: String) { a.first == "git" ? ProcessRunner().run(a, cwd: cwd) : fake.run(a, cwd: cwd) }
        }
        let f = scanBuilds(RealGit(fake: runner())).first
        #expect(f?.cleanup == Cleanup.none, "\(f?.detail ?? "")")
    }

    @Test func 被锁住的worktree_swift产物和target一样不该自动清() {
        build("work/p/.claude/worktrees/a")
        let run = FakeRunner()
        run.on(0, "worktree \(work.path)/p/.claude/worktrees/a\nlocked 正在用\n") { a, _ in a.contains("list") && a.contains("--porcelain") }
        run.replies += runner().replies
        #expect(Alerts.autoCleanPicks(scanBuilds(run)).isEmpty)
    }

    // MARK: 守住的（应该一直绿）

    @Test func 扫描后换成符号链接_大小写不同_路径带换行_都不会删错() {
        let dir = build("work/p")
        let found = scanBuilds(runner())
        let real = build("elsewhere/q")
        try! FileManager.default.removeItem(at: dir)
        try! FileManager.default.createSymbolicLink(at: dir, withDestinationURL: real)
        let batch = fullScan(runner()).cleaner(sandbox: true).clean(found)
        #expect(batch.items.first?.outcome == .failed)
        #expect(FileManager.default.fileExists(atPath: real.appendingPathComponent("debug/app").path))

        let guardian = SafetyGuard(home: t.url, workRoot: work)
        build("work/r", "target")
        let upper = Finding(area: .hidden, category: "x", title: "", detail: "", paths: [work.path + "/r/Target"], bytes: 1, risk: .safe, suggested: true, cleanup: .remove)
        #expect(guardian.refusal(for: upper) != nil)

        let odd = build("work/项 目\nx", "target")
        let f = scanBuilds(runner()).filter { $0.paths[0].hasSuffix("/work/项 目\nx/target") } // 列目录给出的是 /private/var，不比整条路径
        #expect(f.count == 1, "\(scanBuilds(runner()).map(\.paths))")
        let b2 = fullScan(runner()).cleaner(sandbox: true).clean(f)
        #expect(b2.items.first?.outcome == .done && !FileManager.default.fileExists(atPath: odd.path))
        #expect(FileManager.default.fileExists(atPath: work.appendingPathComponent("项 目\nx/Cargo.toml").path))
    }

    @Test func 里面有git跟踪的文件_真实git认得出来() {
        let dir = build("work/p", "target")
        let p = work.appendingPathComponent("p")
        try! "target/\n".write(to: p.appendingPathComponent(".gitignore"), atomically: true, encoding: .utf8)
        let git = ProcessRunner()
        _ = git.run(["git", "-C", p.path, "init", "-q"], cwd: nil)
        #expect(git.run(["git", "-C", p.path, "check-ignore", "-q", "target/"], cwd: nil).status == 0)
        _ = git.run(["git", "-C", p.path, "add", "-f", dir.path + "/debug/app"], cwd: nil)
        #expect(git.run(["git", "-C", p.path, "check-ignore", "-q", "target/"], cwd: nil).status == 1)
    }

    // MARK: 旧日志：报的数和真删的对得上

    @Test func 报的旧日志大小_等于清理命令真会删的() {
        let logs = t.dir("Library/Caches/claude-cli-nodejs")
        t.file("Library/Caches/claude-cli-nodejs/p/7天半.jsonl", bytes: 200_000, modified: Date().addingTimeInterval(-7.5 * 86_400))
        t.file("Library/Caches/claude-cli-nodejs/p/9天.jsonl", bytes: 50_000, modified: Date().addingTimeInterval(-9 * 86_400))
        t.file("Library/Caches/claude-cli-nodejs/p/新.jsonl", bytes: 50_000)
        let promised = allocatedSize(logs, olderThan: Date().addingTimeInterval(-Double(KnownPlaces.logDays) * 86_400))
        let before = allocatedSize(logs)
        let r = execute(URL(fileURLWithPath: KnownPlaces.pruneClaudeLogs[0]), Array(KnownPlaces.pruneClaudeLogs.dropFirst()), env: ["HOME": t.url.path], timeout: 20)
        #expect(r.status == 0)
        #expect(FileManager.default.fileExists(atPath: logs.path + "/p/新.jsonl"))
        #expect(before - allocatedSize(logs) == promised, "说能清 \(promised)，实际清了 \(before - allocatedSize(logs))")
    }

    @Test func 清理命令的位置中间是符号链接_也要拒绝() {
        let outside = t.dir("outside/claude-cli-nodejs")
        t.dir("Library")
        try! FileManager.default.createSymbolicLink(at: t.url.appendingPathComponent("Library/Caches"), withDestinationURL: outside.deletingLastPathComponent())
        let place = KnownPlaces.all.first { $0.title == "Claude 插件日志" }!
        let f = Finding(area: .hidden, category: place.category, title: place.title, detail: "", paths: [t.url.path + "/Library/Caches/claude-cli-nodejs"],
                        bytes: 1, risk: .safe, suggested: true, cleanup: place.cleanup)
        #expect(SafetyGuard(home: t.url, workRoot: work).refusal(for: f) != nil)
    }

    // MARK: 盘点

    /// 刚清掉 22 GB，盘点还是清之前的：不该又冒出来说「清单外还有 22 GB」
    @Test func 盘点之后已经清掉的目录_不再列成清单外的大目录() throws {
        let h = t.url.standardizedFileURL.path
        t.dir("work/p")
        try InventoryLog.standard(home: t.url).record(inv([h: 40 * gb, h + "/work": 30 * gb, h + "/work/p": 25 * gb, h + "/work/p/target": 22 * gb], at: Date()))
        let bulk = fullScan(runner()).run().findings.filter { $0.kind == .bulk }
        #expect(!bulk.contains { $0.paths == [h + "/work/p/target"] }, "\(bulk.map { "\($0.title) \(formatBytes($0.bytes))" })")
    }

    /// 没权限的盘点不盖完整的那份：那就不能还算「旧了要重盘」，否则应用盘完 → 扫描 → 又盘，停不下来
    @Test func 没权限时盘过一次_不该马上又要重盘() throws {
        let log = InventoryLog(url: t.url.appendingPathComponent("inventory.json"))
        let today = Date()
        try log.record(inv(["/u": gb], at: today.addingTimeInterval(-86_400), free: 100 * gb))
        let after = try log.record(inv(["/u": gb], at: today, free: 100 * gb, limited: true))
        #expect(!InventoryRules.isStale(after.latest, attemptedAt: after.attemptedAt, free: 100 * gb, now: today.addingTimeInterval(90)))
    }

    /// Store.grownOutside 的同一条链：growth → display → Alerts.due
    @Test func 废纸篓和清单里已有的_不该报成清单外涨了() {
        let h = t.url.standardizedFileURL.path
        let old = inv([h: 50 * gb, h + "/.Trash": gb, h + "/Downloads": gb, h + "/.codex": 5 * gb, h + "/.codex/sessions": 4 * gb], at: now.addingTimeInterval(-86_400))
        let new = inv([h: 95 * gb, h + "/.Trash": 13 * gb, h + "/Downloads": 16 * gb, h + "/.codex": 20 * gb, h + "/.codex/sessions": 19 * gb], at: now)
        let grown = InventoryRules.growth(old, new, home: t.url, minBytes: Alerts.growthBytes)
        let sent = Alerts.due(now: now, free: 200 * gb, samples: [], cards: nil, state: AlertState(), grown: grown)
        #expect(sent.isEmpty, "\(sent.map { $0.title + "：" + $0.body })")
    }

    /// 昨天的记录是旧版本写的，没有交换文件、项目产物这两类：今天第一次认出来不是「一天涨的」
    @Test func 升级当天_新认出来的类别不报一天涨了() {
        let total = 460 * gb
        let y = UsageSample(at: now.addingTimeInterval(-86_400), totalBytes: total, freeBytes: 20 * gb, parts: [Usage.downloads: gb])
        let d = UsageSample(at: now, totalBytes: total, freeBytes: 20 * gb, parts: [Usage.downloads: gb, "内存借走的硬盘": 26 * gb, "postpane · 编译产物": 22 * gb], version: Usage.version)
        var s = AlertState()
        s.settings.lowSpace = false
        let sent = Alerts.due(now: now, free: 20 * gb, samples: [y, d], cards: nil, state: s)
        #expect(sent.isEmpty, "可用空间一点没变，却报：\(sent.map(\.title))")
        // 同一个版本写的：新冒出来的大目录照报
        let y2 = UsageSample(at: y.at, totalBytes: total, freeBytes: y.freeBytes, parts: y.parts, version: Usage.version)
        #expect(Alerts.due(now: now, free: 200 * gb, samples: [y2, d], cards: nil, state: s).count == 2)
    }

    /// 早一版写的 inventory.json 没有 limited：少一个键不该整份作废（L-08）
    @Test func 旧格式的盘点记录还读得出来() throws {
        let url = t.url.appendingPathComponent("inventory.json")
        try #"{"latest":{"at":"2026-12-10T10:10:43Z","freeBytes":1,"sizes":{"/u":5}}}"#.write(to: url, atomically: true, encoding: .utf8)
        #expect(InventoryLog(url: url).load().latest?.sizes == ["/u": 5])
    }

    @Test func 目录名里有换行_不会盖掉同名前缀的真目录() {
        let out = "5242880\t/u/a\n1048576\t/u/a\nb\n9000000\t/u\n"
        #expect(InventoryRules.parse(out)["/u/a"] == 5 * gb)
    }

    @Test func 盘点并发写不丢不坏() {
        let log = InventoryLog(url: t.url.appendingPathComponent("inventory.json"))
        try! log.record(inv(["/u": 1], at: daysAgo(1)))
        DispatchQueue.concurrentPerform(iterations: 24) { i in _ = try? log.record(inv(["/u": Int64(i)], at: now.addingTimeInterval(Double(i)))) }
        #expect(log.load().previous?.sizes == ["/u": 1] && log.load().latest != nil)
    }

    // MARK: 留底的旧安装包、归档

    func app(_ path: String, at: Date) -> URL {
        t.file("Library/Application Support/\(path)/Contents/MacOS/App", bytes: 1000, modified: at)
        return t.url.appendingPathComponent("Library/Application Support/\(path)").standardizedFileURL
    }

    /// `cp -R` 不留原时间：旧版本拷一份，主程序时间就成了今天，真正的新版反而被挑去清
    @Test func 旧版本重新拷贝过_不该把真正的新版挤掉() {
        let real = app("p/evidence/new/P-aaaaaa4.app", at: daysAgo(1))
        for i in 1...3 { _ = app("p/evidence/old\(i)/P-aaaaaa\(i).app", at: daysAgo(0.1 * Double(i))) } // 30 天前打的包，今天 cp -R
        let found = LeftoverScanner(home: t.url, now: now, minBytes: 0).scan()
        #expect(!found.flatMap(\.paths).contains(real.path), "目录名没日期、认不准先后的不列")
        // 目录名带日期的：按日期认得出旧的
        let dated = app("q/evidence/2026-11-04-install/Q-aaaaaa4.app", at: daysAgo(1))
        let olds = (1...3).map { app("q/evidence/2026-10-0\($0)-install/Q-aaaaaa\($0).app", at: daysAgo(0.1 * Double($0))) }
        let again = LeftoverScanner(home: t.url, now: now, minBytes: 0).scan().flatMap(\.paths)
        #expect(again == [olds[0].path] && !again.contains(dated.path))
    }

    @Test func 两个项目各自的同名包_各留三份() {
        for i in 1...3 { _ = app("a/evidence/\(i)/fake.app", at: daysAgo(Double(i))) }
        for i in 1...3 { _ = app("b/evidence/\(i)/fake.app", at: daysAgo(Double(i + 10))) }
        #expect(LeftoverScanner(home: t.url, now: now, minBytes: 0).scan().isEmpty)
    }

    /// 正从证据目录里跑着的旧版本不移走；查不到有没有人在用也不移
    @Test func 正在跑的旧安装包不移走() {
        let copies = (1...4).map { app("p/evidence/2026-10-0\($0)-x/P-aaaaaa\($0).app", at: daysAgo(40 - Double($0))) }
        let f = LeftoverScanner(home: t.url, now: Date(), minBytes: 0).scan()
        #expect(f.flatMap(\.paths) == [copies[0].path])
        #expect(fullScan(runner(lsof: (0, "n\(copies[0].path)/Contents/MacOS/App\n"))).recheck(f[0]) != nil)
        #expect(fullScan(runner(lsof: (124, ""))).recheck(f[0]) != nil)
        #expect(fullScan(runner()).recheck(f[0]) == nil)
    }

    /// `swift build` 刚启动的零点几秒：命令行里没有路径，也还没写文件
    @Test func 刚启动的swift编译也认得出() {
        build("work/p")
        let starting = runner(lsof: (0, "n\(work.path)/p\n"), ps: (0, "swift-build -c debug\n"))
        #expect(scanBuilds(starting).first?.detail.contains("正在编译") == true)
        let elsewhere = runner(lsof: (0, "n/somewhere/else\n"), ps: (0, "swift-build -c debug\n"))
        #expect(scanBuilds(elsewhere).first?.suggested == true, "别的项目在编译不影响这个")
    }

    @Test func 删掉的目录从每一层上级里扣一次() {
        let i = inv(["/u": 50, "/u/a": 30, "/u/a/b": 20, "/u/a/b/c": 15, "/u/z": 5], at: now)
        #expect(i.removing(["/u/a/b", "/u/a/b/c"]).sizes == ["/u": 30, "/u/a": 10, "/u/z": 5])
        #expect(i.removing([String]()).sizes == i.sizes)
    }

    @Test func README里改过日期_按最晚的算() {
        let d = t.dir("Archive/x")
        try! "到期可删：2026-10-25（作废，见下）\n改为 到期可删：2099-01-01\n".write(to: d.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        #expect((LeftoverScanner.dueDate(d) ?? .distantFuture) > now)
    }
}
