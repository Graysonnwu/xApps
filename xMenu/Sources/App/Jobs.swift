// 任务队列和右上角的进度浮窗。
import AppKit
import SwiftUI

final class Job: ObservableObject, Identifiable, Host {
    enum State { case running, done, failed }
    let request: Request, started = Date()
    @Published var text = ""
    @Published var value: Double?
    @Published var state = State.running
    @Published var reveal: [URL] = []
    private let gate = NSLock()
    private var stop = false, child: Process?
    init(_ r: Request) { request = r }

    var cancelled: Bool { gate.withLock { stop } }
    var process: Process? { get { gate.withLock { child } } set { gate.withLock { child = newValue } } }
    func cancel() { gate.withLock { stop = true; if let child, child.isRunning { child.terminate() } } }

    func progress(_ value: Double?, _ text: String?) { DispatchQueue.main.async { self.value = value; if let text { self.text = text } } }
    func password(_ name: String, wrong: Bool) -> String? { Ask.wait { Ask.password(name, wrong: wrong, new: self.request.command == .compress) } }
    func confirm(_ title: String, _ lines: [String], _ button: String) -> Bool { Ask.wait { Ask.confirm(title, lines, button) } }
}

enum Ask {
    // 对话框一次只出一个，其余排队：叠在一起时底下的会点不动。
    private static var showing = false, queue: [() -> Void] = []
    static var pending: Bool { showing || !queue.isEmpty }
    static func later(_ body: @escaping () -> Void) { queue.append(body); pump() }
    private static func pump() {
        guard !showing, !queue.isEmpty else { return }
        showing = true; queue.removeFirst()(); showing = false
        DispatchQueue.main.async { pump() }
    }
    /// 给后台线程用，等用户答完才返回。
    static func wait<T>(_ body: @escaping () -> T) -> T {
        let done = DispatchSemaphore(value: 0); var out: T?
        DispatchQueue.main.async { later { out = body(); done.signal() } }
        done.wait(); return out!
    }

    static func password(_ name: String, wrong: Bool, new: Bool) -> String? {
        let a = NSAlert(), box = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        a.messageText = new ? L("给“\(name)”设个密码") : wrong ? L("密码不对，再试一次") : L("“\(name)”需要密码")
        a.informativeText = new ? L("忘了密码就打不开了，也没有办法找回。") : wrong ? name : ""
        let again = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        box.placeholderString = L("密码"); again.placeholderString = L("再输一遍")
        if new {
            let both = NSStackView(views: [box, again]); both.orientation = .vertical; both.spacing = 8; both.frame = NSRect(x: 0, y: 0, width: 260, height: 56)
            for f in [box, again] { f.widthAnchor.constraint(equalToConstant: 260).isActive = true }
            box.nextKeyView = again; a.accessoryView = both
        } else { a.accessoryView = box }
        a.addButton(withTitle: new ? L("压缩") : L("解压")); a.addButton(withTitle: L("取消"))
        a.window.initialFirstResponder = box; a.window.level = .floating
        while true {
            NSApp.activate()
            guard a.runModal() == .alertFirstButtonReturn else { return nil }
            if box.stringValue.isEmpty { continue }
            if !new || box.stringValue == again.stringValue { return box.stringValue }
            a.informativeText = L("两次输入的不一样。"); again.stringValue = ""
        }
    }
    static func confirm(_ title: String, _ lines: [String], _ button: String) -> Bool {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = lines.prefix(12).joined(separator: "\n") + (lines.count > 12 ? L("\n……共 \(lines.count) 项") : "")
        a.addButton(withTitle: button); a.addButton(withTitle: L("取消")); a.window.level = .floating
        NSApp.activate()
        return a.runModal() == .alertFirstButtonReturn
    }
    static func problem(_ error: Error) {
        let a = NSAlert(), f = error as? Failure
        a.alertStyle = .warning
        a.messageText = f?.message ?? L("没有完成")
        a.informativeText = f?.detail ?? error.localizedDescription
        a.window.level = .floating
        NSApp.activate(); a.runModal()
    }
    static func folder(_ word: String) -> URL? {
        let p = NSOpenPanel()
        p.canChooseFiles = false; p.canChooseDirectories = true; p.canCreateDirectories = true; p.prompt = word; p.message = L("选一个文件夹"); p.level = .floating
        NSApp.activate()
        return p.runModal() == .OK ? p.url : nil
    }
}

final class Center: NSObject, ObservableObject, NSSharingServiceDelegate {
    @Published var jobs: [Job] = []
    private let heavy = OperationQueue(), light = OperationQueue()
    private let hud = HUD()
    private var sharing = 0, config = Config()
    /// 没事做就退出，平时一点内存都不占。
    var onIdle: () -> Void = {}
    var busy: Bool { !jobs.isEmpty || sharing > 0 || Ask.pending }
    private var service: NSSharingService?, running: [(paths: [String], operation: Operation)] = []

