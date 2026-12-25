import DiskSlimCore
import Foundation
import ServiceManagement
import SwiftUI

/// 面板里的页面：首页 + 下钻页（2026-11-18 改版「替你判断」，issue #4）。
enum Page: Hashable {
    case home, picked, downloads, keep, records, growth, alerts, forceQuit
}

/// 首页顶上的「磁盘 | 内存」切换（第 11 批，预览 docs/design/ui-v9-memory-polish.html「定稿 · 一二结合」）
enum PanelTab { case disk, memory }

/// 首页白卡里展开的那一段
enum HomeDrawer { case ask, keep }

extension Finding {
    /// 能不能勾选（只展示、没有清理方式的不能）
    var selectable: Bool { risk != .readOnly && cleanup != .none }
}

struct Toast: Identifiable {
    let id = UUID()
    let text: String
    let canUndo: Bool
}

/// 自己点清理、真的腾出了空间时放的彩带（2026-11-18 常浩选「二版 彩带雨」，预览 docs/design/ui-v6-celebrate.html）
struct Celebration: Identifiable {
    let id = UUID()
    let at: Date
    /// 清理前、清理后的可用空间：顶卡大数字从前一个滚到后一个
    let fromBytes: Int64
    let toBytes: Int64
    let freedBytes: Int64
    let trashedBytes: Int64

    /// 彩带一共放多久；数字滚多久；结果提示多久后弹
    static let duration: TimeInterval = 2.8
    static let countUp: TimeInterval = 1.4
    static let toastDelay: TimeInterval = 1.2
}

/// 面板上现在显示什么：整体是 `Store` 的一个 `@Published`，改其中任何一项都会让界面重画（和拆开前一样）
struct PanelUI {
    /// 打开面板默认停在磁盘页；内存偏紧时切换条上的「内存」亮橙点，不自动跳页（2026-11-18 常浩同意计划）
    var tab: PanelTab = .disk
    var page: Page = .home
    var selected: Set<String> = []
    var expanded: Set<String> = []
    /// 首页白卡里展开了哪一段（打开面板时收起）
    var drawer: HomeDrawer?
    var confirming: [Finding]?
    var toast: Toast?
    /// 清理完成的彩带；过一会儿自动清掉（顶卡上的「+X GB」跟着消失）
    var celebration: Celebration?
}

/// 内存页（第 11 批）的读数和按钮状态
struct MemoryPanel {
    var drawer: HomeDrawer?
    var status: MemoryStatus?
    /// 最近一次读内存的时间（内存页顶栏「HH:mm 看过」）
    var at: Date?
    /// 正在读内存：顶栏 ↻ 转圈用
    var reading = false
    var usage: MemoryUsage?
    var plan: MemoryPlan?
    /// memory.json：曲线、每个应用最后一次被用的时间、会话忙闲、几个「别问」
    var record: MemoryRecord
    /// 强制退出页里点了一次「强制退出」、等第二下确认的那个应用（bundle id@pid，同一应用开两份也分得开）
    var forceArmed: String?
    /// 正在读内存或刚退出了程序、等它真的退出
    var working = false
}

@MainActor
final class Store: ObservableObject {
    @Published var report: ScanReport? { didSet { writeStatus() } }
    /// 每次读到可用空间都重写一份状态文件，给驿窗侧栏的挂件号码牌用（第 9 批）
    @Published var disk: DiskStatus? { didSet { writeStatus() } }
    @Published var scanning = false
    @Published var working = false
    /// 面板上现在显示什么（页、勾选、展开、确认框、提示、彩带）
    @Published var ui = PanelUI()
    /// 离屏截图用：把彩带和数字定格在第几秒；平时为 nil，按真实时间走
    var celebrationFrozenAt: TimeInterval?
    /// 每日记录（usage.json），首页曲线和涨幅页用
    @Published var samples: [UsageSample] = []
    /// 卡片上的「保留」「下周再问」（decisions.json）
    @Published var decisions: Decisions
    /// 提醒开关和发过的记录（alerts.json）
    @Published var alertState: AlertState
    /// 系统通知权限：false 时提醒设置页提示去系统设置打开
    @Published var notificationsAllowed: Bool?
    /// 操作记录里还有能放回的：首页常驻「撤销上一次」（不只清完后那 10 秒的提示）
    @Published var canUndo = false
    /// 第 8 批：桌面悬浮球开关，记在 UserDefaults；第 9 批挂进驿窗后默认关（PRD 3.5）
    @Published var floatingBallOn = UserDefaults.standard.object(forKey: "floatingBallOn") as? Bool ?? false {
        didSet { if !readOnly { UserDefaults.standard.set(floatingBallOn, forKey: "floatingBallOn") } }
    }
    /// 已经交给系统、还没回音的提醒：防止回音前又发一次
    var pendingAlerts: Set<String> = []

