import AppKit
import CryptoKit

/// 图片的重活都在一次性子进程里做，干完即退。
///
/// 实测：主进程只要碰过一次 30 MB 的图，释放后 malloc 仍会把这些空块留着并计入占用
/// （vmmap 里的 “Malloc Large (empty)”），malloc_zone_pressure_relief 也收不回来。
/// 换成子进程后，主进程里从不出现原图，占用才能真正保持平稳。
enum Helper {
    /// 要取的内容。`uti` 为空表示挑这一项里最好的图片格式，并生成小图。
    struct Request: Codable { var item: Int, uti: String?, wantsText = false }

    struct Fetched: Codable {
        var item: Int, uti: String, blob: String, bytes: Int
        var hash: String?, width: Int?, height: Int?, thumb: String?, preview: String?
        var text: String?
        var files: [String] { [blob, thumb, preview].compactMap { $0 } }
    }

    // MARK: 主进程一侧

    /// 让子进程读取剪贴板里的图片等大块内容，直接存进 `directory`。
    static func capture(_ requests: [Request], changeCount: Int, into directory: URL) -> [Fetched] {
        guard !requests.isEmpty, let json = try? JSONEncoder().encode(requests) else { return [] }
        // 先写进本次专用的目录，成功才移出来；子进程中途出错或被终止，半成品随目录一起删除
        let fm = FileManager.default, staging = directory.appendingPathComponent("tmp-" + UUID().uuidString)
        guard (try? fm.createDirectory(at: staging, withIntermediateDirectories: false)) != nil else { return [] }
        defer { try? fm.removeItem(at: staging) }
        guard let output = run(["--capture", String(changeCount), staging.path], input: json),
              let fetched = try? JSONDecoder().decode([Fetched].self, from: output) else { return [] }
        return fetched.filter { item in
            func keep(_ name: String) -> Bool { (try? fm.moveItem(at: staging.appendingPathComponent(name), to: directory.appendingPathComponent(name))) != nil }
            guard keep(item.blob) else { return false }
            for name in [item.thumb, item.preview].compactMap({ $0 }) { _ = keep(name) }
            return true
        }
    }

    struct Entry: Codable { var item: Int, uti: String, file: String?, data: Data? }

    /// `changeCount` 即使写入失败也有意义：剪贴板已经被清空过，不能当成用户的操作。
    struct Written: Codable { var changeCount: Int, ok: Bool }

    /// 让子进程把内容写进剪贴板。
    static func write(_ entries: [Entry]) -> Written? {
        guard let json = try? JSONEncoder().encode(entries) else { return nil }
        return run(["--write"], input: json).flatMap { try? JSONDecoder().decode(Written.self, from: $0) }
    }

    private static func run(_ arguments: [String], input: Data? = nil) -> Data? {
        guard let executable = Bundle.main.executableURL else { return nil }
        let process = Process(), pipe = Pipe()
        process.executableURL = executable
        process.arguments = arguments
        process.standardOutput = pipe
        let stdin = input.map { _ in Pipe() }
        process.standardInput = stdin ?? FileHandle.nullDevice
        do { try process.run() } catch { NSLog("xPaste: 子进程启动失败 %@", String(describing: error)); return nil }
        // 读剪贴板时可能卡在内核里等来源 App，SIGTERM 未必有用
        let timeout = DispatchWorkItem { if process.isRunning { kill(process.processIdentifier, SIGKILL) } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 30, execute: timeout)
        if let stdin, let input {
            try? stdin.fileHandleForWriting.write(contentsOf: input)
            try? stdin.fileHandleForWriting.close()
        }
        let output = try? pipe.fileHandleForReading.readToEnd()
        process.waitUntilExit()
        timeout.cancel()
        return process.terminationReason == .exit && process.terminationStatus == 0 ? output ?? Data() : nil
    }

    // MARK: 子进程一侧

    /// 在 NSApplication 创建之前调用。是子进程任务就执行并退出，否则直接返回。
    static func runIfRequested() {
        let a = CommandLine.arguments
        switch a.count > 1 ? a[1] : "" {
        case "--capture" where a.count == 4:
            guard let count = Int(a[2]), let input = try? FileHandle.standardInput.readToEnd(), let requests = try? JSONDecoder().decode([Request].self, from: input),
                  let json = try? JSONEncoder().encode(fetch(requests, count, URL(fileURLWithPath: a[3]))) else { exit(1) }
            FileHandle.standardOutput.write(json)
            exit(0)
        case "--write":
            guard let json = try? FileHandle.standardInput.readToEnd(), let entries = try? JSONDecoder().decode([Entry].self, from: json),
                  let written = writeEntries(entries), let output = try? JSONEncoder().encode(written) else { exit(1) }
            FileHandle.standardOutput.write(output)
            exit(0)
        #if TESTDRIVER
        case "--access":
            print(NSPasteboard.general.accessBehavior.rawValue, terminator: "")
            exit(0)
        #endif
        default: return
        }
    }

