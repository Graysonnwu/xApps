import SwiftUI

/// 固定顺序的颜色，深浅两套都验过色盲可分辨。系统、交换、看不到的是灰的。
func hue(_ slot: Int) -> Color {
    let all: [(Int, Int)] = [(0x257de0, 0x338ced), (0xf47230, 0xe76624), (0x00b894, 0x00a888), (0xf2a600, 0xd28e05), (0xee7fac, 0xe24d8b), (0x8a8a8f, 0x8a8a8f), (0xa9a9ae, 0x707076), (0xc9c9ce, 0x5a5a60)]
    func c(_ v: Int) -> NSColor { NSColor(srgbRed: Double(v >> 16 & 255) / 255, green: Double(v >> 8 & 255) / 255, blue: Double(v & 255) / 255, alpha: 1) }
    return Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? c(all[slot].1) : c(all[slot].0) })
}

struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View { content.padding(14).frame(maxWidth: .infinity, alignment: .leading).background(.primary.opacity(0.05), in: .rect(cornerRadius: 14)) }
}
final class Hover: ObservableObject { @Published var on = false }
struct Line<Content: View>: View {          // 能点的一行，鼠标停上去有底色
    var action: () -> Void
    @ViewBuilder var content: Content
    @StateObject private var hover = Hover()
    @Environment(\.isEnabled) private var enabled
    var body: some View { Button(action: action) { content.padding(.horizontal, 10).padding(.vertical, 7).background(.primary.opacity(hover.on && enabled ? 0.07 : 0), in: .rect(cornerRadius: 9)).contentShape(.rect) }.buttonStyle(.plain).onHover { hover.on = $0 } }
}

struct MainView: View {
    @ObservedObject var model: Model
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Head(model: model)
            if model.scan == nil { Welcome(model: model) } else {
                Picker("", selection: $model.tab) { ForEach(Model.Tab.allCases, id: \.self) { Text(L(.init($0.rawValue))).tag($0) } }.pickerStyle(.segmented).labelsHidden()
                ScrollView {
                    switch model.tab { case .home: Home(model: model); case .clean: Clean(model: model); case .change: Changes(model: model); case .big: Bigs(model: model); case .ai: AI(model: model) }
                }.scrollIndicators(.never)
            }
        }
        .padding([.horizontal, .bottom], 20).padding(.top, 6).frame(minWidth: 620, maxWidth: .infinity, minHeight: 560, maxHeight: .infinity, alignment: .top)
    }
}

struct Head: View {
    @ObservedObject var model: Model
    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 6) { Text(L("还剩")).font(.title3).foregroundStyle(.secondary); Text(Say.size(model.disk.free)).font(.system(size: 32, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(model.disk.free < UInt64(model.limit) * 1_000_000_000 ? AnyShapeStyle(.orange) : AnyShapeStyle(.primary)) }
                Text(L("这台 Mac 一共 \(Say.size(model.disk.total))")).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            ForEach(model.outside) { o in
                VStack(alignment: .trailing, spacing: 2) {
                    Label(o.name, systemImage: "externaldrive.fill").font(.callout.weight(.medium))
                    Text(L("剩 \(Say.size(o.free))，共 \(Say.size(o.total))")).font(.caption).foregroundStyle(.secondary)
                    if let m = model.moved, m.disk == o.name { Text(L("放着搬过去的 \(m.files.formatted()) 个文件")).font(.caption).foregroundStyle(.secondary) }
                }
            }
            if let m = model.moved, !model.outside.contains(where: { $0.name == m.disk }) { VStack(alignment: .trailing, spacing: 2) { Label(L("\(m.disk) 没接"), systemImage: "externaldrive").font(.callout.weight(.medium)); Text(L("上面有搬过去的 \(m.files.formatted()) 个文件")).font(.caption) }.foregroundStyle(.secondary) }
            if model.scanning, model.scan != nil { ProgressView().controlSize(.small).help(L("正在重新量")) }
            Menu {
                Toggle(L("每天量一次，空间不够时在菜单栏提醒"), isOn: Binding(get: { model.watch }, set: { _ in model.toggleWatch() }))
                Picker(L("低于多少算不够"), selection: $model.limit) { ForEach([10, 15, 20, 30, 50], id: \.self) { Text("\($0) GB").tag($0) } }.disabled(!model.watch)
                Divider()
                if !Place.full { Button(L("打开完全磁盘访问权限设置…")) { model.openRights() } }
                Button(L("重新量一遍"), systemImage: "arrow.clockwise") { model.start() }.disabled(model.scanning || model.cleaning != nil)
            } label: { Image(systemName: "ellipsis").frame(width: 28, height: 28).contentShape(.circle) }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).background(.primary.opacity(0.07), in: .circle).fixedSize().accessibilityLabel(L("更多"))
        }
    }
}

