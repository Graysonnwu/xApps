// 量一遍硬盘：每个文件夹多大、有哪些大文件。只看大小，不读内容。
import Foundation

final class Node {
    let name: String
    var bytes: UInt64 = 0, kids: [Node] = [], own: UInt64 = 0          // own 是直接放在这里的文件
    init(_ name: String) { self.name = name }
    func at(_ path: some StringProtocol) -> Node? { var n = self; for p in path.split(separator: "/") { guard let k = n.kids.first(where: { $0.name == p }) else { return nil }; n = k }; return n }
}
struct Big: Identifiable { let path: String, bytes: UInt64, changed: Double; var id: String { path } }

enum Place {
    static let env = ProcessInfo.processInfo.environment
    static let testing = env.keys.contains { $0.hasPrefix("XSPACE_") }
    static let home = env["XSPACE_HOME"] ?? NSHomeDirectory()
    static let store = URL(fileURLWithPath: env["XSPACE_STORE"] ?? NSHomeDirectory() + "/Library/Application Support/xSpace", isDirectory: true)
    static func full(_ p: String) -> String { p == "~" || p.hasPrefix("~/") ? home + p.dropFirst() : p }
    static func short(_ p: String) -> String { p == home ? "~" : p.hasPrefix(home + "/") ? "~" + p.dropFirst(home.count) : p }
    /// 要量的地方。
    static var roots: [String] { env["XSPACE_HOME"] != nil ? [home] : [home, "/Applications", "/Library", "/opt", "/usr/local", "/private/var/folders", "/private/tmp", "/Users/Shared"] }
    /// 有没有“完全磁盘访问权限”。这个文件只有给了才读得到，没给时安静地失败，不弹窗。
    static let full = env["XSPACE_HOME"] == nil && { let f = open("/Library/Application Support/com.apple.TCC/TCC.db", O_RDONLY); if f >= 0 { close(f) }; return f >= 0 }()
    static let skipped = full ? [] : guarded
    /// 系统会弹窗问、或者根本不让看的地方：别的 App 的数据、照片、邮件、iCloud。直接跳过，算进“看不到的”。
    static let guarded: Set<String> = Set(["Containers", "Group Containers", "Mobile Documents", "CloudStorage", "Mail", "Messages", "Safari", "Calendars", "HomeKit", "Photos", "Biome", "Suggestions", "Daemon Containers", "Application Support/AddressBook", "Application Support/CallHistoryDB", "Application Support/com.apple.TCC", "Application Support/MobileSync", "Application Support/FileProvider"].map { home + "/Library/" + $0 } + [home + "/Music/Music", home + "/Pictures/Photos Library.photoslibrary"])
}

/// 内置盘上各块的大小，来自文件系统自己的账，不用权限。
struct Disk {
    var total: UInt64 = 0, free: UInt64 = 0, system: UInt64 = 0, swap: UInt64 = 0, data: UInt64 = 0
    static func now() -> Disk {
        var s = statfs(), d = Disk()
        guard statfs("/System/Volumes/Data", &s) == 0 else { return d }
        d.total = s.f_blocks * UInt64(s.f_bsize); d.free = Place.env["XSPACE_FREE"].flatMap(UInt64.init) ?? s.f_bavail * UInt64(s.f_bsize)
        d.data = volume_used("/System/Volumes/Data"); d.swap = volume_used("/System/Volumes/VM")
        if d.data > 0 { d.system = d.total - min(d.total, s.f_bfree * UInt64(s.f_bsize) + d.data + d.swap) }          // 系统、启动、恢复几个宗卷
        return d
    }
}

final class Scan {
    static let small: UInt64 = 10 << 20, big: UInt64 = 300 << 20
    private(set) var tops: [(path: String, node: Node)] = [], bigs: [Big] = [], denied: [String] = [], files = 0, took = 0.0
    var bytes: UInt64 { tops.reduce(0) { $0 + $1.node.bytes } }
    private let lock = NSLock()

