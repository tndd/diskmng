import AppKit
import SwiftUI

@main
struct DiskmngApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var model = AppModel()

    var body: some Scene {
        Window("diskmng", id: "main") {
            RootView()
                .environment(model)
                .tint(model.theme.accent)
                .buttonBorderShape(.capsule)
                .frame(minWidth: 940, minHeight: 600)
                .task { await model.start() }
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("フォルダを選んでスキャン…") { model.chooseFolder() }.keyboardShortcut("o")
                Button("スキャン") { model.refresh() }.keyboardShortcut("r").disabled(model.root == nil || model.isBusy)
                Button("全体をスキャンし直す") { model.refresh(forceFull: true) }
                    .keyboardShortcut("r", modifiers: [.command, .shift]).disabled(model.root == nil || model.isBusy)
            }
            CommandGroup(after: .undoRedo) {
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
                Button("回収かごに入れる") { model.addSelectionToCart() }
                    .keyboardShortcut(.delete).disabled(model.selection.isEmpty)
            }
        }

        Settings { SettingsView().environment(model) }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// ウィンドウを閉じたら、プロセスを残さない
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