    // MARK: 内存（第 11 批）
    /// 内存页的读数、三段、记录和按钮状态
    @Published var mem: MemoryPanel
    /// 每次读内存加一；回来的结果代次不对就丢掉，免得旧读数盖掉新读数（审查低 10）
    var memGeneration = 0
    let memoryLog: MemoryLog
    var activationObserver: NSObjectProtocol?

    let home: URL
    private let usageLog: UsageLog
    private let decisionLog: DecisionLog
    private let alertStore: AlertStore
    /// 离屏截图、示例通知用：只读，不写任何记录，不发通知，不自动清理
    let readOnly: Bool
    /// 提醒和自动清理只在打包版里跑：调试版发不了通知，也不该把真实的「已发」记录和自动清理用掉
    private var alertsActive: Bool { !readOnly && Notifier.shared.available }
    /// 每次扫描加一；扫描结果回来时代次不对就丢掉（清理后的新扫描要盖过清理前发起的旧扫描）
    private var scanGeneration = 0

    /// 正在后台盘点全盘（约 1 分钟），不挡扫描和清理
    private var takingInventory = false
    /// 一小时内不连着盘：超时没量成的不会写记录，靠这个挡住
    private var inventoryTriedAt = Date.distantPast
    /// 最近两份盘点：涨幅页和提醒用
    @Published var inventory = InventoryRecord()

    /// 正在扫描或清理时，清理和撤销按钮都不能点
    var busy: Bool { scanning || working }

    /// 应用里那一个（退出时要问它是不是正在清理）
    static weak var main: Store?

    init(home: URL = FileManager.default.homeDirectoryForCurrentUser, readOnly: Bool = false) {
        self.home = home
        self.readOnly = readOnly
        usageLog = UsageLog.standard(home: home)
        decisionLog = DecisionLog.standard(home: home)
        alertStore = AlertStore.standard(home: home)
        memoryLog = MemoryLog.standard(home: home)
        mem = MemoryPanel(record: memoryLog.load(now: Date(), readOnly: readOnly))
        disk = diskStatus(of: home)
        samples = usageLog.load(readOnly: readOnly)
        decisions = decisionLog.load(readOnly: readOnly)
        alertState = alertStore.load(readOnly: readOnly)
        inventory = InventoryLog.standard(home: home).load()
        // 停机这段时间里谁用过记不到：从这次启动重新看满 4 小时再挑（审查中 3）
        if !readOnly { mem.record.restarted(at: Date()) }
        if !readOnly { Store.main = self }
        // 第一次运行：从下一个周五开始发周报，不补发装上之前那个周五的
        if !readOnly, Notifier.shared.available, alertState.sent["weekly"] == nil {
            alertState.sent["weekly"] = BeijingTime.dayKey(Weekly.lastReport(atOrBefore: Date()))
            try? alertStore.save(alertState)
        }
    }

    private var cleaner: Cleaner { Scan(home: home).cleaner() }

    // MARK: 扫描

    func refreshDisk() { disk = diskStatus(of: home) }

    /// 面板（悬浮球或驿窗挂件叫开的）开着没有，写进状态文件给驿窗挂件的光圈用
    var panelOpen = false {
        didSet {
            guard panelOpen != oldValue else { return }
            writeStatus()
            // 每次打开面板重新问一次通知权限：用户在系统设置里改了，首页提示跟着变（第四批 ②）
            if panelOpen { refreshNotificationPermission() }
        }
    }

