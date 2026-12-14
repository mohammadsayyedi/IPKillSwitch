import Foundation
import Carbon
import ServiceManagement

/// Registers a global macOS keyboard shortcut (`⌘⇧K`) to toggle Kill Switch from any app,
/// and manages Launch at Login via `SMAppService.mainApp` (macOS 13+).
final class HotkeyManager {
    static let shared = HotkeyManager()

    private var hotKeyRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?
    private var handler: (() -> Void)?

    func registerToggleKillSwitchHotkey(onTrigger: @escaping () -> Void) {
        unregister()
        self.handler = onTrigger

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let callback: EventHandlerUPP = { _, _, _ in
            DispatchQueue.main.async {
                HotkeyManager.shared.handler?()
            }
            return noErr
        }

        InstallEventHandler(
            GetApplicationEventTarget(),
            callback,
            1,
            &eventType,
            nil,
            &eventHandlerRef
        )

        // KeyCode 40 = 'K' on macOS US keyboard, Modifiers = Cmd + Shift
        let hotKeyID = EventHotKeyID(signature: OSType(0x49504B53), id: 1) // 'IPKS'
        RegisterEventHotKey(
            UInt32(kVK_ANSI_K),
            UInt32(cmdKey | shiftKey),
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )
    }

    func unregister() {
        if let ref = hotKeyRef {
            UnregisterEventHotKey(ref)
            hotKeyRef = nil
        }
        if let handlerRef = eventHandlerRef {
            RemoveEventHandler(handlerRef)
            eventHandlerRef = nil
        }
    }

    // MARK: - Launch at Login (macOS 13+ SMAppService)

    static var isLaunchAtLoginEnabled: Bool {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return false }
        return SMAppService.mainApp.status == .enabled
    }

    @discardableResult
    static func setLaunchAtLogin(enabled: Bool) -> Result<Void, Error> {
        guard Bundle.main.bundleURL.pathExtension == "app" else {
            return .failure(NSError(
                domain: "IPKillSwitch.LoginItem",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Launch at Login requires running from IPKillSwitch.app."]
            ))
        }
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            return .success(())
        } catch {
            return .failure(error)
        }
    }
}
