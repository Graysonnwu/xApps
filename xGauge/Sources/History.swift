import SwiftUI

/// 一条曲线画什么。
struct Trace {
    let series: Series, name: String, color: Color
    var stacked = false        // 叠在前一条上面
    var fill = 0.0
}

/// 历史曲线。鼠标移上去读某一刻的数值。
struct HistoryCard: View {
    enum Scale { case share, rate, watts }
    @ObservedObject var model: Model
    let title: String, label: String, scale: Scale, traces: [Trace]
    var levels = false          // 底下多画一条内存压力
    var switcher = true
    @Local private var hover: Double?
    private static let width = 296.0

    var body: some View {
        let track = model.longRange ? model.coarse : model.fine, capacity = model.longRange ? 360 : 300, step = model.longRange ? 30 : 2
        let index = hover.flatMap { h -> Int? in let i = Int((h * Double(capacity - 1)).rounded()) - (capacity - track.count); return (0..<track.count).contains(i) ? i : nil }
        let top = ceiling(track)
        Card {
            HStack(spacing: 10) {
                if let i = index {
                    // 读数时地方不够，先让开右边的切换
                    Text(ago((track.count - 1 - i) * step)).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).fixedSize()
                    ForEach(traces, id: \.series.rawValue) { key($0.color, $0.name + " " + text(track($0.series, i))) }
                    if levels, track(.level, i) > 1 { key(Ink.level(Int(track(.level, i))), Ink.levelName(Int(track(.level, i)))) }
                    Spacer(minLength: 0)
                } else {
                    if traces.count > 1 { ViewThatFits(in: .horizontal) { HStack(spacing: 10) { heading; legend }; HStack(spacing: 10) { legend } } } else { heading }
                    if levels { ForEach([2, 4], id: \.self) { l in if (0..<track.count).contains(where: { track(.level, $0) >= Double(l) && (l > 2 || track(.level, $0) < 4) }) { key(Ink.level(l), Ink.levelName(l)) } } }
                    Spacer(minLength: 0)
                    if switcher { Picker("", selection: $model.longRange) { Text(L("10 分")).tag(false); Text(L("3 小时")).tag(true) }.pickerStyle(.segmented).controlSize(.small).labelsHidden().fixedSize() }
                }
            }
            .frame(height: 20)
            Canvas { ctx, size in draw(ctx, size, track, capacity, index, top) }
                .frame(height: 64)
                .onContinuousHover { phase in if case .active(let p) = phase { hover = p.x / Self.width } else { hover = nil } }
                .accessibilityLabel(label)
        }
    }

    private var heading: some View { Text(title).font(.system(size: 12, weight: .medium)).lineLimit(1) }
    private var legend: some View { ForEach(traces, id: \.series.rawValue) { key($0.color, $0.name) } }

    private func key(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 4) { RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 7, height: 7); Text(text).font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.75) }
    }

    private func text(_ v: Double) -> String {
        switch scale {
        case .share: Format.percent(v)
        case .rate: Format.rate(v * 1e6)
        case .watts: v.isNaN ? "–" : String(format: "%.1f W", v)
        }
    }

    private func ago(_ s: Int) -> String { s < 4 ? L("现在") : s < 60 ? L("\(s) 秒前") : s < 3600 ? L("\(s / 60) 分钟前") : L("\(s / 3600) 小时 \(s % 3600 / 60) 分前") }

    /// 比例顶上就是 100%；速度和功耗没有满格，取刚好装得下的整数。
    private func ceiling(_ track: Track) -> Double {
        if scale == .share { return 1 }
        var most = scale == .rate ? 0.1 : 10.0
        for i in 0..<track.count { for t in traces where track(t.series, i) > most { most = track(t.series, i) } }
        let base = pow(10, floor(log10(most)))
        return [1, 2, 5, 10].map { $0 * base }.first { $0 >= most * 0.999 } ?? most
    }

    private func draw(_ ctx: GraphicsContext, _ size: CGSize, _ track: Track, _ capacity: Int, _ index: Int?, _ top: Double) {
        let height = size.height - (levels ? 6 : 0), n = track.count
        for y in [0.0, 0.5, 1.0] { ctx.fill(Path(CGRect(x: 0, y: (height - 1) * y, width: size.width, height: 0.5)), with: .color(.primary.opacity(y == 1 ? 0.2 : 0.1))) }
        let x = { (i: Int) in size.width * Double(capacity - n + i) / Double(capacity - 1) }, y = { (v: Double) in (height - 1) * (1 - min(1, v / top)) }
        var floors = [Double](repeating: 0, count: n), tops: [[Double]] = []
        for t in traces {
            if !t.stacked { floors = [Double](repeating: 0, count: n) }
            let values = (0..<n).map { track(t.series, $0) + floors[$0] }
            // 没有数据的地方断开，不连过去
            var i = 0
            while i < n {
                guard !values[i].isNaN else { i += 1; continue }
                var j = i
                while j < n, !values[j].isNaN { j += 1 }
                if j - i > 1 {
                    let edge = (i..<j).map { CGPoint(x: x($0), y: y(values[$0])) }
                    if t.fill > 0 { ctx.fill(Path { p in p.addLines(edge + (i..<j).reversed().map { CGPoint(x: x($0), y: y(floors[$0])) }); p.closeSubpath() }, with: .color(t.color.opacity(t.fill))) }
                    ctx.stroke(Path { $0.addLines(edge) }, with: .color(t.color), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
                }
                i = j
            }
            tops.append(values)
            floors = values
        }
        if levels {
            let w = size.width / Double(capacity - 1)
            for i in 0..<n where track(.level, i) > 1 { ctx.fill(Path(CGRect(x: x(i) - w / 2, y: size.height - 3, width: w + 0.5, height: 3)), with: .color(Ink.level(Int(track(.level, i))))) }
        }
        if scale != .share { ctx.draw(Text(scale == .rate ? Format.rate(top * 1e6).replacingOccurrences(of: ".0 ", with: " ") : String(format: "%.0f W", top)).font(.system(size: 9)).foregroundStyle(.secondary), at: CGPoint(x: 0, y: 2), anchor: .topLeading) }
        guard let i = index else { return }
        ctx.fill(Path(CGRect(x: x(i) - 0.5, y: 0, width: 1, height: height)), with: .color(.primary.opacity(0.4)))
        for (k, t) in traces.enumerated() where !tops[k][i].isNaN {
            let r = CGRect(x: x(i) - 3.5, y: y(tops[k][i]) - 3.5, width: 7, height: 7)
            ctx.fill(Path(ellipseIn: r.insetBy(dx: -1.5, dy: -1.5)), with: .color(Color(nsColor: .windowBackgroundColor)))
            ctx.fill(Path(ellipseIn: r), with: .color(t.color))
        }
    }
}
