import Foundation

/// worktree `target/` 以外的编译产物（issue #31）：项目主目录的 `target/`、`.build/`，worktree 里的 `.build/`，
/// 以及 `~/Sandbox` 往下两层里的。2026-12-10 驿窗主目录的 `target/` 有 22 GB，静置十天，扫描一句没提。
///
/// 只删编译产物这一个目录，代码和没提交的改动都不碰。三条都满足才算：
/// - 是编译产物：有对应的清单文件（`Cargo.toml` / `Package.swift`），目录里有工具写的 `CACHEDIR.TAG`，并且 git 没有跟踪它；
/// - 没在用：没在编译、没有程序从里面运行、2 小时内没编译过；
/// - 一路没有符号链接。
/// 静置 3 天以上的算闲置：安全、默认勾选、可以自动清理。3 天内的还在做：默认勾选，但标需确认、不进自动清理
/// （和没合并的 worktree 同一个口径，2026-11-18 常浩定，issue #4）。
public struct BuildScanner {
    /// 一种编译产物
    struct Tool {
        let dir: String
        let manifest: String
        /// 这些程序的命令行里出现了产物路径或项目路径，就当正在编译
        let compilers: [String]
    }

    static let tools = [
        Tool(dir: "target", manifest: "Cargo.toml", compilers: ["cargo", "rustc", "tauri"]),
        Tool(dir: ".build", manifest: "Package.swift", compilers: ["swift-build", "swift-test", "swift-package", "swift-run", "swiftc", "swift-frontend"]),
    ]

    public static let idleSeconds: TimeInterval = 3 * 86_400

    let home: URL
    let workRoot: URL
    let now: Date
    let runner: CommandRunner
    let sizeOf: (URL) -> Int64
    let minBytes: Int64

    public init(home: URL, workRoot: URL, now: Date, runner: CommandRunner, minBytes: Int64 = 50 * 1_048_576,
                sizeOf: @escaping (URL) -> Int64 = allocatedSize) {
        self.home = home
        self.workRoot = workRoot
        self.now = now
        self.runner = runner
        self.minBytes = minBytes
        self.sizeOf = sizeOf
    }

    static func sandbox(_ home: URL) -> URL { home.appendingPathComponent("Sandbox") }

    public func scan() -> [Finding] {
        let candidates = self.candidates()
        if candidates.isEmpty { return [] }
        let processes = runner.run(["ps", "-axo", "command"], cwd: nil)
        let open = WorktreeScanner.openPaths(runner)
        return candidates.compactMap { label, dir in
            let bytes = sizeOf(dir)
            if bytes < minBytes { return nil }
            var reasons = Self.blockers(dir, runner: runner, openPaths: open, processes: processes.output, now: now)
            // 进程表读不到就不知道有没有在编译：当作在用（L-19）
            if processes.status != 0 || processes.output.isEmpty { reasons.append("查不到有没有在编译") }
            let last = WorktreeScanner.lastBuilt(dir)
            let built = last.map(BeijingTime.monthDay) ?? "日期不明"
            if !reasons.isEmpty {
                return Finding(area: .hidden, category: Category.blockedProjectBuild, title: label, detail: reasons.joined(separator: "；"),
                               paths: [dir.path], bytes: bytes, risk: .safe, suggested: false, cleanup: .none)
            }
            let idle = last.map { now.timeIntervalSince($0) >= Self.idleSeconds } ?? false
            return Finding(area: .hidden, category: idle ? Category.idleProjectBuild : Category.recentProjectBuild, title: label,
                           detail: "最后编译 \(built)，代码不动；下次编译会从头来，慢几分钟",
                           paths: [dir.path], bytes: bytes, risk: idle ? .safe : .confirm, suggested: true, cleanup: .remove)
        }
    }

    /// 要看的目录：名字 → 产物目录。worktree 里的 `target/` 归 `WorktreeScanner`（它还要看 PR 合没合），这里不重复列
    private func candidates() -> [(String, URL)] {
        var list: [(String, URL)] = []
        func add(_ base: URL, _ label: String, under root: URL, only: String? = nil) {
            for tool in Self.tools where only == nil || only == tool.dir {
                let dir = base.appendingPathComponent(tool.dir)
                var isDir: ObjCBool = false
                guard FileManager.default.fileExists(atPath: dir.path, isDirectory: &isDir), isDir.boolValue,
                      !hasSymlink(dir.path, under: root) else { continue }
                list.append((label, dir))
            }
        }
        for project in Self.subdirs(workRoot) {
            add(project, project.lastPathComponent, under: workRoot)
            for wt in Self.subdirs(project.appendingPathComponent(".claude/worktrees")) {
                add(wt, "\(project.lastPathComponent) · \(wt.lastPathComponent)", under: workRoot, only: ".build")
            }
        }
        let sandbox = Self.sandbox(home)
        for top in Self.subdirs(sandbox) {
            add(top, "Sandbox · \(top.lastPathComponent)", under: home)
            // 往下一层也看：`Sandbox/<日期>-<主题>/<克隆的仓库>`。编译产物自己的子目录不看
            for sub in Self.subdirs(top) where !Self.tools.contains(where: { $0.dir == sub.lastPathComponent }) {
                add(sub, "Sandbox · \(top.lastPathComponent)/\(sub.lastPathComponent)", under: home)
            }
        }
        return list
    }

