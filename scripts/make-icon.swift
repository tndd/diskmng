// 濃い台紙に二重の輪のサンバーストを描き、艶を付けたアプリアイコンを作る: swift make-icon.swift <out.iconset>
// 寸法の根拠は docs/design.md の「アイコン」
import AppKit

let out = CommandLine.arguments[1]
try FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)

func rgb(_ hex: Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}
func mix(_ hex: Int, _ other: NSColor, _ amount: CGFloat) -> NSColor {
    rgb(hex).blended(withFraction: amount, of: other)!
}
let blue = 0x4C8DFF, indigo = 0x6C63E8, teal = 0x8CC8E4
let green = 0x6BD072, yellow = 0xFBC23C, pink = 0xF0587A

/// 1024 四方の座標で描く。影だけは座標の拡大縮小が効かないので、scale を掛ける
struct Artist {
    let scale: CGFloat
    /// Apple の型: 1024 のうち 824 が台紙、角の丸みは 186
    let plate = NSRect(x: 100, y: 100, width: 824, height: 824)
    let radius: CGFloat = 186
    let center = NSPoint(x: 512, y: 512)

    func shadow(_ color: NSColor, down: CGFloat, blur: CGFloat, _ body: () -> Void) {
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = color
        shadow.shadowOffset = NSSize(width: 0, height: -down * scale)
        shadow.shadowBlurRadius = blur * scale
        shadow.set()
        body()
        NSGraphicsContext.restoreGraphicsState()
    }

    /// 上から光が当たった、明るい縁
    func rim(_ path: NSBezierPath, _ alpha: CGFloat, width: CGFloat) {
        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        let context = NSGraphicsContext.current!.cgContext
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        path.lineWidth = width * 2
        NSColor.white.withAlphaComponent(alpha).setStroke()
        path.stroke()
        context.setBlendMode(.destinationIn)
        NSGradient(starting: .white, ending: .clear)!.draw(
            from: NSPoint(x: path.bounds.midX, y: path.bounds.maxY),
            to: NSPoint(x: path.bounds.midX, y: path.bounds.minY), options: [.drawsBeforeStartingLocation])
        context.endTransparencyLayer()
        NSGraphicsContext.restoreGraphicsState()
    }

    /// 隣との隙間の幅が内側でも外側でも同じになる扇形。上から光を当てた艶を付ける
    func slice(_ inner: CGFloat, _ outer: CGFloat, _ start: CGFloat, _ end: CGFloat, _ color: Int) {
        let round: CGFloat = 9, inset: CGFloat = 8 + round
        let low = inner + round, high = outer - round
        let outside = asin(inset / high), inside = asin(inset / low)
        let from = start * .pi / 180, to = end * .pi / 180
        let core = CGMutablePath()
        core.addArc(center: center, radius: high, startAngle: from + outside, endAngle: to - outside, clockwise: false)
        core.addArc(center: center, radius: low, startAngle: to - inside, endAngle: from + inside, clockwise: true)
        core.closeSubpath()
        let path = NSBezierPath(cgPath: core.union(core.copy(
            strokingWithWidth: round * 2, lineCap: .round, lineJoin: .round, miterLimit: 1)))
        shadow(.black.withAlphaComponent(0.5), down: 8, blur: 18) {
            rgb(color).setFill()
            path.fill()
        }
        // 明るさは図全体で1つの光に揃える。扇形ごとに変えると、ばらばらに見える
        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        NSGradient(colors: [mix(color, .white, 0.16), rgb(color), mix(color, .black, 0.14)])!
            .draw(in: NSRect(x: 186, y: 186, width: 652, height: 652), angle: -90)
        // 筒のように、輪の真ん中を少し明るくする
        let middle = (inner + outer) / 2
        for step in 0..<10 {
            let width = (outer - inner) * (0.62 - CGFloat(step) * 0.055)
            let band = NSBezierPath()
            band.appendArc(withCenter: center, radius: middle + (outer - inner) * 0.12, startAngle: start, endAngle: end)
            band.lineWidth = width
            NSColor.white.withAlphaComponent(0.026).setStroke()
            band.stroke()
        }
        NSGraphicsContext.restoreGraphicsState()
        rim(path, 0.75, width: 4)
    }

    func icon() {
        let shape = NSBezierPath(roundedRect: plate, xRadius: radius, yRadius: radius)
        shadow(.black.withAlphaComponent(0.32), down: 10, blur: 24) {
            rgb(0x24272E).setFill()
            shape.fill()
        }
        NSGradient(starting: rgb(0x454A56), ending: rgb(0x1B1D22))!.draw(in: shape, angle: -90)
        // 左上からの光。輪の色を濁らせないように、輪の後ろに敷く
        NSGraphicsContext.saveGraphicsState()
        shape.addClip()
        NSGradient(starting: .white.withAlphaComponent(0.30), ending: .white.withAlphaComponent(0))!.draw(
            fromCenter: NSPoint(x: 330, y: 960), radius: 0, toCenter: NSPoint(x: 330, y: 960), radius: 720, options: [])
        NSGraphicsContext.restoreGraphicsState()

        slice(112, 212, 0, 150, blue)
        slice(112, 212, 150, 260, teal)
        slice(112, 212, 260, 360, yellow)
        slice(226, 326, 0, 90, blue)
        slice(226, 326, 92, 130, indigo)
        slice(226, 326, 152, 220, green)
        slice(226, 326, 262, 312, pink)

        rim(shape, 0.5, width: 5)
    }
}

func bitmap(_ pixels: Int, _ body: () -> Void) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let previous = NSGraphicsContext.current
    let context = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = context
    context.cgContext.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
    body()
    NSGraphicsContext.current = previous
    return rep
}

for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale
        let rep = bitmap(pixels) {
            Artist(scale: CGFloat(pixels) / 1024).icon()
        }
        let name = "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
        try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out + "/" + name))
    }
}
