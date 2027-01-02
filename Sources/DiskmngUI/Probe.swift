import SwiftUI

/// テストで、描いた位置を確かめるための記録。アプリでは環境に入れないので何もしない
@MainActor final class ViewProbe {
    /// 名前ごとの、ウィンドウの左上を原点にした枠
    var frames: [String: CGRect] = [:]
    /// 列をつなぐ帯の形。縦の位置は帯の枠の上端から
    var bands: [String: Band] = [:]
    /// 行を作ったフォルダ。作るたびに足す
    var built: [String] = []

    struct Band: Equatable {
        var top, bottom, start, end: CGFloat
    }
}

private struct ViewProbeKey: EnvironmentKey { static let defaultValue: ViewProbe? = nil }

extension EnvironmentValues {
    var probe: ViewProbe? {
        get { self[ViewProbeKey.self] }
        set { self[ViewProbeKey.self] = newValue }
    }
}

private struct Probed: ViewModifier {
    @Environment(\.probe) private var probe
    let name: String

    func body(content: Content) -> some View {
        if let probe {
            content
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { probe.frames[name] = $0 }
                .onDisappear { probe.frames[name] = nil }
        } else {
            content
        }
    }
}

extension View {
    func probed(_ name: String) -> some View { modifier(Probed(name: name)) }
}
