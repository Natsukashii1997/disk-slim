import Foundation

/// 全盘盘点（issue #31）：清单里没有的大目录也要叫得出名字。
/// 原来只认已知位置，清单外涨多少都归进「其他（没跟踪的地方）」，说得出涨了、说不出是谁。
/// 盘点用系统自带的 `du` 走一遍主目录和装软件的几个地方（本机 480 万个文件约 1 分钟），只读；每天一次，或者空间掉得快时再来一次。
public struct Inventory: Codable, Equatable {
    public let at: Date
    /// 盘点时的可用空间：之后掉了很多就该重新盘点
    public let freeBytes: Int64
    /// 绝对路径 → 占用，只留 `keepBytes` 以上的
    public let sizes: [String: Int64]
    /// 没有「完全磁盘访问权限」时盘的：微信、飞书这些应用自己的资料库量不到（本机约 90 GB）
    public let limited: Bool
    /// 数据卷已用的里面，这次没量到的有多少；查不到已用多少时为 nil
    public let missedBytes: Int64?
    /// `du` 说读不了的目录。就算有完全磁盘访问权限，系统保护的也总有几百个，不能见一个就算残缺：
    /// 看这次新读不了的里面，有没有上次量到过的
    public let blocked: [String]

    public init(at: Date, freeBytes: Int64, sizes: [String: Int64], limited: Bool = false, missedBytes: Int64? = nil, blocked: [String] = []) {
        self.blocked = blocked
        self.at = at
        self.freeBytes = freeBytes
        self.sizes = sizes
        self.limited = limited
        self.missedBytes = missedBytes
    }

    /// 宽松地读：以后加字段、缺字段都不把整份作废（L-08）
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        at = try c.decode(Date.self, forKey: .at)
        sizes = try c.decode([String: Int64].self, forKey: .sizes)
        freeBytes = (try? c.decodeIfPresent(Int64.self, forKey: .freeBytes)) ?? nil ?? 0
        limited = (try? c.decodeIfPresent(Bool.self, forKey: .limited)) ?? nil ?? false
        missedBytes = (try? c.decodeIfPresent(Int64.self, forKey: .missedBytes)) ?? nil
        blocked = (try? c.decodeIfPresent([String].self, forKey: .blocked)) ?? nil ?? []
    }

    /// 和 `old` 比是不是残缺：少了权限，或者上次量到过的地方这次读不了、整个根都没量到
    func worse(than old: Inventory) -> Bool {
        if limited && !old.limited { return true }
        // 三天都这样就认了：不然目录真清掉了、又碰巧多了个读不了的，会一直停在旧的那份
        if at.timeIntervalSince(old.at) >= 3 * 86_400 { return false }
        let newly = Set(blocked).subtracting(old.blocked)
        if newly.contains(where: { old.sizes[$0] != nil }) { return true }
        // 上次只记到它的上级：最近的那一级这次少了 1 GB 以上，多半是少量了它
        for p in newly {
            var q = InventoryRules.parent(p)
            while q != "/" && old.sizes[q] == nil { q = InventoryRules.parent(q) }
            if let before = old.sizes[q], before - (sizes[q] ?? 0) >= 1_073_741_824 { return true }
        }
        return old.sizes.keys.contains { old.sizes[InventoryRules.parent($0)] == nil && sizes[$0] == nil && newly.contains($0) }
    }

    /// 去掉这几处（连同里面的），并从每一层上级里扣掉
    public func removing(_ paths: some Sequence<String>) -> Inventory {
        let gone = Set(paths)
        if gone.isEmpty { return self }
        func inside(_ p: String) -> Bool {
            var q = p
            while q != "/" && !q.isEmpty { if gone.contains(q) { return true }; q = InventoryRules.parent(q) }
            return false
        }
        var left = sizes
        for p in gone {
            // 只扣最外面那一层的：它的上级也在名单里时，上级已经整个扣过了
            guard let bytes = sizes[p], !inside(InventoryRules.parent(p)) else { continue }
            var q = InventoryRules.parent(p)
            while q != "/" && !q.isEmpty { left[q] = left[q].map { max(0, $0 - bytes) }; q = InventoryRules.parent(q) }
        }
        return Inventory(at: at, freeBytes: freeBytes, sizes: left.filter { !inside($0.key) }, limited: limited, missedBytes: missedBytes, blocked: blocked)
    }
}

