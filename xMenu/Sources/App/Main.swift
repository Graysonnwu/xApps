// xMenu 主程序：访达扩展点了菜单后把它叫醒，做完就退出。用户自己双击打开时显示设置。
import AppKit
import FinderSync
import SwiftUI

final class Model: ObservableObject {
    @Published var config = Config.load() { didSet { if config != oldValue { try? Store.write(config, Store.config) } } }
    @Published var enabled = FIFinderSyncController.isExtensionEnabled
    private var timer: Timer?
    init() {
        timer = .scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let self else { return }
            let now = FIFinderSyncController.isExtensionEnabled; if now != enabled { enabled = now }
            let disk = Config.load(); if disk.recent != config.recent { config.recent = disk.recent }       // 用的时候会记下最近位置
        }
    }
    deinit { timer?.invalidate() }
    func shown(_ f: Feature) -> Binding<Bool> { Binding(get: { !self.config.off.contains(f) }, set: { if $0 { self.config.off.remove(f) } else { self.config.off.insert(f) } }) }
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
                    Text("xMenu").font(.title2.weight(.semibold))
                    HStack(spacing: 6) {
                        Circle().fill(model.enabled ? .green : .orange).frame(width: 8, height: 8)
                        Text(model.enabled ? L("已在访达右键菜单里") : L("还没有在系统里打开")).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if !model.enabled { Button(L("去打开…")) { FIFinderSyncController.showExtensionManagementInterface() }.buttonStyle(.borderedProminent) }
            }
            .padding(.horizontal, 24).padding(.top, 8).padding(.bottom, 4)
            Form {
                Section(L("菜单里显示")) { ForEach(Feature.allCases.filter { !Feature.tucked.contains($0) }, id: \.self, content: row) }
                Section(L("收在“更多”里")) { ForEach(Feature.tucked, id: \.self, content: row) }
                Section {
                    ForEach(model.config.folders, id: \.self) { p in item(p) { model.config.folders.removeAll { $0 == p } } }
                    if !model.config.recent.isEmpty { HStack { Text(L("最近用过 \(model.config.recent.count) 个位置")).foregroundStyle(.secondary); Spacer(); Button(L("清除")) { model.config.recent = [] } } }
                } header: { head(L("移动、复制的常用位置")) { if let f = Ask.folder(L("添加")), !model.config.folders.contains(f.path) { model.config.folders.append(f.path) } } }
                Section {
                    ForEach(model.config.apps, id: \.self) { p in item(p) { model.config.apps.removeAll { $0 == p } } }
                    if model.config.apps.count > 2 { Text(L("超过两个就收进子菜单")).font(.caption).foregroundStyle(.secondary) }
                } header: { head(L("打开文件夹用的 App"), addApp) }
                Section(L("其他")) {
                    LabeledContent { Button(L("打开模板文件夹")) { NSWorkspace.shared.open(Store.templates) } } label: { note(L("新建文件的模板"), L("放进去的任何文件都会出现在“新建文件”里")) }
                    Picker(selection: $model.config.level) { Text(L("快")).tag(1); Text(L("标准")).tag(5); Text(L("最小")).tag(9) } label: { note(L("压缩程度"), model.config.level == 9 ? L("慢，压 7z 时更占内存") : nil) }
                    Toggle(L("菜单显示图标"), isOn: $model.config.icons)
                    Toggle(L("完成后在访达里选中"), isOn: $model.config.reveal)
                }
            }
            .formStyle(.grouped).scrollContentBackground(.hidden)
        }
        .frame(width: 460, height: 680)
        .background(Backdrop().ignoresSafeArea())
    }
    private func row(_ f: Feature) -> some View { Toggle(isOn: model.shown(f)) { Label(f.title, systemImage: f.symbol) } }
    private func note(_ title: String, _ text: String?) -> some View { VStack(alignment: .leading, spacing: 2) { Text(title); if let text { Text(text).font(.caption).foregroundStyle(.secondary) } } }
    private func head(_ title: String, _ add: @escaping () -> Void) -> some View { HStack { Text(title); Spacer(); Button(L("添加…"), action: add).controlSize(.small) } }
    private func item(_ path: String, _ remove: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().frame(width: 18, height: 18)
            Text(FileManager.default.displayName(atPath: path)).help(path)
            if !FileManager.default.fileExists(atPath: path) { Text(L("找不到")).foregroundStyle(.orange) }
            Spacer()
            Button(action: remove) { Image(systemName: "minus.circle.fill").foregroundStyle(.secondary) }.buttonStyle(.plain).accessibilityLabel(L("移除"))
        }
    }
    private func addApp() {
        let p = NSOpenPanel()
        p.directoryURL = URL(fileURLWithPath: "/Applications"); p.allowedContentTypes = [.application]; p.allowsMultipleSelection = true; p.prompt = L("添加")
        if p.runModal() == .OK { model.config.apps += p.urls.map(\.path).filter { !model.config.apps.contains($0) } }
    }
}

