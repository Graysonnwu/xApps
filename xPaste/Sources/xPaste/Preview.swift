import AppKit
import QuickLookThumbnailing
import UniformTypeIdentifiers

/// 列表旁边的第二块玻璃：全文、大图或文件清单。不抢键盘焦点。
final class PreviewPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    private(set) var clipID: Int64 = 0
    private let content = NSView()
    private var thumbnailRequest: QLThumbnailGenerator.Request? {
        didSet { oldValue.map(QLThumbnailGenerator.shared.cancel) }
    }

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: Theme.previewWidth, height: 200), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        level = .statusBar
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        contentView = Theme.glass(content, radius: Theme.panelRadius)
    }

    func show(_ clip: Clip, beside main: NSWindow) {
        guard clip.id != clipID || !isVisible else { return }
        clipID = clip.id
        content.subviews.forEach { $0.removeFromSuperview() }
        thumbnailRequest = nil

        let width = Theme.previewWidth, footer: CGFloat = 58, margin: CGFloat = 16
        let maxBody = Theme.previewMaxHeight - footer - margin
        let (body, bodyHeight) = makeBody(clip, width: width - margin * 2, maxHeight: maxBody)
        let height = bodyHeight + footer + margin

        body.frame = NSRect(x: margin, y: footer, width: width - margin * 2, height: bodyHeight)
        content.addSubview(body)

        let line1 = Theme.label([clip.kind.label + (clip.meta.rich == true && clip.kind == .text ? L("（富文本）") : ""), Format.detail(clip).flatMap { clip.kind == .text || (clip.kind == .file && clip.meta.fileCount == 1) ? nil : $0 },
                                 clip.kind == .text ? L("\((clip.meta.chars ?? 0).formatted()) 字") : nil, clip.kind == .image || clip.kind == .file ? nil : Format.bytes(clip.bytes)].compactMap { $0 }.joined(separator: " · "),
                                size: 12, weight: .medium)
        let line2 = Theme.label([clip.appName.map { L("来自 \($0)") }, L("首次复制 \(Format.when(clip.created))"), clip.copies > 1 ? L("共 \(clip.copies) 次") : nil].compactMap { $0 }.joined(separator: " · "),
                                size: 11, color: .secondaryLabelColor)
        line1.frame = NSRect(x: margin, y: 30, width: width - margin * 2, height: 16)
        line2.frame = NSRect(x: margin, y: 13, width: width - margin * 2, height: 15)
        content.addSubview(line1)
        content.addSubview(line2)

        let screen = (main.screen ?? NSScreen.main)?.visibleFrame ?? .zero
        var x = main.frame.minX - width - 10
        if x < screen.minX + 8 { x = main.frame.maxX + 10 }
        if x + width > screen.maxX - 8 { x = max(screen.minX + 8, main.frame.minX - width - 10) }
        setFrame(NSRect(x: x, y: max(screen.minY + 8, main.frame.maxY - height), width: width, height: height), display: true)
        invalidateShadow()
        if !isVisible {
            alphaValue = 0
            orderFront(nil)
            NSAnimationContext.runAnimationGroup { $0.duration = 0.12; animator().alphaValue = 1 }
        }
    }

    private func makeBody(_ clip: Clip, width: CGFloat, maxHeight: CGFloat) -> (NSView, CGFloat) {
        switch clip.kind {
        case .image:
            let view = NSView()
            view.wantsLayer = true
            view.layer?.cornerRadius = 12
            view.layer?.cornerCurve = .continuous
            view.layer?.masksToBounds = true
            view.layer?.contentsGravity = .resizeAspect
            let w = CGFloat(clip.meta.width ?? 400), h = CGFloat(clip.meta.height ?? 300)
            let height = min(maxHeight, max(60, min(width / w, 1) * h))
            let id = clip.id, url = Store.shared.previewURL(id)
            DispatchQueue.global(qos: .userInitiated).async { [weak self, weak view] in
                let image = autoreleasepool { Imaging.source(url).flatMap { Imaging.thumbnail($0, box: CGSize(width: width * 2, height: height * 2)) } }
                DispatchQueue.main.async { if self?.clipID == id { view?.layer?.contents = image } }
            }
            return (view, height)
        case .file:
            let paths = clip.meta.paths ?? []
            // 断开的网络盘会让任何文件访问卡住几十秒，只显示名字
            let remote = paths.contains(where: Self.isOnNetworkVolume)
            let list = NSView()
            // 单个图片、视频或 PDF：上方放一张快速查看缩略图
            var pictureHeight: CGFloat = 0
            if paths.count == 1, !remote, let type = UTType(filenameExtension: (paths[0] as NSString).pathExtension),
               [.image, .movie, .pdf].contains(where: type.conforms(to:)), FileManager.default.fileExists(atPath: paths[0]) {
                pictureHeight = 250
                let picture = NSView(frame: NSRect(x: 0, y: 48, width: width, height: pictureHeight - 8))
                picture.wantsLayer = true
                picture.layer?.contentsGravity = .resizeAspect
                list.addSubview(picture)
                let request = QLThumbnailGenerator.Request(fileAt: URL(fileURLWithPath: paths[0]), size: picture.frame.size, scale: 2, representationTypes: .thumbnail)
                thumbnailRequest = request
                QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { [weak picture] result, _ in
                    guard let image = result?.cgImage else { return }
                    DispatchQueue.main.async { picture?.layer?.contents = image }
                }
            }
            let rowHeight: CGFloat = 40, shown = min(paths.count, Int(maxHeight / rowHeight))
            for (i, path) in paths.prefix(shown).enumerated() {
                let y = CGFloat(shown - 1 - i) * rowHeight
                let icon = NSImageView(image: Images.shared.fileIcon(path, isDirectory: (clip.meta.isDirectory ?? false) && i == 0))
                icon.frame = NSRect(x: 0, y: y + 5, width: 30, height: 30)
                let exists = remote || FileManager.default.fileExists(atPath: path)
                let name = Theme.label((path as NSString).lastPathComponent, weight: .medium, color: exists ? .labelColor : .tertiaryLabelColor)
                name.lineBreakMode = .byTruncatingMiddle
                name.frame = NSRect(x: 38, y: y + 19, width: width - 38, height: 17)
                let folder = Theme.label(exists ? ((path as NSString).deletingLastPathComponent as NSString).abbreviatingWithTildeInPath : L("文件已移动或删除"), size: 11, color: .secondaryLabelColor)
                folder.lineBreakMode = .byTruncatingMiddle
                folder.frame = NSRect(x: 38, y: y + 4, width: width - 38, height: 15)
                [icon, name, folder].forEach(list.addSubview)
            }
            return (list, max(rowHeight, CGFloat(shown) * rowHeight) + pictureHeight)
        case .color:
            let view = NSView()
            view.wantsLayer = true
            view.layer?.cornerRadius = 12
            view.layer?.backgroundColor = clip.meta.color.flatMap(Classifier.color)?.cgColor
            return (view, 120)
        case .text, .code, .link:
            return textBody(clip, Store.shared.reps(of: clip.id), width: width, maxHeight: maxHeight)
        }
    }

    /// 查内核里已有的挂载表，不访问磁盘，因此不会阻塞。
    private static func isOnNetworkVolume(_ path: String) -> Bool {
        var mounts: UnsafeMutablePointer<statfs>?
        let count = Int(getmntinfo(&mounts, MNT_NOWAIT))
        guard let mounts else { return false }
        return (0..<count).contains { i in
            guard mounts[i].f_flags & UInt32(MNT_LOCAL) == 0 else { return false }
            let root = withUnsafeBytes(of: mounts[i].f_mntonname) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            return path == root || path.hasPrefix(root + "/")
        }
    }

    private func textBody(_ clip: Clip, _ reps: [Rep], width: CGFloat, maxHeight: CGFloat) -> (NSView, CGFloat) {
        let limit = 20_000
        // 只解码开头一段：正文是文件映射，几十 MB 的文本也不会整个读进内存
        let head = reps.first { $0.uti == UTI.string }.map { String(decoding: $0.data.prefix(limit * 4), as: UTF8.self) }
        let plain = head ?? Writer.plainText(clip, reps) ?? clip.title
        var text: NSAttributedString
        var paper = false
        if clip.kind == .code {
            text = Highlighter.attributed(String(plain.prefix(limit)))
        } else if let rich = reps.first(where: { $0.uti == UTI.rtf })?.data, rich.count < 1 << 20,
                  rich.range(of: Data("\\pict".utf8)) == nil, rich.range(of: Data("\\object".utf8)) == nil,      // 内嵌图片会在主进程解码
                  let styled = NSAttributedString(rtf: rich, documentAttributes: nil), styled.length <= limit {
            // 富文本保留原样式，衬一张白纸保证原有颜色可读；去掉链接，预览里不该能点开陌生地址
            let safe = NSMutableAttributedString(attributedString: styled)
            safe.removeAttribute(.link, range: NSRange(location: 0, length: safe.length))
            text = safe
            paper = true
        } else {
            text = NSAttributedString(string: String(plain.prefix(limit)), attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.labelColor])
        }
        if (clip.meta.chars ?? 0) > limit {
            let more = NSMutableAttributedString(attributedString: text)
            more.append(NSAttributedString(string: L("\n\n…… 预览只显示前 \(limit.formatted()) 字，复制时是完整内容"), attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor]))
            text = more
        }
        let scroll = NSTextView.scrollableTextView()
        let view = scroll.documentView as! NSTextView
        view.isEditable = false
        view.drawsBackground = paper
        view.textContainerInset = paper ? NSSize(width: 10, height: 10) : NSSize(width: 0, height: 2)
        view.textContainer?.lineFragmentPadding = 0
        view.textStorage?.setAttributedString(text)
        if clip.kind == .code {
            let style = NSMutableParagraphStyle()
            style.lineBreakMode = .byCharWrapping
            view.textStorage?.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: text.length))
        }
        scroll.drawsBackground = false
        scroll.scrollerStyle = .overlay
        scroll.borderType = .noBorder
        if paper {
            scroll.appearance = NSAppearance(named: .aqua)
            view.backgroundColor = .white
            scroll.wantsLayer = true
            scroll.layer?.cornerRadius = 10
            scroll.layer?.masksToBounds = true
        }
        let inset = view.textContainerInset
        let needed = text.boundingRect(with: NSSize(width: width - inset.width * 2, height: 4000), options: [.usesLineFragmentOrigin, .usesFontLeading]).height
        return (scroll, min(maxHeight, max(34, ceil(needed) + inset.height * 2 + 6)))
    }
}
