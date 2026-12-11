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

    @Test func 空间提醒里已经说了重启_当天不再单独催() {
        let a = advice(status(daysUp: 3))
        let both = Alerts.due(now: now, free: 20 * gb, samples: [], cards: nil, state: AlertState(), swap: 13 * gb, restart: a)
        #expect(both.map(\.key) == ["lowSpace"] && both[0].body.contains("13.0 GB"))
        var state = AlertState()
        state.sent["lowSpace"] = "2026-12-11"
        #expect(Alerts.due(now: now, free: 40 * gb, samples: [], cards: nil, state: state, swap: 13 * gb, restart: a).isEmpty)
    }

    @Test func 今晚提醒我_到点催一次_已经重启过就不催() {
        var r = record
        r.restartRemindAt = now
        r.restartQuietUntil = now
        var early = r
        #expect(early.takeRestartReminder(status: status(daysUp: 1), now: now.addingTimeInterval(-1)) == nil && early == r, "没到点不动")
        var unread = r
        #expect(unread.takeRestartReminder(status: nil, now: now) == nil && unread == r, "这一轮没读到内存，下一轮再说")

        var rebooted = r
        #expect(rebooted.takeRestartReminder(status: status(used: 0, total: 1, daysUp: 0.1), now: now) == nil)
        #expect(rebooted.restartRemindAt == nil, "约定划掉，不再反复看")

        let got = r.takeRestartReminder(status: status(daysUp: 1), now: now)
        #expect(got?.bytes == 13 * gb)
        #expect(r.restartRemindAt == nil && r.restartQuietUntil == now.addingTimeInterval(86_400))
        #expect(r.takeRestartReminder(status: status(daysUp: 1), now: now) == nil)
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
