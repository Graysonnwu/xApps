import AppKit
import CoreWLAN
import SwiftUI
import SystemConfiguration

/// 历史曲线，旧的在前。每个时刻一排数，次序见 Series；没有数据是 NaN。
struct Track {
    private var data: [Float16] = []
    init() {}
    init(_ text: Substring) { let d = Data(base64Encoded: String(text)) ?? Data(); data = d.withUnsafeBytes { Array($0.bindMemory(to: Float16.self)) } }
    var count: Int { data.count / Series.count.rawValue }
    func callAsFunction(_ s: Series, _ i: Int) -> Double { Double(data[i * Series.count.rawValue + s.rawValue]) }
    func last(_ s: Series) -> Double { count > 0 ? self(s, count - 1) : .nan }
}

/// 进程号会被重复使用，加上启动时间才能认准一个进程。
struct ProcKey: Hashable { let pid: pid_t, started: UInt64 }

struct Proc: Identifiable, Equatable {
    let pid: pid_t, started: UInt64, name: String, bundle: String?, memory: UInt64
    var cpu: Double
    let mine: Bool
    var read = -1.0, write = -1.0, watts = -1.0        // 每秒字节；瓦。读不到时为 -1
    var down = 0.0, up = 0.0, proxy = false            // 只在“网络”页有
    var stir = 0.0                                     // 排序用：两项速度之和，或者瓦数
    var total = 0.0                                    // 一共多少字节：读写从它启动算起，收发从打开这一页算起
    var id: pid_t { pid }
    var key: ProcKey { ProcKey(pid: pid, started: started) }
}

struct ProcGroup: Identifiable, Equatable {
    let id: pid_t, name: String, bundle: String?, members: [Proc]
    var memory: UInt64 { members.reduce(0) { $0 + $1.memory } }
    var cpu: Double { sum(\.cpu) }
    var stir: Double { sum(\.stir) }
    var active: Bool { stir >= 100 }                  // 每秒不到 100 字节的，当它没在动
    var proxy: Bool { members.contains(where: \.proxy) }
    func sum(_ k: KeyPath<Proc, Double>) -> Double { members.reduce(0) { $0 + max(0, $1[keyPath: k]) } }
}

enum Tab: String, CaseIterable, Identifiable {
    case cpu, memory, disk, network, battery
    var id: String { rawValue }
    var watch: Watch { switch self { case .cpu: .CPU; case .memory: .memory; case .disk: .disk; case .network: .network; case .battery: .battery } }
    /// 页签上带着的数。
    var metric: Metric { switch self { case .cpu: .CPU; case .memory: .memory; case .disk: .free; case .network: .down; case .battery: .battery } }
    var title: String { switch self { case .cpu: "CPU"; case .memory: L("内存"); case .disk: L("硬盘"); case .network: L("网络"); case .battery: L("电池") } }
}

struct DiskInfo {
    struct Outside: Identifiable { let path: String, left: Double, total: Double; var id: String { path } }
    struct Part: Identifiable { let name: String, bytes: Double; var id: String { name } }
    var left = 0.0, total = 0.0, outside: [Outside] = [], parts: [Part] = []
}
struct NetInfo { var link = "", address = "", proxy = 0, traffic = Traffic() }

/// 面板显示的全部数据。采样在后台队列上做，只在面板可见时进行。
final class Model: ObservableObject {
    @Published var tab: Tab { didSet { arming = nil; expanded = []; UserDefaults.standard.set(tab.rawValue, forKey: "tab") } }      // 下次打开仍是上次看的那一页
    @Published var fine = Track()
    @Published var coarse = Track()
    @Published var values = [Double](repeating: .nan, count: Metric.count.rawValue)        // 此刻的各项数据，次序见 Metric
    @Published var cpu = CPUDetail()
    @Published var fans = Fans()
    @Published var memory = Memory()
    @Published var disk = DiskInfo()
    @Published var net = NetInfo()
    @Published var battery = Battery()
    @Published var health = ""                          // 与系统设置里的“最大容量”一致
    @Published var groups: [ProcGroup] = []
    @Published var expanded: Set<pid_t> = []
    @Published var arming: ProcKey?                     // 点了一次“结束”，等待确认
    @Published var ending: [ProcKey: Date] = [:]        // 已请求结束、还没退出的
    @Published var merged: Bool { didSet { UserDefaults.standard.set(merged, forKey: "merged"); regroup() } }
    @Published var longRange: Bool { didSet { UserDefaults.standard.set(longRange, forKey: "longRange") } }
    @Published var settings = false
    @Published var icon: Int { didSet { tell("icon", icon) } }
    @Published var interval: Int { didSet { tell("interval", interval) } }
    @Published var alert: Bool { didSet { tell("alert", alert) } }
    @Published var watch: UInt { didSet { tell("watch", watch); lines = Self.chosen(watch) } }        // 监视哪些，按位存，见 Watch
    @Published private(set) var lines: [Metric]         // 菜单栏上的两项
    @Published private(set) var listed: Tab?            // 名单里的速度是给哪一页算好的
    var settled: Bool { listed == page }
    var alerting = false                                // 弹的是内存提醒，不是整个面板

