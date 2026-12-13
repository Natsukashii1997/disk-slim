import Foundation
import Testing
@testable import DiskSlimCore

/// 共用编译目录里 rustc 的旧增量编译缓存（issue #49）：6 小时以上没编译过、没在用、锁拿得到的才删，按句柄删、只删列目录时记下的
@Suite struct IncrementalCachesTests {
    let S = "s-hp184a0xy0-007ia5l-2shg5fji7orhd2tdnfyp7e5k8"
    let t = TempDir()
    var home: URL { t.url }
    var work: URL { t.url.appendingPathComponent("work") }
    var shared: URL { home.appendingPathComponent(".cargo/build/postpane") }
    var incremental: URL { shared.appendingPathComponent("debug/incremental") }

    func quiet() -> FakeRunner {
        let run = FakeRunner()
        run.on(0, "COMMAND\n/usr/bin/login\n") { a, _ in a.first == "ps" }
        run.on(0, "p1\nn/usr/bin/login\n") { a, _ in a.first == "/usr/sbin/lsof" }
        return run
    }

    func writeTag(_ base: URL = .init(fileURLWithPath: "")) {
        let u = shared.appendingPathComponent("CACHEDIR.TAG")
        try! FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
        try! Data((BuildScanner.cacheDirSignature + "\n# cargo\n").utf8).write(to: u)
    }

    /// 造一份 rustc 的增量缓存：`<crate>-<hash>/s-<时间>-<随机>-<哈希>/{dep-graph.bin, 02yd7up0wj5xn5zy1s5tk9fsj.o}` 和 `s-<时间>-<随机>.lock`，
    /// 所有层的修改时间都设成 `hours` 小时前（以 `base` 为准）
    @discardableResult
    func cache(_ name: String = "agent_hud_core-027kqlbdn6dtt", hours: Double, base: Date = now, bytes: Int = 8192,
               under dir: String = "debug/incremental", tag: Bool = true) -> URL {
        if tag { writeTag() }
        let crate = shared.appendingPathComponent("\(dir)/\(name)")
        let session = crate.appendingPathComponent("s-hp184a0xy0-007ia5l-2shg5fji7orhd2tdnfyp7e5k8")
        let at = base.addingTimeInterval(-hours * 3600)
        let files = [session.appendingPathComponent("dep-graph.bin"), session.appendingPathComponent("02yd7up0wj5xn5zy1s5tk9fsj.o"),
                     crate.appendingPathComponent("s-hp184a0xy0-007ia5l.lock")]
        try! FileManager.default.createDirectory(at: session, withIntermediateDirectories: true)
        for (i, f) in files.enumerated() { try! Data(count: i == 2 ? 0 : bytes).write(to: f) }
        for u in files + [session, crate] { t.setModified(u, at) }
        return crate
    }

    func scan(_ run: FakeRunner? = nil, at: Date = now) -> [Finding] {
        BuildScanner(home: home, workRoot: work, now: at, runner: run ?? quiet(), minBytes: 0).scan()
    }

    func old(_ found: [Finding]) -> Finding? { found.first { $0.kind == .incrementalCache } }

    func item(_ paths: [String]) -> Finding {
        Finding(area: .hidden, category: Category.oldIncremental, title: "x", detail: "", paths: paths, bytes: 1,
                risk: .safe, suggested: true, cleanup: .remove)
    }

    func cleaner(_ run: CommandRunner? = nil) -> Cleaner {
        Cleaner(safety: SafetyGuard(home: home, workRoot: work), runner: run ?? quiet(), log: .standard(home: home), recheck: { _ in nil })
    }

    /// 像 rustc 一样拿住锁文件（`flock` 排他）；返回句柄，关掉就放开
    func hold(_ lock: URL) throws -> Int32 {
        let fd = open(lock.path, O_RDWR)
        try #require(fd >= 0)
        try #require(flock(fd, LOCK_EX | LOCK_NB) == 0)
        return fd
    }

    /// 外层 `<crate>-<hash>` 还在、里面空了
    func onlyShell(_ crate: URL) -> Bool {
        (try? FileManager.default.contentsOfDirectory(atPath: crate.path))?.isEmpty == true
    }

    /// 暂存目录里留给人看的「没删完-…」
    func unfinished() -> [String] {
        let stage = home.appendingPathComponent("Library/Application Support/disk-slim/deleting/增量缓存")
        return ((try? FileManager.default.contentsOfDirectory(atPath: stage.path)) ?? []).filter { $0.hasPrefix("没删完-") }
    }

    // MARK: 认不认

    @Test func 六小时以上没动的列成一项_默认勾选进自动清理() throws {
        let a = cache(hours: 7)
        let b = cache("agent_hud_host-2v8yqqk5oh8uw", hours: 30, under: "aarch64-apple-darwin/debug/incremental")
        let f = try #require(old(scan()))
        #expect(Set(f.paths) == [a.path, b.path])
        #expect(f.category == Category.oldIncremental && f.risk == .safe && f.suggested && f.cleanup == .remove && f.area == .hidden)
        #expect(f.title.contains("postpane") && f.title.contains("2 份"), "\(f.title)")
        #expect(!Alerts.autoCleanPicks([f]).isEmpty, "进自动清理")
        #expect(!f.irreplaceable)
    }

