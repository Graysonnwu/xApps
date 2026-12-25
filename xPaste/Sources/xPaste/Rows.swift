import AppKit

final class SelectionRow: NSTableRowView {
    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }   // 高亮底色很淡，文字不需要反色
    override func drawSelection(in dirtyRect: NSRect) {
        NSColor.labelColor.withAlphaComponent(0.11).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 8, dy: 1), xRadius: 12, yRadius: 12).fill()
    }
    override var isSelected: Bool {
        didSet { needsDisplay = true; (subviews.first { $0 is ClipCell } as? ClipCell)?.highlighted = isSelected }
    }
}

final class HeaderCell: NSTableCellView {
    private let title = Theme.label(size: 11, weight: .semibold, color: .secondaryLabelColor)
    override init(frame: NSRect) { super.init(frame: frame); addSubview(title) }
    required init?(coder: NSCoder) { fatalError() }
    func configure(_ text: String) { title.stringValue = text }
    override func layout() { super.layout(); title.frame = NSRect(x: 20, y: 3, width: bounds.width - 40, height: 15) }
}

final class IconButton: NSButton {
    convenience init(_ symbol: String, size: CGFloat = 12, tip: String, target: AnyObject?, action: Selector) {
        self.init(frame: .zero)
        image = Theme.symbol(symbol, size: size, weight: .medium, label: tip)
        isBordered = false
        imagePosition = .imageOnly
        contentTintColor = .secondaryLabelColor
        toolTip = tip
        refusesFirstResponder = true
        setButtonType(.momentaryChange)
        self.target = target
        self.action = action
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways], owner: self))
    }
    var baseTint = NSColor.secondaryLabelColor { didSet { contentTintColor = baseTint } }
    override func mouseEntered(with event: NSEvent) { if baseTint == .secondaryLabelColor { contentTintColor = .labelColor } }
    override func mouseExited(with event: NSEvent) { contentTintColor = baseTint }
}

