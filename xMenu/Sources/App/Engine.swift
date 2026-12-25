// 真正干活的部分，都在后台线程同步执行。原则：从不覆盖已有文件，重名就加编号；要删的一律移到废纸篓；没做完就不留半成品。
import AppKit
import UniformTypeIdentifiers

struct Failure: LocalizedError {
    var message: String, detail = ""
    var errorDescription: String? { message }
}
struct Cancelled: Error {}

/// 引擎向外要东西、报进度的口子。界面和命令行测试各实现一份。
protocol Host: AnyObject {
    func progress(_ value: Double?, _ text: String?)
    func password(_ name: String, wrong: Bool) -> String?        // nil 表示取消
    func confirm(_ title: String, _ lines: [String], _ button: String) -> Bool
    var cancelled: Bool { get }
    var process: Process? { get set }
}

/// 做完后要告诉用户的话，以及要在访达里选中的文件。
struct Outcome { var text: String, reveal: [URL] = [] }

final class Engine {
    let host: Host, config: Config
    private let fm = FileManager.default
    init(_ host: Host, _ config: Config) { self.host = host; self.config = config }

    func run(_ r: Request) throws -> Outcome {
        let items = r.items.map { URL(fileURLWithPath: $0) }          // 会查一下磁盘，文件夹末尾自动带“/”
        for i in items where !exists(i) { throw Failure(message: L("“\(i.lastPathComponent)”已经不在原来的位置了。")) }
        let folder = r.folder.map { URL(fileURLWithPath: $0, isDirectory: true) }
        switch r.command {
        case .extract: return try extract(items, trash: r.trash)
        case .compress: return try compress(items, r)
        case .newFile: return try newFile(r.value ?? "", in: need(folder))
        case .move, .copy: return try transfer(items, to: need(folder), copy: r.command == .copy)
        case .paste: return try paste(into: need(folder))
        case .convert: return try convert(items, to: r.value ?? "")
        case .wrap: return try wrap(items)
        case .dissolve: return try dissolve(items)
        case .lock: return try lock(items)
        case .hideExtension: return try hideExtension(items)
        case .fixName: return try fixNames(items)
        case .allowWrite: return try allowWrite(items)
        case .openIn, .airdrop: return Outcome(text: "")               // 由界面处理
        }
    }
    private func need(_ folder: URL?) throws -> URL { if let folder { return folder }; throw Cancelled() }

    // MARK: 压缩

    static let sevenZip = Bundle.main.url(forResource: "7zz", withExtension: nil) ?? URL(fileURLWithPath: "/opt/homebrew/bin/7zz")

    private func compress(_ items: [URL], _ r: Request) throws -> Outcome {
        let type = r.value ?? "7z", groups = r.each ? items.map { [$0] } : [items]
        var secret: String?
        if r.password { guard let p = host.password(Kind.archiveName(items) + "." + type, wrong: false), !p.isEmpty else { throw Cancelled() }; secret = p }
        var made: [URL] = []
        for (i, group) in groups.enumerated() {
            let folder = group[0].deletingLastPathComponent(), name = Kind.archiveName(group) + "." + type
            let text = groups.count > 1 ? L("正在压缩 \(name)（\(i + 1)/\(groups.count)）") : L("正在压缩 \(name)")
            host.progress(nil, text)
            let made1 = try inWorkspace(near: folder) { work -> URL in
                let file = work.appendingPathComponent(name)
                // -spd：名字里的 * ? [ 当普通字；-snl：替身链接原样保存，否则 App 会被打坏
                var a = ["a", "-t\(type)", "-mx=\(config.level)", "-spd", "-snl", "-y", "-bso0", "-bsp1", "-xr!.DS_Store"]
                if type == "zip" { a.append("-mcu=on") }
                if secret != nil { a += ["-p"] + (type == "7z" ? ["-mhe=on"] : ["-mem=AES256"]) }
                let result = try tool(Self.sevenZip, a + [file.path] + group.map(\.path), input: secret.map { $0 + "\n" + $0 + "\n" })
                guard result.code == 0 else { throw Failure(message: L("没能压缩“\(name)”。"), detail: result.output) }
                if r.trash {                                          // 移走原文件之前，先确认压缩包真的读得出来
                    host.progress(nil, L("正在检查 \(name)"))
                    let check = try tool(Self.sevenZip, ["t", "-y", "-bso0", "-bsp1", file.path], input: secret.map { $0 + "\n" })
                    guard check.code == 0 else { throw Failure(message: L("“\(name)”没有通过检查，原文件没有动。"), detail: check.output) }
                }
                return try place(file, in: folder)
            }
            made.append(made1)
            if r.trash { try group.forEach(trash) }
        }
        return Outcome(text: made.count == 1 ? L("已压缩为“\(made[0].lastPathComponent)”") : L("已压缩为 \(made.count) 个文件"), reveal: made)
    }