    @Test func 共用目录那一项扣掉旧缓存() throws {
        cache(hours: 7, bytes: 1 << 20)
        let found = scan()
        let whole = try #require(found.first { $0.category == Category.sharedBuild })
        let part = try #require(old(found))
        #expect(part.bytes >= 2 << 20)
        #expect(whole.bytes + part.bytes == allocatedSize(shared), "两项加起来不重复算")
    }

    @Test func 六小时内编译过的不列() {
        cache(hours: 5)
        #expect(old(scan()) == nil)
        // 只有里面一个文件是新的也算
        let c = cache("agent_hud_l10n-1aaaaaaaaaaaa", hours: 9)
        t.setModified(c.appendingPathComponent("s-hp184a0xy0-007ia5l-2shg5fji7orhd2tdnfyp7e5k8/02yd7up0wj5xn5zy1s5tk9fsj.o"), now.addingTimeInterval(-3600))
        #expect(old(scan()) == nil)
    }

    @Test func 锁被编译器拿着的_扫描不碰锁_清理不删() throws {
        // 扫描不试锁（审查 #49 第 2 轮 P1-01），锁只在清理时拿
        let c = cache(hours: 9, base: Date())
        let fd = try hold(c.appendingPathComponent("s-hp184a0xy0-007ia5l.lock"))
        defer { close(fd) }
        #expect(old(scan(at: Date())) != nil)
        let r = try #require(cleaner().clean([item([c.path])]).items.first)
        #expect(r.outcome == .skipped, "\(r.message)")
        #expect(FileManager.default.fileExists(atPath: c.appendingPathComponent("\(S)/02yd7up0wj5xn5zy1s5tk9fsj.o").path))
    }

    @Test func 有程序打开着里面的文件不列_查不到也不列() {
        let c = cache(hours: 9)
        let run = FakeRunner()
        run.on(0, "COMMAND\nlogin\n") { a, _ in a.first == "ps" }
        run.on(0, "p1\nn\(c.path)/s-hp184a0xy0-007ia5l-2shg5fji7orhd2tdnfyp7e5k8/02yd7up0wj5xn5zy1s5tk9fsj.o\n") { a, _ in a.first == "/usr/sbin/lsof" }
        #expect(old(scan(run)) == nil)
        let broken = FakeRunner()
        broken.on(1, "") { a, _ in a.first == "/usr/sbin/lsof" }
        #expect(old(scan(broken)) == nil)
    }

    @Test func 形状不对的不认() throws {
        let a = cache(hours: 9)
        t.file(".cargo/build/postpane/debug/incremental/agent_hud_core-027kqlbdn6dtt/notes.txt", modified: now.addingTimeInterval(-9 * 3600))
        t.setModified(a, now.addingTimeInterval(-9 * 3600))
        cache("NotACrate", hours: 9)
        cache("agent_hud_hud-0aaaaaaaaaaaa", hours: 9, under: "debug/deps")
        let link = cache("agent_hud_host-3vvm9igmpaqo1", hours: 9, under: "elsewhere")
        try FileManager.default.createSymbolicLink(atPath: incremental.appendingPathComponent("agent_hud_host-3vvm9igmpaqo1").path,
                                                   withDestinationPath: link.path)
        #expect(old(scan()) == nil)
    }

    @Test func 没有cargo标记或上层是链接的不认() throws {
        cache(hours: 9, tag: false)
        #expect(old(scan()) == nil)
        // 共用目录里的 `debug` 换成指到外面的链接
        let t2 = TempDir()
        let outside = t2.url.appendingPathComponent("debug")
        try FileManager.default.createDirectory(at: outside.appendingPathComponent("incremental"), withIntermediateDirectories: true)
        writeTag()
        try FileManager.default.removeItem(at: shared.appendingPathComponent("debug"))
        try FileManager.default.createSymbolicLink(atPath: shared.appendingPathComponent("debug").path, withDestinationPath: outside.path)
        let ext = outside.appendingPathComponent("incremental/agent_hud_core-027kqlbdn6dtt/s-hp1-x")
        try FileManager.default.createDirectory(at: ext, withIntermediateDirectories: true)
        t2.file("debug/incremental/agent_hud_core-027kqlbdn6dtt/s-hp1.lock", bytes: 0, modified: now.addingTimeInterval(-9 * 3600))
        #expect(old(scan()) == nil)
    }

    @Test func 里面混着别的目录或怪名字的文件_不认() throws {
        // 不是 s- 开头的目录（审查前改坏检查：只靠类型判断兜不住）
        let a = cache(hours: 9)
        t.dir(".cargo/build/postpane/debug/incremental/agent_hud_core-027kqlbdn6dtt/precious", modified: now.addingTimeInterval(-9 * 3600))
        t.setModified(a, now.addingTimeInterval(-9 * 3600))
        #expect(old(scan()) == nil)
        // s- 开头、不是 .lock 的普通文件；.lock 结尾的却是目录
        try FileManager.default.removeItem(at: a.appendingPathComponent("precious"))
        t.file(".cargo/build/postpane/debug/incremental/agent_hud_core-027kqlbdn6dtt/s-notes", modified: now.addingTimeInterval(-9 * 3600))
        t.setModified(a, now.addingTimeInterval(-9 * 3600))
        #expect(old(scan()) == nil)
        try FileManager.default.removeItem(at: a.appendingPathComponent("s-notes"))
        t.dir(".cargo/build/postpane/debug/incremental/agent_hud_core-027kqlbdn6dtt/s-dir.lock", modified: now.addingTimeInterval(-9 * 3600))
        t.setModified(a, now.addingTimeInterval(-9 * 3600))
        #expect(old(scan()) == nil)
        let g = SafetyGuard(home: home, workRoot: work)
        #expect(g.refusal(for: item([a.path])) == nil, "安全门只看位置；样子由清理器按句柄再核")
        let r = try #require(cleaner().clean([item([a.path])]).items.first)
        #expect(r.outcome == .skipped, "\(r.message)")
        #expect(FileManager.default.fileExists(atPath: a.appendingPathComponent("s-dir.lock").path))
    }

