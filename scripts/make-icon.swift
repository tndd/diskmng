// 容量の地図の上に、すりガラスのディスクを載せたアプリアイコンを作る: swift make-icon.swift <out.iconset>
// 寸法の根拠は docs/design.md の「アイコン」
import AppKit
import CoreImage

let out = CommandLine.arguments[1]
try FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)

func rgb(_ hex: Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}
func mix(_ hex: Int, _ other: NSColor, _ amount: CGFloat) -> NSColor {
    rgb(hex).blended(withFraction: amount, of: other)!
}
// アプリ内の標準テーマ(Theme.swift)と同じ4色
let blue = 0x4285F4, green = 0x3FA757, yellow = 0xF9BB2D, red = 0xE5483B
let phi = (1 + sqrt(5.0)) / 2

/// 1024 四方の座標で描く。影だけは座標の拡大縮小が効かないので、scale を掛ける
struct Artist {
    let scale: CGFloat
    /// Apple の型: 1024 のうち 824 が台紙、角の丸みは 186
    let plate = NSRect(x: 100, y: 100, width: 824, height: 824)
    let radius: CGFloat = 186
    let margin: CGFloat = 40
    let gap: CGFloat = 20
    var box: NSRect { plate.insetBy(dx: margin, dy: margin) }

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

    func tile(_ rect: NSRect, _ color: Int) {
        // 外周は台紙と同心の角で切り抜き、残った角も線の重ねで丸める
        let round: CGFloat = 26
        let outer = CGPath(roundedRect: box.insetBy(dx: round, dy: round), cornerWidth: radius - margin - round,
                           cornerHeight: radius - margin - round, transform: nil)
        let core = CGPath(rect: rect.insetBy(dx: round, dy: round), transform: nil).intersection(outer)
        let path = NSBezierPath(cgPath: core.union(core.copy(
            strokingWithWidth: round * 2, lineCap: .round, lineJoin: .round, miterLimit: 1)))
        shadow(mix(color, .black, 0.45).withAlphaComponent(0.42), down: 6, blur: 14) {
            rgb(color).setFill()
            path.fill()
        }
        NSGradient(colors: [mix(color, .white, 0.16), mix(color, .white, 0.03), mix(color, .black, 0.05)])!
            .draw(in: path, angle: -90)
        rim(path, 0.65, width: 5)
    }

    /// 台紙と、黄金比で分け続けた地図
    func base() {
        let shape = NSBezierPath(roundedRect: plate, xRadius: radius, yRadius: radius)
        shadow(.black.withAlphaComponent(0.3), down: 10, blur: 24) {
            NSColor.white.setFill()
            shape.fill()
        }
        NSGradient(starting: .white, ending: rgb(0xE6EAF1))!.draw(in: shape, angle: -90)

        let wide = (box.width - gap) / phi, narrow = box.width - gap - wide
        let tall = (box.height - gap) / phi, short = box.height - gap - tall
        let left = (narrow - gap) / phi, x = box.minX + wide + gap
        tile(NSRect(x: box.minX, y: box.minY, width: wide, height: box.height), blue)
        tile(NSRect(x: x, y: box.maxY - tall, width: narrow, height: tall), red)
        tile(NSRect(x: x, y: box.minY, width: left, height: short), yellow)
        tile(NSRect(x: x + left + gap, y: box.minY, width: narrow - gap - left, height: short), green)
    }

    /// 後ろの地図をぼかして透かした、ガラスのディスク
    func disk() {
        func circle(_ radius: CGFloat) -> NSBezierPath {
            NSBezierPath(ovalIn: NSRect(x: 512 - radius, y: 512 - radius, width: radius * 2, height: radius * 2))
        }
        let size = box.width / phi / 2
        let shape = circle(size)
        shape.append(circle(size / phi / phi).reversed)

        let back = bitmap(1024) { Artist(scale: 1).base() }
        let image = CIImage(bitmapImageRep: back)!
        let blurred = image.clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: ["inputRadius": 30])
            .applyingFilter("CIColorControls", parameters: ["inputSaturation": 1.25, "inputBrightness": 0.03])
        let picture = CIContext().createCGImage(blurred, from: image.extent)!

        shadow(rgb(0x10204A, 0.45), down: 16, blur: 40) {
            NSColor.white.setFill()
            shape.fill()
        }
        NSGraphicsContext.saveGraphicsState()
        shape.addClip()
        NSGraphicsContext.current!.cgContext.draw(picture, in: CGRect(x: 0, y: 0, width: 1024, height: 1024))
        NSGradient(starting: .white.withAlphaComponent(0.46), ending: .white.withAlphaComponent(0.22))!
            .draw(in: shape.bounds, angle: -90)
        NSGraphicsContext.restoreGraphicsState()
        rim(shape, 0.95, width: 7)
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
            let artist = Artist(scale: CGFloat(pixels) / 1024)
            artist.base()
            artist.disk()
        }
        let name = "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
        try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out + "/" + name))
    }
}
