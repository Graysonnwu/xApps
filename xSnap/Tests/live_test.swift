// 真实环境测试：开一个自己的窗口，发送真的快捷键和拖动，核对后台有没有把它放到该去的地方。
// 独立于 xSnap，不用重装它。窗口不在最前面就不发，免得动到别人的窗口。
import AppKit
import ApplicationServices

let app = NSApplication.shared
app.setActivationPolicy(.regular)
let start = NSRect(x: 500, y: 300, width: 700, height: 460)
let window = NSWindow(contentRect: .zero, styleMask: [.titled, .resizable, .closable], backing: .buffered, defer: false)
window.title = "xSnap 测试，约 20 秒，请先别动鼠标键盘"
window.isReleasedWhenClosed = false
let screen = NSScreen.screens[0].frame, v = NSScreen.screens[0].visibleFrame
var leaked: [String] = [], failed = 0

func part(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> NSRect { NSRect(x: v.minX + v.width * x, y: v.maxY - v.height * (y + h), width: v.width * w, height: v.height * h) }
func title() -> CGPoint { CGPoint(x: window.frame.midX, y: screen.maxY - window.frame.maxY + 12) }
/// 明确不带修饰键：按住 ⌥ 拖动是 macOS 自带的平铺，会混进来。
func mouse(_ t: CGEventType, _ p: CGPoint) {
    let e = CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: p, mouseButton: .left)
    e?.flags = []; e?.post(tap: .cghidEventTap)
}
/// 真的松开 ⌃⌥，否则系统会以为它们还按着。
func releaseModifiers() {
    for code: CGKeyCode in [58, 59] { let e = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: false); e?.type = .flagsChanged; e?.flags = []; e?.post(tap: .cghidEventTap) }
}
func held() -> String { String(CGEventSource.flagsState(.combinedSessionState).rawValue, radix: 16) }
/// 某一点上最靠前的普通窗口是不是自己的。
func onTop(_ p: CGPoint) -> Bool {
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    for w in list where w[kCGWindowLayer as String] as? Int == 0 {
        if let b = w[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: b), r.contains(p) { return w[kCGWindowOwnerPID as String] as? pid_t == getpid() }
    }
    return false
}
func ready() -> Bool { app.isActive && window.isKeyWindow && onTop(title()) }
func say(_ s: String) { print(s); fflush(stdout) }
func press(_ code: CGKeyCode) {
    for down in [true, false] {
        let e = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)
        // 真的方向键带着这两个标记，少了就对不上快捷键
        e?.flags = (123...126).contains(code) ? [.maskControl, .maskAlternate, .maskSecondaryFn, .maskNumericPad] : [.maskControl, .maskAlternate]
        e?.post(tap: .cghidEventTap)
    }
}
let tracing = CommandLine.arguments.contains("--trace")
func drag(to: CGPoint) async {
    let from = title()
    var last = NSRect.zero
    let trace = Timer(timeInterval: 0.03, repeats: true) { _ in
        guard window.frame != last else { return }
        last = window.frame; say(String(format: "    %.3f ", Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 1000)) + "\(last)")
    }
    if tracing { RunLoop.main.add(trace, forMode: .common); say("  从 \(from) 拖到 \(to)") }
    defer { let t = trace; DispatchQueue.main.asyncAfter(deadline: .now() + 0.65) { t.invalidate() } }
    await Task.detached {
        mouse(.mouseMoved, from); usleep(60_000); mouse(.leftMouseDown, from); usleep(60_000)
        for i in 1...40 { let t = Double(i) / 40; mouse(.leftMouseDragged, CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t)); usleep(12_000) }
        usleep(350_000); mouse(.leftMouseUp, to)
    }.value
}
func check(_ name: String, _ want: NSRect) {
    let f = window.frame, near = { (a: Double, b: Double) in abs(a - b) <= 2 }
    let ok = near(f.width, want.width) && near(f.height, want.height) && (want.minX < 0 || near(f.minX, want.minX) && near(f.minY, want.minY))
    if !ok { failed += 1 }
    say("\(ok ? "PASS" : "FAIL") \(name)" + (ok ? "" : "：实际 \(f) 期望 \(want)"))
}
func pause(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }

NSEvent.addLocalMonitorForEvents(matching: .keyDown) { leaked.append("\($0.keyCode)"); return nil }
Task { @MainActor in
    say("发事件的权限 \(CGPreflightPostEventAccess())，辅助功能 \(AXIsProcessTrusted())")
    window.setFrame(start, display: true); window.level = .normal; window.makeKeyAndOrderFront(nil); app.activate(ignoringOtherApps: true); window.orderFrontRegardless()
    await pause(0.8)
    if !ready(), onTop(title()) { mouse(.leftMouseDown, title()); mouse(.leftMouseUp, title()); await pause(0.5) }
    guard ready() else { say("没拿到最前面：激活 \(app.isActive) 主窗口 \(window.isKeyWindow) 在最上 \(onTop(title()))"); exit(2) }
    let keys: [(String, CGKeyCode, NSRect)] = [
        ("⌃⌥←", 123, part(0, 0, 0.5, 1)), ("⌃⌥→", 124, part(0.5, 0, 0.5, 1)), ("⌃⌥↑", 126, part(0, 0, 1, 0.5)), ("⌃⌥↓", 125, part(0, 0.5, 1, 0.5)),
        ("⌃⌥U", 32, part(0, 0, 0.5, 0.5)), ("⌃⌥I", 34, part(0.5, 0, 0.5, 0.5)), ("⌃⌥J", 38, part(0, 0.5, 0.5, 0.5)), ("⌃⌥K", 40, part(0.5, 0.5, 0.5, 0.5)),
        ("⌃⌥D", 2, part(0, 0, 1 / 3, 1)), ("⌃⌥F", 3, part(1 / 3, 0, 1 / 3, 1)), ("⌃⌥G", 5, part(2 / 3, 0, 1 / 3, 1)),
        ("⌃⌥E", 14, part(0, 0, 2 / 3, 1)), ("⌃⌥R", 15, part(1 / 6, 0, 2 / 3, 1)), ("⌃⌥T", 17, part(1 / 3, 0, 2 / 3, 1)), ("⌃⌥↩", 36, part(0, 0, 1, 1)), ("⌃⌥⌫ 还原", 51, start)]
    for (name, code, want) in keys where !CommandLine.arguments.contains("--drag") {
        guard ready() else { say("中途被切走，停下"); exit(3) }
        press(code); await pause(0.35); check(name, want)
    }
    say("按键之后系统认为按着的修饰键 \(held())"); releaseModifiers(); await pause(0.2); say("松开之后 \(held())")
    let drags: [(String, CGPoint, NSRect)] = [
        ("拖到左边缘", CGPoint(x: 1, y: screen.height * 0.5), part(0, 0, 0.5, 1)), ("拖开后恢复大小", CGPoint(x: 900, y: 400), NSRect(x: -1, y: -1, width: 700, height: 460)),
        ("拖到顶部最大化", CGPoint(x: screen.width / 2, y: 0), part(0, 0, 1, 1))]
    for (name, to, want) in drags {
        guard ready() else { say("中途被切走，停下"); exit(3) }
        await drag(to: to); await pause(0.7); check(name, want)
    }
    say("漏到窗口里的按键：\(leaked.isEmpty ? "无" : leaked.joined(separator: " "))")
    say(failed == 0 ? "全部通过" : "\(failed) 项失败"); exit(failed == 0 ? 0 : 1)
}
app.run()
