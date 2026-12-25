import AppKit
import ApplicationServices
import Carbon

/// 把历史条目写回剪贴板。
final class Writer {
    static let shared = Writer()
    /// 超过这个体积就交给子进程写，数据不经过主进程。
    private static let helperThreshold = 256 << 10

    private let queue = DispatchQueue(label: "xpaste.write", qos: .userInitiated)
    private var latest = 0

    /// 写入剪贴板。`done` 在主线程回调；写入期间用户又选了别的条目时，这一次作废且不回调。
    func copy(_ clip: Clip, plain: Bool = false, done: @escaping (Bool) -> Void) {
        latest += 1
        Self.cancelPaste()
        let mine = latest, monitor = Monitor.shared
        let reps = Store.shared.reps(of: clip.id)       // 大块内容是文件映射，不占内存
        guard !reps.isEmpty else { return done(false) }

        // 纯文本优先用原样存下的那份；没有才从富文本或文件路径生成
        let stored = plain && clip.kind != .file && reps.contains { $0.uti == UTI.string }
        let made = plain && !stored ? Self.plainText(clip, reps) : nil
        let chosen = stored ? reps.filter { $0.uti == UTI.string } : reps

        if made == nil, clip.kind == .image || chosen.reduce(0, { $0 + $1.size }) > Self.helperThreshold {
            monitor.writers += 1
            queue.async {
                let isLatest = DispatchQueue.main.sync { self.latest == mine }
                let (entries, links) = isLatest ? Store.shared.export(clip.id, only: stored ? UTI.string : nil) : ([], [])
                let written = entries.isEmpty ? nil : Helper.write(entries)
                Store.shared.discard(links)
                DispatchQueue.main.async {
                    monitor.writers -= 1
                    if let written { monitor.markOwnWrite(written.changeCount) }
                    guard self.latest == mine else { return }         // 途中又选了别的，就不要再触发一次粘贴
                    let ok = written?.ok == true
                    if ok { Store.shared.touch(clip.id) }
                    done(ok)
                }
            }
            return
        }

        // 小内容直接写。排在还没完成的大内容之后，保证最后选的那条留在剪贴板里
        let items = { () -> [NSPasteboardItem] in
            guard let made else { return Self.items(chosen.map { ($0.item, $0.uti, $0.data) }) }
            let item = NSPasteboardItem()
            item.setString(made, forType: .string)
            return [item]
        }
        let write = {
            guard self.latest == mine else { return }
            let pasteboard = monitor.pasteboard
            pasteboard.clearContents()
            let ok = pasteboard.writeObjects(items())
            monitor.markOwnWrite(pasteboard.changeCount)
            if ok { Store.shared.touch(clip.id) }
            done(ok)
        }
        if monitor.writers == 0 { write() } else { queue.async { DispatchQueue.main.async(execute: write) } }
    }

    /// 按原来的分项重组。多个文件就是多个 item。
    static func items(_ entries: [(item: Int, uti: String, data: Data)]) -> [NSPasteboardItem] {
        Dictionary(grouping: entries, by: \.item).sorted { $0.key < $1.key }.map { _, group in
            let item = NSPasteboardItem()
            for entry in group { item.setData(entry.data, forType: .init(entry.uti)) }
            return item
        }
    }

    static func plainText(_ clip: Clip, _ reps: [Rep]) -> String? {
        if clip.kind == .file { return reps.filter { $0.uti == UTI.fileURL }.compactMap { URL(string: String(decoding: $0.data, as: UTF8.self))?.path }.joined(separator: "\n") }
        let strings = reps.filter { $0.uti == UTI.string }.map { String(decoding: $0.data, as: UTF8.self) }
        if !strings.isEmpty { return strings.joined(separator: "\n") }
        if let d = reps.first(where: { $0.uti == UTI.rtfd })?.data { return NSAttributedString(rtfd: d, documentAttributes: nil)?.string }
        if let d = reps.first(where: { $0.uti == UTI.rtf })?.data { return NSAttributedString(rtf: d, documentAttributes: nil)?.string }
        if let d = reps.first(where: { $0.uti == UTI.html })?.data { return Classifier.plainText(fromHTML: String(decoding: d, as: UTF8.self)) }
        return clip.kind == .image ? nil : clip.title
    }

    // MARK: 直接粘贴

    static var canPaste: Bool { AXIsProcessTrusted() }

    static func requestPastePermission() {
        Permission.ask()
    }

    private static var pendingPaste: DispatchWorkItem?

    /// 又打开了面板或选了别的条目时调用，免得把 ⌘V 发进自己的搜索框，或者重复粘贴。
    static func cancelPaste() { pendingPaste?.cancel(); pendingPaste = nil }

    /// 向当前最前的 App 发送 ⌘V。先等它拿回键盘焦点，再等用户松开 ⌥⇧ 等修饰键，免得被认成别的快捷键。
    static func paste(after delay: Double = 0.15, attempts: Int = 20) {
        cancelPaste()
        let work = DispatchWorkItem {
            if attempts > 0, !NSEvent.modifierFlags.isDisjoint(with: [.option, .shift, .control, .command]) {
                return paste(after: 0.05, attempts: attempts - 1)
            }
            pendingPaste = nil
            sendCommandV()
        }
        pendingPaste = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private static func sendCommandV() {
        let source = CGEventSource(stateID: .privateState)
        source?.localEventsSuppressionInterval = 0       // 不吞掉用户紧接着的输入
        let key = CGKeyCode(HotKey.code(for: "V") ?? kVK_ANSI_V)   // Dvorak 等布局的 V 不在同一个位置
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: down)
            event?.flags = .maskCommand
            event?.post(tap: .cgSessionEventTap)
        }
    }
}
