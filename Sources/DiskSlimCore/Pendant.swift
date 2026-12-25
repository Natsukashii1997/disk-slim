import CoreGraphics
import Foundation

// 第 9 批：接进驿窗侧栏。驿窗在随手记猫球下面挂一颗扫帚球（挂件），
// 号码牌上的数字和颜色读这里写的状态文件；点挂件时驿窗用 diskslim:// 链接叫磁盘瘦身把自己的面板开在挂件旁边。
// 两边只通过这个文件和这条链接说话，不开本地网络端口。

extension SpaceLevel {
    /// 写进状态文件的名字，驿窗按它选号码牌颜色
    public var name: String {
        switch self {
        case .ok: "ok"
        case .low: "low"
        case .critical: "critical"
        }
    }
}

/// `~/Library/Application Support/disk-slim/status.json`：可用空间、档位、写入时间。
/// 应用每次读可用空间（打开面板、每 5 分钟、扫描完）和面板开、收时都重写一次；驿窗看到超过 1 小时没更新就当作不知道。
public struct StatusFile: Codable, Equatable, Sendable {
    public var version = 1
    public var availableBytes: Int64
    public var totalBytes: Int64
    public var level: String
    public var updatedAt: Date
    /// 面板开着没有：驿窗挂件的冰蓝光圈跟着它亮灭（按 Esc、点别处收起时驿窗自己不知道）
    public var panelOpen: Bool
    /// 按最近一次扫描，数码世界轮盘的「立即清理」能清多大（清哪些见 `ScanReport.oneClick`）；没扫过、刚清完还没扫完、扫描结果太旧（见 `PickedNumber`）时没有这一项
    public var pickedBytes: Int64?
    /// 这一版认得「直接清」的链接；旧版没有这一项，数码世界据此只给「打开面板」
    public var cleanLink: Bool? = true

    public init(disk: DiskStatus, now: Date, panelOpen: Bool = false, pickedBytes: Int64? = nil) {
        availableBytes = disk.availableBytes
        totalBytes = disk.totalBytes
        level = SpaceLevel(freeBytes: disk.availableBytes).name
        updatedAt = now
        self.panelOpen = panelOpen
        self.pickedBytes = pickedBytes
    }

    public static func url(home: URL) -> URL {
        home.appendingPathComponent("Library/Application Support/disk-slim/status.json")
    }

    /// 时间写成带时区的 ISO 8601（驿窗那边用 Rust 读）；整份先写临时文件再换上，读的一方不会读到半份
    public func encoded() throws -> Data {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys]
        return try e.encode(self)
    }

    public func write(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoded().write(to: url, options: .atomic)
    }

    public static func read(from url: URL) -> StatusFile? {
        guard let d = try? Data(contentsOf: url) else { return nil }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return try? dec.decode(StatusFile.self, from: d)
    }
}

/// 轮盘上写的「现在能清 X GB」多新才算数（issue #58）。状态文件每 5 分钟重写一次，`updatedAt` 一直是新的，读的一方看不出这个数是哪次扫描的，所以在这边管住。
public enum PickedNumber {
    /// 扫描结果满这么久就在后台重扫。真机扫一次约 17 秒、7 秒处理器时间（2026-12-25 量的）
    public static let rescanAfter: TimeInterval = 15 * 60
    /// 超过这么久的不写进状态文件：电脑刚睡醒、重扫还没扫完时，宁可不报
    public static let trustedFor: TimeInterval = 30 * 60

    /// 每 5 分钟那一轮问一次。面板开着不扫（用户可能正在看清单，重扫会重置勾选），正在扫描或清理也不扫。没扫过的归 `Alerts.needsScan` 管
    public static func shouldRescan(scannedAt: Date?, now: Date, panelOpen: Bool, busy: Bool) -> Bool {
        guard let scannedAt, !panelOpen, !busy else { return false }
        return !within(rescanAfter, scannedAt, now)
    }

    public static func isTrusted(scannedAt: Date, now: Date) -> Bool { within(trustedFor, scannedAt, now) }