/// inventory.json：最近一份，和它之前那一天的一份（比谁涨了）
public struct InventoryRecord: Codable, Equatable {
    public var latest: Inventory?
    public var previous: Inventory?
    /// 最近一次盘的时间，盘得不全、没记下来的也算：不然权限掉了会盘完又盘，停不下来
    public var attemptedAt: Date?
    /// 最近一次盘的时候有没有完全磁盘访问权限（没有为 true）。2026-12-11 之前写的记录没有这个键，为 nil
    public var attemptedLimited: Bool?
    public init() {}

    /// 该不该重盘。`canReadAll` 是现在有没有完全磁盘访问权限：有了，之前没权限时盘的那次就不算数。
    /// 只看最近一次：有权限补盘过一次就回到一天一次，没记下来也不连着盘
    public func isStale(canReadAll: Bool, free: Int64?, now: Date) -> Bool {
        guard canReadAll, lastTryLimited else {
            return InventoryRules.isStale(latest, attemptedAt: attemptedAt, free: free, now: now)
        }
        return InventoryRules.isStale(latest.flatMap { $0.limited ? nil : $0 }, free: free, now: now)
    }

    /// 旧记录没写明的：最近一次没记下来，多半是没权限的那种，按没权限算
    private var lastTryLimited: Bool {
        if let attemptedLimited { return attemptedLimited }
        guard let latest else { return false }
        return latest.limited || (attemptedAt ?? latest.at) > latest.at
    }

    /// 同一天（北京时间）重盘只换最新那份，前一天的留着比。
    /// 没权限的命令行盘出来的是残缺的，不拿它盖掉应用盘的完整一份（G-39：量不到不等于没有）
    public mutating func add(_ new: Inventory) {
        attemptedAt = new.at
        attemptedLimited = new.limited
        if let latest, new.worse(than: latest) { return }
        if let old = latest, BeijingTime.dayKey(old.at) != BeijingTime.dayKey(new.at) { previous = old }
        latest = new
    }
}

public struct InventoryLog {
    public let url: URL
    var file: RecordFile<InventoryRecord> { RecordFile(url: url) }
    public init(url: URL) { self.url = url }
    public static func standard(home: URL) -> InventoryLog {
        InventoryLog(url: home.appendingPathComponent("Library/Application Support/disk-slim/inventory.json"))
    }
    public func load() -> InventoryRecord { file.load(readOnly: true).value ?? InventoryRecord() }
    @discardableResult
    public func record(_ new: Inventory) throws -> InventoryRecord {
        try file.update { latest in
            var r = latest.value ?? InventoryRecord()
            r.add(new)
            return r
        }
    }
}

/// 盘点里的一块：某个目录，或者某个目录里除了已单列的以外剩下的
public struct Bulk: Equatable {
    public let path: String
    public let bytes: Int64
    /// 里面的大件另外单列了，这里只算剩下的
    public let rest: Bool
}

public enum InventoryRules {
    /// 走几层：`~/Documents/ChatGPT/个人/work/<项目>/target` 六层
    static let depth = 6
    /// 这几个只看总数：装的应用按一个个应用列，其余不往下说
    static let systemDepth = 1
    static let keepBytes: Int64 = 100 * 1_048_576
    /// 单列的门槛
    public static let bulkBytes: Int64 = 2 * 1_073_741_824
    /// 没量到的超过这么多才提
    static let missedNoteBytes: Int64 = 10 * 1_073_741_824
    /// 主目录以外还盘哪里（数据卷上的）
    public static let systemRoots = ["/Applications", "/Library", "/opt", "/usr/local", "/Users/Shared", "/private/var",
                                     "/System/Volumes/Data/System", "/System/Volumes/Data/macOS"]
    /// 不量这个：Chrome 每次启动留一份签名克隆，和应用共用磁盘块，`du` 每份都按全额算
    /// （2026-12-10 显示 250 GB，删了几乎不释放，L-17）
    static let ignored = "com.google.Chrome.code_sign_clone"

