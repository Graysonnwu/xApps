import AppKit
import SwiftUI

struct PanelView: View {
    @ObservedObject var model: Model

    var body: some View {
        VStack(spacing: 8) {
            if model.settings { SettingsView(model: model) } else {
                TabStrip(model: model)
                switch model.page {
                case .cpu: CPUPage(model: model)
                case .memory: MemoryPage(model: model)
                case .disk: DiskPage(model: model)
                case .network: NetworkPage(model: model)
                case .battery: BatteryPage(model: model)
                }
                ProcessCard(model: model, tab: model.page)
            }
        }
        // 各页一样高，切换时窗口不动；上面卡片少的页，下面的名单就列得多一些
        .padding(12).frame(width: 344, height: model.settings ? nil : 800)
        .onChange(of: model.page) { model.turn() }
    }
}

/// 顶上的一排页签，每个都带着此刻的数。
struct TabStrip: View {
    @ObservedObject var model: Model
    var body: some View {
        HStack(spacing: 4) {
            HStack(spacing: 2) {
                ForEach(model.tabs) { tab in
                    let chosen = tab == model.page, line = model.line(tab.metric), value = (tab == .network ? "↓" : "") + metric_text(tab.metric, line.value, true)
                    Button { model.tab = tab } label: {
                        VStack(spacing: 1) {
                            Text(tab.title).font(.system(size: 10)).foregroundStyle(chosen ? .primary : .secondary)
                            Text(value).font(.system(size: 13, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(line.tone > 1 ? AnyShapeStyle(Ink.critical) : line.tone > 0 ? AnyShapeStyle(Ink.warning) : AnyShapeStyle(.primary))
                        }
                        .lineLimit(1).minimumScaleFactor(0.75).padding(.horizontal, 2)
                        .frame(maxWidth: .infinity).frame(height: 36)
                        .background(chosen ? Color.primary.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 10))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityLabel(tab.title + " " + value).accessibilityAddTraits(chosen ? .isSelected : [])
                }
            }
            .padding(3).background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 13))
            Button { model.settings = true } label: { Image(systemName: "ellipsis").font(.system(size: 13, weight: .medium)).frame(width: 26, height: 42).contentShape(Rectangle()) }.buttonStyle(.plain).help(L("设置")).accessibilityLabel(L("设置"))
        }
    }
}

struct CPUPage: View {
    @ObservedObject var model: Model
    var body: some View {
        let user = max(0, model.fine.last(.user)), system = max(0, model.fine.last(.system)), d = model.cpu
        let user0 = user.isNaN ? 0 : user, system0 = system.isNaN ? 0 : system
        Card {
            HStack(spacing: 14) {
                Ring(parts: [(system0, Ink.orange), (user0, Ink.blue)], value: Format.percent(user0 + system0), caption: L("已用"))
                VStack(spacing: 5) {
                    Row(dot: Ink.blue, name: L("用户"), value: Format.percent(user0, digits: 1))
                    Row(dot: Ink.orange, name: L("系统"), value: Format.percent(system0, digits: 1))
                    Row(dot: Ink.track, name: L("闲置"), value: Format.percent(max(0, 1 - user0 - system0), digits: 1))
                    Row(name: L("温度"), value: d.celsius > 0 ? L("\(Int(d.celsius.rounded()))°C，最热 \(Int(d.hottest.rounded()))°C") : "–")
                    Row(name: L("频率"), value: d.GHz > 0 ? String(format: "%.2f GHz", d.GHz) : "–")
                }
            }
        }
        HistoryCard(model: model, title: L("历史"), label: L("处理器用量历史"), scale: .share, traces: [Trace(series: .system, name: L("系统"), color: Ink.orange, fill: 0.45), Trace(series: .user, name: L("用户"), color: Ink.blue, stacked: true, fill: 0.3)] + (model.on(.GPU) ? [Trace(series: .GPU, name: "GPU", color: Ink.aqua)] : []))
        CoresCard(cpu: d)
        if model.on(.GPU) {
            Card {
                HStack(spacing: 18) {
                    let gpu = model[.GPU]
                    Meter(name: "GPU", value: Format.percent(gpu), share: gpu.isNaN ? 0 : gpu, color: Ink.aqua)
                    ForEach(0..<Int(model.fans.count), id: \.self) { i in
                        let rpm = element(model.fans.rpm, i, as: Double.self), most = element(model.fans.most, i, as: Double.self)
                        Meter(name: model.fans.count > 1 ? L("风扇 \(i + 1)") : L("风扇"), value: rpm < 1 ? L("停转") : model.fans.count > 1 ? String(format: "%.0f", rpm) : L("\(Int(rpm.rounded())) 转/分"), share: most > 0 ? rpm / most : 0, color: Ink.blue)
                    }
                }
            }
        }
        Card {
            HStack(spacing: 8) {
                Fact(name: L("平均负载 1 / 5 / 15 分"), value: String(format: "%.2f  %.2f  %.2f", d.average.0, d.average.1, d.average.2))
                Fact(name: L("已开机"), value: d.boot > 0 ? Format.uptime(since: d.boot) : "–").frame(width: 104)
                    .help(d.boot > 0 ? L("启动于 \(Date(timeIntervalSince1970: Double(d.boot)).formatted(date: .abbreviated, time: .shortened))") : "")
            }
        }
    }
}

