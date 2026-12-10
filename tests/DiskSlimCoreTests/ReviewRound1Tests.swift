import Foundation
import Testing
@testable import DiskSlimCore

/// PR #32 第 1 轮送审（DS31-…）返修的用例；子任务的两条在 `CodexSubtasksTests`
@Suite struct ReviewRound1Tests {
    let t = TempDir()
    let gb: Int64 = 1_073_741_824

    @Test func lsof退出码1_就算有输出也是没列全_当查不到() {
        let run = FakeRunner()
        run.on(1, "n/usr/bin/login\n") { a, _ in a.first == "/usr/sbin/lsof" }
        #expect(OpenFiles.list(run) == nil && WorktreeScanner.openPaths(run) == nil)
        t.file("Archive/repos/待删/旧/a", bytes: 100)
        let found = LeftoverScanner(home: t.url, now: Date(), minBytes: 0).scan()
        let batch = Scan(home: t.url, workRoot: t.url, meta: FakeMetadata(), runner: run).cleaner(sandbox: true, userConfirmed: true).clean(found)
        #expect(batch.items.first?.outcome == .skipped)
        #expect(FileManager.default.fileExists(atPath: found[0].paths[0]))
    }

    @Test func 没有用户确认_执行器自己就拒绝删了找不回的() {
        t.file("Archive/repos/待删/旧/a", bytes: 100)
        let found = LeftoverScanner(home: t.url, now: Date(), minBytes: 0).scan()
        let scan = Scan(home: t.url, workRoot: t.url, meta: FakeMetadata(), runner: FakeRunner())
        #expect(scan.cleaner(sandbox: true).clean(found).items.first?.outcome == .failed)
        #expect(FileManager.default.fileExists(atPath: found[0].paths[0]))
        // 就算哪天分类改错、标成了安全，自动清理也不挑
        let wrong = Finding(area: .hidden, category: Category.archive, title: "", detail: "", paths: found[0].paths, bytes: 1, risk: .safe, suggested: true, cleanup: .remove)
        #expect(Alerts.autoCleanPicks([wrong]).isEmpty)
    }

    @Test func 查锁失败或什么都没列_当作锁着() {
        for (status, output) in [(Int32(128), ""), (0, ""), (1, "fatal"), (124, "")] {
            let run = FakeRunner()
            run.on(status, output) { a, _ in a.contains("worktree") }
            #expect(WorktreeScanner.lockedWorktrees(t.url, runner: run) == nil, "\(status) \(output)")
        }
    }

    @Test func 构建脚本刚生成的深层文件_也算最近编译过() {
        t.file("p/target/debug/build/pkg-1/out/generated.rs", modified: Date())
        for d in ["p/target/debug/build/pkg-1/out", "p/target/debug/build/pkg-1", "p/target/debug/build", "p/target/debug", "p/target"] {
            t.setModified(t.url.appendingPathComponent(d), daysAgo(30))
        }
        #expect(WorktreeScanner.recentlyBuilt(t.url.appendingPathComponent("p/target"), now: Date()))
    }

    @Test func 待删里的目录扫描后换成了文件_不删() {
        t.file("Archive/repos/待删/旧/a", bytes: 100)
        let f = LeftoverScanner(home: t.url, now: Date(), minBytes: 0).scan()[0]
        try! FileManager.default.removeItem(atPath: f.paths[0])
        t.file("Archive/repos/待删/旧", bytes: 10)
        #expect(SafetyGuard(home: t.url, workRoot: t.url).refusal(for: f) != nil)
    }