    @Test func 安全检查_上层有链接或没有cargo标记的拒绝() throws {
        let g = SafetyGuard(home: home, workRoot: work)
        let t2 = TempDir()
        // 共用目录里的 debug 是指到外面的链接：路径字面上完全对得上
        writeTag()
        let outside = t2.url.appendingPathComponent("debug")
        let ext = outside.appendingPathComponent("incremental/agent_hud_core-027kqlbdn6dtt/s-hp1-x")
        try FileManager.default.createDirectory(at: ext, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: shared.appendingPathComponent("debug").path, withDestinationPath: outside.path)
        #expect(g.refusal(for: item([incremental.appendingPathComponent("agent_hud_core-027kqlbdn6dtt").path])) != nil)
        // 另一个共用目录没有 cargo 的标记
        let bare = t.dir(".cargo/build/other/debug/incremental/agent_hud_core-027kqlbdn6dtt/s-hp1-x").deletingLastPathComponent()
        #expect(g.refusal(for: item([bare.path])) != nil)
    }

    @Test func 扫描后有程序打开着里面的文件_不删() throws {
        let a = cache(hours: 9, base: Date())
        let run = FakeRunner()
        run.on(0, "COMMAND\nlogin\n") { a, _ in a.first == "ps" }
        run.on(0, "p1\nn\(a.path)/s-hp184a0xy0-007ia5l-2shg5fji7orhd2tdnfyp7e5k8/02yd7up0wj5xn5zy1s5tk9fsj.o\n") { a, _ in a.first == "/usr/sbin/lsof" }
        let r = try #require(cleaner(run).clean([item([a.path])]).items.first)
        #expect(r.outcome == .skipped, "\(r.message)")
        #expect(FileManager.default.fileExists(atPath: a.path))
    }

    @Test func 缺锁的会话_会话里有子目录_都不认() throws {
        // 审查 #49 第 1 轮 P1-01：名字像会话但没有锁、会话里多一层目录（深处刚写过）
        let a = cache(hours: 9, base: Date())
        try FileManager.default.removeItem(at: a.appendingPathComponent("s-hp184a0xy0-007ia5l.lock"))
        #expect(old(scan(at: Date())) == nil)
        var r = try #require(cleaner().clean([item([a.path])]).items.first)
        #expect(r.outcome == .skipped, "\(r.message)")
        let b = cache("agent_hud_host-2v8yqqk5oh8uw", hours: 9, base: Date())
        t.file(".cargo/build/postpane/debug/incremental/agent_hud_host-2v8yqqk5oh8uw/\(S)/data/diary.pdf", modified: Date())
        t.setModified(b.appendingPathComponent("\(S)/data"), Date().addingTimeInterval(-9 * 3600))
        t.setModified(b.appendingPathComponent(S), Date().addingTimeInterval(-9 * 3600))
        #expect(old(scan(at: Date())) == nil)
        r = try #require(cleaner().clean([item([b.path])]).items.first)
        #expect(r.outcome == .skipped, "\(r.message)")
        #expect(FileManager.default.fileExists(atPath: b.appendingPathComponent("\(S)/data/diary.pdf").path))
    }

    @Test func 删的时候整份被挪出共用目录_不再往下删() throws {
        // 审查 #49 第 1 轮 P1-03：手里的句柄跟着目录走了
        let a = cache(hours: 9, base: Date())
        let t2 = TempDir()
        let moved = t2.url.appendingPathComponent("keep")
        var c = cleaner()
        c.beforeRemovingCacheItem = { _, _ in try? FileManager.default.moveItem(at: a, to: moved) }
        let r = try #require(c.clean([item([a.path])]).items.first)
        #expect(r.outcome != .done, "\(r.message)")
        #expect(FileManager.default.fileExists(atPath: moved.appendingPathComponent("\(S)/02yd7up0wj5xn5zy1s5tk9fsj.o").path))
    }

    @Test func 核对后会话里多了文件_不删_原样放回() throws {
        // 审查 #49 第 1 轮 P1-03：检查后新加的文件不能跟着删；第 3 轮 P2-02：一个都没删时放回去，锁和会话照旧成对
        let a = cache(hours: 9, base: Date())
        var c = cleaner()
        c.beforeRemovingCacheItem = { _, _ in
            FileManager.default.createFile(atPath: a.appendingPathComponent("\(self.S)/new.txt").path, contents: Data("x".utf8))
        }
        let r = try #require(c.clean([item([a.path])]).items.first)
        #expect(r.outcome == .skipped, "\(r.message)")
        #expect(unfinished().isEmpty)
        for n in ["new.txt", "02yd7up0wj5xn5zy1s5tk9fsj.o", "dep-graph.bin"] {
            #expect(FileManager.default.fileExists(atPath: a.appendingPathComponent("\(S)/\(n)").path), "\(n)")
        }
        #expect(FileManager.default.fileExists(atPath: a.appendingPathComponent("s-hp184a0xy0-007ia5l.lock").path))
    }

