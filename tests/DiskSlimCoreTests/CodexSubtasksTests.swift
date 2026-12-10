import Foundation
import Testing
@testable import DiskSlimCore

/// Codex 子任务记录（2026-12-10 常浩定可以删）：主会话、普通会话、还有下级的、最近动过的，一份都不能碰到
@Suite struct CodexSubtasksTests {
    let t = TempDir()
    let big = 6 * 1_048_576
    let now = Date()

    func uuid(_ n: Int) -> String { String(format: "01a00000-0000-7000-8000-%012d", n) }

    @discardableResult
    func rollout(_ n: Int, dir: String = "sessions/2026/08/26", ext: String = ".jsonl.zst", bytes: Int? = nil, days: Double = 60) -> String {
        let name = "rollout-2026-08-26T10-00-00-\(uuid(n)).jsonl"
        t.file(".codex/\(dir)/\(name)\(ext == ".jsonl" ? "" : ".zst")", bytes: bytes ?? big, modified: now.addingTimeInterval(-days * 86_400))
        return t.url.appendingPathComponent(".codex/\(dir)/\(name)").path // 状态库里记的是压缩前的名字
    }

    /// 真的建一个状态库，用系统的 sqlite3 查
    func db(_ rows: [(n: Int, source: String, path: String, days: Double)], edges: [(Int, Int)] = [], name: String = "state_5.sqlite") {
        t.dir(".codex")
        var sql = "create table threads(id text primary key, rollout_path text not null, updated_at integer not null, source text not null);"
        sql += "create table thread_spawn_edges(parent_thread_id text not null, child_thread_id text primary key, status text not null);"
        for r in rows { sql += "insert into threads values('\(uuid(r.n))','\(r.path)',\(Int(now.timeIntervalSince1970 - r.days * 86_400)),'\(r.source)');" }
        for (p, c) in edges { sql += "insert into thread_spawn_edges values('\(uuid(p))','\(uuid(c))','done');" }
        #expect(ProcessRunner().run(["/usr/bin/sqlite3", t.url.appendingPathComponent(".codex/\(name)").path, sql], cwd: nil).status == 0)
    }

    var spawned: String { "{\"subagent\":{\"thread_spawn\":{\"parent_thread_id\":\"\(uuid(1))\",\"depth\":1}}}" }

    /// sqlite3 用真的，其余（Codex 的删除命令、which）用假的；`deletes` 记下要删谁
    final class Runner: CommandRunner {
        var deletes: [String] = []
        var onDelete: (String) -> Int32 = { _ in 0 }
        func run(_ a: [String], cwd: URL?) -> (status: Int32, output: String) {
            if a.first == "/usr/bin/sqlite3" { return ProcessRunner().run(a, cwd: cwd) }
            if a.starts(with: CodexSubtasks.command) { deletes.append(a[3]); return (onDelete(a[3]), "") }
            if a.first == "/usr/sbin/lsof" { return (0, "n/usr/bin/login\n") }
            return (0, "/x\n")
        }
    }

    func scan(_ run: Runner = Runner()) -> [Finding] { CodexSubtasks.scan(home: t.url, runner: run, now: now, minBytes: 0) }

    func setup() {
        db([
            (1, "vscode", rollout(1, bytes: big * 3), 60), // 主会话
            (2, spawned, rollout(2), 60),
            (3, spawned, rollout(3, dir: "archived_sessions", ext: ".jsonl"), 60),
            (4, spawned, rollout(4), 5), // 状态库说最近动过
            (5, spawned, rollout(5, days: 5), 60), // 文件最近动过
            (6, spawned, rollout(6), 60), // 自己又派了下级
            (7, spawned, rollout(7), 60),
            (8, "{\"subagent\":{\"other\":\"guardian\"}}", rollout(8), 60), // 不是派出来的子任务
            (9, spawned, rollout(9, bytes: 1000), 60), // 太小
            (10, spawned, t.file("elsewhere/rollout-2026-08-26T10-00-00-\(uuid(10)).jsonl", bytes: big, modified: daysAgo(60)).path, 60), // 不在会话目录
            (11, spawned, rollout(12), 60), // 编号和文件对不上
            (13, "exec", rollout(13), 60),
        ], edges: [(1, 2), (6, 7)])
    }

