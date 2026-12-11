import Foundation

/// 「该重启电脑了」（issue #34）：内存不够时系统借硬盘顶着，只有重启才还得回来。
/// 首页那一条、内存页那一问、系统通知都从这里取数。应用只提醒，重启由用户自己做。
public struct RestartAdvice: Equatable {
    /// 开机满几天
    public let days: Int
    /// 重启能拿回多少：占着硬盘的是整个交换文件，按总大小算，不按用掉的那部分
    public let bytes: Int64
    /// 该主动催了：开机 3 天以上；或开机满 1 天、可用又低于 60 GB。不到这条线只在首页列着
    public let due: Bool

    /// 借走不到 8 GB，或用户选了「今晚提醒我」「这周别问」还没到时间：nil
    public static func make(status: MemoryStatus?, free: Int64?, record: MemoryRecord, now: Date) -> RestartAdvice? {
        guard let s = status, s.swapTotalBytes >= MemoryRules.restartSwap,
              !(record.restartQuietUntil.map { $0 > now } ?? false) else { return nil }
        let uptime = s.bootedAt.map { now.timeIntervalSince($0) } ?? 0
        let low = free.map { $0 < SpaceLevel.lowBytes } ?? false
        return RestartAdvice(days: max(0, Int(uptime / 86_400)), bytes: s.swapTotalBytes,
                             due: uptime >= (low ? MemoryRules.restartUptimeLow : MemoryRules.restartUptime))
    }

    public var title: String { "重启电脑，能拿回 \(formatBytes(bytes))" }
    public var why: String {
        "内存不够用，系统借走了这么多硬盘\(days >= 1 ? "，已经 \(days) 天没重启" : "")。存好文件、等手上的任务跑完，再自己重启。"
    }
    public var noticeTitle: String { "该重启电脑了，能拿回 \(formatBytes(bytes))" }
}

extension MemoryRecord {
    /// 「今晚提醒我」到点了没有：到点就划掉这次约定。约好之后已经重启过、没什么可拿回的，返回 nil，不再催；
    /// 要催的，接下来一天不再问
    public mutating func takeRestartReminder(status: MemoryStatus?, now: Date) -> RestartAdvice? {
        guard let at = restartRemindAt, at <= now, status != nil else { return nil }
        restartRemindAt = nil
        guard let advice = RestartAdvice.make(status: status, free: nil, record: self, now: now) else { return nil }
        restartQuietUntil = now.addingTimeInterval(86_400)
        return advice
    }
}