    // MARK: 解压

    private static let tars: Set = ["tar", "tgz", "tbz", "tbz2", "txz", "tzst"]

    private func extract(_ items: [URL], trash moveAway: Bool) throws -> Outcome {
        let items = items.filter { !isLaterVolume($0, among: items) }
        var made: [URL] = [], secret: String?
        for (i, file) in items.enumerated() {
            let folder = file.deletingLastPathComponent(), name = file.lastPathComponent, used = moveAway ? volumes(of: file) : []      // 解压前就数好，免得把解出来的也算进去
            host.progress(nil, items.count > 1 ? L("正在解压 \(name)（\(i + 1)/\(items.count)）") : L("正在解压 \(name)"))
            let out = try inWorkspace(near: folder) { work -> URL in
                let into = work.appendingPathComponent("out", isDirectory: true)
                try unpack(file, into, &secret)
                markQuarantine(from: file, into)
                let found = try fm.contentsOfDirectory(at: into, includingPropertiesForKeys: nil).filter { ![".DS_Store", "__MACOSX"].contains($0.lastPathComponent) }
                guard !found.isEmpty else { throw Failure(message: L("“\(name)”里面是空的。")) }
                if found.count == 1 { return try place(found[0], in: folder) }          // 只有一项就直接放出来，不多套一层
                try? fm.removeItem(at: into.appendingPathComponent("__MACOSX")); try? fm.removeItem(at: into.appendingPathComponent(".DS_Store"))
                return try place(into, in: folder, named: Kind.stem(file))
            }
            made.append(out)
            try used.forEach(trash)
        }
        return Outcome(text: made.count == 1 ? L("已解压到“\(made[0].lastPathComponent)”") : L("已解压 \(made.count) 个压缩包"), reveal: made)
    }

    private func unpack(_ file: URL, _ into: URL, _ secret: inout String?) throws {
        let ext = file.pathExtension.lowercased(), inner = file.deletingPathExtension().pathExtension.lowercased()
        let gbk = ["zip", "zipx"].contains(ext) && ZipNames.isLegacyChinese(file)
        var tries = 0
        while true {
            remove(into)                              // 只会是自己临时文件夹里上一次没解完的
            try fm.createDirectory(at: into, withIntermediateDirectories: true)
            let result: (code: Int32, output: String)
            if gbk || Self.tars.contains(ext) || inner == "tar" && ["gz", "bz2", "xz", "zst"].contains(ext) {     // tar 能保住权限和链接；7-Zip 不认旧式中文文件名（这种包若加密，密码只能走参数）
                var a = ["-xf", file.path, "-C", into.path]
                if gbk { a = ["--options", "zip:hdrcharset=GB18030"] + (secret.map { ["--passphrase", $0] } ?? []) + a }
                result = try tool(URL(fileURLWithPath: "/usr/bin/tar"), a)
            } else {
                result = try tool(Self.sevenZip, ["x", "-y", "-spd", "-bso0", "-bsp1", "-o" + into.path, file.path], input: secret.map { $0 + "\n" })
            }
            if result.code == 0 { return }
            let text = result.output.lowercased()
            let needs = text.contains("password") || text.contains("passphrase") || text.contains("break signaled")
            guard needs, tries < 20 else { throw Failure(message: L("没能解压“\(file.lastPathComponent)”，文件可能损坏或不完整。"), detail: result.output) }
            guard let p = host.password(file.lastPathComponent, wrong: tries > 0 || secret != nil) else { throw Cancelled() }
            secret = p; tries += 1
            host.progress(nil, nil)
        }
    }