    private static func subdirs(_ dir: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? [])
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// 不能删的原因，空表示能删。扫描时和执行前复核都用
    static func blockers(_ dir: URL, runner: CommandRunner, openPaths: [String]?, processes: String, now: Date) -> [String] {
        guard let tool = tools.first(where: { $0.dir == dir.lastPathComponent }) else { return ["不认识的目录"] }
        let base = dir.deletingLastPathComponent()
        var reasons: [String] = []
        if !looksLikeBuild(dir) { reasons.append("看不出是编译产物") }
        // 0：被忽略；128：不在 git 仓库里（随手建的试验目录），但仓库坏了也是 128，上面哪一层有 `.git` 就算查不了。
        // 其余（1：没被忽略；124、127：查不了）都不删
        let ignored = runner.run(["git", "--no-optional-locks", "-C", base.path, "check-ignore", "-q", tool.dir + "/"], cwd: nil).status
        if ignored != 0 && (ignored != 128 || insideRepo(base)) { reasons.append("\(tool.dir) 没被 git 忽略，或查不了") }
        guard let open = openPaths else { return reasons + [WorktreeScanner.unknownUse] }
        func opened(_ u: URL) -> Bool {
            let prefixes = [u.path, u.resolvingSymlinksInPath().path]
            return open.contains { p in prefixes.contains { p == $0 || p.hasPrefix($0 + "/") } }
        }
        if WorktreeScanner.cargoBusy(dir) || compiling(base, dir, tool, processes: processes)
            // 刚启动的 swift build 命令行里没有路径、也还没写文件：有编译程序在跑、又有程序的工作目录在这个项目里，就当是它
            || (opened(base) && processes.split(separator: "\n").contains { line in tool.compilers.contains { WorktreeScanner.runs(line, $0) } }) {
            reasons.append("正在编译")
        }
        if opened(dir) { reasons.append("有程序从里面运行") }
        if let why = lockReason(base, runner: runner) { reasons.append(why) }
        if WorktreeScanner.recentlyBuilt(dir, now: now) { reasons.append(WorktreeScanner.recentlyBuiltReason) }
        return reasons
    }

    private static func insideRepo(_ dir: URL) -> Bool {
        var u = dir.standardizedFileURL
        while u.path != "/" {
            if FileManager.default.fileExists(atPath: u.appendingPathComponent(".git").path) { return true }
            u.deleteLastPathComponent()
        }
        return false
    }

    /// 被 git 锁住的 worktree：里面的 `.build/` 和 `target/` 一个口径，都不动
    private static func lockReason(_ base: URL, runner: CommandRunner) -> String? {
        let c = base.pathComponents
        guard c.count > 4, c[c.count - 2] == "worktrees", c[c.count - 3] == ".claude" else { return nil }
        let project = base.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        guard let locked = WorktreeScanner.lockedWorktrees(project, runner: runner) else { return "查不到 worktree 锁没锁" }
        return (locked[base.path] ?? locked[base.resolvingSymlinksInPath().path]).map { $0.isEmpty ? "worktree 被锁住了" : "worktree 被锁住了（\($0)）" }
    }

    /// 旁边有清单文件，里面有编译工具写的 `CACHEDIR.TAG`（cargo 和 SwiftPM 都写）
    static func looksLikeBuild(_ dir: URL) -> Bool {
        guard let tool = tools.first(where: { $0.dir == dir.lastPathComponent }) else { return false }
        return [dir.deletingLastPathComponent().appendingPathComponent(tool.manifest), dir.appendingPathComponent("CACHEDIR.TAG")]
            .allSatisfy { FileManager.default.fileExists(atPath: $0.path) }
    }

    private static func compiling(_ base: URL, _ dir: URL, _ tool: Tool, processes: String) -> Bool {
        processes.split(separator: "\n").contains { line in
            tool.compilers.contains { line.contains($0) }
                && [base.path, base.resolvingSymlinksInPath().path].contains { WorktreeScanner.mentions(String(line), $0) }
        }
    }

    /// 这个路径是不是本扫描器会列的位置（只看位置；`SafetyGuard` 另外还要 `looksLikeBuild`）
    static func allows(_ path: String, home: URL, workRoot: URL) -> Bool {
        func rest(_ root: URL) -> [String]? {
            let p = URL(fileURLWithPath: path).standardizedFileURL.pathComponents, r = root.standardizedFileURL.pathComponents
            return p.count > r.count && Array(p.prefix(r.count)) == r ? Array(p.dropFirst(r.count)) : nil
        }
        let names = Set(tools.map(\.dir))
        if let c = rest(workRoot) {
            if c.count == 2 { return names.contains(c[1]) && !c[0].hasPrefix(".") }
            return c.count == 5 && c[1] == ".claude" && c[2] == "worktrees" && c[4] == ".build" && !c[0].hasPrefix(".") && !c[3].hasPrefix(".")
        }
        if let c = rest(sandbox(home)), (2...3).contains(c.count), let last = c.last {
            return names.contains(last) && c.dropLast().allSatisfy { !$0.hasPrefix(".") && !names.contains($0) }
        }
        return false
    }
}
