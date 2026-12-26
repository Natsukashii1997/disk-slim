import Foundation

/// 下载文件夹规则（docs/PRD.md 4.1）。
public struct DownloadsRules {
    public var installerDays = 7.0
    public var staleDays = 30.0
    public var recentDays = 7.0
    public var bigBytes: Int64 = 300 * 1_048_576
    public var keepTag = "保留"
    /// 灰色标签：数码世界的文件整理给「可以清」的旧版和重复打的（issue #64）。2026-12-26 起叫「旧版重复可清理」，之前用访达自带的名字，两个都认（issue #66）。
    /// 按名字认，不按颜色认：用户自己建的标签也可能是灰的
    public var clearTags: Set<String> = ["旧版重复可清理", "灰色"]
    public init() {}
}

private let installerExts: Set<String> = ["dmg", "pkg"]
/// 先长后短，「.tar.gz」要先于「.gz」匹配
private let archiveSuffixes = [".tar.gz", ".tgz", ".zip", ".rar", ".7z", ".tar", ".gz"]

public struct DownloadsScanner {
    let root: URL
    let now: Date
    let meta: FileMetadata
    let rules: DownloadsRules

    public init(root: URL, now: Date, meta: FileMetadata, rules: DownloadsRules = DownloadsRules()) {
        self.root = root
        self.now = now
        self.meta = meta
        self.rules = rules
    }

    /// 只看下载文件夹第一层；每个文件或文件夹最多归入一类，按 旧版或重复 → 安装包 → 已解压 → 久未打开 → 最近大文件 的顺序判断。
    public func scan() -> [Finding] {
        let items = (try? FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        return items.sorted { $0.lastPathComponent < $1.lastPathComponent }.compactMap(classify)
    }

    private func days(since date: Date) -> Double { now.timeIntervalSince(date) / 86_400 }

    private func classify(_ url: URL) -> Finding? {
        let tags = meta.tags(url)
        if tags.contains(rules.keepTag) { return nil }
        let name = url.lastPathComponent
        let added = meta.dateAdded(url)
            ?? (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate
            ?? now
        let opened = meta.lastUsed(url)

        func finding(_ category: String, _ detail: String, suggested: Bool, bytes: Int64? = nil,
                     cleanup: Cleanup = .trash) -> Finding {
            Finding(area: .downloads, category: category, title: name, detail: detail,
                    paths: [url.path], bytes: bytes ?? allocatedSize(url),
                    risk: .safe, suggested: suggested, cleanup: cleanup)
        }
        let isFile = (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true

        // 只认普通文件：文件夹标了灰色不算，里面的东西没人核对过
        if isFile, !rules.clearTags.isDisjoint(with: tags) {
            return finding(Category.outdated, "标了灰色标签，表示可以清", suggested: true)
        }

        if installerExts.contains(url.pathExtension.lowercased()), days(since: added) > rules.installerDays {
            return finding(Category.installer, "\(BeijingTime.monthDay(added)) 下载，装完就用不上了", suggested: true)
        }

        // 只认普通文件：名字以 .zip 结尾的文件夹不是压缩包
        if isFile, let stem = archiveStem(name) {
            var isDir: ObjCBool = false
            let sibling = root.appendingPathComponent(stem)
            if FileManager.default.fileExists(atPath: sibling.path, isDirectory: &isDir), isDir.boolValue {
                return finding(Category.extractedArchive, "旁边已有解压好的文件夹「\(stem)」", suggested: true)
            }
        }

        if days(since: opened ?? added) > rules.staleDays {
            let detail = opened.map { "上次打开 \(BeijingTime.monthDay($0))" }
                ?? "\(BeijingTime.monthDay(added)) 下载，没打开过"
            return finding(Category.staleDownload, detail, suggested: false)
        }

        if days(since: added) <= rules.recentDays {
            let bytes = allocatedSize(url)
            if bytes > rules.bigBytes {
                // PRD 4.1：只提示，不能勾选；要删请自己判断
                return finding(Category.recentBigDownload, "\(BeijingTime.monthDay(added)) 下载，只提示，要删请自己判断",
                               suggested: false, bytes: bytes, cleanup: .none)
            }
        }
        return nil
    }

    /// 「下载」第一层在这之后变过没有：增减过东西，或者哪个文件改过标签。文件整理会挪走归好类的、给旧的标灰，靠它决定要不要重扫；读不到当没变
    public static func changed(_ root: URL, since: Date) -> Bool {
        guard let at = (try? FileManager.default.attributesOfItem(atPath: root.path))?[.modificationDate] as? Date else { return false }
        if at > since { return true }
        // 打标签不改文件夹的修改时间，只改那个文件自己的属性时间
        let items = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.attributeModificationDateKey], options: .skipsHiddenFiles)) ?? []
        return items.contains { ((try? $0.resourceValues(forKeys: [.attributeModificationDateKey]))?.attributeModificationDate).map { $0 > since } ?? false }
    }

    private func archiveStem(_ name: String) -> String? {
        let lower = name.lowercased()
        guard let suffix = archiveSuffixes.first(where: { lower.hasSuffix($0) }) else { return nil }
        let stem = String(name.dropLast(suffix.count))
        return stem.isEmpty ? nil : stem
    }
}
