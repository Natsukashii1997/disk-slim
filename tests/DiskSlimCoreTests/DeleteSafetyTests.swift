import Foundation
import Testing
@testable import DiskSlimCore

/// 安全检查通过之后、真正删除之前，路径里有一层被换掉：不能删到别处（issue #44）
@Suite struct DeleteSwapTests {
    /// 什么时候换：安全检查之后查打开的文件时、马上要挪走时、刚挪进暂存目录时
    enum Moment: CaseIterable { case openFilesCheck, beforeMove, afterMove }

    static let target = "home/work/proj/.claude/worktrees/a/target"
    /// 待删目录上面的每一层，从工作根自己到直接上级
    static let layers = ["home/work", "home/work/proj", "home/work/proj/.claude", "home/work/proj/.claude/worktrees", "home/work/proj/.claude/worktrees/a"]

    let t = TempDir()
    let fm = FileManager.default
    var home: URL { t.url.appendingPathComponent("home") }
    var target: URL { t.url.appendingPathComponent(Self.target) }
    var staging: URL { home.appendingPathComponent("Library/Application Support/disk-slim/deleting") }

    init() {
        t.file(Self.target + "/debug/app", bytes: 8_000)
    }

    /// 让暂存目录用不了（那个位置是个普通文件），走原地删
    func breakStaging() { t.file("home/Library/Application Support/disk-slim/deleting") }

    /// 清理这一个目录，在 `moment` 那一刻跑一次 `swap`
    func clean(at moment: Moment, _ swap: @escaping () -> Void) -> ItemResult {
        var swapped = false
        func once() { if !swapped { swapped = true; swap() } }
        let run = FakeRunner()
        run.on(0, "n/usr/bin/login\n") { a, _ in
            guard a.first == "/usr/sbin/lsof" else { return false }
            if moment == .openFilesCheck { once() }
            return true
        }
        var c = Cleaner(safety: SafetyGuard(home: home, workRoot: home.appendingPathComponent("work")), runner: run,
                        trasher: FakeTrasher(dir: t.url.appendingPathComponent("Trash")), log: .standard(home: home))
        c.aroundMovingItem = { step, _ in
            if step == .before && moment == .beforeMove || step == .after && moment == .afterMove { once() }
        }
        let f = Finding(area: .hidden, category: "测试", title: "a", detail: "", paths: [target.path], bytes: 1, risk: .safe,
                        suggested: true, cleanup: .remove)
        let r = c.clean([f]).items[0]
        #expect(swapped, "没走到要换的那一步，这个用例没测到东西")
        return r
    }

    /// 把 `layer` 挪开，原位置放一个链接，指向里面有同名目录的别处。返回别处的哨兵文件
    func linkAway(_ layer: String) -> URL {
        let keep = t.file("别处" + Self.target.dropFirst(layer.count) + "/keep.txt")
        let u = t.url.appendingPathComponent(layer)
        try! fm.moveItem(atPath: u.path, toPath: u.path + ".挪开的")
        try! fm.createSymbolicLink(at: u, withDestinationURL: t.url.appendingPathComponent("别处"))
        return keep
    }

    /// 被挪开的那份里，原来的文件
    func movedAside(_ layer: String) -> String {
        t.url.path + "/" + layer + ".挪开的" + Self.target.dropFirst(layer.count) + "/debug/app"
    }

    @Test(arguments: layers, Moment.allCases)
    func 检查之后中间一层换成链接_跳过_别处和原来的都不动(_ layer: String, _ moment: Moment) {
        var keep: URL?
        let r = clean(at: moment) { keep = linkAway(layer) }
        #expect(r.outcome == .skipped, "\(r.message)")
        #expect(r.freedBytes == 0)
        #expect(keep.map { fm.fileExists(atPath: $0.path) } == true, "删到了链接那头")
        #expect(fm.fileExists(atPath: movedAside(layer)), "原来的目录已经不在检查过的位置，也不该删")
        #expect((try? fm.contentsOfDirectory(atPath: staging.path)) == [], "暂存目录里不留东西")
    }