    @Test func 选过留着的_组里多一份少一份还是留着() throws {
        // 审查 #49 第 1 轮 P1-05：按整组路径记，成员一变就认不出来了
        cache(hours: 9)
        cache("agent_hud_host-2v8yqqk5oh8uw", hours: 9)
        let first = try #require(old(scan()))
        var d = Decisions()
        d.kept[first.pathKey] = Kept(at: now, bytes: first.bytes)
        cache("agent_hud_l10n-1aaaaaaaaaaaa", hours: 9)
        let more = try #require(old(scan()))
        #expect(more.paths.count == 3)
        #expect(d.isKept(more), "多了一份")
        try FileManager.default.removeItem(at: incremental.appendingPathComponent("agent_hud_l10n-1aaaaaaaaaaaa"))
        try FileManager.default.removeItem(at: incremental.appendingPathComponent("agent_hud_host-2v8yqqk5oh8uw"))
        let fewer = try #require(old(scan()))
        #expect(fewer.paths.count == 1 && d.isKept(fewer), "少了一份")
        #expect(Alerts.autoCleanPicks(applyDecisions([fewer], d)).isEmpty)
    }

    @Test func 每日涨幅不算旧增量缓存() throws {
        // 审查 #49 第 1 轮 P2-04：份数一变标题就变，过了 6 小时也会凭空「涨」
        cache(hours: 9)
        let f = try #require(old(scan()))
        let r = ScanReport(scannedAt: now, seconds: 0, disk: DiskStatus(totalBytes: 100, availableBytes: 50), findings: [f],
                           downloadsBytes: nil, trashBytes: nil, needsAccess: [])
        let parts = try #require(Usage.sample(from: r)).parts
        #expect(!parts.keys.contains { $0.contains("增量") }, "\(parts)")
    }

    @Test func 外层目录留着_以免撞上刚开始的编译() throws {
        // 审查 #49 第 1 轮 P1-06
        let a = cache(hours: 9, base: Date())
        let r = try #require(cleaner().clean([item([a.path])]).items.first)
        #expect(r.outcome == .done, "\(r.message)")
        #expect(onlyShell(a))
    }

    @Test func 暂存目录别人能写或是链接_不删() throws {
        let a = cache(hours: 9, base: Date())
        let stage = t.dir("Library/Application Support/disk-slim/deleting/增量缓存")
        chmod(stage.path, 0o777)
        var r = try #require(cleaner().clean([item([a.path])]).items.first)
        #expect(r.outcome == .skipped, "\(r.message)")
        try FileManager.default.removeItem(at: stage)
        let t2 = TempDir()
        try FileManager.default.createSymbolicLink(atPath: stage.path, withDestinationPath: t2.url.path)
        r = try #require(cleaner().clean([item([a.path])]).items.first)
        #expect(r.outcome == .skipped, "\(r.message)")
        #expect(FileManager.default.fileExists(atPath: a.appendingPathComponent("\(S)/02yd7up0wj5xn5zy1s5tk9fsj.o").path))
    }

