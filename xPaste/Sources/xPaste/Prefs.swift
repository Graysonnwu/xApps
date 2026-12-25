import AppKit
import Carbon

/// UserDefaults 包装。测试时可用 XPASTE_SUITE 指定独立的偏好域。
enum Prefs {
    static let defaults: UserDefaults = {
        let suite = ProcessInfo.processInfo.environment["XPASTE_SUITE"]
        let d = suite.flatMap { UserDefaults(suiteName: $0) } ?? .standard
        d.register(defaults: [
            "historyLimit": 500, "keepDays": 0, "recordText": true, "recordImages": true, "recordFiles": true,
            "clickPastes": false, "autoPreview": true, "openAtCursor": true, "paused": false,
            "hotKeyCode": kVK_ANSI_C, "hotKeyModifiers": cmdKey | shiftKey,
        ])
        return d
    }()

    static var historyLimit: Int { get { max(10, defaults.integer(forKey: "historyLimit")) } set { defaults.set(newValue, forKey: "historyLimit") } }
    static var keepDays: Int { get { defaults.integer(forKey: "keepDays") } set { defaults.set(newValue, forKey: "keepDays") } }
    static var recordText: Bool { get { defaults.bool(forKey: "recordText") } set { defaults.set(newValue, forKey: "recordText") } }
    static var recordImages: Bool { get { defaults.bool(forKey: "recordImages") } set { defaults.set(newValue, forKey: "recordImages") } }
    static var recordFiles: Bool { get { defaults.bool(forKey: "recordFiles") } set { defaults.set(newValue, forKey: "recordFiles") } }
    static var clickPastes: Bool { get { defaults.bool(forKey: "clickPastes") } set { defaults.set(newValue, forKey: "clickPastes") } }
    static var autoPreview: Bool { get { defaults.bool(forKey: "autoPreview") } set { defaults.set(newValue, forKey: "autoPreview") } }
    static var openAtCursor: Bool { get { defaults.bool(forKey: "openAtCursor") } set { defaults.set(newValue, forKey: "openAtCursor") } }
    static var paused: Bool { get { defaults.bool(forKey: "paused") } set { defaults.set(newValue, forKey: "paused") } }
    static var hotKeyCode: Int { get { defaults.integer(forKey: "hotKeyCode") } set { defaults.set(newValue, forKey: "hotKeyCode") } }
    static var hotKeyModifiers: Int { get { defaults.integer(forKey: "hotKeyModifiers") } set { defaults.set(newValue, forKey: "hotKeyModifiers") } }
    static var ignoredApps: [String] { get { defaults.stringArray(forKey: "ignoredApps") ?? [] } set { defaults.set(newValue, forKey: "ignoredApps") } }
}
