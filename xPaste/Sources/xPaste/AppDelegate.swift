import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var item: NSStatusItem!
    private let panel = PanelController()
    private var settings: SettingsController?
    private var flash: DispatchWorkItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        do { try Store.shared.open() } catch {
            let alert = NSAlert()
            alert.messageText = L("无法打开剪贴板历史")
            alert.informativeText = "\(Store.shared.directory.path)\n\(error)"
            alert.runModal()
            return NSApp.terminate(nil)
        }
        buildStatusItem()
        buildMainMenu()
        panel.makeMenu = { [weak self] in self?.menu() ?? NSMenu() }
        panel.onCopied = { [weak self] in self?.flashCopied() }
        panel.onClose = { [weak self] in self?.item.button?.highlight(false) }
        HotKey.shared.action = { [weak self] in self?.hotKeyPressed() }
        HotKey.shared.register()
        Monitor.shared.start()
        #if TESTDRIVER
        TestDriver.shared.open = { [self] in panel.show(.statusItem(buttonFrame)) }
        TestDriver.shared.click = { [self] in item.button?.performClick(nil) }
        TestDriver.shared.settings = { [self] in showSettings() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { TestDriver.shared.next() }
        #endif
    }

    func applicationWillTerminate(_ notification: Notification) { Store.shared.flush() }

    /// 已在运行时再次双击 App：打开面板，否则看起来像没反应。
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !panel.isOpen { panel.show(.statusItem(buttonFrame)) }
        return false
    }

    // MARK: 菜单栏图标

    private func buildStatusItem() {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.autosaveName = "xPaste"
        item.button?.toolTip = "xPaste"
        updateIcon()
        item.button?.target = self
        item.button?.action = #selector(statusClicked)
        item.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])
    }

    private func updateIcon() {
        item.button?.image = Theme.symbol("list.clipboard", size: 14, weight: .medium, label: "xPaste")
        item.button?.appearsDisabled = Prefs.paused
    }

    /// 复制成功后图标短暂变成对勾。
    private func flashCopied() {
        flash?.cancel()
        item.button?.image = Theme.symbol("checkmark", size: 13, weight: .bold, label: L("已复制"))
        let work = DispatchWorkItem { [weak self] in self?.updateIcon() }
        flash = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
    }

    private var buttonFrame: NSRect {
        guard let button = item.button, let window = button.window else { return .zero }
        return window.convertToScreen(button.convert(button.bounds, to: nil))
    }

    /// 普通点击开关面板，右键弹菜单，⌥ 点击暂停记录。
    @objc private func statusClicked() {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseDown || event?.modifierFlags.contains(.control) == true {
            menu().popUp(positioning: nil, at: NSPoint(x: 0, y: (item.button?.bounds.height ?? 22) + 6), in: item.button)
        } else if event?.modifierFlags.contains(.option) == true {
            togglePause()
        } else if panel.isOpen {
            panel.close()
        } else if !panel.justDismissedByClick {   // 这次点击刚把面板关掉，不要又打开
            panel.show(.statusItem(buttonFrame))
            DispatchQueue.main.async { [self] in item.button?.highlight(panel.isOpen) }
        }
    }

    private func hotKeyPressed() {
        if panel.isOpen { return panel.close() }
        panel.show(Prefs.openAtCursor ? .cursor : .statusItem(buttonFrame))
    }

    // MARK: 菜单

    private func menu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(BlockItem(Prefs.paused ? L("继续记录") : L("暂停记录"), symbol: Prefs.paused ? "play" : "pause") { [weak self] in self?.togglePause() })
        menu.addItem(.separator())
        menu.addItem(BlockItem(L("设置…"), symbol: "gearshape", key: ",") { [weak self] in self?.showSettings() })
        menu.addItem(BlockItem(L("关于 xPaste"), symbol: "info.circle") { [weak self] in
            self?.panel.close()
            NSApp.activate()
            NSApp.orderFrontStandardAboutPanel(nil)
        })
        menu.addItem(.separator())
        menu.addItem(BlockItem(L("退出 xPaste"), symbol: "power", key: "q") { NSApp.terminate(nil) })
        return menu
    }

    private func togglePause() {
        Prefs.paused.toggle()
        updateIcon()
        NotificationCenter.default.post(name: .storeChanged, object: nil)
    }

    @objc private func showSettings() {
        panel.close()
        if settings == nil {
            settings = SettingsController()
            settings?.onClose = { [weak self] in
                self?.settings = nil
                Images.shared.purge()
                DispatchQueue.main.async { Memory.relieve() }
            }
        }
        settings?.show()
    }

    /// 菜单栏 App 没有可见主菜单，但搜索框的 ⌘A/⌘C/⌘V/⌘Z 依赖它来分发。
    private func buildMainMenu() {
        let main = NSMenu()
        let app = NSMenu()
        let settings = app.addItem(withTitle: L("设置…"), action: #selector(showSettings), keyEquivalent: ",")
        settings.target = self
        app.addItem(withTitle: L("退出 xPaste"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let edit = NSMenu(title: L("编辑"))
        edit.addItem(withTitle: L("撤销"), action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: L("重做"), action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(withTitle: L("剪切"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: L("拷贝"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: L("粘贴"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: L("全选"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let window = NSMenu(title: L("窗口"))
        window.addItem(withTitle: L("关闭"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        for submenu in [app, edit, window] {
            let item = NSMenuItem()
            item.submenu = submenu
            main.addItem(item)
        }
        NSApp.mainMenu = main
    }
}
