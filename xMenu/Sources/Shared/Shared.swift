// 扩展和主程序共用。扩展在沙盒里只画菜单，点了之后把要做的事写进 Requests，再用 xmenu:run 叫醒主程序。
// 网页也能打开 xmenu:run，但链接里不带任何内容，主程序只认自己文件夹里的请求，所以没有风险。
import Foundation
import UniformTypeIdentifiers

enum Store {
    /// 沙盒里的 NSHomeDirectory 是容器，要真正的个人文件夹。
    static let home = URL(fileURLWithPath: String(cString: getpwuid(getuid()).pointee.pw_dir), isDirectory: true)
    static let folder = ProcessInfo.processInfo.environment["XMENU_HOME"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? home.appendingPathComponent("Library/Application Support/xMenu", isDirectory: true)
    static let requests = folder.appendingPathComponent("Requests", isDirectory: true)
    static let templates = folder.appendingPathComponent("Templates", isDirectory: true)
    static let config = folder.appendingPathComponent("config.json"), cut = folder.appendingPathComponent("cut.json")

    static func read<T: Decodable>(_ type: T.Type, _ file: URL) -> T? { (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(type, from: $0) } }
    static func write<T: Encodable>(_ value: T, _ file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(value).write(to: file, options: .atomic)
    }
}

/// 菜单里能单独开关的功能。名字会存进设置，不要改。
enum Feature: String, Codable, CaseIterable {
    case extract, sevenZip, zip, moreCompress, newFile, move, copy, cut, copyPath, convert, openIn
    case airdrop, wrap, dissolve, lock, hideExtension, fixName, allowWrite

    var title: String {
        switch self {
        case .extract: L("解压")
        case .sevenZip: L("压缩为 7z")
        case .zip: L("压缩为 zip")
        case .moreCompress: L("更多压缩（加密、分别压缩、压缩后移到废纸篓）")
        case .newFile: L("新建文件")
        case .move: L("移动到")
        case .copy: L("复制到")
        case .cut: L("剪切")
        case .copyPath: L("拷贝路径")
        case .convert: L("转换图片格式")
        case .openIn: L("用指定 App 打开")
        case .airdrop: L("隔空投送")
        case .wrap: L("用文件名建文件夹")
        case .dissolve: L("解散文件夹")
        case .lock: L("锁定 / 解锁")
        case .hideExtension: L("隐藏 / 显示扩展名")
        case .fixName: L("修复乱码文件名")
        case .allowWrite: L("允许写入")
        }
    }
    var symbol: String {
        switch self {
        case .extract: "shippingbox"
        case .sevenZip, .zip: "archivebox"
        case .moreCompress: "archivebox.circle"
        case .newFile: "doc.badge.plus"
        case .move: "folder"
        case .copy: "plus.square.on.square"
        case .cut: "scissors"
        case .copyPath: "link"
        case .convert: "photo.on.rectangle.angled"
        case .openIn: "terminal"
        case .airdrop: "dot.radiowaves.left.and.right"
        case .wrap: "folder.badge.plus"
        case .dissolve: "folder.badge.minus"
        case .lock: "lock"
        case .hideExtension: "eye.slash"
        case .fixName: "character.cursor.ibeam"
        case .allowWrite: "pencil"
        }
    }
    /// 不常用的几项收在“更多”里。
    static let tucked: [Feature] = [.airdrop, .wrap, .dissolve, .lock, .hideExtension, .fixName, .allowWrite]
}

enum Command: String, Codable {
    case extract, compress, newFile, move, copy, paste, convert, openIn, airdrop, wrap, dissolve, lock, hideExtension, fixName, allowWrite
}

/// 一次点击。
struct Request: Codable {
    var command: Command
    var items: [String] = []
    var folder: String?          // 新建、粘贴、移动、复制的目的地；nil 表示要用户选
    var value: String?           // 格式、模板名、App 路径
    var trash = false            // 完成后把原来的移到废纸篓
    var each = false             // 分别压缩
    var password = false         // 要设密码

