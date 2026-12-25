import Foundation

/// 提醒规则的开关（docs/PRD.md 4.3）。
public struct AlertSettings: Codable, Equatable {
    /// 可用低于 30 GB 时发通知
    public var lowSpace = true
    /// 某个被跟踪的位置一天涨超过 10 GB（不含正好 10 GB）时发通知
    public var growth = true
    /// 每周五 18:00 发周报（只问首页「要你说一句」里的事）
    public var weekly = true
    /// 该重启时发通知，写明能拿回多少（`RestartAdvice`）
    public var restart = true
    /// 自动清理「安全」的缓存和构建产物：默认关闭；打开后只在可用低于 60 GB 时执行，两次之间至少隔 2 小时（`Alerts.autoCleanGap`）
    public var autoClean = false

    /// 会发通知的提醒有没有开着一个（自动清理不算）
    public var wantsNotifications: Bool { lowSpace || growth || weekly || restart }

    public init() {}

    /// 宽松地读：缺哪个开关就用默认值，其他照读；autoClean 读不出来一律当关
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        lowSpace = (try? c.decodeIfPresent(Bool.self, forKey: .lowSpace)) ?? nil ?? true
        growth = (try? c.decodeIfPresent(Bool.self, forKey: .growth)) ?? nil ?? true
        weekly = (try? c.decodeIfPresent(Bool.self, forKey: .weekly)) ?? nil ?? true
        restart = (try? c.decodeIfPresent(Bool.self, forKey: .restart)) ?? nil ?? true
        autoClean = (try? c.decodeIfPresent(Bool.self, forKey: .autoClean)) ?? nil ?? false
    }
}

/// alerts.json：开关 + 各条提醒上次发在哪天，免得重复发。
public struct AlertState: Codable, Equatable {
    public var settings = AlertSettings()
    /// 提醒的键 → 发过的北京日期（周报记的是那个周五的日期）
    public var sent: [String: String] = [:]
    /// 自动清理上次执行的时间（第 7 批起：两次之间至少隔 `autoCleanGap`，不再是每天一次）
    public var autoCleanAt: Date?
    /// 系统最近一次真的收下一条提醒的时间（第四批起记）。`sent` 不能当送达看：首次运行预填周报、
    /// 周报没卡片时记成已处理，都会写 `sent`，和通知发没发出去无关（审查必须修 1）。`diskslim doctor` 只看这一项
    public var deliveredAt: Date?

    public init() {}

    /// 系统收下了这条提醒
    public mutating func delivered(_ a: Alert, at now: Date) {
        sent[a.key] = a.day
        if a.tellsRestart { sent["restart"] = a.day }
        deliveredAt = now
    }

    /// 宽松地读：缺字段或某个字段坏了只用那个字段的默认值，不把开关和「发过」记录一起丢掉
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        settings = (try? c.decodeIfPresent(AlertSettings.self, forKey: .settings)) ?? nil ?? AlertSettings()
        sent = (try? c.decodeIfPresent([String: String].self, forKey: .sent)) ?? nil ?? [:]
        // 第三批起存 ISO 文本；之前存的是数字（离 2001-01-01 的秒数），两种都认
        autoCleanAt = (try? c.decodeIfPresent(Date.self, forKey: .autoCleanAt)) ?? nil
            ?? ((try? c.decodeIfPresent(Double.self, forKey: .autoCleanAt)) ?? nil).map(Date.init(timeIntervalSinceReferenceDate:))
        deliveredAt = (try? c.decodeIfPresent(Date.self, forKey: .deliveredAt)) ?? nil
    }
}

public struct AlertStore {
    public let url: URL
    var file: RecordFile<AlertState> { RecordFile(url: url) }

    public init(url: URL) { self.url = url }

    public static func standard(home: URL) -> AlertStore {
        AlertStore(url: home.appendingPathComponent("Library/Application Support/disk-slim/alerts.json"))
    }

    /// 读不出来按默认值（自动清理默认关，读坏了也不会被打开）；内容坏了先改名留底（`readOnly` 时不挪）
    public func load(readOnly: Bool = false) -> AlertState { file.load(readOnly: readOnly).value ?? AlertState() }

    public func save(_ state: AlertState) throws { try file.save(state) }
}

/// 一条要发的系统通知
public struct Alert: Equatable {
    /// 去重用：同一个键一天（周报是一周）只发一次
    public let key: String
    /// 记进 `sent` 的日期
    public let day: String
    public let title: String
    public let body: String
    /// 正文里已经说了重启能拿回多少：发出去后当天不再单独催重启
    public var tellsRestart = false
}