    @Test func 归档说明只认单独一行的规范写法() {
        func due(_ text: String) -> Date? {
            let d = t.dir("Archive/\(UUID().uuidString)")
            try! text.write(to: d.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
            return LeftoverScanner.dueDate(d)
        }
        for ok in ["# 退役\n到期可删：2026-11-25\n", "2026-10-26 归档\n- 到期可删: 2026-11-25"] { #expect(due(ok) != nil, "\(ok)") }
        for bad in ["到期可删：2026-11-25，勿删里面的数据", "到期可删：2026-11-25\n留档", "本来到期可删：2026-11-25", "~~到期可删：2026-11-25~~",
                    "到期可删：2026-11-25\n改到 2027年1月1日", "到期可删：2026-11-25\n到期可删：2026-11-20", "到期可删：2026-11-25\n2027/1/1 再看"] {
            #expect(due(bad) == nil, "\(bad)")
        }
    }

    @Test func 上次量到过的地方这次读不了_不覆盖旧盘点() {
        let old = Inventory(at: daysAgo(1), freeBytes: 0, sizes: ["/u": 50 * gb, "/u/Mail": 20 * gb], blocked: ["/u/Safari"])
        var r = InventoryRecord()
        r.add(old)
        r.add(Inventory(at: now, freeBytes: 0, sizes: ["/u": 30 * gb], blocked: ["/u/Mail", "/u/Safari"]))
        #expect(r.latest == old, "这次少了 Mail，不完整")
        r.add(Inventory(at: now, freeBytes: 0, sizes: ["/u": 51 * gb, "/u/Mail": 21 * gb], blocked: ["/u/Safari", "/u/新冒出来的系统目录"]))
        #expect(r.latest?.sizes["/u"] == 51 * gb, "一直读不了的、没量到过的不算残缺")
        #expect(InventoryRules.blockedPaths("12\t/u\ndu: /u/a: b: Operation not permitted\ndu: /u/c: Permission denied\n") == ["/u/a: b", "/u/c"])
    }

    /// 第 2 轮 P1-04：删第一份的时候，有人打开了第二份里的普通文件（不是工作目录、不是可执行文件）
    @Test func 删到一半_后面那份归档或旧安装包被打开了_留着它() {
        final class Opening: CommandRunner {
            let first: String, second: String
            init(_ first: String, _ second: String) { self.first = first; self.second = second }
            func run(_ a: [String], cwd: URL?) -> (status: Int32, output: String) {
                if a.first == "ps" { return (0, "login\n") }
                guard a.first == "/usr/sbin/lsof" else { return (0, "/x\n") }
                // 第一份一没，就有人打开了第二份；只看工作目录和可执行文件的那种查法看不到
                let opened = !FileManager.default.fileExists(atPath: first) && !a.contains("cwd,txt")
                return (0, "n/usr/bin/login\n" + (opened ? "n\(second)/笔记.txt\n" : ""))
            }
        }
        for n in ["甲", "乙"] { t.file("Archive/repos/待删/\(n)/笔记.txt", bytes: 100) }
        for i in 1...5 { t.file("Library/Application Support/p/evidence/2026-10-0\(i)-x/P-aaaaaa\(i).app/Contents/MacOS/App", bytes: 100, modified: daysAgo(40 - Double(i))) }
        let found = LeftoverScanner(home: t.url, now: Date(), minBytes: 0).scan()
        #expect(found.map(\.paths.count) == [2, 2])
        for f in found {
            let run = Opening(f.paths[0], f.paths[1])
            let b = Scan(home: t.url, workRoot: t.url.appendingPathComponent("work"), meta: FakeMetadata(), runner: run).cleaner(sandbox: true, userConfirmed: true).clean([f])
            #expect(!FileManager.default.fileExists(atPath: f.paths[0]) && FileManager.default.fileExists(atPath: f.paths[1]), "\(f.title)")
            #expect(b.items[0].message.contains("1 个有程序打开着没删"), "\(b.items[0].message)")
        }
    }

    @Test func 上次只记到上级_里面新读不了一块_也算残缺_三天后认() {
        let old = Inventory(at: daysAgo(1), freeBytes: 0, sizes: ["/u": 50 * gb, "/u/Lib": 30 * gb])
        func new(_ lib: Int64, at: Date) -> Inventory { Inventory(at: at, freeBytes: 0, sizes: ["/u": (20 + lib) * gb, "/u/Lib": lib * gb], blocked: ["/u/Lib/Mail/V10"]) }
        #expect(new(10, at: now).worse(than: old))
        #expect(!new(30, at: now).worse(than: old), "大小没变，读不了的那块本来就没量到")
        #expect(!new(10, at: now.addingTimeInterval(3 * 86_400)).worse(than: old))
    }

    @Test func 超时的命令_连它开的子进程一起结束() {
        let mark = "31.\(Int.random(in: 10_000...99_999))"
        let r = execute(URL(fileURLWithPath: "/bin/sh"), ["-c", "/bin/sleep \(mark) & /bin/sleep \(mark)"], env: [:], timeout: 0.5)
        #expect(r.status == 124)
        usleep(300_000)
        #expect(!ProcessRunner().run(["ps", "-axo", "command"], cwd: nil).output.contains("sleep \(mark)"))
    }
}
