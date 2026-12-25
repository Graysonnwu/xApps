import AppKit
import Combine

enum Say {
    static func size(_ b: UInt64) -> String { let g = Double(b) / 1e9; return g >= 100 ? "\(Int(g.rounded())) GB" : g >= 1 ? String(format: "%.1f GB", g) : b >= 1_000_000 ? "\(Int((Double(b) / 1e6).rounded())) MB" : b == 0 ? "0" : L("不到 1 MB") }
    static func day(_ t: Double) -> String { let d = Date(timeIntervalSince1970: t); return Calendar.current.isDateInToday(d) ? L("今天") : Calendar.current.isDateInYesterday(d) ? L("昨天") : d.formatted(Calendar.current.isDate(d, equalTo: .now, toGranularity: .year) ? .dateTime.month().day() : .dateTime.year().month().day()) }
}

struct Part: Identifiable { let name: String, bytes: UInt64, slot: Int, path: String?; var id: String { name } }          // slot 是固定的颜色号
struct Outside: Identifiable { let name: String, path: String, free: UInt64, total: UInt64; var id: String { path } }
struct Topic: Identifiable { let name: String, bytes: UInt64, note: String, path: String, months: [(String, UInt64)]; var id: String { name } }

final class Model: ObservableObject {
    enum Tab: String, CaseIterable { case home = "总览", clean = "清理", change = "变化", big = "大文件", ai = "AI" }
    @Published var tab = Tab.home
    @Published var disk = Disk.now()
    @Published var scan: Scan?
    @Published var scanning = false
    @Published var trail: [String] = []          // 正在看哪个文件夹
    @Published var caches: [(cache: Cache, bytes: UInt64, busy: String?)] = []
    @Published var picked: Set<String> = []
    @Published var cleaning: String?
    @Published var freed: String?
    @Published var days: [String] = []
    @Published var since: String? { didSet { compare() } }
    @Published var changes: [Snapshot.Change] = []
    @Published var outside: [Outside] = []
    @Published var moved: (disk: String, files: Int)?
    @Published var topics: [Topic] = []
    @Published var asking: String?               // 正在确认要不要丢进废纸篓的大文件
    @Published var gone: Set<String> = []
    @Published var watch = Autostart.isEnabled
    @Published var limit = Options.limit { didSet { Options.limit = limit } }
    @Published var note: String?                 // 没做成时说一声
    private var today: Snapshot?, measured = Disk()          // measured：量的那一刻的账，总览里的分块要和它对得上
    /// 只有自动截图时才跳过说明页。别的测试开关不能跳：真目录一量，系统就会弹窗问权限。
    var first: Bool { !Options.asked && Place.env["XSPACE_SHOT"] == nil }

