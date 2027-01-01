// 白い台紙に4色のディスクを描いたアプリアイコンを作る: swift make-icon.swift <out.iconset>
// 円グラフから1切れを取り出す形で「ディスクから要らない分を抜く」ことを表す
import AppKit

let out = CommandLine.arguments[1]
try FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)

func rgb(_ hex: Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}
// アプリ内の標準テーマ(Theme.swift)と同じ4色
let blue = rgb(0x4285F4), red = rgb(0xE5483B), yellow = rgb(0xF9BB2D), green = rgb(0x3FA757)

func draw(_ pixels: Int) -> Data {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let graphics = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = graphics
    // 以下は 1024 四方の座標で描く
    graphics.cgContext.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
    let small = pixels <= 32

    let plate = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = .black.withAlphaComponent(0.28)
    shadow.shadowOffset = NSSize(width: 0, height: -10 * CGFloat(pixels) / 1024)
    shadow.shadowBlurRadius = 24 * CGFloat(pixels) / 1024
    shadow.set()
    NSColor.white.setFill()
    plate.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(starting: .white, ending: rgb(0xEEF1F6))!.draw(in: plate, angle: -90)

    /// 隣との隙間の幅が内側でも外側でも同じになる扇形。push は中心から外へずらす量
    func slice(_ start: CGFloat, _ end: CGFloat, _ color: NSColor, inner: CGFloat, outer: CGFloat, push: CGFloat = 0) {
        let gap: CGFloat = small ? 22 : 15
        let middle = (start + end) / 2 * .pi / 180
        let center = NSPoint(x: 500 + cos(middle) * push, y: 500 + sin(middle) * push)
        let outside = asin(gap / outer) * 180 / .pi, inside = asin(gap / inner) * 180 / .pi
        let path = NSBezierPath()
        path.appendArc(withCenter: center, radius: outer, startAngle: start + outside, endAngle: end - outside)
        path.appendArc(withCenter: center, radius: inner, startAngle: end - inside, endAngle: start + inside,
                       clockwise: true)
        path.close()
        // 同じ色の線で角を丸める
        path.lineJoinStyle = .round
        path.lineWidth = 16
        color.set()
        path.fill()
        path.stroke()
    }
    let inner: CGFloat = 112, outer: CGFloat = 288
    slice(90, 228, blue, inner: inner, outer: outer)
    slice(228, 308, green, inner: inner, outer: outer)
    slice(308, 360, yellow, inner: inner, outer: outer)
    slice(0, 90, red, inner: inner, outer: outer, push: small ? 64 : 72)

    return rep.representation(using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
        try draw(size * scale).write(to: URL(fileURLWithPath: out + "/" + name))
    }
}
