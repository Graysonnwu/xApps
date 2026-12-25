import AppKit
import SwiftUI

/// 图表配色：前三个分类色两两可分（含色觉障碍），深浅色各选一套；状态色只用于压力，并总配文字。
enum Ink {
    static func pair(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { a in
            let v = a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
        })
    }
    static let blue = pair(0x257de0, 0x338ced), orange = pair(0xf47230, 0xe76624), aqua = pair(0x00b894, 0x00a888)
    static let good = pair(0x0aac23, 0x0aac23), warning = pair(0xfbb315, 0xfbb315), critical = pair(0xdc3c3d, 0xdc3c3d)
    static let track = Color.primary.opacity(0.09)
    static func level(_ l: Int) -> Color { l >= 4 ? critical : l > 1 ? warning : good }
    static func levelName(_ l: Int) -> String { l >= 4 ? L("告急") : l > 1 ? L("偏紧") : L("正常") }
    static func levelIcon(_ l: Int) -> String { l >= 4 ? "exclamationmark.octagon.fill" : l > 1 ? "exclamationmark.triangle.fill" : "checkmark.circle.fill" }
}

struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 8) { content }
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 14))
    }
}

struct Ring: View {
    let parts: [(Double, Color)], value: String, caption: String
    var body: some View {
        ZStack {
            Circle().stroke(Ink.track, lineWidth: 10)
            ForEach(Array(parts.enumerated()), id: \.offset) { i, part in
                let start = parts[..<i].reduce(0) { $0 + $1.0 }
                Circle().trim(from: min(1, start), to: min(1, max(start, start + part.0 - 0.008)))      // 段与段之间留缝
                    .stroke(part.1, style: StrokeStyle(lineWidth: 10)).rotationEffect(.degrees(-90))
            }
            VStack(spacing: 0) {
                Text(value).font(.system(size: 21, weight: .semibold, design: .rounded)).monospacedDigit()
                Text(caption).font(.system(size: 10)).foregroundStyle(.secondary)
            }
        }
        .padding(5).frame(width: 92, height: 92)
        .animation(.easeOut(duration: 0.35), value: parts.map(\.0))
    }
}

struct Row: View {
    var dot: Color?
    let name: String, value: String
    var body: some View {
        HStack(spacing: 6) {
            if let dot { RoundedRectangle(cornerRadius: 2).fill(dot).frame(width: 8, height: 8) }
            Text(name).foregroundStyle(.secondary)
            Spacer(minLength: 4)
            Text(value).monospacedDigit()
        }
        .font(.system(size: 12))
    }
}