    private static func fetch(_ requests: [Request], _ changeCount: Int, _ directory: URL) -> [Fetched] {
        let pasteboard = Monitor.testPasteboard ?? .general
        guard pasteboard.changeCount == changeCount, let items = pasteboard.pasteboardItems else { return [] }
        // 先全部读出，确认期间剪贴板没被换掉，再做耗时的转码
        let read: [(Request, String, Data)] = requests.compactMap { request in
            guard items.indices.contains(request.item) else { return nil }
            let types = Set(items[request.item].types.map(\.rawValue))
            guard let uti = request.uti ?? (UTI.images + [UTI.pdf]).first(where: types.contains),
                  let data = items[request.item].data(forType: .init(uti)), !data.isEmpty, data.count <= 512 << 20 else { return nil }
            return (request, uti, data)
        }
        guard pasteboard.changeCount == changeCount else { return [] }
        return read.compactMap { request, uti, data in
            request.uti == nil ? picture(request.item, uti, data, directory) : raw(request, uti, data, directory)
        }
    }

    private static func raw(_ request: Request, _ uti: String, _ data: Data, _ directory: URL) -> Fetched? {
        let name = UUID().uuidString
        guard (try? data.write(to: directory.appendingPathComponent(name))) != nil else { return nil }
        let text = request.wantsText && uti == UTI.rtfd ? NSAttributedString(rtfd: data, documentAttributes: nil)?.string : nil
        return Fetched(item: request.item, uti: uti, blob: name, bytes: data.count, text: text)
    }

    private static func picture(_ item: Int, _ original: String, _ data: Data, _ directory: URL) -> Fetched? {
        let pdf = original == UTI.pdf ? Imaging.pdf(data) : nil
        let source = pdf == nil ? Imaging.source(data) : nil
        guard pdf != nil || source != nil else { return nil }
        var uti = original
        func path(_ name: String) -> URL { directory.appendingPathComponent(name) }
        func save(_ image: CGImage?) -> String? {
            guard let encoded = image.flatMap(Imaging.encode) else { return nil }
            let name = UUID().uuidString
            return (try? encoded.write(to: path(name))) == nil ? nil : name
        }
        let blob = UUID().uuidString
        // 只有 TIFF 时无损转成 PNG 存盘，体积通常小一个数量级
        if uti == UTI.tiff, let source, Imaging.fitsPNG(source), Imaging.write(source, as: .png, to: path(blob)) {
            uti = UTI.png
        } else if (try? data.write(to: path(blob))) == nil { return nil }
        // 按存盘内容算指纹：TIFF 来源存成 PNG 后再写回剪贴板，仍能认出是同一张图
        guard let stored = try? Data(contentsOf: path(blob), options: .alwaysMapped) else { return nil }
        let size = pdf?.size ?? source.flatMap(Imaging.pixelSize)
        func small(_ box: CGSize) -> CGImage? { pdf.flatMap { Imaging.thumbnail($0, box: box) } ?? source.flatMap { Imaging.thumbnail($0, box: box) } }
        return Fetched(item: item, uti: uti, blob: blob, bytes: stored.count, hash: Store.hash([Data("image".utf8), stored]),
                       width: size.map { Int($0.width) }, height: size.map { Int($0.height) },
                       thumb: save(small(Theme.thumbBox)), preview: save(small(Theme.previewBox)))
    }

    private static func writeEntries(_ entries: [Entry]) -> Written? {
        var all: [(item: Int, uti: String, data: Data)] = []
        for entry in entries {
            guard let data = entry.data ?? entry.file.flatMap({ try? Data(contentsOf: URL(fileURLWithPath: $0), options: .alwaysMapped) }) else { continue }
            all.append((entry.item, entry.uti, data))
        }
        // 有些 App 只认 TIFF，补上一份。超大图（约 3000 万像素以上）不补，免得系统剪贴板服务吃掉几百 MB
        for index in Set(all.map(\.item)) where !all.contains(where: { $0.item == index && $0.uti == UTI.tiff }) {
            guard let image = all.first(where: { $0.item == index && UTI.images.contains($0.uti) }), let source = Imaging.source(image.data),
                  let size = Imaging.pixelSize(source), size.width * size.height <= 30_000_000 else { continue }
            if let tiff = Imaging.convert(source, to: .tiff) { all.append((index, UTI.tiff, tiff)) }
        }
        guard !all.isEmpty else { return nil }
        let pasteboard = Monitor.testPasteboard ?? .general
        let items = Writer.items(all)
        pasteboard.clearContents()
        let ok = pasteboard.writeObjects(items)
        return Written(changeCount: pasteboard.changeCount, ok: ok)
    }
}
