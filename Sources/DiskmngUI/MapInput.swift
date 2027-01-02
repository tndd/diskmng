import AppKit
import SwiftUI

/// 描画順に並んだ、その時点の枠。親と子が重なるときは手前の子を優先する。
struct MapFrame {
    let rects: [CGRect]

    func index(at point: CGPoint?) -> Int? {
        guard let point else { return nil }
        return rects.lastIndex { $0.contains(point) }
    }
}

/// クリック回数とメニューを開いた位置は、ポインタの移動履歴から推測せずイベントから取る。
struct MapInput: NSViewRepresentable {
    let frame: MapFrame
    let click: (Int, NSEvent.ModifierFlags) -> Void
    let menu: (Int) -> NSMenu?

    func makeNSView(context: Context) -> Surface { Surface() }

    func updateNSView(_ view: Surface, context: Context) {
        view.input = self
    }

    final class Surface: NSView {
        var input: MapInput?
        private var press: (input: MapInput, index: Int, flags: NSEvent.ModifierFlags)?
        override var isFlipped: Bool { true }

        override func mouseDown(with event: NSEvent) {
            press = nil
            if event.modifierFlags.contains(.control) {
                super.mouseDown(with: event)
                return
            }
            let point = convert(event.locationInWindow, from: nil)
            guard event.clickCount == 1, let input, let index = input.frame.index(at: point) else { return }
            press = (input, index, event.modifierFlags)
        }

        override func mouseUp(with event: NSEvent) {
            defer { press = nil }
            let point = convert(event.locationInWindow, from: nil)
            // 押している間に図が動いても、押した枠を基準にする。別の枠へドラッグしたら取り消す。
            guard let press, press.input.frame.index(at: point) == press.index else { return }
            press.input.click(press.index, press.flags)
        }

        override func menu(for event: NSEvent) -> NSMenu? {
            let point = convert(event.locationInWindow, from: nil)
            guard let input, let index = input.frame.index(at: point) else { return nil }
            return input.menu(index)
        }
    }
}
