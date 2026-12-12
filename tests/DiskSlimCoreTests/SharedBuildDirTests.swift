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
        if tag { writeTag("\(base)/CACHEDIR.TAG", at: at) }
        for d in ["\(base)/debug/deps", "\(base)/debug", base] { t.setModified(t.url.appendingPathComponent(d), at) }
        return t.url.appendingPathComponent(base)
    }

    /// cargo 写的标记文件：第一行是签名
    func writeTag(_ path: String, at: Date = daysAgo(10), text: String = BuildScanner.cacheDirSignature + "\n# This file is a cache directory tag created by cargo.\n") {
        let u = t.url.appendingPathComponent(path)
        try! FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try! Data(text.utf8).write(to: u)
        t.setModified(u, at)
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
        writeTag(".cargo/build/postpane/debug/CACHEDIR.TAG")
        make()
        #expect(scan(quiet()).map(\.paths) == [[shared.path]])
    }

    @Test func 中间有符号链接_不列也删不了() throws {
        let real = t.url.appendingPathComponent("elsewhere")
        writeTag("elsewhere/postpane/CACHEDIR.TAG")
        t.file("elsewhere/postpane/debug/deps/x", bytes: 100, modified: daysAgo(10))
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".cargo"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: home.appendingPathComponent(".cargo/build"), withDestinationURL: real)
        #expect(scan(quiet()).isEmpty)
        #expect(SafetyGuard(home: home, workRoot: work).refusal(for: finding(shared.path)) != nil)
    }

    @Test func 安全门只放行这一层() {
        make()
        writeTag(".cargo/registry/cache/CACHEDIR.TAG")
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

    // MARK: - 独立审查（Codex，受审 4ed3f83）提出的对抗用例

    @Test func 标记文件是目录_是链接_内容不对_都不认() {
        let g = SafetyGuard(home: home, workRoot: work)
        let asDir = make("asdir", tag: false)
        t.dir(".cargo/build/asdir/CACHEDIR.TAG", modified: daysAgo(10))
        let link = make("aslink", tag: false)
        writeTag("real-tag")
        try! FileManager.default.createSymbolicLink(at: link.appendingPathComponent("CACHEDIR.TAG"),
                                                    withDestinationURL: t.url.appendingPathComponent("real-tag"))
        let wrong = make("wrong", tag: false)
        writeTag(".cargo/build/wrong/CACHEDIR.TAG", text: "Signature: 0000\n")
        for dir in [asDir, link, wrong] {
            #expect(g.refusal(for: finding(dir.path)) != nil, "\(dir.lastPathComponent)")
        }
        #expect(scan(quiet()).allSatisfy { !$0.suggested })
    }

    @Test func 目录里有代码的不删() {
        let a = make("withgit")
        t.dir(".cargo/build/withgit/proj/.git", modified: daysAgo(10))
        let b = make("withmanifest")
        t.file(".cargo/build/withmanifest/Cargo.toml", modified: daysAgo(10))
        let g = SafetyGuard(home: home, workRoot: work)
        for dir in [a, b] { #expect(g.refusal(for: finding(dir.path)) != nil, "\(dir.lastPathComponent)") }
        #expect(scan(quiet()).allSatisfy { !$0.suggested })
    }

    @Test func 锁文件打不开_或者列不出来_都当在编译() throws {
        let dir = make()
        let lock = dir.appendingPathComponent("debug/.cargo-build-lock").path
        #expect(chmod(lock, 0o000) == 0)
        #expect(WorktreeScanner.cargoBusy(dir))
        #expect(chmod(lock, 0o600) == 0)
        #expect(!WorktreeScanner.cargoBusy(dir))
        let debug = dir.appendingPathComponent("debug").path
        #expect(chmod(debug, 0o000) == 0)
        defer { _ = chmod(debug, 0o755) }
        #expect(WorktreeScanner.cargoBusy(dir))
    }

    @Test func 名字带换行等字符的不列也删不了() {
        let odd = make("shared\ncache")
        make()
        #expect(scan(quiet()).map(\.paths) == [[shared.path]])
        #expect(SafetyGuard(home: home, workRoot: work).refusal(for: finding(odd.path)) != nil)
    }

    @Test func 别处长得像的不算共用目录() {
        // 工作根换成 nested/.cargo 时，nested/.cargo/build/target 长得像共用目录，但不在主目录下，要按项目编译产物的规矩（旁边没有 Cargo.toml，不认）
        let nested = t.url.appendingPathComponent("nested/.cargo")
        writeTag("nested/.cargo/build/target/CACHEDIR.TAG")
        t.file("nested/.cargo/build/target/debug/x", bytes: 100, modified: daysAgo(10))
        let path = nested.appendingPathComponent("build/target").path
        #expect(SafetyGuard(home: home, workRoot: nested).refusal(for: finding(path)) != nil)
        #expect(!BuildScanner.isShared(URL(fileURLWithPath: path), home: home))
    }

    /// 这把锁现在有没有被拿着（同一进程里另开一个描述符去抢，抢不到就是被拿着）
    static func held(_ path: String) -> Bool {
        let fd = open(path, O_RDONLY)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        if flock(fd, LOCK_EX | LOCK_NB) != 0 { return true }
        flock(fd, LOCK_UN)
        return false
    }

    func cleaner(_ run: FakeRunner) -> Cleaner {
        Cleaner(safety: SafetyGuard(home: home, workRoot: work), runner: run,
                trasher: FakeTrasher(dir: t.url.appendingPathComponent("Trash")), log: .standard(home: home))
    }

    @Test func 拿到锁以后发现开始编译了_这次不删() {
        let dir = make()
        let lock = dir.appendingPathComponent("debug/.cargo-build-lock").path
        let run = FakeRunner()
        // 清理器拿着锁的时候看进程表，才看得到正在编译：第二次查进程挪到拿锁之前，这条就会变红（审查第 2 轮 P3）
        run.on(0, "/usr/bin/login\n/Users/x/.cargo/bin/cargo build\n") { a, _ in a.first == "ps" && Self.held(lock) }
        run.on(0, "/usr/bin/login\n") { a, _ in a.first == "ps" }
        run.on(0, "n/usr/bin/login\n") { a, _ in a.first == "/usr/sbin/lsof" }
        #expect(cleaner(run).clean([finding(dir.path)]).items.first?.outcome == .skipped)
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("debug/deps/libfoo.rlib").path))
        #expect(cleaner(quiet()).clean([finding(dir.path)]).items.first?.outcome == .done)
        #expect(!FileManager.default.fileExists(atPath: dir.path))
    }

    // MARK: - 第 2 轮审查（Codex，受审 879988f）

    @Test func 真实的共用目录结构照认() {
        let dir = make()
        t.file(".cargo/build/postpane/.rustc_info.json")
        t.dir(".cargo/build/postpane/tmp")
        t.dir(".cargo/build/postpane/debug/.fingerprint")
        t.file(".cargo/build/postpane/debug/agent-hud-engine", bytes: 100)
        t.file(".cargo/build/postpane/debug/postpane-build.txt")
        writeTag(".cargo/build/postpane/aarch64-apple-darwin/CACHEDIR.TAG")
        t.file(".cargo/build/postpane/aarch64-apple-darwin/release/.cargo-build-lock")
        t.dir(".cargo/build/postpane/release/.fingerprint")
        #expect(BuildScanner.sharedLooksLikeBuild(dir))
        #expect(SafetyGuard(home: home, workRoot: work).refusal(for: finding(dir.path)) == nil)
    }

    @Test func 多出不认识的东西_大小写换写法_藏在配置目录里_都不认() {
        let g = SafetyGuard(home: home, workRoot: work)
        let extra = make("extra")
        t.dir(".cargo/build/extra/Experiment/src")
        let upper = make("upper")
        t.file(".cargo/build/upper/debug/CARGO.TOML")
        let git = make("git")
        t.dir(".cargo/build/git/debug/.GIT")
        let file = make("file")
        t.file(".cargo/build/file/notes.txt")
        let triple = make("triple")
        writeTag(".cargo/build/triple/aarch64-apple-darwin/CACHEDIR.TAG")
        t.dir(".cargo/build/triple/aarch64-apple-darwin/myproj/src")
        for dir in [extra, upper, git, file, triple] {
            #expect(!BuildScanner.sharedLooksLikeBuild(dir), "\(dir.lastPathComponent)")
            #expect(g.refusal(for: finding(dir.path)) != nil, "\(dir.lastPathComponent)")
        }
    }

    @Test func 顶层目录是链接_不跟着走() throws {
        let dir = make("linked", tag: true)
        try FileManager.default.removeItem(at: dir.appendingPathComponent("debug"))
        t.file("outside/debug/.cargo-build-lock")
        try FileManager.default.createSymbolicLink(at: dir.appendingPathComponent("debug"), withDestinationURL: t.url.appendingPathComponent("outside/debug"))
        #expect(!BuildScanner.sharedLooksLikeBuild(dir))
    }

    @Test func Swift的build目录_有读不了的子目录也不算在编译() {
        t.file("work/app/Package.swift")
        let build = t.dir("work/app/.build")
        t.file("work/app/.build/checkouts/dep/x")
        let sub = t.url.appendingPathComponent("work/app/.build/checkouts").path
        #expect(chmod(sub, 0o000) == 0)
        defer { _ = chmod(sub, 0o755) }
        #expect(!WorktreeScanner.cargoBusy(build))
    }

    @Test func 主目录和工作根是同一个_扫描和安全门一致() {
        let dir = make()
        let g = SafetyGuard(home: home, workRoot: home)
        #expect(g.refusal(for: finding(dir.path)) == nil)
        let listed = BuildScanner(home: home, workRoot: home, now: now, runner: quiet(), minBytes: 0).scan().filter { $0.paths == [dir.path] }
        #expect(listed.first?.suggested == true)
    }

    @Test func cargo的包缓存锁被占着_这次不删() {
        let dir = make()
        t.file(".cargo/.package-cache")
        let fd = open(home.appendingPathComponent(".cargo/.package-cache").path, O_RDONLY)
        #expect(flock(fd, LOCK_EX | LOCK_NB) == 0)
        #expect(cleaner(quiet()).clean([finding(dir.path)]).items.first?.outcome == .skipped)
        #expect(FileManager.default.fileExists(atPath: dir.path))
        flock(fd, LOCK_UN); close(fd)
        #expect(cleaner(quiet()).clean([finding(dir.path)]).items.first?.outcome == .done)
    }
}