    init() { refresh(); NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in self?.refresh() } }
    /// 不用量就知道的：剩多少、接了哪些盘。
    func refresh() {
        disk = .now(); watch = Autostart.isEnabled
        if !caches.isEmpty, !scanning, cleaning == nil {          // 关掉浏览器再切回来，就该能勾了
            let list = caches.map(\.cache)
            DispatchQueue.global(qos: .utility).async { let run = Cache.running(), busy = Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0.busy(run)) }); DispatchQueue.main.async { guard !self.scanning, self.cleaning == nil else { return }; self.caches = self.caches.map { ($0.cache, $0.bytes, busy[$0.cache.id] ?? nil) }; self.picked = self.picked.filter { (busy[$0] ?? nil) == nil } } }
        }
        outside = (FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: .skipHiddenVolumes) ?? []).filter { $0.path.hasPrefix("/Volumes/") }.compactMap { u in
            var s = statfs(); guard statfs(u.path, &s) == 0, s.f_flags & UInt32(MNT_RDONLY) == 0, s.f_flags & UInt32(MNT_LOCAL) != 0 else { return nil }
            return Outside(name: u.lastPathComponent, path: u.path, free: s.f_bavail * UInt64(s.f_bsize), total: s.f_blocks * UInt64(s.f_bsize))
        }
        DispatchQueue.global(qos: .utility).async {
            guard let list = UserDefaults.standard.string(forKey: "movedIndex"), let d = FileManager.default.contents(atPath: Place.full(list)), let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any], let name = o["diskName"] as? String, let n = o["assetCount"] as? Int, n > 0 else { DispatchQueue.main.async { self.moved = nil }; return }
            DispatchQueue.main.async { self.moved = (name, n) }
        }
    }
    func start(after cleaned: String? = nil, from before: UInt64 = 0) {
        guard !scanning, cleaning == nil else { return }
        scanning = true; freed = cleaned; gone = []; asking = nil; note = nil
        DispatchQueue.global(qos: .userInitiated).async {
            let s = Scan(); s.run(); let d = Disk.now(), shot = Snapshot(s, disk: d); try? shot.save(); let old = Snapshot.days().filter { $0 < Snapshot.name(shot.at) }
            let run = Cache.running(), c = Cache.all.map { ($0, $0.measure(), $0.busy(run)) }.filter { $0.1 >= 1_000_000 }.sorted { $0.1 > $1.1 }, t = Self.topics(s)
            DispatchQueue.main.async {
                if self.first { Options.asked = true; if !self.watch { self.toggleWatch() } }          // 头一次量完，低空间提醒默认打开
                // 有的缓存和项目共用同一份数据，删了不一定真腾出来，所以报实际多了多少
                if let cleaned { self.freed = cleaned + (d.free > before + 1_000_000 ? L("，可用空间多了 \(Say.size(d.free - before))") : L("，可用空间还没变，可能要等系统放手")) }
                self.scan = s; self.disk = d; self.measured = d; self.today = shot; self.caches = c; self.topics = t; self.days = old
                self.picked = cleaned != nil ? [] : Set(c.filter { $0.0.usual && $0.2 == nil }.map(\.0.id)); if self.trail.isEmpty || s.node(self.trail.last!) == nil { self.trail = ["~"] }
                self.since = self.since.flatMap { old.contains($0) ? $0 : nil } ?? old.last; self.scanning = false
            }
        }
    }
    private func compare() {
        guard let since, let today else { changes = []; return }
        DispatchQueue.global(qos: .userInitiated).async { let c = Snapshot.load(since).map { today.changes(since: $0) } ?? []; DispatchQueue.main.async { if self.since == since, self.today?.at == today.at { self.changes = c } } }
    }

    // MARK: 总览

    static let ai = ["~/.codex", "~/.claude", "~/.gemini", "~/.antigravity_cockpit", "~/.antigravity", "~/Library/Application Support/Claude", "~/Library/Application Support/Codex", "~/Library/Application Support/Antigravity", "~/.ollama", "~/.cache/huggingface", "~/.lmstudio"]
    var parts: [Part] {
        guard let s = scan else { return [] }
        let apps = s.size("/Applications", "~/Applications"), docs = s.size("~/Documents", "~/Desktop", "~/Downloads", "~/Pictures", "~/Movies", "~/Music"), ai = Self.ai.reduce(0) { $0 + s.size($1) }, dev = s.size("/opt", "/usr/local", "/Library/Developer", "~/Library/Developer", "~/go", "~/.cargo", "~/.rustup", "~/.npm", "~/.cache") - s.size("~/.cache/huggingface"), hidden = measured.data > s.bytes ? measured.data - s.bytes : 0
        let rest = s.bytes > apps + docs + ai + dev ? s.bytes - apps - docs - ai - dev : 0
        return [Part(name: L("文稿、下载等"), bytes: docs, slot: 0, path: "~/Documents"), Part(name: L("应用"), bytes: apps, slot: 1, path: "/Applications"), Part(name: L("AI 对话和数据"), bytes: ai, slot: 2, path: nil), Part(name: L("开发工具"), bytes: dev, slot: 3, path: "/opt"), Part(name: L("其他"), bytes: rest, slot: 4, path: "~/Library"), Part(name: L("系统"), bytes: measured.system, slot: 5, path: nil), Part(name: L("交换文件"), bytes: measured.swap, slot: 6, path: nil), Part(name: L("看不到的部分"), bytes: hidden, slot: 7, path: nil)].filter { $0.bytes > 0 }
    }
    var here: Node? { trail.last.flatMap { scan?.node($0) } }

    // MARK: AI

    private static func topics(_ s: Scan) -> [Topic] {
        func months() -> [(String, UInt64)] {
            var out: [(String, UInt64)] = []
            for y in s.node("~/.codex/sessions")?.kids ?? [] where Int(y.name) != nil { for m in y.kids where m.name.count == 2 && (1...12).contains(Int(m.name) ?? 0) { out.append((y.name + "-" + m.name, m.bytes)) } }
            return out.sorted { $0.0 < $1.0 }.suffix(8)
        }
        let codex = s.size("~/.codex"), talk = s.size("~/.codex/sessions", "~/.codex/archived_sessions"), trees = s.size("~/.codex/worktrees"), vm = s.size("~/Library/Application Support/Claude/vm_bundles"), claude = s.size("~/Library/Application Support/Claude", "~/.claude")
        return [Topic(name: L("Codex 对话"), bytes: talk, note: L("旧的它自己会压缩。要删就在 Codex 里删，直接动文件会让对话打不开。"), path: "~/.codex/sessions", months: months()),
                Topic(name: L("Codex 隔离工作区"), bytes: trees, note: L("每个是一份项目副本。里面的改动合并之后就用不着了。"), path: "~/.codex/worktrees", months: []),
                Topic(name: L("Codex 其他数据"), bytes: codex > talk + trees ? codex - talk - trees : 0, note: L("对话索引、日志、技能和工具。"), path: "~/.codex", months: []),
                Topic(name: L("Claude 虚拟机"), bytes: vm, note: L("Cowork 用的。不用 Cowork 可以删，下次用会重新下载。"), path: "~/Library/Application Support/Claude/vm_bundles", months: []),
                Topic(name: L("Claude 对话和其他"), bytes: claude > vm ? claude - vm : 0, note: L("Claude 桌面版和 Claude Code 的记录。"), path: "~/.claude", months: []),
                Topic(name: L("Antigravity 和 agy"), bytes: s.size("~/.gemini", "~/Library/Application Support/Antigravity", "~/.antigravity_cockpit", "~/.antigravity"), note: L("对话、截图和录屏都在里面。"), path: "~/.gemini", months: []),
                Topic(name: L("本地模型"), bytes: s.size("~/.ollama", "~/.cache/huggingface", "~/.lmstudio"), note: L("跑本地模型用的权重。"), path: "~/.ollama", months: [])].filter { $0.bytes >= 50_000_000 }.sorted { $0.bytes > $1.bytes }
    }

    // MARK: 动手

    var pickedBytes: UInt64 { caches.filter { picked.contains($0.cache.id) }.reduce(0) { $0 + $1.bytes } }
    func clean() {
        let list = caches.filter { picked.contains($0.cache.id) }.map(\.cache)
        guard cleaning == nil, !scanning, !list.isEmpty else { return }
        cleaning = list[0].name; freed = nil; let before = Disk.now().free
        DispatchQueue.global(qos: .userInitiated).async {
            var bytes: UInt64 = 0, failed = 0, skipped: [String] = []
            for c in list {
                DispatchQueue.main.async { self.cleaning = c.name }
                if c.busy(Cache.running()) != nil { skipped.append(c.name); continue }          // 动手前再看一次有没有在用
                let r = c.clean(); bytes += r.bytes; failed += r.failed
            }
            DispatchQueue.main.async {
                self.cleaning = nil
                self.start(after: L("清掉了 \(Say.size(bytes))") + (skipped.isEmpty ? "" : L("，\(skipped.joined(separator: L("、")))正在用，没动")) + (failed > 0 ? L("，有 \(failed) 项没清成") : ""), from: before)
            }
        }
    }
    /// 只有自己放文件的地方才给删。包里面的不行：虚拟机、剪辑库、照片库看着是一个文件，删掉里面一块整个就坏了。
    static func deletable(_ path: String) -> Bool {
        guard ["Documents", "Downloads", "Desktop", "Movies", "Pictures"].contains(where: { path.hasPrefix(Place.home + "/" + $0 + "/") }) else { return false }
        var p = (path as NSString).deletingLastPathComponent
        while p.count > Place.home.count { if (p as NSString).lastPathComponent.lowercased() == ".git" || NSWorkspace.shared.isFilePackage(atPath: p) || (p as NSString).pathExtension.lowercased() == "sparsebundle" { return false }; p = (p as NSString).deletingLastPathComponent }
        return true
    }
    /// 动手前再核对一遍：还是那个文件、没变过、上层没被换成链接。
    func trash(_ b: Big) {
        asking = nil; note = nil
        DispatchQueue.global(qos: .userInitiated).async {
            var s = stat(); let folder = (b.path as NSString).deletingLastPathComponent
            let same = lstat(b.path, &s) == 0 && s.st_mode & S_IFMT == S_IFREG && s.st_mtimespec.tv_sec == Int(b.changed) && realpath(folder, nil).map { p in defer { free(p) }; return String(cString: p) == folder } == true && Self.deletable(b.path)
            var said: String? = L("它在量完之后变过，没动。重新量一遍再试。")
            if same { do { try FileManager.default.trashItem(at: URL(fileURLWithPath: b.path), resultingItemURL: nil); said = nil } catch { said = error.localizedDescription } }
            DispatchQueue.main.async { if said == nil { self.gone.insert(b.path) }; self.note = said }
        }
    }
    /// 已经不在了，就打开还在的那一层。
    func reveal(_ path: String) { var p = Place.full(path); while !FileManager.default.fileExists(atPath: p), p.count > 1 { p = (p as NSString).deletingLastPathComponent }; NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: p)]) }
    func openRights() { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!) }
    func toggleWatch() { let on = watch; DispatchQueue.global(qos: .userInitiated).async { if on { Autostart.disable() } else { try? Autostart.enable() }; DispatchQueue.main.async { self.watch = Autostart.isEnabled } } }
}