    override init() { super.init(); heavy.maxConcurrentOperationCount = 1; light.maxConcurrentOperationCount = 1; heavy.qualityOfService = .userInitiated }

    var waiting: Bool { ((try? FileManager.default.contentsOfDirectory(atPath: Store.requests.path)) ?? []).contains { $0.hasSuffix(".json") } }

    /// 取走请求文件夹里的所有请求。文件先删后做，同一个请求不会做两遍。
    func collect() {
        let fm = FileManager.default
        let files = ((try? fm.contentsOfDirectory(at: Store.requests, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "json" }
        var fresh: [Request] = []
        for f in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let made = (Double(f.lastPathComponent.prefix { $0.isNumber }) ?? 0) / 1000, request = Store.read(Request.self, f)
            guard (try? fm.removeItem(at: f)) != nil, let request, Date().timeIntervalSince1970 - made < 60 else { continue }          // 早先没能送达的不要突然冒出来
            fresh.append(request)
        }
        fresh.forEach(start)          // 先全部收下再做，免得前一个等着选文件夹时后面的过期
        if !busy { onIdle() }
    }

    func start(_ r: Request) {
        config = .load()
        var r = r
        let items = r.items.map { URL(fileURLWithPath: $0) }
        switch r.command {
        case .openIn: open(items, r.value ?? ""); return
        case .airdrop: airdrop(items); return
        case .move, .copy:
            if r.folder == nil {
                Ask.later { [self] in
                    if let f = Ask.folder(r.command == .copy ? L("复制到这里") : L("移动到这里")) { r.folder = f.path; start(r) }
                    DispatchQueue.main.async { if !self.busy { self.onIdle() } }
                }
                return
            }
            remember(r.folder!)
        default: break
        }
        let job = Job(r), config = config
        jobs.append(job)
        hud.update(self)
        let queue = [.compress, .extract, .copy, .move, .paste, .convert].contains(r.command) ? heavy : light
        let work = BlockOperation {
            let result = Result { try Engine(job, config).run(r) }
            DispatchQueue.main.async { self.finish(job, result) }
        }
        // 碰到同一批文件的事要排队做，例如还在压缩时又点了解散
        let paths = r.items + (r.folder.map { [$0] } ?? [])
        running.removeAll { $0.operation.isFinished }
        for other in running where other.paths.contains(where: { a in paths.contains { b in (a + "/").hasPrefix(b + "/") || (b + "/").hasPrefix(a + "/") } }) { work.addDependency(other.operation) }
        running.append((paths, work))
        queue.addOperation(work)
    }

    private func finish(_ job: Job, _ result: Result<Outcome, Error>) {
        let seconds = Date().timeIntervalSince(job.started)
        switch result {
        case .success(let o):
            job.state = .done; job.text = o.text; job.value = 1; job.reveal = o.reveal
            let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
            // 做得久的话用户可能已经在忙别的，不抢窗口，浮窗上留个“显示”按钮
            if config.reveal, !o.reveal.isEmpty, front == "com.apple.finder" || front == Bundle.main.bundleIdentifier { NSWorkspace.shared.activateFileViewerSelecting(o.reveal); job.reveal = [] }
            if !config.reveal, seconds < 3 { job.reveal = [] }
            remove(job, after: job.reveal.isEmpty ? (seconds < 0.4 && !o.reveal.isEmpty ? 0 : 1.6) : 6)
        case .failure(is Cancelled): remove(job, after: 0)
        case .failure(let e):
            job.state = .failed
            remove(job, after: 0)
            report(e)
        }
    }
    private func remove(_ job: Job, after delay: Double) {
        let go = { self.jobs.removeAll { $0 === job }; self.hud.update(self); if !self.busy { self.onIdle() } }
        if delay == 0 { go() } else { hud.update(self, now: true); DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: go) }
    }

    private func report(_ e: Error) { Ask.later { Ask.problem(e); DispatchQueue.main.async { if !self.busy { self.onIdle() } } } }
    /// 停下所有事，等它们收拾好临时文件再回来。
    func stop(_ then: @escaping () -> Void) {
        jobs.forEach { $0.cancel() }
        DispatchQueue.global().async { [heavy, light] in heavy.waitUntilAllOperationsAreFinished(); light.waitUntilAllOperationsAreFinished(); DispatchQueue.main.async(execute: then) }
    }

    private func remember(_ folder: String) {
        guard !config.folders.contains(folder) else { return }
        config.recent = Array(([folder] + config.recent.filter { $0 != folder }).prefix(5))
        try? Store.write(config, Store.config)
    }

