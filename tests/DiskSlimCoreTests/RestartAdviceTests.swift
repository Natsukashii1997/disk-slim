import Foundation
import Testing
@testable import DiskSlimCore

private func bj(_ s: String) -> Date { ISO8601DateFormatter().date(from: s + "+08:00")! }

/// issue #34：该重启时主动提醒，写明能拿回多少
@Suite struct RestartAdviceTests {
    let gb: Int64 = 1_073_741_824
    /// 北京时间 12 月 11 日 15:00
    let now = bj("2026-12-11T15:00:00")

    func status(used: Int64 = 11, total: Int64 = 13, daysUp: Double?) -> MemoryStatus {
        MemoryStatus(totalBytes: 24 * gb, level: .tight, usedPercent: 70, swapUsedBytes: used * gb, swapTotalBytes: total * gb,
                     bootedAt: daysUp.map { now.addingTimeInterval(-$0 * 86_400) })
    }
    var record: MemoryRecord { MemoryRecord(trackingSince: now.addingTimeInterval(-86_400)) }
    func advice(_ s: MemoryStatus?, free: Int64? = 100, record r: MemoryRecord? = nil) -> RestartAdvice? {
        RestartAdvice.make(status: s, free: free.map { $0 * gb }, record: r ?? record, now: now)
    }

    @Test func 能拿回的按整个交换文件算_不按用掉的() {
        let a = advice(status(used: 5, total: 13, daysUp: 3))
        #expect(a?.bytes == 13 * gb && a?.days == 3)
        #expect(a?.title.contains("13.0 GB") == true && a?.noticeTitle.contains("13.0 GB") == true && a?.why.contains("3 天没重启") == true)
        #expect(advice(status(used: 7, total: 7, daysUp: 10)) == nil, "借走不到 8 GB 不提")
        #expect(advice(status(used: 8, total: 8, daysUp: 10)) != nil)
        #expect(advice(nil) == nil)
    }

    @Test func 三天没重启才催_空间紧时满一天就催() {
        #expect(advice(status(daysUp: 2.9))?.due == false, "没到 3 天：首页列着，不发通知")
        #expect(advice(status(daysUp: 3))?.due == true)
        #expect(advice(status(daysUp: 1), free: 59)?.due == true)
        #expect(advice(status(daysUp: 1), free: 60)?.due == false)
        #expect(advice(status(daysUp: 0.9), free: 5)?.due == false, "刚重启过不到一天，不催第二次")
        #expect(advice(status(daysUp: 2), free: nil)?.due == false, "读不到可用空间，按平时的 3 天算")
        #expect(advice(status(daysUp: nil), free: 5)?.due == false, "读不到开机时间，不催")
    }

    @Test func 选了这周别问_到时间前不提() {
        var r = record
        r.restartQuietUntil = now.addingTimeInterval(1)
        #expect(advice(status(daysUp: 5), record: r) == nil)
        r.restartQuietUntil = now
        #expect(advice(status(daysUp: 5), record: r) != nil)
    }

    @Test func 通知写明能拿回多少_一天一次_能关() {
        let a = advice(status(daysUp: 3))
        func due(_ state: AlertState, at: Date, free: Int64 = 100, _ r: RestartAdvice?) -> [Alert] {
            Alerts.due(now: at, free: free * gb, samples: [], cards: nil, state: state, swap: 13 * gb, restart: r)
        }
        var state = AlertState()
        let sent = due(state, at: now, a)
        #expect(sent.map(\.key) == ["restart"] && sent.first?.title == "该重启电脑了，能拿回 13.0 GB")
        #expect(due(state, at: now, advice(status(daysUp: 2))).isEmpty)
        #expect(due(state, at: now, nil).isEmpty)
        #expect(due(state, at: bj("2026-12-11T00:10:00"), a).isEmpty, "半夜跨天不打扰")
        #expect(due(state, at: bj("2026-12-11T09:59:59"), a).isEmpty)
        #expect(due(state, at: bj("2026-12-11T10:00:00"), a).count == 1)
        state.sent["restart"] = "2026-12-11"
        #expect(due(state, at: now, a).isEmpty)
        #expect(due(state, at: bj("2026-12-12T10:00:00"), a).count == 1)
        var off = AlertState()
        off.settings.restart = false
        #expect(due(off, at: now, a).isEmpty)
    }

    @Test func 空间提醒里说过重启的_当天不再单独催() {
        let a = advice(status(daysUp: 3))
        let both = Alerts.due(now: now, free: 20 * gb, samples: [], cards: nil, state: AlertState(), swap: 13 * gb, restart: a)
        #expect(both.map(\.key) == ["lowSpace"] && both[0].body.contains("13.0 GB"))
        var state = AlertState()
        state.delivered(both[0], at: now)
        #expect(state.deliveredAt == now)
        #expect(Alerts.due(now: now, free: 40 * gb, samples: [], cards: nil, state: state, swap: 13 * gb, restart: a).isEmpty)
    }