struct Fact: View {
    let name: String, value: String
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(name).font(.system(size: 10)).foregroundStyle(.secondary)
            Text(value).font(.system(size: 13, weight: .medium)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 历史曲线。鼠标移上去读某一刻的数值。
struct HistoryCard: View {
    @ObservedObject var model: Model
    let tab: Tab
    @Local private var hover: Double?

    var body: some View {
        let points = model.longRange ? model.coarse : model.fine, capacity = model.longRange ? 360 : 300, step = model.longRange ? 30 : 2
        let index = hover.flatMap { h -> Int? in let i = Int((h * Double(capacity - 1)).rounded()) - (capacity - points.count); return points.indices.contains(i) ? i : nil }
        Card {
            HStack(spacing: 10) {
                if let i = index {
                    Text(ago((points.count - 1 - i) * step)).font(.system(size: 11)).foregroundStyle(.secondary)
                    if tab == .cpu { key(Ink.blue, L("用户") + " " + Format.percent(points[i].user)); key(Ink.orange, L("系统") + " " + Format.percent(points[i].system)) }
                    else { key(Ink.blue, L("已用") + " " + Format.percent(points[i].memory)); if points[i].level > 1 { key(Ink.level(points[i].level), Ink.levelName(points[i].level)) } }
                } else {
                    Text(L("历史")).font(.system(size: 12, weight: .medium))
                    if tab == .cpu { key(Ink.blue, L("用户")); key(Ink.orange, L("系统")) }
                    else if points.contains(where: { $0.level > 1 }) { key(Ink.warning, L("偏紧")); if points.contains(where: { $0.level > 3 }) { key(Ink.critical, L("告急")) } }
                }
                Spacer()
                Picker("", selection: $model.longRange) { Text(L("10 分")).tag(false); Text(L("3 小时")).tag(true) }
                    .pickerStyle(.segmented).controlSize(.small).labelsHidden().fixedSize()
            }
            .frame(height: 20)
            Canvas { ctx, size in draw(ctx, size, points, capacity, index) }
                .frame(height: 64)
                .onContinuousHover { phase in if case .active(let p) = phase { hover = p.x / 296 } else { hover = nil } }
                .accessibilityLabel(tab == .cpu ? L("处理器用量历史") : L("内存用量历史"))
        }
    }

    private func key(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 4) { RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 7, height: 7); Text(text).font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.75) }
    }

    private func ago(_ s: Int) -> String { s < 4 ? L("现在") : s < 60 ? L("\(s) 秒前") : s < 3600 ? L("\(s / 60) 分钟前") : L("\(s / 3600) 小时 \(s % 3600 / 60) 分前") }

    private func draw(_ ctx: GraphicsContext, _ size: CGSize, _ points: [Tick], _ capacity: Int, _ index: Int?) {
        let height = size.height - (tab == .memory ? 6 : 0)
        for y in [0.0, 0.5, 1.0] { ctx.fill(Path(CGRect(x: 0, y: (height - 1) * y, width: size.width, height: 0.5)), with: .color(.primary.opacity(y == 1 ? 0.2 : 0.1))) }
        guard points.count > 1 else { return }
        let x = { (i: Int) in size.width * Double(capacity - points.count + i) / Double(capacity - 1) }, y = { (v: Double) in (height - 1) * (1 - min(1, v)) }
        func line(_ value: (Tick) -> Double) -> Path { Path { p in for (i, t) in points.enumerated() { let q = CGPoint(x: x(i), y: y(value(t))); i == 0 ? p.move(to: q) : p.addLine(to: q) } } }
        func area(_ top: (Tick) -> Double, _ bottom: (Tick) -> Double) -> Path {
            Path { p in
                for (i, t) in points.enumerated() { let q = CGPoint(x: x(i), y: y(top(t))); i == 0 ? p.move(to: q) : p.addLine(to: q) }
                for (i, t) in points.enumerated().reversed() { p.addLine(to: CGPoint(x: x(i), y: y(bottom(t)))) }
                p.closeSubpath()
            }
        }
        if tab == .cpu {
            ctx.fill(area({ $0.system }, { _ in 0 }), with: .color(Ink.orange.opacity(0.45)))
            ctx.fill(area({ $0.system + $0.user }, { $0.system }), with: .color(Ink.blue.opacity(0.3)))
            ctx.stroke(line { $0.system + $0.user }, with: .color(Ink.blue), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
        } else {
            ctx.fill(area({ $0.memory }, { _ in 0 }), with: .color(Ink.blue.opacity(0.22)))
            ctx.stroke(line { $0.memory }, with: .color(Ink.blue), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
            let w = size.width / Double(capacity - 1)
            for (i, t) in points.enumerated() where t.level > 1 { ctx.fill(Path(CGRect(x: x(i) - w / 2, y: size.height - 3, width: w + 0.5, height: 3)), with: .color(Ink.level(t.level))) }
        }
        if let i = index {
            ctx.fill(Path(CGRect(x: x(i) - 0.5, y: 0, width: 1, height: height)), with: .color(.primary.opacity(0.4)))
            let v = tab == .cpu ? points[i].system + points[i].user : points[i].memory, r = CGRect(x: x(i) - 4, y: y(v) - 4, width: 8, height: 8)
            ctx.fill(Path(ellipseIn: r.insetBy(dx: -1.5, dy: -1.5)), with: .color(Color(nsColor: .windowBackgroundColor)))
            ctx.fill(Path(ellipseIn: r), with: .color(Ink.blue))
        }
    }
}

struct CoresCard: View {
    let cpu: CPUDetail
    var body: some View {
        Card {
            HStack(alignment: .top, spacing: 16) {
                ForEach(0..<Int(cpu.clusters), id: \.self) { k in
                    let members = (0..<Int(cpu.cores)).filter { element(cpu.cluster, $0, as: Int32.self) == Int32(k) }
                    let GHz = element(cpu.clusterGHz, k, as: Double.self)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 5) {
                            Text(Format.cluster(k, cpu)).font(.system(size: 12, weight: .medium)).fixedSize()
                            Text(Format.percent(element(cpu.clusterLoad, k, as: Double.self))).font(.system(size: 12)).monospacedDigit().foregroundStyle(.secondary)
                        }
                        HStack(spacing: 5) {
                            ForEach(members, id: \.self) { c in
                                let load = element(cpu.load, c, as: Double.self)
                                GeometryReader { g in
                                    ZStack(alignment: .bottom) {
                                        RoundedRectangle(cornerRadius: 4).fill(Ink.track)
                                        RoundedRectangle(cornerRadius: 4).fill(Ink.blue).frame(height: max(2, g.size.height * load))
                                    }
                                }
                                .help(L("核心 \(c)：\(Format.percent(load))"))
                            }
                        }
                        .frame(height: 40).animation(.easeOut(duration: 0.35), value: members.map { element(cpu.load, $0, as: Double.self) })
                        Text(GHz > 0 ? String(format: "%.2f GHz", GHz) : "–").font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary)
                    }
                    .frame(width: (296 - 16 * Double(cpu.clusters - 1)) * Double(members.count) / Double(max(1, cpu.cores)), alignment: .leading)
                }
            }
        }
    }
}

