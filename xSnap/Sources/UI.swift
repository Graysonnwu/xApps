// 设置窗口。只在用户双击 App 时载入，关掉窗口即退出，不影响后台。
import AppKit
import ApplicationServices
import SwiftUI
import notify

private let domain = "app.xsnap.mac"

final class Model: ObservableObject {
    @Published var enabled = false
    @Published var stalled = false        // 已启用，但后台迟迟没有起来
    @Published var trusted = false
    @Published var status = 0             // 与 engine.h 的 Status 一致
    @Published var rivals: [String] = []
    @Published var problem: String?
    @Published var fingers: Int { didSet { save("fingers", fingers) } }
    @Published var tap: Bool { didSet { save("tap", tap) } }
    @Published var windowKeys: Bool { didSet { save("windowKeys", windowKeys) } }
    @Published var windowSnap: Bool { didSet { save("windowSnap", windowSnap) } }

    private var statusToken: Int32 = NOTIFY_TOKEN_INVALID
    private var timer: Timer?
    private var waitingSince = Date()

    init() {
        let d = UserDefaults.standard
        fingers = d.integer(forKey: "fingers") == 4 ? 4 : 3
        tap = d.bool(forKey: "tap")
        windowKeys = d.object(forKey: "windowKeys") as? Bool ?? true
        windowSnap = d.object(forKey: "windowSnap") as? Bool ?? true
        notify_register_check("\(domain).status", &statusToken)
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.refresh() }
    }

    private func save(_ key: String, _ value: Any) {
        CFPreferencesSetAppValue(key as CFString, value as CFPropertyList, domain as CFString)
        CFPreferencesAppSynchronize(domain as CFString)
        notify_post("\(domain).reload")
    }

    func refresh() {
        set(\.enabled, Autostart.isEnabled)
        set(\.trusted, AXIsProcessTrusted())
        set(\.rivals, [("art.ginzburg.MiddleClick", "MiddleClick"), ("com.crowdcafe.windowmagnet", "Magnet")].filter { !NSRunningApplication.runningApplications(withBundleIdentifier: $0.0).isEmpty }.map(\.1))
        var value: UInt64 = 0
        notify_get_state(statusToken, &value)
        let alive = value >> 8 > 0 && kill(pid_t(value >> 8), 0) == 0      // 高位是后台的进程号
        if alive || !enabled { waitingSince = Date() }
        set(\.stalled, Date().timeIntervalSince(waitingSince) > 5)
        set(\.status, alive ? Int(value & 0xff) : 0)
    }

    /// 没变就不赋值，免得每秒重绘。
    private func set<T: Equatable>(_ key: ReferenceWritableKeyPath<Model, T>, _ value: T) { if self[keyPath: key] != value { self[keyPath: key] = value } }

    func setEnabled(_ on: Bool) {
        problem = nil
        do { if on { try Autostart.enable() } else { try Autostart.disable() } }
        catch { problem = error.localizedDescription }
        refresh()
        if enabled, !trusted { askPermission() }
    }

    func askPermission() { Permission.ask() }

    var summary: (text: String, color: Color) {
        if !enabled { return (L("未启用"), .secondary) }
        if stalled { return (L("后台没有启动"), .red) }
        if !trusted { return (L("等待授权"), .orange) }
        return switch status {
        case 2: (L("运行中"), .green)
        case 3: (L("没有找到触控板"), .orange)
        case 4: (L("窗口功能正常，中键不支持此系统版本"), .orange)
        default: (L("正在启动…"), .secondary)
        }
    }
}

/// 窗口底：和 xSpace 一样的半透明毛玻璃。系统开了“降低透明度”时自动变回不透明。
struct Backdrop: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView { let v = NSVisualEffectView(); v.material = .underWindowBackground; v.blendingMode = .behindWindow; v.state = .active; return v }
    func updateNSView(_ v: NSVisualEffectView, context: Context) {}
}

