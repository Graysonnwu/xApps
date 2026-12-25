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
    ctx.addPath(tile); ctx.setFillColor(c(0.3, 0.3, 0.8)); ctx.fillPath()
    ctx.restoreGState()
    ctx.addPath(tile); ctx.clip()
    ctx.drawLinearGradient(gradient([c(0.62, 0.48, 1.0), c(0.36, 0.32, 0.92), c(0.16, 0.18, 0.60)]), start: CGPoint(x: 160, y: 924), end: CGPoint(x: 860, y: 100), options: [])
    ctx.drawRadialGradient(gradient([c(1, 1, 1, 0.32), c(1, 1, 1, 0)]), startCenter: CGPoint(x: 330, y: 860), startRadius: 0, endCenter: CGPoint(x: 330, y: 860), endRadius: 520, options: [])

    // 触控板
    let pad = CGPath(roundedRect: CGRect(x: 212, y: 286, width: 600, height: 452), cornerWidth: 72, cornerHeight: 72, transform: nil)
    ctx.addPath(pad); ctx.setFillColor(c(1, 1, 1, 0.18)); ctx.fillPath()
    ctx.addPath(pad); ctx.setStrokeColor(c(1, 1, 1, 0.55)); ctx.setLineWidth(8); ctx.strokePath()
    // 三个指尖，中间那个最亮
    for (x, y, alpha) in [(356.0, 486.0, 0.62), (512.0, 548.0, 1.0), (668.0, 486.0, 0.62)] as [(CGFloat, CGFloat, CGFloat)] {
        ctx.saveGState()
        if alpha == 1 { ctx.setShadow(offset: .zero, blur: 60, color: c(1, 1, 1, 0.8)) }
        ctx.setFillColor(c(1, 1, 1, alpha)); ctx.fillEllipse(in: CGRect(x: x - 58, y: y - 58, width: 116, height: 116))
        ctx.restoreGState()
    }
    return ctx.makeImage()!
}

for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let rep = NSBitmapImageRep(cgImage: render(size * scale))
        let name = "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
        try! rep.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent(name))
    }
}
