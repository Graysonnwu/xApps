import AppKit
import Carbon

/// 全局快捷键。用 Carbon 注册，不需要辅助功能或输入监控权限。
final class HotKey {
    static let shared = HotKey()
    var action: () -> Void = {}
    private var ref: EventHotKeyRef?
    private var installed = false

    @discardableResult
    func register() -> Bool {
        unregister()
        if !installed {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
                DispatchQueue.main.async { HotKey.shared.action() }
                return noErr
            }, 1, &spec, nil, nil)
            installed = true
        }
        guard Prefs.hotKeyModifiers != 0 else { return true }   // 用户清除了快捷键
        let id = EventHotKeyID(signature: 0x4C43_4C50, id: 1)
        return RegisterEventHotKey(UInt32(Prefs.hotKeyCode), UInt32(Prefs.hotKeyModifiers), id, GetApplicationEventTarget(), 0, &ref) == noErr
    }

    func unregister() {
        if let ref { UnregisterEventHotKey(ref) }
        ref = nil
    }

    static var label: String {
        guard Prefs.hotKeyModifiers != 0 else { return L("未设置") }
        let m = Prefs.hotKeyModifiers
        return (m & controlKey != 0 ? "⌃" : "") + (m & optionKey != 0 ? "⌥" : "") + (m & shiftKey != 0 ? "⇧" : "") + (m & cmdKey != 0 ? "⌘" : "") + keyName(Prefs.hotKeyCode)
    }

    static func code(for letter: String) -> Int? { (0..<50).first { keyName($0) == letter } }

    private static func keyName(_ code: Int) -> String {
        let special = [kVK_Space: L("空格"), kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
                       kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12"]
        if let name = special[code] { return name }
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return "?" }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        var dead: UInt32 = 0, length = 0, chars = [UniChar](repeating: 0, count: 4)
        data.withUnsafeBytes { buffer in
            _ = UCKeyTranslate(buffer.bindMemory(to: UCKeyboardLayout.self).baseAddress!, UInt16(code), UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                               OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, 4, &length, &chars)
        }
        return String(utf16CodeUnits: chars, count: length).uppercased()
    }
}

/// 点击后按下组合键即可录制。
final class HotKeyRecorder: NSButton {
    private var recording = false { didSet { refresh() } }
    override var acceptsFirstResponder: Bool { true }

    convenience init() {
        self.init(frame: .zero)
        bezelStyle = .glass
        target = self
        action = #selector(begin)
        refresh()
    }
    private func refresh() { title = recording ? L("按下新的快捷键…") : HotKey.label }

    @objc private func begin() {
        recording = true
        HotKey.shared.unregister()
        window?.makeFirstResponder(self)
    }
    private func finish() { recording = false; if !HotKey.shared.register() { title = L("\(HotKey.label) 已被占用") } }

    override func resignFirstResponder() -> Bool { if recording { finish() }; return super.resignFirstResponder() }
    override func performKeyEquivalent(with event: NSEvent) -> Bool { recording ? { keyDown(with: event); return true }() : super.performKeyEquivalent(with: event) }
    override func keyDown(with event: NSEvent) {
        guard recording else { return super.keyDown(with: event) }
        let flags = event.modifierFlags
        if event.keyCode == kVK_Escape { return finish() }
        if event.keyCode == kVK_Delete && flags.isDisjoint(with: [.command, .control, .option]) { Prefs.hotKeyModifiers = 0; return finish() }
        guard !flags.isDisjoint(with: [.command, .control, .option]) else { return NSSound.beep() }
        Prefs.hotKeyCode = Int(event.keyCode)
        Prefs.hotKeyModifiers = (flags.contains(.command) ? cmdKey : 0) | (flags.contains(.shift) ? shiftKey : 0) | (flags.contains(.option) ? optionKey : 0) | (flags.contains(.control) ? controlKey : 0)
        finish()
    }
}