    /// 暂存目录用不了、改名失败时走原地删，同样要先认清是不是检查过的那个
    @Test(arguments: layers, [Moment.openFilesCheck, .beforeMove])
    func 原地删之前中间一层换成链接_跳过_别处和原来的都不动(_ layer: String, _ moment: Moment) {
        breakStaging()
        var keep: URL?
        let r = clean(at: moment) { keep = linkAway(layer) }
        #expect(r.outcome == .skipped, "\(r.message)")
        #expect(keep.map { fm.fileExists(atPath: $0.path) } == true, "删到了链接那头")
        #expect(fm.fileExists(atPath: movedAside(layer)))
    }

    @Test(arguments: [Moment.openFilesCheck, .beforeMove], [true, false])
    func 检查之后待删目录自己被换成别的目录_跳过(_ moment: Moment, _ stagingWorks: Bool) {
        if !stagingWorks { breakStaging() }
        let r = clean(at: moment) {
            try! fm.moveItem(atPath: target.path, toPath: target.path + ".挪开的")
            t.file(Self.target + "/keep.txt")
        }
        #expect(r.outcome == .skipped, "\(r.message)")
        #expect(fm.fileExists(atPath: target.path + "/keep.txt"), "换进来的目录没检查过，不该删")
        #expect(fm.fileExists(atPath: target.path + ".挪开的/debug/app"))
    }

    @Test func 挪走后发现位置变了又放不回去_留着不删_下次补删也不碰() throws {
        let r = clean(at: .afterMove) {
            _ = linkAway("home/work/proj")
            // 原来的位置（跟着上级一起被挪开了）又有了同名目录
            t.dir("home/work/proj.挪开的" + Self.target.dropFirst("home/work/proj".count))
        }
        #expect(r.outcome == .failed)
        #expect(r.message.contains(staging.path), "要说清东西在哪：\(r.message)")
        let left = try #require(try fm.contentsOfDirectory(atPath: staging.path).first)
        t.setModified(staging.appendingPathComponent(left), daysAgo(1))
        Cleaner(safety: SafetyGuard(home: home, workRoot: home), runner: FakeRunner(), log: .standard(home: home)).clearStaging()
        #expect(fm.fileExists(atPath: staging.path + "/" + left + "/debug/app"), "没核对过的不能当残留删掉")
    }

    /// 对照：没被换过的照常删；自己和里面的目录去掉了写权限、读权限的也删得掉
    @Test(arguments: [0o755, 0o555, 0o000] as [mode_t], [true, false])
    func 没被换过的照常删_只读的和读不了的目录也删得掉(_ mode: mode_t, _ stagingWorks: Bool) {
        if !stagingWorks { breakStaging() }
        chmod(target.appendingPathComponent("debug").path, mode)
        chmod(target.path, mode)
        let r = clean(at: .beforeMove) {}
        #expect(r.outcome == .done, "\(r.message)")
        #expect(!fm.fileExists(atPath: target.path))
    }
}

/// 补删上次没删完的：暂存目录往上任何一层是链接都不进（issue #48）
@Suite struct ClearStagingLinkTests {
    static let layers = ["Library", "Library/Application Support", "Library/Application Support/disk-slim", "Library/Application Support/disk-slim/deleting"]

    @Test(arguments: layers) func 任何一层是链接_外面的一项都不删(_ layer: String) throws {
        let t = TempDir()
        let rest = Self.layers.last!.dropFirst(layer.count)
        // 名字和时间都正好是补删会认的
        let old = "外面\(rest)/\(UUID().uuidString)"
        let precious = t.file(old + "/precious.txt")
        t.setModified(t.url.appendingPathComponent(old), daysAgo(1))
        let link = t.url.appendingPathComponent("home/" + layer)
        try FileManager.default.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: t.url.appendingPathComponent("外面"))
        let home = t.url.appendingPathComponent("home")
        let c = Cleaner(safety: SafetyGuard(home: home, workRoot: home), runner: FakeRunner(),
                        trasher: FakeTrasher(dir: t.url.appendingPathComponent("Trash")), log: .standard(home: home))
        #expect(FileManager.default.fileExists(atPath: c.staging.path), "顺着链接看得到外面的暂存目录，用例才有意义")
        _ = c.clean([])
        #expect(FileManager.default.fileExists(atPath: precious.path))
    }
}

