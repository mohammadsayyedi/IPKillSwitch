import Foundation
import Carbon

/// Registers a system-wide global keyboard shortcut (⌘⇧K) to toggle Kill Switch from anywhere in macOS.
final class GlobalHotkeyService {
    static let shared = GlobalHotkeyService()

    private var hotKeyRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?
    private var onTrigger: (@MainActor () -> Void)?

    private init() {}

    func register(onTrigger: @escaping @MainActor () -> Void) {
        unregister()
        self.onTrigger = onTrigger

        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let handler: EventHandlerUPP = { _, _, _ in
            if let callback = GlobalHotkeyService.shared.onTrigger {
                Task { @MainActor in
                    callback()
                }
            }
            return noErr
        }

        InstallEventHandler(
            GetApplicationEventTarget(),
            handler,
            1,
            &eventSpec,
            nil,
            &eventHandlerRef
        )

        let hotKeyID = EventHotKeyID(signature: OSType(0x49504B53), id: 1) // 'IPKS'
        // ⌘ + ⇧ + K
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
        if let hk = hotKeyRef {
            UnregisterEventHotKey(hk)
            hotKeyRef = nil
        }
        if let eh = eventHandlerRef {
            RemoveEventHandler(eh)
            eventHandlerRef = nil
        }
        onTrigger = nil
    }
}