struct Welcome: View {
    @ObservedObject var model: Model
    var body: some View {
        VStack(spacing: 14) {
            if model.scanning { ProgressView(); Text(L("正在量，大约十几秒")).foregroundStyle(.secondary) } else {
                Text(L("先给一次权限")).font(.title2.weight(.semibold))
                Text(L("只看文件有多大，不看内容，也不联网。给了“完全磁盘访问权限”，微信、照片这些平时看不到的也能算进来，以后也不会再问。")).multilineTextAlignment(.center).foregroundStyle(.secondary).frame(maxWidth: 400)
                HStack(spacing: 10) { Button(L("先不给，直接量")) { model.start() }.help(L("系统会分别问文稿、桌面、下载")); Button(L("打开设置")) { model.openRights() }.buttonStyle(.borderedProminent) }.controlSize(.large).padding(.top, 4)
                Text(L("在列表里打开 xSpace 的开关，系统会让它重新打开一次。")).font(.caption).foregroundStyle(.tertiary)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct Home: View {
    @ObservedObject var model: Model
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Card {
                VStack(alignment: .leading, spacing: 12) {
                    GeometryReader { g in
                        // 空闲的一段照实画，剩下的宽度按各类的比例分
                        let parts = model.parts, sum = Double(max(1, parts.reduce(0) { $0 + $1.bytes })), room = max(0, g.size.width * (1 - Double(model.disk.free) / Double(max(1, model.disk.total))) - Double(parts.count) * 2)
                        HStack(spacing: 2) {
                            ForEach(parts) { p in Rectangle().fill(hue(p.slot)).frame(width: max(1, room * Double(p.bytes) / sum)).help("\(p.name) \(Say.size(p.bytes))") }
                            Rectangle().fill(.primary.opacity(0.08)).help(L("可用 \(Say.size(model.disk.free))"))
                        }
                    }.frame(height: 22).clipShape(.rect(cornerRadius: 6)).accessibilityHidden(true)
                    LazyVGrid(columns: [GridItem(spacing: 24), GridItem()], alignment: .leading, spacing: 8) {
                        ForEach(model.parts) { p in HStack(spacing: 7) { RoundedRectangle(cornerRadius: 3).fill(hue(p.slot)).frame(width: 10, height: 10); Text(p.name); Spacer(minLength: 4); Text(Say.size(p.bytes)).monospacedDigit().foregroundStyle(.secondary) }.help(why(p)).accessibilityElement(children: .combine) }
                    }
                    if !Place.full, let p = model.parts.first(where: { $0.slot == 7 }), p.bytes > 5_000_000_000 {
                        HStack { Text(L("看不到的 \(Say.size(p.bytes)) 多半是微信、照片这类 App 自己的数据。")).font(.callout).foregroundStyle(.secondary); Spacer(); Button(L("给权限")) { model.openRights() }.controlSize(.small) }
                    }
                }
            }
            Card {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 4) {
                        ForEach(Array(model.trail.enumerated()), id: \.offset) { i, p in
                            if i > 0 { Image(systemName: "chevron.right").font(.caption2.weight(.bold)).foregroundStyle(.tertiary) }
                            Button(p == "~" ? L("个人文件夹") : (p as NSString).lastPathComponent) { model.trail = Array(model.trail.prefix(i + 1)) }.buttonStyle(.plain).foregroundStyle(i == model.trail.count - 1 ? .primary : .secondary).fontWeight(i == model.trail.count - 1 ? .semibold : .regular).lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        Menu(L("换个地方")) { ForEach(Place.roots, id: \.self) { r in Button(r == Place.home ? L("个人文件夹") : r) { model.trail = [Place.short(r)] } } }.menuStyle(.button).controlSize(.small).fixedSize()
                        Button(L("在访达中显示"), systemImage: "folder") { model.reveal(model.trail.last ?? "~") }.labelStyle(.iconOnly).controlSize(.small).help(L("在访达中显示"))
                    }.padding(.horizontal, 10).padding(.bottom, 4)
                    if let n = model.here {
                        ForEach(n.kids.prefix(30).map { (path: (model.trail.last ?? "~") + "/" + $0.name, node: $0) }, id: \.path) { k in
                            Line { model.trail.append(k.path) } content: { bar(k.node.name, k.node.bytes, n.bytes, more: !k.node.kids.isEmpty) }.disabled(k.node.kids.isEmpty)
                        }
                        let rest = n.bytes - min(n.bytes, n.kids.prefix(30).reduce(0) { $0 + $1.bytes })
                        if rest >= 10_000_000 { bar(n.kids.isEmpty ? L("这里的文件") : L("零散的文件"), rest, n.bytes, more: false).padding(.horizontal, 10).padding(.vertical, 7) }
                    }
                }
            }
        }
    }
    private func bar(_ name: String, _ b: UInt64, _ all: UInt64, more: Bool) -> some View {
        HStack(spacing: 10) {
            Text(name).lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
            Capsule().fill(.primary.opacity(0.07)).frame(width: 150, height: 5).overlay(alignment: .leading) { Capsule().fill(hue(0)).frame(width: max(3, 150 * Double(b) / Double(max(1, all)))) }
            Text(Say.size(b)).monospacedDigit().foregroundStyle(.secondary).frame(width: 66, alignment: .trailing)
            Image(systemName: "chevron.right").font(.caption2.weight(.bold)).foregroundStyle(.tertiary).opacity(more ? 1 : 0)
        }
    }
    private func why(_ p: Part) -> String { switch p.slot { case 2: L("Codex、Claude、Antigravity 的对话、工作区和模型"); case 3: L("Homebrew、TeX Live、各种语言的工具和缓存"); case 6: L("内存不够用时系统借的硬盘，重启后会还回来"); case 7: Place.full ? L("系统自己的数据、其他用户，或者文件系统还没放出来的空间") : L("没有权限看的地方"); default: "" } }
}

struct Clean: View {
    @ObservedObject var model: Model
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Card {
                VStack(alignment: .leading, spacing: 2) {
                    if model.caches.isEmpty { Text(L("没有要清的缓存。")).foregroundStyle(.secondary) }
                    ForEach(model.caches, id: \.cache.id) { c in
                        let on = model.picked.contains(c.cache.id)
                        Line { if on { model.picked.remove(c.cache.id) } else { model.picked.insert(c.cache.id) } } content: {
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Image(systemName: on ? "checkmark.circle.fill" : "circle").foregroundStyle(on ? AnyShapeStyle(hue(0)) : AnyShapeStyle(.tertiary))
                                VStack(alignment: .leading, spacing: 2) { Text(c.cache.name); Text(c.busy.map { $0.isEmpty ? L("有程序正在用，先不动") : L("\($0) 正在运行，关掉后再清") } ?? c.cache.note).font(.caption).foregroundStyle(c.busy == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange)) }
                                Spacer(); Text(Say.size(c.bytes)).monospacedDigit().foregroundStyle(.secondary)
                            }
                        }.disabled(c.busy != nil || model.cleaning != nil || model.scanning).accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
            }
            HStack(spacing: 12) {
                Text(model.freed ?? L("这些都是缓存，删了会自己再长出来。")).font(.callout).foregroundStyle(.secondary); Spacer()
                if let c = model.cleaning { ProgressView().controlSize(.small); Text(L("正在清 \(c)")).font(.callout).foregroundStyle(.secondary) }
                Button(model.picked.isEmpty ? L("清理") : L("清理 \(Say.size(model.pickedBytes))")) { model.clean() }.buttonStyle(.borderedProminent).controlSize(.large).disabled(model.picked.isEmpty || model.cleaning != nil || model.scanning)
            }.padding(.horizontal, 4)
        }
    }
}

