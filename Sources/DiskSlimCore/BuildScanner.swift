import Foundation

/// worktree `target/` 以外的编译产物（issue #31）：项目主目录的 `target/`、`.build/`，worktree 里的 `.build/`，
/// 以及 `~/Sandbox` 往下两层里的。2026-12-10 驿窗主目录的 `target/` 有 22 GB，静置十天，扫描一句没提。
/// 另外列出多个工作目录共用的编译中间产物 `~/.cargo/build/<名字>`（cargo 的 `build.build-dir`，issue #42）：所有会话都在用它，
/// 所以要整台电脑上没有编译程序在跑、2 小时内没编译过、没有程序打开着才默认勾选（`sharedBlockers`）；这时也进自动清理（issue #62）。
/// 原来只看不删，等「检查完到真删之间被调包」修好（issue #44，PR #51）才放开（issue #56）。
/// 里面 rustc 的旧增量编译缓存（issue #49，规则在 `IncrementalCaches`）单列一项，共用那一项扣掉这部分；它可以自动清理。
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

    /// 名字只含字母、数字和 `.` `_` `-`，不以 `.` 开头（`lsof` 会转义换行等字符，认不准）
    static func safeName(_ name: String) -> Bool {
        !name.isEmpty && !name.hasPrefix(".")
            && name.unicodeScalars.allSatisfy { ($0.isASCII && CharacterSet.alphanumerics.contains($0)) || "._-".unicodeScalars.contains($0) }
    }

    /// cargo 写的 `CACHEDIR.TAG` 第一行
    static let cacheDirSignature = "Signature: 8a477f597d28d172789f06886806bc55"

    /// 标记文件是普通文件、开头是 cargo 的签名。不跟随链接、不等管道（非阻塞打开），只读前 4 KB
    static func tagIsCargo(_ tag: URL) -> Bool {
        let fd = open(tag.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var st = stat()
        guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { return false }
        var buf = [UInt8](repeating: 0, count: 4096)
        let n = read(fd, &buf, buf.count)
        return n > 0 && String(decoding: buf[0..<n], as: UTF8.self).hasPrefix(cacheDirSignature)
    }

    /// 允许整个删的共用目录：正是 `~/.cargo/build/<名字>` 这一层，是目录、一路没有链接、里面有 cargo 写的标记
    static func allowsShared(_ path: String, home: URL) -> Bool {
        let u = URL(fileURLWithPath: path)
        var st = stat()
        return path == sharedRoot(home).appendingPathComponent(u.lastPathComponent).path && safeName(u.lastPathComponent)
            && !hasSymlink(path, under: home) && lstat(path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFDIR
            && tagIsCargo(u.appendingPathComponent("CACHEDIR.TAG"))
    }

    /// 共用目录现在不能删的原因，空表示能删；扫描时和执行前复核都用。
    /// 命令行里看不出是哪个工作目录在往共用目录里编译，所以只要有编译程序在跑就当在用
    static func sharedBlockers(_ dir: URL, runner: CommandRunner, now: Date) -> [String] {
        let compilers = tools[0].compilers
        guard let processes = ProcessTable.list(runner) else { return ["查不到有没有在编译"] }
        if WorktreeScanner.cargoBusy(dir) || processes.split(separator: "\n").contains(where: { line in compilers.contains { WorktreeScanner.runs(line, $0) } }) {
            return ["正在编译"]
        }
        guard let last = sharedLastBuilt(dir) else { return ["看不出最后什么时候编译的"] }
        if now.timeIntervalSince(last) < WorktreeScanner.quietSeconds { return [WorktreeScanner.recentlyBuiltReason] }
        guard let open = OpenFiles.list(runner) else { return [WorktreeScanner.unknownUse] }
        return OpenFiles.inUse([dir], open: open) == nil ? [] : ["有程序打开着里面的文件"]
    }

    /// 共用目录：没在用的整个默认勾选；里面的旧增量缓存另列一项（issue #49）
    func sharedFindings() -> [Finding] {
        let root = Self.sharedRoot(home)
        // 路径从主目录拼出来：列目录给的写法可能被系统改过（临时目录 /var → /private/var）
        return Self.subdirs(root).map { root.appendingPathComponent($0.lastPathComponent) }.flatMap { dir -> [Finding] in
            guard Self.allowsShared(dir.path, home: home) else { return [] }
            var bytes = sizeOf(dir)
            var out: [Finding] = []
            let old = IncrementalCaches.eligible(shared: dir, home: home, runner: runner, now: now)
            let oldBytes = old.isEmpty ? 0 : IncrementalCaches.freeable(old)
            if !old.isEmpty && oldBytes >= minBytes {
                bytes = max(0, bytes - oldBytes)
                out.append(Finding(area: .hidden, category: Category.oldIncremental, title: "\(dir.lastPathComponent) 旧增量编译缓存 · \(old.count) 份",
                                   detail: "各个工作目录编译时留下的，6 小时以上没编译过、现在没在编译；删了那些工作目录下次编译慢一点",
                                   paths: old.map(\.path), bytes: oldBytes, risk: .safe, suggested: true, cleanup: .remove))
            }
            if bytes < minBytes { return out }
            let built = Self.sharedLastBuilt(dir).map(BeijingTime.monthDay) ?? "日期不明"
            let reasons = Self.sharedBlockers(dir, runner: runner, now: now), free = reasons.isEmpty
            return [Finding(area: .hidden, category: Category.sharedBuild, title: "\(dir.lastPathComponent)（共用）",
                            detail: "各个工作目录共用，最后编译 \(built)；" + (free ? "代码不动，下次编译会从头来，慢几分钟" : reasons.joined(separator: "；"))
                                + (out.isEmpty ? "" : "（旧增量缓存另列）"),
                            paths: [dir.path], bytes: bytes, risk: .confirm, suggested: free, cleanup: free ? .remove : .none)] + out
        }
    }

    /// 共用目录最后一次编译：看各配置的 `deps/`（真正的编译产物），不看增量缓存外层目录——清理旧增量缓存会刷新它的时间（issue #49）。
    /// 每一层都不跟链接；一个 `deps/` 都没有时为 nil（显示「日期不明」），不退回去看整个目录
    static func sharedLastBuilt(_ dir: URL) -> Date? {
        func subdirs(_ u: URL) -> [URL] {
            ((try? FileManager.default.contentsOfDirectory(atPath: u.path)) ?? []).filter { safeName($0) }
                .map { u.appendingPathComponent($0) }.filter { TempProfiles.isDir($0) }
        }
        let deps = subdirs(dir).flatMap { p in [p.appendingPathComponent("deps")] + subdirs(p).map { $0.appendingPathComponent("deps") } }
            .filter { TempProfiles.isDir($0) }
        return deps.compactMap { latestModification($0, depth: 1) }.max()
    }

    public func scan() -> [Finding] {
        let candidates = self.candidates()
        if candidates.isEmpty { return sharedFindings() }
        let processes = ProcessTable.list(runner)
        let open = WorktreeScanner.openPaths(runner)
        return candidates.compactMap { label, dir in
            let bytes = sizeOf(dir)
            if bytes < minBytes { return nil }
            var reasons = Self.blockers(dir, runner: runner, openPaths: open, processes: processes ?? "", now: now)
            // 进程表读不到就不知道有没有在编译：当作在用（L-19）
            if processes == nil { reasons.append("查不到有没有在编译") }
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
        } + sharedFindings()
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
        // 共用编译目录那一块整个不归这里：工作根设到 `~/.cargo` 时，`~/.cargo/build/target` 也会长得像项目编译产物（审查 #42 第 4 轮 P1）
        return list.filter { !Self.underShared($0.1.path, home: home) }
    }

    /// 路径在 `~/.cargo/build` 里面（含它本身）。两种认法有一个认出来就算：
    /// - 字符串不分大小写比（macOS 默认卷不分大小写）；
    /// - 按文件系统身份比：从这个路径往上一层层找，哪一层和 `~/.cargo/build` 是同一个目录（设备号 + 节点号）就算。
    ///   路径换个写法（`/System/Volumes/Data/Users/…`、看着一样的字母、大小写）都指向同一个目录，字符串比不全（审查 #42 第 5、6 轮 P1）
    static func underShared(_ path: String, home: URL) -> Bool {
        let p = URL(fileURLWithPath: path).standardizedFileURL.pathComponents.map { $0.lowercased() }
        let r = sharedRoot(home).standardizedFileURL.pathComponents.map { $0.lowercased() }
        if p.count >= r.count && Array(p.prefix(r.count)) == r { return true }
        var root = stat()
        guard stat(sharedRoot(home).path, &root) == 0 else { return false }
        var u = URL(fileURLWithPath: path).standardizedFileURL
        while true {
            var st = stat()
            if lstat(u.path, &st) == 0, st.st_dev == root.st_dev, st.st_ino == root.st_ino { return true }
            if u.path == "/" { return false }
            u.deleteLastPathComponent()
        }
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
        // `~/.cargo/build` 里的一律不放行，不管工作根设在哪（审查 #42 第 4 轮 P1）
        if underShared(path, home: home) { return false }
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
