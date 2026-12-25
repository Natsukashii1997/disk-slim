import Foundation
import Testing
@testable import DiskSlimCore

/// 多个工作目录共用的编译中间产物 `~/.cargo/build/<名字>`（issue #42）：没人在编译、没人打开着、2 小时没动过才能整个删（issue #56），
/// 这时也进自动清理（issue #62）。原来只展示不删，#44 修好后放开。
@Suite struct SharedBuildDirTests {
    let t = TempDir()
    var home: URL { t.url }
    var work: URL { t.url.appendingPathComponent("work") }
    var shared: URL { home.appendingPathComponent(".cargo/build/postpane") }

    func quiet() -> FakeRunner {
        let run = FakeRunner()
        run.on(0, "/usr/bin/login\n") { a, _ in a.first == "ps" }
        run.on(0, "p1\nn/usr/bin/login\n") { a, _ in a.first == "/usr/sbin/lsof" }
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
        t.setModified(t.url.appendingPathComponent("\(base)/debug/deps"), at)
        if tag { writeTag("\(base)/CACHEDIR.TAG") }
        return t.url.appendingPathComponent(base)
    }

    func scan(_ run: FakeRunner? = nil, workRoot: URL? = nil) -> [Finding] {
        BuildScanner(home: home, workRoot: workRoot ?? work, now: now, runner: run ?? quiet(), minBytes: 0).scan()
    }

    func finding(_ path: String, category: String = Category.idleProjectBuild) -> Finding {
        Finding(area: .hidden, category: category, title: "x", detail: "", paths: [path], bytes: 1,
                risk: .safe, suggested: true, cleanup: .remove)
    }

    @Test func 没在用_默认勾选_进自动清理() throws {
        make()
        let found = scan()
        let f = try #require(found.first)
        #expect(found.count == 1)
        #expect(f.paths == [shared.path])
        #expect(f.title == "postpane（共用）")
        #expect(friendlyName(f) == "编译文件 · postpane（共用）")
        #expect(f.bytes > 0)
        #expect(f.kind == .projectBuild)
        #expect(f.suggested && f.cleanup == .remove && f.risk == .confirm)
        #expect(f.bucket(now: now) == .picked)
        #expect(f.bucket(now: now, kept: true) == .keep)
        #expect(!f.irreplaceable)
        #expect(Alerts.autoCleanPicks(found).map(\.id) == found.map(\.id))
    }

    @Test func 选过留着_取消过勾选_不进自动清理() throws {
        make()
        let f = try #require(scan().first)
        #expect(Alerts.autoCleanPicks([f], unpicked: [f]).isEmpty)
        let d = Decisions(kept: [f.pathKey: Kept(at: now, bytes: f.bytes)])
        #expect(Alerts.autoCleanPicks(applyDecisions([f], d)).isEmpty)
        // 涨过 1 GB「留着」作废，面板上重新勾上再问；自动清理不问，照样不清
        let grown = Finding(area: f.area, category: f.category, title: f.title, detail: f.detail, paths: f.paths,
                            bytes: f.bytes + Decisions.regrowBytes + 1, risk: f.risk, suggested: true, cleanup: f.cleanup)
        let shown = applyDecisions([grown], d)
        #expect(!d.isKept(grown) && shown.allSatisfy(\.suggested))
        #expect(Alerts.autoCleanPicks(shown).count == 1, "不传决定就挡不住，所以应用里必须传")
        #expect(Alerts.autoCleanPicks(shown, decisions: d).isEmpty)
    }

