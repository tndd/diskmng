// サンバーストを描いたアプリアイコンを作る: swift make-icon.swift <out.iconset>
import AppKit

let out = CommandLine.arguments[1]
try FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)

func draw(_ pixels: Int) -> Data {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(pixels)
    let frame = NSRect(x: s * 0.1, y: s * 0.1, width: s * 0.8, height: s * 0.8)
    NSColor(calibratedWhite: 0.14, alpha: 1).setFill()
    NSBezierPath(roundedRect: frame, xRadius: s * 0.18, yRadius: s * 0.18).fill()
    let center = NSPoint(x: s / 2, y: s / 2)
    func ring(_ inner: CGFloat, _ outer: CGFloat, _ spans: [(CGFloat, CGFloat, NSColor)]) {
        for (start, end, color) in spans {
            let path = NSBezierPath()
            path.appendArc(withCenter: center, radius: s * outer, startAngle: start, endAngle: end)
            path.appendArc(withCenter: center, radius: s * inner, startAngle: end, endAngle: start, clockwise: true)
            path.close()
            color.setFill()
            path.fill()
        }
    }
    ring(0.11, 0.21, [(2, 148, .systemBlue), (152, 258, .systemTeal), (262, 358, .systemOrange)])
    ring(0.225, 0.32, [(2, 88, .systemBlue), (92, 130, .systemIndigo), (152, 220, .systemGreen), (262, 312, .systemPink)])
    return rep.representation(using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
        try draw(size * scale).write(to: URL(fileURLWithPath: out + "/" + name))
    }
}