    func node(_ path: String) -> Node? {
        let p = Place.full(path)
        guard let t = tops.filter({ p == $0.path || p.hasPrefix($0.path + "/") }).max(by: { $0.path.count < $1.path.count }) else { return nil }
        return t.node.at(p.dropFirst(t.path.count))
    }
    func size(_ paths: String...) -> UInt64 { paths.reduce(0) { $0 + (node($1)?.bytes ?? 0) } }

    /// 先把上面几层一层层列出来，下面的分给几个线程一起量，再从下往上加。
    func run(workers: Int = 6) {
        let start = Date()
        tops = Place.roots.filter { FileManager.default.fileExists(atPath: $0) }.map { ($0, Node(($0 as NSString).lastPathComponent)) }
        var level = tops.map { ($0.path, $0.node) }, order: [Node] = [], jobs: [(String, Node)] = []
        for depth in 0..<5 {
            var next: [(String, Node)] = []
            for (path, node) in level { order.append(node); next += list(path, node, count: &files) }
            if depth == 4 { jobs = next } else { level = next }
        }
        let turn = Turn(jobs.count)
        DispatchQueue.concurrentPerform(iterations: workers) { _ in
            var count = 0
            while let i = turn.next() { autoreleasepool { deep(jobs[i].0, jobs[i].1, &count) } }
            lock.withLock { files += count }
        }
        for n in order.reversed() { n.bytes = n.own + n.kids.reduce(0) { $0 + $1.bytes } }
        for n in order { n.kids = n.kids.filter { $0.bytes >= Self.small }.sorted { $0.bytes > $1.bytes } }
        bigs.sort { $0.bytes > $1.bytes }; took = Date().timeIntervalSince(start)
    }
    private final class Turn { private var i = 0; private let n: Int, lock = NSLock(); init(_ n: Int) { self.n = n }; func next() -> Int? { lock.withLock { i < n ? { i += 1; return i - 1 }() : nil } } }

    private func deep(_ path: String, _ node: Node, _ count: inout Int) {
        for (p, k) in list(path, node, count: &count) { deep(p, k, &count) }
        node.bytes = node.own + node.kids.reduce(0) { $0 + $1.bytes }
        node.kids = node.kids.count > 0 ? node.kids.filter { $0.bytes >= Self.small }.sorted { $0.bytes > $1.bytes } : []
    }

    private final class Bag { var path = "", own: UInt64 = 0, count = 0, dirs: [(String, Node)] = [], bigs: [Big] = [] }
    private func list(_ path: String, _ node: Node, count: inout Int) -> [(String, Node)] {
        let bag = Bag(); bag.path = path
        let code = list_folder(path, Unmanaged.passUnretained(bag).toOpaque()) { e, c in
            let bag = Unmanaged<Bag>.fromOpaque(c!).takeUnretainedValue(), e = e!.pointee, name = String(cString: e.name)
            if e.dir {          // 挂在里面的别的盘不算
                let p = bag.path + "/" + name
                if !e.mount, !Place.skipped.contains(p) { bag.dirs.append((p, Node(name))) }
                return
            }
            bag.count += 1
            bag.own += e.bytes / UInt64(max(1, e.links))          // 硬链接：同一份内容有好几个名字，几处平摊，加起来正好一份
            if e.bytes >= Scan.big { bag.bigs.append(Big(path: bag.path + "/" + name, bytes: e.bytes, changed: Double(e.changed))) }
        }
        if !bag.bigs.isEmpty || code == EPERM {
            lock.withLock {
                bigs += bag.bigs
                if code == EPERM { denied.append(path) }          // EPERM 是没给权限；EACCES 是本来就不归自己
            }
        }
        node.own = bag.own; node.kids = bag.dirs.map(\.1); count += bag.count
        return bag.dirs
    }
}

