import AppKit
import SwiftUI

final class App: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let model = Model(); private var window: NSWindow!
    func applicationDidFinishLaunching(_ n: Notification) {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 680, height: 660), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = "xSpace"; window.titlebarAppearsTransparent = true; window.titleVisibility = .hidden; window.isMovableByWindowBackground = true; window.delegate = self
        let back = NSVisualEffectView(); back.material = .underWindowBackground; back.blendingMode = .behindWindow; back.state = .active
        let host = NSHostingView(rootView: MainView(model: model)); host.frame = back.bounds; host.autoresizingMask = [.width, .height]; back.addSubview(host); window.contentView = back
        window.contentMinSize = NSSize(width: 620, height: 560); window.center(); window.setFrameAutosaveName("Main"); window.makeKeyAndOrderFront(nil); NSApp.activate()
        if CommandLine.arguments.contains("--clean") { model.tab = .clean }
        DistributedNotificationCenter.default().addObserver(forName: Watch.toClean, object: nil, queue: .main) { [weak self] _ in self?.model.tab = .clean }
        if !model.first || Place.full { model.start() }
        if let path = Place.env["XSPACE_SHOT"] { shoot(path) }
    }
    /// 测试用：量完后每页存一张图就退出。
    private func shoot(_ path: String) {
        guard !model.scanning, model.scan != nil else { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.shoot(path) }; return }
        let tabs = Model.Tab.allCases; var i = 0
        Timer.scheduledTimer(withTimeInterval: 0.7, repeats: true) { [self] _ in
            if i > 0 { let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); p.arguments = ["-x", "-o", "-l", String(window.windowNumber), "\(path)\(i).png"]; try? p.run(); p.waitUntilExit() }
            guard i < tabs.count else { NSApp.terminate(nil); return }
            model.tab = tabs[i]; i += 1
            if model.tab == .change, Place.env["XSPACE_HOME"] != nil { model.clean() }          // 假目录里顺便真清一次，最后回清理页再拍一张
            if i == tabs.count, Place.env["XSPACE_HOME"] != nil { model.tab = .clean }
        }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ a: NSApplication) -> Bool { true }
    /// 正清到一半时先别退，几秒钟的事，清完自己退。
    func applicationShouldTerminate(_ a: NSApplication) -> NSApplication.TerminateReply {
        guard model.cleaning != nil else { return .terminateNow }
        RunLoop.main.add(Timer(timeInterval: 0.2, repeats: true) { [self] t in if model.cleaning == nil { t.invalidate(); a.reply(toApplicationShouldTerminate: true) } }, forMode: .common)
        return .terminateLater
    }
}

func menu() -> NSMenu {
    let bar = NSMenu(), a = NSMenuItem(), w = NSMenuItem(); a.submenu = NSMenu(); w.submenu = NSMenu(title: L("窗口"))
    a.submenu!.items = [NSMenuItem(title: L("隐藏 xSpace"), action: #selector(NSApplication.hide), keyEquivalent: "h"), .separator(), NSMenuItem(title: L("退出 xSpace"), action: #selector(NSApplication.terminate), keyEquivalent: "q")]
    w.submenu!.items = [NSMenuItem(title: L("最小化"), action: #selector(NSWindow.performMiniaturize), keyEquivalent: "m"), NSMenuItem(title: L("关闭"), action: #selector(NSWindow.performClose), keyEquivalent: "w")]
    bar.items = [a, w]; return bar
}

switch CommandLine.arguments.dropFirst().first {
case "--watch":
    if !Watch.low(.now()) { Watch.daily(); if !Watch.low(.now()) { exit(0) } }
    let app = NSApplication.shared, w = Watch(); app.delegate = w; app.setActivationPolicy(.accessory); withExtendedLifetime(w) { app.run() }
case "--disable": Autostart.disable()
case "--snapshot", "--report":          // 给命令行和别的 AI 用：量一遍，打印出来；snapshot 还会记下今天的
    let s = Scan(); s.run(); let d = Disk.now()
    if CommandLine.arguments[1] == "--snapshot" { do { try Snapshot(s, disk: d).save() } catch { print(error.localizedDescription); exit(1) } }
    print(L("剩 \(Say.size(d.free))，共 \(Say.size(d.total))。系统 \(Say.size(d.system))，交换文件 \(Say.size(d.swap))，看不到 \(Say.size(d.data - min(d.data, s.bytes)))"))
    for t in s.tops { print("\(Place.short(t.path))\t\(Say.size(t.node.bytes))\t" + t.node.kids.prefix(8).map { "\($0.name) \(Say.size($0.bytes))" }.joined(separator: L("，"))) }
    print(L("能清的：")); let run = Cache.running(); for c in Cache.all { let b = c.measure(); if b >= 1_000_000 { print(L("\(c.name)\t\(Say.size(b))\t\(c.busy(run) == nil ? c.note : L("正在用"))")) } }
    print(L("大文件：")); for b in s.bigs.prefix(20) { print("\(Say.size(b.bytes))\t\(Place.short(b.path))") }
default:
    let app = NSApplication.shared, delegate = App(); app.delegate = delegate; app.setActivationPolicy(.regular); app.mainMenu = menu()
    if let dark = Place.env["XSPACE_DARK"] { app.appearance = NSAppearance(named: dark == "1" ? .darkAqua : .aqua) }
    withExtendedLifetime(delegate) { app.run() }
}
