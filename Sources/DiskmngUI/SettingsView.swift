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
                    startupCard.rises(0)
                    screensCard(model: $model).rises(1)
                    themeCard(model: $model).rises(2)
                    if !model.hasFullDiskAccess { AccessNotice().rises(3) }
                    Text("diskmng \(appVersion)")
                        .font(.caption).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                }
                .frame(maxWidth: 600)
                .padding(.horizontal, 24)
                .padding(.top, 4)
                .padding(.bottom, 28)
                .frame(maxWidth: .infinity)
            }
        }
        .onAppear { volume = VolumeInfo(path: Paths.dataVolume) }
    }

    // MARK: - 起動

    private var startupCard: some View {
        Card {
            Text("起動").bold()
            row("開く画面") {
                Dropdown(title: model.startSection.title) { close in
                    ForEach(StartSection.allCases) { option in
                        ChoiceRow(title: option.title, chosen: model.startSection == option) {
                            model.startSection = option
                            close()
                        }
                    }
                }
            }
            Divider()
            row("スキャン先") {
                Dropdown(title: targetTitle) { close in
                    ForEach(DefaultScanTarget.allCases) { option in
                        ChoiceRow(title: option.title, detail: detail(option),
                                  chosen: model.defaultScanTarget == option) {
                            close()
                            choose(option)
                        }
                    }
                }
            }
            Divider()
            toggleRow("起動時に自動でスキャンする", isOn: Bindable(model).scanOnLaunch)
            Divider()
            toggleRow("閉じている間も、1時間ごとに使用量を記録する",
                      isOn: Binding(get: { records }, set: { setRecords($0) }))
            if let problem {
                Text(problem).font(.caption).foregroundStyle(.red)
            }
        }
    }

    private func row(_ title: String, @ViewBuilder control: () -> some View) -> some View {
        HStack {
            Text(title)
            Spacer(minLength: 12)
            control()
        }
    }

    private func toggleRow(_ title: String, isOn: Binding<Bool>) -> some View {
        row(title) {
            Toggle(title, isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
    }

    /// 指定したフォルダを選んでいる時は、そのフォルダ名を出す
    private var targetTitle: String {
        if model.defaultScanTarget == .custom, let root = model.customScanRoot {
            return (root as NSString).lastPathComponent
        }
        return model.defaultScanTarget.title
    }

    /// 指定したフォルダは、まだ決めていないか、選び直した時に場所を聞く
    private func choose(_ option: DefaultScanTarget) {
        if option == .custom && (model.customScanRoot == nil || model.defaultScanTarget == .custom) {
            chooseCustomRoot()
        } else {
            model.defaultScanTarget = option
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

    // MARK: - 画面ごとの表示

    private func screensCard(model: Bindable<AppModel>) -> some View {
        Card {
            Text("画面ごとの表示").bold()
            screenRow(.disk) {
                PillPicker(selection: model.defaultMode,
                           options: [(.treemap, "マップ"), (.sunburst, "円"), (.list, "リスト")], accented: true)
            }
            Divider()
            screenRow(.files) {
                PillPicker(selection: model.defaultFileOrder,
                           options: FileFilter.Order.allCases.map { ($0, $0.rawValue) }, accented: true)
            }
            Divider()
            screenRow(.apps) {
                PillPicker(selection: model.defaultAppOrder,
                           options: AppsView.Order.allCases.map { ($0, $0.rawValue) }, accented: true)
            }
            Divider()
            screenRow(.growth) {
                PillPicker(selection: model.defaultGrowthSpan,
                           options: GrowthSpan.allCases.map { ($0, $0.rawValue) }, accented: true)
            }
        }
    }

    /// 左の柱と同じ記号を添える
    private func screenRow(_ section: Section, @ViewBuilder control: () -> some View) -> some View {
        HStack(spacing: 10) {
            SectionGlyph(section: section, size: 20)
            Text(section.short)
            Spacer(minLength: 12)
            control()
        }
    }

    // MARK: - テーマ

    private func themeCard(model: Bindable<AppModel>) -> some View {
        Card {
            Text("外観").bold()
            PillPicker(selection: model.appearance, options: Appearance.allCases.map { ($0, $0.rawValue) },
                       accented: true)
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

/// 今の値を強調色で見せ、押すと選択肢を開く
private struct Dropdown<Options: View>: View {
    @State private var open = false
    let title: String
    @ViewBuilder let options: (_ close: @escaping () -> Void) -> Options

    var body: some View {
        Button { open.toggle() } label: {
            HStack(spacing: 6) {
                Text(title).fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
            }
            .foregroundStyle(.tint)
            .padding(.horizontal, 12).padding(.vertical, 5)
            .background(.tint.opacity(0.14), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .popover(isPresented: $open, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 2) { options { open = false } }
                .padding(6)
                .frame(width: 240)
        }
    }
}

private struct ChoiceRow: View {
    @State private var hovering = false
    let title: String
    var detail: String?
    let chosen: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).fontWeight(chosen ? .semibold : .regular)
                    if let detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
                }
                .lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                if chosen { Image(systemName: "checkmark").foregroundStyle(.tint) }
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(.primary.opacity(hovering ? 0.08 : 0),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}