/// 进程表读不全一律当查不到（issue #47）：四处读 `ps` 的地方，各试三种坏输出
@Suite struct ProcessTableTests {
    /// 只有表头、全是空行、最后一行没收尾（被截断）
    static let broken = ["COMMAND\n", "\n  \n\n", "COMMAND\n/usr/bin/login\ncargo bui"]
    static let good = "COMMAND\n/usr/bin/login\n"

    let t = TempDir()
    var work: URL { t.url.appendingPathComponent("work") }

    func runner(ps: String) -> FakeRunner {
        let run = FakeRunner()
        run.on(0, ps) { a, _ in a.first == "ps" }
        return healthyRunner(run)
    }

    /// 十天没编译过的 Rust 编译产物
    func build(_ base: String) -> URL {
        let target = base + "/target"
        t.file(base + "/Cargo.toml")
        t.file(target + "/debug/app", bytes: 4096, modified: daysAgo(10))
        t.file(target + "/CACHEDIR.TAG", modified: daysAgo(10))
        for d in [target + "/debug", target] { t.setModified(t.url.appendingPathComponent(d), daysAgo(10)) }
        return t.url.appendingPathComponent(target)
    }

    func finding(_ dir: URL) -> Finding {
        Finding(area: .hidden, category: "测试", title: "p", detail: "", paths: [dir.path], bytes: 1, risk: .safe, suggested: true, cleanup: .remove)
    }

    @Test(arguments: broken) func 清理器_读不全就跳过(_ ps: String) {
        let dir = build("work/p/.claude/worktrees/w")
        func clean(_ ps: String) -> ItemResult {
            Cleaner(safety: SafetyGuard(home: t.url, workRoot: work), runner: runner(ps: ps),
                    trasher: FakeTrasher(dir: t.url.appendingPathComponent("Trash")), log: .standard(home: t.url)).clean([finding(dir)]).items[0]
        }
        #expect(clean(ps).outcome == .skipped)
        #expect(FileManager.default.fileExists(atPath: dir.path))
        #expect(clean(Self.good).outcome == .done, "对照：读全了照常删")
    }

    @Test(arguments: broken) func 执行前复核_读不全就不删(_ ps: String) {
        let f = finding(build("work/p"))
        func recheck(_ ps: String) -> String? {
            Scan(home: t.url, workRoot: work, meta: FakeMetadata(), runner: runner(ps: ps)).recheck(f, now: now)
        }
        #expect(recheck(ps)?.contains("查不到有没有在编译") == true)
        #expect(recheck(Self.good) == nil, "对照：读全了放行")
    }

    @Test(arguments: broken) func worktree扫描_读不全就不列成可删(_ ps: String) {
        _ = build("work/p/.claude/worktrees/w")
        func scan(_ ps: String) -> Finding? { WorktreeScanner(workRoot: work, now: now, runner: runner(ps: ps)).scan().first }
        let f = scan(ps)
        #expect(f?.cleanup == Cleanup.none && f?.suggested == false)
        #expect(f?.detail.contains("查不到有没有在编译") == true)
        #expect(scan(Self.good)?.cleanup == .remove, "对照：读全了列得出")
    }

    @Test(arguments: broken) func 编译目录扫描_读不全就不列成可删(_ ps: String) {
        _ = build("work/p")
        func scan(_ ps: String) -> Finding? { BuildScanner(home: t.url, workRoot: work, now: now, runner: runner(ps: ps), minBytes: 0).scan().first }
        let f = scan(ps)
        #expect(f?.cleanup == Cleanup.none && f?.suggested == false)
        #expect(f?.detail.contains("查不到有没有在编译") == true)
        #expect(scan(Self.good)?.cleanup == .remove, "对照：读全了列得出")
    }
}
