import DiskmngCore
import SwiftUI

/// 画面下に浮かぶ帯。どの画面でも1本だけにし、今いちばん必要なものを出す
struct BottomBar: View {
    @Environment(AppModel.self) private var model
    /// 結果のお知らせを大きく出しているか。しばらくしたら小さくする
    @State private var noticing = false

    /// 削除中の表示は、すぐ終わる時にちらつかないよう少し遅れて出す
    @State private var showsWork = false

    private enum Kind { case work, scan, result, selection, notice, none }

    private var hasNotice: Bool { model.lastRemoval != nil || model.emptied != nil }

    private func kind(_ chosen: [Chosen]) -> Kind {
        if model.removing != nil && showsWork { return .work }
        if model.isScanning && !model.isBuilding { return .scan }
        if hasNotice && noticing { return .result }
        // 図では、右の情報の中に操作を置く。図を隠さないため
        if model.actsInInspector { return .none }
        if !chosen.isEmpty && !model.isBuilding { return .selection }
        return hasNotice ? .notice : .none
    }

    var body: some View {
        let chosen = model.chosen, kind = kind(chosen)
        ZStack(alignment: .bottom) {
            switch kind {
            case .work: if let removing = model.removing { RemovingBar(progress: removing).transition(Self.rise) }
            case .scan: ScanPill().transition(Self.rise)
            case .result: RemovalBanner().transition(Self.rise)
            case .selection: SelectionBar(chosen: chosen).transition(Self.rise)
            case .notice: notice.transition(.scale(scale: 0.7, anchor: .bottomTrailing).combined(with: .opacity))
            case .none: EmptyView()
            }
        }
        .frame(maxWidth: 820)
        .padding(.horizontal, 16)
        .padding(.bottom, 14)
        .animation(.snappy(duration: 0.28), value: kind)
        .task(id: model.removing != nil) {
            showsWork = false
            guard model.removing != nil else { return }
            try? await Task.sleep(for: .milliseconds(200))
            if !Task.isCancelled { showsWork = true }
        }
        .task(id: model.noticeCount) {
            guard hasNotice else { return }
            noticing = true
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled { noticing = false }
        }
        // 新しく選び始めたら、お知らせより選んだものを優先する
        .onChange(of: chosen.count) { old, new in if new > old { noticing = false } }
    }

    private static let rise = AnyTransition.move(edge: .bottom).combined(with: .opacity)

    /// 小さくしたお知らせ。押すと元の大きさに戻る
    private var notice: some View {
        HStack {
            Spacer()
            Button { noticing = true } label: {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.safety(.regenerable))
                    Text(ByteFormat.string(model.emptied ?? model.lastRemoval?.size ?? 0)).monospacedDigit()
                }
                .font(.callout.weight(.medium))
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(.regularMaterial, in: Capsule())
                .overlay { Capsule().strokeBorder(.primary.opacity(0.1)) }
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help("直前の削除の結果を見る")
        }
    }
}

extension AppModel {
    var actsInInspector: Bool { section == .disk && showsInspector }
}

/// 一覧の最後が帯に隠れないようにする余白。帯が出ている時だけ空ける
struct BarSpace: View {
    @Environment(AppModel.self) private var model
    let section: Section

    var body: some View {
        let inDisk = section == .disk && model.showsInspector
        let shown = model.removing != nil || model.isScanning
            || !inDisk && (model.lastRemoval != nil || model.emptied != nil || !model.chosen(in: section).isEmpty)
        Color.clear.frame(height: shown ? 84 : 16)
    }
}

/// 選んだものの合計と、消す操作。全部の画面で共通
private struct SelectionBar: View {
    @Environment(AppModel.self) private var model
    let chosen: [Chosen]

    var body: some View {
        let careful = chosen.count { $0.level != .regenerable }
        let total = chosen.reduce(0) { $0 + $1.size }
        ActionBar {
            Text("\(chosen.count)件・\(ByteFormat.string(total))")
                .font(.headline).monospacedDigit().contentTransition(.numericText())
                .animation(soft(0.25), value: total)
            if careful > 0 { SafetyBadge(level: .caution, count: careful) }
            Spacer()
            if model.lastRemoval?.trashed.isEmpty == false {
                Button("直前の削除を元に戻す", systemImage: "arrow.uturn.backward") { Task { await model.undoRemoval() } }
                    .labelStyle(.iconOnly)
                    .help("直前の削除を元に戻す")
            }
            Button("解除") { model.clearChoice() }
            RemoveButtons(chosen: chosen)
        }
        .disabled(model.isBusy)
        .animation(soft(0.25), value: model.isBusy)
    }
}

/// 「ディスク」の画面で、右の情報の下に置く操作
struct InspectorActions: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let chosen = model.chosen
        if !chosen.isEmpty || model.lastRemoval?.trashed.isEmpty == false {
            VStack(spacing: 8) {
                if chosen.count > 1 {
                    HStack {
                        Text("\(chosen.count)件・\(ByteFormat.string(chosen.reduce(0) { $0 + $1.size }))")
                            .font(.headline).monospacedDigit().contentTransition(.numericText())
                        Spacer()
                        Button("解除") { model.clearChoice() }.controlSize(.small)
                    }
                }
                if !chosen.isEmpty { RemoveButtons(chosen: chosen, wide: true).probed("remove") }
                if model.lastRemoval?.trashed.isEmpty == false {
                    Button { Task { await model.undoRemoval() } } label: {
                        Label("直前の削除を元に戻す", systemImage: "arrow.uturn.backward").frame(maxWidth: .infinity)
                    }
                }
            }
            .controlSize(.large)
            .disabled(model.isBusy)
            .padding(16)
        }
    }
}