struct Settings: View {
    @ObservedObject var model: Model

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 56, height: 56)
                VStack(alignment: .leading, spacing: 3) {
                    Text("xSnap").font(.title2.weight(.semibold))
                    HStack(spacing: 6) {
                        Circle().fill(model.summary.color).frame(width: 8, height: 8)
                        Text(model.summary.text).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Toggle("", isOn: Binding(get: { model.enabled }, set: model.setEnabled)).toggleStyle(.switch).labelsHidden().controlSize(.large)
            }
            .padding(.horizontal, 24).padding(.top, 8).padding(.bottom, 4)

            Form {
                if let problem = model.problem { Label(problem, systemImage: "xmark.octagon").foregroundStyle(.red) }
                if model.stalled {
                    notice(L("后台没有启动，请确认“登录项与扩展”里允许它在后台运行。"), L("打开登录项")) { openLoginItems() }
                } else if model.enabled, !model.trusted {
                    notice(L("改写点击和移动窗口需要授权：在“\(Permission.name)”里点左下角的“＋”，选 xSnap，允许控制整台 Mac。"), L("打开设置")) { model.askPermission() }
                }
                ForEach(model.rivals, id: \.self) { Label(L("\($0) 也在运行，两个会重复，请退出它。"), systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                Section(L("中键")) {
                    Picker(L("手指数"), selection: $model.fingers) { Text(L("三指")).tag(3); Text(L("四指")).tag(4) }.pickerStyle(.segmented)
                    Toggle(isOn: $model.tap) {
                        Text(L("轻点也算"))
                        Text(L("关闭时只有按下才算，不容易误触"))
                    }
                }
                Section { TestPad().frame(height: 64).listRowInsets(EdgeInsets()) }
                Section(L("窗口")) {
                    Toggle(L("快捷键"), isOn: $model.windowKeys)
                    Toggle(isOn: $model.windowSnap) {
                        Text(L("拖到屏幕边缘吸附"))
                        Text(L("拖开时自动恢复原来的大小"))
                    }
                    ShortcutSheet().opacity(model.windowKeys ? 1 : 0.4)
                }
            }
            .formStyle(.grouped).scrollDisabled(true).scrollContentBackground(.hidden)

            Text(L("启用后随登录自动运行，没有菜单栏图标。要改设置，再次打开这个 App 即可。"))
                .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .padding(.horizontal, 24).padding(.bottom, 18)
        }
        .frame(width: 460).fixedSize(horizontal: false, vertical: true)
        .background(Backdrop().ignoresSafeArea())
    }

    private func notice(_ text: String, _ button: String, _ action: @escaping () -> Void) -> some View {
        HStack { Label(text, systemImage: "hand.raised").foregroundStyle(.orange); Spacer(); Button(button, action: action) }
    }
}

/// 试用区：直接显示这里收到的是哪种点击。
struct TestPad: NSViewRepresentable {
    func makeNSView(context: Context) -> PadView { PadView() }
    func updateNSView(_ view: PadView, context: Context) {}

    final class PadView: NSView {
        private let label = NSTextField(labelWithString: L("在这里按一下试试"))
        private var reset: DispatchWorkItem?

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            label.font = .systemFont(ofSize: 13, weight: .medium)
            label.textColor = .secondaryLabelColor
            label.translatesAutoresizingMaskIntoConstraints = false
            addSubview(label)
            NSLayoutConstraint.activate([label.centerXAnchor.constraint(equalTo: centerXAnchor), label.centerYAnchor.constraint(equalTo: centerYAnchor)])
        }
        required init?(coder: NSCoder) { fatalError() }
        override var mouseDownCanMoveWindow: Bool { false }

        private func show(_ text: String, _ color: NSColor) {
            label.stringValue = text
            label.textColor = color == .clear ? .secondaryLabelColor : color
            layer?.backgroundColor = color.withAlphaComponent(color == .clear ? 0 : 0.14).cgColor
            reset?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.label.stringValue = L("在这里按一下试试"); self?.label.textColor = .secondaryLabelColor; self?.layer?.backgroundColor = nil }
            reset = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6, execute: work)
        }
        override func mouseDown(with event: NSEvent) { show(L("收到左键"), .clear) }
        override func rightMouseDown(with event: NSEvent) { show(L("收到右键"), .clear) }
        override func otherMouseDown(with event: NSEvent) { if event.buttonNumber == 2 { show(L("✓ 收到中键"), .systemGreen) } }
        override func otherMouseDragged(with event: NSEvent) { if event.buttonNumber == 2 { show(L("✓ 中键拖动"), .systemGreen) } }
    }
}

private func openLoginItems() { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")!) }

final class Delegate: NSObject, NSApplicationDelegate {
    private var window: NSWindow!
    private let model = Model()

    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = NSMenu(), item = NSMenuItem(), app = NSMenu()
        app.addItem(withTitle: L("关闭窗口"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        app.addItem(withTitle: L("退出设置"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.submenu = app; menu.addItem(item); NSApp.mainMenu = menu

        let host = NSHostingController(rootView: Settings(model: model))
        host.sizingOptions = .preferredContentSize
        window = NSWindow(contentViewController: host)
        window.styleMask = [.titled, .closable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.title = "xSnap"
        window.isMovableByWindowBackground = true
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        var token: Int32 = 0
        notify_register_dispatch("app.xsnap.mac.front", &token, .main) { [weak self] _ in self?.window.makeKeyAndOrderFront(nil); NSApp.activate() }
        if let path = ProcessInfo.processInfo.environment["XSNAP_SHOT"] { DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.shoot(path) } }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// 截自己的窗口，供检查外观。
    private func shoot(_ path: String) {
        let view = window.contentView!.superview!, rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        NSApp.terminate(nil)
    }
}

@_cdecl("xsnap_run_ui") public func runUI() {
    let app = NSApplication.shared, delegate = Delegate()
    app.delegate = delegate
    app.setActivationPolicy(.regular)
    withExtendedLifetime(delegate) { app.run() }
}

@_cdecl("xsnap_enable") public func enable(_ on: Int32) -> Int32 {
    do { if on != 0 { try Autostart.enable() } else { try Autostart.disable() } }
    catch { print(error.localizedDescription); return 1 }
    print(Autostart.isEnabled ? L("已启用") : L("已停用"))
    return 0
}
