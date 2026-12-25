import AppKit
import Carbon

protocol HistoryViewDelegate: AnyObject {
    func historyActivate(_ clip: Clip, paste: Bool, plain: Bool)
    func historySelect(_ clip: Clip?, immediately: Bool)
    func historyTogglePreview()
    func historyClosePreview() -> Bool
    func historyClose()
    func historyMenu(from view: NSView)
}

/// 面板主体：搜索、分类、列表、底栏。面板打开时创建，关闭时整体释放。
final class HistoryView: NSView, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate, NSMenuDelegate {
    private enum Row { case header(String), clip(Clip, Int?) }

    weak var delegate: HistoryViewDelegate?
    let search = NSTextField()
    private let table = NSTableView()
    private let scroll = NSScrollView()
    private let fade = CAGradientLayer()
    private var chips: [FilterChip] = []
    private let count = Theme.label(size: 11, color: .secondaryLabelColor)
    private let empty = Theme.label(size: 13, color: .secondaryLabelColor)
    private var all: [Clip] = []
    private var rows: [Row] = []
    private var filter = Filter.all
    private var generation = 0
    private var observer: NSObjectProtocol?
    private var clearArmed: DispatchWorkItem?

    private static let headerHeight: CGFloat = 92, footerHeight: CGFloat = 38

