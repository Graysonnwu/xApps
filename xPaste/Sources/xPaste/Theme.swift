import AppKit
import UniformTypeIdentifiers

enum Theme {
    static let panelWidth: CGFloat = 404
    static let panelMaxHeight: CGFloat = 660
    static let panelRadius: CGFloat = 24
    static let previewWidth: CGFloat = 440
    static let previewMaxHeight: CGFloat = 560
    static let thumbMax = CGSize(width: 288, height: 136)
    static let thumbBox = CGSize(width: thumbMax.width * 2, height: thumbMax.height * 2)
    static let previewBox = CGSize(width: (previewWidth - 32) * 2, height: previewMaxHeight * 2)
    static let mono = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)

    /// 玻璃窗口的内容视图。外层按同样圆角裁切，否则系统会按矩形计算窗口阴影，四角露出方形描边。
    static func glass(_ content: NSView, radius: CGFloat) -> NSView {
        let glass = NSGlassEffectView()
        glass.cornerRadius = radius
        glass.style = .regular
        // 一点点底色：背后是花哨窗口时，密集的小字仍然看得清
        glass.tintColor = NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(white: 0.08, alpha: 0.35) : NSColor(white: 1, alpha: 0.45) }
        glass.contentView = content
        let shape = NSView()
        shape.wantsLayer = true
        shape.layer?.cornerRadius = radius
        shape.layer?.cornerCurve = .continuous
        shape.layer?.masksToBounds = true
        glass.frame = shape.bounds
        glass.autoresizingMask = [.width, .height]
        shape.addSubview(glass)
        return shape
    }

    static func symbol(_ name: String, size: CGFloat, weight: NSFont.Weight = .regular, label: String? = nil) -> NSImage {
        let image = NSImage(systemSymbolName: name, accessibilityDescription: label) ?? NSImage()
        return image.withSymbolConfiguration(.init(pointSize: size, weight: weight)) ?? image
    }

    static func label(_ text: String = "", size: CGFloat = 13, weight: NSFont.Weight = .regular, color: NSColor = .labelColor) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.font = .systemFont(ofSize: size, weight: weight)
        field.textColor = color
        field.lineBreakMode = .byTruncatingTail
        return field
    }
}

enum Format {
    private static let day: DateFormatter = { let f = DateFormatter(); f.setLocalizedDateFormatFromTemplate("MMMdHHmm"); return f }()
    private static let time: DateFormatter = { let f = DateFormatter(); f.dateFormat = "HH:mm"; return f }()

    static func when(_ stamp: Double) -> String {
        let date = Date(timeIntervalSince1970: stamp), age = Date().timeIntervalSince(date)
        if age < 60 { return L("刚刚") }
        if age < 3600 { return L("\(Int(age / 60)) 分钟前") }
        if Calendar.current.isDateInToday(date) { return time.string(from: date) }
        if Calendar.current.isDateInYesterday(date) { return L("昨天 \(time.string(from: date))") }
        return day.string(from: date)
    }

    static func section(_ stamp: Double) -> String {
        let date = Date(timeIntervalSince1970: stamp), calendar = Calendar.current
        if calendar.isDateInToday(date) { return L("今天") }
        if calendar.isDateInYesterday(date) { return L("昨天") }
        return Date().timeIntervalSince(date) < 7 * 86400 ? L("最近 7 天") : L("更早")
    }

    static func bytes(_ n: Int) -> String { ByteCountFormatter.string(fromByteCount: Int64(n), countStyle: .file) }

    static func detail(_ clip: Clip) -> String? {
        let m = clip.meta
        switch clip.kind {
        case .image: return [m.width.flatMap { w in m.height.map { "\(w) × \($0)" } }, bytes(clip.bytes)].compactMap { $0 }.joined(separator: " · ")
        case .file:
            if let n = m.fileCount, n > 1 { return L("\(n) 个文件") }
            return m.paths?.first.map { (($0 as NSString).deletingLastPathComponent as NSString).abbreviatingWithTildeInPath }
        case .code: return m.lines.map { L("\($0) 行") }
        case .text:
            let parts = [m.rich == true ? L("富文本") : nil, (m.chars ?? 0) > 60 ? L("\((m.chars ?? 0).formatted()) 字") : nil].compactMap { $0 }
            return parts.isEmpty ? nil : parts.joined(separator: " · ")
        case .link, .color: return nil
        }
    }
}

