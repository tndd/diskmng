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
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "0.1.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        return "v\(short) (\(build))"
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
                    aboutCard.rises(0)
                    startupCard.rises(1)
                    scanTargetCard(model: $model).rises(2)
                    themeCard.rises(3)
                }
                .frame(maxWidth: 820)
                .padding(.horizontal, 24)
                .padding(.top, 4)
                .padding(.bottom, 28)
                .frame(maxWidth: .infinity)
            }
        }
        .tint(model.theme.accent)
        .onAppear { volume = VolumeInfo(path: Paths.dataVolume) }
    }

    // MARK: - このアプリについて

    private var aboutCard: some View {
        Card {
            HStack(spacing: 20) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 68, height: 68)
                    .shadow(color: .black.opacity(0.18), radius: 8, y: 4)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("diskmng").font(.title2.bold())
                        Text(appVersion)
                            .font(.caption.weight(.medium).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(.primary.opacity(0.06), in: Capsule())
                    }
                    HStack(spacing: 12) {
                        statusPill(symbol: "desktopcomputer", text: "macOS 15.8+", active: nil)
                        statusPill(
                            symbol: model.hasFullDiskAccess ? "checkmark.shield.fill" : "lock.fill",
                            text: model.hasFullDiskAccess ? "フルディスクアクセス許可済み" : "フルディスクアクセス未許可",
                            active: model.hasFullDiskAccess
                        )
                    }
                }
                Spacer(minLength: 0)
                if !model.hasFullDiskAccess {
                    Button("許可する…") {
                        NSWorkspace.shared.open(URL(string:
                            "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
                    }
                }
            }
            .padding(4)
        }
    }

    private func statusPill(symbol: String, text: String, active: Bool?) -> some View {
        let color: Color = switch active {
        case true: Palette.safety(.regenerable)
        case false: Palette.safety(.caution)
        case nil: .secondary
        }
        return HStack(spacing: 5) {
            Image(systemName: symbol).font(.caption2)
            Text(text).font(.caption)
        }
        .foregroundStyle(color)
    }

    // MARK: - 起動時に開く画面

    private var startupCard: some View {
        Card {
            sectionHeader(symbol: "macwindow", title: "起動時に開く画面")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 6), spacing: 10) {
                ForEach(StartSection.allCases) { option in
                    StartSectionTile(option: option, selected: model.startSection == option) {
                        withAnimation(soft(0.2)) { model.startSection = option }
                    }
                }
            }
        }
    }

    // MARK: - デフォルトのスキャン先

    private func scanTargetCard(model: Bindable<AppModel>) -> some View {
        Card {
            sectionHeader(symbol: "internaldrive", title: "デフォルトのスキャン先")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(DefaultScanTarget.allCases) { option in
                    let used: Double? = option == .dataVolume ? volume.map { Double($0.used) / Double(max(1, $0.total)) } : nil
                    let pick: (() -> Void)? = option == .custom ? { chooseCustomRoot() } : nil
                    ScanTargetTile(
                        option: option,
                        detail: scanTargetDetail(option),
                        usedRatio: used,
                        selected: self.model.defaultScanTarget == option,
                        action: {
                            withAnimation(soft(0.2)) {
                                if option == .custom && self.model.customScanRoot == nil {
                                    chooseCustomRoot()
                                } else {
                                    self.model.defaultScanTarget = option
                                }
                            }
                        },
                        pickFolder: pick
                    )
                }
            }

            Divider().padding(.vertical, 4)

            VStack(alignment: .leading, spacing: 10) {
                toggleRow("起動時に自動でスキャンする", isOn: model.scanOnLaunch)
                toggleRow("閉じている間も、1時間ごとに使用量を記録する",
                          isOn: Binding(get: { records }, set: { setRecords($0) }))
                if let problem {
                    Text(problem).font(.caption).foregroundStyle(.red)
                }
            }
        }
    }

    private func scanTargetDetail(_ option: DefaultScanTarget) -> String {
        switch option {
        case .last:
            if let root = model.root {
                return root == Paths.dataVolume ? "現在: ディスク全体" : "現在: " + Paths.display(root)
            }
            return "前回閉じた時の場所"
        case .dataVolume:
            if let volume {
                return "空き \(ByteFormat.string(volume.free)) / \(ByteFormat.string(volume.total))"
            }
            return Paths.dataVolume
        case .home:
            return Paths.display(NSHomeDirectory())
        case .custom:
            return model.customScanRoot.map(Paths.display) ?? "フォルダを選択…"
        }
    }

    // MARK: - デフォルトテーマ

    private var themeCard: some View {
        Card {
            sectionHeader(symbol: "paintpalette", title: "デフォルトテーマ")

            HStack(spacing: 12) {
                ForEach(Appearance.allCases) { item in
                    AppearanceTile(appearance: item, theme: model.theme, selected: model.appearance == item) {
                        withAnimation(soft(0.2)) { model.appearance = item }
                    }
                }
            }

            Divider().padding(.vertical, 4)

            HStack(spacing: 12) {
                ForEach(Theme.allCases) { theme in
                    ThemeTile(theme: theme, selected: model.theme == theme) {
                        withAnimation(soft(0.2)) { model.theme = theme }
                    }
                }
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

    private func sectionHeader(symbol: String, title: String) -> some View {
        HStack(spacing: 8) {
            IconTile(symbol: symbol, color: model.theme.accent, size: 22)
            Text(title).font(.headline)
        }
        .padding(.bottom, 2)
    }
}

// MARK: - 起動時に開く画面のタイル

private struct StartSectionTile: View {
    @State private var hovering = false
    let option: StartSection
    let selected: Bool
    let action: () -> Void

    private var linkedSection: Section? {
        switch option {
        case .overview: .overview
        case .disk: .disk
        case .files: .files
        case .apps: .apps
        case .growth: .growth
        case .last: nil
        }
    }

    private var shortTitle: String {
        switch option {
        case .files: "ファイル"
        case .last: "前回と同じ"
        default: option.title
        }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        Button(action: action) {
            VStack(spacing: 8) {
                if let section = linkedSection {
                    SectionGlyph(section: section, size: 24)
                } else {
                    LastSectionGlyph(size: 24)
                }
                Text(shortTitle)
                    .font(.caption.weight(selected ? .semibold : .regular))
                    .lineLimit(1)
            }
            .foregroundStyle(selected ? .primary : .secondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .padding(.horizontal, 6)
            .background(
                selected ? AnyShapeStyle(.tint.opacity(0.14))
                    : AnyShapeStyle(.primary.opacity(hovering ? 0.06 : 0.03)),
                in: shape
            )
            .overlay {
                shape.strokeBorder(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary.opacity(0.07)),
                                   lineWidth: selected ? 1.5 : 1)
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .help(option.title)
        .accessibilityLabel(option.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// SectionGlyph と同じ線幅・世界観で描く「前回と同じ」アイコン
private struct LastSectionGlyph: View {
    var size: CGFloat = 24

    var body: some View {
        let scale = size / 20
        let style = StrokeStyle(lineWidth: 1.5 * scale, lineCap: .round, lineJoin: .round)
        let fit = CGAffineTransform(scaleX: scale, y: scale)
        ZStack {
            Path { p in
                p.addArc(center: CGPoint(x: 10, y: 10), radius: 6.8,
                         startAngle: .degrees(-60), endAngle: .degrees(220), clockwise: false)
                p.move(to: CGPoint(x: 3.2, y: 7.2))
                p.addLine(to: CGPoint(x: 3.8, y: 11.2))
                p.addLine(to: CGPoint(x: 7.6, y: 10.4))
            }
            .applying(fit)
            .stroke(style: style)

            Path { p in
                p.move(to: CGPoint(x: 10, y: 6.5))
                p.addLine(to: CGPoint(x: 10, y: 10.3))
                p.addLine(to: CGPoint(x: 13, y: 12))
            }
            .applying(fit)
            .stroke(.tint, style: style)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

// MARK: - スキャン先のビジュアルカード

private struct ScanTargetTile: View {
    @State private var hovering = false
    let option: DefaultScanTarget
    let detail: String
    let usedRatio: Double?
    let selected: Bool
    let action: () -> Void
    let pickFolder: (() -> Void)?

    private var symbol: String {
        switch option {
        case .last: "clock.arrow.circlepath"
        case .dataVolume: "internaldrive"
        case .home: "house"
        case .custom: "folder"
        }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(selected ? AnyShapeStyle(.white) : AnyShapeStyle(.tint))
                .frame(width: 34, height: 34)
                .background(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.tint.opacity(0.12)),
                            in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(option.title).font(.callout.weight(selected ? .semibold : .medium))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let usedRatio {
                    GeometryReader { geo in
                        Capsule().fill(.primary.opacity(0.1))
                            .overlay(alignment: .leading) {
                                Capsule().fill(.tint).frame(width: max(4, geo.size.width * usedRatio))
                            }
                    }
                    .frame(height: 4)
                    .padding(.top, 2)
                }
            }
            Spacer(minLength: 0)
            if let pickFolder {
                Button("変更…", action: pickFolder)
                    .controlSize(.small)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            selected ? AnyShapeStyle(.tint.opacity(0.12))
                : AnyShapeStyle(.primary.opacity(hovering ? 0.06 : 0.03)),
            in: shape
        )
        .overlay {
            shape.strokeBorder(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary.opacity(0.07)),
                               lineWidth: selected ? 1.5 : 1)
        }
        .contentShape(shape)
        .onTapGesture(perform: action)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

// MARK: - 外観のミニウィンドウプレビュー

private struct AppearanceTile: View {
    @State private var hovering = false
    let appearance: Appearance
    let theme: Theme
    let selected: Bool
    let action: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        Button(action: action) {
            VStack(spacing: 8) {
                miniWindow
                    .frame(height: 62)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(.primary.opacity(0.12), lineWidth: 1)
                    }
                HStack(spacing: 5) {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                    Text(appearance.rawValue)
                        .font(.caption.weight(selected ? .semibold : .regular))
                        .foregroundStyle(selected ? .primary : .secondary)
                }
            }
            .padding(8)
            .frame(maxWidth: .infinity)
            .background(
                selected ? AnyShapeStyle(.tint.opacity(0.12))
                    : AnyShapeStyle(.primary.opacity(hovering ? 0.06 : 0.03)),
                in: shape
            )
            .overlay {
                shape.strokeBorder(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary.opacity(0.07)),
                                   lineWidth: selected ? 1.5 : 1)
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder private var miniWindow: some View {
        switch appearance {
        case .light:
            windowSurface(dark: false)
        case .dark:
            windowSurface(dark: true)
        case .system:
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    windowSurface(dark: true)
                    windowSurface(dark: false)
                        .mask(alignment: .leading) { Rectangle().frame(width: geo.size.width / 2) }
                    Rectangle()
                        .fill(.primary.opacity(0.18))
                        .frame(width: 1)
                        .offset(x: geo.size.width / 2)
                }
            }
        }
    }

    private func windowSurface(dark: Bool) -> some View {
        let bg = dark ? Color(hex: 0x1E1F23) : Color(hex: 0xF4F5F8)
        let rail = dark ? Color(hex: 0x26282E) : Color(hex: 0xE8EAF0)
        let card = dark ? Color(hex: 0x2C2E35) : Color.white
        return HStack(spacing: 0) {
            VStack(spacing: 4) {
                Circle().fill(Color(hex: theme.branches[0])).frame(width: 5, height: 5)
                RoundedRectangle(cornerRadius: 1.5).fill(.secondary.opacity(0.35)).frame(width: 8, height: 3)
                RoundedRectangle(cornerRadius: 1.5).fill(.secondary.opacity(0.25)).frame(width: 8, height: 3)
                Spacer(minLength: 0)
            }
            .padding(.top, 9)
            .frame(width: 20)
            .background(rail)

            VStack(spacing: 5) {
                HStack(spacing: 5) {
                    Circle()
                        .trim(from: 0, to: 0.72)
                        .stroke(Color(hex: theme.branches[0]), style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                        .frame(width: 14, height: 14)
                    VStack(alignment: .leading, spacing: 3) {
                        RoundedRectangle(cornerRadius: 1.5).fill(.secondary.opacity(0.45)).frame(height: 3.5)
                        RoundedRectangle(cornerRadius: 1.5).fill(.secondary.opacity(0.22)).frame(width: 34, height: 3)
                    }
                    Spacer(minLength: 0)
                }
                .padding(6)
                .background(card, in: RoundedRectangle(cornerRadius: 5, style: .continuous))

                HStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 3).fill(Color(hex: theme.branches[0]).opacity(0.85))
                    RoundedRectangle(cornerRadius: 3).fill(Color(hex: theme.branches[1]).opacity(0.85))
                    RoundedRectangle(cornerRadius: 3).fill(Color(hex: theme.branches[2]).opacity(0.85))
                }
                .frame(height: 14)
            }
            .padding(7)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(bg)
        }
    }
}

// MARK: - 配色テーマのミニツリーマッププレビュー

private struct ThemeTile: View {
    @State private var hovering = false
    let theme: Theme
    let selected: Bool
    let action: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        Button(action: action) {
            VStack(spacing: 8) {
                miniTreemap
                    .frame(height: 54)
                    .padding(3)
                    .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                HStack(spacing: 4) {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.caption2)
                        .foregroundStyle(selected ? AnyShapeStyle(theme.accent) : AnyShapeStyle(.tertiary))
                    Text(theme.title)
                        .font(.caption.weight(selected ? .semibold : .regular))
                        .foregroundStyle(selected ? .primary : .secondary)
                        .lineLimit(1)
                }
            }
            .padding(7)
            .frame(maxWidth: .infinity)
            .background(
                selected ? AnyShapeStyle(theme.accent.opacity(0.12))
                    : AnyShapeStyle(.primary.opacity(hovering ? 0.06 : 0.03)),
                in: shape
            )
            .overlay {
                shape.strokeBorder(selected ? AnyShapeStyle(theme.accent) : AnyShapeStyle(.primary.opacity(0.07)),
                                   lineWidth: selected ? 1.5 : 1)
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// diskmng のツリーマップを模したミニチュア図
    private var miniTreemap: some View {
        HStack(spacing: 3) {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(theme.mark(0))
            VStack(spacing: 3) {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(theme.mark(1))
                HStack(spacing: 3) {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(theme.mark(2))
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(theme.mark(3))
                }
            }
        }
    }
}
