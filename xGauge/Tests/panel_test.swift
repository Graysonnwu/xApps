// 真的把面板画出来点一遍：换页、进出设置、开关监视项。窗口放在屏幕外，不抢鼠标键盘。运行：Tests/run.sh
import AppKit
import SwiftUI

@main struct Test {
    static var failed = 0
    static func check(_ name: String, _ ok: Bool) { print(ok ? "PASS" : "FAIL", name); if !ok { failed += 1 } }
    static func spin(_ seconds: Double) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }
    static let model = Model()
    static var window: NSWindow!, host: NSHostingView<AnyView>!

    /// 点窗口里的一处，坐标从左上角算。
    static func click(_ x: Double, _ y: Double) {
        let at = NSPoint(x: x, y: host.bounds.height - y)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            window.sendEvent(NSEvent.mouseEvent(with: type, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
        }
        spin(0.25)
    }
    static func fit() { let size = host.fittingSize; window.setContentSize(size); host.layoutSubtreeIfNeeded(); spin(0.1) }
    static func save(_ name: String) {
        guard let folder = getenv("XGAUGE_TEST_SHOTS"), let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: String(cString: folder) + "/\(name).png"))
    }

    static func main() {
        let app = NSApplication.shared; app.setActivationPolicy(.prohibited); app.appearance = NSAppearance(named: .darkAqua)
        model.watch = watch_mask(); model.tab = .cpu
        host = NSHostingView(rootView: AnyView(PanelView(model: model).background(Color(white: 0.12))))
        window = NSWindow(contentRect: NSRect(x: -5000, y: -5000, width: 344, height: 800), styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host; window.orderFrontRegardless(); fit()
        model.warmUp(); spin(1.2)

        let count = model.tabs.count, strip = 294.0, height = host.fittingSize.height
        var switched = true, same = true, filled = true
        for (i, tab) in model.tabs.enumerated().reversed() {
            click(12 + strip * (Double(i) + 0.5) / Double(count), 33)
            switched = switched && model.page == tab; same = same && host.fittingSize.height == height
            spin(1.2)
            let ready = { model.settled || tab == .cpu || tab == .memory }, limit = Date() + 8          // 电脑忙的时候多等一会儿
            while !ready(), Date() < limit { spin(0.1) }
            filled = filled && ready(); save(tab.rawValue)
        }
        check("点页签能换页", switched); check("各页一样高，窗口不动", same); check("换页后自己补上数据", filled)
        model.longRange = false; click(300, 210); check("能切到 3 小时", model.longRange)

        click(319, 33); check("点“⋯”进设置", model.settings); fit(); save("settings")
        // 第二排第二个是“网络”
        let before = model.tabs.count
        click(172, 130); fit(); check("点一下关掉网络", !model.on(.network) && model.tabs.count == before - 1)
        click(172, 130); check("再点一下打开", model.on(.network))
        click(30, 24); check("能从设置返回", !model.settings)
        model.rest(); model.settings = false
        print(failed == 0 ? "全部通过" : "失败 \(failed) 项"); exit(Int32(failed))
    }
}
