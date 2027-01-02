import AppKit
import SwiftUI
@testable import DiskmngUI

/// ウィンドウを画面の外に置いて描き、操作する。アプリは前面に出さず、マウスも動かさない
@MainActor final class Offscreen {
    private final class Window: NSWindow {
        // 前面でなくても、矢印キーとフォーカスの枠が本番と同じになるように
        override var isKeyWindow: Bool { true }
        override var canBecomeKey: Bool { true }
        // 受け手のないキー(フォーカスを外して押すテスト)で、実行する人の Mac に警告音を鳴らさない
        override func noResponder(for eventSelector: Selector) {
            if eventSelector != #selector(keyDown(with:)) { super.noResponder(for: eventSelector) }
        }
    }

    let probe = ViewProbe()
    private let window: Window
    private let host: NSView

    init(_ content: some View, model: AppModel, width: CGFloat, height: CGFloat) async throws {
        // Dock にも出さず、前面に出られないようにする
        NSApplication.shared.setActivationPolicy(.prohibited)
        let root = content
            .environment(model)
            .environment(\.probe, probe)
            .tint(model.theme.accent)
            .frame(width: width, height: height)
            .background(Color(nsColor: .windowBackgroundColor))
        host = NSHostingView(rootView: root)
        window = Window(contentRect: NSRect(x: -20000, y: -20000, width: width, height: height),
                        styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        // 実行する人の外観の設定で絵が変わらないようにする
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = host
        window.orderBack(nil)
        try await settle()
    }

    func close() { window.close() }

    // MARK: - 待つ

    /// 位置が 0.6 秒間変わらなくなるまで待つ。列を開いた 0.4 秒後の横送りも含める
    func settle() async throws {
        var last = "", same = 0
        for _ in 0..<80 {
            try await Task.sleep(for: .milliseconds(100))
            let now = "\(probe.frames.sorted { $0.key < $1.key })\(scrollViews.map(\.contentView.bounds.origin))"
            same = now == last ? same + 1 : 0
            last = now
            if same >= 6 { return }
        }
        throw Failure(description: "画面が落ち着きません")
    }

    struct Failure: Error, CustomStringConvertible { var description: String }

    // MARK: - スクロール

    private var scrollViews: [NSScrollView] {
        func find(_ view: NSView) -> [NSScrollView] {
            ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap(find)
        }
        return find(host)
    }

    /// probed を付けた枠と同じ場所にある NSScrollView
    private func scrollView(_ name: String) throws -> NSScrollView {
        let target = try frame(name)
        let found = scrollViews.first { view in
            let rect = view.convert(view.bounds, to: nil)
            return abs(rect.minX - target.minX) < 1 && abs(rect.width - target.width) < 1
        }
        guard let found else { throw Failure(description: "\(name) のスクロールがありません") }
        return found
    }

    /// 今のスクロール位置と、端まで送った時の位置
    func scroll(_ name: String) throws -> (x: CGFloat, y: CGFloat, maxX: CGFloat, maxY: CGFloat) {
        let view = try scrollView(name)
        let now = view.contentView.bounds, all = view.documentView?.frame.size ?? .zero
        return (now.minX, now.minY, max(0, all.width - now.width), max(0, all.height - now.height))
    }

    func scroll(_ name: String, toY y: CGFloat) async throws {
        let view = try scrollView(name)
        view.contentView.scroll(to: NSPoint(x: view.contentView.bounds.minX, y: y))
        view.reflectScrolledClipView(view.contentView)
        try await settle()
    }

    // MARK: - 位置と操作

    func frame(_ name: String) throws -> CGRect {
        guard let frame = probe.frames[name] else { throw Failure(description: "\(name) は描かれていません") }
        return frame
    }

    /// 名前を付けた枠の真ん中(offset だけずらした所)を押す。count が 2 ならダブルクリック
    func click(_ name: String, count: Int = 1, offset: CGSize = .zero,
               modifiers: NSEvent.ModifierFlags = []) async throws {
        let frame = try frame(name)
        let point = NSPoint(x: frame.midX + offset.width, y: host.bounds.height - frame.midY - offset.height)
        guard host.bounds.contains(point), let target = host.hitTest(point) else {
            throw Failure(description: "\(name) は画面の外にあります: \(frame)")
        }
        // window.sendEvent では前面にないアプリのクリックが届かないので、当たった NSView に直接渡す
        for number in 1...count {
            if number > 1 { try await Task.sleep(for: .milliseconds(120)) }
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                guard let event = NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: modifiers,
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: number, clickCount: number, pressure: 1) else { continue }
                if type == .leftMouseDown { target.mouseDown(with: event) } else { target.mouseUp(with: event) }
            }
        }
        try await settle()
    }

    /// 枠の左上から測った点を右クリックする
    func rightClick(_ name: String, at start: CGPoint) async throws {
        let frame = try frame(name)
        let point = NSPoint(x: frame.minX + start.x, y: host.bounds.height - frame.minY - start.y)
        guard let target = host.hitTest(point),
              let event = NSEvent.mouseEvent(with: .rightMouseDown, location: point, modifierFlags: [],
                                             timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: window.windowNumber, context: nil,
                                             eventNumber: 1, clickCount: 1, pressure: 1)
        else { throw Failure(description: "\(name) を右クリックできません") }
        target.rightMouseDown(with: event)
        try await settle()
    }

    /// 枠の左上から測った点をつかみ、縦と横に by だけ動かして離す。動かすたびに moved を呼ぶ
    func drag(_ name: String, from start: CGPoint, by offset: CGSize, steps: Int = 5,
              moved: () throws -> Void = {}) async throws {
        let frame = try frame(name)
        let from = NSPoint(x: frame.minX + start.x, y: host.bounds.height - frame.minY - start.y)
        guard let target = host.hitTest(from) else { throw Failure(description: "\(name) をつかめません") }
        func send(_ type: NSEvent.EventType, _ share: CGFloat) {
            let point = NSPoint(x: from.x + offset.width * share, y: from.y - offset.height * share)
            guard let event = NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)
            else { return }
            switch type {
            case .leftMouseDown: target.mouseDown(with: event)
            case .leftMouseUp: target.mouseUp(with: event)
            default: target.mouseDragged(with: event)
            }
        }
        send(.leftMouseDown, 0)
        for step in 1...steps {
            try await Task.sleep(for: .milliseconds(30))
            try moved()
            send(.leftMouseDragged, CGFloat(step) / CGFloat(steps))
        }
        send(.leftMouseUp, 1)
        try await settle()
    }

    enum Key: UInt16 {
        case left = 123, right = 124, down = 125, up = 126, `return` = 36, escape = 53

        var characters: String {
            let code = switch self {
            case .left: NSLeftArrowFunctionKey
            case .right: NSRightArrowFunctionKey
            case .down: NSDownArrowFunctionKey
            case .up: NSUpArrowFunctionKey
            case .return: 13
            case .escape: 27
            }
            return String(UnicodeScalar(code)!)
        }
    }

    private func event(_ key: Key) throws -> NSEvent {
        guard let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: key == .return || key == .escape ? [] : [.numericPad, .function],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
            characters: key.characters, charactersIgnoringModifiers: key.characters, isARepeat: false,
            keyCode: key.rawValue) else { throw Failure(description: "キーを作れません") }
        return event
    }

    /// 検索欄などへキー入力が移った後のように、どこにもフォーカスがない状態にする
    func dropFocus() async throws {
        window.makeFirstResponder(nil)
        try await settle()
    }

    func press(_ key: Key) async throws {
        window.sendEvent(try event(key))
        try await settle()
    }

    /// キーを押してから描き終わるまでに、このスレッドが使った CPU 時間(ミリ秒)。
    /// 経過時間で測ると、他の処理を待った分まで入り、混んでいる機械で失敗する
    func time(_ key: Key) throws -> Double {
        let event = try event(key), start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        window.sendEvent(event)
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
        return Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start) / 1_000_000
    }

    // MARK: - 画像

    /// .build/ui-snapshots に書き出す
    func snapshot(_ name: String) throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../.build/ui-snapshots").standardized
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard let image = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
            throw Failure(description: "画像を作れません")
        }
        host.cacheDisplay(in: host.bounds, to: image)
        try image.representation(using: .png, properties: [:])?
            .write(to: folder.appendingPathComponent(name + ".png"))
    }
}
