// 生成 App 图标：swift scripts/icon.swift 输出.iconset
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1])
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
let space = CGColorSpace(name: CGColorSpace.displayP3)!
func c(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(colorSpace: space, components: [r, g, b, a])! }
func gradient(_ colors: [CGColor]) -> CGGradient { CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil)! }

func render(_ px: Int) -> CGImage {
    let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)
    let tile = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 186, cornerHeight: 186, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: c(0, 0, 0, 0.3))
    ctx.addPath(tile); ctx.setFillColor(c(0.4, 0.32, 0.9)); ctx.fillPath()
    ctx.restoreGState()
    ctx.addPath(tile); ctx.clip()
    ctx.drawLinearGradient(gradient([c(0.62, 0.52, 1.0), c(0.40, 0.32, 0.92), c(0.20, 0.14, 0.52)]), start: CGPoint(x: 160, y: 924), end: CGPoint(x: 860, y: 100), options: [])
    ctx.drawRadialGradient(gradient([c(1, 1, 1, 0.32), c(1, 1, 1, 0)]), startCenter: CGPoint(x: 330, y: 860), startRadius: 0, endCenter: CGPoint(x: 330, y: 860), endRadius: 520, options: [])

    // 一张菜单：三行，第一行选中，右下是指针
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 40, color: c(0, 0, 0, 0.35))
    ctx.addPath(CGPath(roundedRect: CGRect(x: 268, y: 262, width: 488, height: 500), cornerWidth: 76, cornerHeight: 76, transform: nil))
    ctx.setFillColor(c(1, 1, 1, 0.95)); ctx.fillPath()
    ctx.restoreGState()
    ctx.addPath(CGPath(roundedRect: CGRect(x: 304, y: 612, width: 416, height: 112), cornerWidth: 42, cornerHeight: 42, transform: nil))
    ctx.setFillColor(c(0.36, 0.33, 0.92)); ctx.fillPath()
    for (y, w, color) in [(668, 210, c(1, 1, 1)), (530, 250, c(0.27, 0.25, 0.42)), (424, 180, c(0.27, 0.25, 0.42)), (324, 226, c(0.27, 0.25, 0.42))] as [(CGFloat, CGFloat, CGColor)] {
        ctx.setFillColor(color)
        ctx.fillEllipse(in: CGRect(x: 344, y: y - 22, width: 44, height: 44))
        ctx.addPath(CGPath(roundedRect: CGRect(x: 420, y: y - 15, width: w, height: 30), cornerWidth: 15, cornerHeight: 15, transform: nil)); ctx.fillPath()
    }
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -8), blur: 22, color: c(0, 0, 0, 0.45))
    ctx.translateBy(x: 640, y: 640); ctx.scaleBy(x: 1.5, y: 1.5)
    ctx.addLines(between: [CGPoint(x: 0, y: 0), CGPoint(x: 0, y: -170), CGPoint(x: 39, y: -132), CGPoint(x: 66, y: -194), CGPoint(x: 96, y: -181), CGPoint(x: 69, y: -121), CGPoint(x: 122, y: -121)]); ctx.closePath()
    ctx.setLineJoin(.round); ctx.setLineWidth(16); ctx.setStrokeColor(c(1, 1, 1)); ctx.setFillColor(c(0.1, 0.09, 0.2)); ctx.drawPath(using: .fillStroke)
    ctx.restoreGState()
    return ctx.makeImage()!
}

for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let rep = NSBitmapImageRep(cgImage: render(size * scale))
        let name = "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
        try! rep.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent(name))
    }
}
