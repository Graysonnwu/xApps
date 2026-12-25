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
    ctx.addPath(tile); ctx.setFillColor(c(0.1, 0.35, 0.4)); ctx.fillPath()
    ctx.restoreGState()
    ctx.addPath(tile); ctx.clip()
    ctx.drawLinearGradient(gradient([c(0.20, 0.66, 0.68), c(0.10, 0.40, 0.52), c(0.05, 0.15, 0.30)]), start: CGPoint(x: 160, y: 924), end: CGPoint(x: 860, y: 100), options: [])
    ctx.drawRadialGradient(gradient([c(1, 1, 1, 0.32), c(1, 1, 1, 0)]), startCenter: CGPoint(x: 330, y: 860), startRadius: 0, endCenter: CGPoint(x: 330, y: 860), endRadius: 520, options: [])

    // 半合的笔记本：底座、斜着的屏幕，屏幕与底座之间透出一点光
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: 90, color: c(1.0, 0.86, 0.45, 0.95))
    ctx.addPath(CGPath(roundedRect: CGRect(x: 300, y: 372, width: 424, height: 34), cornerWidth: 17, cornerHeight: 17, transform: nil))
    ctx.setFillColor(c(1.0, 0.92, 0.66)); ctx.fillPath()
    ctx.restoreGState()
    ctx.addPath(CGPath(roundedRect: CGRect(x: 226, y: 312, width: 572, height: 56), cornerWidth: 28, cornerHeight: 28, transform: nil))
    ctx.setFillColor(c(1, 1, 1, 0.96)); ctx.fillPath()
    ctx.move(to: CGPoint(x: 262, y: 414)); ctx.addLine(to: CGPoint(x: 762, y: 414)); ctx.addLine(to: CGPoint(x: 706, y: 560)); ctx.addLine(to: CGPoint(x: 318, y: 560)); ctx.closePath()
    ctx.setLineJoin(.round); ctx.setLineWidth(36); ctx.setStrokeColor(c(1, 1, 1, 0.55)); ctx.setFillColor(c(1, 1, 1, 0.55)); ctx.drawPath(using: .fillStroke)
    // 在线的小圆点
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: 50, color: c(0.4, 1, 0.6, 0.9))
    ctx.setFillColor(c(0.45, 0.98, 0.62)); ctx.fillEllipse(in: CGRect(x: 476, y: 640, width: 72, height: 72))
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
