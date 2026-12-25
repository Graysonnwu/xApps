import AppKit
import ImageIO
import UniformTypeIdentifiers

/// 全部走 ImageIO 并关闭解码缓存，避免 NSImage 把整张原图留在内存里。
enum Imaging {
    private static let noCache = [kCGImageSourceShouldCache: false] as CFDictionary

    static func source(_ data: Data) -> CGImageSource? { CGImageSourceCreateWithData(data as CFData, noCache) }
    static func source(_ url: URL) -> CGImageSource? { CGImageSourceCreateWithURL(url as CFURL, noCache) }

    /// 考虑 EXIF 方向后的像素尺寸。
    static func pixelSize(_ source: CGImageSource) -> CGSize? {
        guard let p = CGImageSourceCopyPropertiesAtIndex(source, 0, noCache) as? [CFString: Any],
              let w = p[kCGImagePropertyPixelWidth] as? Double, let h = p[kCGImagePropertyPixelHeight] as? Double, w > 0, h > 0 else { return nil }
        let orientation = p[kCGImagePropertyOrientation] as? Int ?? 1
        return orientation >= 5 ? CGSize(width: h, height: w) : CGSize(width: w, height: h)
    }

    /// 缩到能放进 `box`（像素）里，不放大。
    static func thumbnail(_ source: CGImageSource, box: CGSize) -> CGImage? {
        guard let size = pixelSize(source) else { return nil }
        let scale = min(box.width / size.width, box.height / size.height, 1)
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCache: false, kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: max(1, Int((max(size.width, size.height) * scale).rounded())),
        ] as CFDictionary)
    }

    struct PDF { let document: CGPDFDocument, page: CGPDFPage, size: CGSize }

    /// ImageIO 不认 PDF，第一页单独画。
    static func pdf(_ data: Data) -> PDF? {
        guard let document = CGDataProvider(data: data as CFData).flatMap(CGPDFDocument.init), document.isUnlocked, let page = document.page(at: 1) else { return nil }
        let box = page.getBoxRect(.cropBox).size
        guard box.width > 0, box.height > 0 else { return nil }
        return PDF(document: document, page: page, size: page.rotationAngle % 180 == 0 ? box : CGSize(width: box.height, height: box.width))
    }

    /// 衬白底：PDF 大多是透明底黑字，深色界面里会看不见。
    static func thumbnail(_ pdf: PDF, box: CGSize) -> CGImage? {
        let scale = min(box.width / pdf.size.width, box.height / pdf.size.height, 2)
        let w = max(1, (pdf.size.width * scale).rounded()), h = max(1, (pdf.size.height * scale).rounded())
        guard let context = CGContext(data: nil, width: Int(w), height: Int(h), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: w, height: h))
        context.scaleBy(x: scale, y: scale)
        context.concatenate(pdf.page.getDrawingTransform(.cropBox, rect: CGRect(origin: .zero, size: pdf.size), rotate: 0, preserveAspectRatio: true))
        context.drawPDFPage(pdf.page)
        return context.makeImage()
    }

    static func encode(_ image: CGImage) -> Data? {
        let opaque = [.none, .noneSkipLast, .noneSkipFirst].contains(image.alphaInfo)
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, (opaque ? UTType.jpeg : .png).identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        return CGImageDestinationFinalize(dest) ? out as Data : nil
    }

    /// 16 位以上（浮点 HDR）或多页的 TIFF 转 PNG 会丢信息，这时保留原始 TIFF。
    static func fitsPNG(_ source: CGImageSource) -> Bool {
        guard CGImageSourceGetCount(source) == 1, let p = CGImageSourceCopyPropertiesAtIndex(source, 0, noCache) as? [CFString: Any] else { return false }
        return (p[kCGImagePropertyDepth] as? Int ?? 8) <= 16 && p[kCGImagePropertyIsFloat] == nil
    }

    static func convert(_ source: CGImageSource, to type: UTType) -> Data? {
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, type.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImageFromSource(dest, source, 0, noCache)
        return CGImageDestinationFinalize(dest) ? out as Data : nil
    }

    /// 转换格式直接写文件，色彩描述文件和 DPI 随之保留。
    static func write(_ source: CGImageSource, as type: UTType, to url: URL) -> Bool {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else { return false }
        CGImageDestinationAddImageFromSource(dest, source, 0, noCache)
        return CGImageDestinationFinalize(dest)
    }
}
