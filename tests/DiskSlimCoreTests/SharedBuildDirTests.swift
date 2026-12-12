import Foundation
import Testing
@testable import DiskSlimCore

/// 多个工作目录共用的编译中间产物 `~/.cargo/build/<名字>`（issue #42）。
/// 命令行里看不到这个路径，所以有任何 cargo / rustc 在跑都当在编译；测试程序就在里面跑，打开着也算在用。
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

    @discardableResult
    func make(_ name: String = "postpane", tag: Bool = true, at: Date = daysAgo(10)) -> URL {
        let base = ".cargo/build/\(name)"
        t.file("\(base)/debug/deps/libfoo.rlib", bytes: 100, modified: at)
        t.file("\(base)/debug/.cargo-build-lock", bytes: 0, modified: at)
        if tag { t.file("\(base)/CACHEDIR.TAG", modified: at) }
        for d in ["\(base)/debug/deps", "\(base)/debug", base] { t.setModified(t.url.appendingPathComponent(d), at) }
        return t.url.appendingPathComponent(base)
    }

    func scan(_ run: FakeRunner) -> [Finding] {
        BuildScanner(home: home, workRoot: work, now: now, runner: run, minBytes: 0).scan()
    }

    func finding(_ path: String) -> Finding {
        Finding(area: .hidden, category: Category.idleProjectBuild, title: "x", detail: "", paths: [path], bytes: 1,
                risk: .safe, suggested: true, cleanup: .remove)
    }

    @Test func 闲置三天以上_安全默认勾选能自动清() throws {
        make()
        let found = scan(quiet())
        let f = try #require(found.first)
        #expect(found.count == 1)
        #expect(f.paths == [shared.path])
        #expect(f.title.contains("postpane"))
        #expect(f.category == Category.idleProjectBuild && f.risk == .safe && f.suggested && f.cleanup == .remove)
        #expect(Alerts.autoCleanPicks(found).count == 1)
    }

    @Test func 三天内的勾上但不进自动清理_两小时内的不动() {
        make("recent", at: daysAgo(1))
        make("hot", at: now.addingTimeInterval(-3600))
        let r = Dictionary(uniqueKeysWithValues: scan(quiet()).map { ($0.paths[0], $0) })
        let recent = r[home.appendingPathComponent(".cargo/build/recent").path]
        let hot = r[home.appendingPathComponent(".cargo/build/hot").path]
        #expect(recent?.suggested == true && recent?.risk == .confirm)
        #expect(hot?.suggested == false && hot?.cleanup == Cleanup.none)
        #expect(Alerts.autoCleanPicks(Array(r.values)).isEmpty)
    }

    @Test func 有cargo或rustc在跑_命令行里没有这个路径也当在编译() {
        make()
        for line in ["/Users/x/.cargo/bin/cargo test --workspace", "/Users/x/.rustup/toolchains/stable/bin/rustc --crate-name core"] {
            let run = FakeRunner()
            run.on(0, "/usr/bin/login\n\(line)\n") { a, _ in a.first == "ps" }
            run.on(0, "n/usr/bin/login\n") { a, _ in a.first == "/usr/sbin/lsof" }
            let f = scan(run).first
            #expect(f?.suggested == false && f?.detail.contains("正在编译") == true, "\(line)")
        }
    }

    @Test func 拿不到编译锁_当在编译() throws {
        let dir = make()
        let fd = open(dir.appendingPathComponent("debug/.cargo-build-lock").path, O_RDONLY)
        #expect(fd >= 0)
        #expect(flock(fd, LOCK_EX | LOCK_NB) == 0)
        defer { flock(fd, LOCK_UN); close(fd) }
        let f = scan(quiet()).first
        #expect(f?.suggested == false && f?.detail.contains("正在编译") == true)
    }

    @Test func 有程序从里面运行_比如正在跑的测试程序() {
        make()
        let run = FakeRunner()
        run.on(0, "/usr/bin/login\n") { a, _ in a.first == "ps" }
        run.on(0, "n/usr/bin/login\nn\(shared.path)/debug/deps/core-0123abcd\n") { a, _ in a.first == "/usr/sbin/lsof" }
        let f = scan(run).first
        #expect(f?.suggested == false && f?.detail.contains("有程序从里面运行") == true)
    }

    @Test func 查不到进程表或打开文件_当在用() {
        make()
        let noPs = FakeRunner()
        noPs.on(1, "") { a, _ in a.first == "ps" }
        noPs.on(0, "n/usr/bin/login\n") { a, _ in a.first == "/usr/sbin/lsof" }
        #expect(scan(noPs).first?.suggested == false)
        let noLsof = FakeRunner()
        noLsof.on(0, "/usr/bin/login\n") { a, _ in a.first == "ps" }
        noLsof.on(1, "") { a, _ in a.first == "/usr/sbin/lsof" }
        #expect(scan(noLsof).first?.suggested == false)
    }

    @Test func 没有编译工具的标记文件_不删() {
        make(tag: false)
        #expect(scan(quiet()).allSatisfy { !$0.suggested && $0.cleanup == Cleanup.none })
    }

    @Test func 隐藏名字和更深的子目录不列() {
        make(".hidden")
        t.file(".cargo/build/postpane/debug/CACHEDIR.TAG", modified: daysAgo(10))
        make()
        #expect(scan(quiet()).map(\.paths) == [[shared.path]])
    }

    @Test func 中间有符号链接_不列也删不了() throws {
        let real = t.url.appendingPathComponent("elsewhere")
        t.file("elsewhere/postpane/CACHEDIR.TAG", modified: daysAgo(10))
        t.file("elsewhere/postpane/debug/deps/x", bytes: 100, modified: daysAgo(10))
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".cargo"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: home.appendingPathComponent(".cargo/build"), withDestinationURL: real)
        #expect(scan(quiet()).isEmpty)
        #expect(SafetyGuard(home: home, workRoot: work).refusal(for: finding(shared.path)) != nil)
    }

    @Test func 安全门只放行这一层() {
        make()
        t.file(".cargo/registry/cache/CACHEDIR.TAG")
        let g = SafetyGuard(home: home, workRoot: work)
        #expect(g.refusal(for: finding(shared.path)) == nil)
        for p in [".cargo/build", ".cargo/registry", ".cargo/registry/cache", ".cargo/git", ".cargo/build/postpane/debug", ".cargo"] {
            #expect(g.refusal(for: finding(home.appendingPathComponent(p).path)) != nil, "\(p)")
        }
        make("notag", tag: false)
        #expect(g.refusal(for: finding(home.appendingPathComponent(".cargo/build/notag").path)) != nil)
    }

    @Test func 执行前复核_扫描后开始编译的不删() {
        make()
        let run = FakeRunner()
        run.on(0, "/usr/bin/login\n/Users/x/.cargo/bin/cargo build\n") { a, _ in a.first == "ps" }
        run.on(0, "n/usr/bin/login\n") { a, _ in a.first == "/usr/sbin/lsof" }
        let s = Scan(home: home, workRoot: work, meta: FakeMetadata(), runner: run)
        #expect(s.recheck(finding(shared.path)) != nil)
        #expect(Scan(home: home, workRoot: work, meta: FakeMetadata(), runner: quiet()).recheck(finding(shared.path)) == nil)
    }
}
