import Foundation
import Testing
@testable import DiskSlimCore

/// 证据目录里的旧安装包、归档里说好要删的（issue #31）
@Suite struct LeftoverScannerTests {
    let t = TempDir()

    @discardableResult
    func app(_ dir: String, _ name: String, days: Double) -> URL {
        let base = "Library/Application Support/\(dir)/\(name)"
        t.file(base + "/Contents/MacOS/App", bytes: 1000, modified: daysAgo(days))
        return t.url.appendingPathComponent(base).standardizedFileURL
    }

    func scan() -> [Finding] { LeftoverScanner(home: t.url, now: now, minBytes: 0).scan() }

    @Test func 同一个应用留最新三份_新旧按主程序的时间认() {
        // 目录日期和真实时间对不上的：按主程序的时间
        let copies = (1...5).map { app("postpane/evidence/2026-11-0\(6 - $0)-x", "PostPane-abcdef\($0).app", days: Double($0)) }
        t.file("Library/Application Support/postpane/evidence/2026-12-01-x/shot.png")
        let found = scan()
        #expect(found.count == 1)
        #expect(found[0].paths == [copies[3], copies[4]].map(\.path).sorted())
        #expect(found[0].title == "PostPane 旧安装包 2 份")
        #expect(found[0].suggested && found[0].risk == .confirm && found[0].cleanup == .remove && found[0].irreplaceable)
        #expect(Alerts.autoCleanPicks(found).isEmpty, "用户文件不自动动")
    }

    @Test func 不同应用分开数_三份以内不动_正在用的数据目录不看() {
        for i in 1...3 { app("a/evidence/2026-10-0\(i)", "A-aaaaaa\(i).app", days: Double(i)) }
        for i in 1...3 { app("b/evidence/2026-10-0\(i)", "B.app", days: Double(i)) }
        for i in 1...9 { app("c/releases/\(i)", "C.app", days: Double(i)) }
        #expect(scan().isEmpty)
    }

    @Test func 待删和过期归档只问不勾_没到期的不提() {
        t.file("Archive/repos/待删/旧项目/a.txt", bytes: 100)
        t.file("Archive/repos/待删/移入记录.tsv")
        t.file("Archive/old/README.md", bytes: 1)
        try! "# 退役\n到期可删：2026-10-25\n".write(to: t.url.appendingPathComponent("Archive/old/README.md"), atomically: true, encoding: .utf8)
        t.dir("Archive/later")
        try! "到期可删：2099-01-01".write(to: t.url.appendingPathComponent("Archive/later/README.md"), atomically: true, encoding: .utf8)
        t.file("Archive/plain/README.md")
        let found = scan()
        #expect(found.map(\.title) == ["归档里「待删」的 1 个目录", "归档 old"])
        #expect(found.allSatisfy { !$0.suggested && $0.bucket(now: now) == .ask })
        #expect(Weekly.cards(found, decisions: Decisions(), now: now).count == 2, "周报会问")
    }

    @Test func 写的到期日当天还不算过期() {
        let d = t.dir("Archive/x")
        try! "到期可删：2026-11-25".write(to: d.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        let f = ISO8601DateFormatter()
        let due = LeftoverScanner.dueDate(d)!
        #expect(due == f.date(from: "2026-11-26T00:00:00+08:00"))
        try! "到期可删：2026-13-45".write(to: d.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        #expect(LeftoverScanner.dueDate(d) == nil)
    }

    /// 安全核对不信传进来的清单：拿最新的几份、归档外的、没到期的来骗，都拒绝
    @Test func 安全核对重新认一遍() {
        let copies = (1...4).map { app("p/evidence/2026-10-0\(5 - $0)", "P-aaaaaa\($0).app", days: Double($0)) }
        t.file("Archive/repos/待删/旧项目/a.txt")
        t.file("Archive/keep/a.txt")
        let s = SafetyGuard(home: t.url, workRoot: t.url.appendingPathComponent("work"), now: { now })
        func refusal(_ category: String, _ path: URL) -> String? {
            s.refusal(for: Finding(area: .hidden, category: category, title: "", detail: "", paths: [path.path], bytes: 1, risk: .confirm, suggested: true, cleanup: .remove))
        }
        #expect(refusal(Category.oldCopies, copies[3]) == nil)
        #expect(refusal(Category.archive, t.url.appendingPathComponent("Archive/repos/待删/旧项目")) == nil)
        for bad in [copies[0], t.url.appendingPathComponent("Archive/keep"), t.url.appendingPathComponent("Archive/repos/待删"),
                    t.url.appendingPathComponent("Archive"), t.url.appendingPathComponent("Documents")] {
            #expect(refusal(Category.oldCopies, bad) != nil && refusal(Category.archive, bad) != nil, "\(bad.path)")
        }
        // 换个分组名来删归档也不行
        let f = Finding(area: .hidden, category: Category.appCache, title: "", detail: "",
                        paths: [t.url.appendingPathComponent("Archive/repos/待删/旧项目").path], bytes: 1, risk: .safe, suggested: true, cleanup: .remove)
        #expect(s.refusal(for: f) != nil)
    }

    func quiet() -> FakeRunner {
        let run = FakeRunner()
        run.on(0, "login\n") { a, _ in a.first == "ps" }
        run.on(0, "n/usr/bin/login\n") { a, _ in a.first == "/usr/sbin/lsof" }
        return run
    }

    /// 2026-12-10 手工删归档时卡在只读目录上：旧的发布版本整个设成了只读
    @Test func 确认后真的直接删_只读目录也删得掉_旁边的不动() {
        t.file("Archive/repos/待删/旧项目/release/node_modules/a.js", bytes: 100)
        t.file("Archive/repos/待删/移入记录.tsv")
        let outside = t.file("outside/keep.txt")
        let release = t.url.appendingPathComponent("Archive/repos/待删/旧项目/release")
        try! FileManager.default.createSymbolicLink(at: release.appendingPathComponent("link"), withDestinationURL: outside.deletingLastPathComponent())
        for d in ["node_modules", ""] { chmod(release.appendingPathComponent(d).path, 0o555) }
        let found = LeftoverScanner(home: t.url, now: Date(), minBytes: 0).scan()
        let batch = Scan(home: t.url, workRoot: t.url.appendingPathComponent("work"), meta: FakeMetadata(), runner: quiet()).cleaner(sandbox: true, userConfirmed: true).clean(found)
        #expect(batch.items.map(\.message) == ["已删除（不能撤销）"])
        #expect(!FileManager.default.fileExists(atPath: release.deletingLastPathComponent().path))
        #expect(FileManager.default.fileExists(atPath: t.url.appendingPathComponent("Archive/repos/待删/移入记录.tsv").path))
        #expect(FileManager.default.fileExists(atPath: outside.path), "链接指向的地方不碰")
    }

    @Test func 有人打开着归档里的文件_不删() {
        t.file("Archive/repos/待删/旧项目/a.txt", bytes: 100)
        let f = LeftoverScanner(home: t.url, now: Date(), minBytes: 0).scan()
        let run = FakeRunner()
        run.on(0, "n\(f[0].paths[0])/a.txt\n") { a, _ in a.first == "/usr/sbin/lsof" }
        #expect(Scan(home: t.url, workRoot: t.url, meta: FakeMetadata(), runner: run).recheck(f[0]) != nil)
    }
}