    /// 终端这类 App 打开文件时，去它所在的文件夹。
    private func open(_ items: [URL], _ app: String) {
        guard config.apps.contains(app) else { return }          // 只打开设置里列着的
        let url = URL(fileURLWithPath: app), id = Bundle(url: url)?.bundleIdentifier ?? ""
        let shells: Set = ["com.apple.Terminal", "dev.warp.Warp-Stable", "com.googlecode.iterm2", "com.mitchellh.ghostty", "net.kovidgoyal.kitty", "org.alacritty", "com.github.wez.wezterm"]
        var list = items
        if shells.contains(id) { list = Array(Set(items.map { Kind.isFolder($0) ? $0 : $0.deletingLastPathComponent() })) }
        sharing += 1
        NSWorkspace.shared.open(list, withApplicationAt: url, configuration: .init()) { _, error in
            DispatchQueue.main.async {
                if let error { self.report(Failure(message: L("打不开“\(url.deletingPathExtension().lastPathComponent)”。"), detail: error.localizedDescription)) }
                self.sharing -= 1; if !self.busy { self.onIdle() }
            }
        }
    }

    private func airdrop(_ items: [URL]) {
        guard let s = NSSharingService(named: .sendViaAirDrop), s.canPerform(withItems: items) else { report(Failure(message: L("这些文件不能隔空投送。"))); return }
        if service == nil { sharing += 1 }
        service = s; s.delegate = self
        DispatchQueue.main.asyncAfter(deadline: .now() + 600) { [weak s] in if let s, self.service === s { self.shared() } }          // 直接关掉窗口时系统可能不通知
        NSApp.activate(); s.perform(withItems: items)
    }
    func sharingService(_ s: NSSharingService, didShareItems items: [Any]) { shared() }
    func sharingService(_ s: NSSharingService, didFailToShareItems items: [Any], error: Error) { shared() }
    private func shared() { guard service != nil else { return }; service = nil; sharing -= 1; if !busy { onIdle() } }
}

/// 浮窗：半秒内做完的不出现，免得一闪一闪。
private final class HUD {
    private var panel: NSPanel?
    private var pending = false

    func update(_ center: Center, now: Bool = false) {
        if center.jobs.isEmpty { panel?.orderOut(nil); panel = nil; return }
        if panel != nil { DispatchQueue.main.async { self.place() }; return }
        if now { show(center); return }
        guard !pending else { return }
        pending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.pending = false; if !center.jobs.isEmpty, self.panel == nil { self.show(center) } }
    }
    private func show(_ center: Center) {
        let host = NSHostingController(rootView: JobList(center: center))
        host.sizingOptions = .preferredContentSize
        let p = NSPanel(contentViewController: host)
        p.styleMask = [.borderless, .nonactivatingPanel]; p.level = .floating; p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]; p.hidesOnDeactivate = false; p.isMovableByWindowBackground = true
        panel = p; place(); p.orderFrontRegardless()
        DispatchQueue.main.async { self.place() }
    }
    private func place() {
        guard let p = panel, let s = (NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens.first)?.visibleFrame else { return }
        p.layoutIfNeeded()
        p.setFrameOrigin(NSPoint(x: s.maxX - p.frame.width - 14, y: s.maxY - p.frame.height - 14))
    }
}

struct JobList: View {
    @ObservedObject var center: Center
    var body: some View {
        VStack(spacing: 12) { ForEach(center.jobs.prefix(5)) { JobRow(job: $0) }; if center.jobs.count > 5 { Text(L("还有 \(center.jobs.count - 5) 个在排队")).font(.caption).foregroundStyle(.secondary) } }
            .padding(14).frame(width: 320).glassEffect(.regular, in: .rect(cornerRadius: 20))
    }
}
struct JobRow: View {
    @ObservedObject var job: Job
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: job.state == .done ? "checkmark.circle.fill" : symbol).font(.title3).foregroundStyle(job.state == .done ? AnyShapeStyle(.green) : AnyShapeStyle(.tint)).frame(width: 24)
            VStack(alignment: .leading, spacing: 5) {
                Text(job.text.isEmpty ? L("排队中…") : job.text).lineLimit(1).truncationMode(.middle)
                if job.state == .running {
                    if let v = job.value { ProgressView(value: v).controlSize(.small) } else { ProgressView().progressViewStyle(.linear).controlSize(.small) }
                }
            }
            Spacer(minLength: 0)
            if job.state == .running { Button { job.cancel() } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }.buttonStyle(.plain).accessibilityLabel(L("取消")) }
            else if !job.reveal.isEmpty { Button(L("显示")) { NSWorkspace.shared.activateFileViewerSelecting(job.reveal) }.controlSize(.small) }
        }
    }
    private var symbol: String {
        switch job.request.command {
        case .extract: Feature.extract.symbol
        case .compress: Feature.zip.symbol
        case .copy: Feature.copy.symbol
        case .convert: Feature.convert.symbol
        default: Feature.move.symbol
        }
    }
}
