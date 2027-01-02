import AppKit
import SwiftUI

/// 実行ファイルから呼ぶ入口。画面はテストで描けるように、ライブラリに置く
public enum Launcher {
    @MainActor public static func main() {
        // 1時間ごとの記録では、画面を作らずに使用量だけを書いて終わる
        if CommandLine.arguments.contains(UsageRecorder.argument) {
            UsageRecorder.record()
        } else {
            DiskmngApp.main()
        }
    }
}

struct DiskmngApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var model = AppModel()

    var body: some Scene {
        Window("diskmng", id: "main") {
            RootView()
                .environment(model)
                .tint(model.theme.accent)
                .frame(minWidth: 940, minHeight: 600)
                .task {
                    delegate.model = model
                    await model.start()
                }
                .task {
                    // 開いている間は1時間ごとに使用量だけを記録する
                    while !Task.isCancelled {
                        await Task.detached { UsageRecorder.record() }.value
                        try? await Task.sleep(for: .seconds(3600))
                    }
                }
        }
        // 上端の行は画面ごとに描く(HeaderRow)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .appSettings) { SettingsCommand().environment(model) }
            CommandGroup(replacing: .newItem) { ScanCommands().environment(model) }
            CommandGroup(after: .undoRedo) { RemovalCommands().environment(model) }
            CommandMenu("表示項目") { ViewCommands().environment(model) }
        }
    }
}

private struct SettingsCommand: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Button("設定…") { model.section = .settings }.keyboardShortcut(",")
    }
}

// メニューの項目。アプリ本体の body で状態を読むと、選ぶたびに全部の画面が作り直されるので分ける

private struct ScanCommands: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Button("フォルダを選んでスキャン…") { model.chooseFolder() }.keyboardShortcut("o")
        Button("スキャン") { model.refresh() }.keyboardShortcut("r").disabled(model.root == nil || model.isBusy)
        Button("全体をスキャンし直す") { model.refresh(forceFull: true) }
            .keyboardShortcut("r", modifiers: [.command, .shift]).disabled(model.root == nil || model.isBusy)
    }
}

private struct RemovalCommands: View {
    @Environment(AppModel.self) fileprivate var model

    var body: some View {
        Button("検索…") { model.isSearching = true }.keyboardShortcut("k").disabled(model.tree == nil)
        Button("削除を取り消す") { Task { await model.undoRemoval() } }
            .keyboardShortcut("z", modifiers: [.command, .option])
            .disabled(model.isBusy || model.lastRemoval?.trashed.isEmpty != false)
        // 概要は初めから選ばれているものがあるので、うっかり全部を捨てないように対象にしない
        Button("選んだものをゴミ箱に入れる", action: remove)
            .keyboardShortcut(.delete)
            .disabled(model.isBusy || model.section == .overview || model.chosen.isEmpty)
    }
}

private extension RemovalCommands {
    func remove() {
        // 文字を打っている時の ⌘⌫ は、行の削除として扱う
        if let editor = NSApp.keyWindow?.firstResponder as? NSTextView {
            editor.deleteToBeginningOfLine(nil)
            return
        }
        Task { await model.remove(model.chosen, permanently: false) }
    }
}

private struct ViewCommands: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ForEach(Array(Section.allCases.filter { $0 != .settings }.enumerated()), id: \.element) { index, section in
            Button(section.rawValue) { model.section = section }
                .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: [.command, .option])
        }
        Divider()
        ForEach(Array(ViewMode.allCases.enumerated()), id: \.element) { index, mode in
            Button(mode.title) { model.section = .disk; model.mode = mode }
                .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")))
        }
        Divider()
        Button("戻る") { model.goBack() }
            .keyboardShortcut("[")
            .disabled(model.section != .disk || !model.canGoBack)
        Button("上の階層へ") { model.goUp() }.keyboardShortcut(.upArrow)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var model: AppModel?

    /// ウィンドウを閉じたら、プロセスを残さない
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// 削除の途中で終わらないように、済むまで待ってから終了する
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        func isWorking() -> Bool { model?.removing != nil }
        guard isWorking() else { return .terminateNow }
        Task {
            while isWorking() { try? await Task.sleep(for: .milliseconds(200)) }
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