/// 一行历史。所有类型共用一个可复用的 cell，手工布局。
final class ClipCell: NSTableCellView {
    private let icon = NSImageView()
    private let swatch = CALayer()
    private let thumb = CALayer()
    private let title = Theme.label()
    private let subtitle = Theme.label(size: 11, color: .secondaryLabelColor)
    private let shortcut = Theme.label(size: 11, color: .secondaryLabelColor)
    private let pinMark = NSImageView(image: Theme.symbol("pin.fill", size: 9))
    private lazy var pinButton = IconButton("pin", tip: L("固定 ⌘P"), target: self, action: #selector(togglePin))
    private lazy var deleteButton = IconButton("trash", tip: L("删除 ⌘⌫"), target: self, action: #selector(remove))
    private var clip: Clip?

    var highlighted = false { didSet { if highlighted != oldValue { updateTrailing() } } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        for l in [swatch, thumb] {
            l.cornerCurve = .continuous
            l.borderWidth = 0.5
            l.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull(), "hidden": NSNull(), "backgroundColor": NSNull()]
            layer?.addSublayer(l)
        }
        swatch.cornerRadius = 8
        thumb.cornerRadius = 8
        thumb.masksToBounds = true
        thumb.contentsGravity = .resizeAspect
        icon.imageScaling = .scaleProportionallyUpOrDown
        shortcut.alignment = .right
        pinMark.contentTintColor = .systemOrange
        for v in [icon, title, subtitle, shortcut, pinMark, pinButton, deleteButton] { addSubview(v) }
    }
    required init?(coder: NSCoder) { fatalError() }

    static func thumbSize(_ meta: Meta) -> CGSize {
        let w = CGFloat(meta.width ?? 200) / 2, h = CGFloat(meta.height ?? 120) / 2
        let scale = min(Theme.thumbMax.width / w, Theme.thumbMax.height / h, 1)
        return CGSize(width: max(24, (w * scale).rounded()), height: max(24, (h * scale).rounded()))
    }

    private static func codeLines(_ clip: Clip) -> Int { min(3, clip.title.reduce(into: 1) { if $1 == "\n" { $0 += 1 } }) }

    static func height(_ clip: Clip) -> CGFloat {
        switch clip.kind {
        case .image: thumbSize(clip.meta).height + 36
        case .code: CGFloat(codeLines(clip)) * 15 + 33
        default: 48
        }
    }

    func configure(_ clip: Clip, number: Int?) {
        self.clip = clip
        shortcut.stringValue = number.map { "⌘\($0)" } ?? ""

        var hiddenThumb = true, hiddenSwatch = true
        icon.isHidden = false
        switch clip.kind {
        case .file:
            icon.image = Images.shared.fileIcon(clip.meta.paths?.first ?? "", isDirectory: clip.meta.isDirectory ?? false)
        case .color:
            icon.isHidden = true
            hiddenSwatch = false
            swatch.backgroundColor = clip.meta.color.flatMap(Classifier.color)?.cgColor
        default:
            icon.image = Images.shared.appIcon(clip.appBundle)
        }
        if clip.kind == .image {
            hiddenThumb = false
            thumb.contents = nil
            Images.shared.thumb(clip.id) { [weak self] image in
                if self?.clip?.id == clip.id { self?.thumb.contents = image }
            }
        } else { thumb.contents = nil }
        thumb.isHidden = hiddenThumb
        swatch.isHidden = hiddenSwatch

        title.isHidden = clip.kind == .image
        if clip.kind == .code {
            title.maximumNumberOfLines = 3
            title.attributedStringValue = Highlighter.attributed(clip.title)
        } else {
            title.maximumNumberOfLines = 1
            title.font = .systemFont(ofSize: 13)
            title.textColor = .labelColor
            title.stringValue = clip.title
        }
        subtitle.stringValue = [clip.appName, Format.when(clip.lastUsed), Format.detail(clip)].compactMap { $0 }.joined(separator: " · ")
        pinButton.image = Theme.symbol(clip.pinned ? "pin.slash" : "pin", size: 12, weight: .medium)
        setAccessibilityLabel(L("\(clip.kind.label)：\(clip.title)"))
        updateTrailing()
        updateLayerColors()
        needsLayout = true
    }

    private func updateTrailing() {
        pinButton.isHidden = !highlighted
        deleteButton.isHidden = !highlighted
        shortcut.isHidden = highlighted
        pinMark.isHidden = highlighted || !(clip?.pinned ?? false)
    }

    private func updateLayerColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let line = NSColor.labelColor.withAlphaComponent(0.18).cgColor
            swatch.borderColor = line
            thumb.borderColor = line
        }
    }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); updateLayerColors() }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        guard let clip else { return }
        let w = bounds.width, left: CGFloat = 56, right = w - 20
        icon.frame = NSRect(x: 18, y: clip.kind == .image || clip.kind == .code ? 9 : (bounds.height - 28) / 2, width: 28, height: 28)
        swatch.frame = icon.frame.insetBy(dx: 1, dy: 1)
        let textWidth = right - left - 52
        switch clip.kind {
        case .image:
            let size = Self.thumbSize(clip.meta)
            thumb.frame = NSRect(x: left, y: 9, width: size.width, height: size.height)
            thumb.contentsScale = window?.backingScaleFactor ?? 2
            subtitle.frame = NSRect(x: left - 2, y: 9 + size.height + 5, width: textWidth, height: 15)
        case .code:
            let h = CGFloat(Self.codeLines(clip)) * 15
            title.frame = NSRect(x: left - 2, y: 7, width: textWidth, height: h + 1)
            subtitle.frame = NSRect(x: left - 2, y: 7 + h + 4, width: textWidth, height: 15)
        default:
            title.frame = NSRect(x: left - 2, y: 7, width: textWidth, height: 18)
            subtitle.frame = NSRect(x: left - 2, y: 26, width: textWidth, height: 15)
        }
        let mid = min(bounds.height, 48) / 2
        shortcut.frame = NSRect(x: right - 34, y: mid - 8, width: 34, height: 16)
        pinMark.frame = NSRect(x: right - 46, y: mid - 7, width: 14, height: 14)
        deleteButton.frame = NSRect(x: right - 20, y: mid - 11, width: 22, height: 22)
        pinButton.frame = NSRect(x: right - 46, y: mid - 11, width: 22, height: 22)
    }

    @objc private func togglePin() { if let clip { Store.shared.setPinned(clip.id, !clip.pinned) } }
    @objc private func remove() { if let clip { Store.shared.delete(clip.id) } }
}
