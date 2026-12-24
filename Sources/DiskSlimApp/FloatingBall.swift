import AppKit
import Combine
import DiskSlimCore
import SwiftUI

/// 第 8 批：桌面悬浮球。贴在屏幕左右边上，点一下在旁边打开和驿窗挂件同一个面板（同一个 Store）。
/// 做法照随手记的悬浮球（digiworld/desktop/floating-notes）：无边框浮动小窗、拖完贴边、按显示器记位置。
@MainActor
final class FloatingBall: NSObject {
    static let shared = FloatingBall()

    private var store: Store?
    private var ballWindow: BallWindow?
    private var ballView: BallView?
    /// 面板窗口（建窗口、摆位置、点外面收起）；开在谁旁边由这里的 `anchor` 和球决定
    private lazy var panel = PanelController(
        target: { [weak self] in self?.anchor ?? self?.ballWindow?.frame },
        fallbackScreen: { [weak self] in self?.currentScreen() },
        companion: { [weak self] in self?.ballWindow },
        onOutsideClick: { [weak self] in self?.closePanel(byOutsideClick: true) },
        onCancel: { [weak self] in self?.closePanel() })
    private var bag: Set<AnyCancellable> = []
    private var screenObserver: Any?
    private var saved = Saved.load()
    /// 第 9 批：面板是驿窗挂件叫开的时候，开在这颗挂件旁边（AppKit 屏幕坐标）；nil 表示开在桌面悬浮球旁边
    private var anchor: CGRect?
    /// 上次因为点了面板外面而收起：点在哪、什么时候。点驿窗挂件那一下也会触发它（PanelToggle）
    private var lastOutside: PanelToggle.OutsideClick?
    /// 应用是被链接叫起来的、悬浮球还没启动时先记下，启动后再处理
    private var pending: (anchor: CGRect, clean: Bool)?

    var panelOpen: Bool { panel.isOpen }