    private func writeStatus() {
        guard !readOnly, let disk else { return }
        let now = Date()
        let picked = report.flatMap { PickedNumber.isTrusted(scannedAt: $0.scannedAt, now: now) ? total(oneClick($0)) : nil }
        try? StatusFile(disk: disk, now: now, panelOpen: panelOpen, pickedBytes: picked).write(to: StatusFile.url(home: home))
    }

    /// 打开面板时调用：没扫过、超过 10 分钟，或者「下载」里变过（刚用数码世界整理完）就重扫
    func scanIfStale() {
        refreshDisk()
        if let r = report, Date().timeIntervalSince(r.scannedAt) < 600,
           !DownloadsScanner.changed(home.appendingPathComponent("Downloads"), since: r.scannedAt) { return }
        scan()
    }

    /// `force` 为 true 时（清理、撤销之后）即使正在扫描也重新开始，旧的那次结果会被丢掉
    func scan(force: Bool = false) {
        if scanning && !force { return }
        scanGeneration += 1
        let generation = scanGeneration
        scanning = true
        let home = home
        Task.detached {
            let r = Scan(home: home).run()
            await MainActor.run {
                guard generation == self.scanGeneration else { return }
                self.apply(r)
                self.recordUsage(r)
                self.checkAlerts()
                if self.cleanAfterScan { self.cleanPicked(justScanned: true) } else { self.autoCleanIfDue() }
                self.takeInventoryIfStale()
            }
        }
    }

    /// 盘点旧了就在后台重盘，盘完再扫一次，把清单外的大目录换成新的。调试版、离屏截图不盘
    private func takeInventoryIfStale() {
        guard alertsActive, !takingInventory, Date().timeIntervalSince(inventoryTriedAt) >= 3600,
              inventory.isStale(canReadAll: InventoryRules.canReadAll(home: home), free: disk?.availableBytes, now: Date()) else { return }
        takingInventory = true
        inventoryTriedAt = Date()
        let home = home
        Task.detached(priority: .background) {
            let ok = Scan(home: home).takeInventory()
            let record = InventoryLog.standard(home: home).load()
            await MainActor.run {
                self.takingInventory = false
                guard ok else { return }
                self.inventory = record
                self.scan()
            }
        }
    }

    /// 清单外一天涨了很多的目录（给提醒用，名字写成 `~/…`）。两份盘点隔了一天以上的不算「一天」
    private var grownOutside: [UsageChange] {
        guard let old = inventory.previous, let new = inventory.latest, BeijingTime.dayNumber(new.at) == BeijingTime.dayNumber(Date()),
              BeijingTime.dayNumber(new.at) - BeijingTime.dayNumber(old.at) == 1 else { return [] }
        return InventoryRules.growth(old, new, home: home, minBytes: Alerts.growthBytes)
    }

    /// 只在真实扫描完成后记（不放进 apply：离屏截图也会调 apply）
    private func recordUsage(_ r: ScanReport) {
        guard !readOnly, let s = Usage.sample(from: r), let all = try? usageLog.record(s) else { return }
        samples = all
    }

    /// 应用开着时一直转的巡检，每 5 分钟一轮（名字里的 daily 是早期「每天检查一次」留下的）：
    /// - 每轮：读可用空间（很便宜）、记一次内存；可用空间比上次扫描时掉了 8 GB 以上，或者面板没开、扫描结果满 15 分钟（轮盘上写的「现在能清多少」要跟得上），就扫描。
    /// - 每 6 轮（30 分钟）：今天（北京时间）还没有记录，或者周报 / 自动清理到点了而扫描结果超过一小时，就在后台扫描一次
    ///   （扫描完成会写记录、查提醒、按需自动清理）；否则直接查提醒。
    func dailyLoop() async {
        guard !readOnly else { return }
        startMemoryTracking()
        var tick = 0
        while !Task.isCancelled {
            refreshDisk()
            sampleMemory()
            let now = Date()
            if Alerts.shouldRescanForDrop(free: disk?.availableBytes, freeAtScan: report?.disk?.availableBytes,
                                          scannedAt: report?.scannedAt, now: now)
                || PickedNumber.shouldRescan(scannedAt: report?.scannedAt, now: now, panelOpen: panelOpen, busy: busy) {
                scan()
            } else if tick % 6 == 0 {
                if needsScan(now: now) { scan() } else { checkAlerts(); autoCleanIfDue() }
            }
            tick += 1
            try? await Task.sleep(nanoseconds: 300_000_000_000)
        }
    }