    /// 审查 P1-01：上午空间告急时借走的还不多，提醒里没提重启；下午涨上来了，不能被它压掉
    @Test func 空间提醒里没提重启的_后来该重启了照催() {
        var state = AlertState()
        let morning = Alerts.due(now: bj("2026-12-11T10:30:00"), free: 20 * gb, samples: [], cards: nil, state: state, swap: 7 * gb, restart: nil)
        #expect(morning.map(\.key) == ["lowSpace"] && !morning[0].body.contains("重启"))
        state.delivered(morning[0], at: now)
        let later = Alerts.due(now: now, free: 20 * gb, samples: [], cards: nil, state: state, swap: 13 * gb, restart: advice(status(daysUp: 1), free: 20))
        #expect(later.map(\.key) == ["restart"])
    }

    func booked(at: Date) -> MemoryRecord {
        var r = record
        r.restartRemindAt = at
        r.restartQuietUntil = at
        return r
    }

    @Test func 今晚提醒我_到点才催_已经重启过就不催() {
        let r = booked(at: now)
        #expect(record.bookedRestart(status: status(daysUp: 5), now: now) == .wait, "没约")
        #expect(r.bookedRestart(status: status(daysUp: 1), now: now.addingTimeInterval(-1)) == .wait, "没到点")
        #expect(r.bookedRestart(status: nil, now: now) == .wait, "这一轮没读到内存，下一轮再说")
        #expect(r.bookedRestart(status: status(used: 0, total: 1, daysUp: 0.1), now: now) == .moot)
        guard case .send(let a, now) = r.bookedRestart(status: status(daysUp: 1), now: now) else { Issue.record("该催"); return }
        #expect(a.bytes == 13 * gb)
    }

    /// 审查 P1-02：通知没发出去（比如权限被拒），约定不能丢
    @Test func 约好的没发出去_下一轮还会再试_发出去了才划掉() {
        var r = booked(at: now)
        let s = status(daysUp: 1)
        _ = r.bookedRestart(status: s, now: now)
        guard case .send = r.bookedRestart(status: s, now: now.addingTimeInterval(300)) else { Issue.record("没送达，该再试"); return }
        r.bookedRestartDelivered(now, at: now)
        #expect(r.restartRemindAt == nil)
        #expect(r.bookedRestart(status: s, now: now.addingTimeInterval(300)) == .wait)
        #expect(advice(s, record: r) == nil, "接下来一天不再问")
        #expect(r.restartQuietUntil == now.addingTimeInterval(86_400))
    }

    /// 审查 P2-02：等系统回话时用户又改了主意，晚到的回话不能冲掉新选择
    @Test func 送达回话来晚了_不动新约定_不缩短这周别问() {
        let later = now.addingTimeInterval(3600), week = now.addingTimeInterval(7 * 86_400)
        var rebooked = booked(at: later)
        rebooked.bookedRestartDelivered(now, at: now)
        #expect(rebooked == booked(at: later))
        var quiet = booked(at: now)
        quiet.restartQuietUntil = week
        quiet.bookedRestartDelivered(now, at: now)
        #expect(quiet.restartRemindAt == nil && quiet.restartQuietUntil == week)
    }

    /// 审查 P2-01：到点那一刻自动检查先跑到，也只发约好的那一条
    @Test func 约了今晚_到点时自动那条让开() {
        let s = status(daysUp: 5)
        var r = booked(at: now)
        #expect(r.restartToAnnounce(status: s, free: 100 * gb, now: now) == nil)
        #expect(r.restartToAnnounce(status: s, free: 100 * gb, now: now.addingTimeInterval(600)) == nil, "还没送达，仍归约好的那条管")
        r.bookedRestartDelivered(now, at: now)
        #expect(r.restartToAnnounce(status: s, free: 100 * gb, now: now.addingTimeInterval(600)) == nil)
        #expect(record.restartToAnnounce(status: s, free: 100 * gb, now: now) != nil)
        #expect(record.restartToAnnounce(status: status(daysUp: 2), free: 100 * gb, now: now) == nil, "没到 3 天")
    }

    @Test func 旧设置文件没有这个开关_当打开() throws {
        let old = try JSONDecoder().decode(AlertSettings.self, from: Data(#"{"lowSpace":false,"autoClean":true}"#.utf8))
        #expect(old.restart && !old.lowSpace && old.autoClean)
        let off = try JSONDecoder().decode(AlertSettings.self, from: Data(#"{"restart":false}"#.utf8))
        #expect(!off.restart)
    }

    @Test func 北京时间几点() {
        #expect(BeijingTime.hour(bj("2026-12-11T00:00:00")) == 0)
        #expect(BeijingTime.hour(bj("2026-12-11T09:59:59")) == 9)
        #expect(BeijingTime.hour(bj("2026-12-11T23:59:59")) == 23)
    }
}
