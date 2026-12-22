import Foundation
import Testing
@testable import DiskSlimCore

/// 项目主目录和 Sandbox 里的编译产物（issue #31）
@Suite struct BuildScannerTests {
    let t = TempDir()
    var work: URL { t.url.appendingPathComponent("work") }

    /// git 说「被忽略」、没有程序在跑
    func quiet() -> FakeRunner {
        let run = FakeRunner()
        run.on(0, "") { a, _ in a.contains("check-ignore") }
        run.on(0, "/usr/bin/login\n") { a, _ in a.first == "ps" }
        run.on(0, "n/usr/bin/login\n") { a, _ in a.first == "/usr/sbin/lsof" }
        return run
    }

    @discardableResult
    func build(_ base: String, _ dir: String = "target", manifest: String = "Cargo.toml", tag: Bool = true, at: Date = daysAgo(10)) -> URL {
        t.file("\(base)/\(manifest)")
        t.file("\(base)/\(dir)/debug/app", bytes: 100, modified: at)
        if tag { t.file("\(base)/\(dir)/CACHEDIR.TAG", modified: at) }
        t.setModified(t.url.appendingPathComponent("\(base)/\(dir)/debug"), at)
        t.setModified(t.url.appendingPathComponent("\(base)/\(dir)"), at)
        return t.url.appendingPathComponent("\(base)/\(dir)")
    }

    func scan(_ run: FakeRunner) -> [Finding] {
        BuildScanner(home: t.url, workRoot: work, now: now, runner: run, minBytes: 0).scan()
    }

    @Test func 主目录_worktree的swift产物_Sandbox两层都认得() {
        build("work/postpane")
        build("work/disk-slim", ".build", manifest: "Package.swift")
        build("work/disk-slim/.claude/worktrees/a", ".build", manifest: "Package.swift")
        build("Sandbox/2026-11-07-x")
        build("Sandbox/2026-11-07-x/repo")
        let found = scan(quiet())
        #expect(found.map(\.title) == ["disk-slim", "disk-slim · a", "postpane", "Sandbox · 2026-11-07-x", "Sandbox · 2026-11-07-x/repo"])
        #expect(found.allSatisfy { $0.category == Category.idleProjectBuild && $0.risk == .safe && $0.suggested && $0.cleanup == .remove })
        #expect(Alerts.autoCleanPicks(found).count == 5)
    }

    @Test func worktree的target不重复列() {
        build("work/p/.claude/worktrees/a")
        #expect(scan(quiet()).isEmpty)
    }

    @Test func 三天内编译过的勾上但不进自动清理_两小时内的不动() {
        build("work/recent", at: daysAgo(1))
        build("work/hot", at: now.addingTimeInterval(-3600))
        let r = Dictionary(uniqueKeysWithValues: scan(quiet()).map { ($0.title, $0) })
        #expect(r["recent"]?.suggested == true && r["recent"]?.risk == .confirm)
        #expect(r["hot"]?.suggested == false && r["hot"]?.cleanup == Cleanup.none)
        #expect(Alerts.autoCleanPicks(Array(r.values)).isEmpty)
    }

    @Test func 看不出是编译产物_被git跟踪_查不了git的都不删() {
        build("work/notag", tag: false)
        t.file("work/nomanifest/target/CACHEDIR.TAG", bytes: 100, modified: daysAgo(10))
        #expect(scan(quiet()).allSatisfy { !$0.suggested && $0.detail.contains("看不出是编译产物") })

        let t2 = BuildScannerTests()
        t2.build("work/p")
        for status: Int32 in [1, 124, 127] {
            let run = FakeRunner()
            run.on(status, "") { a, _ in a.contains("check-ignore") }
            run.on(0, "x\n") { a, _ in a.first == "ps" }
            run.on(0, "n/usr/bin/login\n") { a, _ in a.first == "/usr/sbin/lsof" }
            #expect(t2.scan(run).first?.suggested == false, "退出码 \(status)")
        }
        // 不在 git 仓库里的试验目录：有标记文件就算
        let run = FakeRunner()
        run.on(128, "") { a, _ in a.contains("check-ignore") }
        run.on(0, "x\n") { a, _ in a.first == "ps" }
        run.on(0, "n/usr/bin/login\n") { a, _ in a.first == "/usr/sbin/lsof" }
        #expect(t2.scan(run).first?.suggested == true)
    }

