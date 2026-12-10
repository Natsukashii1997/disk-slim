import Foundation
import Testing
@testable import DiskSlimCore

/// 第二轮独立审查（issue #31）：「直接删、不进废纸篓」的三种，和上一轮返修的复核。断言写的是「应该怎样」。
/// 只用临时目录、临时状态库和假的 Codex 删除命令，不碰真实主目录。
@Suite(.serialized) struct IrreplaceableAdversarialTests {
    let t = TempDir()
    let big = 6 * 1_048_576
    let today = Date()
    let gb: Int64 = 1_073_741_824
    var work: URL { t.url.appendingPathComponent("work") }
    var dbPath: String { t.url.appendingPathComponent(".codex/state_5.sqlite").path }

    func ago(_ days: Double) -> Date { today.addingTimeInterval(-days * 86_400) }
    func uuid(_ n: Int) -> String { String(format: "01b00000-0000-7000-8000-%012d", n) }
    func spawned(by n: Int = 1) -> String { "{\"subagent\":{\"thread_spawn\":{\"parent_thread_id\":\"\(uuid(n))\",\"depth\":1}}}" }
    func name(_ n: Int) -> String { ".codex/sessions/2026/08/26/rollout-2026-08-26T10-00-00-\(uuid(n)).jsonl" }
    func abs(_ rel: String) -> String { t.url.appendingPathComponent(rel).path }

