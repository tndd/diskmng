// 白い台紙に二重の輪のサンバーストを描いたアプリアイコンを作る: swift make-icon.swift <out.iconset>
import AppKit

let out = CommandLine.arguments[1]
try FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)

func rgb(_ hex: Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}
// アプリ内のテーマ「ビビッド」(Theme.swift)と同じ6色
let blue = rgb(0x3A86FF), teal = rgb(0x7CC4E0), yellow = rgb(0xF9BB2D)
let indigo = rgb(0x6460E6), green = rgb(0x5FD068), pink = rgb(0xF0506A)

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

    /// 隣との隙間の幅が内側でも外側でも同じになる扇形を並べた輪
    func ring(_ inner: CGFloat, _ outer: CGFloat, _ slices: [(CGFloat, CGFloat, NSColor)]) {
        // 同じ色の線を重ねて角を丸めるので、その分だけ内側に描く
        let round: CGFloat = 12, gap: CGFloat = small ? 14 : 9
        let low = inner + round / 2, high = outer - round / 2, inset = gap + round / 2
        for (start, end, color) in slices {
            let outside = asin(inset / high) * 180 / .pi, inside = asin(inset / low) * 180 / .pi
            let path = NSBezierPath(), center = NSPoint(x: 512, y: 512)
            path.appendArc(withCenter: center, radius: high, startAngle: start + outside, endAngle: end - outside)
            path.appendArc(withCenter: center, radius: low, startAngle: end - inside, endAngle: start + inside,
                           clockwise: true)
            path.close()
            path.lineJoinStyle = .round
            path.lineWidth = round
            color.set()
            path.fill()
            path.stroke()
        }
    }
    ring(112, 212, [(0, 150, blue), (150, 260, teal), (260, 360, yellow)])
    ring(226, 326, [(0, 90, blue), (92, 130, indigo), (152, 220, green), (262, 312, pink)])

    return rep.representation(using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
        try draw(size * scale).write(to: URL(fileURLWithPath: out + "/" + name))
    }
}