    @Test func 只列没有下级_一个月没动的子任务() throws {
        setup()
        let f = scan()
        let ids = Set(f.flatMap(\.paths).compactMap { CodexSubtasks.id(of: $0, home: t.url) })
        #expect(ids == [uuid(2), uuid(3), uuid(7)])
        let one = try #require(f.first)
        #expect(one.bucket(now: now) == .ask && !one.suggested && one.irreplaceable)
        #expect(Alerts.autoCleanPicks(f).isEmpty)
    }

    @Test func 一份一份交给官方命令_主会话的编号绝不出现() {
        setup()
        let run = Runner()
        run.onDelete = { id in
            for p in FileManager.default.enumerator(atPath: self.t.url.path + "/.codex")!.compactMap({ $0 as? String }) where p.contains(id) {
                try? FileManager.default.removeItem(atPath: self.t.url.path + "/.codex/" + p)
            }
            return 0
        }
        let s = Scan(home: t.url, workRoot: t.url, meta: FakeMetadata(), runner: run)
        #expect(s.cleaner(sandbox: true, userConfirmed: true).clean(scan(run)).items.first?.outcome == .skipped && run.deletes.isEmpty, "沙盒不碰真实的 Codex")
        let batch = s.cleaner(userConfirmed: true).clean(scan(run))
        #expect(batch.items.map(\.message) == ["已删除 3 份子任务记录（不能撤销）"])
        #expect(Set(run.deletes) == [uuid(2), uuid(3), uuid(7)])
        #expect(batch.freedBytes >= Int64(big * 3))
        #expect(FileManager.default.fileExists(atPath: rolloutZst(1)))
    }

    func rolloutZst(_ n: Int) -> String { t.url.path + "/.codex/sessions/2026/08/26/rollout-2026-08-26T10-00-00-\(uuid(n)).jsonl.zst" }

    @Test func 命令说成功但文件还在_算没删成_连着三次就停_不硬删() {
        db([(1, "vscode", rollout(1), 60)] + (2...9).map { ($0, spawned, rollout($0), 60) })
        let run = Runner()
        let batch = Scan(home: t.url, workRoot: t.url, meta: FakeMetadata(), runner: run).cleaner(userConfirmed: true).clean(scan(run))
        #expect(batch.items.first?.outcome == .failed && run.deletes.count == 3 && batch.freedBytes == 0)
        #expect((2...9).allSatisfy { FileManager.default.fileExists(atPath: rolloutZst($0)) })
    }

    @Test func 扫描后又被用了_或成了别人的上级_整批不删() throws {
        setup()
        let f = try #require(scan().first)
        let s = Scan(home: t.url, workRoot: t.url, meta: FakeMetadata(), runner: Runner())
        #expect(s.recheck(f) == nil)
        let path = t.url.appendingPathComponent(".codex/state_5.sqlite").path
        _ = ProcessRunner().run(["/usr/bin/sqlite3", path, "insert into thread_spawn_edges values('\(uuid(2))','\(uuid(99))','x')"], cwd: nil)
        #expect(s.recheck(f) != nil)
    }