    func sql(_ s: String) { #expect(ProcessRunner().run(["/usr/bin/sqlite3", dbPath, s], cwd: nil).status == 0) }

    func db(_ rows: [(n: Int, source: String, days: Double)], edges: [(Int, Int)] = []) {
        t.dir(".codex")
        sql("create table threads(id text primary key, rollout_path text not null, updated_at integer not null, source text not null);"
            + "create table thread_spawn_edges(parent_thread_id text not null, child_thread_id text primary key, status text not null);")
        // 主会话总要在库里：找不到上级的不列
        for r in rows + (rows.contains { $0.n == 1 } ? [] : [(n: 1, source: "vscode", days: 60)]) { sql("insert into threads values('\(uuid(r.n))','\(abs(name(r.n)))',\(Int(ago(r.days).timeIntervalSince1970)),'\(r.source)')") }
        for (p, c) in edges { sql("insert into thread_spawn_edges values('\(uuid(p))','\(uuid(c))','open')") }
    }

    final class Runner: CommandRunner {
        var deletes: [String] = []
        var onDelete: (String) -> Int32 = { _ in 0 }
        var lsof: (Int32, String) = (0, "n/usr/bin/login\n")
        func run(_ a: [String], cwd: URL?) -> (status: Int32, output: String) {
            if a.first == "/usr/bin/sqlite3" { return ProcessRunner().run(a, cwd: cwd) }
            if a.starts(with: CodexSubtasks.command) { deletes.append(a[3]); return (onDelete(a[3]), "") }
            if a.first == "/usr/sbin/lsof" { return lsof }
            return (0, "/x\n")
        }
    }

    func subtasks(_ run: Runner = Runner()) -> [Finding] { CodexSubtasks.scan(home: t.url, runner: run, now: today, minBytes: 0) }
    func scan(_ run: CommandRunner) -> Scan { Scan(home: t.url, workRoot: work, meta: FakeMetadata(), runner: run, memory: { nil }) }
    func quiet(lsof: (Int32, String) = (0, "n/usr/bin/login\n")) -> FakeRunner {
        let r = FakeRunner()
        r.on(0, "login\n") { a, _ in a.first == "ps" }
        r.on(lsof.0, lsof.1) { a, _ in a.first == "/usr/sbin/lsof" }
        return r
    }
    func mode(_ p: String) -> mode_t { var s = stat(); return lstat(p, &s) == 0 ? s.st_mode & 0o777 : 0 }

    // MARK: Codex 子任务：哪些编号会交出去

    /// 一百份要删五六分钟，只在开头查一次：这期间被重新打开的照样会被删
    @Test func 删到一半_后面那份又被用了_不该再交出去() throws {
        db([(2, spawned(), 60), (3, spawned(), 60)])
        t.file(name(2), bytes: big * 2, modified: ago(60)) // 大的先删
        t.file(name(3), bytes: big, modified: ago(60))
        let run = Runner()
        run.onDelete = { id in
            try? FileManager.default.removeItem(atPath: self.abs(self.name(id == self.uuid(2) ? 2 : 3)))
            if id == self.uuid(2) { // 第一份刚删完，用户回到了第二份
                self.sql("update threads set updated_at=\(Int(self.today.timeIntervalSince1970)) where id='\(self.uuid(3))'")
                try? FileManager.default.setAttributes([.modificationDate: self.today], ofItemAtPath: self.abs(self.name(3)))
            }
            return 0
        }
        _ = scan(run).cleaner(userConfirmed: true).clean(subtasks(run))
        #expect(run.deletes == [uuid(2)], "交出去的：\(run.deletes)")
    }

    /// 记录被重新打开后解压成 .jsonl、旧的 .zst 还没删：新文件是今天的，不能拿旧的 .zst 充数
    @Test func 压缩前的文件今天刚动过_不能因为旁边有旧压缩包就算没动过() {
        db([(2, spawned(), 60)])
        t.file(name(2), bytes: big, modified: today)
        t.file(name(2) + ".zst", bytes: big, modified: ago(60))
        #expect(subtasks().isEmpty)
    }

    /// 上下级有两处记录：边表和下级自己的 source。边表没补全时（换新库、回填中）只看边表会漏
    @Test func 边表里没记_但下级自己写着上级是谁_也算有下级() {
        db([(2, spawned(), 60), (3, spawned(by: 2), 5)])
        t.file(name(2), bytes: big, modified: ago(60))
        t.file(name(3), bytes: big, modified: ago(5))
        #expect(subtasks().isEmpty)
    }

    @Test func 有程序正打开着的记录_复核要拦() throws {
        db([(2, spawned(), 60)])
        let p = t.file(name(2), bytes: big, modified: ago(60)).path
        let f = try #require(subtasks().first)
        let run = Runner()
        run.lsof = (0, "n\(p)\n")
        #expect(scan(run).recheck(f) != nil)
    }

    @Test func 混进一个主会话_整批都不交出去() throws {
        db([(1, "vscode", 60), (2, spawned(), 60)])
        for n in 1...2 { t.file(name(n), bytes: big, modified: ago(60)) }
        let ok = try #require(subtasks().first)
        let mixed = Finding(area: .hidden, category: ok.category, title: "", detail: "", paths: ok.paths + [abs(name(1))], bytes: 1, risk: .confirm,
                            suggested: false, cleanup: ok.cleanup)
        let run = Runner()
        #expect(scan(run).cleaner(userConfirmed: true).clean([mixed]).items.first?.outcome == .skipped && run.deletes.isEmpty)
    }

    /// 真的开一个不退出的 sqlite3：WAL 里刚提交、没落回主库的要看得到；整库锁住时什么都不列
    @Test func 状态库正被写_WAL里的看得到_锁住就不列() throws {
        db([(2, spawned(), 60), (3, spawned(), 60)])
        for n in 2...3 { t.file(name(n), bytes: big, modified: ago(60)) }
        sql("pragma journal_mode=wal")
        func hold(_ s: String) throws -> (Process, Pipe) {
            let p = Process(), input = Pipe(), out = Pipe()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
            p.arguments = [dbPath]
            p.standardInput = input
            p.standardOutput = out
            try p.run()
            input.fileHandleForWriting.write(Data((s + "\nselect 'ready';\n").utf8))
            _ = out.fileHandleForReading.availableData
            return (p, input)
        }
        let (writer, w) = try hold("pragma wal_autocheckpoint=0; insert into thread_spawn_edges values('\(uuid(2))','\(uuid(9))','open');")
        #expect(subtasks().first?.paths == [abs(name(3))], "WAL 里说 2 有下级了")
        try w.fileHandleForWriting.close()
        writer.waitUntilExit()
        sql("pragma journal_mode=delete")
        let (locker, l) = try hold("begin exclusive;")
        #expect(subtasks().isEmpty)
        try l.fileHandleForWriting.close()
        locker.waitUntilExit()
    }

    // MARK: Codex 子任务：删到一半

    /// 命令超时或报错，但文件其实已经没了：删不回来的东西，要照实说删了
    @Test func 命令报错但文件已经没了_要算删了() {
        db([(2, spawned(), 60)])
        t.file(name(2), bytes: big, modified: ago(60))
        let run = Runner()
        run.onDelete = { _ in try? FileManager.default.removeItem(atPath: self.abs(self.name(2))); return 124 }
        let b = scan(run).cleaner(userConfirmed: true).clean(subtasks(run))
        #expect(b.freedBytes >= Int64(big), "\(b.items.map(\.message))")
    }

    /// 不能撤销的删除要留得下痕迹：删到第二份时崩了，操作记录里得看得出删过什么
    @Test func 一批没删完就断了_操作记录里看得出在删什么() {
        db([(2, spawned(), 60), (3, spawned(), 60)])
        for n in 2...3 { t.file(name(n), bytes: big, modified: ago(60)) }
        let run = Runner()
        var seen: [String] = []
        let log = OperationLog.standard(home: t.url)
        run.onDelete = { id in
            if run.deletes.count == 2 { seen = log.load(readOnly: true).last?.items.flatMap(\.paths) ?? [] }
            try? FileManager.default.removeItem(atPath: self.abs(self.name(id == self.uuid(2) ? 2 : 3)))
            return 0
        }
        _ = scan(run).cleaner(userConfirmed: true).clean(subtasks(run))
        #expect(!seen.isEmpty, "第二份开始删时，记录里还什么都没有")
    }

    // MARK: 归档和旧安装包直接删

    @Test func 加写权限只动要删的这棵树_链接指向的和上一层都不变() {
        t.file("Archive/repos/待删/旧/release/a", bytes: 100)
        t.file("outside/ro/keep.txt")
        let outside = abs("outside/ro"), release = abs("Archive/repos/待删/旧/release")
        try! FileManager.default.createSymbolicLink(atPath: release + "/link", withDestinationPath: outside)
        chmod(outside, 0o555); chmod(release, 0o555); chmod(abs("Archive/repos/待删/旧"), 0o555); chmod(abs("Archive/repos/待删"), 0o750)
        let found = LeftoverScanner(home: t.url, now: today, minBytes: 0).scan()
        let b = scan(quiet()).cleaner(sandbox: true, userConfirmed: true).clean(found)
        #expect(b.items.first?.outcome == .done, "\(b.items.map(\.message))")
        #expect(mode(outside) == 0o555 && mode(abs("Archive/repos/待删")) == 0o750 && FileManager.default.fileExists(atPath: outside + "/keep.txt"))
        #expect(!FileManager.default.fileExists(atPath: abs("Archive/repos/待删/旧")))
        chmod(outside, 0o755)
    }

    /// 挪进暂存目录后崩了：下次补删用的是普通删除，遇到只读目录一直删不掉，空间也回不来
    @Test func 暂存里剩下的只读目录_下次真能补删() {
        let left = "Library/Application Support/disk-slim/deleting/\(UUID().uuidString)"
        t.file(left + "/release/a", bytes: 100)
        chmod(abs(left + "/release"), 0o555)
        scan(quiet()).cleaner(sandbox: true).clearStaging(now: today.addingTimeInterval(7200))
        #expect(!FileManager.default.fileExists(atPath: abs(left)))
        chmod(abs(left + "/release"), 0o755)
    }

    /// 有文件被系统锁定（uchg）删不掉：已经删了一半，至少要说清剩下的在哪
    @Test func 锁定的文件删不掉_说得清剩下的在哪() {
        let f = t.file("Archive/repos/待删/旧/sub/locked", bytes: 100)
        t.file("Archive/repos/待删/旧/a", bytes: 100)
        chflags(f.path, UInt32(UF_IMMUTABLE))
        let b = scan(quiet()).cleaner(sandbox: true, userConfirmed: true).clean(LeftoverScanner(home: t.url, now: today, minBytes: 0).scan())
        let staging = abs("Library/Application Support/disk-slim/deleting")
        #expect(b.items.first?.outcome == .failed && b.items.first?.message.contains("deleting") == true, "\(b.items.map(\.message))")
        let left = FileManager.default.enumerator(atPath: staging)?.compactMap { $0 as? String }.filter { $0.hasSuffix("locked") } ?? []
        #expect(left.count == 1 && !FileManager.default.fileExists(atPath: abs("Archive/repos/待删/旧")))
        for l in left { chflags(staging + "/" + l, 0) }
    }

    /// `~/Archive/repos` 是装着所有归档仓库的总目录：它的 README 里提到到期日，不能整个拿去删
    @Test func 归档总目录的README写了到期日_不能把没说要删的仓库一起删() {
        t.file("Archive/repos/要留的仓库/a.txt", bytes: 100)
        try! "规矩：每个归档写一行，例如 到期可删：2026-10-25\n".write(toFile: abs("Archive/repos/README.md"), atomically: true, encoding: .utf8)
        let found = LeftoverScanner(home: t.url, now: today, minBytes: 0).scan()
        #expect(!found.contains { $0.paths.contains { $0.hasSuffix("/Archive/repos") } }, "\(found.map(\.title))")
    }

    @Test func 延期写法不规范_认不出就别删() {
        for text in ["到期可删：2026-10-25\n延期，到期可删：2099-1-1\n", "~~到期可删：2026-10-25~~ 延到 2099-01-01\n", "不要删。原来写的「到期可删：2026-10-25」作废\n"] {
            let d = t.dir("Archive/\(UUID().uuidString)")
            try! text.write(to: d.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
            #expect((LeftoverScanner.dueDate(d) ?? .distantFuture) > today, "\(text)")
        }
    }

    @discardableResult
    func app(_ path: String, _ days: Double) -> String {
        t.file("Library/Application Support/\(path)/Contents/MacOS/App", bytes: 1000, modified: ago(days))
        return t.url.appendingPathComponent("Library/Application Support/\(path)").standardizedFileURL.path
    }
    func day(_ d: Double) -> String { BeijingTime.dayKey(ago(d)) }

    /// 上一轮的同名用例改成了没有日期的目录，现在什么都不会列，验不到「分开数」；这里用带日期的补上
    @Test func 两个项目同名包_目录带日期_各留三份() {
        for i in 1...3 { app("a/evidence/\(day(Double(i)))-x/fake.app", Double(i)); app("b/evidence/\(day(Double(i + 10)))-x/fake.app", Double(i + 10)) }
        #expect(LeftoverScanner(home: t.url, now: today, minBytes: 0).scan().isEmpty)
        app("b/evidence/\(day(30))-x/fake.app", 30)
        #expect(LeftoverScanner(home: t.url, now: today, minBytes: 0).scan().flatMap(\.paths).count == 1)
    }

    /// 今天做回退验证，用 cp -R 拷了三份老版本进今天的目录：两个日期都是今天，昨天真正的新版仍被挤掉，而且现在删了找不回
    @Test func 老版本拷进今天的证据目录_不该把昨天的新版挤掉() {
        let real = app("p/evidence/\(day(1))-install/P-aaaaaa9.app", 1)
        for i in 1...3 { app("p/evidence/\(day(0))-rollback/P-aaaaaa\(i).app", 0) }
        #expect(!LeftoverScanner(home: t.url, now: today, minBytes: 0).scan().flatMap(\.paths).contains(real))
    }

    /// 「留着」按整组路径记：多一份新包，这组的路径就变了，留着的又被默认勾上，而且是删了找不回的
    @Test func 说过留着的旧安装包_多一份新的以后还得留着() throws {
        for i in 1...5 { app("p/evidence/\(day(Double(i)))-x/P-aaaaaa\(i).app", Double(i)) }
        let first = try #require(LeftoverScanner(home: t.url, now: today, minBytes: 0).scan().first)
        var d = Decisions()
        d.keep(WeeklyCard(id: first.id, tag: "", title: "", why: "", findings: [first]), now: today)
        #expect(applyDecisions([first], d).first?.suggested == false)
        app("p/evidence/\(day(0))-x/P-aaaaaa0.app", 0)
        let second = applyDecisions(LeftoverScanner(home: t.url, now: today, minBytes: 0).scan(), d)
        #expect(second.allSatisfy { f in !f.suggested || Set(f.paths).isDisjoint(with: first.paths) }, "说过留着的 \(first.paths.count) 份又默认勾上了")
    }

    @Test func 三种删了找不回的_自动清理一个都不挑() {
        for i in 1...5 { app("p/evidence/\(day(Double(i)))-x/P-aaaaaa\(i).app", Double(i)) }
        t.file("Archive/repos/待删/旧/a", bytes: 100)
        db([(2, spawned(), 60)])
        t.file(name(2), bytes: big, modified: ago(60))
        let all = LeftoverScanner(home: t.url, now: today, minBytes: 0).scan() + subtasks()
        #expect(all.count == 3 && all.allSatisfy(\.irreplaceable) && Alerts.autoCleanPicks(all).isEmpty)
    }

    // MARK: 上一轮返修的复核

    /// 「查不到谁在用」只补了编译产物那一半：worktree 的 target 这条路，lsof 退出码 1、什么都没输出时仍当没人用
    @Test func worktree的target_lsof什么都没输出_也当查不到() {
        let wt = "work/p/.claude/worktrees/a"
        t.file(wt + "/Cargo.toml")
        t.file(wt + "/target/debug/app", bytes: 4096, modified: ago(10))
        for d in ["/target/debug", "/target"] { t.setModified(t.url.appendingPathComponent(wt + d), ago(10)) }
        func run(_ lsof: (Int32, String)) -> FakeRunner {
            let r = healthyRunner()
            r.replies.insert((match: { a, _ in a.first == "/usr/sbin/lsof" }, status: lsof.0, output: lsof.1), at: 0)
            return r
        }
        let found = WorktreeScanner(workRoot: work, now: today, runner: run((0, "n/usr/bin/login\n"))).scan()
        #expect(found.first?.cleanup == .remove)
        let b = scan(run((1, ""))).cleaner(sandbox: true, userConfirmed: true).clean(found)
        #expect(b.items.first?.outcome == .skipped, "\(b.items.map(\.message))")
        #expect(FileManager.default.fileExists(atPath: abs(wt + "/target/debug/app")))
    }

    @Test func 查不到worktree锁没锁_不该当成没锁() {
        let wt = "work/p/.claude/worktrees/a"
        t.file(wt + "/Package.swift")
        t.file(wt + "/.build/debug/app", bytes: 4096, modified: ago(10))
        t.file(wt + "/.build/CACHEDIR.TAG", modified: ago(10))
        for d in ["/.build/debug", "/.build"] { t.setModified(t.url.appendingPathComponent(wt + d), ago(10)) }
        let r = quiet()
        r.on(0, "") { a, _ in a.contains("check-ignore") }
        r.on(124, "") { a, _ in a.contains("worktree") }
        #expect(Alerts.autoCleanPicks(BuildScanner(home: t.url, workRoot: work, now: today, runner: r, minBytes: 0).scan()).isEmpty)
    }

    /// 没权限的地方 `fileExists` 也说不存在：不能当成「已经删掉了」从盘点里扣
    @Test func 读不了的目录_不该当成已经清掉() throws {
        let h = t.url.standardizedFileURL.path
        t.dir("Library/Secret/data")
        try InventoryLog.standard(home: t.url).record(Inventory(at: today, freeBytes: 0, sizes: [h: 60 * gb, h + "/Library": 50 * gb, h + "/Library/Secret": 45 * gb, h + "/Library/Secret/data": 44 * gb]))
        chmod(abs("Library/Secret"), 0)
        let bulk = scan(quiet()).run().findings.filter { $0.kind == .bulk }
        chmod(abs("Library/Secret"), 0o755)
        // data 44 + Library 其余 5 + 主目录其余 10；Secret 其余的 1 GB 不到单列的门槛
        #expect(bulk.map(\.bytes) == [44 * gb, 10 * gb, 5 * gb], "\(bulk.map { "\($0.title) \(formatBytes($0.bytes))" })")
    }

    @Test func 清单里的编译产物涨了_同一件事只提醒一次() {
        let h = t.url.standardizedFileURL.path, target = h + "/work/p/target"
        func inv(_ x: Int64, _ at: Date) -> Inventory { Inventory(at: at, freeBytes: 0, sizes: [h: (20 + x) * gb, h + "/work": (10 + x) * gb, h + "/work/p": (5 + x) * gb, target: x * gb]) }
        func sample(_ x: Int64, _ at: Date) -> UsageSample { UsageSample(at: at, totalBytes: 460 * gb, freeBytes: (200 - x) * gb, parts: ["p · 编译产物": x * gb], version: Usage.version) }
        let grown = InventoryRules.growth(inv(2, ago(1)), inv(15, today), home: t.url, minBytes: Alerts.growthBytes)
        let sent = Alerts.due(now: today, free: 185 * gb, samples: [sample(2, ago(1)), sample(15, today)], cards: nil, state: AlertState(), grown: grown)
        #expect(sent.count == 1, "\(sent.map(\.title))")
    }

    // MARK: 读命令输出改成单开线程

    @Test func 命令留下后台子进程占着输出_到点也会返回() {
        let start = Date()
        let r = execute(URL(fileURLWithPath: "/bin/sh"), ["-c", "/bin/sleep 8 & echo hi"], env: [:], timeout: 1)
        #expect(r.status == 124 && Date().timeIntervalSince(start) < 6)
        let many = execute(URL(fileURLWithPath: "/bin/sh"), ["-c", "/usr/bin/yes 个人 | /usr/bin/head -c 8000000"], env: [:], timeout: 60)
        #expect(many.status == 0 && many.output.utf8.count >= 7_999_000)
    }
}
