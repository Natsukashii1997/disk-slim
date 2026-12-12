import Foundation

/// worktree `target/` 以外的编译产物（issue #31）：项目主目录的 `target/`、`.build/`，worktree 里的 `.build/`，
/// 以及 `~/Sandbox` 往下两层里的。2026-12-10 驿窗主目录的 `target/` 有 22 GB，静置十天，扫描一句没提。
/// 还有多个工作目录共用的编译中间产物 `~/.cargo/build/<名字>`（cargo 的 `build.build-dir`，issue #42）：
/// 它不叫 `target`、旁边没有清单文件、不在 git 仓库里，命令行里也看不到它，所以另一套判断，见 `sharedBlockers`。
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

    /// 共用编译中间产物放在这里，一个名字一个目录（issue #42）
    static func sharedRoot(_ home: URL) -> URL { home.appendingPathComponent(".cargo/build") }

    /// 共用目录：正好是这个用户 `~/.cargo/build` 下一层，名字只含字母、数字和 `.` `_` `-`、不以 `.` 开头。
    /// 绑死主目录，不按形状认：别处的 `…/.cargo/build/x` 不算（审查 #42 P2）
    static func isShared(_ dir: URL, home: URL) -> Bool {
        let d = dir.standardizedFileURL
        return d.deletingLastPathComponent().path == sharedRoot(home).standardizedFileURL.path && safeName(d.lastPathComponent)
    }

    /// 名字里不能有换行等字符：`lsof` 会转义它们，比对打开的文件时就认不出来了（审查 #42 P2）
    static func safeName(_ name: String) -> Bool {
        !name.isEmpty && !name.hasPrefix(".")
            && name.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) && $0.isASCII || "._-".unicodeScalars.contains($0) }
    }

    /// cargo 写的 `CACHEDIR.TAG` 第一行
    static let cacheDirSignature = "Signature: 8a477f597d28d172789f06886806bc55"

    /// 共用目录像不像编译产物（审查 #42 两轮 P1）。反过来认：只许出现 cargo 自己会建的东西，多出任何别的都不认、不删。
    /// - `CACHEDIR.TAG` 是普通文件（不跟随链接打开），前 4 KB 以 cargo 的签名开头；
    /// - 顶层只许有 `CACHEDIR.TAG`、`.rustc_info.json`、`tmp`、`doc`、`package`、`debug`、`release`、平台目录（如 `aarch64-apple-darwin`）；
    ///   名字不分大小写比（macOS 默认不分大小写）；目录必须是真目录，不是链接；
    /// - `debug`、`release` 和平台目录下的配置目录里要有 cargo 的记号（`.fingerprint` 或锁文件），不许有 `.git`、`Cargo.toml`。
    static func sharedLooksLikeBuild(_ dir: URL) -> Bool {
        guard tagIsCargo(dir.appendingPathComponent("CACHEDIR.TAG")) else { return false }
        let fm = FileManager.default
        guard let top = try? fm.contentsOfDirectory(atPath: dir.path) else { return false }
        for name in top {
            let lower = name.lowercased(), sub = dir.appendingPathComponent(name)
            if lower == "cachedir.tag" { continue }
            if lower == ".rustc_info.json" { if fileType(sub) == S_IFREG { continue } else { return false } }
            guard fileType(sub) == S_IFDIR else { return false }
            if ["tmp", "doc", "package"].contains(lower) { continue }
            if ["debug", "release"].contains(lower) { if isProfile(sub) { continue } else { return false } }
            guard isTriple(lower), let inner = try? fm.contentsOfDirectory(atPath: sub.path) else { return false }
            for child in inner {
                let c = sub.appendingPathComponent(child)
                if child.lowercased() == "cachedir.tag" { continue }
                guard fileType(c) == S_IFDIR, isProfile(c) else { return false }
            }
        }
        return true
    }

    /// 打开时不跟随链接，只读前 4 KB
    static func tagIsCargo(_ tag: URL) -> Bool {
        let fd = open(tag.path, O_RDONLY | O_NOFOLLOW)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var st = stat()
        guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { return false }
        var buf = [UInt8](repeating: 0, count: 4096)
        let n = read(fd, &buf, buf.count)
        guard n > 0 else { return false }
        return String(decoding: buf[0..<n], as: UTF8.self).hasPrefix(cacheDirSignature)
    }

    /// 不跟随链接的文件类型；读不到返回 0
    static func fileType(_ u: URL) -> mode_t {
        var st = stat()
        return lstat(u.path, &st) == 0 ? st.st_mode & S_IFMT : 0
    }

    /// cargo 的配置目录：有 `.fingerprint` 或锁文件，没有 `.git`、`Cargo.toml`
    static func isProfile(_ dir: URL) -> Bool {
        guard let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path))?.map({ $0.lowercased() }) else { return false }
        if names.contains(".git") || names.contains("cargo.toml") { return false }
        return names.contains(".fingerprint") || names.contains { $0.hasPrefix(".cargo") && $0.hasSuffix("lock") }
    }

    /// 平台目录的名字：`aarch64-apple-darwin`、`x86_64-unknown-linux-gnu` 这种三到四段
    static func isTriple(_ name: String) -> Bool {
        let parts = name.split(separator: "-", omittingEmptySubsequences: false)
        return (3...4).contains(parts.count) && parts.allSatisfy { p in
            !p.isEmpty && p.unicodeScalars.allSatisfy { ($0.isASCII && CharacterSet.alphanumerics.contains($0)) || $0 == "_" || $0 == "." }
        }
    }

    /// 有没有会写共用目录的编译程序在跑
    static func anyCompilerRunning(_ processes: String) -> Bool {
        processes.split(separator: "\n").contains { line in sharedCompilers.contains { WorktreeScanner.runs(line, $0) } }
    }

    /// 用共用目录的编译程序。命令行里没有这个目录的路径，只能看有没有它们在跑
    static let sharedCompilers = ["cargo", "rustc", "clippy-driver"]

    public func scan() -> [Finding] {
        let candidates = self.candidates()
        if candidates.isEmpty { return [] }
        let processes = runner.run(["ps", "-axo", "command"], cwd: nil)
        let open = WorktreeScanner.openPaths(runner)
        return candidates.compactMap { label, dir in
            let bytes = sizeOf(dir)
            if bytes < minBytes { return nil }
            var reasons = Self.blockers(dir, home: home, runner: runner, openPaths: open, processes: processes.output, now: now)
            // 进程表读不到就不知道有没有在编译：当作在用（L-19）
            if processes.status != 0 || processes.output.isEmpty { reasons.append("查不到有没有在编译") }
            let last = WorktreeScanner.lastBuilt(dir)
            let built = last.map(BeijingTime.monthDay) ?? "日期不明"
            let shared = Self.isShared(dir, home: home)
            if !reasons.isEmpty {
                return Finding(area: .hidden, category: Category.blockedProjectBuild, title: label, detail: reasons.joined(separator: "；"),
                               paths: [dir.path], bytes: bytes, risk: .safe, suggested: false, cleanup: .none)
            }
            let idle = last.map { now.timeIntervalSince($0) >= Self.idleSeconds } ?? false
            return Finding(area: .hidden, category: idle ? Category.idleProjectBuild : Category.recentProjectBuild, title: label,
                           detail: shared ? "各个工作目录共用，最后编译 \(built)；删了每个工作目录下次编译都从头来，慢几分钟"
                                          : "最后编译 \(built)，代码不动；下次编译会从头来，慢几分钟",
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
        // 共用中间产物：只看这一层，隐藏的名字不看（`subdirs` 已跳过）
        let shared = Self.sharedRoot(home)
        // 路径从主目录拼出来：列目录给的写法可能被系统改过（临时目录 /var → /private/var），安全门和复核按主目录认
        for dir in Self.subdirs(shared).map({ shared.appendingPathComponent($0.lastPathComponent) })
        where Self.safeName(dir.lastPathComponent) && !hasSymlink(dir.path, under: home) {
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: dir.path, isDirectory: &isDir), isDir.boolValue else { continue }
            list.append(("\(dir.lastPathComponent) · 共用编译中间产物", dir))
        }
        return list
    }

    private static func subdirs(_ dir: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? [])
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// 不能删的原因，空表示能删。扫描时和执行前复核都用
    static func blockers(_ dir: URL, home: URL, runner: CommandRunner, openPaths: [String]?, processes: String, now: Date) -> [String] {
        if isShared(dir, home: home) { return sharedBlockers(dir, openPaths: openPaths, processes: processes, now: now) }
        guard let tool = tools.first(where: { $0.dir == dir.lastPathComponent }) else { return ["不认识的目录"] }
        let base = dir.deletingLastPathComponent()
        var reasons: [String] = []
        if !looksLikeBuild(dir, home: home) { reasons.append("看不出是编译产物") }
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

    /// 共用目录不能删的原因。哪个工作目录在编译都会写进来，命令行里又看不到它的路径：
    /// 只要有 cargo / rustc 在跑就当在编译；测试程序就在里面运行，打开着也算在用
    static func sharedBlockers(_ dir: URL, openPaths: [String]?, processes: String, now: Date) -> [String] {
        var reasons: [String] = []
        if !sharedLooksLikeBuild(dir) { reasons.append("看不出是编译产物") }
        guard let open = openPaths else { return reasons + [WorktreeScanner.unknownUse] }
        if WorktreeScanner.cargoBusy(dir) || anyCompilerRunning(processes) { reasons.append("正在编译") }
        let prefixes = [dir.path, dir.resolvingSymlinksInPath().path]
        if open.contains(where: { p in prefixes.contains { p == $0 || p.hasPrefix($0 + "/") } }) { reasons.append("有程序从里面运行") }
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
    static func looksLikeBuild(_ dir: URL, home: URL) -> Bool {
        // 共用目录旁边没有清单文件，另一套认法
        if isShared(dir, home: home) { return sharedLooksLikeBuild(dir) }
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
        // 共用目录先认：沙盒里主目录和工作根可以是同一个，先走工作根的规矩会把它挡掉（审查 #42 第 2 轮 P2）
        if let c = rest(sharedRoot(home)) { return c.count == 1 && safeName(c[0]) }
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