struct Changes: View {
    @ObservedObject var model: Model
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if model.days.isEmpty { Card { VStack(alignment: .leading, spacing: 4) { Text(L("今天是第一次记。")); Text(model.watch ? L("以后插着电时每天自动量一次，明天起这里会说哪些地方涨了。") : L("每打开一次记一次。想每天自动记，在右上角的菜单里打开。")).font(.callout).foregroundStyle(.secondary) } } } else {
                HStack { Text(L("对比")).foregroundStyle(.secondary); Picker("", selection: Binding(get: { model.since ?? "" }, set: { model.since = $0 })) { ForEach(model.days.reversed(), id: \.self) { Text($0).tag($0) } }.labelsHidden().fixedSize(); Spacer() }.padding(.horizontal, 4)
                Card {
                    VStack(alignment: .leading, spacing: 2) {
                        if model.changes.isEmpty { Text(L("没有超过 100 MB 的变化。")).foregroundStyle(.secondary) }
                        ForEach(model.changes.prefix(40)) { c in
                            Line { model.reveal(c.path.hasSuffix(Snapshot.rest) ? String(c.path.dropLast(Snapshot.rest.count)) : c.path) } content: {
                                row(c)
                            }.disabled(!c.path.hasPrefix("~") && !c.path.hasPrefix("/")).help(L("点一下在访达中显示"))
                        }
                    }
                }
            }
        }
    }
    private func row(_ c: Snapshot.Change) -> some View {
        let p = c.path as NSString, more = c.delta > 0
        let rest = Snapshot.rest, tail = p.lastPathComponent.hasSuffix(rest) ? rest : ""
        var name = String(p.lastPathComponent.dropLast(tail.count)), parent = p.deletingLastPathComponent, top = name
        while Int(top) != nil, parent.contains("/"), parent != "/" { top = (parent as NSString).lastPathComponent; name = top + "/" + name; parent = (parent as NSString).deletingLastPathComponent }          // “12”看不懂，写成“sessions/2026/12”
        name += tail; if c.path == Snapshot.swap { name = L("交换文件") }
        return HStack(spacing: 10) {
            Image(systemName: more ? "arrow.up" : "arrow.down").font(.caption.weight(.bold)).foregroundStyle(more ? Color.orange : Color.green).frame(width: 14)
            VStack(alignment: .leading, spacing: 1) {
                Text(name).lineLimit(1)
                if !parent.isEmpty { Text(parent).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) }
            }
            Spacer(minLength: 8)
            Text(more ? L("多了 \(Say.size(UInt64(abs(c.delta))))") : L("少了 \(Say.size(UInt64(abs(c.delta))))")).monospacedDigit()
            Text(L("现在 \(Say.size(c.after))")).font(.caption).foregroundStyle(.secondary).frame(width: 86, alignment: .trailing).monospacedDigit()
        }
    }
}