    private let queue = DispatchQueue(label: "app.xgauge.mac.sample", qos: .userInitiated)
    private var busy = false
    private var again = false
    private var waiting: (() -> Void)?                  // 正忙时来的那次，后面还要接着做的事
    private var shares = [Double](repeating: .nan, count: Metric.count.rawValue)
    private var smooth: [pid_t: (a: Double, b: Double)] = [:], weight = 0.0, flows: [pid_t: (down: UInt64, up: UInt64)] = [:], sampledAt = 0.0, stirring: Tab?, parts: [DiskInfo.Part]?          // 只在 queue 用
    private var raw: [Proc] = [], owners: [pid_t: pid_t] = [:]
    private var known: [pid_t: (started: UInt64, name: String, bundle: String?)] = [:]      // 只在 queue 用
    private var icons: [String: NSImage] = [:]            // 只在主线程用

    init() {
        let d = UserDefaults.standard
        d.register(defaults: ["merged": true, "alert": true, "icon": IconStyle.letters.rawValue, "interval": 2])
        icon = d.integer(forKey: "icon"); interval = d.integer(forKey: "interval")
        tab = Tab(rawValue: d.string(forKey: "tab") ?? "") ?? .memory
        watch = watch_mask(); lines = Self.chosen(watch_mask())
        merged = d.bool(forKey: "merged"); longRange = d.bool(forKey: "longRange"); alert = d.bool(forKey: "alert")
    }

    /// 存下设置并告诉后台。
    private func tell(_ key: String, _ value: Any) {
        UserDefaults.standard.set(value, forKey: key)
        UserDefaults.standard.synchronize()
        notify_post(XGAUGE_RELOAD)
    }

    private static func chosen(_ mask: UInt) -> [Metric] { var out: [Metric] = [.CPU, .memory]; chosen_metrics(mask, &out); return out }
    func choose(_ m: Metric, line i: Int) { tell("line\(i + 1)", m.rawValue); lines = Self.chosen(watch) }
    /// 能放进菜单栏的：还在监视的那些。没有风扇的电脑不列风扇。
    var choices: [Metric] { (0..<Metric.count.rawValue).compactMap(Metric.init(rawValue:)).filter { on(metric_watch($0)) && ($0 != .fan || Self.fanned) } }
    private static let fanned: Bool = { var f = Fans(); return sample_fans(&f) }()
    func on(_ w: Watch) -> Bool { watching(watch, w) }
    /// 至少留一项；GPU 和风扇放在 CPU 页里，单独留着没处看。
    func canTurnOff(_ w: Watch) -> Bool { watch & ~(1 << UInt(w.rawValue)) & ~(1 << UInt(Watch.GPU.rawValue)) != 0 }
    func toggle(_ w: Watch) { if watch >> UInt(w.rawValue) & 1 == 0 { watch |= 1 << UInt(w.rawValue) } else if canTurnOff(w) { watch &= ~(1 << UInt(w.rawValue)) } }

    var tabs: [Tab] { Tab.allCases.filter { on($0.watch) } }
    /// 正在看的那一页。上次看的那页可能已经关掉了。
    var page: Tab { alerting ? .memory : tabs.contains(tab) ? tab : tabs.first ?? .cpu }