struct MemoryPage: View {
    @ObservedObject var model: Model
    var body: some View {
        let m = model.memory, total = max(1, Double(m.total)), level = Int(m.level)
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
        HistoryCard(model: model, title: L("历史"), label: L("内存用量历史"), scale: .share, traces: [Trace(series: .memory, name: L("已用"), color: Ink.blue, fill: 0.22)], levels: true)
        Card {
            HStack(spacing: 18) {
                Meter(name: L("压力"), value: "\(Ink.levelName(level)) \(Format.percent(m.pressure))", share: m.pressure, color: Ink.level(level), icon: Ink.levelIcon(level))
                Meter(name: L("交换区"), value: m.swapTotal > 0 ? String(format: "%.1f / %.0f GB", Double(m.swapUsed) / 1_073_741_824, Double(m.swapTotal) / 1_073_741_824) : L("未使用"), share: m.swapTotal > 0 ? Double(m.swapUsed) / Double(m.swapTotal) : 0, color: Ink.blue)
            }
        }
    }
}

struct DiskPage: View {
    @ObservedObject var model: Model
    var body: some View {
        let d = model.disk, used = max(0, d.total - d.left), tone = metric_tone(.free, d.left, 1), color = d.total == 0 || tone == 0 ? Ink.aqua : tone > 1 ? Ink.critical : Ink.warning
        Card {
            HStack(spacing: 14) {
                Ring(parts: [(d.total > 0 ? used / d.total : 0, color)], value: d.total > 0 ? Format.space(d.left) : "–", caption: L("可用"))
                VStack(spacing: 5) {
                    Row(dot: color, name: L("已用"), value: d.total > 0 ? Format.space(used) + "  " + Format.percent(used / d.total) : "–")
                    Row(dot: Ink.track, name: L("可用"), value: d.total > 0 ? Format.space(d.left) : "–")
                    Row(name: L("总共"), value: d.total > 0 ? Format.space(d.total) : "–")
                    Row(dot: Ink.blue, name: L("读取"), value: Format.rate(model[.read]))
                    Row(dot: Ink.orange, name: L("写入"), value: Format.rate(model[.write]))
                }
            }
        }
        HistoryCard(model: model, title: L("历史"), label: L("硬盘读写历史"), scale: .rate, traces: [Trace(series: .read, name: L("读取"), color: Ink.blue, fill: 0.18), Trace(series: .write, name: L("写入"), color: Ink.orange, fill: 0.18)])
        if !d.outside.isEmpty {
            Card {
                Text(L("外接硬盘的可用空间")).font(.system(size: 12, weight: .medium))
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 18), count: d.outside.count > 1 ? 2 : 1), spacing: 10) {
                    ForEach(d.outside.prefix(4)) { v in
                        Meter(name: (v.path as NSString).lastPathComponent, value: d.outside.count > 1 ? Format.space(v.left) : Format.space(v.left) + " / " + Format.space(v.total), share: 1 - v.left / max(1, v.total), color: Ink.aqua)
                    }
                }
            }
        }
        if Space.app != nil {
            Card {
                HStack {
                    Text(L("什么最占地方")).font(.system(size: 12, weight: .medium)).lineLimit(1)
                    Spacer(minLength: 4)
                    Button(L("打开 xSpace 清理")) { Space.open() }.controlSize(.small).fixedSize()
                }
                if d.parts.isEmpty { Text(L("在 xSpace 里量过一次后，这里会列出最大的几处")).font(.system(size: 11)).foregroundStyle(.secondary) }
                else { HStack(spacing: 8) { ForEach(d.parts) { Fact(name: $0.name, value: Format.space($0.bytes)) } } }
            }
        }
    }
}

