import AppKit
import DiskmngCore
import SwiftUI

/// 設定画面。左の柱の「設定」から開く
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var records = UsageRecorder.isEnabled
    @State private var problem: String?
    @State private var volume = VolumeInfo(path: Paths.dataVolume)

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.0"
    }

    /// 切り替えに失敗したら、実際の状態に戻して理由を出す
    private func setRecords(_ on: Bool) {
        problem = nil
        do { try UsageRecorder.setEnabled(on) } catch { problem = error.localizedDescription }
        records = UsageRecorder.isEnabled
        if on, UsageRecorder.needsApproval {
            problem = "システム設定の「一般 > ログイン項目と機能拡張」で diskmng を許可してください"
        }
    }

    private func chooseCustomRoot() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "選択"
        if panel.runModal() == .OK, let url = panel.url {
            model.customScanRoot = url.path
            model.defaultScanTarget = .custom
        }
    }

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            HeaderRow(section: .settings) {}
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    startupCard(model: $model).rises(0)
                    scanTargetCard.rises(1)
                    themeCard(model: $model).rises(2)
                    if !model.hasFullDiskAccess { AccessNotice().rises(3) }
                    Text("diskmng \(appVersion)")
                        .font(.caption).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                }
                .frame(maxWidth: 820)
                .padding(.horizontal, 24)
                .padding(.top, 4)
                .padding(.bottom, 28)
                .frame(maxWidth: .infinity)
            }
        }
        .onAppear { volume = VolumeInfo(path: Paths.dataVolume) }
    }

    // MARK: - 起動

    private func startupCard(model: Bindable<AppModel>) -> some View {
        Card {
            Text("起動時に開く画面").bold()
            PillPicker(selection: model.startSection,
                       options: StartSection.allCases.map { ($0, $0.title) })
            Divider()
            toggleRow("起動時に自動でスキャンする", isOn: model.scanOnLaunch)
            Divider()
            toggleRow("閉じている間も、1時間ごとに使用量を記録する",
                      isOn: Binding(get: { records }, set: { setRecords($0) }))
            if let problem {
                Text(problem).font(.caption).foregroundStyle(.red)
            }
        }
    }

    private func toggleRow(_ title: String, isOn: Binding<Bool>) -> some View {
        HStack {
            Text(title)
            Spacer(minLength: 0)
            Toggle(title, isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
    }

    // MARK: - スキャン先

    /// 右上の「調べる場所」の一覧と同じ行で選ぶ
    private var scanTargetCard: some View {
        Card {
            Text("デフォルトのスキャン先").bold()
            VStack(spacing: 2) {
                ForEach(DefaultScanTarget.allCases) { option in
                    HStack(spacing: 8) {
                        PlaceRow(symbol: symbol(option), title: option.title, detail: detail(option),
                                 used: option == .dataVolume
                                     ? volume.map { Double($0.used) / Double(max(1, $0.total)) } : nil,
                                 chosen: model.defaultScanTarget == option) {
                            if option == .custom && model.customScanRoot == nil {
                                chooseCustomRoot()
                            } else {
                                withAnimation(soft(0.2)) { model.defaultScanTarget = option }
                            }
                        }
                        if option == .custom && model.customScanRoot != nil {
                            Button("変更…") { chooseCustomRoot() }
                        }
                    }
                }
            }
            // 行の内側の余白の分だけ広げて、記号を見出しの左端に揃える
            .padding(.horizontal, -8)
        }
    }

    private func symbol(_ option: DefaultScanTarget) -> String {
        switch option {
        case .last: "clock.arrow.circlepath"
        case .dataVolume: "internaldrive"
        case .home: "house"
        case .custom: "folder"
        }
    }

    private func detail(_ option: DefaultScanTarget) -> String {
        switch option {
        case .last:
            guard let root = model.root else { return "前回閉じた時の場所" }
            return root == Paths.dataVolume ? "現在: ディスク全体" : "現在: " + Paths.display(root)
        case .dataVolume:
            guard let volume else { return Paths.dataVolume }
            return "空き \(ByteFormat.string(volume.free)) / \(ByteFormat.string(volume.total))"
        case .home:
            return Paths.display(NSHomeDirectory())
        case .custom:
            return model.customScanRoot.map(Paths.display) ?? "フォルダを選択…"
        }
    }

    // MARK: - テーマ

    private func themeCard(model: Bindable<AppModel>) -> some View {
        Card {
            Text("外観").bold()
            PillPicker(selection: model.appearance, options: Appearance.allCases.map { ($0, $0.rawValue) })
            Divider()
            Text("配色").bold()
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                ForEach(Theme.allCases) { theme in
                    ThemeSwatch(theme: theme, selected: self.model.theme == theme) {
                        withAnimation(soft(0.2)) { self.model.theme = theme }
                    }
                }
            }
        }
    }
}

/// 図で使う色の並びを、容量の帯と同じ形で見せる
private struct ThemeSwatch: View {
    @State private var hovering = false
    let theme: Theme
    let selected: Bool
    let action: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 2) {
                    ForEach(0..<4, id: \.self) { Rectangle().fill(theme.mark($0)) }
                }
                .frame(height: 10)
                .clipShape(Capsule())
                Text(theme.title)
                    .font(.callout.weight(selected ? .semibold : .regular))
                    .foregroundStyle(selected ? .primary : .secondary)
                    .lineLimit(1)
            }
            .padding(10)
            .background(.primary.opacity(selected ? 0.1 : hovering ? 0.05 : 0), in: shape)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