    @Test func 正在编译_从里面运行_查不到进程的不删() {
        let dir = build("work/p")
        let compiling = FakeRunner()
        compiling.on(0, "cargo build --manifest-path \(work.path)/p/Cargo.toml\n") { a, _ in a.first == "ps" }
        compiling.on(0, "") { a, _ in a.contains("check-ignore") }
        compiling.on(0, "n/usr/bin/login\n") { a, _ in a.first == "/usr/sbin/lsof" }
        #expect(scan(compiling).first?.detail.contains("正在编译") == true)

        let running = FakeRunner()
        running.on(0, "n\(dir.path)/debug/app\n") { a, _ in a.first == "/usr/sbin/lsof" }
        running.on(0, "x") { a, _ in a.first == "ps" }
        running.on(0, "") { a, _ in a.contains("check-ignore") }
        #expect(scan(running).first?.detail.contains("有程序从里面运行") == true)

        let blind = FakeRunner()
        blind.on(1, "") { a, _ in a.first == "ps" }
        blind.on(0, "") { a, _ in a.contains("check-ignore") }
        blind.on(0, "n/usr/bin/login\n") { a, _ in a.first == "/usr/sbin/lsof" }
        #expect(scan(blind).first?.suggested == false, "ps 失败时当作在用")
    }

    @Test func 主目录里有会话开着不算在用_只看产物目录本身() {
        build("work/p")
        let run = FakeRunner()
        run.on(0, "n\(work.path)/p\n") { a, _ in a.first == "/usr/sbin/lsof" }
        run.on(0, "claude --cwd \(work.path)/p\n") { a, _ in a.first == "ps" }
        run.on(0, "") { a, _ in a.contains("check-ignore") }
        #expect(scan(run).first?.suggested == true)
    }

    @Test func 符号链接一律不看() {
        let real = build("elsewhere/p")
        t.dir("work/p")
        t.file("work/p/Cargo.toml")
        try! FileManager.default.createSymbolicLink(at: work.appendingPathComponent("p/target"), withDestinationURL: real)
        #expect(scan(quiet()).isEmpty)
    }

    @Test func 安全核对只放行这几种位置() {
        let guardian = SafetyGuard(home: t.url, workRoot: work)
        func refused(_ path: String) -> Bool {
            guardian.refusal(for: Finding(area: .hidden, category: Category.idleProjectBuild, title: "t", detail: "", paths: [path],
                                          bytes: 1, risk: .safe, suggested: true, cleanup: .remove)) != nil
        }
        for ok in ["work/p/target", "work/p/.build", "work/p/.claude/worktrees/a/.build", "Sandbox/x/target", "Sandbox/x/repo/.build"] {
            let dir = String(ok.split(separator: "/").last!)
            build(String(ok.dropLast(dir.count + 1)), dir, manifest: dir == "target" ? "Cargo.toml" : "Package.swift")
            #expect(!refused(t.url.appendingPathComponent(ok).path), "\(ok)")
        }
        for bad in ["work/p", "work/p/src", "work/p/a/target", "work/target", "work/.x/target", "Sandbox/x", "Sandbox/target", "Sandbox/a/b/c/target",
                    "target", "Documents/p/target", "work/p/target/debug", "work/p/../p/target"] {
            #expect(refused(t.url.path + "/" + bad), "\(bad)")
        }
        // 位置对、但里面不是编译工具写的：一样拒绝
        t.file("work/q/Cargo.toml")
        t.file("work/q/target/important.txt")
        #expect(refused(t.url.appendingPathComponent("work/q/target").path))
    }

    /// 走完整条链：扫描 → 安全核对 → 执行前复核 → 删除。只删产物，代码还在
    @Test func 真的删掉_代码不动() {
        let dir = build("work/p")
        let src = t.file("work/p/src/main.rs")
        let scan = Scan(home: t.url, workRoot: work, meta: FakeMetadata(), runner: quiet())
        let finding = BuildScanner(home: t.url, workRoot: work, now: Date(), runner: quiet(), minBytes: 0).scan()
        let batch = scan.cleaner(sandbox: true).clean(finding)
        #expect(batch.items.map(\.outcome) == [.done], "\(batch.items.map(\.message))")
        #expect(!FileManager.default.fileExists(atPath: dir.path))
        #expect(FileManager.default.fileExists(atPath: src.path))
    }

    @Test func 扫描后又开始编译的不删() {
        let dir = build("work/p")
        let finding = scan(quiet())
        t.setModified(dir.appendingPathComponent("debug"), Date())
        let batch = Scan(home: t.url, workRoot: work, meta: FakeMetadata(), runner: quiet()).cleaner(sandbox: true).clean(finding)
        #expect(batch.items.first?.outcome == .skipped)
        #expect(FileManager.default.fileExists(atPath: dir.path))
    }
}
