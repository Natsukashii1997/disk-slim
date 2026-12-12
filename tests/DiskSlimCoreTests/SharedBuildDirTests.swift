import Foundation
import Testing
@testable import DiskSlimCore

/// 多个工作目录共用的编译中间产物 `~/.cargo/build/<名字>`（issue #42）：只列大小、不删。
/// 三轮独立审查（Codex，受审 4ed3f83、879988f、70a448c）后定为先只展示，删除等 #44 修好再开。
@Suite struct SharedBuildDirTests {
    let t = TempDir()
    var home: URL { t.url }
    var work: URL { t.url.appendingPathComponent("work") }
    var shared: URL { home.appendingPathComponent(".cargo/build/postpane") }

    func quiet() -> FakeRunner {
        let run = FakeRunner()
        run.on(0, "/usr/bin/login\n") { a, _ in a.first == "ps" }
        run.on(0, "n/usr/bin/login\n") { a, _ in a.first == "/usr/sbin/lsof" }
        return run
    }

    /// cargo 写的标记文件：第一行是签名
    func writeTag(_ path: String, text: String = BuildScanner.cacheDirSignature + "\n# This file is a cache directory tag created by cargo.\n") {
        let u = t.url.appendingPathComponent(path)
        try! FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try! Data(text.utf8).write(to: u)
    }

    @discardableResult
    func make(_ name: String = "postpane", tag: Bool = true, at: Date = daysAgo(10)) -> URL {
        let base = ".cargo/build/\(name)"
        t.file("\(base)/debug/deps/libfoo.rlib", bytes: 100, modified: at)
        t.file("\(base)/debug/.cargo-build-lock", bytes: 0, modified: at)
        if tag { writeTag("\(base)/CACHEDIR.TAG") }
        return t.url.appendingPathComponent(base)
    }

    func scan(_ run: FakeRunner? = nil, workRoot: URL? = nil) -> [Finding] {
        BuildScanner(home: home, workRoot: workRoot ?? work, now: now, runner: run ?? quiet(), minBytes: 0).scan()
    }

    func finding(_ path: String) -> Finding {
        Finding(area: .hidden, category: Category.idleProjectBuild, title: "x", detail: "", paths: [path], bytes: 1,
                risk: .safe, suggested: true, cleanup: .remove)
    }

    @Test func 列出大小_只看不删() throws {
        make()
        let found = scan()
        let f = try #require(found.first)
        #expect(found.count == 1)
        #expect(f.paths == [shared.path])
        #expect(f.title == "postpane（共用）")
        #expect(friendlyName(f) == "编译文件 · postpane（共用）")
        #expect(f.bytes > 0)
        #expect(f.kind == .projectBuild)
        #expect(!f.suggested && f.cleanup == Cleanup.none)
        #expect(f.detail.contains("只看不删"))
        #expect(Alerts.autoCleanPicks(found).isEmpty)
    }

    @Test func 闲置多久都不进自动清理_有别的编译产物时也照列() {
        make(at: daysAgo(100))
        t.file("work/p/Cargo.toml")
        t.file("work/p/target/debug/app", bytes: 100, modified: daysAgo(10))
        writeTag("work/p/target/CACHEDIR.TAG")
        let found = scan().filter { $0.paths == [shared.path] }
        #expect(found.count == 1 && found.allSatisfy { !$0.suggested && $0.cleanup == Cleanup.none })
        #expect(Alerts.autoCleanPicks(found).isEmpty)
    }

    @Test func 安全门和清理器都不放行这个位置() {
        make()
        let g = SafetyGuard(home: home, workRoot: work)
        for p in [".cargo/build/postpane", ".cargo/build", ".cargo", ".cargo/registry"] {
            #expect(g.refusal(for: finding(home.appendingPathComponent(p).path)) != nil, "\(p)")
        }
        // 主目录和工作根设成同一个，也不放行
        #expect(SafetyGuard(home: home, workRoot: home).refusal(for: finding(shared.path)) != nil)
        let c = Cleaner(safety: g, runner: quiet(), trasher: FakeTrasher(dir: t.url.appendingPathComponent("Trash")), log: .standard(home: home))
        #expect(c.clean([finding(shared.path)]).items.first?.outcome == .failed)
        #expect(FileManager.default.fileExists(atPath: shared.appendingPathComponent("debug/deps/libfoo.rlib").path))
    }

    @Test func 标记文件不是cargo写的_不列() throws {
        make("notag", tag: false)
        make("asdir", tag: false)
        t.dir(".cargo/build/asdir/CACHEDIR.TAG")
        let link = make("aslink", tag: false)
        writeTag("real-tag")
        try FileManager.default.createSymbolicLink(at: link.appendingPathComponent("CACHEDIR.TAG"),
                                                   withDestinationURL: t.url.appendingPathComponent("real-tag"))
        make("wrong", tag: false)
        writeTag(".cargo/build/wrong/CACHEDIR.TAG", text: "Signature: 0000\n")
        // 没有写入方的命名管道：不能卡住扫描
        let fifo = make("fifo", tag: false)
        #expect(mkfifo(fifo.appendingPathComponent("CACHEDIR.TAG").path, 0o644) == 0)
        #expect(scan().isEmpty)
    }

    @Test func 隐藏名字_带换行的名字_更深的子目录_不列() {
        make(".hidden")
        make("shared\ncache")
        writeTag(".cargo/build/postpane/debug/CACHEDIR.TAG")
        make()
        #expect(scan().map(\.paths) == [[shared.path]])
    }