    @Test func 拿主会话或别的文件来骗_拒绝() {
        setup()
        let s = SafetyGuard(home: t.url, workRoot: t.url)
        func refused(_ path: String, category: String = Category.codexSubtasks, command: [String] = CodexSubtasks.command) -> Bool {
            let f = Finding(area: .hidden, category: category, title: "", detail: "", paths: [path], bytes: 1, risk: .confirm, suggested: false, cleanup: .command(command))
            return s.refusal(for: f) != nil
        }
        #expect(!refused(rolloutZst(2)))
        #expect(refused(t.url.path + "/.codex/state_5.sqlite"))
        #expect(refused(t.url.path + "/.codex/sessions"))
        #expect(refused(t.url.path + "/.codex/sessions/../sessions/2026/08/26/rollout-x-\(uuid(2)).jsonl"))
        #expect(refused(rolloutZst(2), category: Category.appCache), "这条命令只给子任务用")
        #expect(refused(rolloutZst(2), command: ["rm", "-rf"]), "子任务只能用这条命令")
        // 主会话位置对得上，安全核对看不出来：靠执行前复核查状态库
        let main = Finding(area: .hidden, category: Category.codexSubtasks, title: "", detail: "", paths: [rolloutZst(1)], bytes: 1, risk: .confirm, suggested: true, cleanup: .command(CodexSubtasks.command))
        let run = Runner()
        let batch = Scan(home: t.url, workRoot: t.url, meta: FakeMetadata(), runner: run).cleaner(userConfirmed: true).clean([main])
        #expect(batch.items.first?.outcome == .skipped && run.deletes.isEmpty)
    }

    @Test func 状态库没有_坏了_换了格式_都不列() {
        #expect(scan().isEmpty)
        t.file(".codex/state_5.sqlite", bytes: 100)
        #expect(scan().isEmpty)
        let t2 = CodexSubtasksTests()
        t2.db([(1, "vscode", t2.rollout(1), 60), (2, t2.spawned, t2.rollout(2), 60)], name: "state_5.sqlite")
        #expect(t2.scan().count == 1)
        t2.t.file(".codex/state_12.sqlite", bytes: 10)
        #expect(t2.scan().isEmpty, "按编号最大的那份算，新版读不懂就不列，不退回旧库")
    }

    /// 送审 P1-01：上级链上有一层找不到、或一个月内动过，都证明不了能删
    @Test func 上级不在库里_或隔一层的主会话还在用_都不列() {
        func child(of n: Int) -> String { "{\"subagent\":{\"thread_spawn\":{\"parent_thread_id\":\"\(uuid(n))\",\"depth\":2}}}" }
        db([(1, "vscode", rollout(1), 60), (20, "vscode", rollout(20), 3),
            (2, spawned, rollout(2), 60), // 上级在、闲着：列
            (3, child(of: 99), rollout(3), 60), // 上级不在库里
            (4, child(of: 20), rollout(4), 60), (5, child(of: 4), rollout(5), 60)]) // 隔一层的主会话三天前用过
        #expect(scan().flatMap(\.paths).compactMap { CodexSubtasks.id(of: $0, home: t.url) } == [uuid(2)])
    }

    /// 送审 P1-02：只是打开、没改时间，状态库和文件时间都看不出来
    @Test func 删到一半_后面那份只是被打开了_也不删() {
        db([(1, "vscode", rollout(1), 60), (2, spawned, rollout(2, bytes: big * 2), 60), (3, spawned, rollout(3), 60)])
        final class Opening: CommandRunner {
            let inner = Runner()
            var opened: String?
            func run(_ a: [String], cwd: URL?) -> (status: Int32, output: String) {
                if a.first == "/usr/sbin/lsof" { return (0, "n/usr/bin/login\n" + (opened.map { "n\($0)\n" } ?? "")) }
                return inner.run(a, cwd: cwd)
            }
        }
        let run = Opening()
        run.inner.onDelete = { [self] _ in
            try? FileManager.default.removeItem(atPath: rolloutZst(2))
            run.opened = rolloutZst(3)
            return 0
        }
        let found = CodexSubtasks.scan(home: t.url, runner: run, now: now, minBytes: 0)
        _ = Scan(home: t.url, workRoot: t.url, meta: FakeMetadata(), runner: run).cleaner(userConfirmed: true).clean(found)
        #expect(run.inner.deletes == [uuid(2)])
        #expect(FileManager.default.fileExists(atPath: rolloutZst(3)))
    }

    @Test func 不和对话记录重复算() {
        setup()
        let r = ScanReport(scannedAt: now, seconds: 0, disk: DiskStatus(totalBytes: 100, availableBytes: 10), findings: scan())
        #expect(Usage.sample(from: r)?.parts == [:])
    }
}
