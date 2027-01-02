import DiskmngCore
import Foundation
import ServiceManagement

/// 使用量だけの記録。走査はしない
enum UsageRecorder {
    static let argument = "--record-usage"
    /// アプリの中に入れた LaunchAgent。1時間ごとに起動し、書いたらすぐ終わるので常駐しない
    private static var service: SMAppService { SMAppService.agent(plistName: "io.github.tndd.diskmng.recorder.plist") }

    static func record() {
        guard let volume = VolumeInfo(path: Paths.dataVolume), let store = try? Store() else { return }
        try? store.recordUsage(volume.used)
    }

    static var isEnabled: Bool { service.status == .enabled }
    static var needsApproval: Bool { service.status == .requiresApproval }

    static func setEnabled(_ on: Bool) throws {
        if on { try service.register() } else { try service.unregister() }
    }
}
