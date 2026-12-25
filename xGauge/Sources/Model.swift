import AppKit
import SwiftUI

struct Tick { var user = 0.0, system = 0.0, memory = 0.0, level = 1 }

/// 进程号会被重复使用，加上启动时间才能认准一个进程。
struct ProcKey: Hashable { let pid: pid_t, started: UInt64 }

struct Proc: Identifiable, Equatable {
    let pid: pid_t, started: UInt64, name: String, bundle: String?, memory: UInt64, cpu: Double, mine: Bool
    var id: pid_t { pid }
    var key: ProcKey { ProcKey(pid: pid, started: started) }
}

struct ProcGroup: Identifiable, Equatable {
    let id: pid_t, name: String, bundle: String?, members: [Proc]
    var memory: UInt64 { members.reduce(0) { $0 + $1.memory } }
    var cpu: Double { members.reduce(0) { $0 + max(0, $1.cpu) } }
}

enum Tab: String { case cpu, memory }

/// 面板显示的全部数据。采样在后台队列上做，只在面板可见时进行。
final class Model: ObservableObject {
    @Published var tab: Tab { didSet { arming = nil; expanded = []; UserDefaults.standard.set(tab.rawValue, forKey: "tab") } }      // 下次打开仍是上次看的那一页
    @Published var fine: [Tick] = []
    @Published var coarse: [Tick] = []
    @Published var cpu = CPUDetail()
    @Published var memory = Memory()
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

    private let queue = DispatchQueue(label: "app.xgauge.mac.sample", qos: .userInitiated)
    private var busy = false
    private var raw: [Proc] = [], owners: [pid_t: pid_t] = [:]
    private var known: [pid_t: (started: UInt64, name: String, bundle: String?)] = [:]      // 只在 queue 用
    private var icons: [String: NSImage] = [:]            // 只在主线程用

    init() {
        let d = UserDefaults.standard
        d.register(defaults: ["merged": true, "alert": true, "icon": IconStyle.letters.rawValue, "interval": 2])
        icon = d.integer(forKey: "icon"); interval = d.integer(forKey: "interval")
        tab = Tab(rawValue: d.string(forKey: "tab") ?? "") ?? .memory
        merged = d.bool(forKey: "merged"); longRange = d.bool(forKey: "longRange"); alert = d.bool(forKey: "alert")
    }

    /// 存下设置并告诉后台。
    private func tell(_ key: String, _ value: Any) {
        UserDefaults.standard.set(value, forKey: key)
        UserDefaults.standard.synchronize()
        notify_post(XGAUGE_RELOAD)
    }

    var now: Tick { fine.last ?? Tick() }

    func receive(history hex: Substring, long: Bool) {
        let bytes = Array(hex.utf8)
        func value(_ i: Int) -> Int { let h = { (c: UInt8) in Int(c < 58 ? c - 48 : c - 87) }; return h(bytes[i]) * 16 + h(bytes[i + 1]) }
        let points = stride(from: 0, to: bytes.count - 7, by: 8).map { i in
            Tick(user: Double(value(i)) / 250, system: Double(value(i + 2)) / 250, memory: Double(value(i + 4)) / 250, level: value(i + 6))
        }
        if long { coarse = points } else { fine = points }
    }

    /// 刚打开时先给出能立刻读到的，半秒后补全系统进程和各进程的 CPU。
    func warmUp() {
        sample(quick: true) { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.sample(quick: false) } }
    }

    func sample(quick: Bool, then: (() -> Void)? = nil) {
        guard !busy else { return }
        busy = true
        queue.async { [self] in
            var detail = CPUDetail(), mem = Memory()
            sample_cpu_detail(&detail)
            sample_memory(&mem)
            if let fake = getenv("XGAUGE_LEVEL") { mem.level = atoi(fake) }
            var list: UnsafeMutablePointer<ProcessSample>?
            let n = Int(sample_processes(quick, &list))
            var procs: [Proc] = [], owner: [pid_t: pid_t] = [:]
            for i in 0..<n {
                let p = list![i]
                guard p.memory > 0 || p.cpu > 0 else { continue }
                let who = describe(p.pid, p.started)
                procs.append(Proc(pid: p.pid, started: p.started, name: who.name, bundle: who.bundle, memory: p.memory, cpu: p.cpu, mine: p.uid == getuid() && p.started > 0))
                owner[p.pid] = p.responsible
                if p.responsible != p.pid { _ = describe(p.responsible, 0) }
            }
            free(list)
            let alive = Set(owner.keys).union(owner.values)
            known = known.filter { alive.contains($0.key) }
            let names = known
            DispatchQueue.main.async { [self] in
                busy = false
                cpu = detail; memory = mem; raw = procs; owners = owner; titles = names.mapValues { ($0.name, $0.bundle) }
                let alive = Set(procs.map(\.key))
                ending = ending.filter { alive.contains($0.key) }
                regroup()
                then?()
            }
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
        Array(groups.sorted { tab == .cpu ? ($0.cpu, $0.memory) > ($1.cpu, $1.memory) : $0.memory > $1.memory }.prefix(30))
    }

    /// 进程的名字和所属 App：App 用本地化的名字，脚本带上脚本名。
    private func describe(_ pid: pid_t, _ started: UInt64) -> (name: String, bundle: String?) {
        if let k = known[pid], started == 0 || k.started == started { return (k.name, k.bundle) }
        var path = [CChar](repeating: 0, count: 4096), script = [CChar](repeating: 0, count: 256)
        guard process_describe(pid, &path, 4096, &script, 256) else { return (L("进程 \(pid)"), nil) }
        let full = String(cString: path), extra = String(cString: script)
        var name = (full as NSString).lastPathComponent, bundle: String?
        if let end = full.range(of: ".app/") {
            bundle = String(full[..<end.lowerBound]) + ".app"
            // 主程序用本地化的名字，如“微信”
            if !full[end.upperBound...].contains(".app/"), full[end.upperBound...].hasPrefix("Contents/MacOS/"),
               let running = NSRunningApplication(processIdentifier: pid)?.localizedName { name = running }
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
    static func percent(_ v: Double, digits: Int = 0) -> String { String(format: "%.\(digits)f%%", v * 100) }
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