/// 图标与缩略图缓存。面板关闭时整体清空。
final class Images {
    static let shared = Images()
    private var icons: [String: NSImage] = [:]
    private let thumbs = NSCache<NSNumber, CGImage>()
    private let queue = DispatchQueue(label: "xpaste.thumbs", qos: .userInitiated)
    private init() { thumbs.totalCostLimit = 24 << 20 }

    func appIcon(_ bundle: String?) -> NSImage {
        icon("app:\(bundle ?? "")") {
            if let bundle, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) { return NSWorkspace.shared.icon(forFile: url.path) }
            return NSWorkspace.shared.icon(for: .applicationBundle)
        }
    }

    /// 按类型取图标，不读取文件本身，因此不会触发“访问文稿/下载文件夹”的授权弹窗。
    func fileIcon(_ path: String, isDirectory: Bool) -> NSImage {
        let ext = (path as NSString).pathExtension.lowercased()
        if ext == "app" { return icon("path:\(path)") { NSWorkspace.shared.icon(forFile: path) } }
        return icon(isDirectory && ext.isEmpty ? "dir" : "ext:\(ext)") {
            isDirectory && ext.isEmpty ? NSWorkspace.shared.icon(for: .folder) : NSWorkspace.shared.icon(for: UTType(filenameExtension: ext) ?? .data)
        }
    }

    func thumb(_ id: Int64, done: @escaping (CGImage?) -> Void) {
        if let hit = thumbs.object(forKey: NSNumber(value: id)) { done(hit); return }
        let url = Store.shared.thumbURL(id), mine = epoch
        queue.async {
            let image = autoreleasepool { Imaging.source(url).flatMap { Imaging.thumbnail($0, box: Theme.thumbBox) } }
            DispatchQueue.main.async { [self] in
                guard epoch == mine else { return }   // 面板已关闭，不要再把图放回缓存
                if let image { thumbs.setObject(image, forKey: NSNumber(value: id), cost: image.bytesPerRow * image.height) }
                done(image)
            }
        }
    }

    private var epoch = 0
    func purge() { epoch += 1; icons = [:]; thumbs.removeAllObjects() }

    private func icon(_ key: String, _ make: () -> NSImage) -> NSImage {
        if let hit = icons[key] { return hit }
        // 系统图标带有 1024 px 的多套位图，画成一张小图再缓存
        let points = 30, pixels = points * 2
        let image = NSImage(size: NSSize(width: points, height: points))
        if let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                      isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) {
            rep.size = image.size
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            NSGraphicsContext.current?.imageInterpolation = .high
            autoreleasepool { make().draw(in: NSRect(origin: .zero, size: image.size)) }
            NSGraphicsContext.restoreGraphicsState()
            image.addRepresentation(rep)
        }
        icons[key] = image
        return image
    }
}

/// 轻量语法着色：够辨认就行，不做真正的词法分析。
enum Highlighter {
    private static let patterns: [(String, NSColor)] = [
        (#"\b(import|from|package|using|namespace|public|private|protected|static|export|default|const|let|var|val|func|fn|def|class|struct|enum|interface|protocol|extension|return|if|else|elif|for|while|do|switch|case|break|continue|try|catch|except|finally|throw|throws|async|await|new|in|is|as|guard|where|self|this|super|nil|null|None|true|false|True|False|void|int|float|double|bool|string|SELECT|INSERT|UPDATE|DELETE|FROM|WHERE|JOIN|ORDER|GROUP|BY|LIMIT|INTO|VALUES|CREATE|TABLE|sudo|then|fi|done)\b"#, .systemPink),
        (#"(?<![\w#])\d+(\.\d+)?\b"#, .systemBlue),
        (#""(\\.|[^"\\\n])*"|'(\\.|[^'\\\n])*'|`(\\.|[^`\\])*`"#, .systemOrange),
        (#"(?<!:)//[^\n]*|/\*[\s\S]*?\*/|(?m)^\s*#(?!include|import|define|if|endif)[^\n]*"#, .secondaryLabelColor),
    ]
    private static let rules = patterns.map { (try! NSRegularExpression(pattern: $0.0), $0.1) }

    static func attributed(_ text: String, font: NSFont = Theme.mono) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        let out = NSMutableAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.labelColor, .paragraphStyle: style])
        let range = NSRange(location: 0, length: min(out.length, 20_000))
        for (regex, color) in rules {
            regex.enumerateMatches(in: text, range: range) { match, _, _ in
                if let r = match?.range { out.addAttribute(.foregroundColor, value: color, range: r) }
            }
        }
        return out
    }
}
