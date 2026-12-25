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
    ctx.addPath(tile); ctx.setFillColor(c(0.2, 0.4, 0.95)); ctx.fillPath()
    ctx.restoreGState()
    ctx.addPath(tile); ctx.clip()
    ctx.drawLinearGradient(gradient([c(0.24, 0.80, 0.92), c(0.20, 0.45, 0.98), c(0.36, 0.24, 0.90)]), start: CGPoint(x: 160, y: 924), end: CGPoint(x: 860, y: 100), options: [])
    ctx.drawRadialGradient(gradient([c(1, 1, 1, 0.35), c(1, 1, 1, 0)]), startCenter: CGPoint(x: 330, y: 860), startRadius: 0, endCenter: CGPoint(x: 330, y: 860), endRadius: 520, options: [])

    // 三张错开的玻璃卡片，最前一张带内容线
    func card(_ rect: CGRect, _ angle: CGFloat, _ alpha: CGFloat) {
        ctx.saveGState()
        ctx.translateBy(x: rect.midX, y: rect.midY); ctx.rotate(by: angle * .pi / 180); ctx.translateBy(x: -rect.midX, y: -rect.midY)
        let path = CGPath(roundedRect: rect, cornerWidth: 64, cornerHeight: 64, transform: nil)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 40, color: c(0.05, 0.05, 0.35, 0.35))
        ctx.addPath(path); ctx.setFillColor(c(1, 1, 1, alpha)); ctx.fillPath()
        ctx.restoreGState()
        ctx.addPath(path); ctx.setStrokeColor(c(1, 1, 1, min(1, alpha + 0.3))); ctx.setLineWidth(5); ctx.strokePath()
        ctx.restoreGState()
    }
    card(CGRect(x: 330, y: 330, width: 364, height: 452), 14, 0.22)
    card(CGRect(x: 322, y: 306, width: 372, height: 460), 5, 0.38)
    card(CGRect(x: 312, y: 270, width: 384, height: 474), -5, 0.95)
    ctx.saveGState()
    ctx.translateBy(x: 504, y: 507); ctx.rotate(by: -5 * .pi / 180); ctx.translateBy(x: -504, y: -507)
    func bar(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ color: CGColor) {
        ctx.addPath(CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: h / 2, cornerHeight: h / 2, transform: nil)); ctx.setFillColor(color); ctx.fillPath()
    }
    bar(366, 640, 200, 40, c(0.22, 0.45, 0.98))
    bar(366, 562, 276, 28, c(0.55, 0.62, 0.78, 0.75))
    bar(366, 504, 236, 28, c(0.55, 0.62, 0.78, 0.75))
    let picture = CGPath(roundedRect: CGRect(x: 366, y: 324, width: 276, height: 142), cornerWidth: 28, cornerHeight: 28, transform: nil)
    ctx.addPath(picture); ctx.clip()
    ctx.drawLinearGradient(gradient([c(0.40, 0.86, 0.93), c(0.36, 0.42, 0.97)]), start: CGPoint(x: 366, y: 466), end: CGPoint(x: 642, y: 324), options: [])
    ctx.setFillColor(c(1, 1, 1, 0.9)); ctx.fillEllipse(in: CGRect(x: 566, y: 400, width: 40, height: 40))
    ctx.move(to: CGPoint(x: 366, y: 324)); ctx.addLine(to: CGPoint(x: 460, y: 424)); ctx.addLine(to: CGPoint(x: 530, y: 356)); ctx.addLine(to: CGPoint(x: 572, y: 390)); ctx.addLine(to: CGPoint(x: 642, y: 324))
    ctx.closePath(); ctx.setFillColor(c(1, 1, 1, 0.55)); ctx.fillPath()
    ctx.restoreGState()
    return ctx.makeImage()!
}

for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let rep = NSBitmapImageRep(cgImage: render(size * scale))
        try rep.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent("icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"))
    }
}