    init(_ command: Command, _ items: [URL] = [], folder: URL? = nil, value: String? = nil, trash: Bool = false, each: Bool = false, password: Bool = false) {
        self.command = command; self.items = items.map(\.path); self.folder = folder?.path; self.value = value; self.trash = trash; self.each = each; self.password = password
    }
}

struct Cut: Codable { var items: [String], date: Date }

struct Config: Codable, Equatable {
    var off: Set<Feature> = []
    var icons = true
    var folders: [String] = ["Desktop", "Documents", "Downloads"].map { Store.home.appendingPathComponent($0).path }
    var recent: [String] = []            // 最近移动、复制到的位置
    var apps: [String] = []
    var level = 5                        // 7-Zip 的压缩级别
    var reveal = true                    // 完成后在访达里选中结果

    static let usualApps = ["/System/Applications/Utilities/Terminal.app", "/Applications/Visual Studio Code.app"]
    init() {}
    init(from decoder: Decoder) throws {          // 旧设置缺了哪项就用默认值，不整份作废
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let v = try? c.decode([String].self, forKey: .off) { off = Set(v.compactMap(Feature.init)) }
        if let v = try? c.decode(Bool.self, forKey: .icons) { icons = v }
        if let v = try? c.decode([String].self, forKey: .folders) { folders = v }
        if let v = try? c.decode([String].self, forKey: .recent) { recent = v }
        apps = (try? c.decode([String].self, forKey: .apps)) ?? Self.usualApps.filter(FileManager.default.fileExists)
        if let v = try? c.decode(Int.self, forKey: .level) { level = v }
        if let v = try? c.decode(Bool.self, forKey: .reveal) { reveal = v }
    }
    static func load() -> Config { Store.read(Config.self, Store.config) ?? { var c = Config(); c.apps = usualApps.filter(FileManager.default.fileExists); return c }() }
}

enum Kind {
    private static let archives: Set = ["7z", "zip", "zipx", "rar", "tar", "gz", "tgz", "bz2", "tbz", "tbz2", "xz", "txz", "zst", "tzst", "cab", "iso", "lzh", "lha", "001"]
    private static let images: Set = ["png", "jpg", "jpeg", "heic", "heif", "webp", "tif", "tiff", "gif", "bmp", "avif", "jp2", "icns", "ico", "psd", "tga", "dng", "cr2", "cr3", "nef", "arw"]
    static func isArchive(_ u: URL) -> Bool { !u.hasDirectoryPath && archives.contains(u.pathExtension.lowercased()) }
    static func isImage(_ u: URL) -> Bool { !u.hasDirectoryPath && images.contains(u.pathExtension.lowercased()) }
    /// 没装对应软件时系统不认得的包，也不能拆。
    private static let packages: Set = ["app", "bundle", "framework", "xcodeproj", "xcworkspace", "xcarchive", "playground", "appiconset", "photoslibrary", "fcpbundle", "imovielibrary", "logicx", "band", "rtfd", "pages", "numbers", "key", "sketch", "sparsebundle"]
    /// App、资料库、稀疏映像这类“其实是文件夹”的包不算文件夹，否则会被拆散。只看类型，不碰磁盘。
    static func isFolder(_ u: URL) -> Bool {
        guard u.hasDirectoryPath else { return false }
        let ext = u.pathExtension.lowercased()
        return ext.isEmpty || !packages.contains(ext) && UTType(filenameExtension: ext, conformingTo: .directory)?.conforms(to: .package) != true
    }

    /// 去掉扩展名后的名字：文件夹不动，a.tar.gz、a.7z.001 去掉两截。
    static func stem(_ u: URL) -> String {
        if isFolder(u) { return u.lastPathComponent }
        var s = u.deletingPathExtension()
        if ["gz", "bz2", "xz", "zst"].contains(u.pathExtension.lowercased()), s.pathExtension.lowercased() == "tar" { s.deletePathExtension() }
        if u.pathExtension == "001" { s.deletePathExtension() }
        return s.lastPathComponent.isEmpty ? u.lastPathComponent : s.lastPathComponent
    }
    /// 压缩包的名字：单个用它自己的，多个用所在文件夹的。
    static func archiveName(_ items: [URL]) -> String {
        guard items.count != 1 else { return stem(items[0]) }
        let parent = items.first?.deletingLastPathComponent().lastPathComponent ?? ""
        return parent.isEmpty || parent == "/" ? L("归档") : parent
    }
}