public enum Alerts {
    public static let lowSpaceBytes = SpaceLevel.criticalBytes
    public static let growthBytes: Int64 = 10 * 1_073_741_824
    public static let autoCleanBelow = SpaceLevel.lowBytes
    /// 每 5 分钟读一次可用空间；比上次扫描时掉了这么多、且离上次扫描至少 30 分钟，就马上扫描（扫描完会按需自动清理）
    public static let dropRescanBytes: Int64 = 8 * 1_073_741_824
    public static let dropRescanGap: TimeInterval = 30 * 60

    /// 掉得快就马上扫描，不等每天的检查
    public static func shouldRescanForDrop(free: Int64?, freeAtScan: Int64?, scannedAt: Date?, now: Date) -> Bool {
        guard let free, let freeAtScan, let scannedAt else { return false }
        return freeAtScan - free >= dropRescanBytes && now.timeIntervalSince(scannedAt) >= dropRescanGap
    }

    /// 现在该发哪些提醒。`free` 为 nil（读不到磁盘）时不判断空间；`cards` 为 nil（还没扫描）时不发周报。
    /// `cleanable` 是一键能清掉的，`swap` 是内存借走的硬盘，`restart` 是该不该重启，`grown` 是盘点里清单外一天涨了很多的目录：提醒里直接说清怎么办
    public static func due(now: Date, free: Int64?, samples: [UsageSample], cards: [WeeklyCard]?, state: AlertState,
                           cleanable: Int64 = 0, swap: Int64 = 0, restart: RestartAdvice? = nil, grown: [UsageChange] = []) -> [Alert] {
        let today = BeijingTime.dayKey(now)
        let s = state.settings
        let tellsRestart = swap >= Finding.swapAskBytes
        var list: [Alert] = []

        if s.lowSpace, let free, free < lowSpaceBytes, state.sent["lowSpace"] != today {
            list.append(Alert(key: "lowSpace", day: today, title: "磁盘只剩 \(formatBytes(free))",
                              body: lowSpaceBody(cleanable: cleanable, swap: swap), tellsRestart: tellsRestart))
        }
        // 今天提醒过了还在往下掉，快用光时（写文件会开始失败）再催一次；不和上面那条同时发
        if s.lowSpace, let free, free < dangerBytes, state.sent["lowSpace"] == today, state.sent["danger"] != today {
            list.append(Alert(key: "danger", day: today, title: "磁盘快满了，只剩 \(formatBytes(free))",
                              body: lowSpaceBody(cleanable: cleanable, swap: swap), tellsRestart: tellsRestart))
        }

        // 该重启了。空间提醒里说过重启能拿回多少的，同一天不再单独催（没说到的照催）；北京时间 10 点以后才发，半夜跨天时不打扰
        if s.restart, let restart, restart.due, BeijingTime.hour(now) >= restartFromHour, state.sent["restart"] != today,
           !list.contains(where: \.tellsRestart) {
            list.append(Alert(key: "restart", day: today, title: restart.noticeTitle, body: restart.why))
        }

        // 今天的记录和昨天的比；位置变化超过 10 GB 才提醒。「其他」不是被跟踪的位置；
        // 废纸篓涨是因为刚把东西移进去，空间没变多少，也不报
        if s.growth, let (new, old) = Usage.latestAndPrevious(Usage.daily(samples, days: 2, now: now)),
           BeijingTime.dayNumber(new.at) == BeijingTime.dayNumber(now),
           BeijingTime.dayNumber(new.at) - BeijingTime.dayNumber(old.at) == 1 {
            for c in Usage.changes(from: old, to: new) where c.delta > growthBytes && c.name != Usage.untracked && c.name != Usage.trash {
                let key = "growth|" + c.name
                if state.sent[key] == today { continue }
                list.append(Alert(key: key, day: today, title: "\(c.name) 一天涨了 \(formatBytes(c.delta))",
                                  body: "点侧边的扫帚浮游兽 › 涨幅，看看是谁。"))
            }
        }

        // 清单外的目录也一样：一天涨了 10 GB 以上
        if s.growth {
            for c in grown where c.delta > growthBytes && state.sent["growth|" + c.name] != today {
                list.append(Alert(key: "growth|" + c.name, day: today, title: "\(c.name) 一天涨了 \(formatBytes(c.delta))",
                                  body: "和昨天的全盘盘点比。点侧边的扫帚浮游兽 › 涨幅，看看是谁。"))
            }
        }

        // 最近一个周五 18:00 之后还没发过就发（周六才打开应用也能补上），没有要决定的就不打扰
        if s.weekly, let cards, !cards.isEmpty {
            let friday = BeijingTime.dayKey(Weekly.lastReport(atOrBefore: now))
            if state.sent["weekly"] != friday {
                let total = cards.reduce(Int64(0)) { $0 + $1.bytes }
                list.append(Alert(key: "weekly", day: friday, title: "本周瘦身：\(cards.count) 件要你说一句",
                                  body: "一共能腾出 \(formatBytes(total))。打开磁盘瘦身，在「要你说一句」里点一下就行。"))
            }
        }
        return list
    }

