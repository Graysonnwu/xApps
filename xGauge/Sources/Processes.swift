import SwiftUI

/// 名单：谁占得最多。
struct ProcessCard: View {
    @ObservedObject var model: Model
    let tab: Tab
    var body: some View {
        let groups = model.sorted(by: tab), weights = groups.map { Model.columns(tab, $0.members).weight }, most = max(weights.max() ?? 0, .leastNonzeroMagnitude)
        Card {
            HStack {
                Text(title).font(.system(size: 12, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8).help(tab == .disk || tab == .battery ? L("系统自己的进程读不到，没列在里面") : "")
                Spacer(minLength: 4)
                Toggle(L("按 App 合并"), isOn: $model.merged).toggleStyle(.checkbox).controlSize(.small).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize()
            }
            GeometryReader { g in
                // 行高按能放下几行匀一匀，最后一行不露半截
                let rows = max(1, floor((g.size.height + 2) / 26)), height = (g.size.height + 2) / rows - 2
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(Array(groups.enumerated()), id: \.element.id) { i, group in GroupRow(model: model, group: group, tab: tab, share: weights[i] / most, height: height) }
                    }
                }
                .scrollIndicators(.never)
            }
            .overlay { if groups.isEmpty, model.settled { Text(empty).font(.system(size: 12)).foregroundStyle(.secondary) } }
            .frame(minHeight: 128, maxHeight: .infinity).padding(.horizontal, -6)
        }
    }

    private var title: String {
        switch tab {
        case .cpu: L("占用处理器最多")
        case .memory: L("占用内存最多")
        case .disk: L("读写硬盘最多的 App")
        case .network: L("用网络最多的 App")
        case .battery: L("处理器耗电最多的 App")
        }
    }
    private var empty: String { tab == .network ? L("这会儿没有 App 在用网络") : tab == .disk ? L("这会儿没有 App 在读写硬盘") : L("暂时没有数据") }
}

struct GroupRow: View {
    @ObservedObject var model: Model
    let group: ProcGroup, tab: Tab, share: Double
    var height = 24.0
    var body: some View {
        let single = group.members.count == 1, open = model.expanded.contains(group.id)
        VStack(spacing: 2) {
            ProcessRow(model: model, name: single && tab != .disk && tab != .network ? group.members[0].name : group.name, icon: model.icon(group.bundle), count: group.members.count, open: open, tab: tab, members: group.members, share: share, height: height)
                .contentShape(Rectangle())
                .onTapGesture { if !single { withAnimation(.easeOut(duration: 0.18)) { if open { model.expanded.remove(group.id) } else { model.expanded.insert(group.id) } } } }
            if open, !single {
                ForEach(group.members.map { ($0, Model.columns(tab, [$0]).weight) }.sorted { ($0.1, $0.0.total, $0.0.memory) > ($1.1, $1.0.total, $1.0.memory) }.prefix(12).map(\.0)) { p in
                    ProcessRow(model: model, name: p.name, icon: nil, count: 0, open: false, tab: tab, members: [p], share: 0, height: height).padding(.leading, 18)
                }
            }
        }
    }
}

struct ProcessRow: View {
    @ObservedObject var model: Model
    let name: String, icon: NSImage?, count: Int, open: Bool, tab: Tab, members: [Proc], share: Double, height: Double
    @Local private var hovering = false

    var body: some View {
        let proc = members.count == 1 ? members[0] : nil, busy = proc.map { model.arming == $0.key || model.ending[$0.key] != nil } ?? false
        HStack(spacing: 7) {
            if let icon { Image(nsImage: icon) } else if count > 0 { Image(systemName: "gearshape").font(.system(size: 11)).foregroundStyle(.secondary).frame(width: 16, height: 16) }
            Text(name).font(.system(size: 12)).lineLimit(1).truncationMode(.middle)
            if count > 1 {
                HStack(spacing: 2) { Text("\(count)").monospacedDigit(); Image(systemName: "chevron.right").font(.system(size: 7, weight: .bold)).rotationEffect(.degrees(open ? 90 : 0)) }
                    .font(.system(size: 10)).foregroundStyle(.secondary).padding(.horizontal, 5).padding(.vertical, 1).background(Ink.track, in: Capsule())
            }
            if tab == .network, members.contains(where: \.proxy) {
                Text(L("代理")).font(.system(size: 10)).foregroundStyle(.secondary).padding(.horizontal, 5).padding(.vertical, 1).background(Ink.track, in: Capsule()).fixedSize()
                    .help(L("它替别的 App 转发流量，那些流量已经算在各个 App 头上了"))
            }
            Spacer(minLength: 4)
            if let proc, busy || hovering, model.canEnd(proc) {
                if busy { Button(model.endLabel(proc)) { model.end(proc) }.buttonStyle(.plain).font(.system(size: 11, weight: .medium)).foregroundStyle(.white).padding(.horizontal, 8).padding(.vertical, 2).background(Ink.critical, in: Capsule()) }
                else { Button { model.end(proc) } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 13)).foregroundStyle(.secondary) }.buttonStyle(.plain).help(L("结束“\(name)”")) }
            }
            if !busy {
                let c = Model.columns(tab, members)
                if tab == .disk || tab == .network, c.weight == 0 {
                    Text(L("累计 \(Format.space(members.reduce(0) { $0 + $1.total }))")).foregroundStyle(.secondary).help(tab == .disk ? L("从它启动到现在一共读写的") : L("从打开这一页到现在一共收发的"))
                } else if tab == .disk || tab == .network {          // 两个数一样要紧，各占一栏
                    Text(c.minor).frame(width: 68, alignment: .trailing)
                    Text(c.major).frame(width: 68, alignment: .trailing)
                } else {
                    Text(c.minor).foregroundStyle(.tertiary)
                    Text(c.major).font(.system(size: 12, weight: .medium)).frame(minWidth: tab == .cpu ? 44 : 56, alignment: .trailing)
                }
            }
        }
        .font(.system(size: 11)).monospacedDigit().lineLimit(1)
        .padding(.horizontal, 6).frame(height: height)
        .background(alignment: .leading) {
            GeometryReader { g in RoundedRectangle(cornerRadius: 6).fill(Ink.blue.opacity(0.13)).frame(width: g.size.width * max(0, min(1, share))) }
        }
        .background(hovering ? Color.primary.opacity(0.06) : .clear, in: RoundedRectangle(cornerRadius: 6))
        .onHover { hovering = $0 }
        .accessibilityElement(children: .combine)
    }
}

