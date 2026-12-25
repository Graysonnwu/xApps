// 设置窗口。只在用户双击 App 时载入，关掉窗口即退出，不影响后台。
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import notify

private let domain = "app.xawake.mac"

/// 与 agent.h 的 Flag 一致
private struct Flags: OptionSet {
    let rawValue: UInt64
    static let running = Flags(rawValue: 1), power = Flags(rawValue: 2), holding = Flags(rawValue: 4), closed = Flags(rawValue: 8)
    static let locked = Flags(rawValue: 16), dark = Flags(rawValue: 32), lidBlocked = Flags(rawValue: 64), dimmed = Flags(rawValue: 128)
}

/// 与 agent.h 的 Reason 一致
private enum Reason: UInt64 { case none, paused, battery, lowBattery, schedule, app }

/// 设置项。改了就存下并通知后台，立即生效。
final class Options: ObservableObject {
    static let defaults: [String: Any] = ["battery": false, "batteryFloor": 20, "schedule": false, "from": 480, "to": 1380, "apps": [String](), "lid": true, "screen": true, "dimAfter": 0, "grace": 30]
    @Published var battery = false { didSet { save("battery", battery) } }
    @Published var floor = 0 { didSet { save("batteryFloor", floor) } }
    @Published var schedule = false { didSet { save("schedule", schedule) } }
    @Published var from = 0 { didSet { save("from", from) } }
    @Published var to = 0 { didSet { save("to", to) } }
    @Published var apps: [String] = [] { didSet { save("apps", apps) } }
    @Published var lid = false { didSet { save("lid", lid) } }
    @Published var screen = false { didSet { save("screen", screen) } }
    @Published var dim = 0 { didSet { save("dimAfter", dim) } }
    @Published var grace = 0 { didSet { save("grace", grace) } }
    @Published var pausedUntil: Date? { didSet { save("pausedUntil", pausedUntil) } }
    private var loading = false
    private let store = UserDefaults.standard

    init() { store.register(defaults: Self.defaults); load() }

    private func load() {
        loading = true; defer { loading = false }
        battery = store.bool(forKey: "battery"); floor = store.integer(forKey: "batteryFloor")
        schedule = store.bool(forKey: "schedule"); from = store.integer(forKey: "from"); to = store.integer(forKey: "to")
        apps = store.stringArray(forKey: "apps") ?? []
        lid = store.bool(forKey: "lid"); screen = store.bool(forKey: "screen")
        dim = store.integer(forKey: "dimAfter"); grace = store.integer(forKey: "grace")
        pausedUntil = store.object(forKey: "pausedUntil") as? Date
    }

    private func save(_ key: String, _ value: Any?) {
        guard !loading else { return }
        store.set(value, forKey: key); tell()
    }
    private func tell() { store.synchronize(); notify_post("\(domain).reload") }

    var isDefault: Bool { !Self.defaults.keys.contains { store.persistentDomain(forName: domain)?[$0] != nil && !(store.object(forKey: $0) as AnyObject).isEqual(Self.defaults[$0]) } }
    func reset() { Self.defaults.keys.forEach(store.removeObject); load(); tell() }

    func pause(_ until: Date) { pausedUntil = until }
    static var tomorrowMorning: Date { Calendar.current.nextDate(after: Date(), matching: DateComponents(hour: 8, minute: 0), matchingPolicy: .nextTime)! }

    /// 把“第几分钟”当作时间给选择器用。
    func time(_ key: ReferenceWritableKeyPath<Options, Int>) -> Binding<Date> {
        Binding(get: { Calendar.current.startOfDay(for: Date()).addingTimeInterval(Double(self[keyPath: key]) * 60) },
                set: { let c = Calendar.current.dateComponents([.hour, .minute], from: $0); self[keyPath: key] = c.hour! * 60 + c.minute! })
    }
}

struct Record: Equatable { var closed: Date, seconds: Double, slept: Double, locked: Bool }

final class Model: ObservableObject {
    @Published var enabled = false
    @Published var stalled = false        // 已启用，但后台迟迟没有起来
    @Published fileprivate var flags: Flags = []
    @Published fileprivate var reason = Reason.none
    @Published var paused: Date?          // 暂停到什么时候，过了就是 nil
    let options = Options()
    @Published var record: Record?
    @Published var rivals: [String] = []
    @Published var corners: [String] = []
    @Published var problem: String?

