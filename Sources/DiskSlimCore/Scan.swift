import Foundation

/// 一次完整扫描：下载区、编译产物、已知位置、做完事留下的大件、内存借走的硬盘，再加上最近一次全盘盘点里清单外的大目录。
public struct Scan {
    public var home: URL
    public var workRoot: URL
    public var meta: FileMetadata
    public var runner: CommandRunner
    /// 读内存和交换文件。沙盒（换了主目录）时不读真实电脑的
    public var memory: () -> MemoryStatus?
    /// 是不是沙盒自测（命令行给了 `--home`）。nil 时按主目录是不是本机用户的来认；决定临时目录用真机的还是 `<主目录>/tmp`
    public var isolated: Bool?

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                workRoot: URL? = nil,
                meta: FileMetadata = SpotlightMetadata(),
                runner: CommandRunner = ProcessRunner(), memory: (() -> MemoryStatus?)? = nil, isolated: Bool? = nil) {
        self.isolated = isolated
        self.home = home
        self.workRoot = workRoot ?? home.appendingPathComponent("Documents/ChatGPT/个人/work")
        self.meta = meta
        self.runner = runner
        let real = home.standardizedFileURL == FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL
        self.memory = memory ?? { real ? readMemoryStatus() : nil }
    }

    public func run(now: Date = Date()) -> ScanReport {
        let start = Date()
        let known = applyDecisions(
            DownloadsScanner(root: home.appendingPathComponent("Downloads"), now: now, meta: meta).scan()
            // `~/.cargo/build` 里的只有共用目录那两条能出现；工作根设到 `~/.cargo` 时 worktree 规则也会认到里面，去掉（审查 #42 第 6 轮 P2）
            + WorktreeScanner(workRoot: workRoot, now: now, runner: runner).scan().filter { f in !f.paths.contains { BuildScanner.underShared($0, home: home) } }
            + BuildScanner(home: home, workRoot: workRoot, now: now, runner: runner).scan()
            + applyHistory(applyAvailability(KnownPlacesScanner(home: home, now: now, openFiles: { OpenFiles.list(runner) }).scan(), runner: runner),
                           history: OperationLog.standard(home: home).load(readOnly: true), now: now)
            + LeftoverScanner(home: home, now: now).scan()
            + TempProfileScanner(root: TempProfiles.root(home: home, isolated: isolated), now: now, runner: runner).scan()
            + applyAvailability(CodexSubtasks.scan(home: home, runner: runner, now: now), runner: runner)
            + Self.swap(memory(), now: now),
            DecisionLog.standard(home: home).load(readOnly: true))
        let downloads = home.appendingPathComponent("Downloads"), trash = home.appendingPathComponent(".Trash")
        let downloadsBytes = FileManager.default.fileExists(atPath: downloads.path) ? allocatedSizeIfReadable(downloads) : nil
        let trashBytes = allocatedSizeIfReadable(trash)
        // 盘点之后已经删掉的（刚清完）先扣掉，不再冒出来
        let inventory = InventoryLog.standard(home: home).load().latest.map { inv in
            inv.removing(inv.sizes.keys.filter { p in
                var st = stat()
                // 只认「确实不存在」；没权限看的不算删掉了
                return lstat(p, &st) != 0 && (errno == ENOENT || errno == ENOTDIR)
            })
        }
        // 盘点里减掉清单已经列过的，剩下的大目录单列，两边加起来不重复算
        var covered: [String: Int64] = [:]
        for f in known where f.area == .hidden && f.kind != .codexSubtasks { // 子任务记录已经算在 Codex 对话记录里
            // 临时目录里的配置目录按真实路径记（`/private/var/…`），和盘点（`du`）同一种写法；规范化会把它改成 `/var/…`，
            // 扣不掉就算两遍（issue #45，G-38）。别的照旧
            for (i, p) in f.paths.enumerated() {
                covered[f.kind == .tempProfile ? p : URL(fileURLWithPath: p).standardizedFileURL.path] = i == 0 ? f.bytes : 0
            }
        }
        covered[downloads.standardizedFileURL.path] = downloadsBytes ?? 0
        covered[trash.standardizedFileURL.path] = trashBytes ?? 0
        let bulk = inventory.map { InventoryRules.findings($0, covered: covered, home: home) } ?? []
        return ScanReport(scannedAt: now, seconds: Date().timeIntervalSince(start),
                          disk: diskStatus(of: home), findings: known + bulk,
                          downloadsBytes: downloadsBytes, trashBytes: trashBytes,
                          needsAccess: [("下载文件夹", downloads), ("废纸篓", home.appendingPathComponent(".Trash"))]
                            .filter { blockedByPrivacy($0.1) }.map(\.0))
    }

    /// 内存不够时系统拿硬盘顶着，这部分不属于任何文件夹，`du`、访达里都看不到。2026-12-10 它占了 26 GB，磁盘满有四分之一是它。
    /// 按交换文件的总大小算（占着硬盘的是文件，不是用掉的那部分）；不到 1 GB 不列
    static func swap(_ m: MemoryStatus?, now: Date) -> [Finding] {
        guard let m, m.swapTotalBytes >= 1_073_741_824 else { return [] }
        let days = m.bootedAt.map { Int(now.timeIntervalSince($0) / 86_400) } ?? 0
        return [Finding(area: .hidden, category: Category.swap, title: Category.swap,
                        detail: "内存不够用，系统拿硬盘顶着。重启电脑就能拿回来\(days >= 1 ? "，已经 \(days) 天没重启" : "")",
                        paths: ["/System/Volumes/VM"], bytes: m.swapTotalBytes, risk: .confirm, suggested: false, cleanup: .none)]
    }

    /// 盘一遍全盘并记下来。慢（约 1 分钟），只在后台跑；没量成返回 false，旧的照用
    @discardableResult
    public func takeInventory(now: Date = Date()) -> Bool {
        let slow = runner is ProcessRunner ? ProcessRunner(timeout: 900) : runner
        guard let inv = InventoryRules.measure(home: home, runner: slow, free: diskStatus(of: home)?.availableBytes, now: now) else { return false }
        return (try? InventoryLog.standard(home: home).record(inv)) != nil
    }

    /// 执行前复核会随时间变化的规则：扫描后又标了「保留」或去掉了灰色的下载项、扫描后又编译过或已经不是 Rust 构建目录的构建产物。
    public func recheck(_ f: Finding, now: Date = Date()) -> String? {
        let urls = f.paths.map { URL(fileURLWithPath: $0) }
        if f.area == .downloads, urls.contains(where: { meta.tags($0).contains(DownloadsRules().keepTag) }) {
            return "扫描后标了「保留」，这次不清"
        }
        // 灰色标签是用户随手就能去掉的：去掉了就是不想清
        if f.kind == .outdated, !urls.allSatisfy({ !DownloadsRules().clearTags.isDisjoint(with: meta.tags($0)) }) {
            return "扫描后去掉了灰色标签，这次不清"
        }
        // 有人正打开着的旧版本、归档、子任务记录不删；查不到也不删
        if f.irreplaceable, let reason = OpenFiles.inUse(urls, open: OpenFiles.list(runner)) { return reason }
        // 子任务记录：再查一遍状态库，扫描后又动过的、成了别人上级的、已经不是子任务的都不删
        if f.kind == .codexSubtasks {
            let ok = Set(CodexSubtasks.eligible(home: home, runner: runner, now: now).map(\.path))
            if !f.paths.allSatisfy(ok.contains) { return "扫描后情况变了，重新扫描后再清" }
        }
        // 临时目录里的浏览器配置：扫描后又被浏览器用上、又写过的不删（按现在的时间判，扫描结果最长可能是 1 小时前的）
        if f.kind == .tempProfile {
            let processes = ProcessTable.list(runner)
            let open = TempProfiles.openFiles(runner)
            for dir in urls {
                let reasons = TempProfiles.blockers(dir, processes: processes, open: open, now: now)
                if !reasons.isEmpty { return "扫描后情况变了（\(reasons.joined(separator: "、"))），这次不删" }
            }
        }
        // 共用编译目录：扫描后又有人开始编译、又编译过的不删
        if f.category == Category.sharedBuild {
            for dir in urls {
                let reasons = BuildScanner.sharedBlockers(dir, runner: runner, now: now)
                if !reasons.isEmpty { return "扫描后情况变了（\(reasons.joined(separator: "、"))），这次不删" }
            }
        }
        // worktree 构建产物：执行前把「是 Rust 构建目录」「正在用」再判一遍（扫描和清理之间可能过了很久，自动清理用的结果最长 1 小时前）
        if f.cleanup == .remove {
            let safety = SafetyGuard(home: home, workRoot: workRoot, isolated: isolated)
            if safety.mustBeIdle(f), let reason = OpenFiles.inUse(urls, open: OpenFiles.list(runner)) { return reason }
            for dir in urls where BuildScanner.allows(dir.path, home: home, workRoot: workRoot) {
                let processes = ProcessTable.list(runner)
                var reasons = BuildScanner.blockers(dir, runner: runner, openPaths: WorktreeScanner.openPaths(runner), processes: processes ?? "", now: now)
                if processes == nil { reasons.append("查不到有没有在编译") }
                if !reasons.isEmpty { return "扫描后情况变了（\(reasons.joined(separator: "、"))），这次不删" }
            }
            for target in urls where target.path.hasPrefix(workRoot.path + "/") && target.lastPathComponent == "target"
                && !BuildScanner.allows(target.path, home: home, workRoot: workRoot) {
                let wt = target.deletingLastPathComponent()
                let project = wt.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                let reasons = WorktreeScanner.notRustBuild(wt, runner: runner) + WorktreeScanner.inUse(wt, target: target, locked: WorktreeScanner.lockedWorktrees(project, runner: runner),
                                                    openPaths: WorktreeScanner.openPaths(runner), processes: "", now: now)
                if !reasons.isEmpty { return "扫描后情况变了（\(reasons.joined(separator: "、"))），这次不删" }
            }
        }
        return nil
    }

    /// 命令行和桌面应用共用的清理器。`sandbox` 为 true 时不运行清理命令（它们作用在真实电脑上）。
    public func cleaner(sandbox: Bool = false, userConfirmed: Bool = false) -> Cleaner {
        Cleaner(safety: SafetyGuard(home: home, workRoot: workRoot, isolated: isolated), runner: runner, log: .standard(home: home),
                recheck: { self.recheck($0) }, allowCommands: !sandbox, userConfirmed: userConfirmed)
    }
}