    /// 网上下载的压缩包，解出来的东西也要带上“来自网络”的标记，系统才会照常检查。
    private func markQuarantine(from file: URL, _ folder: URL) {
        var mark = [UInt8](repeating: 0, count: 1024)
        let n = getxattr(file.path, "com.apple.quarantine", &mark, mark.count, 0, 0)
        guard n > 0 else { return }
        func put(_ u: URL) {
            guard setxattr(u.path, "com.apple.quarantine", mark, n, 0, XATTR_NOFOLLOW) != 0, errno == EACCES || errno == EPERM else { return }
            var s = stat()                                            // 只读的文件要先放开才写得上，写完还原
            guard lstat(u.path, &s) == 0, s.st_mode & S_IFMT != S_IFLNK, chmod(u.path, s.st_mode | 0o200) == 0 else { return }
            setxattr(u.path, "com.apple.quarantine", mark, n, 0, XATTR_NOFOLLOW); chmod(u.path, s.st_mode)
        }
        put(folder)
        let all = fm.enumerator(at: folder, includingPropertiesForKeys: nil)
        while let u = all?.nextObject() as? URL { put(u) }
    }

    /// 分卷只解第一卷：x.part2.rar、x.7z.002。第一卷不在选中之列时照样去解，让 7-Zip 自己报错。
    private func isLaterVolume(_ u: URL, among all: [URL]) -> Bool {
        guard let (base, n) = volume(u), n > 1 else { return false }
        return all.contains { volume($0).map { $0.0 == base && $0.1 == 1 } ?? false }
    }
    private func volume(_ u: URL) -> (String, Int)? {
        let p = u.path
        if let m = p.range(of: #"\.part\d+\.rar$"#, options: [.regularExpression, .caseInsensitive]) { return (String(p[..<m.lowerBound]).lowercased() + ".rar", Int(p[m].filter(\.isNumber)) ?? 0) }
        if let m = p.range(of: #"\.\d{3}$"#, options: .regularExpression) { return (String(p[..<m.lowerBound]).lowercased(), Int(p[m].dropFirst()) ?? 0) }
        return nil
    }
    private func volumes(of u: URL) -> [URL] {
        let folder = u.deletingLastPathComponent(), name = u.lastPathComponent, stem = u.deletingPathExtension().lastPathComponent
        /// 从头一个个往后数，断了就停，同名的文件夹和不相干的编号都不算。
        func run(_ from: Int, _ make: (Int) -> String) -> [URL] {
            var out: [URL] = []
            for i in from... { let v = folder.appendingPathComponent(make(i)); guard exists(v), !isDirectory(v), !isLink(v) else { break }; out.append(v) }
            return out
        }
        if let m = name.range(of: #"(?<=\.part)0*1(?=\.rar$)"#, options: [.regularExpression, .caseInsensitive]) {
            let width = name[m].count; return run(1) { name.replacingCharacters(in: m, with: String(format: "%0\(width)d", $0)) }
        }
        if name.hasSuffix(".001") { return run(1) { stem + String(format: ".%03d", $0) } }
        if ["zip", "rar"].contains(u.pathExtension.lowercased()) { return [u] + (u.pathExtension.lowercased() == "zip" ? run(1) { stem + String(format: ".z%02d", $0) } : run(0) { stem + String(format: ".r%02d", $0) }) }
        return [u]
    }

    // MARK: 新建、移动、复制

    private func newFile(_ template: String, in folder: URL) throws -> Outcome {
        let source = Store.templates.appendingPathComponent(template)
        guard !["", ".", ".."].contains(template), !template.contains("/"), exists(source) else { throw Failure(message: L("模板“\(template)”不见了。"), detail: L("可以在 xMenu 设置里打开模板文件夹看看。")) }
        let to = free(folder.appendingPathComponent(L("未命名") + (source.pathExtension.isEmpty ? "" : "." + source.pathExtension)))
        try fm.copyItem(at: source, to: to)
        try? fm.setAttributes([.creationDate: Date(), .modificationDate: Date()], ofItemAtPath: to.path)
        return Outcome(text: L("已新建“\(to.lastPathComponent)”"), reveal: [to])
    }

    private func transfer(_ items: [URL], to folder: URL, copy: Bool) throws -> Outcome {
        guard isDirectory(folder) else { throw Failure(message: L("找不到文件夹“\(folder.lastPathComponent)”。"), detail: L("如果它在外接硬盘上，请先接上硬盘。")) }
        var made: [URL] = [], skipped = 0
        for (i, item) in items.enumerated() {
            if host.cancelled { throw Cancelled() }
            host.progress(items.count > 1 ? Double(i) / Double(items.count) : nil, copy ? L("正在复制 \(item.lastPathComponent)") : L("正在移动 \(item.lastPathComponent)"))
            if isDirectory(item), !isLink(item), (real(folder) + "/").hasPrefix(real(item) + "/") { throw Failure(message: L("不能把“\(item.lastPathComponent)”放进它自己里面。"), detail: done(made)) }
            if !copy, real(item.deletingLastPathComponent()) == real(folder) { skipped += 1; continue }
            let to = free(folder.appendingPathComponent(item.lastPathComponent, isDirectory: isDirectory(item)))
            do { if copy { try fm.copyItem(at: item, to: to) } else { try fm.moveItem(at: item, to: to) } }
            catch { throw Failure(message: copy ? L("没能复制“\(item.lastPathComponent)”。") : L("没能移动“\(item.lastPathComponent)”。"), detail: [error.localizedDescription, done(made)].filter { !$0.isEmpty }.joined(separator: "\n")) }
            made.append(to)
        }
        if made.isEmpty { return Outcome(text: skipped > 0 ? L("本来就在“\(folder.lastPathComponent)”里") : L("没有可以处理的文件")) }
        let name = fm.displayName(atPath: folder.path)
        return Outcome(text: copy ? L("已复制 \(made.count) 项到“\(name)”") : L("已移动 \(made.count) 项到“\(name)”"), reveal: made)
    }
    private func done(_ made: [URL]) -> String { made.isEmpty ? "" : L("之前的 \(made.count) 项已经完成了。") }

    private func paste(into folder: URL) throws -> Outcome {
        guard let cut = Store.read(Cut.self, Store.cut) else { throw Failure(message: L("没有剪切过的文件。")) }
        let left = cut.items.map { URL(fileURLWithPath: $0) }.filter(exists)
        guard !left.isEmpty else { try? fm.removeItem(at: Store.cut); throw Failure(message: L("剪切的文件已经不在原来的位置了。")) }
        let result = try transfer(left, to: folder, copy: false)
        if Store.read(Cut.self, Store.cut)?.date == cut.date { try? fm.removeItem(at: Store.cut) }          // 移动期间又剪切了别的，就别抹掉
        return result
    }

    // MARK: 图片

    private func convert(_ items: [URL], to type: String) throws -> Outcome {
        var made: [URL] = []
        for (i, item) in items.enumerated() {
            if host.cancelled { throw Cancelled() }
            host.progress(items.count > 1 ? Double(i) / Double(items.count) : nil, L("正在转换 \(item.lastPathComponent)"))
            let folder = item.deletingLastPathComponent(), name = item.deletingPathExtension().lastPathComponent + "." + type
            made.append(try autoreleasepool { try inWorkspace(near: folder) { work in
                let file = work.appendingPathComponent(name)
                try Picture.convert(item, to: file, type: type, work: work) { try self.tool($0, $1) }
                return try place(file, in: folder)
            } })
        }
        return Outcome(text: made.count == 1 ? L("已转换为“\(made[0].lastPathComponent)”") : L("已转换 \(made.count) 张图片"), reveal: made)
    }

    // MARK: 小工具

    /// 每一项各放进一个同名文件夹。
    private func wrap(_ items: [URL]) throws -> Outcome {
        var made: [URL] = []
        for item in items {
            let folder = free(item.deletingLastPathComponent().appendingPathComponent(Kind.stem(item), isDirectory: true))
            try fm.createDirectory(at: folder, withIntermediateDirectories: false)
            do { try fm.moveItem(at: item, to: folder.appendingPathComponent(item.lastPathComponent)) }
            catch { rmdir(folder.path); throw error }
            made.append(folder)
        }
        return Outcome(text: made.count == 1 ? L("已放进“\(made[0].lastPathComponent)”") : L("已建好 \(made.count) 个文件夹"), reveal: made)
    }

    /// 把里面的东西搬到外面一层，空壳移到废纸篓。
    private func dissolve(_ items: [URL]) throws -> Outcome {
        var made: [URL] = []
        for item in items.sorted(by: { $0.pathComponents.count > $1.pathComponents.count }) {          // 里外都选中时，先拆里面的
            if host.cancelled { throw Cancelled() }
            guard isDirectory(item), !isLink(item), Kind.isFolder(item), try item.resourceValues(forKeys: [.isPackageKey]).isPackage != true else { throw Failure(message: L("“\(item.lastPathComponent)”不是普通文件夹，没有拆开。"), detail: done(made)) }
            let parent = item.deletingLastPathComponent()
            // 里面可能有和文件夹同名的东西，先给文件夹换个名字让路
            let shell = parent.appendingPathComponent(".xmenu-\(UUID().uuidString.prefix(8))", isDirectory: true)
            try fm.moveItem(at: item, to: shell)
            do {
                for name in try fm.contentsOfDirectory(atPath: shell.path) where ![".DS_Store", "Icon\r", ".localized"].contains(name) {
                    if host.cancelled { throw Cancelled() }
                    let from = shell.appendingPathComponent(name), to = free(parent.appendingPathComponent(name, isDirectory: isDirectory(from) && !isLink(from)))
                    try fm.moveItem(at: from, to: to)
                    made.append(to)
                }
            } catch {
                let back = free(item)
                let home = (try? fm.moveItem(at: shell, to: back)) != nil ? back : shell
                if error is Cancelled { throw error }
                throw Failure(message: L("没能完全解散“\(item.lastPathComponent)”。"), detail: error.localizedDescription + L("\n没搬出来的在“\(home.lastPathComponent)”里") + (home == shell ? L("（隐藏文件夹，按 ⇧⌘. 可以看到）。") : L("。")))
            }
            let empty = free(parent.appendingPathComponent(item.lastPathComponent, isDirectory: true))
            try fm.moveItem(at: shell, to: empty)
            try trash(empty)
        }
        return Outcome(text: made.isEmpty ? L("文件夹是空的，已移到废纸篓") : L("已取出 \(made.count) 项"), reveal: made)
    }

    /// 有一个没锁就全锁上，否则全解开。
    private func lock(_ items: [URL]) throws -> Outcome {
        let on = try items.contains { try $0.resourceValues(forKeys: [.isUserImmutableKey]).isUserImmutable != true }
        for var i in items { var v = URLResourceValues(); v.isUserImmutable = on; try i.setResourceValues(v) }
        return Outcome(text: on ? L("已锁定 \(items.count) 项") : L("已解锁 \(items.count) 项"))
    }

    private func hideExtension(_ items: [URL]) throws -> Outcome {
        let on = try items.contains { try $0.resourceValues(forKeys: [.hasHiddenExtensionKey]).hasHiddenExtension != true }
        for var i in items { var v = URLResourceValues(); v.hasHiddenExtension = on; try i.setResourceValues(v) }
        return Outcome(text: on ? L("\(items.count) 项已隐藏扩展名") : L("\(items.count) 项已显示扩展名"))
    }

    private func allowWrite(_ items: [URL]) throws -> Outcome {
        for var i in items {
            var v = URLResourceValues(); v.isUserImmutable = false; try i.setResourceValues(v)
            var s = stat()                                            // 要看链接指向的那个文件：chmod 改的是它
            guard stat(i.path, &s) == 0, chmod(i.path, s.st_mode & 0o7777 | (isDirectory(i) ? 0o700 : 0o600)) == 0 else { throw Failure(message: L("没有权限修改“\(i.lastPathComponent)”。"), detail: L("它属于别的用户或系统，需要在“显示简介”里改。")) }
        }
        return Outcome(text: L("\(items.count) 项现在可以写入了"))
    }

    private func fixNames(_ items: [URL]) throws -> Outcome {
        let plan = items.compactMap { i in Mojibake.repair(i.lastPathComponent).map { (i, $0) } }
        guard !plan.isEmpty else { return Outcome(text: L("没有认出乱码，名字没有改")) }
        guard host.confirm(L("要改成这些名字吗？"), plan.map { "\($0.0.lastPathComponent)  →  \($0.1)" }, L("改名")) else { throw Cancelled() }
        let made = try plan.map { from, name in
            let to = free(from.deletingLastPathComponent().appendingPathComponent(name, isDirectory: isDirectory(from))); try fm.moveItem(at: from, to: to); return to
        }
        return Outcome(text: L("已修复 \(made.count) 个名字"), reveal: made)
    }

    // MARK: 底层

    /// 在目标所在的磁盘上开一个临时文件夹，用完就删。成品最后才挪出来，所以中途取消不会留下半成品。
    private func inWorkspace<T>(near folder: URL, _ body: (URL) throws -> T) throws -> T {
        guard access(folder.path, W_OK) == 0 else { throw Failure(message: L("“\(folder.lastPathComponent)”不允许写入。"), detail: L("请先把文件移到别的文件夹再试。")) }
        let work = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: folder, create: true)
        defer { remove(work) }
        return try body(work)
    }
    /// 删自己的临时文件。压缩包里可能带着只读文件夹，要先放开才删得掉。
    private func remove(_ u: URL) {
        guard exists(u), (try? fm.removeItem(at: u)) == nil else { return }
        let all = fm.enumerator(at: u, includingPropertiesForKeys: nil)
        chflags(u.path, 0); chmod(u.path, 0o700)
        while let i = all?.nextObject() as? URL { if !isLink(i) { chflags(i.path, 0); if isDirectory(i) { chmod(i.path, 0o700) } } }
        try? fm.removeItem(at: u)
    }
    private func place(_ file: URL, in folder: URL, named name: String? = nil) throws -> URL {
        if host.cancelled { throw Cancelled() }
        let to = free(folder.appendingPathComponent(name ?? file.lastPathComponent, isDirectory: isDirectory(file)))
        try fm.moveItem(at: file, to: to)                             // 目标若恰好刚被占用会报错，不会覆盖
        return to
    }
    private func trash(_ u: URL) throws {
        do {
            // 测试时用假的废纸篓，不往真的里面塞东西
            if ProcessInfo.processInfo.environment["XMENU_HOME"] != nil {
                let bin = Store.folder.appendingPathComponent("Trash", isDirectory: true)
                try fm.createDirectory(at: bin, withIntermediateDirectories: true); try fm.moveItem(at: u, to: free(bin.appendingPathComponent(u.lastPathComponent)))
            } else { try fm.trashItem(at: u, resultingItemURL: nil) }
        } catch { throw Failure(message: L("没能把“\(u.lastPathComponent)”移到废纸篓。"), detail: error.localizedDescription) }
    }

    /// 不重名的位置：“a.txt”被占就用“a 2.txt”。
    func free(_ u: URL) -> URL {
        guard exists(u) else { return u }
        let folder = u.deletingLastPathComponent(), isFolder = Kind.isFolder(u), ext = isFolder ? "" : u.pathExtension
        let base = isFolder || ext.isEmpty ? u.lastPathComponent : u.deletingPathExtension().lastPathComponent
        for n in 2... {
            let next = folder.appendingPathComponent("\(base) \(n)" + (ext.isEmpty ? "" : "." + ext), isDirectory: u.hasDirectoryPath)
            if !exists(next) { return next }
        }
        fatalError()
    }
    private func exists(_ u: URL) -> Bool { var s = stat(); return lstat(u.path, &s) == 0 }          // 断掉的链接也算存在
    private func isLink(_ u: URL) -> Bool { var s = stat(); return lstat(u.path, &s) == 0 && s.st_mode & S_IFMT == S_IFLNK }
    private func isDirectory(_ u: URL) -> Bool { var d: ObjCBool = false; return fm.fileExists(atPath: u.path, isDirectory: &d) && d.boolValue }
    private func real(_ u: URL) -> String { realpath(u.path, nil).map { p in defer { Darwin.free(p) }; return String(cString: p) } ?? u.path }

    /// 运行命令行工具，边读边报进度。密码走标准输入，不出现在进程列表里。
    @discardableResult func tool(_ exe: URL, _ arguments: [String], input: String? = nil) throws -> (code: Int32, output: String) {
        if host.cancelled { throw Cancelled() }
        let p = Process(), out = Pipe(), give = Pipe()
        p.executableURL = exe; p.arguments = arguments
        p.environment = ["PATH": "/usr/bin:/bin", "LANG": "zh_CN.UTF-8", "LC_ALL": "zh_CN.UTF-8", "TMPDIR": NSTemporaryDirectory()]
        p.standardOutput = out; p.standardError = out; p.standardInput = give
        try p.run()
        host.process = p; defer { host.process = nil }
        if host.cancelled { p.terminate() }                          // 恰好在启动的一瞬间点了取消
        if let input, !host.cancelled { try? give.fileHandleForWriting.write(contentsOf: Data(input.utf8)) }
        try? give.fileHandleForWriting.close()
        var log = Data(), shown = -1
        while case let chunk = out.fileHandleForReading.availableData, !chunk.isEmpty {
            log.append(chunk)
            if log.count > 65536 { log.removeFirst(log.count - 32768) }
            let text = String(decoding: chunk, as: UTF8.self)
            // 只认每段开头的百分数，文件名里的“200%”不算
            for part in text.split(whereSeparator: { "\u{8}\r\n".contains($0) }).reversed() {
                let t = part.drop { $0 == " " }, digits = t.prefix { $0.isNumber }
                guard (1...3).contains(digits.count), t.dropFirst(digits.count).first == "%", let v = Int(digits), v <= 100 else { continue }
                if v != shown { shown = v; host.progress(Double(v) / 100, nil) }
                break
            }
        }
        p.waitUntilExit()
        if host.cancelled { throw Cancelled() }
        // 进度靠退格键擦写，留给用户看的只要真正的句子
        let lines = String(decoding: log, as: UTF8.self).components(separatedBy: CharacterSet(charactersIn: "\n\r\u{8}")).map { $0.trimmingCharacters(in: .whitespaces) }
        return (p.terminationStatus, lines.filter { !$0.isEmpty && $0.range(of: #"^\d+%|^\d+M? Scan"#, options: .regularExpression) == nil }.suffix(8).joined(separator: "\n"))
    }
}

/// 判断 zip 里的文件名是不是旧式中文编码（Windows 常见，不处理就是乱码）。
enum ZipNames {
    static func isLegacyChinese(_ file: URL) -> Bool {
        guard let h = try? FileHandle(forReadingFrom: file), let size = try? h.seekToEnd() else { return false }
        defer { try? h.close() }
        let tail = min(size, 65557)
        guard (try? h.seek(toOffset: size - tail)) != nil, let end = try? h.readToEnd(), end.count >= 22 else { return false }
        let e = [UInt8](end)
        guard let at = stride(from: e.count - 22, through: 0, by: -1).first(where: { e[$0] == 0x50 && e[$0 + 1] == 0x4b && e[$0 + 2] == 5 && e[$0 + 3] == 6 }) else { return false }
        func u32(_ b: [UInt8], _ i: Int) -> UInt64 { (0..<4).reduce(0) { $0 | UInt64(b[i + $1]) << (8 * UInt64($1)) } }
        var length = u32(e, at + 12), start = u32(e, at + 16)
        if length == 0xffffffff || start == 0xffffffff, at >= 20 {                // 超过 4 GB 的，真正的位置记在前面另一处
            let k = at - 20
            guard u32(e, k) == 0x07064b50, (try? h.seek(toOffset: u32(e, k + 8) | u32(e, k + 12) << 32)) != nil, let more = try? h.read(upToCount: 56), more.count == 56 else { return false }
            let z = [UInt8](more)
            guard u32(z, 0) == 0x06064b50 else { return false }
            length = u32(z, 40) | u32(z, 44) << 32; start = u32(z, 48) | u32(z, 52) << 32
        }
        guard start < size, length <= size - start, (try? h.seek(toOffset: start)) != nil, let raw = try? h.read(upToCount: Int(min(length, 32 << 20))) else { return false }
        let b = [UInt8](raw)
        var i = 0, legacy = false
        while i + 46 <= b.count, b[i] == 0x50, b[i + 1] == 0x4b, b[i + 2] == 1, b[i + 3] == 2 {
            let n = Int(b[i + 28]) | Int(b[i + 29]) << 8, skip = (Int(b[i + 30]) | Int(b[i + 31]) << 8) + (Int(b[i + 32]) | Int(b[i + 33]) << 8)
            guard i + 46 + n <= b.count else { break }
            let name = Data(b[(i + 46)..<(i + 46 + n)])
            if b[i + 9] & 8 == 0, name.contains(where: { $0 > 127 }), String(data: name, encoding: .utf8) == nil {
                guard String(data: name, encoding: .gb18030) != nil else { return false }
                legacy = true
            }
            i += 46 + n + skip
        }
        return legacy
    }
}

extension String.Encoding {
    static let gb18030 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
    static let cp437 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.dosLatinUS.rawValue)))
}

/// 认出常见的几种乱码：中文被当成西文、UTF-8 被当成 GBK、网址里的 %E4%BD%A0。
enum Mojibake {
    static func repair(_ name: String) -> String? {
        let s = name.precomposedStringWithCanonicalMapping
        if s.contains("%"), let d = s.removingPercentEncoding, d != s, d.contains(where: isChinese) { return clean(d) }
        // 当成 GBK 读出来的 UTF-8：转回去恰好是合法 UTF-8，几乎不可能是巧合
        if s.contains(where: { !$0.isASCII }), let d = s.data(using: .gb18030), let t = String(data: d, encoding: .utf8), t != s, t.contains(where: isChinese) { return clean(t) }
        guard !s.contains(where: isChinese) else { return nil }
        for wrong in [String.Encoding.cp437, .isoLatin1, .windowsCP1252, .macOSRoman] {
            guard let d = s.data(using: wrong), d.contains(where: { $0 > 127 }) else { continue }
            if let t = String(data: d, encoding: .utf8), t.contains(where: isChinese) { return clean(t) }
        }
        for wrong in [String.Encoding.cp437, .isoLatin1, .windowsCP1252, .macOSRoman] {
            // 两个以上常用汉字、且没有冒出生僻字，才算认出来；免得把 café 之类改坏
            guard let d = s.data(using: wrong), let t = String(data: d, encoding: .gb18030) else { continue }
            let odd = t.filter { !$0.isASCII }
            if odd.count >= 2, odd.allSatisfy({ isChinese($0) || "，。、（）《》“”！？：；—·【】".contains($0) }), let level = t.data(using: .gb18030), common(level) { return clean(t) }
        }
        return nil
    }
    private static func isChinese(_ c: Character) -> Bool { c.unicodeScalars.contains { (0x4e00...0x9fff).contains($0.value) } }
    /// GB2312 一级常用字占大多数。
    private static func common(_ d: Data) -> Bool {
        let b = [UInt8](d); var i = 0, good = 0, all = 0
        while i < b.count { if b[i] < 128 { i += 1; continue }; all += 1; if (0xb0...0xd7).contains(b[i]), i + 1 < b.count, b[i + 1] >= 0xa1 { good += 1 }; i += 2 }
        return good * 10 >= all * 7
    }
    private static func clean(_ s: String) -> String { s.replacingOccurrences(of: "/", with: ":").replacingOccurrences(of: "\0", with: "") }
}
