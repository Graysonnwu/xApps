import AppKit
import SwiftUI

/// 快捷键一览：小图示加按键。都带 ⌃⌥。
struct ShortcutSheet: View {
    struct Item: Identifiable {
        let key: String, name: String, area: CGRect?      // area 为 0–1 的比例
        var id: String { name }
    }
    static let items: [Item] = [
        .init(key: "←", name: L("左半"), area: CGRect(x: 0, y: 0, width: 0.5, height: 1)), .init(key: "→", name: L("右半"), area: CGRect(x: 0.5, y: 0, width: 0.5, height: 1)),
        .init(key: "↑", name: L("上半"), area: CGRect(x: 0, y: 0, width: 1, height: 0.5)), .init(key: "↓", name: L("下半"), area: CGRect(x: 0, y: 0.5, width: 1, height: 0.5)),
        .init(key: "U", name: L("左上"), area: CGRect(x: 0, y: 0, width: 0.5, height: 0.5)), .init(key: "I", name: L("右上"), area: CGRect(x: 0.5, y: 0, width: 0.5, height: 0.5)),
        .init(key: "J", name: L("左下"), area: CGRect(x: 0, y: 0.5, width: 0.5, height: 0.5)), .init(key: "K", name: L("右下"), area: CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5)),
        .init(key: "D", name: L("左 ⅓"), area: CGRect(x: 0, y: 0, width: 1.0 / 3, height: 1)), .init(key: "F", name: L("中 ⅓"), area: CGRect(x: 1.0 / 3, y: 0, width: 1.0 / 3, height: 1)),
        .init(key: "G", name: L("右 ⅓"), area: CGRect(x: 2.0 / 3, y: 0, width: 1.0 / 3, height: 1)), .init(key: "↩", name: L("最大化"), area: CGRect(x: 0, y: 0, width: 1, height: 1)),
        .init(key: "E", name: L("左 ⅔"), area: CGRect(x: 0, y: 0, width: 2.0 / 3, height: 1)), .init(key: "R", name: L("中 ⅔"), area: CGRect(x: 1.0 / 6, y: 0, width: 2.0 / 3, height: 1)),
        .init(key: "T", name: L("右 ⅔"), area: CGRect(x: 1.0 / 3, y: 0, width: 2.0 / 3, height: 1)), .init(key: "C", name: L("居中"), area: CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), alignment: .leading, spacing: 9) {
                ForEach(Self.items) { item in
                    HStack(spacing: 7) {
                        Diagram(area: item.area)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(item.key).font(.system(size: 13, weight: .semibold, design: .rounded))
                            Text(item.name).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
                        }
                    }
                }
            }
            Text(L("以上都加按 ⌃⌥。还原：⌃⌥⌫。移到另一台显示器：⌃⌥⌘ ← →。")).font(.caption).foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }

    struct Diagram: View {
        let area: CGRect?
        var body: some View {
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 4).fill(.quaternary)
                if let a = area {
                    RoundedRectangle(cornerRadius: 2.5).fill(Color.accentColor.gradient)
                        .frame(width: 30 * a.width - 1.5, height: 19 * a.height - 1.5).offset(x: 2 + 30 * a.minX + 0.75, y: 2 + 19 * a.minY + 0.75)
                }
            }
            .frame(width: 34, height: 23)
        }
    }
}

/// 拖动窗口时的落点预览。后台按需启动本进程，从标准输入逐行读“x y 宽 高”，宽为 0 表示隐藏；输入关闭即退出。
private final class Preview: NSObject, NSApplicationDelegate {
    private var panel: NSPanel!
    private var buffer = Data()
    private var visible = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle, .fullScreenAuxiliary]
        let glass = NSGlassEffectView()
        glass.cornerRadius = 18
        glass.tintColor = NSColor.controlAccentColor.withAlphaComponent(0.22)
        panel.contentView = glass
        FileHandle.standardInput.readabilityHandler = { handle in
            let data = handle.availableData
            DispatchQueue.main.async { data.isEmpty ? NSApp.terminate(nil) : self.receive(data) }
        }
    }

    private func receive(_ data: Data) {
        buffer.append(data)
        guard let end = buffer.lastIndex(of: 10) else { return }
        let line = String(decoding: buffer[..<end], as: UTF8.self).split(separator: "\n").last ?? ""      // 只画最新的
        buffer = Data(buffer[(end + 1)...])
        let n = line.split(separator: " ").compactMap { Double($0) }
        guard n.count == 4 else { return }
        n[2] > 0 ? show(CGRect(x: n[0], y: n[1], width: n[2], height: n[3])) : hide()
    }

    private func show(_ r: CGRect) {
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        let frame = CGRect(x: r.minX, y: top - r.maxY, width: r.width, height: r.height).insetBy(dx: 6, dy: 6)
        if !visible {      // 从指针处长出来
            visible = true
            let at = NSEvent.mouseLocation
            panel.setFrame(CGRect(x: min(max(at.x, frame.minX), frame.maxX) - 60, y: min(max(at.y, frame.minY), frame.maxY) - 60, width: 120, height: 120).intersection(frame), display: false)
            panel.alphaValue = 0
            panel.orderFrontRegardless()
        }
        NSAnimationContext.runAnimationGroup {
            $0.duration = 0.18
            $0.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrame(frame, display: true)
            panel.animator().alphaValue = 1
        }
    }

    private func hide() {
        guard visible else { return }
        visible = false
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.12; panel.animator().alphaValue = 0 }) { if !self.visible { self.panel.orderOut(nil) } }
    }
}

@_cdecl("xsnap_preview") public func previewMain() {
    let app = NSApplication.shared, delegate = Preview()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(delegate) { app.run() }
}