    subscript(_ m: Metric) -> Double { values[m.rawValue] }
    func line(_ m: Metric) -> MenuLine { MenuLine(metric: m, value: self[m], share: shares[m.rawValue], tone: metric_tone(m, self[m], Int32(memory.level))) }

    func receive(now text: Substring) {
        let d = (Data(base64Encoded: String(text)) ?? Data()).withUnsafeBytes { Array($0.bindMemory(to: Double.self)) }, n = Metric.count.rawValue
        guard d.count == 2 * n else { return }
        shares = Array(d[n...]); values = Array(d[..<n])
    }

    /// 刚打开时先给出能立刻读到的，半秒后补全系统进程和各进程的 CPU。
    func warmUp() {
        sample(quick: true) { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.sample(quick: false) } }
    }

    func sample(quick: Bool, then: (() -> Void)? = nil) {
        guard !busy else { again = true; waiting = then ?? waiting; return }
        busy = true
        let page = page
        queue.async { [self] in
            var detail: CPUDetail?, fan = Fans(), mem = Memory(), disk: DiskInfo?, net: NetInfo?, cell: Battery?
            sample_memory(&mem)
            if let fake = getenv("XGAUGE_LEVEL") { mem.level = atoi(fake) }
            switch page {
            case .cpu: var d = CPUDetail(); sample_cpu_detail(&d); sample_fans(&fan); detail = d
            case .memory: break
            case .disk: disk = diskInfo()
            case .network: net = netInfo()
            case .battery: var b = Battery(); battery_detail(&b); cell = b
            }
            var list: UnsafeMutablePointer<ProcessSample>?
            let n = Int(sample_processes(quick || page != .cpu && page != .memory, &list))          // 系统进程只有 CPU 和内存读得到，别的页不必去问
            var procs: [Proc] = [], owner: [pid_t: pid_t] = [:]
            for i in 0..<n {
                let p = list![i]
                guard p.memory > 0 || p.cpu > 0 else { continue }
                let who = describe(p.pid, p.started)
                procs.append(Proc(pid: p.pid, started: p.started, name: who.name, bundle: who.bundle, memory: p.memory, cpu: p.cpu, mine: p.uid == getuid() && p.started > 0, read: p.read, write: p.write, watts: p.watts, total: Double(p.touched)))
                owner[p.pid] = p.responsible
                if p.responsible != p.pid { _ = describe(p.responsible, 0) }
            }
            free(list)
            let ready = stir(page, &procs, &owner)
            let alive = Set(owner.keys).union(owner.values)
            known = known.filter { alive.contains($0.key) }
            let names = known
            DispatchQueue.main.async { [self] in
                busy = false
                if let detail { cpu = detail; fans = fan }
                if let disk { self.disk = disk }
                if let net { self.net = net }
                if let cell { battery = cell; if health.isEmpty { health = "–"; readHealth() } }
                memory = mem; if ready { listed = page }; raw = procs; owners = owner; titles = names.mapValues { ($0.name, $0.bundle) }
                let alive = Set(procs.map(\.key))
                ending = ending.filter { alive.contains($0.key) }
                regroup()
                then?()
                if again { let next = waiting; again = false; waiting = nil; sample(quick: false, then: next) }
            }
        }
    }

    /// 面板收起来了：不再看谁在跑流量。
    func rest() { queue.async { [self] in flows_stop(); stirring = nil; parts = nil } }

    /// 换了一页，马上补上它要的数据；速度要隔一会儿才算得出，再补一次。
    func turn() { sample(quick: true) { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.sample(quick: false) } } }

    /// 硬盘、网络、电池三页：给每个程序补上速度，再取最近几秒的平均——瞬时值一会儿有一会儿没有，名次会乱跳。
    /// 返回算好了没有；刚打开、刚换页时还没有可比的上一次。
    private func stir(_ page: Tab, _ procs: inout [Proc], _ owner: inout [pid_t: pid_t]) -> Bool {
        let time = ProcessInfo.processInfo.systemUptime, gap = time - sampledAt, fresh = stirring != page
        sampledAt = time
        if fresh { stirring = page; flows = [:]; smooth = [:]; weight = 0 }
        if page == .network { attribute(gap, &procs, &owner) } else { flows_stop() }
        guard page != .cpu, page != .memory else { return true }
        guard gap > 0.05, gap < 15, !(fresh && page == .network) else { smooth = [:]; weight = 0; return false }
        let decay = pow(0.5, gap / 4)
        weight = weight * decay + gap
        var kept: [pid_t: (a: Double, b: Double)] = [:]
        for i in procs.indices {
            let p = procs[i], old = smooth[p.pid] ?? (0, 0), now = page == .disk ? (p.read, p.write) : page == .network ? (p.down, p.up) : (p.watts, p.cpu)
            let new = (a: old.a * decay + max(0, now.0) * gap, b: old.b * decay + max(0, now.1) * gap), a = new.a / weight, b = new.b / weight
            if a + b > 0 { kept[p.pid] = new }
            switch page {
            case .disk: procs[i].read = a; procs[i].write = b
            case .network: procs[i].down = a; procs[i].up = b
            default: procs[i].watts = a; if p.cpu >= 0 { procs[i].cpu = b }
            }
            procs[i].stir = page == .battery ? a : a + b
        }
        smooth = kept
        return true
    }

    /// 把流量记到各个程序头上。
    private func attribute(_ gap: Double, _ procs: inout [Proc], _ owner: inout [pid_t: pid_t]) {
        _ = flows_start()
        var list: UnsafeMutablePointer<Flow>?
        let n = Int(flows_read(&list)), index = Dictionary(uniqueKeysWithValues: procs.indices.map { (procs[$0].pid, $0) })
        for i in procs.indices { procs[i].total = 0 }
        var next: [pid_t: (down: UInt64, up: UInt64)] = [:]
        for i in 0..<n {
            let f = list![i], old = flows[f.pid] ?? (0, 0)
            next[f.pid] = (f.down, f.up)
            guard f.down + f.up > 0 else { continue }
            let k: Int
            if let known = index[f.pid] { k = known } else {
                // 系统的进程，或者已经跑完退出的
                let name = withUnsafeBytes(of: f.name) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }, who = describe(f.pid, 0, fallback: name)
                k = procs.count
                procs.append(Proc(pid: f.pid, started: 0, name: who.name, bundle: who.bundle, memory: 0, cpu: -1, mine: false))
                owner[f.pid] = f.owner
                if f.owner != f.pid { _ = describe(f.owner, 0, fallback: name) }
            }
            procs[k].proxy = f.proxy; procs[k].total = Double(f.down + f.up)
            if gap > 0.05 { procs[k].down = Double(f.down - min(f.down, old.down)) / gap; procs[k].up = Double(f.up - min(f.up, old.up)) / gap }
        }
        free(list)
        flows = next
    }

    // MARK: 各页自己的数据

    private func diskInfo() -> DiskInfo {
        var d = DiskInfo(), volumes = [Volume](repeating: Volume(), count: 8)
        disk_space(&d.left, &d.total)
        let count = Int(external_volumes(&volumes, 8))
        for v in volumes.prefix(count) { d.outside.append(.init(path: withUnsafeBytes(of: v.path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }, left: v.left, total: v.total)) }
        if parts == nil { parts = Space.parts() }
        d.parts = parts ?? []
        return d
    }

    private func netInfo() -> NetInfo {
        var n = NetInfo(proxy: Int(proxy_port()), traffic: network_traffic())
        guard let store = SCDynamicStoreCreate(nil, "xGauge" as CFString, nil, nil), let global = SCDynamicStoreCopyValue(store, "State:/Network/Global/IPv4" as CFString) as? [String: Any], let name = global["PrimaryInterface"] as? String else { return n }
        n.address = ((SCDynamicStoreCopyValue(store, "State:/Network/Interface/\(name)/IPv4" as CFString) as? [String: Any])?["Addresses"] as? [String])?.first ?? ""
        let kind = (SCNetworkInterfaceCopyAll() as? [SCNetworkInterface])?.first { SCNetworkInterfaceGetBSDName($0) as String? == name }
        n.link = kind.flatMap { SCNetworkInterfaceGetLocalizedDisplayName($0) as String? } ?? name
        if let wifi = CWWiFiClient.shared().interface(withName: name), wifi.rssiValue() < 0 {          // 网络名要定位权限才读得到，不为它弹窗
            let signal = wifi.rssiValue()
            n.link += "  " + (signal > -60 ? L("信号强") : signal > -72 ? L("信号一般") : L("信号弱")) + "  \(Int(wifi.transmitRate())) Mbps"
        }
        return n
    }

    /// 最大容量用系统自己算的那个数，免得和系统设置里的对不上。约 0.1 秒，每次启动只问一次。
    private func readHealth() {
        DispatchQueue.global(qos: .utility).async {
            let p = Process(), pipe = Pipe()
            p.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler"); p.arguments = ["SPPowerDataType", "-json"]; p.standardOutput = pipe; p.standardError = FileHandle.nullDevice
            guard (try? p.run()) != nil else { return }
            let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            let found = text.range(of: #"(?<="sppower_battery_health_maximum_capacity" : ")[0-9]+%"#, options: .regularExpression).map { String(text[$0]) }
            DispatchQueue.main.async { if let found { self.health = found } else if self.battery.health > 0 { self.health = Format.percent(self.battery.health) } }
        }
    }

    private var titles: [pid_t: (String, String?)] = [:]

    private func regroup() {
        let by: [pid_t: [Proc]] = merged ? Dictionary(grouping: raw) { owners[$0.pid] ?? $0.pid } : Dictionary(uniqueKeysWithValues: raw.map { ($0.pid, [$0]) })
        groups = by.map { key, members in
            let title = titles[key], biggest = members.max { $0.memory < $1.memory }!
            return ProcGroup(id: key, name: title?.0 ?? biggest.name, bundle: title?.1 ?? biggest.bundle, members: members)
        }
    }

    func sorted(by tab: Tab) -> [ProcGroup] {
        let list: [ProcGroup]
        switch tab {
        case .cpu: list = groups.sorted { ($0.cpu, $0.memory) > ($1.cpu, $1.memory) }
        case .memory: list = groups.sorted { $0.memory > $1.memory }
        case .disk, .network:
            // 正在读写、收发的在前，其余的按累计。代理转发的是别人的流量，排在最后
            guard settled else { return [] }
            list = groups.compactMap { g in let busy = g.members.filter { $0.total > 0 }; return busy.isEmpty ? nil : ProcGroup(id: g.id, name: g.name, bundle: g.bundle, members: busy) }
                .sorted { ($0.proxy ? 0 : 1, $0.active ? $0.stir : 0, $0.sum(\.total)) > ($1.proxy ? 0 : 1, $1.active ? $1.stir : 0, $1.sum(\.total)) }
        case .battery:
            guard settled else { return [] }
            list = groups.filter { $0.stir >= 0.0005 }.sorted { $0.stir > $1.stir }
        }
        return Array(list.prefix(30))
    }

    /// 名单里一行右边的两个数，以及底色条的长短按什么算。
    static func columns(_ tab: Tab, _ members: [Proc]) -> (minor: String, major: String, weight: Double) {
        func sum(_ k: KeyPath<Proc, Double>) -> Double { members.reduce(0) { $0 + max(0, $1[keyPath: k]) } }
        let cpu = members.allSatisfy { $0.cpu < 0 } ? "–" : Format.percent(sum(\.cpu), digits: 1), bytes = members.reduce(0) { $0 + $1.memory }, memory = bytes > 0 ? Format.bytes(bytes) : "–"
        func rate(_ mark: String, _ v: Double) -> String { mark + " " + (v < 1 ? "–" : Format.rate(v)) }
        return switch tab {
        case .cpu: (memory, cpu, sum(\.cpu))
        case .memory: (cpu, memory, Double(bytes))
        case .disk: (rate(L("读"), sum(\.read)), rate(L("写"), sum(\.write)), sum(\.stir) >= 100 ? sum(\.stir) : 0)
        case .network: (rate("↓", sum(\.down)), rate("↑", sum(\.up)), sum(\.stir) >= 100 ? sum(\.stir) : 0)
        case .battery: (cpu, Format.watts(sum(\.watts)), sum(\.watts))
        }
    }

    /// 进程的名字和所属 App：App 用本地化的名字，脚本带上脚本名。
    private func describe(_ pid: pid_t, _ started: UInt64, fallback: String? = nil) -> (name: String, bundle: String?) {
        if let k = known[pid], started == 0 || k.started == started { return (k.name, k.bundle) }
        var path = [CChar](repeating: 0, count: 4096), script = [CChar](repeating: 0, count: 256)
        guard process_describe(pid, &path, 4096, &script, 256) else {
            if let fallback { known[pid] = (started, fallback, nil) }
            return (fallback ?? L("进程 \(pid)"), nil)
        }
        let full = String(cString: path), extra = String(cString: script)
        var name = (full as NSString).lastPathComponent, bundle: String?
        if let end = full.range(of: ".app/") {
            bundle = String(full[..<end.lowerBound]) + ".app"
            // 主程序用本地化的名字，如“微信”
            if !full[end.upperBound...].contains(".app/"), full[end.upperBound...].hasPrefix("Contents/MacOS/"),
               let running = NSRunningApplication(processIdentifier: pid)?.localizedName, !running.isEmpty { name = running }
        }
        if !extra.isEmpty { name += " " + extra }
        known[pid] = (started, name, bundle)
        return (name, bundle)
    }

    /// 图标在用到时才取，且只在主线程取。
    func icon(_ bundle: String?) -> NSImage? {
        guard let bundle else { return nil }
        if icons[bundle] == nil { icons[bundle] = small(NSWorkspace.shared.icon(forFile: bundle)) }
        return icons[bundle]
    }

    /// 只留 16 点大小的一份，原图标各种尺寸加起来很占内存。
    private func small(_ icon: NSImage) -> NSImage? {
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 32, pixelsHigh: 32, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        icon.draw(in: NSRect(x: 0, y: 0, width: 32, height: 32))
        NSGraphicsContext.restoreGraphicsState()
        let image = NSImage(size: NSSize(width: 16, height: 16))
        image.addRepresentation(rep)
        return image
    }

    // MARK: 结束进程

    static let vital: Set<String> = ["loginwindow", "launchd", "Dock", "WindowServer", "kernel_task", "Finder", "访达", "程序坞"]
    func canEnd(_ p: Proc) -> Bool { p.mine && !Self.vital.contains(p.name) && p.pid != getpid() }

    /// 第一次点只是询问，第二次才真的结束。三秒后还在，再点就是强制结束。
    func end(_ p: Proc) {
        if let since = ending[p.key] {
            if Date().timeIntervalSince(since) > 3 { process_signal(p.pid, p.started, SIGKILL) }
        } else if arming == p.key {
            arming = nil
            ending[p.key] = Date()
            // App 走正常退出，会提示保存；其余的发结束信号
            if let app = NSRunningApplication(processIdentifier: p.pid), app.activationPolicy == .regular, process_alive(p.pid, p.started) { app.terminate() }
            else { process_signal(p.pid, p.started, SIGTERM) }
        } else {
            arming = p.key
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { if self.arming == p.key { self.arming = nil } }
        }
    }

    func endLabel(_ p: Proc) -> String {
        if let since = ending[p.key] { return Date().timeIntervalSince(since) > 3 ? L("强制结束") : L("正在结束") }
        return L("确认结束")
    }
}