struct ProcessCard: View {
    @ObservedObject var model: Model
    let tab: Tab
    var body: some View {
        let groups = model.sorted(by: tab), most = groups.first.map { tab == .cpu ? $0.cpu : Double($0.memory) } ?? 1
        Card {
            HStack {
                Text(tab == .cpu ? L("占用处理器最多") : L("占用内存最多")).font(.system(size: 12, weight: .medium))
                Spacer()
                Toggle(L("按 App 合并"), isOn: $model.merged).toggleStyle(.checkbox).controlSize(.small).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(groups) { group in
                        GroupRow(model: model, group: group, tab: tab, share: most > 0 ? (tab == .cpu ? group.cpu : Double(group.memory)) / most : 0)
                    }
                }
            }
            .scrollIndicators(.never).frame(minHeight: 208, maxHeight: .infinity).padding(.horizontal, -6)
        }
    }
}

struct GroupRow: View {
    @ObservedObject var model: Model
    let group: ProcGroup, tab: Tab, share: Double
    var body: some View {
        let single = group.members.count == 1, open = model.expanded.contains(group.id)
        VStack(spacing: 2) {
            ProcessRow(model: model, name: single ? group.members[0].name : group.name, icon: model.icon(group.bundle), count: group.members.count, open: open, tab: tab, cpu: group.cpu, unknown: group.members.allSatisfy { $0.cpu < 0 }, memory: group.memory, share: share, proc: single ? group.members[0] : nil)
                .contentShape(Rectangle())
                .onTapGesture { if !single { withAnimation(.easeOut(duration: 0.18)) { if open { model.expanded.remove(group.id) } else { model.expanded.insert(group.id) } } } }
            if open {
                ForEach(group.members.sorted { tab == .cpu ? ($0.cpu, $0.memory) > ($1.cpu, $1.memory) : $0.memory > $1.memory }.prefix(12)) { p in
                    ProcessRow(model: model, name: p.name, icon: nil, count: 0, open: false, tab: tab, cpu: p.cpu, unknown: p.cpu < 0, memory: p.memory, share: 0, proc: p).padding(.leading, 18)
                }
            }
        }
    }
}