final class Delegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let center = Center()
    private var window: NSWindow?, summoned = false, leaving: DispatchWorkItem?

    func applicationWillFinishLaunching(_ n: Notification) { center.onIdle = { [weak self] in self?.leaveSoon() }; Self.installTemplates() }

    func application(_ app: NSApplication, open urls: [URL]) {
        summoned = true; leaving?.cancel()
        let files = urls.filter { $0.isFileURL && Kind.isArchive($0) }          // 双击压缩包
        if !files.isEmpty { center.start(Request(.extract, files)) }
        center.collect()
    }
    func applicationDidFinishLaunching(_ n: Notification) {
        // 打开网址的消息可能比这一步稍晚到
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { if !self.summoned { self.showSettings() } }
    }
    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool { showSettings(); return false }
    func applicationShouldTerminate(_ app: NSApplication) -> NSApplication.TerminateReply {
        guard center.jobs.contains(where: { $0.state == .running }) else { return .terminateNow }
        return Ask.confirm(L("还有没做完的事，要停下吗？"), [L("没做完的不会留下半成品，原文件也不会少。")], L("停下并退出")) ? { center.stop { app.reply(toApplicationShouldTerminate: true) }; return .terminateLater }() : .terminateCancel
    }

    private func leaveSoon() {
        leaving?.cancel()
        guard window == nil else { return }
        let work = DispatchWorkItem { [weak self] in if let self, !center.busy, window == nil { if center.waiting { center.collect() } else { NSApp.terminate(nil) } } }
        leaving = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: work)         // 稍等一会儿，连着点几下不用反复启动
    }

    private func showSettings() {
        leaving?.cancel()
        if window == nil {
            NSApp.setActivationPolicy(.regular)
            let menu = NSMenu(), item = NSMenuItem(), app = NSMenu()
            app.addItem(withTitle: L("关闭窗口"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
            app.addItem(withTitle: L("退出 xMenu"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
            item.submenu = app; menu.addItem(item); NSApp.mainMenu = menu
            let w = NSWindow(contentViewController: NSHostingController(rootView: Settings(model: Model())))
            w.styleMask = [.titled, .closable, .fullSizeContentView]; w.titlebarAppearsTransparent = true; w.titleVisibility = .hidden; w.title = "xMenu"
            w.isMovableByWindowBackground = true; w.isReleasedWhenClosed = false; w.delegate = self; w.center()
            window = w
        }
        window?.makeKeyAndOrderFront(nil); NSApp.activate()
        if let path = ProcessInfo.processInfo.environment["XMENU_SHOT"] { DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { Self.shoot(self.window!, path) } }
    }
    func windowWillClose(_ n: Notification) { window = nil; NSApp.setActivationPolicy(.accessory); if !center.busy { leaveSoon() } }

    /// 第一次运行时放好自带模板；用户删掉的不再补回来。
    static func installTemplates() {
        let fm = FileManager.default
        guard !fm.fileExists(atPath: Store.templates.path), let from = Bundle.main.url(forResource: "Templates", withExtension: nil) else { return }
        try? fm.createDirectory(at: Store.folder, withIntermediateDirectories: true)
        try? fm.copyItem(at: from, to: Store.templates)
        for (file, name) in ["Word 文档.docx": L("Word 文档"), "Excel 表格.xlsx": L("Excel 表格"), "PPT 演示.pptx": L("PPT 演示"), "文本.txt": L("文本")] {
            let u = Store.templates.appendingPathComponent(file); try? fm.moveItem(at: u, to: Store.templates.appendingPathComponent(name).appendingPathExtension(u.pathExtension))
        }
    }
    /// 截自己的窗口，供检查外观。
    private static func shoot(_ window: NSWindow, _ path: String) {
        let view = window.contentView!.superview!, rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        NSApp.terminate(nil)
    }
}

/// 命令行：xMenu --perform 请求.json。给测试用，密码从环境变量 XMENU_PASSWORD 读。
private final class Terminal: Host {
    var cancelled = false, process: Process?
    private var asked = 0
    func progress(_ value: Double?, _ text: String?) {}
    func password(_ name: String, wrong: Bool) -> String? { asked += 1; return asked > 2 ? nil : ProcessInfo.processInfo.environment["XMENU_PASSWORD"] }
    func confirm(_ title: String, _ lines: [String], _ button: String) -> Bool { true }
}

@main enum Main {
    static func main() {
        signal(SIGPIPE, SIG_IGN)          // 工具先退出时，往它写密码不该把自己也带走
        let a = CommandLine.arguments
        if a.count == 3, a[1] == "--perform" {
            guard let r = Store.read(Request.self, URL(fileURLWithPath: a[2])) else { print("请求读不出来"); exit(2) }
            Delegate.installTemplates()
            do { let o = try Engine(Terminal(), .load()).run(r); print(o.text); o.reveal.forEach { print($0.path) }; exit(0) }
            catch is Cancelled { print("已取消"); exit(3) }
            catch let f as Failure { print(f.message, f.detail); exit(1) }
            catch { print(error.localizedDescription); exit(1) }
        }
        let app = NSApplication.shared, delegate = Delegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}