enum Format {
    static func bytes(_ b: UInt64) -> String {
        let mb = Double(b) / 1_048_576
        return mb >= 1024 ? String(format: mb >= 10240 ? "%.1f GB" : "%.2f GB", mb / 1024) : String(format: "%.0f MB", mb)
    }
    /// 硬盘和网络按 1000 进位，和访达、系统设置一致。
    static func space(_ b: Double) -> String { b >= 1e12 ? String(format: "%.2f TB", b / 1e12) : b >= 1e11 ? String(format: "%.0f GB", b / 1e9) : b >= 1e9 ? String(format: "%.1f GB", b / 1e9) : b >= 1e6 ? String(format: b < 9.95e6 ? "%.1f MB" : "%.0f MB", b / 1e6) : String(format: "%.0f KB", ceil(b / 1e3)) }
    static func watts(_ w: Double) -> String { w >= 0.0995 ? String(format: "%.2f W", w) : String(format: "%.0f mW", w * 1000) }
    static func rate(_ b: Double) -> String { b.isNaN ? "–" : b < 999.5e3 ? String(format: "%.0f KB/s", (b / 1e3).rounded(b > 0 && b < 1e3 ? .up : .toNearestOrAwayFromZero)) : b < 999.5e6 ? String(format: b < 99.95e6 ? "%.1f MB/s" : "%.0f MB/s", b / 1e6) : String(format: "%.2f GB/s", b / 1e9) }
    static func percent(_ v: Double, digits: Int = 0) -> String { v.isNaN ? "–" : String(format: "%.\(digits)f%%", v * 100) }
    static func minutes(_ m: Int) -> String { m >= 60 ? L("\(m / 60) 小时 \(m % 60) 分") : L("\(m) 分") }
    static func cluster(_ i: Int, _ d: CPUDetail) -> String {
        let raw = withUnsafeBytes(of: d.name) { String(decoding: $0[(i * 24)..<(i * 24 + 24)].prefix { $0 != 0 }, as: UTF8.self) }
        return ["Super": L("超级核心"), "Performance": L("性能核心"), "Efficiency": L("能效核心")][raw] ?? (raw.isEmpty ? L("核心") : raw)
    }
    static func uptime(since boot: Int) -> String {
        let s = max(0, Int(Date().timeIntervalSince1970) - boot)
        return s >= 86400 ? L("\(s / 86400) 天 \(s % 86400 / 3600) 小时") : s >= 3600 ? L("\(s / 3600) 小时 \(s % 3600 / 60) 分") : L("\(s / 60) 分")
    }
}

