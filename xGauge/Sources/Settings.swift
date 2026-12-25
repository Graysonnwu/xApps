import SwiftUI

/// 设置页。改了立即生效，菜单栏上能马上看到。
struct SettingsView: View {
    @ObservedObject var model: Model
    @Local private var login = login_enabled()
    @Environment(\.colorScheme) private var scheme
    private static let styles: [(IconStyle, String)] = [(.letters, L("字母")), (.labels, L("标签")), (.bars, L("进度条")), (.badge, L("底框")), (.columns, L("左右并排"))]

    private static let watches: [(Watch, String, String)] = [(.CPU, "CPU", "cpu"), (.GPU, L("GPU 和风扇"), "fan"), (.memory, L("内存"), "memorychip"), (.disk, L("硬盘"), "internaldrive"), (.network, L("网络"), "network"), (.battery, L("电池"), "battery.75percent")]
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 3)

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                Button { model.settings = false } label: { HStack(spacing: 3) { Image(systemName: "chevron.left").font(.system(size: 11, weight: .semibold)); Text(L("设置")).font(.system(size: 13, weight: .semibold)) }.contentShape(Rectangle()) }.buttonStyle(.plain)
                Spacer()
            }
            .padding(.horizontal, 4).frame(height: 24)
            Card {
                Text(L("监视哪些")).font(.system(size: 12, weight: .medium))
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(Self.watches.filter { $0.0 != .battery || has_battery() }, id: \.0.rawValue) { watch, name, symbol in
                        let on = model.on(watch)
                        tile(on) { model.toggle(watch) } label: {
                            HStack(spacing: 5) { Image(systemName: symbol).font(.system(size: 11)).frame(width: 14); Text(name).font(.system(size: 11)).lineLimit(1).minimumScaleFactor(0.75) }
                                .foregroundStyle(on ? .primary : .secondary).frame(maxWidth: .infinity).padding(.horizontal, 4).padding(.vertical, 8)
                        }
                        .disabled(on ? !model.canTurnOff(watch) : watch == .GPU && !model.on(.CPU))
                        .accessibilityLabel(name).accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                Text(L("没选的不会去读，也不显示那一页")).font(.system(size: 10)).foregroundStyle(.secondary)
            }
            Card {
                Text(L("菜单栏图标")).font(.system(size: 12, weight: .medium))
                ForEach(0..<2, id: \.self) { i in
                    line(i == 0 ? L("第一项") : L("第二项")) {
                        Picker("", selection: Binding(get: { model.lines[i] }, set: { model.choose($0, line: i) })) {
                            ForEach(model.choices, id: \.rawValue) { Text(metric_name($0)).tag($0) }
                        }
                        .pickerStyle(.menu).labelsHidden().controlSize(.small).fixedSize()
                    }
                }
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(Self.styles, id: \.0.rawValue) { style, name in
                        let chosen = model.icon == style.rawValue
                        tile(chosen) { model.icon = style.rawValue } label: {
                            VStack(spacing: 7) {
                                preview(style).frame(height: 24)
                                Text(name).font(.system(size: 10)).foregroundStyle(chosen ? .primary : .secondary).lineLimit(1).minimumScaleFactor(0.8)
                            }
                            .frame(maxWidth: .infinity).padding(.vertical, 9)
                        }
                        .accessibilityLabel(name).accessibilityAddTraits(chosen ? .isSelected : [])
                    }
                }
            }
            Card {
                line(L("刷新间隔")) { Picker("", selection: $model.interval) { Text(L("1 秒")).tag(1); Text(L("2 秒")).tag(2); Text(L("5 秒")).tag(5) }.pickerStyle(.segmented).labelsHidden().fixedSize() }
                Divider()
                line(L("内存偏紧时提醒")) { Toggle("", isOn: $model.alert).toggleStyle(.switch).controlSize(.small).labelsHidden() }.disabled(!model.on(.memory)).opacity(model.on(.memory) ? 1 : 0.4)
                Divider()
                line(L("登录时打开")) { Toggle("", isOn: Binding(get: { login }, set: { login_set($0); login = login_enabled() })).toggleStyle(.switch).controlSize(.small).labelsHidden() }
            }
            HStack {
                Button(L("活动监视器")) { if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.ActivityMonitor") { NSWorkspace.shared.openApplication(at: url, configuration: .init()) } }
                Spacer()
                Text("xGauge \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")").font(.system(size: 10)).foregroundStyle(.tertiary)
                Spacer()
                Button(L("退出 xGauge")) { notify_post(XGAUGE_QUIT) }
            }
            .controlSize(.small).padding(.horizontal, 4)
        }
    }

    /// 图标现在的样子。平时是单色的，跟着文字颜色走；内存或硬盘偏紧时自带颜色。
    @ViewBuilder private func preview(_ style: IconStyle) -> some View {
        let image = menu_icon(style, model.lines.map { model.line($0) }, scheme == .dark)
        Image(nsImage: image).renderingMode(image.isTemplate ? .template : .original).foregroundStyle(.primary)
    }

    private func tile<C: View>(_ chosen: Bool, action: @escaping () -> Void, @ViewBuilder label: () -> C) -> some View {
        Button(action: action) {
            label()
                .background(chosen ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
                .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Color.accentColor, lineWidth: chosen ? 1.5 : 0) }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func line<C: View>(_ name: String, @ViewBuilder _ control: () -> C) -> some View {
        HStack { Text(name).font(.system(size: 12)); Spacer(); control() }.frame(minHeight: 22)
    }
}