    override var isFlipped: Bool { true }

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: Theme.panelWidth, height: Theme.panelMaxHeight))
        build()
        all = Store.shared.list()
        rebuild(keeping: nil)
        observer = NotificationCenter.default.addObserver(forName: .storeChanged, object: nil, queue: .main) { [weak self] _ in self?.reload() }
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { observer.map(NotificationCenter.default.removeObserver) }

    /// 刚好容纳内容的高度。
    var fittingPanelHeight: CGFloat {
        let content = rows.indices.reduce(0) { $0 + height($1) }
        return min(Theme.panelMaxHeight, max(300, Self.headerHeight + content + Self.footerHeight + 8))
    }

    private func build() {
        let field = FieldBackground()
        field.frame = NSRect(x: 12, y: 12, width: bounds.width - 24, height: 34)
        let glass = NSImageView(image: Theme.symbol("magnifyingglass", size: 13, weight: .medium))
        glass.contentTintColor = .secondaryLabelColor
        glass.frame = NSRect(x: 10, y: 8, width: 18, height: 18)
        search.frame = NSRect(x: 33, y: 7, width: field.bounds.width - 44, height: 20)
        search.isBordered = false
        search.drawsBackground = false
        search.focusRingType = .none
        search.font = .systemFont(ofSize: 14)
        search.placeholderString = L("搜索剪贴板")
        search.cell?.usesSingleLineMode = true
        search.cell?.isScrollable = true
        search.delegate = self
        field.addSubview(glass)
        field.addSubview(search)
        addSubview(field)

        var x: CGFloat = 12
        for f in Filter.allCases {
            let chip = FilterChip(f, target: self, action: #selector(chipClicked(_:)))
            let w = (bounds.width - 24 - 5 * 6) / 6
            chip.frame = NSRect(x: x, y: 55, width: w, height: 26)
            x += w + 6
            chip.state = f == filter ? .on : .off
            chips.append(chip)
            addSubview(chip)
        }

        let column = NSTableColumn(identifier: .init("c"))
        column.width = bounds.width
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .plain
        table.backgroundColor = .clear
        table.intercellSpacing = .zero
        table.selectionHighlightStyle = .regular
        table.refusesFirstResponder = true
        table.allowsEmptySelection = true
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(rowClicked)
        let menu = NSMenu()
        menu.delegate = self
        table.menu = menu
        table.addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self))
        table.setAccessibilityLabel(L("剪贴板历史"))

        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets = NSEdgeInsets(top: 2, left: 0, bottom: 8, right: 0)
        scroll.wantsLayer = true
        fade.colors = [NSColor.clear, .black, .black, .clear].map(\.cgColor)
        scroll.layer?.mask = fade
        addSubview(scroll)

        empty.alignment = .center
        empty.maximumNumberOfLines = 2
        addSubview(empty)
        addSubview(count)

        let clear = IconButton("trash", size: 13, tip: L("清除历史…"), target: self, action: #selector(clearClicked(_:)))
        let more = IconButton("ellipsis.circle", size: 14, tip: L("更多"), target: self, action: #selector(moreClicked(_:)))
        clear.identifier = .init("clear")
        more.identifier = .init("more")
        addSubview(clear)
        addSubview(more)
    }

    override func layout() {
        super.layout()
        let h = bounds.height, w = bounds.width
        scroll.frame = NSRect(x: 0, y: Self.headerHeight - 4, width: w, height: h - Self.headerHeight - Self.footerHeight + 4)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fade.frame = scroll.bounds
        let edge = 8 / max(scroll.bounds.height, 1)
        fade.locations = [0, NSNumber(value: edge), NSNumber(value: 1 - edge * 1.6), 1]
        CATransaction.commit()
        empty.frame = NSRect(x: 30, y: Self.headerHeight + (scroll.bounds.height - 40) / 2, width: w - 60, height: 40)
        count.frame = NSRect(x: 20, y: h - 28, width: w - 110, height: 16)
        for v in subviews {
            if v.identifier?.rawValue == "more" { v.frame = NSRect(x: w - 42, y: h - 34, width: 26, height: 26) }
            if v.identifier?.rawValue == "clear" { v.frame = NSRect(x: w - 72, y: h - 34, width: 26, height: 26) }
        }
    }

    /// 面板显示前调用：回到最顶，让第一个分组标题可见。
    func scrollToTop() {
        layoutSubtreeIfNeeded()
        scroll.contentView.scroll(to: NSPoint(x: 0, y: -scroll.contentInsets.top))
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    // MARK: 数据

    var selected: Clip? {
        guard rows.indices.contains(table.selectedRow), case .clip(let clip, _) = rows[table.selectedRow] else { return nil }
        return clip
    }

    private func reload() {
        generation += 1
        let mine = generation, query = search.stringValue
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let clips = Store.shared.list(matching: query)
            DispatchQueue.main.async {
                guard let self, self.generation == mine else { return }
                self.all = clips
                self.rebuild(keeping: self.selected?.id)
            }
        }
    }

    private func rebuild(keeping id: Int64?) {
        let previousRow = table.selectedRow
        let visible = all.filter { filter.matches($0.kind) }
        rows = []
        var section = "", number = 0
        for clip in visible {
            let s = clip.pinned ? L("已固定") : Format.section(clip.lastUsed)
            if s != section { rows.append(.header(s)); section = s }
            number += 1
            rows.append(.clip(clip, number <= 9 ? number : nil))
        }
        table.reloadData()
        empty.isHidden = !visible.isEmpty
        empty.stringValue = !search.stringValue.isEmpty ? L("没有匹配“\(search.stringValue)”的记录") : filter == .all ? L("还没有记录\n复制点什么，就会出现在这里") : L("没有\(filter.label)记录")
        updateCount()

        let row = id.flatMap { id in rows.firstIndex { if case .clip(let c, _) = $0 { c.id == id } else { false } } }
            ?? nearestClip(to: previousRow)
        if let row { select(row, scroll: id == nil, immediately: false) } else { delegate?.historySelect(nil, immediately: true) }
    }

    private func updateCount() {
        guard clearArmed == nil else { return }
        let restricted = [.ask, .alwaysDeny].contains(NSPasteboard.general.accessBehavior)
        let shown = rows.indices.filter(isClip).count
        count.stringValue = restricted ? L("系统限制了剪贴板访问，请在“隐私与安全”里允许 xPaste") : Prefs.paused ? L("已暂停记录") : L("\(shown) 条")
    }

    private func nearestClip(to row: Int) -> Int? {
        let start = max(0, min(row, rows.count - 1))
        return (rows.indices.dropFirst(start).first(where: isClip)) ?? rows.indices.last(where: isClip)
    }
    /// 点击或回车：⌥ 切换“复制 / 直接粘贴”，⇧ 取纯文本。
    private func activate(_ clip: Clip, _ flags: NSEvent.ModifierFlags) {
        delegate?.historyActivate(clip, paste: flags.contains(.option) != Prefs.clickPastes, plain: flags.contains(.shift))
    }

    private func isClip(_ i: Int) -> Bool { if case .clip = rows[i] { true } else { false } }

    private func select(_ row: Int, scroll: Bool, immediately: Bool) {
        table.selectRowIndexes([row], byExtendingSelection: false)
        if scroll {
            // 选中第一条时把分组标题也带出来
            table.scrollRowToVisible(row > 0 && !isClip(row - 1) ? row - 1 : row)
            table.scrollRowToVisible(row)
        }
        delegate?.historySelect(selected, immediately: immediately)
    }

    /// 按条目数移动选中行，跳过分组标题；到头就停。只滚动一次，翻页时才不会滚过头。
    private func move(_ step: Int) {
        let clips = rows.indices.filter(isClip)
        guard let now = clips.firstIndex(of: table.selectedRow) ?? (clips.isEmpty ? nil : 0) else { return }
        let next = min(max(now + step, 0), clips.count - 1)
        if clips[next] != table.selectedRow { select(clips[next], scroll: true, immediately: false) }
    }

    private func setFilter(_ f: Filter) {
        filter = f
        chips.forEach { $0.state = $0.filter == f ? .on : .off }
        rebuild(keeping: nil)
        if let first = rows.indices.first(where: isClip) { select(first, scroll: false, immediately: false) }
        scrollToTop()
    }

    // MARK: 表格

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }
    private func height(_ row: Int) -> CGFloat { if case .clip(let c, _) = rows[row] { ClipCell.height(c) } else { 24 } }
    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat { height(row) }
    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { isClip(row) }
    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { SelectionRow() }

    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        switch rows[row] {
        case .header(let text):
            let cell = dequeue("header") { HeaderCell() }
            cell.configure(text)
            return cell
        case .clip(let clip, let number):
            let cell = dequeue("clip") { ClipCell() }
            cell.highlighted = tableView.selectedRow == row
            cell.configure(clip, number: number)
            return cell
        }
    }
    private func dequeue<T: NSView>(_ name: String, _ make: () -> T) -> T {
        if let v = table.makeView(withIdentifier: .init(name), owner: nil) as? T { return v }
        let v = make()
        v.identifier = .init(name)
        return v
    }

    override func mouseMoved(with event: NSEvent) {
        let row = table.row(at: table.convert(event.locationInWindow, from: nil))
        if row >= 0, isClip(row), row != table.selectedRow { select(row, scroll: false, immediately: false) }
    }

    @objc private func rowClicked() {
        guard rows.indices.contains(table.clickedRow), case .clip(let clip, _) = rows[table.clickedRow] else { return }
        activate(clip, NSApp.currentEvent?.modifierFlags ?? [])
    }

    // MARK: 键盘

    /// 输入法正在组字，按键都应交给输入法。
    private var composing: Bool { (search.currentEditor() as? NSTextView)?.hasMarkedText() == true }

    func controlTextDidChange(_ note: Notification) {
        // 组字过程中不搜索；搜索框为空时按空格 = 快速预览
        if composing { return }
        if search.stringValue == " " { search.stringValue = ""; delegate?.historyTogglePreview(); return }
        reload()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard !textView.hasMarkedText() else { return false }      // 组字中，按键归输入法
        let flags = NSApp.currentEvent?.modifierFlags ?? []
        switch selector {
        case #selector(moveUp(_:)): move(-1)
        case #selector(moveDown(_:)): move(1)
        case #selector(scrollPageUp(_:)), #selector(pageUp(_:)): move(-6)
        case #selector(scrollPageDown(_:)), #selector(pageDown(_:)): move(6)
        case #selector(scrollToBeginningOfDocument(_:)), #selector(moveToBeginningOfDocument(_:)): move(-rows.count)
        case #selector(scrollToEndOfDocument(_:)), #selector(moveToEndOfDocument(_:)): move(rows.count)
        case #selector(insertNewline(_:)), #selector(insertNewlineIgnoringFieldEditor(_:)), #selector(insertLineBreak(_:)):
            if let selected, NSApp.currentEvent?.isARepeat != true { activate(selected, flags) }
        case #selector(insertTab(_:)): setFilter(Filter(rawValue: (filter.rawValue + 1) % Filter.allCases.count)!)
        case #selector(insertBacktab(_:)): setFilter(Filter(rawValue: (filter.rawValue + Filter.allCases.count - 1) % Filter.allCases.count)!)
        case #selector(moveRight(_:)) where textView.selectedRange().location == (textView.string as NSString).length:
            delegate?.historySelect(selected, immediately: true)
        case #selector(moveLeft(_:)) where textView.string.isEmpty: _ = delegate?.historyClosePreview()
        case #selector(cancelOperation(_:)):
            if delegate?.historyClosePreview() == true { return true }
            if search.stringValue.isEmpty { delegate?.historyClose() } else { search.stringValue = ""; reload() }
        default: return false
        }
        return true
    }

    /// 面板级 ⌘ 组合键。返回 true 表示已处理。
    func handleShortcut(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        guard flags.contains(.command), !composing else { return false }
        if flags == .command, event.keyCode == kVK_Delete {
            guard search.stringValue.isEmpty else { return false }   // 有搜索词时按系统习惯清空输入
            // 按住不放时的自动重复不算，否则清空搜索词后会接着连环删除记录
            if let selected, !event.isARepeat { Store.shared.delete(selected.id) }
            return true
        }
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        // 用键位认数字：按着 ⇧ 时字符会变成 !@#
        let digits = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]
        if let n = digits.firstIndex(of: Int(event.keyCode)).map({ $0 + 1 }) {
            if !event.isARepeat { for case .clip(let clip, n) in rows { activate(clip, flags); break } }
            return true
        }
        guard flags == .command else { return false }
        switch key {
        case "p": if let selected { Store.shared.setPinned(selected.id, !selected.pinned) }
        case "y": delegate?.historyTogglePreview()
        case "w": delegate?.historyClose()
        case "c":
            if let editor = search.currentEditor(), editor.selectedRange.length > 0 { return false }
            if let selected { delegate?.historyActivate(selected, paste: false, plain: false) }
        default: return false
        }
        return true
    }

    // MARK: 按钮与菜单

    @objc private func chipClicked(_ sender: FilterChip) { setFilter(sender.filter) }

    /// 第一次点击变红并提示，3 秒内再点一次才清除。不弹对话框，免得抢走当前 App 的焦点。
    @objc private func clearClicked(_ sender: IconButton) {
        if let pending = clearArmed {
            pending.cancel()
            disarmClear(sender)
            Store.shared.clearUnpinned()
            return
        }
        sender.baseTint = .systemRed
        count.stringValue = L("再点一次，清除所有未固定的记录")
        count.textColor = .systemRed
        let work = DispatchWorkItem { [weak self, weak sender] in if let self, let sender { self.disarmClear(sender); self.updateCount() } }
        clearArmed = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: work)
    }
    private func disarmClear(_ button: IconButton) {
        clearArmed = nil
        button.baseTint = .secondaryLabelColor
        count.textColor = .secondaryLabelColor
    }
    @objc private func moreClicked(_ sender: NSView) { delegate?.historyMenu(from: sender) }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard rows.indices.contains(table.clickedRow), case .clip(let clip, _) = rows[table.clickedRow] else { return }
        func add(_ title: String, _ symbol: String, _ body: @escaping () -> Void) {
            let item = BlockItem(title, symbol: symbol, body)
            menu.addItem(item)
        }
        add(L("复制"), "doc.on.doc") { [weak self] in self?.delegate?.historyActivate(clip, paste: false, plain: false) }
        add(L("直接粘贴"), "arrow.down.doc") { [weak self] in self?.delegate?.historyActivate(clip, paste: true, plain: false) }
        if clip.kind != .image { add(L("复制为纯文本"), "textformat") { [weak self] in self?.delegate?.historyActivate(clip, paste: false, plain: true) } }
        menu.addItem(.separator())
        if clip.kind == .link, ["http", "https", "mailto"].contains(where: { clip.title.lowercased().hasPrefix($0 + ":") }) {
            add(L("打开链接"), "safari") { [weak self] in
                // 标题可能被截断，打开时取完整内容
                let full = Writer.plainText(clip, Store.shared.reps(of: clip.id)) ?? clip.title
                self?.delegate?.historyClose()
                if let url = Classifier.link(in: full.trimmingCharacters(in: .whitespacesAndNewlines)) { NSWorkspace.shared.open(url) }
            }
        }
        if clip.kind == .file, let paths = clip.meta.paths {
            add(L("在访达中显示"), "folder") { [weak self] in
                self?.delegate?.historyClose()
                NSWorkspace.shared.activateFileViewerSelecting(paths.map { URL(fileURLWithPath: $0) })
            }
        }
        add(clip.pinned ? L("取消固定") : L("固定"), clip.pinned ? "pin.slash" : "pin") { Store.shared.setPinned(clip.id, !clip.pinned) }
        add(L("删除"), "trash") { Store.shared.delete(clip.id) }
    }
}

