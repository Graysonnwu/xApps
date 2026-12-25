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
                Circle().trim(from: min(1, start), to: min(1, max(start, start + part.0 - (parts.count > 1 ? 0.008 : 0))))      // 段与段之间留缝
                    .stroke(part.1, style: StrokeStyle(lineWidth: 10)).rotationEffect(.degrees(-90))
            }
            VStack(spacing: 0) {
                Text(value).font(.system(size: 21, weight: .semibold, design: .rounded)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                Text(caption).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(width: 64)
        }
        .padding(5).frame(width: 92, height: 92)
    }
}

struct Row: View {
    var dot: Color?
    let name: String, value: String
    var body: some View {
        HStack(spacing: 6) {
            if let dot { RoundedRectangle(cornerRadius: 2).fill(dot).frame(width: 8, height: 8) }
            Text(name).foregroundStyle(.secondary).layoutPriority(1)
            Spacer(minLength: 4)
            Text(value).monospacedDigit().minimumScaleFactor(0.8)
        }
        .font(.system(size: 12)).lineLimit(1).fixedSize(horizontal: false, vertical: true)          // 高度不让压，否则字会跟着缩小
    }
}

struct Fact: View {
    let name: String, value: String
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(name).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
            Text(value).font(.system(size: 13, weight: .medium)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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

/// 与 @State 相同。新版 SDK 把 @State 做成了宏，只装 Command Line Tools 时用不了。
@propertyWrapper struct Local<Value>: DynamicProperty {
    private let state: State<Value>
    init(wrappedValue: Value) { state = State(initialValue: wrappedValue) }
    var wrappedValue: Value { get { state.wrappedValue } nonmutating set { state.wrappedValue = newValue } }
    var projectedValue: Binding<Value> { state.projectedValue }
}
