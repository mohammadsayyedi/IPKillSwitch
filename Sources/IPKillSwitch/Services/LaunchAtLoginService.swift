import Foundation
import ServiceManagement

enum LaunchAtLoginService {
    static var isSupportedBundle: Bool {
        Bundle.main.bundleIdentifier != nil && Bundle.main.bundlePath.hasSuffix(".app")
    }

    static var isEnabled: Bool {
        guard isSupportedBundle else { return false }
        return SMAppService.mainApp.status == .enabled
    }

    static func setEnabled(_ enabled: Bool) -> Result<Bool, Error> {
        guard isSupportedBundle else {
            let err = NSError(
                domain: "IPKillSwitch.LaunchAtLogin",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Launch at Login requires running the built IPKillSwitch.app bundle."]
            )
            return .failure(err)
        }

        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            return .success(SMAppService.mainApp.status == .enabled)
        } catch {
            return .failure(error)
        }
    }
}