    /// 应用启动后调一次（AppDelegate 启动完时）。开关和可用空间变了自动跟着变
    func start(store: Store) {
        guard self.store == nil else { return }
        self.store = store
        store.$floatingBallOn.removeDuplicates().receive(on: DispatchQueue.main)
            .sink { [weak self] on in MainActor.assumeIsolated { self?.setVisible(on) } }
            .store(in: &bag)
        store.$disk.receive(on: DispatchQueue.main)
            .sink { [weak self] d in MainActor.assumeIsolated { self?.ballView?.update(free: d?.availableBytes) } }
            .store(in: &bag)
        // 插拔显示器、改分辨率：按记下的位置重新摆球；挂件叫开的面板也重新摆（球可能从没建过）
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.restoreBall()
                if self?.panelOpen == true { self?.panel.place() }
            }
        }
        // 应用是被链接叫起来的：排在上面两个订阅的初值之后再开面板，免得刚开就被「球关着」收掉
        if let p = pending {
            pending = nil
            DispatchQueue.main.async { MainActor.assumeIsolated { self.linked(from: p.anchor, clean: p.clean) } }
        }
    }

    /// 收到链接：开、收面板（驿窗挂件，第 9 批），或者打开面板直接清（数码世界的轮盘）。`anchor` 已换成 AppKit 屏幕坐标
    func linked(from anchor: CGRect, clean: Bool) {
        guard let store else { pending = (anchor, clean); return }
        if clean {
            if !panelOpen { openPanel(anchor: anchor) }
            return store.cleanPicked()
        }
        switch PanelToggle.decide(isOpen: panelOpen, lastOutside: lastOutside, anchor: anchor,
                                  now: ProcessInfo.processInfo.systemUptime) {
        case .close: closePanel()
        case .none: break
        case .open: openPanel(anchor: anchor)
        }
    }

    // MARK: 显示 / 隐藏

    private func setVisible(_ on: Bool) {
        if on {
            if ballWindow == nil { makeBall() }
            restoreBall()
            ballWindow?.orderFrontRegardless()
        } else {
            // 挂件叫开的面板不归球管：关掉球时它照样开着
            if anchor == nil { closePanel() }
            ballWindow?.orderOut(nil)
        }
    }

    private func makeBall() {
        let size = FloatGeometry.size
        let w = BallWindow(contentRect: NSRect(x: 0, y: 0, width: size, height: size),
                           styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        w.level = .floating
        w.hidesOnDeactivate = false
        w.isReleasedWhenClosed = false
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        let v = BallView(frame: NSRect(x: 0, y: 0, width: size, height: size))
        v.owner = self
        v.update(free: store?.disk?.availableBytes)
        w.contentView = v
        ballWindow = w
        ballView = v
    }

    // MARK: 位置

    private func screenKey(_ screen: NSScreen) -> String {
        guard let n = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
              let uuid = CGDisplayCreateUUIDFromDisplayID(CGDirectDisplayID(n.uint32Value))?.takeRetainedValue()
        else { return "primary" }
        return CFUUIDCreateString(nil, uuid) as String
    }

    /// 球现在所在的那块屏；显示器重新配置的瞬间 screens 可能是空的，这时返回 nil
    private func currentScreen() -> NSScreen? {
        let c = ballWindow.map { NSPoint(x: $0.frame.midX, y: $0.frame.midY) } ?? NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(c) } ?? NSScreen.main ?? NSScreen.screens.first
    }

    private func restoreBall() {
        // 记下的那块屏不在了（或从没拖过）：留在球现在所在的屏，不跟着键盘焦点跳到别的屏
        guard let w = ballWindow,
              let screen = NSScreen.screens.first(where: { screenKey($0) == saved.lastDisplay }) ?? currentScreen()
        else { return }
        let pos = saved.positions[screenKey(screen)] ?? FloatGeometry.defaultPosition(in: screen.visibleFrame)
        w.setFrame(FloatGeometry.ball(pos, in: screen.visibleFrame), display: true)
        if panelOpen && anchor == nil { panel.place() }
    }

    /// 拖完松手：贴最近的左右边，记到这块显示器上
    fileprivate func snapBall() {
        guard let w = ballWindow, let screen = currentScreen() else { return }
        let pos = FloatGeometry.position(of: w.frame, in: screen.visibleFrame)
        saved.positions[screenKey(screen)] = pos
        saved.lastDisplay = screenKey(screen)
        saved.save()
        w.setFrame(FloatGeometry.ball(pos, in: screen.visibleFrame), display: true)
        if panelOpen { panel.place() }
    }

    // MARK: 面板

    fileprivate func toggle() {
        panelOpen ? closePanel() : openPanel(anchor: nil)
    }

    /// 悬浮球关掉时，驿窗挂件照样能叫开面板，所以这里不要求球在
    private func openPanel(anchor: CGRect?) {
        guard let store, anchor != nil || ballWindow != nil else { return }
        self.anchor = anchor
        panel.makeIfNeeded(store)
        // 每次打开：回首页、收起确认框、结果旧了就重扫
        store.ui.page = .home
        store.ui.drawer = nil
        store.ui.confirming = nil
        store.ui.tab = .disk
        store.mem.drawer = nil
        store.scanIfStale()
        store.refreshMemory()
        panel.place()
        panel.orderFront()
        // 球外圈的青光只在面板是从球上点开时亮
        ballView?.expanded = anchor == nil
        panel.installMonitors()
        store.panelOpen = true
    }

    func closePanel(byOutsideClick: Bool = false) {
        guard panelOpen else { return }
        panel.orderOut()
        ballView?.expanded = false
        panel.removeMonitors()
        store?.panelOpen = false
        if byOutsideClick {
            lastOutside = .init(point: NSEvent.mouseLocation, uptime: ProcessInfo.processInfo.systemUptime)
        }
    }

    /// 每块显示器上记的位置（UserDefaults）
    private struct Saved: Codable {
        var positions: [String: BallPosition] = [:]
        var lastDisplay: String?
        static let key = "floatingBallPositions"
        static func load() -> Saved {
            guard let d = UserDefaults.standard.data(forKey: key), let s = try? JSONDecoder().decode(Saved.self, from: d)
            else { return Saved() }
            return s
        }
        func save() {
            if let d = try? JSONEncoder().encode(self) { UserDefaults.standard.set(d, forKey: Saved.key) }
        }
    }
}

