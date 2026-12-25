import AppKit
import ImageIO
import UniformTypeIdentifiers

enum Picture {
    static func convert(_ from: URL, to file: URL, type: String, work: URL, tool: (URL, [String]) throws -> (code: Int32, output: String)) throws {
        guard let source = CGImageSourceCreateWithURL(from as CFURL, nil), CGImageSourceGetCount(source) > 0 else { throw Failure(message: L("“\(from.lastPathComponent)”不是能读的图片。")) }
        let name = from.lastPathComponent
        switch type {
        case "png", "heic", "avif", "jpg":
            let uti = ["png": UTType.png, "heic": .heic, "jpg": .jpeg][type] ?? UTType("public.avif")!
            guard let out = CGImageDestinationCreateWithURL(file as CFURL, uti.identifier as CFString, 1, nil) else { throw Failure(message: L("系统不支持写入 \(type.uppercased())。")) }
            let quality = [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary
            // 有透明的转 JPG 要垫白底，否则透明处会变黑；其余原样转，拍摄信息和方向都留着
            if type == "jpg", (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])?[kCGImagePropertyHasAlpha] as? Bool == true {
                CGImageDestinationAddImage(out, try draw(upright(source), name, on: .white), quality)
            } else { CGImageDestinationAddImageFromSource(out, source, 0, quality) }
            guard CGImageDestinationFinalize(out) else { throw Failure(message: L("没能转换“\(name)”。")) }
        case "webp":
            let png = work.appendingPathComponent("in.png")
            try write(upright(source), png)
            guard let cwebp = ["/opt/homebrew/bin/cwebp", "/usr/local/bin/cwebp"].first(where: FileManager.default.isExecutableFile) else {
                throw Failure(message: L("转 WebP 需要先装 webp 工具。"), detail: L("macOS 自己不会写 WebP。在终端运行：brew install webp")) }
            let r = try tool(URL(fileURLWithPath: cwebp), ["-quiet", "-q", "88", "-alpha_q", "100", "-m", "5", png.path, "-o", file.path])
            guard r.code == 0 else { throw Failure(message: L("没能转换“\(name)”。"), detail: r.output) }
        case "icns":
            let set = work.appendingPathComponent("icon.iconset"), image = try upright(source, 1024)
            try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
            for s in [16, 32, 128, 256, 512] { for x in [1, 2] { try write(square(image, s * x, name), set.appendingPathComponent("icon_\(s)x\(s)\(x == 2 ? "@2x" : "").png")) } }
            let r = try tool(URL(fileURLWithPath: "/usr/bin/iconutil"), ["-c", "icns", set.path, "-o", file.path])
            guard r.code == 0 else { throw Failure(message: L("没能生成图标。"), detail: r.output) }
        case "appiconset":          // 直接拖进 Xcode 的 Assets 就能用，Mac 和 iOS 都在里面
            let image = try upright(source, 1024)
            try FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)
            var list: [[String: String]] = [["filename": "ios_1024.png", "idiom": "universal", "platform": "ios", "size": "1024x1024"]]
            try write(draw(square(image, 1024, name), name, on: .white), file.appendingPathComponent("ios_1024.png"))         // iOS 图标不允许透明
            for s in [16, 32, 128, 256, 512] { for x in [1, 2] {
                let one = "mac_\(s)\(x == 2 ? "@2x" : "").png"
                try write(square(image, s * x, name), file.appendingPathComponent(one))
                list.append(["filename": one, "idiom": "mac", "scale": "\(x)x", "size": "\(s)x\(s)"])
            } }
            try JSONSerialization.data(withJSONObject: ["images": list, "info": ["author": "xcode", "version": 1]], options: [.prettyPrinted, .sortedKeys]).write(to: file.appendingPathComponent("Contents.json"))
        default: throw Failure(message: L("不认识的格式：\(type)"))
        }
    }

    /// 按拍摄方向摆正的图，默认原尺寸。
    private static func upright(_ source: CGImageSource, _ limit: Int = .max) throws -> CGImage {
        let p = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let side = max(p?[kCGImagePropertyPixelWidth] as? Int ?? 0, p?[kCGImagePropertyPixelHeight] as? Int ?? 0)
        if side == 0 { guard let i = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw Failure(message: L("图片读不出来。")) }; return i }          // 有的格式不写尺寸
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: min(side, limit)]
        guard let i = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { throw Failure(message: L("图片读不出来。")) }
        return i
    }
    private static func canvas(_ w: Int, _ h: Int, _ space: CGColorSpace?, opaque: Bool) throws -> CGContext {
        let space = space.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: (opaque ? CGImageAlphaInfo.noneSkipLast : .premultipliedLast).rawValue)
            ?? CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: (opaque ? CGImageAlphaInfo.noneSkipLast : .premultipliedLast).rawValue) else { throw Failure(message: L("图片太大，内存不够。")) }
        c.interpolationQuality = .high
        return c
    }
    private static func draw(_ i: CGImage, _ name: String, on color: CGColor?) throws -> CGImage {
        let c = try canvas(i.width, i.height, i.colorSpace, opaque: color != nil), all = CGRect(x: 0, y: 0, width: i.width, height: i.height)
        if let color { c.setFillColor(color); c.fill(all) }
        c.draw(i, in: all)
        guard let out = c.makeImage() else { throw Failure(message: L("图片太大，内存不够。")) }
        return out
    }
    /// 图标要正方形：长边撑满，短边留透明。
    private static func square(_ i: CGImage, _ side: Int, _ name: String) throws -> CGImage {
        let c = try canvas(side, side, i.colorSpace, opaque: false), k = CGFloat(side) / CGFloat(max(i.width, i.height)), w = CGFloat(i.width) * k, h = CGFloat(i.height) * k
        c.draw(i, in: CGRect(x: (CGFloat(side) - w) / 2, y: (CGFloat(side) - h) / 2, width: w, height: h))
        guard let out = c.makeImage() else { throw Failure(message: L("图片太大，内存不够。")) }
        return out
    }
    private static func write(_ i: CGImage, _ to: URL) throws {
        guard let d = CGImageDestinationCreateWithURL(to as CFURL, UTType.png.identifier as CFString, 1, nil) else { throw Failure(message: L("没能写入临时文件。")) }
        CGImageDestinationAddImage(d, i, nil)
        guard CGImageDestinationFinalize(d) else { throw Failure(message: L("没能写入临时文件。")) }
    }
}