    /// 多久重盘：一天一次；可用空间和盘点时差了 8 GB 以上（掉得快，或刚清完），一小时后就能再盘。
    /// `attemptedAt` 是最近一次盘的时间，盘得不全没记下来的也算
    /// 外面用 `InventoryRecord.isStale`，它还看权限变没变
    static func isStale(_ last: Inventory?, attemptedAt: Date? = nil, free: Int64?, now: Date) -> Bool {
        guard let last, last.at <= now else { return attemptedAt.map { now.timeIntervalSince($0) >= 6 * 3600 || $0 > now } ?? true }
        let tried = max(last.at, attemptedAt.map { $0 > now ? last.at : $0 } ?? last.at)
        let age = now.timeIntervalSince(tried)
        if BeijingTime.dayKey(tried) != BeijingTime.dayKey(now), age >= 6 * 3600 { return true }
        // 最近一次没记下来的，不知道那时的可用空间：等到明天
        guard let free, tried == last.at else { return false }
        return age >= 3600 && abs(last.freeBytes - free) >= Alerts.dropRescanBytes
    }

    /// 现在有没有完全磁盘访问权限。两处都看：只放行了其中一处的也不算
    public static func canReadAll(home: URL) -> Bool {
        !["Library/Safari", ".Trash"].contains { blockedByPrivacy(home.appendingPathComponent($0)) }
    }

    /// 每日记录已经在跟的位置：它们涨了由原来的提醒管，不再报成「清单外」的（废纸篓涨本来就不提醒）
    public static func tracked(home: URL) -> [String] {
        (KnownPlaces.all.flatMap(\.paths) + ["Downloads", ".Trash"]).map { home.appendingPathComponent($0).standardizedFileURL.path }
    }

    /// `du -k` 的输出（大小、制表符、路径）。认不出的行跳过；`root` 再小也留着（知道量到了）。
    /// 目录名里有换行时会拆成两行，前半行可能和真目录同名：同名的取大的
    static func parse(_ output: String, root: String? = nil) -> [String: Int64] {
        var sizes: [String: Int64] = [:]
        for line in output.split(separator: "\n") {
            guard let tab = line.firstIndex(of: "\t"), let kb = Int64(line[..<tab]), kb >= 0, kb < 1 << 40 else { continue }
            let bytes = kb * 1024
            let path = String(line[line.index(after: tab)...])
            if bytes >= keepBytes || path == root { sizes[path] = max(bytes, sizes[path] ?? 0) }
        }
        return sizes
    }

    /// 量一遍。超时、一个目录都没量到时返回 nil，不拿半份结果当真（G-39）。
    /// 个别目录没权限时 `du` 退出码是 1，量到的照用
    public static func measure(home: URL, runner: CommandRunner, free: Int64?, now: Date, systemRoots: [String] = systemRoots) -> Inventory? {
        var sizes: [String: Int64] = [:], blocked: [String] = []
        // 量之前就问：量到一半才给的权限，前面量过的还是残缺的
        let limited = !canReadAll(home: home)
        for (root, depth) in [(home.standardizedFileURL.path, depth)] + systemRoots.map({ ($0, systemDepth) }) {
            let r = runner.run(["/bin/sh", "-c", "exec \"$@\" 2>&1", "sh", "/usr/bin/nice", "-n", "15", "/usr/bin/du", "-xk", "-I", ignored, "-d", String(depth), root], cwd: nil)
            blocked += blockedPaths(r.output)
            let part = r.status == 0 || r.status == 1 ? parse(r.output, root: root) : [:]
            if part[root] == nil {
                if root == home.standardizedFileURL.path { return nil }
                continue
            }
            sizes.merge(part) { $1 }
        }
        let measured = sizes.filter { sizes[parent($0.key)] == nil }.reduce(Int64(0)) { $0 + $1.value }
        return Inventory(at: now, freeBytes: free ?? 0, sizes: sizes,
                         limited: limited,
                         missedBytes: usedOnVolume(of: home, runner: runner).map { max(0, $0 - measured) }, blocked: blocked.sorted())
    }

    /// `du: <路径>: Operation not permitted` 这样的行
    static func blockedPaths(_ output: String) -> [String] {
        output.split(separator: "\n").compactMap { line in
            guard line.hasPrefix("du: "), let colon = line.range(of: ": ", options: .backwards), colon.lowerBound > line.index(line.startIndex, offsetBy: 3) else { return nil }
            return String(line[line.index(line.startIndex, offsetBy: 4)..<colon.lowerBound])
        }
    }

