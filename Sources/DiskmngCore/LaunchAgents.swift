import Foundation

/// アプリ削除で消すジョブの停止
public enum LaunchAgents {
    /// LaunchAgents に置かれた plist のジョブ名。macOS のジョブは対象にしない
    public static func label(of path: String) -> String? {
        guard path.hasSuffix(".plist"),
              ((path as NSString).deletingLastPathComponent as NSString).lastPathComponent == "LaunchAgents",
              let label = NSDictionary(contentsOfFile: path)?["Label"] as? String,
              !label.isEmpty, !label.contains("/"), !label.hasPrefix("com.apple.") else { return nil }
        return label
    }

    /// 読み込まれていれば停止する。停止後に残っていなければ true
    public static func stop(_ label: String) -> Bool {
        let target = "gui/\(getuid())/\(label)"
        guard launchctl("print", target) else { return true }
        _ = launchctl("bootout", target)
        // bootout は停止の完了を待たないことがある
        for _ in 0..<20 {
            if !launchctl("print", target) { return true }
            Thread.sleep(forTimeInterval: 0.1)
        }
        return false
    }

    static func launchctl(_ arguments: String...) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }
}