struct ProcessRow: View {
    @ObservedObject var model: Model
    let name: String, icon: NSImage?, count: Int, open: Bool, tab: Tab, cpu: Double, unknown: Bool, memory: UInt64, share: Double, proc: Proc?
    @Local private var hovering = false

    var body: some View {
        let busy = proc.map { model.arming == $0.key || model.ending[$0.key] != nil } ?? false
        HStack(spacing: 7) {
            if let icon { Image(nsImage: icon) } else if count > 0 { Image(systemName: "gearshape").font(.system(size: 11)).foregroundStyle(.secondary).frame(width: 16, height: 16) }
            Text(name).font(.system(size: 12)).lineLimit(1).truncationMode(.middle)
            if count > 1 {
                HStack(spacing: 2) { Text("\(count)").monospacedDigit(); Image(systemName: "chevron.right").font(.system(size: 7, weight: .bold)).rotationEffect(.degrees(open ? 90 : 0)) }
                    .font(.system(size: 10)).foregroundStyle(.secondary).padding(.horizontal, 5).padding(.vertical, 1).background(Ink.track, in: Capsule())
            }
            Spacer(minLength: 4)
            if let proc, busy || hovering, model.canEnd(proc) {
                if busy { Button(model.endLabel(proc)) { model.end(proc) }.buttonStyle(.plain).font(.system(size: 11, weight: .medium)).foregroundStyle(.white).padding(.horizontal, 8).padding(.vertical, 2).background(Ink.critical, in: Capsule()) }
                else { Button { model.end(proc) } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 13)).foregroundStyle(.secondary) }.buttonStyle(.plain).help(L("结束“\(name)”")) }
            }
            if !busy {
                let c = unknown ? "–" : Format.percent(cpu, digits: 1), m = memory > 0 ? Format.bytes(memory) : "–"
                Text(tab == .cpu ? m : c).font(.system(size: 11)).foregroundStyle(.tertiary).monospacedDigit()
                Text(tab == .cpu ? c : m).font(.system(size: 12, weight: .medium)).monospacedDigit().frame(minWidth: tab == .cpu ? 44 : 56, alignment: .trailing)
            }
        }
        .padding(.horizontal, 6).frame(height: 24)
        .background(alignment: .leading) {
            GeometryReader { g in RoundedRectangle(cornerRadius: 6).fill(Ink.blue.opacity(0.13)).frame(width: g.size.width * max(0, min(1, share))) }
        }
        .background(hovering ? Color.primary.opacity(0.06) : .clear, in: RoundedRectangle(cornerRadius: 6))
        .onHover { hovering = $0 }
        .accessibilityElement(children: .combine)
    }
}

struct Meter: View {
    let name: String, value: String, share: Double, color: Color
    var icon: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                Text(name).foregroundStyle(.secondary)
                Spacer(minLength: 2)
                if let icon { Image(systemName: icon).foregroundStyle(color).font(.system(size: 10)) }
                Text(value).monospacedDigit()
            }
            .font(.system(size: 12)).lineLimit(1).minimumScaleFactor(0.85)
            GeometryReader { g in ZStack(alignment: .leading) { Capsule().fill(Ink.track); Capsule().fill(color).frame(width: max(6, g.size.width * min(1, share))) } }.frame(height: 6)
        }
    }
}

