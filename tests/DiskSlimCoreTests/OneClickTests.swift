import Foundation
import Testing
@testable import DiskSlimCore

/// 数码世界的轮盘「立即清理」清哪些（issue #56）
@Suite struct OneClickTests {
    let now = Date(timeIntervalSince1970: 1_798_000_000)

    func item(_ category: String, _ paths: [String], bytes: Int64 = 1, suggested: Bool = true, cleanup: Cleanup = .remove) -> Finding {
        Finding(area: .hidden, category: category, title: category, detail: "", paths: paths, bytes: bytes, risk: .confirm, suggested: suggested, cleanup: cleanup)
    }
    func report(_ list: [Finding]) -> ScanReport { ScanReport(scannedAt: now, seconds: 0, disk: nil, findings: list) }
    func ids(_ r: ScanReport, unpicked: [Finding] = [], kept: (Finding) -> Bool = { _ in false }) -> [String] {
        r.oneClick(now: now, unpicked: unpicked, kept: kept).map(\.id)
    }

    @Test func 清的是替你挑好的_没建议清的和清不了的不算() {
        let build = item(Category.sharedBuild, ["/h/.cargo/build/a"]), cache = item(Category.appCache, ["/h/c"], suggested: false), vm = item(Category.vm, ["/h/v"], cleanup: .none)
        #expect(ids(report([build, cache, vm])) == [build.id])
    }

    /// 第 1 轮审查 P2-04：删了找不回的，常浩定的是在确认页点了才删，没说过轮盘可以直接删
    @Test func 删了找不回的不清() {
        let list = [Category.oldCopies, Category.archive, Category.codexSubtasks].map { item($0, ["/h/\($0)"]) }
        #expect(ids(report(list)).isEmpty)
    }

    /// 第 1 轮审查 P1-01：面板上取消了勾选，轮盘照样清掉
    @Test func 取消过勾选的不清_也不再默认勾上_重扫后多了位置照样认得() {
        let a = item(Category.sharedBuild, ["/h/.cargo/build/a"]), b = item(Category.appCache, ["/h/c1", "/h/c2"])
        let rescanned = item(Category.appCache, ["/h/c2", "/h/c3"])
        #expect(rescanned.id != b.id)
        for r in [report([a, b]), report([a, rescanned])] {
            #expect(ids(r, unpicked: [b]) == [a.id])
            #expect(r.preselected(unpicked: [b]) == [a.id])
        }
    }

    @Test func 同一个位置换了分类_不算取消过() {
        let before = item(Category.appCache, ["/h/c"]), after = item(Category.sharedBuild, ["/h/c"])
        #expect(ids(report([after]), unpicked: [before]) == [after.id])
    }

    @Test func 说过留着的不清() {
        let a = item(Category.sharedBuild, ["/h/.cargo/build/a"]), b = item(Category.appCache, ["/h/c"])
        #expect(ids(report([a, b])) { $0.id == b.id } == [a.id])
    }

    /// 应用里没有自动测试的那几行，至少钉住接的是哪个函数
    @Test func 应用按这份清单清_也按它报大小_轮盘来的不算确认过() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let store = try String(contentsOf: root.appendingPathComponent("Sources/DiskSlimApp/Store.swift"), encoding: .utf8)
        #expect(store.contains("let picked = report.flatMap { PickedNumber.isTrusted(scannedAt: $0.scannedAt, now: now) ? total(oneClick($0)) : nil }"))
        // 报的数会自己更新：每 5 分钟那一轮问一次要不要重扫（issue #58）
        #expect(store.contains("|| PickedNumber.shouldRescan(scannedAt: report?.scannedAt, now: now, panelOpen: panelOpen, busy: busy) {\n                scan()"))
        #expect(store.contains("let picks = oneClick(r)"))
        #expect(store.contains("clean(picks, confirmed: false)"))
        #expect(store.contains("cleaner(userConfirmed: confirmed)"))
        #expect(store.contains("ui.selected = r.preselected(unpicked: unpicked)"))
        #expect(store.contains("let picks = Alerts.autoCleanPicks(r.findings, unpicked: unpicked, decisions: decisions)"))
        let views = try String(contentsOf: root.appendingPathComponent("Sources/DiskSlimApp/Views.swift"), encoding: .utf8)
        #expect(views.components(separatedBy: "confirmed: true").count == 2)
    }
}