    @Test func 中间有符号链接_不列() throws {
        t.file("elsewhere/postpane/debug/deps/x", bytes: 100)
        writeTag("elsewhere/postpane/CACHEDIR.TAG")
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".cargo"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: home.appendingPathComponent(".cargo/build"),
                                                   withDestinationURL: t.url.appendingPathComponent("elsewhere"))
        #expect(scan().isEmpty)
    }

    @Test func 主目录和工作根是同一个_也只列一次() {
        make()
        let found = scan(workRoot: home).filter { $0.paths == [shared.path] }
        #expect(found.count == 1 && found.first?.cleanup == Cleanup.none)
    }

    // MARK: - 第 4 轮审查（Codex，受审 467eeaa）

    @Test func 工作根设成cargo目录时_build下长得像项目的target也不列不删() {
        let root = home.appendingPathComponent(".cargo")
        t.file(".cargo/build/Cargo.toml")
        t.file(".cargo/build/target/debug/app", bytes: 100, modified: daysAgo(10))
        writeTag(".cargo/build/target/CACHEDIR.TAG")
        let run = quiet()
        run.on(0, "") { a, _ in a.contains("check-ignore") }
        let found = BuildScanner(home: home, workRoot: root, now: now, runner: run, minBytes: 0).scan()
        #expect(found.allSatisfy { $0.cleanup == Cleanup.none })
        let target = root.appendingPathComponent("build/target").path
        let g = SafetyGuard(home: home, workRoot: root)
        #expect(g.refusal(for: finding(target)) != nil)
        // worktree 那条规则也一样
        let wt = root.appendingPathComponent("build/.claude/worktrees/a/target").path
        #expect(g.refusal(for: finding(wt)) != nil)
        // 大小写换个写法也是同一个地方（macOS 默认不分大小写）
        for p in [".cargo/BUILD/target", ".Cargo/Build/postpane", ".CARGO/build"] {
            #expect(g.refusal(for: finding(home.appendingPathComponent(p).path)) != nil, "\(p)")
            #expect(BuildScanner.underShared(home.appendingPathComponent(p).path, home: home), "\(p)")
        }
    }

    @Test func 分组名写明是共用的_不说正在用() throws {
        make(at: daysAgo(30))
        let f = try #require(scan().first)
        #expect(f.category == Category.sharedBuild && f.category == "共用编译中间产物")
    }

    @Test func 不进每日记录_涨幅只由全盘盘点报一次() {
        make()
        let r = ScanReport(scannedAt: now, seconds: 0, disk: DiskStatus(totalBytes: 1 << 40, availableBytes: 1 << 35),
                           findings: scan(), downloadsBytes: nil, trashBytes: nil, needsAccess: [])
        let sample = Usage.sample(from: r)
        #expect(sample != nil && sample?.parts.keys.contains { $0.contains("共用") } == false)
        #expect(Usage.version == 2)
    }

    @Test func 安全门最前面就拒绝_任何清理方式都一样() {
        make()
        let g = SafetyGuard(home: home, workRoot: work)
        for cleanup in [Cleanup.trash, .remove, .command(["npm", "cache", "clean", "--force"])] {
            for cat in [Category.archive, Category.oldCopies, Category.idleProjectBuild] {
                let f = Finding(area: .hidden, category: cat, title: "x", detail: "", paths: [shared.path], bytes: 1,
                                risk: .confirm, suggested: true, cleanup: cleanup)
                #expect(g.refusal(for: f) == "共用编译目录只看不删", "\(cat) \(cleanup)")
            }
        }
    }

    // MARK: - 第 6 轮审查（Codex，受审 d7b7a0e）

    @Test func 路径换个写法也认得是同一个地方() throws {
        make()
        // 同一个目录的另一种写法：经过一个指向主目录的链接（真机上 /System/Volumes/Data/Users/… 和 /Users/… 是同一个目录，效果一样）
        let alias = t.url.appendingPathComponent("alias-home")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: home)
        for p in [alias.appendingPathComponent(".cargo/build/postpane").path,
                  alias.appendingPathComponent(".cargo/build/target").path,
                  alias.appendingPathComponent(".cargo/build").path] {
            #expect(BuildScanner.underShared(p, home: home), "\(p)")
            #expect(SafetyGuard(home: home, workRoot: work).refusal(for: finding(p)) != nil, "\(p)")
        }
        #expect(!BuildScanner.underShared(home.appendingPathComponent(".cargo/registry").path, home: home))
        #expect(!BuildScanner.underShared(work.appendingPathComponent("p/target").path, home: home))
    }

    @Test func 工作根设到cargo目录时_worktree规则认到的也不进预览() {
        let root = home.appendingPathComponent(".cargo")
        t.file(".cargo/build/Cargo.toml")
        t.file(".cargo/build/.claude/worktrees/wt/Cargo.toml")
        t.file(".cargo/build/.claude/worktrees/wt/target/debug/app", bytes: 100, modified: daysAgo(10))
        let report = Scan(home: home, workRoot: root, meta: FakeMetadata(), runner: healthyRunner(), memory: { nil }).run(now: now)
        #expect(!report.findings.contains { $0.cleanup != Cleanup.none && $0.paths.contains { $0.contains("/.cargo/build/") } })
    }
}