    /// 主目录所在的卷已用多少。`df` 的「已用」只算这个卷自己的，不含系统卷和交换文件
    static func usedOnVolume(of home: URL, runner: CommandRunner) -> Int64? {
        let r = runner.run(["/bin/df", "-k", home.path], cwd: nil)
        guard r.status == 0, let line = r.output.split(separator: "\n").last else { return nil }
        let cols = line.split(separator: " ", omittingEmptySubsequences: true)
        return cols.count > 3 ? Int64(cols[2]).map { $0 * 1024 } : nil
    }

    /// 清单外的大块头：从各个根往下走，每一块去掉清单里已经有的（`covered`：路径 → 占用），剩下 1 GB 以上的单列。
    /// 里面还有 1 GB 以上的子目录就接着往下，说到具体是哪个；剩余部分够大的写「其余」。
    public static func bulks(_ inv: Inventory, covered: [String: Int64], home: URL, minBytes: Int64 = bulkBytes) -> [Bulk] {
        var children: [String: [String]] = [:]
        for p in inv.sizes.keys { children[parent(p), default: []].append(p) }
        // 每一块里清单已经算过的：把每个已知位置的占用记到它的每一层上级
        var known: [String: Int64] = [:]
        for (p, bytes) in covered {
            var q = p
            while q != "/" && !q.isEmpty { known[q, default: 0] += bytes; q = parent(q) }
        }
        func inside(_ p: String) -> Bool {
            var q = p
            while q != "/" && !q.isEmpty { if covered[q] != nil { return true }; q = parent(q) }
            return false
        }
        func left(_ p: String) -> Int64 { inside(p) ? 0 : max(0, (inv.sizes[p] ?? 0) - (known[p] ?? 0)) }
        func walk(_ p: String) -> [Bulk] {
            let total = left(p)
            if total < minBytes { return [] }
            let bigs = (children[p] ?? []).filter { left($0) >= minBytes }
            if bigs.isEmpty { return [Bulk(path: p, bytes: total, rest: known[p] != nil)] }
            let rest = total - bigs.reduce(0) { $0 + left($1) }
            return bigs.flatMap(walk) + (rest >= minBytes ? [Bulk(path: p, bytes: rest, rest: true)] : [])
        }
        let roots = inv.sizes.keys.filter { inv.sizes[parent($0)] == nil }
        return roots.flatMap(walk).sorted { ($0.bytes, $1.path) > ($1.bytes, $0.path) }
    }

    /// 两份盘点之间谁涨得多：涨了 `minBytes` 以上的目录，说到最里面那一层。两份里都有的才比，
    /// 新冒出来的按从 0 涨起算，但上一级也得量到过（不然说不准是新的还是上次没量到）
    public static func growth(from old: Inventory, to new: Inventory, minBytes: Int64) -> [UsageChange] {
        // 一份有权限、一份没权限，差的是看不看得到，不是涨没涨
        if old.limited != new.limited { return [] }
        var grown: [String: Int64] = [:]
        for (p, bytes) in new.sizes {
            guard let before = old.sizes[p] ?? (old.sizes[parent(p)] != nil ? 0 : nil), bytes - before >= minBytes else { continue }
            grown[p] = bytes - before
        }
        let parents = Set(grown.keys.map(parent))
        return grown.filter { !parents.contains($0.key) }.map { UsageChange(name: $0.key, delta: $0.value) }.sorted { $0.delta > $1.delta }
    }

    /// 清单外谁涨了，名字写成给人看的。提醒、涨幅页、命令行都用这一个
    public static func growth(_ old: Inventory, _ new: Inventory, home: URL, minBytes: Int64) -> [UsageChange] {
        // 编译产物也由每日记录管（「某项目 · 编译产物」），同一件事不报两遍
        let h = home.standardizedFileURL.path
        let builds = Set(old.sizes.keys).union(new.sizes.keys).filter { p in
            let last = p.split(separator: "/").last ?? ""
            return last == "target" || last == ".build" || (last == ".claude" && parent(p) != h)
        }
        let skip = tracked(home: home) + builds
        return growth(from: old.removing(skip), to: new.removing(skip), minBytes: minBytes).map { UsageChange(name: display($0.name, home: home), delta: $0.delta) }
    }

    /// 给人看的路径：主目录写成 `~`
    public static func display(_ path: String, home: URL) -> String {
        let h = home.standardizedFileURL.path
        return path == h ? "~" : path.hasPrefix(h + "/") ? "~" + path.dropFirst(h.count) : path
    }

