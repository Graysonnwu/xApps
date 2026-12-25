import AppKit

/// 判断一段纯文本是链接、颜色、代码还是普通文本。只看前几千个字符，开销固定。
enum Classifier {
    static func kind(of text: String, app: String?) -> Kind {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if color(in: trimmed) != nil { return .color }
        if link(in: trimmed) != nil { return .link }
        return looksLikeCode(String(trimmed.prefix(4000)), app: app) ? .code : .text
    }

    static func link(in text: String) -> URL? {
        guard text.utf8.count <= 4096, !text.contains(where: \.isWhitespace),
              text.range(of: #"^(https?|ftp|ssh|git|mailto|tel|magnet|[a-z][a-z0-9+.-]{1,20}:/)[:/]"#, options: [.regularExpression, .caseInsensitive]) != nil,
              let url = URL(string: text), url.scheme?.lowercased() != "file" else { return nil }
        return url
    }

    static func color(in text: String) -> NSColor? {
        guard text.count <= 40 else { return nil }
        if text.range(of: #"^#([0-9a-fA-F]{3}|[0-9a-fA-F]{4}|[0-9a-fA-F]{6}|[0-9a-fA-F]{8})$"#, options: .regularExpression) != nil {
            var hex = String(text.dropFirst())
            if hex.count <= 4 { hex = hex.map { "\($0)\($0)" }.joined() }
            if hex.count == 6 { hex += "ff" }
            guard let v = UInt32(hex, radix: 16) else { return nil }
            func c(_ shift: UInt32) -> CGFloat { CGFloat((v >> shift) & 0xff) / 255 }
            return NSColor(srgbRed: c(24), green: c(16), blue: c(8), alpha: c(0))
        }
        if text.range(of: #"^rgba?\(\s*\d{1,3}\s*,\s*\d{1,3}\s*,\s*\d{1,3}\s*(,\s*[\d.]+\s*)?\)$"#, options: [.regularExpression, .caseInsensitive]) != nil {
            let n = text.split(whereSeparator: { !$0.isNumber && $0 != "." }).compactMap { Double($0) }
            guard n.count >= 3 else { return nil }
            return NSColor(srgbRed: min(n[0], 255) / 255, green: min(n[1], 255) / 255, blue: min(n[2], 255) / 255, alpha: n.count > 3 ? min(n[3], 1) : 1)
        }
        return nil
    }

    private static let editors = ["com.apple.dt.Xcode", "com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92", "dev.zed.Zed",
                                  "com.sublimetext", "com.jetbrains", "com.google.android.studio", "com.panic.Nova", "com.exafunction.windsurf"]
    private static let terminals = ["com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty", "dev.warp", "net.kovidgoyal.kitty", "io.alacritty"]

    private static let statement = regex(#"^\s*(import |from \w[\w.]* import|#include|#import|#!/|@\w+|package |using |namespace |public |private |protected |static |export |const |let |var |val |func |fn |def |class |struct |enum |interface |protocol |extension |return\b|if ?\(|for ?\(|while ?\(|switch ?\(|else\b|try\b|catch\b|async |await |SELECT |INSERT |UPDATE |DELETE |CREATE |FROM |WHERE |<\/?[a-zA-Z][\w-]*[ >/]|//|/\*)"#)
    private static let ending = regex(#"([;{}]|\),?|=>|\\|\[|\],?|",)\s*$"#)
    private static let shell = regex(#"^\s*[$%❯]?\s*(sudo|git|npm|npx|pnpm|yarn|brew|pip3?|python3?|node|cargo|docker|kubectl|curl|wget|ssh|scp|cd|ls|mkdir|rm|cp|mv|chmod|chown|grep|find|sed|awk|defaults|xcrun|swift|make|cmake|go|uv|conda|export|echo|cat|open|tar)\s+[-./~"'$\w]"#)
    private static let inlineCode = regex(#"\w+\([^)]*\)\s*[;{.]|[=!<>]=|=>|->|::|&&|\|\||\w+\.\w+\(|</\w+>|\$\{|\w+\[\w*\]\s*="#)

    private static func regex(_ p: String) -> NSRegularExpression { try! NSRegularExpression(pattern: p) }
    private static func hit(_ r: NSRegularExpression, _ s: String) -> Bool { r.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil }

    static func looksLikeCode(_ text: String, app: String?) -> Bool {
        guard text.count >= 6 else { return false }
        let inEditor = app.map { id in editors.contains { id.hasPrefix($0) } } ?? false
        let inTerminal = app.map { id in terminals.contains { id.hasPrefix($0) } } ?? false
        let lines = text.split(separator: "\n").prefix(60).map(String.init).filter { !$0.allSatisfy(\.isWhitespace) }
        guard !lines.isEmpty else { return false }

        if lines.count == 1 {
            let line = lines[0]
            let cjk = line.unicodeScalars.contains { (0x3000...0x9fff).contains($0.value) || (0xff00...0xffef).contains($0.value) }
            if hit(shell, line) { return !cjk || inTerminal }
            if isJSON(text) { return true }
            let structural = (hit(statement, line) && hit(ending, line)) || hit(inlineCode, line)
            return structural && (!cjk || inEditor)
        }
        if isJSON(text) { return true }
        var score = 0.0
        for line in lines {
            if hit(statement, line) { score += 1 }
            if hit(ending, line) { score += 1 }
            if hit(shell, line) { score += 0.8 }
            if hit(inlineCode, line) { score += 0.6 }
            if line.hasPrefix("    ") || line.hasPrefix("\t") { score += 0.4 }
        }
        let density = score / Double(lines.count)
        return density >= (inEditor || inTerminal ? 0.3 : 0.75)
    }

    private static func isJSON(_ text: String) -> Bool {
        guard let first = text.first, first == "{" || first == "[", text.count < 4000 || text.contains("\":") else { return false }
        if text.count >= 4000 { return true }
        return (try? JSONSerialization.jsonObject(with: Data(text.utf8))) != nil || text.range(of: #"^\{\s*"[^"]+"\s*:"#, options: .regularExpression) != nil
    }

    /// 没有纯文本时从 HTML 里取文字。不用 NSAttributedString(html:)，那会把 WebKit 整个拉进进程。
    static func plainText(fromHTML html: String) -> String {
        var s = html
        for (pattern, replacement) in [(#"(?is)<(script|style|head)[^>]*>.*?</\1>"#, ""), (#"(?i)<(br|/p|/div|/li|/tr|/h[1-6])[^>]*>"#, "\n"), (#"(?s)<[^>]+>"#, "")] {
            s = s.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
        }
        for (entity, char) in [("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&amp;", "&")] {
            s = s.replacingOccurrences(of: entity, with: char)
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
