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
                .frame(minWidth: 900, minHeight: 560)
                .task { await model.start() }
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("フォルダを選んで走査…") { model.chooseFolder() }.keyboardShortcut("o")
                Button("更新") { model.refresh() }.keyboardShortcut("r").disabled(model.root == nil || model.isScanning)
                Button("全体を走査し直す") { model.refresh(forceFull: true) }
                    .keyboardShortcut("r", modifiers: [.command, .shift]).disabled(model.root == nil || model.isScanning)
            }
            CommandMenu("表示項目") {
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
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// ウィンドウを閉じたら、プロセスを残さない
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