    /// 子进程看这把锁有没有人拿着（系统自带的 `lockf`，拿不到退出码 75）
    func lockedByOther(_ lock: URL) -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/lockf")
        p.arguments = ["-t", "0", lock.path, "true"]
        p.standardError = FileHandle.nullDevice
        try? p.run()
        p.waitUntilExit()
        return p.terminationStatus == 75
    }

    @Test func 清理拿着锁时同一进程扫描一遍_锁还在() throws {
        // 审查 #49 第 2 轮 P1-01：`fcntl` 锁按进程记，扫描打开再关掉锁文件会把清理的锁放掉
        let a = cache(hours: 9, base: Date())
        let lock = a.appendingPathComponent("s-hp184a0xy0-007ia5l.lock")
        var c = cleaner()
        var held: Bool?
        c.beforeRemovingCacheItem = { _, _ in
            _ = self.scan(at: Date())
            held = self.lockedByOther(lock)
        }
        let r = try #require(c.clean([item([a.path])]).items.first)
        #expect(held == true, "扫描之后子进程应当拿不到锁")
        #expect(r.outcome == .done, "\(r.message)")
    }

    @Test func 删的时候整个incremental被挪走_不再往下删() throws {
        // 审查 #49 第 2 轮 P1-02：只看最后两层认不出上面整层被挪走
        let a = cache(hours: 9, base: Date())
        let t2 = TempDir()
        let moved = t2.url.appendingPathComponent("incremental")
        var c = cleaner()
        c.beforeRemovingCacheItem = { _, _ in
            try? FileManager.default.moveItem(at: self.incremental, to: moved)
            try? FileManager.default.createDirectory(at: self.incremental.appendingPathComponent("agent_hud_core-027kqlbdn6dtt"), withIntermediateDirectories: true)
        }
        let r = try #require(c.clean([item([a.path])]).items.first)
        #expect(r.outcome != .done, "\(r.message)")
        #expect(FileManager.default.fileExists(atPath: moved.appendingPathComponent("agent_hud_core-027kqlbdn6dtt/\(S)/02yd7up0wj5xn5zy1s5tk9fsj.o").path))
    }

    @Test func 暂存目录上一层别人能写_不删() throws {
        // 审查 #49 第 2 轮 P1-03
        let a = cache(hours: 9, base: Date())
        let deleting = t.dir("Library/Application Support/disk-slim/deleting")
        chmod(deleting.path, 0o777)
        let r = try #require(cleaner().clean([item([a.path])]).items.first)
        #expect(r.outcome == .skipped, "\(r.message)")
        #expect(FileManager.default.fileExists(atPath: a.appendingPathComponent("\(S)/02yd7up0wj5xn5zy1s5tk9fsj.o").path))
    }

    @Test func 会话里不是编译产物的文件_不认() throws {
        // 审查 #49 第 2 轮 P1-05：名字、锁都对，里面却是别的东西
        let a = cache(hours: 9, base: Date())
        let session = a.appendingPathComponent(S)
        // 依赖图在，却混着别的文件
        t.file(".cargo/build/postpane/debug/incremental/agent_hud_core-027kqlbdn6dtt/\(S)/diary.pdf", modified: Date().addingTimeInterval(-9 * 3600))
        t.setModified(session, Date().addingTimeInterval(-9 * 3600))
        #expect(old(scan(at: Date())) == nil)
        // 只有编译产物、却没有依赖图的编完的会话也不认
        try FileManager.default.removeItem(at: session.appendingPathComponent("diary.pdf"))
        try FileManager.default.removeItem(at: session.appendingPathComponent("dep-graph.bin"))
        t.file(".cargo/build/postpane/debug/incremental/agent_hud_core-027kqlbdn6dtt/\(S)/0aaaaaaaaaaaaaaaaaaaaaaaaa.o", modified: Date().addingTimeInterval(-9 * 3600))
        t.setModified(session, Date().addingTimeInterval(-9 * 3600))
        #expect(old(scan(at: Date())) == nil)
        let r = try #require(cleaner().clean([item([a.path])]).items.first)
        #expect(r.outcome == .skipped, "\(r.message)")
        // 名字段长短不对的会话也不认
        #expect(IncrementalCaches.lockName(forSession: "s-a-b-2shg5fji7orhd2tdnfyp7e5k8") == nil)
        #expect(IncrementalCaches.lockName(forSession: "s-hp184a0xy0-007ia5l-c") == nil)
        #expect(IncrementalCaches.lockName(forSession: "s-hp184a0xy0-007ia5l-working") == "s-hp184a0xy0-007ia5l.lock")
    }

    @Test func 编到一半的working会话没有依赖图也认() throws {
        let a = cache(hours: 9, base: Date())
        let w = a.appendingPathComponent("s-hp186dnkir-1joab2x-working")
        t.file(".cargo/build/postpane/debug/incremental/agent_hud_core-027kqlbdn6dtt/s-hp186dnkir-1joab2x-working/0aaaaaaaaaaaaaaaaaaaaaaaaa.o", modified: Date().addingTimeInterval(-9 * 3600))
        t.file(".cargo/build/postpane/debug/incremental/agent_hud_core-027kqlbdn6dtt/s-hp186dnkir-1joab2x.lock", bytes: 0, modified: Date().addingTimeInterval(-9 * 3600))
        t.setModified(w, Date().addingTimeInterval(-9 * 3600)); t.setModified(a, Date().addingTimeInterval(-9 * 3600))
        #expect(old(scan(at: Date()))?.paths == [a.path])
        let r = try #require(cleaner().clean([item([a.path])]).items.first)
        #expect(r.outcome == .done, "\(r.message)")
        #expect(onlyShell(a))
    }

    @Test func 核对后文件原地改写过_不删() throws {
        // 审查 #49 第 2 轮 P1-06：名字和节点号都没变，内容变了
        let a = cache(hours: 9, base: Date())
        var c = cleaner()
        c.beforeRemovingCacheItem = { _, _ in
            let h = FileHandle(forWritingAtPath: a.appendingPathComponent("\(self.S)/02yd7up0wj5xn5zy1s5tk9fsj.o").path)!
            h.seekToEndOfFile(); h.write(Data("more".utf8)); try? h.close()
        }
        let r = try #require(c.clean([item([a.path])]).items.first)
        #expect(r.outcome == .skipped, "\(r.message)")
        #expect(unfinished().isEmpty)
        #expect(FileManager.default.fileExists(atPath: a.appendingPathComponent("\(S)/02yd7up0wj5xn5zy1s5tk9fsj.o").path), "原样放回")
    }

    @Test func 混进白名单外的文件或锁文件有内容_不认() throws {
        // 审查 #49 第 3 轮 P1-01：扩展名对、名字不是 rustc 写的
        let a = cache(hours: 9, base: Date())
        let old9 = Date().addingTimeInterval(-9 * 3600)
        for n in ["backup.bin", "private.o", "readme.rmeta"] {
            t.file(".cargo/build/postpane/debug/incremental/agent_hud_core-027kqlbdn6dtt/\(S)/\(n)", modified: old9)
            t.setModified(a.appendingPathComponent(S), old9)
            #expect(old(scan(at: Date())) == nil, "\(n)")
            let r = try #require(cleaner().clean([item([a.path])]).items.first)
            #expect(r.outcome == .skipped, "\(n)：\(r.message)")
            try FileManager.default.removeItem(at: a.appendingPathComponent("\(S)/\(n)"))
        }
        t.file(".cargo/build/postpane/debug/incremental/agent_hud_core-027kqlbdn6dtt/s-hp184a0xy0-007ia5l.lock", bytes: 12000, modified: old9)
        t.setModified(a.appendingPathComponent(S), old9)
        t.setModified(a, old9)
        #expect(old(scan(at: Date())) == nil, "锁文件有内容")
        let r = try #require(cleaner().clean([item([a.path])]).items.first)
        #expect(r.outcome == .skipped, "\(r.message)")
        #expect(IncrementalCaches.artifactName("metadata.rmeta") && IncrementalCaches.artifactName("dep-graph.part.bin")
                && IncrementalCaches.artifactName("02yd7up0wj5xn5zy1s5tk9fsj.o"))
    }

    @Test func 一份也没删时_说明按原因分别写() throws {
        // 审查 #49 第 3 轮 P3-02
        let a = cache(hours: 9, base: Date())
        t.setModified(a.appendingPathComponent("\(S)/02yd7up0wj5xn5zy1s5tk9fsj.o"), Date())
        let r = try #require(cleaner().clean([item([a.path])]).items.first)
        #expect(r.outcome == .skipped && r.message.contains("1 份"), "\(r.message)")
    }

    @Test func 放回前原来的锁不在了_留给人看不放回() throws {
        // 审查 #49 第 4 轮 P2-01：放回一个没有锁的会话，下次整份认不出来
        let a = cache(hours: 9, base: Date())
        var c = cleaner()
        c.beforeRemovingCacheItem = { _, _ in
            let h = FileHandle(forWritingAtPath: a.appendingPathComponent("\(self.S)/02yd7up0wj5xn5zy1s5tk9fsj.o").path)!
            h.seekToEndOfFile(); h.write(Data("more".utf8)); try? h.close()
            try? FileManager.default.moveItem(at: a.appendingPathComponent("s-hp184a0xy0-007ia5l.lock"), to: a.appendingPathComponent("s-hp184a0xy0-007ia5m.lock"))
        }
        let r = try #require(c.clean([item([a.path])]).items.first)
        #expect(r.outcome == .failed, "\(r.message)")
        #expect(unfinished().count == 1)
        #expect(!FileManager.default.fileExists(atPath: a.appendingPathComponent(S).path))
    }

    @Test func 删第一个文件就失败_原样放回并报失败() throws {
        // 审查 #49 第 4 轮 P2-02：真删不掉不能记成「又用上了」
        let a = cache(hours: 9, base: Date())
        let o = a.appendingPathComponent("\(S)/02yd7up0wj5xn5zy1s5tk9fsj.o")
        var c = cleaner()
        c.beforeRemovingCacheItem = { _, _ in _ = chflags(o.path, UInt32(UF_IMMUTABLE)) }
        let r = try #require(c.clean([item([a.path])]).items.first)
        _ = chflags(o.path, 0)
        #expect(r.outcome == .failed && r.message.contains("已原样放回"), "\(r.message)")
        #expect(FileManager.default.fileExists(atPath: o.path))
        #expect(unfinished().isEmpty)
    }

    @Test func 两个会话一个删完一个放回_不让人去看暂存目录() throws {
        // 审查 #49 第 4 轮 P3-01
        let a = cache(hours: 9, base: Date())
        let second = "s-hp185aaaaa-007ia5m-2shg5fji7orhd2tdnfyp7e5k9"
        let old9 = Date().addingTimeInterval(-9 * 3600)
        t.file(".cargo/build/postpane/debug/incremental/agent_hud_core-027kqlbdn6dtt/\(second)/dep-graph.bin", modified: old9)
        t.file(".cargo/build/postpane/debug/incremental/agent_hud_core-027kqlbdn6dtt/s-hp185aaaaa-007ia5m.lock", bytes: 0, modified: old9)
        t.setModified(a.appendingPathComponent(second), old9); t.setModified(a, old9)
        var c = cleaner()
        c.beforeRemovingCacheItem = { _, name in
            guard name == second else { return }
            FileManager.default.createFile(atPath: a.appendingPathComponent("\(second)/new.txt").path, contents: Data("x".utf8))
        }
        let r = try #require(c.clean([item([a.path])]).items.first)
        #expect(r.outcome == .done && r.message.contains("已原样放回") && !r.message.contains("要人看"), "\(r.message)")
        #expect(!FileManager.default.fileExists(atPath: a.appendingPathComponent(S).path))
        #expect(FileManager.default.fileExists(atPath: a.appendingPathComponent("\(second)/new.txt").path))
        #expect(unfinished().isEmpty)
    }

    @Test func 清理后共用目录的最后编译仍按编译产物算() throws {
        // 审查 #49 第 4 轮 P3-02：清理会刷新增量缓存外层目录的时间
        let a = cache(hours: 9, base: Date())
        let built = Date().addingTimeInterval(-10 * 86_400)
        t.file(".cargo/build/postpane/debug/deps/libfoo.rlib", modified: built)
        t.setModified(shared.appendingPathComponent("debug/deps"), built)
        let r = try #require(cleaner().clean([item([a.path])]).items.first)
        #expect(r.outcome == .done, "\(r.message)")
        let whole = try #require(scan(at: Date()).first { $0.category == Category.sharedBuild })
        #expect(whole.detail.contains(BeijingTime.monthDay(built)), "\(whole.detail)")
    }

    @Test func 后一个会话删不掉_放回后整项报失败() throws {
        // 审查 #49 第 5 轮 P2-01
        let a = cache(hours: 9, base: Date())
        let second = "s-hp185aaaaa-007ia5m-2shg5fji7orhd2tdnfyp7e5k9"
        let old9 = Date().addingTimeInterval(-9 * 3600)
        let g = t.file(".cargo/build/postpane/debug/incremental/agent_hud_core-027kqlbdn6dtt/\(second)/dep-graph.bin", modified: old9)
        t.file(".cargo/build/postpane/debug/incremental/agent_hud_core-027kqlbdn6dtt/s-hp185aaaaa-007ia5m.lock", bytes: 0, modified: old9)
        t.setModified(a.appendingPathComponent(second), old9); t.setModified(a, old9)
        var c = cleaner()
        c.beforeRemovingCacheItem = { _, name in if name == second { _ = chflags(g.path, UInt32(UF_IMMUTABLE)) } }
        let r = try #require(c.clean([item([a.path])]).items.first)
        _ = chflags(g.path, 0)
        #expect(r.outcome == .failed && r.message.contains("已原样放回") && !r.message.contains("要人看"), "\(r.message)")
        #expect(r.freedBytes > 0, "第一个会话删掉的照算")
        #expect(!FileManager.default.fileExists(atPath: a.appendingPathComponent(S).path))
        #expect(FileManager.default.fileExists(atPath: g.path))
        #expect(unfinished().isEmpty)
    }

    @Test func 最后编译不跟链接_没有deps时日期不明() throws {
        // 审查 #49 第 5 轮 P3-01 和 P3-02 残留
        writeTag()
        let t2 = TempDir()
        let elsewhere = t2.file("release/deps/libbar.rlib", modified: Date())
        _ = elsewhere
        try FileManager.default.createSymbolicLink(atPath: shared.appendingPathComponent("release").path, withDestinationPath: t2.url.appendingPathComponent("release").path)
        #expect(BuildScanner.sharedLastBuilt(shared) == nil, "链接那头的不算；没有 deps 时不退回去看整个目录")
        let built = Date().addingTimeInterval(-10 * 86_400)
        t.file(".cargo/build/postpane/debug/deps/libfoo.rlib", modified: built)
        t.setModified(shared.appendingPathComponent("debug/deps"), built)
        #expect(BuildScanner.sharedLastBuilt(shared).map { abs($0.timeIntervalSince(built)) < 2 } == true)
    }

    // MARK: 安全检查

    @Test func 安全检查只放行共用目录里incremental下的缓存() throws {
        let g = SafetyGuard(home: home, workRoot: work)
        let ok = cache(hours: 9)
        let triple = cache("agent_hud_host-2v8yqqk5oh8uw", hours: 9, under: "aarch64-apple-darwin/debug/incremental")
        #expect(g.refusal(for: item([ok.path, triple.path])) == nil)
        let deps = cache("agent_hud_hud-0aaaaaaaaaaaa", hours: 9, under: "debug/deps")
        for bad in [shared.path, incremental.path, deps.path, shared.appendingPathComponent("debug").path,
                    incremental.appendingPathComponent("agent_hud_core-027kqlbdn6dtt/../agent_hud_core-027kqlbdn6dtt").path,
                    t.file("work/p/target/debug/incremental/agent_hud_core-027kqlbdn6dtt/s-1.lock").deletingLastPathComponent().path] {
            #expect(g.refusal(for: item([bad])) != nil, "\(bad)")
        }
        #expect(g.refusal(for: item([ok.path, deps.path])) != nil, "一条不对整项拒绝")
        // 共用目录别的地方照旧只看不删
        let other = Finding(area: .hidden, category: Category.idleProjectBuild, title: "x", detail: "", paths: [ok.path], bytes: 1,
                            risk: .safe, suggested: true, cleanup: .remove)
        #expect(g.refusal(for: other) != nil)
    }

    // MARK: 清理

    @Test func 从扫描到清理_只删旧的_释放量不算还有别的链接的文件() throws {
        let a = cache(hours: 9, base: Date(), bytes: 1 << 20)
        let keep = cache("agent_hud_host-2v8yqqk5oh8uw", hours: 1, base: Date())
        // 02yd7up0wj5xn5zy1s5tk9fsj.o 在 deps 里还有一份硬链接：删了缓存这份不腾空间
        let deps = t.dir(".cargo/build/postpane/debug/deps").appendingPathComponent("02yd7up0wj5xn5zy1s5tk9fsj.o")
        try FileManager.default.linkItem(at: a.appendingPathComponent("s-hp184a0xy0-007ia5l-2shg5fji7orhd2tdnfyp7e5k8/02yd7up0wj5xn5zy1s5tk9fsj.o"), to: deps)
        let found = try #require(old(scan(at: Date())))
        #expect(found.paths == [a.path])
        #expect(found.bytes < 2 << 20, "估算只算删了能腾出来的：\(found.bytes)")
        let r = try #require(cleaner().clean([found]).items.first)
        #expect(r.outcome == .done, "\(r.message)")
        #expect(onlyShell(a), "外层目录留着，里面的会话和锁都删了")
        #expect(FileManager.default.fileExists(atPath: keep.path))
        #expect(FileManager.default.fileExists(atPath: deps.path), "deps 里的那份还在")
        #expect(r.freedBytes >= 1 << 20 && r.freedBytes < 2 << 20, "只算 dep-graph.bin 那 1 MB：\(r.freedBytes)")
    }

    @Test func 扫描后编译器又用上了_不删() throws {
        let a = cache(hours: 9, base: Date())
        let fd = try hold(a.appendingPathComponent("s-hp184a0xy0-007ia5l.lock"))
        defer { close(fd) }
        let r = try #require(cleaner().clean([item([a.path])]).items.first)
        #expect(r.outcome == .skipped, "\(r.message)")
        #expect(FileManager.default.fileExists(atPath: a.appendingPathComponent("s-hp184a0xy0-007ia5l-2shg5fji7orhd2tdnfyp7e5k8/02yd7up0wj5xn5zy1s5tk9fsj.o").path))
    }

    @Test func 扫描后又编译过_不删() throws {
        let a = cache(hours: 9, base: Date())
        t.setModified(a.appendingPathComponent("s-hp184a0xy0-007ia5l-2shg5fji7orhd2tdnfyp7e5k8/02yd7up0wj5xn5zy1s5tk9fsj.o"), Date())
        let r = try #require(cleaner().clean([item([a.path])]).items.first)
        #expect(r.outcome == .skipped, "\(r.message)")
        #expect(FileManager.default.fileExists(atPath: a.path))
    }

    @Test func 删的时候编译器新开了一份会话_新的不碰() throws {
        let a = cache(hours: 9, base: Date())
        var c = cleaner()
        var added = false
        c.beforeRemovingCacheItem = { _, _ in
            guard !added else { return }
            added = true
            self.t.file(".cargo/build/postpane/debug/incremental/agent_hud_core-027kqlbdn6dtt/s-hp9-new-working/dep-graph.part.bin")
            self.t.file(".cargo/build/postpane/debug/incremental/agent_hud_core-027kqlbdn6dtt/s-hp9-new.lock", bytes: 0)
        }
        let r = try #require(c.clean([item([a.path])]).items.first)
        #expect(added)
        #expect(r.outcome == .done, "\(r.message)")
        #expect(FileManager.default.fileExists(atPath: a.appendingPathComponent("s-hp9-new-working/dep-graph.part.bin").path))
        #expect(FileManager.default.fileExists(atPath: a.appendingPathComponent("s-hp9-new.lock").path))
        #expect(!FileManager.default.fileExists(atPath: a.appendingPathComponent("s-hp184a0xy0-007ia5l-2shg5fji7orhd2tdnfyp7e5k8").path))
    }

    @Test func 删的时候子目录被换成链接_外面的不碰() throws {
        let a = cache(hours: 9, base: Date())
        let t2 = TempDir()
        let precious = t2.file("precious/keep.txt", bytes: 100)
        let session = a.appendingPathComponent("s-hp184a0xy0-007ia5l-2shg5fji7orhd2tdnfyp7e5k8")
        var c = cleaner()
        var swapped = false
        c.beforeRemovingCacheItem = { _, name in
            guard !swapped, name == "s-hp184a0xy0-007ia5l-2shg5fji7orhd2tdnfyp7e5k8" else { return }
            swapped = true
            try? FileManager.default.moveItem(at: session, to: t2.url.appendingPathComponent("aside"))
            try? FileManager.default.createSymbolicLink(atPath: session.path, withDestinationPath: precious.deletingLastPathComponent().path)
        }
        let r = try #require(c.clean([item([a.path])]).items.first)
        #expect(swapped)
        #expect(r.outcome != .done, "\(r.message)")
        #expect(FileManager.default.fileExists(atPath: precious.path))
    }

    @Test func 删的时候整份被换成别的目录_不删() throws {
        let a = cache(hours: 9, base: Date())
        let t2 = TempDir()
        let c = Cleaner(safety: SafetyGuard(home: home, workRoot: work), runner: quiet(), log: .standard(home: home), recheck: { _ in
            try? FileManager.default.moveItem(at: a, to: t2.url.appendingPathComponent("aside"))
            self.t.file(".cargo/build/postpane/debug/incremental/agent_hud_core-027kqlbdn6dtt/precious.txt", bytes: 100)
            return nil
        })
        let r = try #require(c.clean([item([a.path])]).items.first)
        #expect(r.outcome != .done, "\(r.message)")
        #expect(FileManager.default.fileExists(atPath: a.appendingPathComponent("precious.txt").path))
    }

    @Test func 沙盒整次扫描再清理() throws {
        // 整次扫描只列 50 MB 以上的
        let a = cache(hours: 9, base: Date(), bytes: 26 << 20)
        let s = Scan(home: home, workRoot: work, meta: FakeMetadata(), runner: healthyRunner(quiet()), memory: { nil }, isolated: true)
        let found = s.run(now: Date()).findings.filter { $0.kind == .incrementalCache }
        #expect(found.count == 1 && found.first?.paths == [a.path])
        let batch = s.cleaner(sandbox: true).clean(found)
        #expect(batch.items.first?.outcome == .done, "\(batch.items.first?.message ?? "")")
        #expect(onlyShell(a))
    }
}