    private var statusToken: Int32 = NOTIFY_TOKEN_INVALID
    private var timer: Timer?
    private var waitingSince = Date()

    init() {
        notify_register_check("\(domain).status", &statusToken)
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.refresh() }
    }

    func refresh() {
        set(\.enabled, Autostart.isEnabled)
        var value: UInt64 = 0
        notify_get_state(statusToken, &value)
        let alive = value >> 16 > 0 && kill(pid_t(value >> 16), 0) == 0      // 高位是后台的进程号
        if alive || !enabled { waitingSince = Date() }
        set(\.stalled, Date().timeIntervalSince(waitingSince) > 5)
        set(\.flags, alive ? Flags(rawValue: value & 0xff) : [])
        set(\.reason, Reason(rawValue: value >> 8 & 0xff) ?? .none)
        set(\.paused, options.pausedUntil.flatMap { $0 > Date() ? $0 : nil })
        CFPreferencesAppSynchronize(domain as CFString)
        if let d = CFPreferencesCopyAppValue("lastClosed" as CFString, domain as CFString) as? [String: Any],
           let closed = d["closed"] as? Date, let seconds = d["seconds"] as? Double, let slept = d["slept"] as? Double, let locked = d["locked"] as? Bool {
            set(\.record, Record(closed: closed, seconds: seconds, slept: slept, locked: locked))
        }
        set(\.rivals, Self.findRivals())
        set(\.corners, Self.findCorners())
    }

    /// 没变就不赋值，免得每秒重绘。
    private func set<T: Equatable>(_ key: ReferenceWritableKeyPath<Model, T>, _ value: T) { if self[keyPath: key] != value { self[keyPath: key] = value } }

    private static func findRivals() -> [String] {
        NSRunningApplication.runningApplications(withBundleIdentifier: "com.if.Amphetamine").isEmpty ? [] : ["Amphetamine"]
    }

    /// 会让显示器睡眠、启动屏保或直接锁屏的触发角：远程操作时指针碰到就会锁屏。
    private static func findCorners() -> [String] {
        [("tl", L("左上角")), ("tr", L("右上角")), ("bl", L("左下角")), ("br", L("右下角"))].compactMap { key, name in
            let dock = "com.apple.dock" as CFString
            guard let action = CFPreferencesCopyAppValue("wvous-\(key)-corner" as CFString, dock) as? Int, [5, 10, 13].contains(action),
                  (CFPreferencesCopyAppValue("wvous-\(key)-modifier" as CFString, dock) as? Int ?? 0) & ~0x100000 == 0 else { return nil }
            return name
        }
    }

    /// 后台可能早已被强杀，来不及复原系统，所以停用后总是再清理一遍。
    static func turnOff() throws {
        try Autostart.disable()
        Autostart.run(Bundle.main.executablePath!, ["--cleanup"])
    }

    func setEnabled(_ on: Bool) {
        problem = nil
        do { if on { try Autostart.enable() } else { try Self.turnOff() } }
        catch { problem = error.localizedDescription }
        refresh()
    }

    var summary: (text: String, color: Color) {
        if !enabled { return (L("未启用"), .secondary) }
        if stalled { return (L("后台没有启动"), .red) }
        if !flags.contains(.running) { return (L("正在启动…"), .secondary) }
        let holding = flags.contains(.holding), usual = holding ? L("，稍后恢复正常睡眠") : L("，按系统默认睡眠"), color: Color = holding ? .orange : .secondary
        switch reason {
        case .paused: return (L("已暂停，按系统默认睡眠"), .secondary)
        case .battery: return (holding ? L("刚拔电，稍后恢复正常睡眠") : L("用电池中，按系统默认睡眠"), color)
        case .lowBattery: return (L("电量不足 \(options.floor)%") + usual, color)
        case .schedule: return (L("不在设定的时段") + usual, color)
        case .app: return (L("指定的程序没在运行") + usual, color)
        case .none: break
        }
        if options.lid, !flags.contains(.lidBlocked) { return (L("系统没有接受合盖设置"), .red) }
        return ((flags.contains(.power) ? L("插电") : L("用电池")) + L("在线中") + (options.lid ? L("，可以合盖") : "") + (flags.contains(.dimmed) ? L("，屏幕已调暗") : ""), .green)
    }
}