/// 消すボタンと、完全に消す時の確認
private struct RemoveButtons: View {
    @Environment(AppModel.self) private var model
    @State private var confirming = false
    let chosen: [Chosen]
    /// 幅いっぱいに縦に並べる
    var wide = false

    var body: some View {
        Group {
            if chosen.allSatisfy({ $0.level == .regenerable }) {
                // 作り直せるものはゴミ箱に置いても空きが増えないので、確かめてからそのまま消せるようにする
                Button { remove(permanently: false) } label: { label("ゴミ箱に入れる") }
                Button { confirming = true } label: { label("すぐに空ける…") }.buttonStyle(PillStyle(prominent: true))
            } else {
                HStack(spacing: 12) {
                    PermanentMenu { confirming = true }
                    Button { remove(permanently: false) } label: { label("ゴミ箱に入れる") }
                        .buttonStyle(PillStyle(prominent: true))
                }
            }
        }
        .confirmationDialog("\(chosen.count)件(\(ByteFormat.string(chosen.reduce(0) { $0 + $1.size })))を完全に削除しますか?",
                            isPresented: $confirming) {
            Button("完全に削除", role: .destructive) { remove(permanently: true) }
        } message: {
            Text("ゴミ箱に入れずに消します。この操作は取り消せません。\n"
                 + chosen.sorted { $0.size > $1.size }.prefix(5).map { Paths.short($0.path) }.joined(separator: "\n")
                 + (chosen.count > 5 ? "\nほか\(chosen.count - 5)件" : ""))
        }
    }

    private func label(_ title: String) -> some View { Text(title).frame(maxWidth: wide ? .infinity : nil) }

    private func remove(permanently: Bool) { Task { await model.remove(chosen, permanently: permanently) } }
}

/// 削除や復元の途中。かけらが吸い込まれ(元に戻す時は出ていき)、線が進み具合を示す
private struct RemovingBar: View {
    let progress: RemovalProgress

    private var title: String {
        switch progress.kind {
        case .trash: "ゴミ箱に入れています"
        case .delete: "削除しています"
        case .empty: "ゴミ箱を空にしています"
        case .restore: "元の場所に戻しています"
        }
    }

    var body: some View {
        ActionBar {
            Pieces(outward: progress.kind == .restore)
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.headline)
                if progress.total > 0 {
                    SizeBar(share: Double(progress.done) / Double(progress.total), color: Palette.safety(.regenerable))
                        .animation(.smooth, value: progress.done)
                }
            }
            Spacer(minLength: 0)
            if progress.total > 0 {
                Text("\(progress.done) / \(progress.total)").font(.callout).monospacedDigit().foregroundStyle(.secondary)
                    .contentTransition(.numericText()).animation(.snappy, value: progress.done)
            }
        }
    }
}

/// 削除の結果。ゴミ箱に入れただけでは空きが増えないので、続きの操作をここに出す
private struct RemovalBanner: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ActionBar {
            DoneMark()
            if let freed = model.emptied {
                text("\(ByteFormat.string(freed)) の空きを取り戻しました")
            } else if let removal = model.lastRemoval {
                text("\(removal.count)項目(\(ByteFormat.string(removal.size)))を"
                     + (removal.freed == nil ? "ゴミ箱に入れました" : "削除しました"),
                     removal.freed.map { "空き容量 +\(ByteFormat.string($0))" })
            }
            Spacer()
            if model.emptied == nil, let removal = model.lastRemoval, removal.freed == nil {
                if !removal.trashed.isEmpty {
                    Button("元に戻す") { Task { await model.undoRemoval() } }
                }
                Button("ゴミ箱を空にする…") { model.confirmsEmptying = true }.disabled(model.trashSize == nil)
            }
            Button("閉じる", systemImage: "xmark") { model.dismissRemoval() }
                .labelStyle(.iconOnly).buttonStyle(.borderless)
        }
        .disabled(model.isBusy)
    }

    private func text(_ title: String, _ note: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.headline)
            if let note { Text(note).font(.caption).foregroundStyle(.secondary) }
        }
    }
}

/// 終わったことを知らせる、弾むチェック
struct DoneMark: View {
    @State private var done = false

    var body: some View {
        Image(systemName: "checkmark.circle.fill").font(.title).foregroundStyle(Palette.safety(.regenerable))
            .symbolEffect(.bounce, value: done)
            .onAppear { done = true }
    }
}

/// 取り消せない操作は、隣のボタンと押し間違えないようにメニューの中に置く
struct PermanentMenu: View {
    let action: () -> Void

    var body: some View {
        Menu("その他の操作", systemImage: "ellipsis.circle") {
            Button("完全に削除…", role: .destructive, action: action)
        }
        .labelStyle(.iconOnly)
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
    }
}

/// 帯の地。macOS 26 以降はガラス、それより前は半透明の板
struct ActionBar<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        let row = HStack(spacing: 12) { content }.padding(.horizontal, 18).padding(.vertical, 11)
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            row.glassEffect(.regular, in: .capsule)
        } else {
            plate(row)
        }
        #else
        plate(row)
        #endif
    }

    private func plate(_ row: some View) -> some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return row.background(.thickMaterial, in: shape)
            .overlay { shape.strokeBorder(.primary.opacity(0.1)) }
            .shadow(color: .black.opacity(0.18), radius: 14, y: 5)
    }
}