struct Bigs: View {
    @ObservedObject var model: Model
    var body: some View {
        let list = (model.scan?.bigs ?? []).filter { !model.gone.contains($0.path) }
        Card {
            VStack(alignment: .leading, spacing: 2) {
                if list.isEmpty { Text(L("没有超过 300 MB 的文件。")).foregroundStyle(.secondary) }
                if let n = model.note { Text(n).font(.callout).foregroundStyle(.orange).padding(.horizontal, 10).padding(.bottom, 4) }
                ForEach(list.prefix(80)) { b in
                    HStack(spacing: 8) {
                        Line { model.reveal(b.path) } content: {
                            VStack(alignment: .leading, spacing: 1) {
                                HStack(spacing: 6) { Text((b.path as NSString).lastPathComponent).lineLimit(1).truncationMode(.middle); if let k = kind(b.path) { Text(k).font(.caption2.weight(.medium)).padding(.horizontal, 5).padding(.vertical, 1).background(.orange.opacity(0.18), in: .capsule).foregroundStyle(.orange) } }
                                Text((Place.short(b.path) as NSString).deletingLastPathComponent + L("，\(Say.day(b.changed))改过")).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }.help(L("点一下在访达中显示"))
                        if model.asking == b.path { Button(L("取消")) { model.asking = nil }; Button(L("移到废纸篓")) { model.trash(b) }.buttonStyle(.borderedProminent).tint(.red) }
                        else if Model.deletable(b.path) { Button { model.asking = b.path } label: { Image(systemName: "trash") }.buttonStyle(.borderless).foregroundStyle(.secondary).help(L("移到废纸篓")).accessibilityLabel(L("将 \((b.path as NSString).lastPathComponent) 移到废纸篓")) }
                        Text(Say.size(b.bytes)).monospacedDigit().foregroundStyle(.secondary).frame(width: 62, alignment: .trailing).padding(.trailing, 6)
                    }.controlSize(.small)
                }
            }
        }
    }
    private func kind(_ p: String) -> String? { switch (p as NSString).pathExtension.lowercased() { case "dmg", "pkg", "iso", "xip": L("安装包"); case "zip", "7z", "rar", "gz", "xz", "zst", "tar": L("压缩包"); default: nil } }
}

struct AI: View {
    @ObservedObject var model: Model
    var body: some View {
        VStack(spacing: 10) {
            if model.topics.isEmpty { Card { Text(L("没有找到 AI 留下的大文件。")).foregroundStyle(.secondary) } }
            ForEach(model.topics) { t in
                Card {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline) { Text(t.name).fontWeight(.medium); Spacer(); Text(Say.size(t.bytes)).font(.title3.weight(.semibold)).monospacedDigit(); Button(L("在访达中显示"), systemImage: "folder") { model.reveal(t.path) }.labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(.secondary).help(L("在访达中显示")) }
                        Text(t.note).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        if t.months.count > 1 {
                            let top = Double(t.months.map(\.1).max() ?? 1)
                            HStack(alignment: .bottom, spacing: 8) {
                                ForEach(t.months, id: \.0) { m in VStack(spacing: 3) { Text(Say.size(m.1)).font(.system(size: 9)).foregroundStyle(.secondary).monospacedDigit(); UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4).fill(hue(2)).frame(height: max(2, 56 * Double(m.1) / top)); Text(Calendar.current.shortStandaloneMonthSymbols[(Int(m.0.suffix(2)) ?? 1) - 1]).font(.caption2).foregroundStyle(.secondary) }.frame(maxWidth: 64) }
                            }.padding(.top, 4)
                        }
                    }
                }
            }
        }
    }
}