/// 设置页。改了立即生效，菜单栏上能马上看到。
struct SettingsView: View {
    @ObservedObject var model: Model
    @Local private var login = login_enabled()
    private static let styles: [(IconStyle, String)] = [(.letters, L("字母")), (.labels, L("标签")), (.bars, L("进度条")), (.badge, L("底框")), (.columns, L("左右并排"))]

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                Button { model.settings = false } label: { HStack(spacing: 3) { Image(systemName: "chevron.left").font(.system(size: 11, weight: .semibold)); Text(L("设置")).font(.system(size: 13, weight: .semibold)) }.contentShape(Rectangle()) }.buttonStyle(.plain)
                Spacer()
            }
            .padding(.horizontal, 4).frame(height: 24)
            Card {
                Text(L("菜单栏图标")).font(.system(size: 12, weight: .medium))
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                    ForEach(Self.styles, id: \.0.rawValue) { style, name in
                        let chosen = model.icon == style.rawValue, now = model.now
                        Button { model.icon = style.rawValue } label: {
                            VStack(spacing: 7) {
                                Image(nsImage: menu_icon(style, now.user + now.system, now.memory, 1, false)).renderingMode(.template).foregroundStyle(.primary).frame(height: 24)
                                Text(name).font(.system(size: 10)).foregroundStyle(chosen ? .primary : .secondary)
                            }
                            .frame(maxWidth: .infinity).padding(.vertical, 9)
                            .background(chosen ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
                            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Color.accentColor, lineWidth: chosen ? 1.5 : 0) }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).accessibilityLabel(name).accessibilityAddTraits(chosen ? .isSelected : [])
                    }
                }
            }
            Card {
                line(L("刷新间隔")) { Picker("", selection: $model.interval) { Text(L("1 秒")).tag(1); Text(L("2 秒")).tag(2); Text(L("5 秒")).tag(5) }.pickerStyle(.segmented).labelsHidden().fixedSize() }
                Divider()
                line(L("内存偏紧时提醒")) { Toggle("", isOn: $model.alert).toggleStyle(.switch).controlSize(.small).labelsHidden() }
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

    private func line<C: View>(_ name: String, @ViewBuilder _ control: () -> C) -> some View {
        HStack { Text(name).font(.system(size: 12)); Spacer(); control() }.frame(minHeight: 22)
    }
}

struct PanelView: View {
    @ObservedObject var model: Model

    var body: some View {
        VStack(spacing: 8) {
            if model.settings { SettingsView(model: model) } else {
                HStack {
                    Picker("", selection: $model.tab) { Text("CPU").tag(Tab.cpu); Text(L("内存")).tag(Tab.memory) }.pickerStyle(.segmented).labelsHidden().fixedSize()
                    Spacer()
                    Button { model.settings = true } label: { Image(systemName: "ellipsis").font(.system(size: 13, weight: .medium)).frame(width: 26, height: 24).contentShape(Rectangle()) }.buttonStyle(.plain).help(L("设置")).accessibilityLabel(L("设置"))
                }
                .padding(.horizontal, 2)
                if model.tab == .cpu { cpu } else { memory }
            }
        }
        // 两页一样高，切换时窗口不动；高度按 CPU 页正好列 8 个进程定，内存页卡片少，列得多一些
        .padding(12).frame(width: 344, height: model.settings ? nil : 737)
    }

    @ViewBuilder private var cpu: some View {
        let now = model.now, d = model.cpu
        Card {
            HStack(spacing: 14) {
                Ring(parts: [(now.system, Ink.orange), (now.user, Ink.blue)], value: Format.percent(now.user + now.system), caption: L("已用"))
                VStack(spacing: 5) {
                    Row(dot: Ink.blue, name: L("用户"), value: Format.percent(now.user, digits: 1))
                    Row(dot: Ink.orange, name: L("系统"), value: Format.percent(now.system, digits: 1))
                    Row(dot: Ink.track, name: L("闲置"), value: Format.percent(max(0, 1 - now.user - now.system), digits: 1))
                    Row(name: L("温度"), value: d.celsius > 0 ? L("\(Int(d.celsius.rounded()))°C，最热 \(Int(d.hottest.rounded()))°C") : "–")
                    Row(name: L("频率"), value: d.GHz > 0 ? String(format: "%.2f GHz", d.GHz) : "–")
                }
            }
        }
        HistoryCard(model: model, tab: .cpu)
        CoresCard(cpu: d)
        Card {
            HStack(spacing: 8) {
                Fact(name: L("平均负载 1 / 5 / 15 分"), value: String(format: "%.2f  %.2f  %.2f", d.average.0, d.average.1, d.average.2))
                Fact(name: L("已开机"), value: d.boot > 0 ? Format.uptime(since: d.boot) : "–").frame(width: 104)
                    .help(d.boot > 0 ? L("启动于 \(Date(timeIntervalSince1970: Double(d.boot)).formatted(date: .abbreviated, time: .shortened))") : "")
            }
        }
        ProcessCard(model: model, tab: .cpu)
    }

