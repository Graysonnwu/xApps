import AppKit
import ApplicationServices

/// 控制其他 App 的系统权限。macOS 27.3 起这一页从“辅助功能”改了名，所以名字直接向系统要。
enum Permission {
    static let name: String = {
        let file = "/System/Library/ExtensionKit/Extensions/SecurityPrivacyExtension.appex/Contents/Resources/Localizable.loctable"
        guard let table = NSDictionary(contentsOfFile: file) as? [String: Any],
              let language = Bundle.preferredLocalizations(from: table.keys.sorted(), forPreferences: Locale.preferredLanguages).first,
              let words = table[language] as? [String: Any], let name = words["ACCESSIBILITY"] as? String else { return L("辅助功能") }
        return name
    }()

    /// 系统自己的弹窗不一定出得来，所以同时打开对应的设置页。
    static func ask() {
        AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility")!)
    }
}