    private func needsScan(now: Date) -> Bool {
        Alerts.needsScan(now: now, samples: samples, scannedAt: report?.scannedAt, state: alertState,
                         notificationsAllowed: notificationsAllowed, free: disk?.availableBytes)
    }

    // MARK: 提醒

    /// 周报要催的卡片（不含「下周再问」的）；没扫描过时为空
    var cards: [WeeklyCard] { report.map { Weekly.cards($0.findings, decisions: decisions, now: Date()) } ?? [] }

    func checkAlerts() {
        guard alertsActive else { return }
        let now = Date()
        let due = Alerts.due(now: now, free: disk?.availableBytes, samples: samples,
                             cards: report == nil ? nil : cards, state: alertState,
                             cleanable: total(findings(.picked).filter { $0.cleanup != .trash }),
                             swap: mem.status?.swapTotalBytes ?? 0,
                             restart: mem.record.restartToAnnounce(status: mem.status, free: disk?.availableBytes, now: now), grown: grownOutside)
        var state = alertState
        // 只有系统确实收下了才记「已发」：权限被拒时不记，打开权限后还能补发
        for a in due where !pendingAlerts.contains(a.key) {
            pendingAlerts.insert(a.key)
            Notifier.shared.send(title: a.title, body: a.body) { ok, _ in
                Task { @MainActor in
                    self.pendingAlerts.remove(a.key)
                    self.notificationsAllowed = ok
                    guard ok else { return }
                    var s = self.alertState
                    s.delivered(a, at: Date())
                    self.saveAlerts(s)
                }
            }
        }
        // 周报到点时没有要决定的：记成这周已处理，免得每小时重扫一次去等卡片。
        // 下载文件夹没读到（比如没授权）时不算，授权后本周还能提醒
        let friday = Weekly.lastReport(atOrBefore: now)
        if state.settings.weekly, let r = report, r.downloadsBytes != nil, cards.isEmpty { state.sent["weekly"] = BeijingTime.dayKey(friday) }
        if state != alertState { saveAlerts(state) }
    }

    // MARK: 开机自启

    /// 只在装进「应用程序」后才能开：从 dist/ 注册的话，搬走或重新打包就失效了
    var installedInApplications: Bool {
        Bundle.main.bundlePath.hasPrefix("/Applications/") && Bundle.main.bundleURL.pathExtension == "app"
            && Bundle.main.bundleIdentifier == "local.nat.disk-slim"
    }
    @Published var loginItemOn = SMAppService.mainApp.status == .enabled
    @Published var loginItemError: String?