final class BlockItem: NSMenuItem {
    private let body: () -> Void
    init(_ title: String, symbol: String? = nil, key: String = "", state: NSControl.StateValue = .off, _ body: @escaping () -> Void) {
        self.body = body
        super.init(title: title, action: #selector(fire), keyEquivalent: key)
        target = self
        self.state = state
        if let symbol { image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func fire() { body() }
}

private final class FieldBackground: NSView {
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.labelColor.withAlphaComponent(0.08).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 13, yRadius: 13).fill()
    }
}

final class FilterChip: NSButton {
    let filter: Filter
    private var hovering = false { didSet { needsDisplay = true } }
    init(_ filter: Filter, target: AnyObject, action: Selector) {
        self.filter = filter
        super.init(frame: .zero)
        title = filter.label
        self.target = target
        self.action = action
        isBordered = false
        refusesFirstResponder = true
        setButtonType(.toggle)
        setAccessibilityRole(.radioButton)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var state: NSControl.StateValue { didSet { needsDisplay = true } }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways], owner: self))
    }
    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func draw(_ dirtyRect: NSRect) {
        let on = state == .on
        if on || hovering {
            (on ? NSColor.controlAccentColor : NSColor.labelColor.withAlphaComponent(0.08)).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2).fill()
        }
        let text = NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: 12, weight: on ? .semibold : .regular),
            .foregroundColor: on ? NSColor.alternateSelectedControlTextColor : NSColor.secondaryLabelColor])
        let size = text.size()
        text.draw(at: NSPoint(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2))
    }
}
