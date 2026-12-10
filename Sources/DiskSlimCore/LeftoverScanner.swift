import Foundation

/// 做完事留下来、没人再看的大件（issue #31）：
/// - 证据目录里的旧安装包：每次装机、验证都留一份整个应用，2026-12-10 驿窗攒了 89 份、9.5 GB。同一个应用留最新 3 份，其余替用户挑好；
/// - 归档里说好要删的：`~/Archive/repos/待删/` 里的，和 `~/Archive/<目录>/README.md` 写着「到期可删：<日期>」并且过了期的。
///   这是用户自己的东西，只问、不替他勾。
/// 用户在确认页点了之后直接删，不进废纸篓（2026-12-10 常浩定：不清空废纸篓就腾不出空间）；自动清理不碰。
public struct LeftoverScanner {
    public static let keepCopies = 3
    static let pendingDelete = "Archive/repos/待删"
    /// 往证据目录里找几层：`evidence/<日期>-<主题>/<应用>.app`，有的多套一两层
    static let depth = 5

    let home: URL
    let now: Date
    let sizeOf: ([URL]) -> Int64
    let minBytes: Int64

    public init(home: URL, now: Date, minBytes: Int64 = 50 * 1_048_576, sizeOf: @escaping ([URL]) -> Int64 = allocatedSize) {
        self.home = home
        self.now = now
        self.minBytes = minBytes
        self.sizeOf = sizeOf
    }

    public func scan() -> [Finding] { oldCopies() + archives() }

    // MARK: 旧安装包

    func oldCopies() -> [Finding] {
        Self.copyGroups(home).compactMap { name, copies in
            let old = Array(copies.dropFirst(Self.keepCopies))
            if old.isEmpty { return nil }
            let bytes = sizeOf(old)
            if bytes < minBytes { return nil }
            return Finding(area: .hidden, category: Category.oldCopies, title: "\(name) 旧安装包 \(old.count) 份",
                           detail: "验证时留的旧版本，最新 \(Self.keepCopies) 份留着；旁边的截图和记录不动",
                           paths: old.map(\.path).sorted(), bytes: bytes, risk: .confirm, suggested: true, cleanup: .remove)
        }
    }

    /// 应用名 → 各份拷贝，新的在前；不同项目的证据目录分开数。
    /// 新旧取「主程序的修改时间」和「证据目录名里的日期」中早的那个：`cp -R` 会把旧包的时间改成今天，单看时间会把真正的新版挤掉。
    /// 目录名里没有日期的认不准先后，不列
    static func copyGroups(_ home: URL) -> [(String, [URL])] {
        let fm = FileManager.default
        let support = home.appendingPathComponent("Library/Application Support")
        struct Key: Hashable { let owner: String, name: String }
        var groups: [Key: [(url: URL, at: Date)]] = [:]
        for owner in (try? fm.contentsOfDirectory(atPath: support.path)) ?? [] {
            let evidence = support.appendingPathComponent(owner).appendingPathComponent("evidence")
            guard fm.fileExists(atPath: evidence.path), !hasSymlink(evidence.path, under: home),
                  let e = fm.enumerator(at: evidence, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: [],
                                        errorHandler: { _, _ in true }) else { continue }
            for case let u as URL in e {
                let v = try? u.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                if v?.isSymbolicLink == true { continue }
                if u.pathExtension == "app", v?.isDirectory == true {
                    e.skipDescendants()
                    let inside = u.deletingLastPathComponent().path.dropFirst(evidence.deletingLastPathComponent().path.count)
                    if let built = builtAt(u), let day = folderDay(String(inside)) {
                        groups[Key(owner: owner, name: appName(u)), default: []].append((u.standardizedFileURL, min(built, day)))
                    }
                } else if e.level >= depth {
                    e.skipDescendants()
                }
            }
        }
        return groups.sorted { ($0.key.name, $0.key.owner) < ($1.key.name, $1.key.owner) }.map { key, list in
            (key.name, list.sorted { ($0.at, $0.url.path) > ($1.at, $1.url.path) }.map(\.url))
        }
    }

