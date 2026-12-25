import AppKit

final class HistoryPanel: NSPanel {
    var shortcut: ((NSEvent) -> Bool)?
    override var canBecomeKey: Bool { true }
    override func performKeyEquivalent(with event: NSEvent) -> Bool { shortcut?(event) == true || super.performKeyEquivalent(with: event) }
}

/// 负责面板的出现与消失。面板不复用：关闭即释放，空闲时不留任何视图和缩略图。
final class PanelController: NSObject, NSWindowDelegate, HistoryViewDelegate {
    enum Anchor { case statusItem(NSRect), cursor }

    var onClose: () -> Void = {}
    var onCopied: () -> Void = {}
    var makeMenu: () -> NSMenu = { NSMenu() }

    private var panel: HistoryPanel?
    private var history: HistoryView?
    private var preview: PreviewPanel?
    private var pendingPreview: DispatchWorkItem?
    private var outsideClicks: Any?
    private var busy = false          // 弹出菜单期间不自动关闭
    private var current: Clip?

    var isOpen: Bool { panel != nil }
    private var dismissedAt = Date.distantPast
    var justDismissedByClick: Bool { Date().timeIntervalSince(dismissedAt) < 0.25 }

    func show(_ anchor: Anchor) {
        guard panel == nil, !NSScreen.screens.isEmpty else { return }
        Writer.cancelPaste()
        let view = HistoryView()
        view.delegate = self
        current = view.selected
        let size = NSSize(width: Theme.panelWidth, height: view.fittingPanelHeight)
        let p = HistoryPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        p.level = .statusBar       // 低于输入法候选窗
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.isReleasedWhenClosed = false
        p.animationBehavior = .none
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        p.contentView = Theme.glass(view, radius: Theme.panelRadius)
        p.setFrame(frame(size, anchor), display: false)
        p.delegate = self
        p.shortcut = { [weak view] in view?.handleShortcut($0) ?? false }
        panel = p
        history = view

        p.alphaValue = 0
        view.scrollToTop()
        p.makeKeyAndOrderFront(nil)
        p.makeFirstResponder(view.search)
        NSAnimationContext.runAnimationGroup { $0.duration = 0.12; p.animator().alphaValue = 1 }
        outsideClicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            if self?.busy == false { self?.dismiss() }
        }
    }

    func close(animated: Bool = true) {
        guard let p = panel else { return }
        // 立刻断开交互：淡出期间的第二次点击或回车不能再触发一遍
        p.delegate = nil
        p.shortcut = nil
        p.ignoresMouseEvents = true
        history?.delegate = nil
        panel = nil
        history = nil
        current = nil
        pendingPreview?.cancel()
        outsideClicks.map(NSEvent.removeMonitor)
        outsideClicks = nil
        let side = preview
        preview = nil
        let finish = { [weak self] in
            for w in [p, side].compactMap({ $0 }) { w.orderOut(nil); w.contentView = nil; w.close() }
            guard self?.panel == nil else { return }      // 已经又打开了，缓存正在用
            Images.shared.purge()
            Store.shared.releaseMemory()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { Memory.relieve() }
        }
        if animated {
            NSAnimationContext.runAnimationGroup({
                $0.duration = 0.1
                p.animator().alphaValue = 0
                side?.animator().alphaValue = 0
            }, completionHandler: finish)
        } else { finish() }
        onClose()
    }

    private func frame(_ size: NSSize, _ anchor: Anchor) -> NSRect {
        let mouse = NSEvent.mouseLocation
        let fallback = NSScreen.main ?? NSScreen.screens[0]
        switch anchor {
        case .statusItem(let item):
            // 图标被刘海或溢出菜单藏起来时没有位置，改到鼠标旁边
            guard let screen = NSScreen.screens.first(where: { $0.frame.intersects(item) }) else { return frame(size, .cursor) }
            let v = screen.visibleFrame
            let x = min(max(item.midX - size.width / 2, v.minX + 8), v.maxX - size.width - 8)
            return NSRect(x: x, y: max(v.minY + 8, min(item.minY, v.maxY) - 6 - size.height), width: size.width, height: size.height)
        case .cursor:
            let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? fallback
            let v = screen.visibleFrame.insetBy(dx: 8, dy: 8)
            let x = min(max(mouse.x + 4, v.minX), v.maxX - size.width)
            return NSRect(x: x, y: min(max(mouse.y - 4 - size.height, v.minY), v.maxY - size.height), width: size.width, height: size.height)
        }
    }

    func windowDidResignKey(_ notification: Notification) { if !busy { dismiss() } }

    private func dismiss() { dismissedAt = Date(); close() }

    // MARK: HistoryViewDelegate

    func historyActivate(_ clip: Clip, paste: Bool, plain: Bool) {
        close(animated: !paste)      // 要粘贴时立即让出键盘焦点
        Writer.shared.copy(clip, plain: plain) { [weak self] ok in
            guard ok else { return NSSound.beep() }
            self?.onCopied()
            guard paste else { return }
            guard Writer.canPaste else { return Writer.requestPastePermission() }
            Writer.paste()
        }
    }

    func historySelect(_ clip: Clip?, immediately: Bool) {
        current = clip
        pendingPreview?.cancel()
        guard clip != nil else { preview?.orderOut(nil); return }
        let showing = preview?.isVisible == true
        guard immediately || showing || Prefs.autoPreview else { return }
        let work = DispatchWorkItem { [weak self] in self?.showPreview() }
        pendingPreview = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (immediately ? 0 : showing ? 0.06 : 0.7), execute: work)
    }

    private func showPreview() {
        guard let panel, let current else { return }
        if preview == nil { preview = PreviewPanel() }
        preview?.show(current, beside: panel)
    }

    func historyTogglePreview() { if !historyClosePreview() { historySelect(current, immediately: true) } }

    func historyClosePreview() -> Bool {
        pendingPreview?.cancel()
        guard let preview, preview.isVisible else { return false }
        preview.orderOut(nil)
        self.preview = nil
        return true
    }

    func historyClose() { close() }

    func historyMenu(from view: NSView) {
        busy = true
        makeMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: view.bounds.height + 4), in: view)
        busy = false
        if let panel, !panel.isKeyWindow { dismiss() }    // 点别处取消菜单时，面板也一起收起
    }
}
