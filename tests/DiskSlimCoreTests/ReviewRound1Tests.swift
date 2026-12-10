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

    @Test func 超时的命令_连它开的子进程一起结束() {
        let mark = "31.\(Int.random(in: 10_000...99_999))"
        let r = execute(URL(fileURLWithPath: "/bin/sh"), ["-c", "/bin/sleep \(mark) & /bin/sleep \(mark)"], env: [:], timeout: 0.5)
        #expect(r.status == 124)
        usleep(300_000)
        #expect(!ProcessRunner().run(["ps", "-axo", "command"], cwd: nil).output.contains("sleep \(mark)"))
    }
}
