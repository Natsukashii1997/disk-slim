import Foundation

/// 执行前的最后一道门：不信任传进来的 Finding，按规则重新核对每条路径和命令（docs/PRD.md 第 5 节）。
/// 只认这几种：
/// - 移到废纸篓：下载文件夹第一层的项；已知位置表里标为移到废纸篓的路径本身，或逐个子目录清的子项（如 Codex 备份）。
/// - 直接删除：`<work>/<项目>/.claude/worktrees/<名称>/target`；项目主目录和 Sandbox 里的编译产物（位置规则在 `BuildScanner`）；
///   已知位置表里标为直接删除的路径本身；做完事留下的两种（证据目录里超出最新 3 份的旧安装包、归档里说好要删的，规则在 `LeftoverScanner`）；
///   临时目录第一层里测试浏览器留下的配置目录（规则在 `TempProfiles`）；共用编译目录里的旧增量缓存（规则在 `IncrementalCaches`），
///   和没在用的共用编译目录本身（规则在 `BuildScanner`）。
/// - 运行命令：只认已知位置表里写死的命令，而且这一项的路径必须正是表里这条命令对应的路径；
///   另加 Codex 自己的删会话命令，只对得上会话目录里的记录文件（是不是子任务由执行前复核再查一遍状态库）。
/// 路径中间任何一层是符号链接一律拒绝（直接删除时最后一层也不许是链接）：防止删到允许范围以外。
public struct SafetyGuard {
    let home: URL
    let workRoot: URL
    let places: [Place]
    let now: () -> Date
    /// 测试浏览器临时配置所在的临时目录（`TempProfiles.root`）；nil 表示认不准，这一类一律不删
    let tempRoot: URL?

    /// `isolated`：是不是沙盒自测（换了主目录）；nil 时按主目录是不是本机用户的来认
    public init(home: URL, workRoot: URL, places: [Place] = KnownPlaces.all, isolated: Bool? = nil, now: @escaping () -> Date = { Date() }) {
        self.now = now
        self.tempRoot = TempProfiles.root(home: home, isolated: isolated)
        self.home = home
        self.workRoot = workRoot
        self.places = places
    }

    /// 允许清就返回 nil，不允许就返回原因。
    public func refusal(for f: Finding) -> String? {
        if f.risk == .readOnly { return "只展示的项，工具不会删" }
        // 共用编译目录里的旧增量缓存：只有这一类能进共用目录，每条路径都要正是 `incremental` 下 rustc 的一份缓存（issue #49）
        if f.kind == .incrementalCache {
            guard f.cleanup == .remove else { return "这一类只能直接删除" }
            return !f.paths.isEmpty && f.paths.allSatisfy({ IncrementalCaches.allows($0, home: home) }) ? nil : "不是共用编译目录里的旧增量缓存"
        }
        // 共用编译中间产物整个删（issue #56）：只认 `~/.cargo/build/<名字>` 这一层，只能直接删除
        if f.category == Category.sharedBuild {
            guard f.cleanup == .remove else { return "这一类只能直接删除" }
            return !f.paths.isEmpty && f.paths.allSatisfy({ BuildScanner.allowsShared($0, home: home) }) ? nil : "不是共用编译目录"
        }
        // 除了上面两类，这块地方不管哪种清理方式、哪条规则都不放行（issue #42、#44）
        if f.paths.contains(where: { BuildScanner.underShared($0, home: home) }) { return "共用编译目录不归这一类清" }
        if f.paths.isEmpty { return "没有路径" }
        // 带 . 或 .. 的路径不规范化，直接拒绝：经过符号链接时字面规范化和文件系统的理解会不一样
        if f.paths.contains(where: { $0.split(separator: "/").contains { $0 == ".." || $0 == "." } }) {
            return "路径里有 . 或 .."
        }
        switch f.cleanup {
        case .none:
            return "这一项没有清理方式"
        case .remove where f.kind == .tempProfile:
            // 临时目录第一层的浏览器配置目录：名字、形状都要对，自己和上面都不许是链接（临时目录按真实路径比，issue #45）
            guard let root = tempRoot else { return "认不准临时目录在哪，这一类不删" }
            if !f.paths.allSatisfy({ TempProfiles.allows($0, root: root) }) { return "不是临时目录里测试浏览器的配置目录" }
            return f.paths.contains { hasSymlink($0, under: root) } ? "路径里有符号链接" : nil
        case .remove where f.kind == .oldCopies || f.kind == .archive:
            if f.paths.contains(where: { hasSymlink($0, under: home) }) { return "路径里有符号链接" }
            return LeftoverScanner.refusal(f.paths, home: home, now: now())
        case .command(let c) where f.kind == .codexSubtasks || c == CodexSubtasks.command:
            guard f.kind == .codexSubtasks, c == CodexSubtasks.command else { return "清理命令和它的位置对不上" }
            return f.paths.allSatisfy { CodexSubtasks.id(of: $0, home: home) != nil } ? nil : "不是 Codex 会话目录里的记录"
        case .trash:
            if !f.paths.allSatisfy({ isDownloadsItem($0) || isPerChildItem($0) || isPlacePath($0, .trash) }) {
                return "不在允许移到废纸篓的位置"
            }
            // 移到废纸篓的是链接本身，不碰它指向的东西，所以最后一层可以是链接。
            // 下载文件夹本身可以是链接（有人把它放到别的盘），从它往下查
            let downloads = home.appendingPathComponent("Downloads")
            let linked = f.paths.contains { p in
                isDownloadsItem(p) ? hasSymlink(p, under: downloads, includingLast: false)
                                   : hasSymlink(p, under: home, includingLast: false)
            }
            return linked ? "路径中间有符号链接" : nil
        case .remove:
            if !f.paths.allSatisfy({ isWorktreeTarget($0) || isBuild($0) || isPlacePath($0, .remove) }) {
                return "不在允许直接删除的位置"
            }
            let linked = f.paths.contains { hasSymlink($0, under: linkRoot($0)) }
            return linked ? "路径里有符号链接" : nil
        case .command(let c):
            guard let place = places.first(where: { $0.cleanup == .command(c) }) else { return "不认识的清理命令" }
            if f.paths.contains(where: { hasSymlink($0, under: home) }) { return "路径里有符号链接" }
            let expected = Set(place.paths.map { parts(home.appendingPathComponent($0).path) })
            return Set(f.paths.map(parts)) == expected ? nil : "清理命令和它的位置对不上"
        }
    }