    static let restartFromHour = 10

    /// 低于 10 GB 再催一次
    public static let dangerBytes: Int64 = 10 * 1_073_741_824

    static func lowSpaceBody(cleanable: Int64, swap: Int64) -> String {
        var parts: [String] = []
        if cleanable >= 1_073_741_824 { parts.append("点侧边的扫帚浮游兽，一键能清 \(formatBytes(cleanable))。") }
        if swap >= Finding.swapAskBytes { parts.append("内存借走了 \(formatBytes(swap)) 硬盘，重启电脑就能拿回来。") }
        return parts.isEmpty ? "点侧边的扫帚浮游兽，看看是谁占着。" : parts.joined()
    }

    /// 自动清理两次之间至少隔多久：postpane 这类项目一天能涨 50 GB，每天一次压不住
    public static let autoCleanGap: TimeInterval = 2 * 3600

    /// 自动清理现在该不该跑：开关打开、可用低于 60 GB、离上次至少 2 小时
    public static func shouldAutoClean(now: Date, free: Int64?, state: AlertState) -> Bool {
        guard state.settings.autoClean, let free, free < autoCleanBelow else { return false }
        guard let last = state.autoCleanAt else { return true }
        return now.timeIntervalSince(last) >= autoCleanGap || last > now
    }

    /// 每 5 分钟那一轮要不要重新扫描：今天还没记过每日空间、还没扫描过；或上次扫描已过 1 小时、
    /// 而且周报该发没发（通知被拒时不算，发不出去也就一直「没发」，不为它反复扫描）或自动清理到点了
    public static func needsScan(now: Date, samples: [UsageSample], scannedAt: Date?, state: AlertState,
                                 notificationsAllowed: Bool?, free: Int64?) -> Bool {
        let today = BeijingTime.dayKey(now)
        if !samples.contains(where: { BeijingTime.dayKey($0.at) == today }) { return true }
        guard let scannedAt else { return true }
        if now.timeIntervalSince(scannedAt) < 3600 { return false }
        let weeklyPending = state.settings.weekly && notificationsAllowed != false
            && state.sent["weekly"] != BeijingTime.dayKey(Weekly.lastReport(atOrBefore: now))
        return weeklyPending || shouldAutoClean(now: now, free: free, state: state)
    }

    /// 自动清理现在能不能插进来：提醒在跑（打包版、非只读）、没在扫描或清理、用户没在确认清理、
    /// 刚清完还能撤销时不插队，有扫描结果，并且 `shouldAutoClean` 到点了
    public static func mayAutoCleanNow(active: Bool, busy: Bool, confirming: Bool, undoOffered: Bool, hasReport: Bool,
                                       now: Date, free: Int64?, state: AlertState) -> Bool {
        active && !busy && !confirming && !undoOffered && hasReport && shouldAutoClean(now: now, free: free, state: state)
    }

    /// 自动清理只动「看不见的」里安全、默认勾选的项（缓存、可再生的构建产物）；下载文件夹里的用户文件一律不动。
    /// 「需确认」的只有共用编译中间产物例外（issue #62）：它白天一直有人编译，空得出来的时候没人点一键清理。
    /// 没在用才会默认勾选，动手前还要再判一遍；用户这次取消过勾选的（`unpicked`）不清，
    /// 说过「留着」的也不清：涨过 1 GB「留着」作废是为了在面板上再问一次，自动清理不问，所以不看涨幅
    public static func autoCleanPicks(_ findings: [Finding], unpicked: [Finding] = [], decisions: Decisions = Decisions()) -> [Finding] {
        findings.filter {
            $0.area == .hidden && $0.suggested && $0.cleanup.runnable && !$0.irreplaceable
                && ($0.risk == .safe || ($0.risk == .confirm && $0.category == Category.sharedBuild && !$0.matches(any: unpicked) && !decisions.everKept($0)))
        }
    }
}