    /// 认得出来历的说一句，认不出的照实说
    static func note(_ path: String, rest: Bool, home: URL) -> String {
        let p = display(path, home: home)
        let hints: [(String, String)] = [
            ("/Applications", "装的应用；不用的自己卸载"),
            ("/Library", "系统和应用共用的组件"),
            ("/opt", "Homebrew 装的工具"),
            ("/private/var", "系统的日志和临时文件，系统自己管"),
            ("/System/Volumes/Data", "系统文件，系统自己管"),
            ("~/Library/Containers/com.tencent.xinWeChat", "微信的聊天图片和文件，在微信的存储空间设置里清"),
            ("~/Library/Containers/com.tencent.WeWorkMac", "企业微信的聊天图片和文件，在企业微信设置里清"),
            ("~/Library/Group Containers/XY6NLV7YTS", "飞书的聊天图片和文件，在飞书设置里清"),
            ("~/Library/Containers", "应用自己的资料，在那个应用里清"),
            ("~/Library/Group Containers", "应用自己的资料，在那个应用里清"),
            ("~/Library/Messages", "信息里的图片和附件"),
            ("~/Library/Mail", "邮件和附件"),
            ("~/Library/Application Support", "应用的数据，别手动删，在那个应用里清"),
            ("~/Library/Caches", "应用的缓存，还没核过能不能删"),
            ("~/Documents/ChatGPT/个人/work", "项目目录"),
            ("~/.codex", "Codex 的数据"),
            ("~/.claude", "Claude 的数据"),
            ("~/.hermes", "Hermes 的程序和缓存"),
            ("~/Pictures", "照片"),
            ("~/Movies", "视频"),
            ("~/Library/Application Support/Claude/Partitions", "Claude 内置浏览器的数据，在 Claude 设置 › 存储里清"),
            ("~/Sandbox", "临时试验目录，做完的可以整个删"),
            ("~/Archive", "归档"),
        ]
        let hint = p.hasSuffix("/evidence") ? "验证留下的截图和记录"
            : hints.first(where: { p == $0.0 || p.hasPrefix($0.0 + "/") || p.hasPrefix($0.0 + ".") })?.1 ?? "不认识，没法替你判断"
        return rest ? "\(hint)（里面的大件已单列，这里是其余的）" : hint
    }

    static let missedTitle = "没量到的地方"

    /// 首页顶卡「谁占着」用的大类：一句「清单外的大目录 271 GB」等于没说，按放在哪分开
    public static func group(_ f: Finding) -> String {
        if f.title == missedTitle { return missedTitle }
        let groups: [(String, String)] = [
            ("/Applications", "装的应用"), ("~/Library/Containers", "微信、飞书这些应用的资料"), ("~/Library/Group Containers", "微信、飞书这些应用的资料"),
            ("~/Library", "应用数据"), ("~/Documents/ChatGPT/个人/work", "项目目录"), ("~/Sandbox", "临时试验目录"), ("~/Archive", "归档"), ("~", "其他文件夹"),
        ]
        return groups.first { f.title == $0.0 || f.title.hasPrefix($0.0 + "/") || f.title.hasPrefix($0.0 + " ") }?.1 ?? "系统"
    }

    static func parent(_ path: String) -> String {
        guard let i = path.lastIndex(of: "/"), i != path.startIndex else { return "/" }
        return String(path[..<i])
    }

    /// 变成「先不动」里的项：只告诉用户在哪、多大，本应用不删
    public static func findings(_ inv: Inventory, covered: [String: Int64], home: URL, minBytes: Int64 = bulkBytes) -> [Finding] {
        var list = bulks(inv, covered: covered, home: home, minBytes: minBytes).map { b in
            Finding(area: .hidden, category: Category.bulk, title: display(b.path, home: home) + (b.rest ? " 其余" : ""),
                    detail: note(b.path, rest: b.rest, home: home), paths: [b.path], bytes: b.bytes,
                    risk: .confirm, suggested: false, cleanup: .none)
        }
        if let missed = inv.missedBytes, missed >= missedNoteBytes {
            list.append(Finding(area: .hidden, category: Category.bulk, title: missedTitle,
                                detail: inv.limited ? "这次盘点没有完全磁盘访问权限，看不到微信、飞书这些应用自己的资料" : "系统保护的位置，谁都看不到",
                                paths: ["/"], bytes: missed, risk: .confirm, suggested: false, cleanup: .none))
        }
        return list.sorted { $0.bytes > $1.bytes }
    }
}
