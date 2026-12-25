import AppKit
import Combine
import SwiftUI

private final class GlassPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { (delegate as? Controller)?.hide() }
}

/// 面板进程。从标准输入逐行收后台的命令：
///   open 图标位置　　settings 图标位置　　alert 图标位置　　now 此刻的数据　　fine|coarse 历史数据
/// 关掉面板后留一分钟，再开就是瞬间的；之后退出。后台退出时输入随之关闭，这里也退出。
private final class Controller: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let model = Model()
    private var panel: GlassPanel!, glass: NSGlassEffectView!
    private var buffer = Data()
    private var mode: Mode = .hidden
    private var anchor = NSRect.zero
    private var monitor: Any?
    private var generation = 0
    private var closedByClick = 0.0
    private enum Mode { case hidden, full, alert }

    func applicationDidFinishLaunching(_ notification: Notification) {
        panel = GlassPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .popUpMenu
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle, .fullScreenAuxiliary]
        panel.delegate = self
        glass = NSGlassEffectView()
        glass.cornerRadius = 22
        // 一点点底色：背后是花哨窗口时，密集的小字仍然看得清
        glass.tintColor = NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(white: 0.08, alpha: 0.35) : NSColor(white: 1, alpha: 0.45) }
        // 外层按同样圆角裁切，否则系统会按矩形计算窗口阴影，四角露出方形描边
        let shape = NSView()
        shape.wantsLayer = true
        shape.layer?.cornerRadius = 22
        shape.layer?.cornerCurve = .continuous
        shape.layer?.masksToBounds = true
        glass.frame = shape.bounds
        glass.autoresizingMask = [.width, .height]
        shape.addSubview(glass)
        panel.contentView = shape
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self, mode == .full else { return }
            // 左键点图标由后台发命令来关；右键是要弹菜单，这里就得收起
            if event.type == .leftMouseDown, !event.modifierFlags.contains(.control), anchor.insetBy(dx: -2, dy: -8).contains(NSEvent.mouseLocation) { return }
            closedByClick = ProcessInfo.processInfo.systemUptime
            hide()
        }
        // 切到别的程序、或者换了桌面，也收起来；内存提醒不收
        for n in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification] { NSWorkspace.shared.notificationCenter.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in if let self, mode == .full { hide() } } }
        FileHandle.standardInput.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil }
            DispatchQueue.main.async { data.isEmpty ? NSApp.terminate(nil) : self.receive(data) }
        }
        scheduleExit()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { if mode != .full { show(.full) }; return false }

    private func receive(_ data: Data) {
        buffer.append(data)
        while let end = buffer.firstIndex(of: 10) {
            let line = String(decoding: buffer[buffer.startIndex..<end], as: UTF8.self)
            buffer.removeSubrange(buffer.startIndex...end)
            handle(line)
        }
    }

    private func handle(_ line: String) {
        let parts = line.split(separator: " ")
        switch parts.first {
        case "now": if parts.count > 1 { model.receive(now: parts[1]) }
        case "fine": model.fine = Track(parts.count > 1 ? parts[1] : "")
        case "coarse":
            model.coarse = Track(parts.count > 1 ? parts[1] : "")
            if mode != .hidden, !justOpened { model.sample(quick: false) }
        case "open", "alert", "settings":
            let n = parts.dropFirst().compactMap { Double($0) }
            guard n.count == 4 else { return }
            anchor = NSRect(x: n[0], y: n[1], width: n[2], height: n[3])
            if parts[0] == "alert" { if mode == .hidden { show(.alert) } }
            else if parts[0] == "settings" { show(.full); model.settings = true }
            else if mode == .full { hide() }
            else if ProcessInfo.processInfo.systemUptime - closedByClick < 0.3 { return }      // 图标挪了位置时，同一次点击已经把面板关了，别又打开
            else { show(.full) }
        default: break
        }
    }

    private var justOpened = false

    private func show(_ new: Mode) {
        let fresh = mode == .hidden
        mode = new
        generation += 1
        model.settings = false
        model.alerting = new == .alert
        if fresh {
            justOpened = true
            model.warmUp()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self.justOpened = false }
        }
        let view: AnyView = new == .full ? AnyView(PanelView(model: model)) : AnyView(AlertView(model: model, open: { [weak self] in self?.model.tab = .memory; self?.show(.full) }, close: { [weak self] in self?.hide() }))
        let host = NSHostingView(rootView: view.frame(minHeight: 0, maxHeight: .infinity, alignment: .top))
        host.sizingOptions = [.intrinsicContentSize]
        glass.contentView = host
        place(host.fittingSize)
        // 进出设置、展开进程后高度会变。和内容在同一次刷新里改好，晚一帧就会看到内容错位闪一下
        resize = model.objectWillChange.sink { [weak self, weak host] in
            guard let self, !resizing else { return }
            resizing = true
            DispatchQueue.main.async { [weak self, weak host] in
                guard let self else { return }
                resizing = false
                guard let host, mode != .hidden else { return }
                let size = host.fittingSize
                if abs(size.height - wanted) > 0.5 { place(size) }
            }
        }
        if fresh {
            panel.alphaValue = 0
            new == .full && getenv("XGAUGE_SHOT") == nil ? panel.makeKeyAndOrderFront(nil) : panel.orderFrontRegardless()      // 自动截图时别抢键盘
            NSAnimationContext.runAnimationGroup { $0.duration = 0.12; panel.animator().alphaValue = 1 }
        } else if new == .full { panel.makeKeyAndOrderFront(nil) }
        if new == .alert { dismissLater() }
        shot()
    }

    private var resize: AnyCancellable?
    private var resizing = false
    private var wanted = 0.0        // 内容想要的高度；屏幕矮时窗口会比它小

    private func place(_ size: NSSize) {
        wanted = size.height
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(NSPoint(x: anchor.midX, y: anchor.midY)) }) ?? NSScreen.main ?? NSScreen.screens.first else { return }      // 切换显示器的瞬间可能一块都没有
        let area = screen.visibleFrame, height = min(size.height, area.height - 12)
        let top = min(anchor.minY > 0 ? anchor.minY : area.maxY, area.maxY) - 6
        panel.setFrame(NSRect(x: min(max(anchor.midX - size.width / 2, area.minX + 8), area.maxX - size.width - 8), y: top - height, width: size.width, height: height), display: true)
        panel.invalidateShadow()
    }

    /// 提醒二十秒后自己消失；鼠标停在上面或正在确认时不收。
    private func dismissLater() {
        let mine = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [self] in
            guard mine == generation, mode == .alert else { return }
            if panel.frame.contains(NSEvent.mouseLocation) || model.arming != nil || !model.ending.isEmpty { dismissLater() } else { hide() }
        }
    }

    func hide() {
        guard mode != .hidden else { return }
        mode = .hidden
        generation += 1
        resize = nil
        let mine = generation
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.1; panel.animator().alphaValue = 0 }) { [self] in
            guard mine == generation else { return }
            panel.orderOut(nil)
            glass.contentView = nil
        }
        model.rest()
        scheduleExit()
    }

    private func scheduleExit() {
        let mine = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { if mine == self.generation { NSApp.terminate(nil) } }
    }

    /// 测试用：XGAUGE_SHOT=路径 时，画好后存图。
    private func shot() {
        guard let path = getenv("XGAUGE_SHOT").map({ String(cString: $0) }) else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [self] in
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            task.arguments = ["-x", "-o", "-l", String(panel.windowNumber), path]
            try? task.run()
        }
    }
}

@_cdecl("xgauge_panel") public func panelMain() {
    let app = NSApplication.shared, controller = Controller()
    if let dark = getenv("XGAUGE_DARK") { app.appearance = NSAppearance(named: atoi(dark) == 1 ? .darkAqua : .aqua) }
    app.delegate = controller
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(controller) { app.run() }
}