struct NetworkPage: View {
    @ObservedObject var model: Model
    var body: some View {
        let n = model.net
        Card {
            HStack(spacing: 8) { speed(L("下载"), "arrow.down", Ink.blue, model[.down]); speed(L("上传"), "arrow.up", Ink.orange, model[.up]) }.padding(.bottom, 4)
            VStack(spacing: 5) {
                Row(name: L("连接"), value: n.link.isEmpty ? L("未连接") : n.link)
                Row(name: L("本机地址"), value: n.address.isEmpty ? "–" : n.address)
                if n.proxy > 0 { Row(name: L("系统代理"), value: L("本机端口 \(String(n.proxy))")) }
                Row(name: L("开机以来"), value: "↓ \(Format.space(Double(n.traffic.in)))   ↑ \(Format.space(Double(n.traffic.out)))")
            }
        }
        HistoryCard(model: model, title: L("历史"), label: L("网络速度历史"), scale: .rate, traces: [Trace(series: .down, name: L("下载"), color: Ink.blue, fill: 0.18), Trace(series: .up, name: L("上传"), color: Ink.orange, fill: 0.18)])
    }

    private func speed(_ name: String, _ symbol: String, _ color: Color, _ value: Double) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) { Image(systemName: symbol).font(.system(size: 9, weight: .bold)).foregroundStyle(color); Text(name).font(.system(size: 11)).foregroundStyle(.secondary) }
            Text(Format.rate(value)).font(.system(size: 21, weight: .semibold, design: .rounded)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
    }
}

struct BatteryPage: View {
    @ObservedObject var model: Model
    var body: some View {
        let b = model.battery, low = !b.external && b.level < 0.2, color = low ? (b.level < 0.1 ? Ink.critical : Ink.warning) : Ink.aqua, power = model[.power]
        Card {
            HStack(spacing: 14) {
                Ring(parts: [(b.level, color)], value: Format.percent(b.level), caption: b.charging ? L("充电中") : b.external ? (b.full ? L("已充满") : L("接着电源")) : L("用电池"))
                VStack(spacing: 5) {
                    if b.charging || !b.external { Row(name: b.charging ? L("充满还要") : L("还能用"), value: b.minutes > 0 ? Format.minutes(Int(b.minutes)) : L("计算中")) }
                    Row(name: L("最大容量"), value: model.health.isEmpty ? "–" : model.health)
                    Row(name: L("循环次数"), value: b.cycles > 0 ? L("\(Int(b.cycles)) 次") : "–")
                    Row(name: L("电池温度"), value: b.celsius > 0 ? String(format: "%.0f°C", b.celsius) : "–")
                    Row(name: L("充电器"), value: b.adapter > 0 ? "\(b.adapter) W" : L("没接"))
                }
            }
        }
        HistoryCard(model: model, title: L("整机功耗"), label: L("整机功耗历史"), scale: .watts, traces: [Trace(series: .power, name: L("功耗"), color: Ink.blue, fill: 0.22)])
        Card {
            HStack(spacing: 8) {
                Fact(name: L("整机功耗"), value: power.isNaN ? "–" : String(format: "%.1f W", power))
                Fact(name: L("从电源取电"), value: String(format: "%.1f W", b.external ? b.input : 0))
                Fact(name: b.flow < 0 || !b.external ? L("电池放电") : L("充进电池"), value: String(format: "%.1f W", abs(b.flow)))
            }
        }
        // 一直插着电时电量是一条直线，不占地方
        if !b.external || b.charging { HistoryCard(model: model, title: L("电量"), label: L("电量历史"), scale: .share, traces: [Trace(series: .battery, name: L("电量"), color: Ink.aqua, fill: 0.22)], switcher: false) }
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
                        .frame(height: 40)          // 不加动画：动画的每一帧都会把整个面板重排一遍
                        Text(GHz > 0 ? String(format: "%.2f GHz", GHz) : "–").font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary)
                    }
                    .frame(width: (296 - 16 * Double(cpu.clusters - 1)) * Double(members.count) / Double(max(1, cpu.cores)), alignment: .leading)
                }
            }
        }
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
            let top = Array(model.sorted(by: .memory).prefix(3)), most = Double(max(1, top.first?.memory ?? 1))
            ScrollView { VStack(spacing: 2) { ForEach(top) { GroupRow(model: model, group: $0, tab: .memory, share: Double($0.memory) / most) } } }.scrollIndicators(.never).frame(height: model.expanded.isEmpty ? 78 : 200)
            Button(L("查看全部")) { open() }.controlSize(.small)
        }
        .padding(14).frame(width: 344)
    }
}
