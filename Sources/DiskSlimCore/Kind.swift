import Foundation

/// 分组名：给人看的中文文案，界面按它分组，也写进 `scan --json`。
/// 只在这里写一遍：扫描器取这里的常量；判断「这一项是什么」一律用 `Finding.kind`，不拿文案去比
/// （改文案只动这里，逻辑不受影响；`FindingKindTests` 逐字锁着）
public enum Category {
    // 下载文件夹
    public static let installer = "安装包"
    public static let extractedArchive = "已解压的压缩包"
    public static let staleDownload = "久未打开"
    public static let recentBigDownload = "最近下载的大文件"
    /// 数码世界的文件整理标了灰色的（issue #64）
    public static let outdated = "旧版或重复"
    // worktree 构建产物的三种状态
    public static let landedBuild = "已合并 worktree 的构建产物"
    public static let activeBuild = "还在做的 worktree 构建产物"
    public static let blockedBuild = "暂时不能清的构建产物"
    // 项目主目录、Sandbox 里的编译产物（issue #31）
    public static let idleProjectBuild = "闲置项目的编译产物"
    public static let recentProjectBuild = "最近编译过的项目编译产物"
    public static let blockedProjectBuild = "正在用的项目编译产物"
    /// 多个工作目录共用的编译中间产物（issue #42、#56）
    public static let sharedBuild = "共用编译中间产物"
    // 已知位置
    public static let packageCache = "包管理器缓存"
    public static let appCache = "应用缓存"
    public static let appLog = "旧日志"
    public static let testBrowser = "测试用浏览器"
    public static let backup = "备份快照"
    public static let vm = "虚拟机"
    public static let records = "对话记录"
    // 做完事留下的大件、内存借走的硬盘、清单外的大目录（issue #31）
    public static let oldCopies = "留底的旧安装包"
    public static let archive = "说好要删的归档"
    public static let codexSubtasks = "Codex 子任务记录"
    /// 临时目录里截图、测试脚本留下的浏览器配置目录（issue #45）
    public static let tempProfile = "测试浏览器留下的临时配置"
    public static let oldIncremental = "共用编译目录里的旧增量缓存"
    public static let swap = "内存借走的硬盘"
    public static let bulk = "清单外的大目录"
}

extension Finding {
    /// 这一项是什么东西。由分组名算出来，不进 JSON
    public enum Kind: Equatable {
        case installer, extractedArchive, staleDownload, recentBigDownload, outdated
        /// worktree 的 `target/`，三种状态（已合并 / 还在做 / 暂时不能清）都是它
        case worktreeBuild
        /// 项目主目录和 Sandbox 里的编译产物
        case projectBuild
        case packageCache, appCache, appLog, testBrowser, backup, vm, records
        case oldCopies, archive, codexSubtasks, swap, bulk, tempProfile
        /// 共用编译目录里 6 小时以上没编译过的增量缓存（issue #49）
        case incrementalCache
        case other
    }

    public var kind: Kind {
        switch category {
        case Category.installer: .installer
        case Category.extractedArchive: .extractedArchive
        case Category.staleDownload: .staleDownload
        case Category.recentBigDownload: .recentBigDownload
        case Category.outdated: .outdated
        case Category.landedBuild, Category.activeBuild, Category.blockedBuild: .worktreeBuild
        case Category.idleProjectBuild, Category.recentProjectBuild, Category.blockedProjectBuild, Category.sharedBuild: .projectBuild
        case Category.packageCache: .packageCache
        case Category.appCache: .appCache
        case Category.appLog: .appLog
        case Category.oldCopies: .oldCopies
        case Category.archive: .archive
        case Category.codexSubtasks: .codexSubtasks
        case Category.swap: .swap
        case Category.bulk: .bulk
        case Category.tempProfile: .tempProfile
        case Category.oldIncremental: .incrementalCache
        case Category.testBrowser: .testBrowser
        case Category.backup: .backup
        case Category.vm: .vm
        case Category.records: .records
        default: .other
        }
    }

    /// 删了不会自己长回来、又不进废纸篓的（2026-12-10 常浩定可以直接删）：只有用户在面板的确认页点了才删，
    /// 自动清理和命令行 `clean --yes` 都不碰
    public var irreplaceable: Bool { [.oldCopies, .archive, .codexSubtasks].contains(kind) }

    /// worktree 构建产物属于哪个项目：标题是「项目 · worktree」，项目名里也可能带「 · 」，所以按最后一个切
    public var worktreeProject: String {
        title.range(of: " · ", options: .backwards).map { String(title[..<$0.lowerBound]) } ?? title
    }
}

// MARK: - 给人看的名字

/// 首页列表里给人看的名字：worktree 编译文件写成「AI 编译文件 · 项目」
public func friendlyName(_ f: Finding) -> String {
    switch f.kind {
    case .worktreeBuild: "AI 编译文件 · \(f.worktreeProject)"
    case .projectBuild: "编译文件 · \(f.title)"
    // 备份文件夹名很长，日期已经写在说明里
    case .backup: "Codex 备份"
    default: f.title
    }
}

/// 「替你挑好的」按用途合并成几行
public func pickedLabel(_ f: Finding) -> String {
    if f.area == .downloads {
        return switch f.kind {
        case .installer: "下载里装好的安装包"
        case .extractedArchive: "下载里解压过的压缩包"
        default: "下载里的\(f.category)"
        }
    }
    return switch f.kind {
    case .worktreeBuild, .projectBuild, .incrementalCache: "AI 写代码编出来的文件"
    case .backup: "Codex 旧备份"
    case .packageCache: "下载缓存"
    default: f.category
    }
}
