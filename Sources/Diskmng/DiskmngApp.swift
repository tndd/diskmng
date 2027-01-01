import AppKit
import SwiftUI

@main
enum Main {
    static func main() {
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
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("フォルダを選んでスキャン…") { model.chooseFolder() }.keyboardShortcut("o")
                Button("スキャン") { model.refresh() }.keyboardShortcut("r").disabled(model.root == nil || model.isBusy)
                Button("全体をスキャンし直す") { model.refresh(forceFull: true) }
                    .keyboardShortcut("r", modifiers: [.command, .shift]).disabled(model.root == nil || model.isBusy)
            }
            CommandGroup(after: .undoRedo) {
                Button("検索…") { model.isSearching = true }.keyboardShortcut("k").disabled(model.tree == nil)
                Button("削除を取り消す") { Task { await model.undoRemoval() } }
                    .keyboardShortcut("z", modifiers: [.command, .option])
                    .disabled(model.isBusy || model.lastRemoval?.trashed.isEmpty != false)
            }
            CommandMenu("表示項目") {
                ForEach(Array(Section.allCases.enumerated()), id: \.element) { index, section in
                    Button(section.rawValue) { model.section = section }
                        .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: [.command, .option])
                }
                Divider()
                ForEach(Array(ViewMode.allCases.enumerated()), id: \.element) { index, mode in
                    Button(mode.title) { model.section = .disk; model.mode = mode }
                        .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")))
                }
                Divider()
                Button("上の階層へ") { model.goUp() }.keyboardShortcut(.upArrow)
                Button("選んだものをゴミ箱に入れる") { Task { await model.remove(model.chosen, permanently: false) } }
                    .keyboardShortcut(.delete).disabled(model.isBusy || model.chosen.isEmpty)
            }
        }

        Settings { SettingsView().environment(model) }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var model: AppModel?

    /// ウィンドウを閉じたら、プロセスを残さない
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// 削除の途中で終わらないように、済むまで待ってから終了する
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        func isWorking() -> Bool { model?.removing != nil || model?.isEmptyingTrash == true }
        guard isWorking() else { return .terminateNow }
        Task {
            while isWorking() { try? await Task.sleep(for: .milliseconds(200)) }
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
