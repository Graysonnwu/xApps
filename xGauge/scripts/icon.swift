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
    ctx.addPath(tile); ctx.setFillColor(c(0.1, 0.6, 0.6)); ctx.fillPath()
    ctx.restoreGState()
    ctx.addPath(tile); ctx.clip()
    ctx.drawLinearGradient(gradient([c(0.36, 0.86, 0.78), c(0.05, 0.62, 0.66), c(0.02, 0.34, 0.50)]), start: CGPoint(x: 160, y: 924), end: CGPoint(x: 860, y: 100), options: [])
    ctx.drawRadialGradient(gradient([c(1, 1, 1, 0.32), c(1, 1, 1, 0)]), startCenter: CGPoint(x: 330, y: 860), startRadius: 0, endCenter: CGPoint(x: 330, y: 860), endRadius: 520, options: [])

    // 仪表：底环、用量弧、指针
    let center = CGPoint(x: 512, y: 470), start = CGFloat.pi * 1.2, sweep = CGFloat.pi * 1.4
    ctx.setLineCap(.round); ctx.setLineWidth(76)
    ctx.addArc(center: center, radius: 264, startAngle: start, endAngle: start - sweep, clockwise: true); ctx.setStrokeColor(c(1, 1, 1, 0.22)); ctx.strokePath()
    ctx.addArc(center: center, radius: 264, startAngle: start, endAngle: start - sweep * 0.66, clockwise: true); ctx.setStrokeColor(c(1, 1, 1, 0.96)); ctx.strokePath()
    let angle = start - sweep * 0.66
    ctx.setLineWidth(40)
    ctx.move(to: center); ctx.addLine(to: CGPoint(x: center.x + cos(angle) * 150, y: center.y + sin(angle) * 150)); ctx.strokePath()
    ctx.setFillColor(c(1, 1, 1)); ctx.fillEllipse(in: CGRect(x: center.x - 46, y: center.y - 46, width: 92, height: 92))
    return ctx.makeImage()!
}

for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let rep = NSBitmapImageRep(cgImage: render(size * scale))
        let name = "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
        try! rep.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent(name))
    }
}