    func setLoginItem(_ on: Bool) {
        guard !readOnly, installedInApplications else { return }
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginItemError = nil
        } catch {
            loginItemError = "没设置成功：\(error.localizedDescription)"
        }
        refreshLoginItem()
        if on && SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
    }

    /// 用户可能在系统设置里改过：打开提醒设置页时重读
    func refreshLoginItem() {
        let status = SMAppService.mainApp.status
        loginItemOn = status == .enabled
        if status == .requiresApproval { loginItemError = "要在「系统设置 › 通用 › 登录项」里允许磁盘瘦身" }
    }

    // MARK: 授权

    /// 读不全的位置（多半是没给「完全磁盘访问权限」）：首页提示去授权
    var unreadable: [String] { report?.needsAccess ?? [] }

    func openFullDiskAccessSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") { NSWorkspace.shared.open(url) }
    }

    func openNotificationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=local.nat.disk-slim") { NSWorkspace.shared.open(url) }
    }

    func refreshNotificationPermission() {
        guard alertsActive else { return }
        Notifier.shared.allowed { ok in Task { @MainActor in self.notificationsAllowed = ok } }
    }

    func setSetting(_ key: WritableKeyPath<AlertSettings, Bool>, _ on: Bool) {
        var state = alertState
        state.settings[keyPath: key] = on
        // 重新打开周报：从下一个周五开始，不补发关着期间的
        if key == \.weekly, on { state.sent["weekly"] = BeijingTime.dayKey(Weekly.lastReport(atOrBefore: Date())) }
        saveAlerts(state)
    }

    private func saveAlerts(_ state: AlertState) {
        alertState = state
        if !readOnly { try? alertStore.save(state) }
    }

    /// 自动清理（默认关）：可用低于 60 GB、离上次至少 2 小时时，只清「看不见的」里安全、默认勾选的项，加上没在用的共用编译中间产物；下载文件夹不动
    func autoCleanIfDue() {
        // 用户正在确认清理、或者刚清完还能撤销时不插队，下一轮再说（这时不记今天已跑）
        guard Alerts.mayAutoCleanNow(active: alertsActive, busy: busy, confirming: ui.confirming != nil || panelOpen, // 面板开着时用户可能正在看清单
                                     undoOffered: ui.toast?.canUndo == true, hasReport: report != nil,
                                     now: Date(), free: disk?.availableBytes, state: alertState),
              let r = report else { return }
        var state = alertState
        state.autoCleanAt = Date()
        saveAlerts(state)
        let picks = Alerts.autoCleanPicks(r.findings, unpicked: unpicked, decisions: decisions)
        guard !picks.isEmpty else {
            // 没有要清的项也收一下上次断在暂存目录里的
            let cleaner = cleaner
            Task.detached { _ = cleaner.tidyStaging() }
            return
        }
        working = true
        let cleaner = cleaner
        Task.detached {
            let batch = cleaner.clean(picks)
            await MainActor.run {
                self.working = false
                // 什么都没清掉（都在用或被跳过）就不打扰
                let gained = batch.freedBytes + batch.trashedBytes
                if gained > 0 {
                    let text = Self.summary(batch)
                    if self.ui.toast == nil { self.ui.toast = Toast(text: "自动清理：" + text, canUndo: false) }
                    Notifier.shared.send(title: "自动清理腾出了 \(formatBytes(gained))", body: text)
                }
                self.report = nil
                self.scan(force: true)
            }
        }
    }

    // MARK: 每周卡片

    func keep(_ card: WeeklyCard) { decide { $0.keep(card, now: Date()) } }
    func snooze(_ card: WeeklyCard) { decide { $0.snooze(card, now: Date()) } }

    private func decide(_ change: (inout Decisions) -> Void) {
        var d = decisions
        change(&d)
        decisions = d
        if !readOnly {
            do { try decisionLog.save(d) } catch {
                ui.toast = Toast(text: "这个决定没保存成功（\(error.localizedDescription)），重启后会忘掉。", canUndo: false)
            }
        }
        // 选了保留的项马上不再默认勾选
        if let r = report {
            let findings = applyDecisions(r.findings, d)
            report = r.with(findings: findings)
            ui.selected.subtract(findings.filter { d.isKept($0) }.map(\.id))
        }
    }

    func apply(_ r: ScanReport) {
        // 扫描时从磁盘读决定；万一上次保存失败，这里再用内存里的套一次，选过保留的不会又被勾上
        let r = r.with(findings: applyDecisions(r.findings, decisions))
        report = r
        disk = r.disk
        if !readOnly { canUndo = cleaner.canUndo() }
        // 确认框里还是旧扫描的清单：收起来，按新结果重新确认
        if ui.confirming != nil {
            ui.confirming = nil
            ui.toast = Toast(text: "扫描结果更新了，请重新选择后再确认清理。", canUndo: false)
        }
        ui.selected = r.preselected(unpicked: unpicked)
        scanning = false
    }

    // MARK: 查询

    /// 最近 7 天每天最后一份记录
    var dailySamples: [UsageSample] { Usage.daily(samples, now: Date()) }

    /// 涨幅排行里某个位置对应哪个下钻页：只认里面有能勾选清理的项的那一页（「其他」、废纸篓、只展示的、已经扫不到的都没有）
    func pageFor(part name: String) -> Page? {
        if name == Usage.downloads { return .downloads }
        return report?.findings.first { $0.area == .hidden && $0.selectable && Usage.partName($0) == name }.map(page(of:))
    }

    /// 首页三段：替你挑好的 / 要你说一句 / 先不动 / 对话记录（选过「保留」的一律先不动）
    func bucket(_ f: Finding) -> Bucket { f.bucket(now: Date(), kept: decisions.isKept(f)) }

    /// 每一项在哪个下钻页：下载文件夹的都在下载页，看不见的按三段分
    func page(of f: Finding) -> Page {
        if f.area == .downloads { return .downloads }
        switch bucket(f) {
        case .picked: return .picked
        case .records: return .records
        case .ask, .keep: return .keep
        }
    }

    func findings(_ page: Page) -> [Finding] {
        guard let all = report?.findings else { return [] }
        // 「替你挑好的」页把下载里挑好的也列上，和首页按钮清的是同一批
        if page == .picked { return all.filter { bucket($0) == .picked } }
        // 「先不动的」页和首页那一段同一批：下载里先不动的也列上，再加上清不了、要问的看不见的项
        if page == .keep { return all.filter { bucket($0) == .keep || (bucket($0) == .ask && $0.area == .hidden) } }
        return all.filter { self.page(of: $0) == page }
    }
    func picked(_ page: Page) -> [Finding] { findings(page).filter { $0.selectable && ui.selected.contains($0.id) } }
    /// 首页「一键清理」：替你挑好的里还勾着的
    var suggestedPicks: [Finding] { picked(.picked) }
    /// 「要你说一句」：能清的按卡片（下载按分组），清不了的（虚拟机）单列，只能选留着；内存借走的硬盘走 `restartAdvice`
    var askCards: [WeeklyCard] { report.map { Weekly.cards($0.findings, decisions: decisions, now: Date(), includeSnoozed: true) } ?? [] }
    var askInfo: [Finding] { report?.findings.filter { bucket($0) == .ask && !$0.cleanup.runnable && $0.kind != .swap } ?? [] }
    /// 「先不动」：看得见、看不见的都算，大的在前
    var keepList: [Finding] { (report?.findings.filter { bucket($0) == .keep } ?? []).sorted { $0.bytes > $1.bytes } }

    /// 单独一项选「留着」（虚拟机这类清不了的）
    func keep(_ f: Finding) { keep(WeeklyCard(id: f.id, tag: f.category, title: f.title, why: f.detail, findings: [f])) }

    /// 只打开废纸篓给用户看；清不清空由用户自己决定（PRD 第 5 节：永不自动清空）
    func openTrash() { NSWorkspace.shared.open(home.appendingPathComponent(".Trash")) }

    func toggle(_ f: Finding) {
        guard f.selectable else { return }
        if ui.selected.contains(f.id) {
            ui.selected.remove(f.id)
            unpicked.append(f)
        } else {
            ui.selected.insert(f.id)
            unpicked.removeAll { $0.matches(any: [f]) }
        }
        writeStatus() // 轮盘上写的「能清多少」跟着变
    }

    // MARK: 清理

    /// 轮盘点了「立即清理」，还在等扫描
    private var cleanAfterScan = false
    /// 用户在面板上取消过勾选的：重扫之后、轮盘来清的时候都照样不算，重新勾上才算；退出应用就忘掉（要一直留着的，用每项的「留着」）
    private var unpicked: [Finding] = []
    private func oneClick(_ r: ScanReport) -> [Finding] { r.oneClick(now: Date(), unpicked: unpicked) { decisions.isKept($0) } }

    /// 数码世界的轮盘点「立即清理」：直接清，不出确认页（2026-12-24 常浩定）；清哪些见 `ScanReport.oneClick`。每一项动手前照样按规则复核。
    /// 扫描结果超过 5 分钟、或者「下载」变过就先重扫，清的是现在的清单；刚为这次点击扫完的不再看时间，免得扫得慢时一直重扫
    func cleanPicked(justScanned: Bool = false) {
        ui.page = .home
        ui.tab = .disk
        ui.confirming = nil
        if working { return }
        guard !scanning, let r = report, justScanned || (Date().timeIntervalSince(r.scannedAt) < 300 && !DownloadsScanner.changed(home.appendingPathComponent("Downloads"), since: r.scannedAt)) else {
            cleanAfterScan = true
            ui.toast = Toast(text: "正在看哪些能清，看完马上清。", canUndo: false)
            return scan()
        }
        cleanAfterScan = false
        let picks = oneClick(r)
        if picks.isEmpty { ui.toast = Toast(text: "现在没有能直接清的。", canUndo: false) } else { clean(picks, confirmed: false) }
    }

    func askToClean(_ list: [Finding]) { if !list.isEmpty && !busy { ui.confirming = list } }

    /// `confirmed`：用户刚在确认页点了。轮盘来的不算，删了找不回的过不了清理器那一道
    func clean(_ list: [Finding], confirmed: Bool) {
        ui.confirming = nil
        guard !busy else {
            ui.toast = Toast(text: "正在扫描或清理，没有执行。等它结束再点一次。", canUndo: false)
            return
        }
        working = true
        ui.toast = nil
        let cleaner = Scan(home: home).cleaner(userConfirmed: confirmed)
        Task.detached {
            let batch = cleaner.clean(list)
            await MainActor.run {
                self.working = false
                let toast = Toast(text: Self.summary(batch), canUndo: batch.trashedBytes > 0 && batch.note == nil)
                let before = self.disk?.availableBytes
                // 马上重读可用空间，不等那次几十秒的重新扫描，数字才能当场滚上去
                self.refreshDisk()
                if batch.freedBytes + batch.trashedBytes > 0, let before, let after = self.disk?.availableBytes {
                    self.celebrate(Celebration(at: Date(), fromBytes: before, toBytes: after,
                                               freedBytes: batch.freedBytes, trashedBytes: batch.trashedBytes), toast: toast)
                } else {
                    self.ui.toast = toast
                }
                self.report = nil
                self.scan(force: true)
            }
        }
    }

    /// 放彩带：结果提示晚一点弹，彩带放完、再停一会儿后把「+X GB」收掉
    private func celebrate(_ c: Celebration, toast: Toast) {
        ui.celebration = c
        Task {
            try? await Task.sleep(nanoseconds: UInt64(Celebration.toastDelay * 1e9))
            if self.ui.celebration?.id == c.id, self.ui.toast == nil { self.ui.toast = toast }
            // 彩带放完：刷新一次，让每帧刷新的时钟停下来
            try? await Task.sleep(nanoseconds: UInt64((Celebration.duration - Celebration.toastDelay + 0.1) * 1e9))
            if self.ui.celebration?.id == c.id { self.objectWillChange.send() }
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            if self.ui.celebration?.id == c.id { self.ui.celebration = nil }
        }
    }

    func undo() {
        guard !working else { return }
        ui.toast = nil
        working = true
        let cleaner = cleaner
        Task.detached {
            let lines = cleaner.undoLast()
            await MainActor.run {
                let placed = lines.filter { $0.hasPrefix(Cleaner.restoredPrefix) }.count
                let others = lines.filter { !$0.hasPrefix(Cleaner.restoredPrefix) }
                var text = placed > 0 ? "已放回 \(placed) 项" : ""
                if !others.isEmpty { text += (text.isEmpty ? "" : "；") + others.joined(separator: "；") }
                self.working = false
                self.ui.toast = Toast(text: text, canUndo: false)
                self.report = nil
                self.scan(force: true)
            }
        }
    }

    nonisolated static func summary(_ b: Batch) -> String {
        var parts: [String] = []
        if b.trashedBytes > 0 { parts.append("移到废纸篓 \(formatBytes(b.trashedBytes))（清空后才释放）") }
        if b.freedBytes > 0 { parts.append("已释放 \(formatBytes(b.freedBytes))") }
        let skipped = b.items.filter { $0.outcome != .done }.count
        if skipped > 0 { parts.append("\(skipped) 项没清（正在使用、刚有变化、已经不在或没装对应工具）") }
        var text = parts.isEmpty ? "没有清理任何东西" : parts.joined(separator: "，")
        if let note = b.note { text += "。注意：\(note)" }
        return text
    }
}
