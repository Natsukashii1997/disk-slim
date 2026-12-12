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
        #expect(f.title == "postpane · 共用编译中间产物")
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

    // MARK: - 锁（审查提出：查不到当在用，L-19）

    @Test func target的锁文件打不开_或者列不出来_都当在编译() {
        t.file("work/p/Cargo.toml")
        t.file("work/p/target/debug/.cargo-lock")
        let target = t.url.appendingPathComponent("work/p/target")
        let lock = target.appendingPathComponent("debug/.cargo-lock").path
        #expect(!WorktreeScanner.cargoBusy(target))
        #expect(chmod(lock, 0o000) == 0)
        #expect(WorktreeScanner.cargoBusy(target))
        #expect(chmod(lock, 0o600) == 0)
        let debug = target.appendingPathComponent("debug").path
        #expect(chmod(debug, 0o000) == 0)
        defer { _ = chmod(debug, 0o755) }
        #expect(WorktreeScanner.cargoBusy(target))
    }

    @Test func 不是target的目录_有读不了的子目录照旧不算在编译() {
        // Swift 的 .build、归档、应用缓存：没有 cargo 锁，列不出照旧忽略，不挡原有的「恢复权限再删」
        for name in ["app/.build", "archive/old"] {
            let dir = t.dir("work/\(name)")
            t.file("work/\(name)/sub/x")
            let sub = dir.appendingPathComponent("sub").path
            #expect(chmod(sub, 0o000) == 0)
            #expect(!WorktreeScanner.cargoBusy(dir), "\(name)")
            _ = chmod(sub, 0o755)
        }
    }
}