/// 窗口底：和 xSpace 一样的半透明毛玻璃。系统开了“降低透明度”时自动变回不透明。
struct Backdrop: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView { let v = NSVisualEffectView(); v.material = .underWindowBackground; v.blendingMode = .behindWindow; v.state = .active; return v }
    func updateNSView(_ v: NSVisualEffectView, context: Context) {}
}

struct Settings: View {
    @ObservedObject var model: Model
    @ObservedObject var options: Options

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 56, height: 56)
                VStack(alignment: .leading, spacing: 3) {
                    Text("xAwake").font(.title2.weight(.semibold))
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
                    HStack { warning(L("后台没有启动，请确认“登录项与扩展”里允许它在后台运行。")); Spacer(); Button(L("打开登录项")) { openLoginItems() } }
                }
                ForEach(model.rivals, id: \.self) { warning(L("\($0) 也在运行，两个会重复。")) }
                if !model.corners.isEmpty {
                    warning(L("\(model.corners.joined(separator: L("、")))设了会锁屏的触发角，远程操作时指针碰到就会锁。可在“桌面与程序坞”里改掉。"))
                }
                if model.enabled { pause }
                Section(L("什么时候保持在线")) {
                    Toggle(isOn: $options.battery) { label(L("用电池时也保持"), options.battery ? L("合盖放进包里也不会睡，注意发热") : L("关闭时只在插着电时保持")) }
                    if options.battery { Picker(L("电量低于多少就停"), selection: $options.floor) { ForEach(choices([10, 20, 30, 50, 80], options.floor), id: \.self) { Text("\($0)%").tag($0) } } }
                    Toggle(isOn: $options.schedule) { label(L("只在指定时段"), options.schedule ? L("到点时电脑若已睡着，要等唤醒后才生效") : nil) }
                    if options.schedule {
                        HStack(spacing: 6) {
                            Text(options.from == options.to ? L("全天") : options.from > options.to ? L("跨过午夜，到第二天") : L("每天")).foregroundStyle(.secondary)
                            Spacer()
                            DatePicker(L("开始"), selection: options.time(\.from), displayedComponents: .hourAndMinute).labelsHidden()
                            Text(L("至"))
                            DatePicker(L("结束"), selection: options.time(\.to), displayedComponents: .hourAndMinute).labelsHidden()
                        }
                    }
                    HStack {
                        label(L("只在这些程序运行时"), options.apps.isEmpty ? L("没有添加，不限制") : L("任意一个在运行就算，最多一分钟生效"))
                        Spacer()
                        Button(L("添加…")) { addApps() }.disabled(options.apps.count >= 6)
                    }
                    ForEach(options.apps, id: \.self) { path in
                        HStack(spacing: 8) {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().frame(width: 18, height: 18)
                            Text(FileManager.default.displayName(atPath: path)).help(path)
                            if !FileManager.default.fileExists(atPath: path) { Text(L("已不存在")).foregroundStyle(.orange) }
                            Spacer()
                            Button { options.apps.removeAll { $0 == path } } label: { Image(systemName: "minus.circle.fill").foregroundStyle(.secondary) }.buttonStyle(.plain).accessibilityLabel(L("移除"))
                        }
                    }
                }
                Section(L("保持在线时")) {
                    Toggle(isOn: $options.lid) { label(L("合盖不睡眠"), options.lid ? L("只关屏幕背光，程序和桌面照常可用") : L("合盖照常睡眠")) }
                    Toggle(isOn: $options.screen) { label(L("不关屏、不自动锁屏"), options.screen ? L("手动按 ⌃⌘Q 锁屏仍然有效") : L("屏幕按系统设置关闭，可能随即锁屏，远程就无法操作桌面")) }
                    Picker(selection: $options.dim) {
                        Text(L("从不")).tag(0)
                        ForEach(choices([5, 10, 30, 60], options.dim).filter { $0 > 0 }, id: \.self) { Text($0 == 60 ? L("1 小时后") : L("\($0) 分钟后")).tag($0) }
                    } label: { label(L("没人操作时关掉屏幕背光"), L("不会锁屏，一动就亮；放视频时不关")) }
                    Picker(selection: $options.grace) {
                        Text(L("立即")).tag(0)
                        ForEach(choices([30, 120, 300, 900], options.grace).filter { $0 > 0 }, id: \.self) { Text($0 < 60 ? L("\($0) 秒") : L("\($0 / 60) 分钟")).tag($0) }
                    } label: { label(L("不再满足条件后，等多久进入睡眠"), L("例如拔电、程序退出")) }
                }
                Section(L("上次合盖")) {
                    if let r = model.record {
                        LabeledContent(r.closed.formatted(date: .abbreviated, time: .shortened), value: Duration.seconds(r.seconds).formatted(.units(allowed: [.days, .hours, .minutes, .seconds], maximumUnitCount: 2)))
                        Label(verdict(r), systemImage: r.locked || r.slept > 5 ? "exclamationmark.triangle" : "checkmark.circle").foregroundStyle(r.locked || r.slept > 5 ? .orange : .green)
                    } else { Text(L("还没有记录，合一次盖再来看")).foregroundStyle(.secondary) }
                }
            }
            .formStyle(.grouped).scrollDisabled(true).scrollContentBackground(.hidden)

            HStack(alignment: .firstTextBaseline) {
                Text(options.screen ? L("没有锁屏，意味着开盖就能直接使用这台电脑。") : "").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(L("恢复默认")) { options.reset() }.controlSize(.small).disabled(options.isDefault)
            }
            .padding(.horizontal, 24).padding(.bottom, 16)
        }
        .frame(width: 440).fixedSize(horizontal: false, vertical: true)
        .background(Backdrop().ignoresSafeArea())
    }

    private func verdict(_ r: Record) -> String {
        let sleep = r.slept > 5 ? L("睡眠了 \(Duration.seconds(r.slept).formatted(.units(allowed: [.hours, .minutes, .seconds], maximumUnitCount: 2)))") : L("全程没有睡眠")
        return sleep + (r.locked ? L("，期间锁过屏") : L("，也没有锁屏"))
    }
    private func warning(_ text: String) -> some View { Label(text, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
    private func label(_ title: String, _ note: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) { Text(title); if let note { Text(note).font(.caption).foregroundStyle(.secondary) } }
    }
    /// 命令行里设了别的值时，也要能显示出来。
    private func choices(_ list: [Int], _ now: Int) -> [Int] { list.contains(now) ? list : (list + [now]).sorted() }

    @ViewBuilder private var pause: some View {
        if let until = model.paused {
            HStack {
                Label(L("暂停到 \(until.formatted(date: Calendar.current.isDateInToday(until) ? .omitted : .abbreviated, time: .shortened))"), systemImage: "pause.circle.fill").foregroundStyle(.orange)
                Spacer()
                Button(L("继续")) { options.pausedUntil = nil; model.refresh() }
            }
        } else {
            HStack {
                label(L("临时暂停"), L("到时间自动恢复"))
                Spacer()
                Menu(L("暂停")) {
                    ForEach([(30, L("30 分钟")), (60, L("1 小时")), (180, L("3 小时"))], id: \.0) { minutes, name in Button(name) { options.pause(Date().addingTimeInterval(Double(minutes) * 60)); model.refresh() } }
                    Button(L("到早上 8:00")) { options.pause(Options.tomorrowMorning); model.refresh() }
                }
                .fixedSize()
            }
        }
    }

    private func addApps() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application, .unixExecutable]
        panel.allowsMultipleSelection = true
        panel.prompt = L("添加")
        panel.message = L("选取 App 或命令行程序。隐藏的文件夹可按 ⇧⌘G 输入路径。")
        guard panel.runModal() == .OK else { return }
        options.apps = Array((options.apps + panel.urls.map(\.path).filter { !options.apps.contains($0) }).prefix(6))      // 再多窗口就放不下了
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

        let host = NSHostingController(rootView: Settings(model: model, options: model.options))
        host.sizingOptions = .preferredContentSize
        window = NSWindow(contentViewController: host)
        window.styleMask = [.titled, .closable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.title = "xAwake"
        window.isMovableByWindowBackground = true
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        if let path = ProcessInfo.processInfo.environment["XAWAKE_SHOT"] { DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.shoot(path) } }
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

@_cdecl("xawake_run_ui") public func runUI() {
    let app = NSApplication.shared, delegate = Delegate()
    app.delegate = delegate
    app.setActivationPolicy(.regular)
    withExtendedLifetime(delegate) { app.run() }
}

@_cdecl("xawake_enable") public func enable(_ on: Int32) -> Int32 {
    do { if on != 0 { try Autostart.enable() } else { try Model.turnOff() } }
    catch { print(error.localizedDescription); return 1 }
    print(Autostart.isEnabled ? L("已启用") : L("已停用"))
    return 0
}
