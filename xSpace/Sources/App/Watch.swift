// 平时不在菜单栏。每半小时由系统叫起来看一眼：够用就马上退出，不够才留下一个图标。
import AppKit
import IOKit.ps

enum Options {
    static let store = UserDefaults.standard
    static var limit: Int { get { store.object(forKey: "limit") as? Int ?? 15 } set { store.set(newValue, forKey: "limit") } }          // GB
    static var mutedUntil: Double { get { store.double(forKey: "muted") } set { store.set(newValue, forKey: "muted") } }
    /// 界面里完整量过一次，说明该问的权限都问过了，后台再量不会弹窗。
    static var asked: Bool { get { store.bool(forKey: "asked") } set { store.set(newValue, forKey: "asked") } }
}

enum Autostart {
    static let label = "app.xspace.watch"
    private static let file = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/LaunchAgents/\(label).plist")
    static var isEnabled: Bool { FileManager.default.fileExists(atPath: file.path) }
    static func enable() throws {
        guard let me = Bundle.main.executablePath else { return }
        let plist: [String: Any] = ["Label": label, "ProgramArguments": [me, "--watch"], "AssociatedBundleIdentifiers": ["app.xspace.mac"], "RunAtLoad": true, "StartInterval": 1800, "LimitLoadToSessionType": "Aqua"]
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: file, options: .atomic)
        launchctl("bootout", "gui/\(getuid())/\(label)")
        for _ in 0..<10 { if launchctl("bootstrap", "gui/\(getuid())", file.path) == 0 { return }; usleep(200_000) }          // 旧的真正退出之前，载入会失败
        try? FileManager.default.removeItem(at: file); throw CocoaError(.executableLoad)
    }
    /// 先删文件：在图标的菜单里关时，卸载会把自己也结束掉，后面的就来不及做了。
    static func disable() { try? FileManager.default.removeItem(at: file); launchctl("bootout", "gui/\(getuid())/\(label)") }
    @discardableResult private static func launchctl(_ a: String...) -> Int32 { let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/launchctl"); p.arguments = a; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice; guard (try? p.run()) != nil else { return -1 }; p.waitUntilExit(); return p.terminationStatus }
}

final class Watch: NSObject, NSApplicationDelegate {
    private var item: NSStatusItem?, timer: Timer?, measuring = false, shown = -1
    static func low(_ d: Disk) -> Bool { d.free < UInt64(max(0, Options.limit)) * 1_000_000_000 && Date().timeIntervalSince1970 > Options.mutedUntil }
    /// 每天量一次，记下来给“变化”用。只在插着电时，慢慢量。
    static func daily() {
        guard Options.asked, Snapshot.load(Snapshot.name(Date().timeIntervalSince1970)) == nil, let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(), IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String? == kIOPSACPowerValue else { return }
        let s = Scan(); s.run(workers: 2); if s.bytes > 0 { try? Snapshot(s, disk: .now()).save() }
    }
    func applicationDidFinishLaunching(_ n: Notification) { look(); timer = .scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in self?.look() }; timer?.tolerance = 20 }
    /// 图标在的时候，系统以为 xSpace 已经开着，双击只会通知到这里，得由这里把窗口打开。
    func applicationShouldHandleReopen(_ a: NSApplication, hasVisibleWindows: Bool) -> Bool { Self.window(clean: false); return false }

    private func look() {
        let d = Disk.now()
        guard Self.low(d) else { NSApp.terminate(nil); return }
        if !measuring { measuring = true; DispatchQueue.global(qos: .background).async { Self.daily(); DispatchQueue.main.async { self.measuring = false } } }          // 图标一直在，系统就不会再叫起新的来量
        if item == nil {
            let i = NSStatusBar.system.statusItem(withLength: 16), menu = NSMenu(); item = i
            menu.items = [NSMenuItem(title: L("看看能清什么"), action: #selector(open), keyEquivalent: ""), .separator(), NSMenuItem(title: L("今天别再提醒"), action: #selector(mute), keyEquivalent: ""), NSMenuItem(title: L("以后都不提醒"), action: #selector(off), keyEquivalent: "")]
            menu.items.forEach { $0.target = self }; i.menu = menu
        }
        let left = Int(d.free / 1_000_000_000)
        guard left != shown, let i = item, let b = i.button else { return }
        let width: CGFloat = left > 99 ? 27 : 22, image = Self.icon("\(left)G", width: width)
        image.alignmentRect = NSRect(x: 3, y: 0, width: width - 6, height: 22)          // 系统在两边各留 8 点空白，各借 3 点来画，占的位置和那个箭头一样宽
        shown = left; i.length = width - 6; b.image = image
        b.toolTip = L("硬盘空间不多了") + L(" 剩 \(Say.size(d.free))"); b.setAccessibilityLabel(b.toolTip)
    }
    /// 上面一块硬盘，下面写还剩多少。菜单栏快满时，宽的图标会被系统收进箭头里，所以不在旁边写字。
    static func icon(_ text: String, width: CGFloat) -> NSImage {
        NSImage(size: NSSize(width: width, height: 22), flipped: false) { r in
            let s = NSAttributedString(string: text, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .semibold), .foregroundColor: NSColor.systemOrange]), z = s.size()
            s.draw(at: NSPoint(x: (r.width - z.width) / 2, y: -0.5))
            if let d = NSImage(systemSymbolName: "internaldrive.fill", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 11.5, weight: .medium).applying(.init(paletteColors: [.systemOrange]))) { d.draw(at: NSPoint(x: (r.width - d.size.width) / 2, y: 10.5), from: .zero, operation: .sourceOver, fraction: 1) }
            return true
        }
    }
    static let toClean = Notification.Name("app.xspace.clean")
    /// 窗口已经开着就叫到前面，没开才另起一个。
    static func window(clean: Bool) {
        if Place.env["XSPACE_TRACE"] != nil { print("叫窗口", NSRunningApplication.runningApplications(withBundleIdentifier: "app.xspace.mac").map { ($0.processIdentifier, $0.activationPolicy.rawValue) }); fflush(stdout) }
        if let a = NSRunningApplication.runningApplications(withBundleIdentifier: "app.xspace.mac").first(where: { $0.activationPolicy == .regular && $0.processIdentifier != getpid() }) {
            if clean { DistributedNotificationCenter.default().postNotificationName(toClean, object: nil, userInfo: nil, deliverImmediately: true) }
            a.activate(); return
        }
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/open"); p.arguments = ["-n", Bundle.main.bundlePath] + (clean ? ["--args", "--clean"] : []); try? p.run()
    }
    @objc private func open() { Self.window(clean: true) }
    @objc private func mute() { Options.mutedUntil = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: .now))!.timeIntervalSince1970; NSApp.terminate(nil) }
    @objc private func off() { Autostart.disable(); NSApp.terminate(nil) }
}