    /// 扫描时间比现在还晚（系统时间被往回调过）当作旧的；差一分钟以内不算
    private static func within(_ limit: TimeInterval, _ scannedAt: Date, _ now: Date) -> Bool {
        let age = now.timeIntervalSince(scannedAt)
        return age >= -60 && age < limit
    }
}

/// 别的应用发来的链接，带着面板该开在哪：单位是点，原点在主屏左上角、y 朝下。
/// - `diskslim://panel/toggle?x=…&y=…&w=…&h=…`：开、收面板（驿窗挂件、数码世界）；
/// - `diskslim://clean/picked?x=…&y=…&w=…&h=…`：打开面板，直接清 `ScanReport.oneClick` 那些，不出确认页（数码世界的轮盘，2026-12-24 常浩定）。
public enum PanelLink {
    public static let scheme = "diskslim"
    /// 直接清只认数码世界桌面应用发来的（`.trial` 是它的试装版）：网页、别的应用也能发链接，不能让它们替用户点
    public static let cleaners: Set<String> = ["cn.personal-ai-workbench.app", "cn.personal-ai-workbench.app.trial"]

    public enum Action: Equatable, Sendable { case toggle, clean }
    public static func action(of url: URL) -> Action? {
        switch (url.host?.lowercased(), url.path) {
        case ("panel", "/toggle"): .toggle
        case ("clean", "/picked"): .clean
        default: nil
        }
    }

    /// 解析出面板该开在哪（仍是左上原点）；不是这两条链接、缺参数、不是有限数或大小不合理时返回 nil
    public static func anchor(from url: URL) -> CGRect? {
        guard url.scheme?.lowercased() == scheme, action(of: url) != nil,
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return nil }
        func value(_ name: String) -> Double? {
            guard let s = items.first(where: { $0.name == name })?.value, let v = Double(s), v.isFinite else { return nil }
            return v
        }
        guard let x = value("x"), let y = value("y"), let w = value("w"), let h = value("h"),
              w > 0, h > 0, w <= 400, h <= 400, abs(x) < 100_000, abs(y) < 100_000 else { return nil }
        return CGRect(x: x, y: y, width: w, height: h)
    }

    /// 左上原点（y 朝下）换成 AppKit 的左下原点（y 朝上）；`primaryHeight` 是主屏的高
    public static func appKitRect(_ r: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: r.minX, y: primaryHeight - r.maxY, width: r.width, height: r.height)
    }
}

/// 点驿窗挂件的那一下，对磁盘瘦身来说也是「点了面板外面」：全局点击监听先把面板收起，
/// 紧接着链接才到。判断是不是同一下，看收起面板的那次点击是不是落在挂件上，而不是只靠时间猜：
/// 机器卡的时候链接可能晚到一两秒，点别处收起后马上去点挂件也不该被吞掉。
public enum PanelToggle {
    public enum Action: Equatable, Sendable { case open, close, none }

    /// 因为点了外面而收起：那次点击的位置（和挂件同一套屏幕坐标）和时间（开机后的秒数，不受改系统时间影响）
    public struct OutsideClick: Equatable, Sendable {
        public var point: CGPoint
        public var uptime: TimeInterval
        public init(point: CGPoint, uptime: TimeInterval) {
            self.point = point
            self.uptime = uptime
        }
    }

    /// 收起后多久内到的链接还可能是同一下点击（链接经 LaunchServices 转一道，机器卡时会慢）
    public static let window: TimeInterval = 3
    /// 点击位置和挂件之间的容差（点）：鼠标按下后可能轻微移动，挂件也可能刚好在晃
    public static let slack: CGFloat = 6

    public static func decide(isOpen: Bool, lastOutside: OutsideClick?, anchor: CGRect, now: TimeInterval) -> Action {
        if isOpen { return .close }
        if let c = lastOutside, now >= c.uptime, now - c.uptime < window,
           anchor.insetBy(dx: -slack, dy: -slack).contains(c.point) { return .none }
        return .open
    }
}
