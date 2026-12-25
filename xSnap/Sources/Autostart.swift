import Foundation

/// 随登录启动后台：写一份 LaunchAgent 并立即载入。
///
/// 没有用 SMAppService：它会记住程序签名的指纹，而本程序是临时签名，每次重新构建指纹都会变，
/// 系统随即拒绝启动后台，设置里却仍显示已启用。
enum Autostart {
    static let label = "app.xsnap.agent"
    private static let file = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/LaunchAgents/\(label).plist")
    private static var target: String { "gui/\(getuid())/\(label)" }

    static var isEnabled: Bool { FileManager.default.fileExists(atPath: file.path) }

    static func enable() throws {
        let plist: [String: Any] = [
            "Label": label,
            "ProgramArguments": [Bundle.main.executablePath!, "--agent"],
            "AssociatedBundleIdentifiers": [Bundle.main.bundleIdentifier!],
            "RunAtLoad": true,
            "KeepAlive": ["SuccessfulExit": false],
            "ProcessType": "Interactive",
            "LimitLoadToSessionType": "Aqua",
        ]
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: file, options: .atomic)
        unload()
        launchctl("enable", target)
        for _ in 0..<10 {
            if launchctl("bootstrap", "gui/\(getuid())", file.path) == 0 { return }
            usleep(200_000)
        }
        throw CocoaError(.executableLoad, userInfo: [NSLocalizedDescriptionKey: L("后台没有启动。请在“系统设置 → 通用 → 登录项与扩展”里确认允许它在后台运行。")])
    }

    /// 卸载是异步的：要等旧的真正退出，否则紧接着的载入会失败。
    private static func unload() {
        launchctl("bootout", target)
        for _ in 0..<25 { if launchctl("print", target) != 0 { break }; usleep(100_000) }
    }

    static func disable() throws {
        unload()
        if isEnabled { try FileManager.default.removeItem(at: file) }
    }

    @discardableResult static func launchctl(_ arguments: String...) -> Int32 { run("/bin/launchctl", arguments) }

    @discardableResult static func run(_ path: String, _ arguments: [String]) -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return -1 }
        process.waitUntilExit()
        return process.terminationStatus
    }
}