    /// 直接删除的这条路径从哪里往下不许有链接：工作根里的构建产物从工作根算，其余从主目录算。
    /// 清理器认准要删的目录时用同一个起点（`PinnedDir`）
    func linkRoot(_ path: String) -> URL {
        path.hasPrefix(workRoot.standardizedFileURL.path + "/") && (isWorktreeTarget(path) || isBuild(path)) ? workRoot : home
    }

    private func isBuild(_ path: String) -> Bool {
        BuildScanner.allows(path, home: home, workRoot: workRoot) && BuildScanner.looksLikeBuild(URL(fileURLWithPath: path))
    }

    /// 这一项要先确认没有程序打开着里面的文件
    public func mustBeIdle(_ f: Finding) -> Bool {
        places.contains { place in
            place.onlyWhenIdle && place.cleanup == f.cleanup && place.paths.contains { root in
                f.paths.contains { parts($0) == parts(home.appendingPathComponent(root).path) }
            }
        }
    }

    /// 有这些进程在跑时，这一项先不删（例如 Homebrew 正在下载时不删它的下载缓存）。
    public func busyMarkers(for f: Finding) -> [Busy] {
        places.filter { place in
            place.cleanup == f.cleanup && place.paths.contains { root in
                f.paths.contains { parts($0) == parts(home.appendingPathComponent(root).path) }
            }
        }.flatMap(\.busyWhen)
    }

    private func parts(_ path: String) -> [String] {
        URL(fileURLWithPath: path).standardizedFileURL.pathComponents
    }

    private func components(_ path: String, under root: URL) -> [String]? {
        let p = parts(path), r = root.standardizedFileURL.pathComponents
        guard p.count > r.count, Array(p.prefix(r.count)) == r else { return nil }
        return Array(p.dropFirst(r.count))
    }

    private func isDownloadsItem(_ path: String) -> Bool {
        guard let rest = components(path, under: home.appendingPathComponent("Downloads")) else { return false }
        return rest.count == 1 && !rest[0].hasPrefix(".")
    }

    private func isPerChildItem(_ path: String) -> Bool {
        places.contains { place in
            place.perChild && place.cleanup == .trash && place.paths.contains { root in
                components(path, under: home.appendingPathComponent(root)).map { $0.count == 1 && !$0[0].hasPrefix(".") } ?? false
            }
        }
    }

    private func isWorktreeTarget(_ path: String) -> Bool {
        guard let rest = components(path, under: workRoot) else { return false }
        return rest.count == 5 && rest[1] == ".claude" && rest[2] == "worktrees" && rest[4] == "target"
            && !rest[0].hasPrefix(".") && !rest[3].hasPrefix(".")
    }

    private func isPlacePath(_ path: String, _ cleanup: Cleanup) -> Bool {
        let p = parts(path)
        return places.contains { place in
            place.cleanup == cleanup && !place.perChild
                && place.paths.contains { parts(home.appendingPathComponent($0).path) == p }
        }
    }
}