/// 每天记一次各文件夹的大小，用来看涨了什么。
struct Snapshot: Codable {
    var at: Double, free: UInt64, full: Bool?, sizes: [String: UInt64]
    static var folder: URL { Place.store.appending(path: "history") }
    private static let day: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; return f }()

    init(_ scan: Scan, disk: Disk, at: Double = Date().timeIntervalSince1970) {
        self.at = at; free = disk.free; full = Place.full; sizes = [:]
        func walk(_ n: Node, _ path: String, _ depth: Int) { guard n.bytes >= 20 << 20, depth < 8 else { return }; sizes[path] = n.bytes; for k in n.kids { walk(k, path + "/" + k.name, depth + 1) } }
        for t in scan.tops { walk(t.node, Place.short(t.path), 0) }
        sizes[Self.swap] = disk.swap
    }
    func save() throws {
        try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: Self.folder.appending(path: Self.name(at) + ".json"), options: .atomic)
        // 最近五周每天都留，再早的每月留一份
        var months: Set<String> = []
        for d in Self.days() { let old = at - (Self.day.date(from: d)?.timeIntervalSince1970 ?? at) > 35 * 86400; if old, !months.insert(String(d.prefix(7))).inserted { try? FileManager.default.removeItem(at: Self.folder.appending(path: d + ".json")) } }
    }
    static func name(_ t: Double) -> String { day.string(from: Date(timeIntervalSince1970: t)) }
    static func days() -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasSuffix(".json") }.map { String($0.dropLast(5)) }.filter { day.date(from: $0) != nil }.sorted() }
    static func load(_ day: String) -> Snapshot? { (try? Data(contentsOf: folder.appending(path: day + ".json"))).flatMap { try? JSONDecoder().decode(Snapshot.self, from: $0) } }

    static let swap = "交换文件"          // 存进记录里的名字，不随语言变
    static let rest = L("（其余）")
    struct Change: Identifiable { let path: String, before: UInt64, after: UInt64; var id: String { path }; var delta: Int64 { Int64(after) - Int64(before) } }
    /// 变了的地方，尽量说到具体的那一层：里面已经说过的从上层扣掉，上层剩下的变化还够大才再说一次。
    /// 要把整棵树走完，不能看上层没变就停：一边涨十个 G 一边删十个 G，上层看着是没变的。
    func changes(since old: Snapshot, atLeast: Int64 = 100_000_000) -> [Change] {
        let every = Set(sizes.keys).union(old.sizes.keys); var kids: [String: [String]] = [:], tops: [String] = [], out: [Change] = []
        for p in every { if let i = p.lastIndex(of: "/"), i > p.startIndex, every.contains(String(p[..<i])) { kids[String(p[..<i]), default: []].append(p) } else { tops.append(p) } }
        func size(_ s: Snapshot, _ p: String) -> Int64 { Int64(clamping: s.sizes[p] ?? 0) }
        /// 返回这棵树里已经说过的，前后各多大。
        func go(_ p: String) -> (Int64, Int64) {
            let said = (kids[p] ?? []).map(go).reduce((0, 0)) { ($0.0 + $1.0, $0.1 + $1.1) }, before = size(old, p) - said.0, after = size(self, p) - said.1
            guard abs(after - before) >= atLeast else { return said }
            out.append(Change(path: said == (0, 0) ? p : p + Self.rest, before: UInt64(max(0, before)), after: UInt64(max(0, after))))
            return (size(old, p), size(self, p))
        }
        tops.forEach { _ = go($0) }
        // 两次的权限不一样：以前看不到的地方不是“涨出来的”，连同它们的上层一起不说
        if (full ?? false) != (old.full ?? false) { let g = Place.guarded.map(Place.short); out.removeAll { c in let p = c.path.hasSuffix(Self.rest) ? String(c.path.dropLast(Self.rest.count)) : c.path; return g.contains { p == $0 || p.hasPrefix($0 + "/") || $0.hasPrefix(p + "/") } } }
        return out.sorted { abs($0.delta) > abs($1.delta) }
    }
}