/// 球所在的小窗：不抢焦点
final class BallWindow: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// 面板所在的窗：能接收键盘（Esc 收起），但不把磁盘瘦身切到前台
final class FloatingPanel: NSPanel {
    var onCancel: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { onCancel?() }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onCancel?() } else { super.keyDown(with: event) }
    }
}

/// 球本身：画定稿图标；悬停微微上浮，面板开着时外圈一道青光；空间告急时左上角一个橙点 / 红点
final class BallView: NSView {
    weak var owner: FloatingBall?
    var expanded = false { didSet { needsDisplay = true } }
    private var hover = false
    private var dragging = false
    private var level = SpaceLevel.ok

    /// 打包时 scripts/bundle.sh 把 assets/floating-ball.png 复制成 Contents/Resources/ball.png
    static let icon = Bundle.main.image(forResource: "ball")

    override var isOpaque: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("磁盘瘦身悬浮球")
    }

    required init?(coder: NSCoder) { fatalError() }

    func update(free: Int64?) {
        level = SpaceLevel(freeBytes: free)
        let text = free.map { "磁盘瘦身 · 可用 \(formatBytes($0))" } ?? "磁盘瘦身"
        toolTip = text
        setAccessibilityValue(text)
        needsDisplay = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { hover = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hover = false; needsDisplay = true }

    override func accessibilityPerformPress() -> Bool {
        MainActor.assumeIsolated { owner?.toggle() }
        return true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.clear(bounds)
        if hover && !dragging && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { ctx.translateBy(x: 0, y: 1) }
        ctx.setAlpha(dragging ? 0.85 : (hover || expanded ? 1 : 0.96))
        let disk = bounds.insetBy(dx: 1, dy: 1)
        if let icon = BallView.icon {
            icon.draw(in: disk)
        } else {
            // 缺图时画一个青蓝色圆，不崩
            NSColor(red: 0.16, green: 0.55, blue: 0.70, alpha: 1).setFill()
            NSBezierPath(ovalIn: disk).fill()
        }
        if expanded {
            NSColor(red: 0.37, green: 0.83, blue: 0.93, alpha: 1).setStroke()
            let ring = NSBezierPath(ovalIn: bounds.insetBy(dx: 0.9, dy: 0.9))
            ring.lineWidth = 1.5
            ring.stroke()
        }
        if level != .ok {
            // 左上角（AppKit 原点在左下）
            let dot = NSRect(x: 1, y: bounds.height - 14, width: 13, height: 13)
            NSColor.white.setFill()
            NSBezierPath(ovalIn: dot).fill()
            (level == .critical ? NSColor(red: 1, green: 0.27, blue: 0.23, alpha: 1)
                                : NSColor(red: 1, green: 0.62, blue: 0.04, alpha: 1)).setFill()
            NSBezierPath(ovalIn: dot.insetBy(dx: 2, dy: 2)).fill()
        }
    }

    /// 按下后挪动超过 4 点算拖动（松手贴边），否则算点击（开关面板）
    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        let origin = window.convertPoint(toScreen: event.locationInWindow), start = window.frame.origin
        var moved = false
        while let next = NSApp.nextEvent(matching: [.leftMouseDragged, .leftMouseUp], until: .distantFuture,
                                         inMode: .eventTracking, dequeue: true) {
            let p = next.window?.convertPoint(toScreen: next.locationInWindow) ?? NSEvent.mouseLocation
            let dx = p.x - origin.x, dy = p.y - origin.y
            if hypot(dx, dy) > 4, !moved { moved = true; dragging = true; needsDisplay = true }
            if moved { window.setFrameOrigin(NSPoint(x: start.x + dx, y: start.y + dy)) }
            if next.type == .leftMouseUp { break }
        }
        dragging = false
        MainActor.assumeIsolated {
            if moved { owner?.snapBall() } else { owner?.toggle() }
        }
        // 贴边时窗口自己挪走了，不一定收到 mouseExited：按鼠标现在的位置重新算悬停
        hover = window.frame.contains(NSEvent.mouseLocation)
        needsDisplay = true
    }
}
