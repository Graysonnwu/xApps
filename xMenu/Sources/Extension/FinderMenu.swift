// 访达右键菜单。由访达加载，常驻的只有这一小块；每次右键都重新读设置，所以改了马上生效。
import AppKit
import FinderSync

@objc(FinderMenu) final class FinderMenu: FIFinderSync {
    /// 菜单会被拆开传给访达再画，只有编号能带回来，所以按编号记着每一项要做什么。
    /// 编号一直往上加、绝不重用：访达可能在菜单还开着时又来要一份，重用的话会点到别的文件上。
    private var actions: [Int: () -> Void] = [:]
    private var next = 1
    private var config = Config()

    override init() {
        super.init()
        watch()
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(watch), name: name, object: nil)
        }
    }
    /// 外接硬盘要单独列出来，光写“/”不包括它们。
    @objc private func watch() {
        FIFinderSyncController.default().directoryURLs = Set([URL(fileURLWithPath: "/")] + (FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: []) ?? []).filter { !$0.path.hasPrefix("/System/") && !$0.path.hasPrefix("/dev") && !$0.path.hasPrefix("/private/") })
    }

    override func menu(for kind: FIMenuKind) -> NSMenu? {
        config = .load(); actions = actions.filter { $0.key > next - 400 }          // 只留最近几份菜单的
        let menu = NSMenu(title: ""), controller = FIFinderSyncController.default(), target = controller.targetedURL()
        switch kind {
        case .contextualMenuForItems:
            guard let items = controller.selectedItemURLs(), !items.isEmpty else { return nil }
            fill(menu, items, target ?? items[0].deletingLastPathComponent())
        case .contextualMenuForContainer: if let target { fill(menu, target) }
        case .contextualMenuForSidebar: if let target { open(menu, [target]); path(menu, [target]) }
        default: return nil
        }
        return menu
    }

    // MARK: 选中了文件

    private func fill(_ menu: NSMenu, _ items: [URL], _ folder: URL) {
        let name = Kind.archiveName(items), some = items.count > 1
        if on(.extract), items.allSatisfy(Kind.isArchive) {
            add(menu, some ? L("解压 \(items.count) 个压缩包") : L("解压"), .extract, Request(.extract, items))
            add(menu, L("解压并将压缩包移到废纸篓"), .extract, Request(.extract, items, trash: true))
        }
        if on(.sevenZip) { add(menu, L("压缩为“\(short(name)).7z”"), .sevenZip, Request(.compress, items, value: "7z")) }
        if on(.zip) { add(menu, L("压缩为“\(short(name)).zip”"), .zip, Request(.compress, items, value: "zip")) }
        if on(.moreCompress) {
            let more = sub(menu, L("更多压缩"), .moreCompress)
            add(more, L("加密压缩为 7z…"), nil, Request(.compress, items, value: "7z", password: true))
            if some {
                add(more, L("分别压缩为 7z"), nil, Request(.compress, items, value: "7z", each: true))
                add(more, L("分别压缩为 zip"), nil, Request(.compress, items, value: "zip", each: true))
            }
            add(more, L("压缩为 7z，原文件移到废纸篓"), nil, Request(.compress, items, value: "7z", trash: true))
            add(more, L("压缩为 zip，原文件移到废纸篓"), nil, Request(.compress, items, value: "zip", trash: true))
        }
        if on(.convert), items.allSatisfy(Kind.isImage) {
            let more = sub(menu, L("转换图片"), .convert)
            for (title, type) in [("JPG", "jpg"), ("PNG", "png"), ("WebP", "webp"), ("HEIC", "heic"), ("AVIF", "avif"), (L("ICNS 图标"), "icns"), (L("App 图标集"), "appiconset")]
            where some || items[0].pathExtension.lowercased() != type { add(more, title, nil, Request(.convert, items, value: type)) }
        }
        create(menu, folder)
        if on(.move) { places(sub(menu, L("移动到"), .move), .move, items) }
        if on(.copy) { places(sub(menu, L("复制到"), .copy), .copy, items) }
        if on(.cut) { add(menu, L("剪切"), .cut) { try? Store.write(Cut(items: items.map(\.path), date: Date()), Store.cut) } }
        if items.count == 1, Kind.isFolder(items[0]) { paste(menu, items[0]) }
        path(menu, items)
        open(menu, items)

        let tucked = Feature.tucked.filter { on($0) && ($0 != .dissolve || items.allSatisfy(Kind.isFolder)) }
        if !tucked.isEmpty {
            let more = sub(menu, L("更多"), nil, "ellipsis.circle")
            for f in tucked { add(more, f.title, f, Request(Command(rawValue: f.rawValue)!, items)) }
        }
    }

    // MARK: 空白处

    private func fill(_ menu: NSMenu, _ folder: URL) {
        create(menu, folder)
        paste(menu, folder)
        open(menu, [folder])
        path(menu, [folder])
    }

    // MARK: 共用的几组

    private func create(_ menu: NSMenu, _ folder: URL) {
        guard on(.newFile) else { return }
        let files = (try? FileManager.default.contentsOfDirectory(at: Store.templates, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        guard !files.isEmpty else { return }
        let more = sub(menu, L("新建文件"), .newFile)
        for f in files.sorted(by: { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }) {
            add(more, f.deletingPathExtension().lastPathComponent, nil, Request(.newFile, folder: folder, value: f.lastPathComponent))
        }
    }

    private func paste(_ menu: NSMenu, _ folder: URL) {
        guard on(.cut), let cut = Store.read(Cut.self, Store.cut), !cut.items.isEmpty, Date().timeIntervalSince(cut.date) < 86400 else { return }
        let what = cut.items.count == 1 ? "“\(short((cut.items[0] as NSString).lastPathComponent))”" : L("剪切的 \(cut.items.count) 项")
        add(menu, L("把\(what)移到这里"), .cut, Request(.paste, folder: folder))
    }

    private func places(_ menu: NSMenu, _ command: Command, _ items: [URL]) {
        for (i, list) in [config.folders, config.recent.filter { !config.folders.contains($0) }].enumerated() where !list.isEmpty {
            if i > 0 { menu.addItem(.separator()) }
            for p in list { add(menu, Self.name(p), nil, Request(command, items, folder: URL(fileURLWithPath: p))) }
        }
        menu.addItem(.separator())
        add(menu, L("其他位置…"), nil, Request(command, items))
    }

    /// 不去问磁盘：常用位置若在掉线的网络盘上，一问就会卡住整个右键。
    private static func name(_ path: String) -> String {
        let known = ["Desktop": L("桌面"), "Documents": L("文稿"), "Downloads": L("下载"), "Movies": L("影片"), "Music": L("音乐"), "Pictures": L("图片")], u = URL(fileURLWithPath: path, isDirectory: true)
        return u.deletingLastPathComponent().path == Store.home.path ? known[u.lastPathComponent] ?? u.lastPathComponent : u.lastPathComponent
    }

    private func path(_ menu: NSMenu, _ items: [URL]) {
        guard on(.copyPath) else { return }
        add(menu, L("拷贝路径"), .copyPath) {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(items.map(\.path).joined(separator: "\n"), forType: .string)
        }
    }

    private func open(_ menu: NSMenu, _ items: [URL]) {
        guard on(.openIn), !config.apps.isEmpty else { return }
        let flat = config.apps.count <= 2, into = flat ? menu : sub(menu, L("用 App 打开"), .openIn)
        for app in config.apps {
            let name = URL(fileURLWithPath: app).deletingPathExtension().lastPathComponent
            add(into, flat ? L("用 \(name == "Terminal" ? L("终端") : name) 打开") : name, flat ? .openIn : nil, Request(.openIn, items, value: app))
        }
    }

    // MARK: 搭菜单

    private func on(_ f: Feature) -> Bool { !config.off.contains(f) }
    /// 名字太长会把菜单撑得很宽。
    private func short(_ s: String) -> String { s.count > 24 ? s.prefix(14) + "…" + s.suffix(8) : s }

    @discardableResult private func add(_ menu: NSMenu, _ title: String, _ icon: Feature?, _ action: @escaping () -> Void) -> NSMenuItem {
        let item = menu.addItem(withTitle: title, action: #selector(run(_:)), keyEquivalent: "")
        item.target = self; item.tag = next
        actions[next] = action; next += 1
        if let icon { decorate(item, icon.symbol) }
        return item
    }
    /// 点了才去拼请求：选中上万个文件时，每一项都先拼好会卡住右键。
    private func add(_ menu: NSMenu, _ title: String, _ icon: Feature?, _ request: @autoclosure @escaping () -> Request) { add(menu, title, icon) { Self.send(request()) } }
    private func sub(_ menu: NSMenu, _ title: String, _ icon: Feature?, _ symbol: String? = nil) -> NSMenu {
        let item = menu.addItem(withTitle: title, action: nil, keyEquivalent: ""), child = NSMenu(title: title)
        if let s = symbol ?? icon?.symbol { decorate(item, s) }
        item.submenu = child
        return child
    }
    /// 访达收到的图标会丢掉“跟随文字颜色”的标记，变成纯黑，所以按当前深浅色画好再给。
    private func decorate(_ item: NSMenuItem, _ symbol: String) {
        guard config.icons else { return }
        let dark = UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark", color = NSColor(white: dark ? 1 : 0, alpha: 0.85)
        guard let icon = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 13, weight: .regular).applying(.init(paletteColors: [color]))) else { return }
        let side = 18.0, k = min(1, side / max(icon.size.width, icon.size.height)), size = NSSize(width: icon.size.width * k, height: icon.size.height * k)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(side) * 2, pixelsHigh: Int(side) * 2, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
        rep.size = NSSize(width: side, height: side)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        icon.draw(in: NSRect(x: (side - size.width) / 2, y: (side - size.height) / 2, width: size.width, height: size.height))
        NSGraphicsContext.restoreGraphicsState()
        let image = NSImage(size: rep.size); image.addRepresentation(rep); image.isTemplate = false
        item.image = image
    }

    @objc private func run(_ sender: NSMenuItem) { actions[sender.tag]?() }

    private static func send(_ request: Request) {
        do { try Store.write(request, Store.requests.appendingPathComponent("\(Int(Date().timeIntervalSince1970 * 1000))-\(UUID().uuidString).json")) }
        catch { NSLog("xMenu: 写请求失败 \(error)"); return }
        let host = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let how = NSWorkspace.OpenConfiguration()
        how.activates = false; how.addsToRecentItems = false
        NSWorkspace.shared.open([URL(string: "xmenu:run")!], withApplicationAt: host, configuration: how) { _, error in if let error { NSLog("xMenu: 叫不醒主程序 \(error)") } }
    }
}