    /// `PostPane-b4de44127820.app` → `PostPane`
    static func appName(_ app: URL) -> String {
        app.deletingPathExtension().lastPathComponent.replacingOccurrences(of: "-[0-9a-f]{7,40}$", with: "", options: .regularExpression)
    }

    /// 路径里最晚的那个日期（`2026-12-06-…`、`review-20261105-…`）当天结束的时刻
    static func folderDay(_ path: String) -> Date? {
        path.matches(of: #/20\d{2}-?\d{2}-?\d{2}/#).compactMap { day(String($0.output).replacingOccurrences(of: "-", with: "")) }.max()
    }

    /// `20261125` → 那一天结束的时刻（北京时间）；不是真实日期返回 nil
    private static func day(_ digits: String) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "Asia/Shanghai")
        f.dateFormat = "yyyyMMdd"
        f.isLenient = false
        return f.date(from: digits).map { $0.addingTimeInterval(86_400) }
    }

    private static func builtAt(_ app: URL) -> Date? {
        let dir = app.appendingPathComponent("Contents/MacOS")
        return ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [])
            .compactMap { (try? $0.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate }.max()
    }

    // MARK: 归档

    func archives() -> [Finding] {
        let fm = FileManager.default
        var found: [Finding] = []
        let pending = home.appendingPathComponent(Self.pendingDelete)
        if !hasSymlink(pending.path, under: home) {
            let items = ((try? fm.contentsOfDirectory(at: pending, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? [])
                .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
            let bytes = sizeOf(items)
            if !items.isEmpty, bytes >= minBytes {
                found.append(Finding(area: .hidden, category: Category.archive, title: "归档里「待删」的 \(items.count) 个目录",
                                     detail: "你之前移进「待删」的，一直没真删", paths: items.map(\.standardizedFileURL.path).sorted(),
                                     bytes: bytes, risk: .confirm, suggested: false, cleanup: .remove))
            }
        }
        let archive = home.appendingPathComponent("Archive")
        for dir in (try? fm.contentsOfDirectory(at: archive, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? [] {
            guard !hasSymlink(dir.path, under: home), let due = Self.dueDate(dir), due < now else { continue }
            let bytes = sizeOf([dir])
            if bytes < minBytes { continue }
            found.append(Finding(area: .hidden, category: Category.archive, title: "归档 \(dir.lastPathComponent)",
                                 detail: "说明里写着 \(BeijingTime.monthDay(due))到期可删，已经过了", paths: [dir.standardizedFileURL.path],
                                 bytes: bytes, risk: .confirm, suggested: false, cleanup: .remove))
        }
        return found
    }

    /// README 里「到期可删：2026-11-25」那一天结束的时刻（北京时间）。写了几个的按最晚的算（改过期）；没写、写得认不出返回 nil
    static func dueDate(_ dir: URL) -> Date? {
        guard let text = try? String(contentsOf: dir.appendingPathComponent("README.md"), encoding: .utf8) else { return nil }
        return text.matches(of: #/到期可删[:：]\s*(\d{4}-\d{2}-\d{2})/#).compactMap { day(String($0.output.1).replacingOccurrences(of: "-", with: "")) }.max()
    }

    // MARK: 执行前核对

    /// 位置和规则现在还成立吗（`SafetyGuard` 和执行前复核都用）：重新认一遍，不信传进来的清单。返回不清的原因
    static func refusal(_ paths: [String], home: URL, now: Date) -> String? {
        let old = Set(copyGroups(home).flatMap { $0.1.dropFirst(keepCopies) }.map(\.path))
        let pending = home.appendingPathComponent(pendingDelete).standardizedFileURL.path
        let archive = home.appendingPathComponent("Archive").standardizedFileURL.path
        for p in paths {
            let url = URL(fileURLWithPath: p).standardizedFileURL
            let parent = url.deletingLastPathComponent().path
            if old.contains(url.path) || parent == pending && !url.lastPathComponent.hasPrefix(".") { continue }
            if parent == archive, let due = dueDate(url), due < now { continue }
            return "已经不在可以清的范围里"
        }
        return nil
    }
}