    @Test func 需确认的只放行共用编译中间产物_别的分组仍不进自动清理() {
        func item(_ category: String, _ area: Area = .hidden, cleanup: Cleanup = .remove, risk: Risk = .confirm) -> Finding {
            Finding(area: area, category: category, title: "x", detail: "", paths: [shared.path], bytes: 1, risk: risk, suggested: true, cleanup: cleanup)
        }
        #expect(Alerts.autoCleanPicks([item(Category.sharedBuild)]).count == 1)
        let others = [Category.recentProjectBuild, Category.activeBuild, Category.backup, Category.vm, Category.testBrowser,
                      Category.oldCopies, Category.archive, Category.codexSubtasks, Category.packageCache]
        #expect(Alerts.autoCleanPicks(others.map { item($0) }).isEmpty)
        #expect(Alerts.autoCleanPicks([item(Category.sharedBuild, .downloads), item(Category.sharedBuild, cleanup: .none),
                                       item(Category.sharedBuild, risk: .readOnly)]).isEmpty)
    }

    @Test func 有别的编译产物时也照列_也进自动清理() {
        make(at: daysAgo(100))
        t.file("work/p/Cargo.toml")
        t.file("work/p/target/debug/app", bytes: 100, modified: daysAgo(10))
        writeTag("work/p/target/CACHEDIR.TAG")
        let found = scan().filter { $0.paths == [shared.path] }
        #expect(found.count == 1 && found.allSatisfy { $0.suggested && $0.cleanup == .remove })
        #expect(Alerts.autoCleanPicks(found).map(\.id) == found.map(\.id))
    }

    /// 在用、查不到、刚编译过：只列不勾，也清不了
    func expectBlocked(_ run: FakeRunner, _ why: String) {
        let f = scan(run).first
        #expect(f?.suggested == false && f?.cleanup == Cleanup.none && f?.detail.contains(why) == true, "\(why)：\(f?.detail ?? "没列")")
        #expect(BuildScanner.sharedBlockers(shared, runner: run, now: now) == [why])
        #expect(Alerts.autoCleanPicks(f.map { [$0] } ?? []).isEmpty, "在用的不进自动清理：\(why)")
    }

    @Test func 有编译程序在跑_不勾() {
        make()
        for line in ["/Users/x/.rustup/toolchains/stable/bin/cargo build", "rustc --crate-name a", "cargo test"] {
            let run = FakeRunner()
            run.on(0, "/usr/bin/login\n\(line)\n") { a, _ in a.first == "ps" }
            expectBlocked(run, "正在编译")
        }
    }

    @Test func cargo的锁被拿着_不勾() throws {
        make()
        let fd = open(shared.appendingPathComponent("debug/.cargo-build-lock").path, O_RDWR)
        try #require(fd >= 0 && flock(fd, LOCK_EX | LOCK_NB) == 0)
        defer { close(fd) }
        expectBlocked(quiet(), "正在编译")
    }

    @Test func 有程序打开着里面的文件_不勾() {
        make()
        let run = FakeRunner()
        run.on(0, "/usr/bin/login\n") { a, _ in a.first == "ps" }
        run.on(0, "n/usr/bin/login\nn\(shared.path)/debug/deps/libfoo.rlib\n") { a, _ in a.first == "/usr/sbin/lsof" }
        expectBlocked(run, "有程序打开着里面的文件")
    }

    @Test func 查不到就当在用() {
        make()
        let noPs = FakeRunner(), noLsof = FakeRunner()
        noPs.on(1, "") { a, _ in a.first == "ps" }
        noLsof.on(0, "/usr/bin/login\n") { a, _ in a.first == "ps" }
        noLsof.on(1, "") { a, _ in a.first == "/usr/sbin/lsof" }
        expectBlocked(noPs, "查不到有没有在编译")
        expectBlocked(noLsof, WorktreeScanner.unknownUse)
    }

    @Test func 两小时内编译过_看不出时间_不勾() throws {
        make(at: now.addingTimeInterval(-3600))
        expectBlocked(quiet(), WorktreeScanner.recentlyBuiltReason)
        try FileManager.default.removeItem(at: shared.appendingPathComponent("debug/deps"))
        t.file(".cargo/build/postpane/debug/x", bytes: 100)
        expectBlocked(quiet(), "看不出最后什么时候编译的")
    }

    // MARK: 安全门和清理

    func cleaner(_ run: FakeRunner? = nil) -> Cleaner {
        Scan(home: home, workRoot: work, meta: FakeMetadata(), runner: run ?? quiet(), memory: { nil }).cleaner()
    }

    @Test func 安全门只放行共用目录这一层_别的分类名混不进来() throws {
        make()
        make("notag", tag: false)
        let g = SafetyGuard(home: home, workRoot: work)
        #expect(g.refusal(for: finding(shared.path, category: Category.sharedBuild)) == nil)
        t.file("work/p/target/debug/app")
        writeTag("work/p/target/CACHEDIR.TAG")
        try FileManager.default.createSymbolicLink(at: home.appendingPathComponent(".cargo/build/link"), withDestinationURL: shared)
        for p in [".cargo/build", ".cargo", ".cargo/registry", ".cargo/build/postpane/debug", ".cargo/build/notag", ".cargo/build/link",
                  ".cargo/build/none", ".cargo/build/postpane/../postpane", ".cargo/BUILD/postpane", "work/p/target"] {
            #expect(g.refusal(for: finding(home.appendingPathComponent(p).path, category: Category.sharedBuild)) != nil, "\(p)")
        }
        for p in [".cargo/build/postpane", ".cargo/build", ".cargo", ".cargo/registry"] {
            #expect(g.refusal(for: finding(home.appendingPathComponent(p).path)) != nil, "\(p)")
        }
        #expect(SafetyGuard(home: home, workRoot: home).refusal(for: finding(shared.path)) != nil)
        let c = cleaner().clean([finding(shared.path)])
        #expect(c.items.first?.outcome == .failed)
        #expect(FileManager.default.fileExists(atPath: shared.appendingPathComponent("debug/deps/libfoo.rlib").path))
    }

    @Test func 从扫描到清理_整个删掉_旁边的不动() throws {
        make(at: Date().addingTimeInterval(-86_400))
        let other = make("other", at: Date())
        let found = BuildScanner(home: home, workRoot: work, now: Date(), runner: quiet(), minBytes: 0).scan().filter(\.suggested)
        #expect(found.map(\.paths) == [[shared.path]])
        let r = try #require(cleaner().clean(found).items.first)
        #expect(r.outcome == .done && r.freedBytes > 0, "\(r.message)")
        #expect(!FileManager.default.fileExists(atPath: shared.path))
        #expect(FileManager.default.fileExists(atPath: other.appendingPathComponent("debug/deps/libfoo.rlib").path))
    }

    @Test func 扫描后开始编译_又编译过_被打开_都不删() throws {
        make(at: Date().addingTimeInterval(-86_400))
        let f = finding(shared.path, category: Category.sharedBuild)
        let lib = shared.appendingPathComponent("debug/deps/libfoo.rlib")
        let compiling = FakeRunner(), opened = FakeRunner()
        compiling.on(0, "/usr/bin/login\ncargo build\n") { a, _ in a.first == "ps" }
        opened.on(0, "/usr/bin/login\n") { a, _ in a.first == "ps" }
        opened.on(0, "n/usr/bin/login\nn\(lib.path)\n") { a, _ in a.first == "/usr/sbin/lsof" }
        for run in [compiling, opened] { #expect(cleaner(run).clean([f]).items.first?.outcome == .skipped) }
        t.setModified(lib, Date())
        #expect(cleaner().clean([f]).items.first?.outcome == .skipped)
        #expect(FileManager.default.fileExists(atPath: lib.path))
    }

    @Test func 检查后被换成链接_不删别处() throws {
        make(at: Date().addingTimeInterval(-86_400))
        let build = home.appendingPathComponent(".cargo/build"), away = home.appendingPathComponent("away")
        t.file("elsewhere/postpane/keep.txt")
        var c = cleaner()
        c.aroundMovingItem = { step, _ in
            guard step == .before else { return }
            try? FileManager.default.moveItem(at: build, to: away)
            try? FileManager.default.createSymbolicLink(at: build, withDestinationURL: self.t.url.appendingPathComponent("elsewhere"))
        }
        let r = try #require(c.clean([finding(shared.path, category: Category.sharedBuild)]).items.first)
        #expect(r.outcome != .done, "\(r.message)")
        #expect(FileManager.default.fileExists(atPath: t.url.appendingPathComponent("elsewhere/postpane/keep.txt").path))
        #expect(FileManager.default.fileExists(atPath: away.appendingPathComponent("postpane/debug/deps/libfoo.rlib").path))
    }

    @Test func 旧增量缓存和整个目录一起清_先清缓存_两项都成() throws {
        let at = Date().addingTimeInterval(-86_400)
        make(at: at)
        let crate = ".cargo/build/postpane/debug/incremental/agent_hud_core-027kqlbdn6dtt"
        let session = "s-hp184a0xy0-007ia5l-2shg5fji7orhd2tdnfyp7e5k8"
        for f in ["\(session)/dep-graph.bin", "\(session)/02yd7up0wj5xn5zy1s5tk9fsj.o"] { t.file("\(crate)/\(f)", modified: at) }
        t.file("\(crate)/s-hp184a0xy0-007ia5l.lock", bytes: 0, modified: at)
        for d in ["\(crate)/\(session)", crate] { t.setModified(t.url.appendingPathComponent(d), at) }
        let found = BuildScanner(home: home, workRoot: work, now: Date(), runner: quiet(), minBytes: 0).scan().filter(\.suggested)
        #expect(Set(found.map(\.category)) == [Category.sharedBuild, Category.oldIncremental])
        // 清单里整个目录排在前面，也要先清缓存
        let items = cleaner().clean(found.sorted { a, _ in a.category == Category.sharedBuild }).items
        #expect(items.map(\.outcome) == [.done, .done], "\(items.map(\.message))")
        #expect(!FileManager.default.fileExists(atPath: shared.path))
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
        #expect(found.count == 1 && found.first?.cleanup == .remove)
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

    @Test func 别的分类_别的清理方式_安全门最前面就拒绝() {
        make()
        let g = SafetyGuard(home: home, workRoot: work)
        for cleanup in [Cleanup.trash, .remove, .command(["npm", "cache", "clean", "--force"])] {
            for cat in [Category.archive, Category.oldCopies, Category.idleProjectBuild] {
                let f = Finding(area: .hidden, category: cat, title: "x", detail: "", paths: [shared.path], bytes: 1,
                                risk: .confirm, suggested: true, cleanup: cleanup)
                #expect(g.refusal(for: f) == "共用编译目录不归这一类清", "\(cat) \(cleanup)")
            }
            if cleanup != .remove {
                let f = Finding(area: .hidden, category: Category.sharedBuild, title: "x", detail: "", paths: [shared.path], bytes: 1,
                                risk: .confirm, suggested: true, cleanup: cleanup)
                #expect(g.refusal(for: f) == "这一类只能直接删除")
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
