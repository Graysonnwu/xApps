#if TESTDRIVER
import AppKit
import Darwin

/// 仅测试编译（-DTESTDRIVER）：按脚本操作界面、截自己的窗口、记录内存。
/// 环境变量 XPASTE_SCRIPT="open;wait 1;key 125;shot list;mem idle;quit"，输出到 XPASTE_OUT。
final class TestDriver {
    static let shared = TestDriver()
    var open: () -> Void = {}, click: () -> Void = {}, settings: () -> Void = {}
    private let out = URL(fileURLWithPath: ProcessInfo.processInfo.environment["XPASTE_OUT"] ?? NSTemporaryDirectory())
    private var steps = (ProcessInfo.processInfo.environment["XPASTE_SCRIPT"] ?? "").split(separator: ";").map { $0.split(separator: " ", maxSplits: 1).map(String.init) }

    static func footprint() -> Double {
        var info = task_vm_info_data_t(), count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / 4)
        _ = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) } }
        return Double(info.phys_footprint) / 1048576
    }

    func next() {
        guard !steps.isEmpty else { return }
        let step = steps.removeFirst(), arg = step.count > 1 ? step[1] : ""
        var delay = 0.05
        switch step[0] {
        case "open": open()
        case "click": click()
        case "settings": settings()
        case "mouse":   // mouse move|click x y（窗口左上角为原点）
            let p = arg.split(separator: " ").map(String.init), w = NSApp.keyWindow!
            let at = NSPoint(x: Double(p[1])!, y: w.frame.height - Double(p[2])!)
            for type in p[0] == "move" ? [NSEvent.EventType.mouseMoved] : [.leftMouseDown, .leftMouseUp] {
                let e = NSEvent.mouseEvent(with: type, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
                if type == .mouseMoved { func find(_ v: NSView) -> HistoryView? { v as? HistoryView ?? v.subviews.lazy.compactMap(find).first }; find(w.contentView!)?.mouseMoved(with: e) } else { NSApp.postEvent(e, atStart: false) }
            }
            delay = 0.3
        case "count": log("count \(arg) \(Monitor.shared.pasteboard.changeCount)")
        case "next":   // 等剪贴板变化
            let c = Monitor.shared.pasteboard.changeCount
            Timer.scheduledTimer(withTimeInterval: 0.02, repeats: true) { t in if Monitor.shared.pasteboard.changeCount != c { t.invalidate(); self.next() } }
            return
        case "access":
            log("access main=\(NSPasteboard.general.accessBehavior.rawValue)")
            let p = Process(), pipe = Pipe(); p.executableURL = Bundle.main.executableURL; p.arguments = ["--access"]; p.standardOutput = pipe
            try? p.run(); log("access helper=" + String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))
        case "double":   // 100ms 内连按两次回车
            for _ in 0..<2 { for type in [NSEvent.EventType.keyDown, .keyUp] { NSApp.postEvent(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: NSApp.keyWindow?.windowNumber ?? 0, context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!, atStart: false) } }
            delay = 0.5
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "wait": delay = Double(arg) ?? 1
        case "key":
            let p = arg.split(separator: ":"), code = UInt16(p[0])!, mods = p.count > 1 ? NSEvent.ModifierFlags(rawValue: UInt(p[1])!) : []
            let chars = p.count > 2 ? String(p[2]) : [125: "\u{F701}", 126: "\u{F700}", 124: "\u{F703}", 123: "\u{F702}", 36: "\r", 53: "\u{1b}", 48: "\t", 51: "\u{7f}", 49: " ", 121: "\u{F72D}", 116: "\u{F72C}", 119: "\u{F72B}", 115: "\u{F729}"][code] ?? ""
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                NSApp.postEvent(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: mods, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: NSApp.keyWindow?.windowNumber ?? 0, context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: p.count > 3, keyCode: code)!, atStart: false)
            }
            delay = 0.12
        case "type": (NSApp.keyWindow?.firstResponder as? NSTextView)?.insertText(arg, replacementRange: NSRange(location: NSNotFound, length: 0)); delay = 0.25
        case "shot": shot(arg)
        case "mem": log("mem \(arg) \(String(format: "%.1f", Self.footprint())) MB")
        case "state": log("state \(arg) windows=\(NSApp.windows.filter { $0.isVisible && $0.frame.height > 60 }.map { "\(type(of: $0)) \(Int($0.frame.width))x\(Int($0.frame.height)) key=\($0.isKeyWindow)" })")
        case "quit": NSApp.terminate(nil)
        default: log("? \(step)")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { self.next() }
    }

    private func log(_ s: String) {
        let url = out.appendingPathComponent("log.txt")
        let old = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        try? (old + s + "\n").write(to: url, atomically: true, encoding: .utf8)
    }

    private func shot(_ name: String) {
        typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return log("no capture") }
        let capture = unsafeBitCast(sym, to: Capture.self)
        // 没有录屏权限时，系统只会给出桌面壁纸和本 App 自己的窗口
        let mine = NSApp.windows.filter { $0.isVisible && $0.frame.height > 60 }
        guard let first = mine.first, let screen = NSScreen.screens.first else { return log("shot \(name): no window") }
        let union = mine.dropFirst().reduce(first.frame) { $0.union($1.frame) }.insetBy(dx: -24, dy: -24)
        let rect = CGRect(x: union.minX, y: screen.frame.height - union.maxY, width: union.width, height: union.height)
        guard let image = capture(rect, 1, 0, 0)?.takeRetainedValue() else { return log("shot \(name) failed") }
        try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent("\(name).png"))
    }
}
#endif
