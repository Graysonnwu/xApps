import AppKit
import ServiceManagement
import UniformTypeIdentifiers

/// 设置窗口。改动即时生效，关闭即释放。
final class SettingsController: NSObject, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private var window: NSWindow?
    private let ignored = NSTableView()
    private let login = NSButton(checkboxWithTitle: L("登录时自动启动"), target: nil, action: nil)
    private let access = NSTextField(wrappingLabelWithString: "")
    var onClose: () -> Void = {}
    private var previousApp: NSRunningApplication?

    private static let limits = [100, 200, 500, 1000, 2000, 5000]
    private static let days = [(0, L("一直保留")), (1, L("1 天")), (7, L("7 天")), (30, L("30 天")), (90, L("90 天"))]

    func show() {
        if window == nil { build() }
        refresh()
        if let front = NSWorkspace.shared.frontmostApplication, front != .current { previousApp = front }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    private func build() {
        let limit = popup(Self.limits.map { L("\($0) 条") }, selected: Self.limits.firstIndex(of: Prefs.historyLimit) ?? 2, #selector(limitChanged))
        let keep = popup(Self.days.map(\.1), selected: Self.days.firstIndex { $0.0 == Prefs.keepDays } ?? 0, #selector(keepChanged))
        let click = popup([L("复制到剪贴板"), L("直接粘贴到当前 App")], selected: Prefs.clickPastes ? 1 : 0, #selector(clickChanged))
        let place = popup([L("鼠标旁边"), L("菜单栏图标下方")], selected: Prefs.openAtCursor ? 0 : 1, #selector(placeChanged))
        let preview = check(L("停留时自动预览"), Prefs.autoPreview, #selector(previewChanged))
        login.target = self
        login.action = #selector(loginChanged)
        let types = NSStackView(views: [check(L("文本"), Prefs.recordText, #selector(textChanged)), check(L("图片"), Prefs.recordImages, #selector(imagesChanged)), check(L("文件"), Prefs.recordFiles, #selector(filesChanged))])
        types.spacing = 14
        access.font = .systemFont(ofSize: 11)
        access.textColor = .secondaryLabelColor
        access.isSelectable = false
        access.preferredMaxLayoutWidth = 290
        access.widthAnchor.constraint(equalToConstant: 290).isActive = true

        let column = NSTableColumn(identifier: .init("app"))
        ignored.addTableColumn(column)
        ignored.headerView = nil
        ignored.rowHeight = 26
        ignored.style = .inset
        ignored.dataSource = self
        ignored.delegate = self
        let scroll = NSScrollView()
        scroll.documentView = ignored
        scroll.hasVerticalScroller = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = false
        ignored.backgroundColor = .clear
        let card = NSBox()          // 半透明窗口上不能让滚动视图自己画底色，会变成纯黑
        card.boxType = .custom
        card.borderWidth = 0
        card.cornerRadius = 10
        card.fillColor = NSColor.labelColor.withAlphaComponent(0.05)
        card.contentViewMargins = .zero
        card.contentView = scroll
        card.translatesAutoresizingMaskIntoConstraints = false
        card.widthAnchor.constraint(equalToConstant: 290).isActive = true
        card.heightAnchor.constraint(equalToConstant: 96).isActive = true
        let buttons = NSStackView(views: [button(L("添加…"), #selector(addIgnored)), button(L("移除"), #selector(removeIgnored))])

        let grid = NSGridView(views: [
            [caption(L("通用")), login],
            [caption(L("快捷键")), HotKeyRecorder()],
            [caption(L("快捷键弹出位置")), place],
            [caption(L("点击条目")), click],
            [NSGridCell.emptyContentView, access],
            [caption(L("预览")), preview],
            [caption(L("记录类型")), types],
            [caption(L("历史上限")), limit],
            [caption(L("保留时间")), keep],
            [caption(L("不记录这些 App")), card],
            [NSGridCell.emptyContentView, buttons],
        ])
        grid.rowSpacing = 12
        grid.columnSpacing = 14
        grid.column(at: 0).xPlacement = .trailing
        grid.rowAlignment = .firstBaseline
        grid.row(at: 9).rowAlignment = .none
        grid.row(at: 9).yPlacement = .top
        grid.translatesAutoresizingMaskIntoConstraints = false

        let content = NSVisualEffectView()          // 和其他几个 x 小工具一样的半透明窗口底
        content.material = .underWindowBackground
        content.blendingMode = .behindWindow
        content.state = .active
        content.addSubview(grid)
        NSLayoutConstraint.activate([
            grid.topAnchor.constraint(equalTo: content.topAnchor, constant: 46), grid.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -24),
            grid.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 28), grid.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -28),
        ])
        let w = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: true)
        w.title = L("xPaste 设置")
        w.titlebarAppearsTransparent = true
        w.isMovableByWindowBackground = true
        w.isReleasedWhenClosed = false
        w.contentView = content
        w.setContentSize(content.fittingSize)
        w.center()
        w.delegate = self
        window = w
    }

    func windowDidBecomeKey(_ notification: Notification) { refresh() }
    func windowWillClose(_ notification: Notification) {
        window?.delegate = nil
        window = nil
        HotKey.shared.register()      // 录制中途关窗口时恢复快捷键
        previousApp?.activate()       // 把焦点还给原来的 App
        onClose()
    }

    private func refresh() {
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        access.stringValue = Writer.canPaste ? L("按住 ⌥ 点击可执行另一种操作，按住 ⇧ 复制为纯文本。") : L("直接粘贴需要在“\(Permission.name)”里允许 xPaste，首次使用时会打开那一页。")
    }

    // MARK: 控件

    private func caption(_ s: String) -> NSTextField { Theme.label(s, color: .secondaryLabelColor) }
    private func button(_ t: String, _ a: Selector) -> NSButton { NSButton(title: t, target: self, action: a) }
    private func check(_ t: String, _ on: Bool, _ a: Selector) -> NSButton {
        let b = NSButton(checkboxWithTitle: t, target: self, action: a)
        b.state = on ? .on : .off
        return b
    }
    private func popup(_ titles: [String], selected: Int, _ a: Selector) -> NSPopUpButton {
        let p = NSPopUpButton()
        p.addItems(withTitles: titles)
        p.selectItem(at: selected)
        p.target = self
        p.action = a
        return p
    }

    // MARK: 动作

    @objc private func limitChanged(_ s: NSPopUpButton) { Prefs.historyLimit = Self.limits[s.indexOfSelectedItem]; Store.shared.trim() }
    @objc private func keepChanged(_ s: NSPopUpButton) { Prefs.keepDays = Self.days[s.indexOfSelectedItem].0; Store.shared.trim() }
    @objc private func placeChanged(_ s: NSPopUpButton) { Prefs.openAtCursor = s.indexOfSelectedItem == 0 }
    @objc private func previewChanged(_ s: NSButton) { Prefs.autoPreview = s.state == .on }
    @objc private func textChanged(_ s: NSButton) { Prefs.recordText = s.state == .on }
    @objc private func imagesChanged(_ s: NSButton) { Prefs.recordImages = s.state == .on }
    @objc private func filesChanged(_ s: NSButton) { Prefs.recordFiles = s.state == .on }
    @objc private func clickChanged(_ s: NSPopUpButton) {
        Prefs.clickPastes = s.indexOfSelectedItem == 1
        if Prefs.clickPastes, !Writer.canPaste { Writer.requestPastePermission() }
        refresh()
    }

    @objc private func loginChanged(_ s: NSButton) {
        do { try s.state == .on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister() } catch {
            let alert = NSAlert(error: error)
            alert.informativeText = L("请先把“xPaste”放进“应用程序”文件夹再试。")
            alert.runModal()
        }
        refresh()
    }

    @objc private func addIgnored() {
        let open = NSOpenPanel()
        open.directoryURL = URL(fileURLWithPath: "/Applications")
        open.allowedContentTypes = [.applicationBundle]
        open.allowsMultipleSelection = true
        guard open.runModal() == .OK else { return }
        let ids = open.urls.compactMap { Bundle(url: $0)?.bundleIdentifier }
        Prefs.ignoredApps += ids.filter { !Prefs.ignoredApps.contains($0) }
        ignored.reloadData()
    }
    @objc private func removeIgnored() {
        guard ignored.selectedRow >= 0 else { return }
        Prefs.ignoredApps.remove(at: ignored.selectedRow)
        ignored.reloadData()
    }

    func numberOfRows(in tableView: NSTableView) -> Int { Prefs.ignoredApps.count }
    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        let id = Prefs.ignoredApps[row]
        let name = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).map(Monitor.appName) ?? id
        let icon = NSImageView(image: Images.shared.appIcon(id))
        icon.widthAnchor.constraint(equalToConstant: 18).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 18).isActive = true
        return NSStackView(views: [icon, Theme.label(name)])
    }
}