    @ViewBuilder private var memory: some View {
        let m = model.memory, total = max(1, Double(m.total))
        Card {
            HStack(spacing: 14) {
                Ring(parts: [(Double(m.app) / total, Ink.blue), (Double(m.wired) / total, Ink.orange), (Double(m.compressed) / total, Ink.aqua)], value: Format.percent(Double(m.used) / total), caption: Format.bytes(m.used))
                VStack(spacing: 5) {
                    Row(dot: Ink.blue, name: L("App 内存"), value: Format.bytes(m.app))
                    Row(dot: Ink.orange, name: L("联动内存"), value: Format.bytes(m.wired))
                    Row(dot: Ink.aqua, name: L("压缩内存"), value: Format.bytes(m.compressed))
                    Row(dot: Ink.track, name: L("可用"), value: Format.bytes(m.available))
                    Row(name: L("其中缓存文件"), value: Format.bytes(m.cached))
                }
            }
        }
        HistoryCard(model: model, tab: .memory)
        Card {
            HStack(spacing: 18) {
                Meter(name: L("压力"), value: "\(Ink.levelName(Int(m.level))) \(Format.percent(m.pressure))", share: m.pressure, color: Ink.level(Int(m.level)), icon: Ink.levelIcon(Int(m.level)))
                Meter(name: L("交换区"), value: m.swapTotal > 0 ? String(format: "%.1f / %.0f GB", Double(m.swapUsed) / 1_073_741_824, Double(m.swapTotal) / 1_073_741_824) : L("未使用"), share: m.swapTotal > 0 ? Double(m.swapUsed) / Double(m.swapTotal) : 0, color: Ink.blue)
            }
            .padding(.vertical, 5)      // 这样下面正好列 12 个进程，不露半行
        }
        ProcessCard(model: model, tab: .memory)
    }
}

/// 内存偏紧时弹出的小卡片：说清是谁占的，并能当场结束。
struct AlertView: View {
    @ObservedObject var model: Model
    let open: () -> Void, close: () -> Void
    var body: some View {
        let m = model.memory, level = max(2, Int(m.level))
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: Ink.levelIcon(level)).foregroundStyle(Ink.level(level)).font(.system(size: 18))
                VStack(alignment: .leading, spacing: 1) {
                    Text(level >= 4 ? L("内存告急") : L("内存偏紧")).font(.system(size: 13, weight: .semibold))
                    Text(L("已用 \(Format.percent(Double(m.used) / Double(max(1, m.total))))，交换区 \(Format.bytes(m.swapUsed))")).font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit()
                }
                Spacer()
                Button { close() } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary).frame(width: 20, height: 20).background(Ink.track, in: Circle()) }.buttonStyle(.plain).help(L("关闭"))
            }
            let top = Array(model.sorted(by: .memory).prefix(3)), most = Double(top.first?.memory ?? 1)
            ScrollView { VStack(spacing: 2) { ForEach(top) { GroupRow(model: model, group: $0, tab: .memory, share: Double($0.memory) / most) } } }.scrollIndicators(.never).frame(height: model.expanded.isEmpty ? 78 : 200)
            Button(L("查看全部")) { open() }.controlSize(.small)
        }
        .padding(14).frame(width: 344)
    }
}

/// 与 @State 相同。新版 SDK 把 @State 做成了宏，只装 Command Line Tools 时用不了。
@propertyWrapper struct Local<Value>: DynamicProperty {
    private let state: State<Value>
    init(wrappedValue: Value) { state = State(initialValue: wrappedValue) }
    var wrappedValue: Value { get { state.wrappedValue } nonmutating set { state.wrappedValue = newValue } }
    var projectedValue: Binding<Value> { state.projectedValue }
}