/// C 里的定长数组在 Swift 里是元组，这里按下标取。
func element<T, E>(_ tuple: T, _ i: Int, as: E.Type) -> E { withUnsafeBytes(of: tuple) { $0.loadUnaligned(fromByteOffset: i * MemoryLayout<E>.stride, as: E.self) } }

/// 装了 xSpace 的话，借用它最近一次量的结果，说说硬盘上什么最占地方。这里只读，不自己去扫。
enum Space {
    static var app: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: "app.xspace.mac") }

    static func parts() -> [DiskInfo.Part] {
        struct Record: Decodable { let sizes: [String: UInt64] }
        let folder = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Application Support/xSpace/history")
        guard let last = (try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.filter({ $0.hasSuffix(".json") }).max(),
              let data = try? Data(contentsOf: folder.appending(path: last)), let sizes = (try? JSONDecoder().decode(Record.self, from: data))?.sizes else { return [] }
        // 个人文件夹拆开一层说，其余的按最上面一层
        let tops = sizes.filter { path, _ in path != "~" && (path.hasPrefix("~/") ? !path.dropFirst(2).contains("/") : sizes[(path as NSString).deletingLastPathComponent] == nil) }
        let ranked = tops.sorted { $0.value > $1.value }, everything = (sizes["~"] ?? 0) + tops.filter { !$0.key.hasPrefix("~/") }.reduce(0) { $0 + $1.value }
        let top = ranked.prefix(3).map { DiskInfo.Part(name: name($0.key), bytes: Double($0.value)) }, rest = Double(everything) - top.reduce(0) { $0 + $1.bytes }
        return top + (rest > 0 ? [.init(name: L("其他"), bytes: rest)] : [])
    }
    /// 自己对照着写，不去问系统：问这些文件夹的显示名，系统会以为要读里面的东西而弹窗。
    private static func name(_ path: String) -> String {
        ["~/Documents": L("文稿"), "~/Library": L("资源库"), "~/Downloads": L("下载文件夹"), "~/Desktop": L("桌面"), "~/Pictures": L("图片"), "~/Movies": L("影片"), "~/Music": L("音乐"), "/Applications": L("应用程序"), "交换文件": L("交换文件")][path] ?? (path.hasPrefix("~/") ? String(path.dropFirst(2)) : path)
    }
    /// 打开 xSpace 的清理页。它开着就叫到前面。
    static func open() {
        guard let app else { return }
        if let running = NSRunningApplication.runningApplications(withBundleIdentifier: "app.xspace.mac").first(where: { $0.activationPolicy == .regular }) {
            DistributedNotificationCenter.default().postNotificationName(.init("app.xspace.clean"), object: nil, userInfo: nil, deliverImmediately: true)
            running.activate(); return
        }
        let how = NSWorkspace.OpenConfiguration(); how.arguments = ["--clean"]; how.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: app, configuration: how)
    }
}
