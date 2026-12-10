import Foundation

/// 做完事留下来、没人再看的大件（issue #31）：
/// - 证据目录里的旧安装包：每次装机、验证都留一份整个应用，2026-12-10 驿窗攒了 89 份、9.5 GB。同一个应用留最近 3 次的，3 天内的一律不动，其余替用户挑好；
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
        Self.oldCopies(home, now: now).compactMap { name, old in
            if old.isEmpty { return nil }
            let bytes = sizeOf(old)
            if bytes < minBytes { return nil }
            return Finding(area: .hidden, category: Category.oldCopies, title: "\(name) 旧安装包 \(old.count) 份",
                           detail: "验证时留的旧版本，最近 \(Self.keepCopies) 次的留着；旁边的截图和记录不动",
                           paths: old.map(\.path).sorted(), bytes: bytes, risk: .confirm, suggested: true, cleanup: .remove)
        }
    }

    /// 应用名 → 可以清的旧拷贝；不同项目的证据目录分开数。一个证据目录算一次（回退验证会一次拷进好几份），
    /// 留最近 3 次，3 天内的一律不动：认错先后时也不会碰到刚装的。
    /// 新旧取「主程序的修改时间」和「证据目录名里的日期」中早的那个：`cp -R` 会把旧包的时间改成今天，单看时间会把真正的新版挤掉。
    /// 目录名里没有日期的认不准先后，不列
    static func oldCopies(_ home: URL, now: Date) -> [(String, [URL])] {
        let fm = FileManager.default
        let support = home.appendingPathComponent("Library/Application Support")
        struct Key: Hashable { let owner: String, name: String }
        var groups: [Key: [(url: URL, at: Date, slot: String)]] = [:]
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
                    // 证据目录往下到它的各级目录名。按层级取，不按路径长度截：系统给的路径可能多一段 /private
                    let inside = u.pathComponents.suffix(e.level).dropLast()
                    if let slot = inside.first, let built = builtAt(u), let day = folderDay(inside.joined(separator: "/")) {
                        groups[Key(owner: owner, name: appName(u)), default: []].append((u.standardizedFileURL, min(built, day), slot))
                    }
                } else if e.level >= depth {
                    e.skipDescendants()
                }
            }
        }
        return groups.sorted { ($0.key.name, $0.key.owner) < ($1.key.name, $1.key.owner) }.map { key, list in
            let slots = Dictionary(grouping: list, by: \.slot).mapValues { $0.map(\.at).max()! }
            let kept = Set(slots.sorted { ($0.value, $0.key) > ($1.value, $1.key) }.prefix(keepCopies).map(\.key))
            return (key.name, list.filter { !kept.contains($0.slot) && now.timeIntervalSince($0.at) >= 3 * 86_400 }.map(\.url))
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
            // `repos` 是装着所有归档仓库的总目录，里面说要删的在「待删」里，不整个当一个归档
            guard dir.lastPathComponent != "repos", !hasSymlink(dir.path, under: home), let due = Self.dueDate(dir), due < now else { continue }
            let bytes = sizeOf([dir])
            if bytes < minBytes { continue }
            found.append(Finding(area: .hidden, category: Category.archive, title: "归档 \(dir.lastPathComponent)",
                                 detail: "说明里写着 \(BeijingTime.monthDay(due))到期可删，已经过了", paths: [dir.standardizedFileURL.path],
                                 bytes: bytes, risk: .confirm, suggested: false, cleanup: .remove))
        }
        return found
    }

    /// README 里单独一行写着「到期可删：2026-11-25」的，那一天结束的时刻（北京时间）。别的写法一律当拿不准，返回 nil 不列：
    /// 句子里提到的、带划线的、写了几个不一样的、日期认不出的；全文有不想删的意思的；还有比它更晚的日期的（多半是改过期）
    static func dueDate(_ dir: URL) -> Date? {
        guard let text = try? String(contentsOf: dir.appendingPathComponent("README.md"), encoding: .utf8),
              !text.contains(#/不要删|别删|勿删|不能删|不删|先不|作废|取消|延期|延到|延长|推迟|暂缓|保留|留档|留着|别动|勿动/#) else { return nil }
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        let dues = lines.compactMap { $0.wholeMatch(of: #/(?:[-*] )?到期可删[:：]\s*(\d{4}-\d{2}-\d{2})/#).map { String($0.output.1) } }
        guard Set(dues).count == 1, dues.count == text.matches(of: #/到期可删/#).count,
              let due = day(dues[0].replacingOccurrences(of: "-", with: "")) else { return nil }
        let latest = text.matches(of: #/(20\d{2})\s*[-\/.年]\s*(\d{1,2})\s*[-\/.月]\s*(\d{1,2})/#).compactMap { m -> Date? in
            guard let y = Int(m.output.1), let mo = Int(m.output.2), let d = Int(m.output.3) else { return nil }
            return day(String(format: "%04d%02d%02d", y, mo, d))
        }.max()
        return latest.map { $0 > due } == true ? nil : due
    }

    // MARK: 执行前核对

    /// 位置和规则现在还成立吗（`SafetyGuard` 和执行前复核都用）：重新认一遍，不信传进来的清单。返回不清的原因
    static func refusal(_ paths: [String], home: URL, now: Date) -> String? {
        let old = Set(oldCopies(home, now: now).flatMap(\.1).map(\.path))
        let pending = home.appendingPathComponent(pendingDelete).standardizedFileURL.path
        let archive = home.appendingPathComponent("Archive").standardizedFileURL.path
        for p in paths {
            let url = URL(fileURLWithPath: p).standardizedFileURL
            let parent = url.deletingLastPathComponent().path
            // 扫描后被换成文件、链接的不删：和扫描时一样只认真目录
            var st = stat()
            guard lstat(url.path, &st) == 0, st.st_mode & S_IFMT == S_IFDIR else { return "已经不在了，或不是原来的目录" }
            if old.contains(url.path) || parent == pending && !url.lastPathComponent.hasPrefix(".") { continue }
            if parent == archive, url.lastPathComponent != "repos", let due = dueDate(url), due < now { continue }
            return "已经不在可以清的范围里"
        }
        return nil
    }
}
