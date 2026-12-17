import AppKit
import Carbon.HIToolbox
import Foundation

/// File-level Carbon handler (must be capture-free for `@convention(c)`).
private func macHubHotKeyEventHandler(
    _ nextHandler: EventHandlerCallRef?,
    _ event: EventRef?,
    _ userData: UnsafeMutableRawPointer?
) -> OSStatus {
    guard let userData, let event else { return noErr }
    var hotKeyID = EventHotKeyID()
    GetEventParameter(
        event,
        EventParamName(kEventParamDirectObject),
        EventParamType(typeEventHotKeyID),
        nil,
        MemoryLayout<EventHotKeyID>.size,
        nil,
        &hotKeyID
    )
    let manager = Unmanaged<HotKeyManager>.fromOpaque(userData).takeUnretainedValue()
    manager.handleHotKey(id: hotKeyID.id)
    return noErr
}

final class HotKeyManager {
    enum Action: UInt32 {
        case clipboard = 1
        case vault = 2
    }

    var onHotKey: ((Action) -> Void)?

    private var clipboardHotKeyRef: EventHotKeyRef?
    private var vaultHotKeyRef: EventHotKeyRef?
    private var eventHandler: EventHandlerRef?

    func register(settings: HotKeySettings) {
        unregister()

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        InstallEventHandler(
            GetApplicationEventTarget(),
            macHubHotKeyEventHandler,
            1,
            &eventType,
            UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque()),
            &eventHandler
        )

        var clipboardID = EventHotKeyID(signature: OSType(0x4D484331), id: Action.clipboard.rawValue)
        RegisterEventHotKey(
            settings.clipboardPanel.keyCode,
            settings.clipboardPanel.carbonModifiers,
            clipboardID,
            GetApplicationEventTarget(),
            0,
            &clipboardHotKeyRef
        )

        var vaultID = EventHotKeyID(signature: OSType(0x4D484332), id: Action.vault.rawValue)
        RegisterEventHotKey(
            settings.vaultPanel.keyCode,
            settings.vaultPanel.carbonModifiers,
            vaultID,
            GetApplicationEventTarget(),
            0,
            &vaultHotKeyRef
        )
    }

    func unregister() {
        if let clipboardHotKeyRef {
            UnregisterEventHotKey(clipboardHotKeyRef)
            self.clipboardHotKeyRef = nil
        }
        if let vaultHotKeyRef {
            UnregisterEventHotKey(vaultHotKeyRef)
            self.vaultHotKeyRef = nil
        }
        if let eventHandler {
            RemoveEventHandler(eventHandler)
            self.eventHandler = nil
        }
    }

    fileprivate func handleHotKey(id: UInt32) {
        guard let action = Action(rawValue: id) else { return }
        DispatchQueue.main.async { [weak self] in
            self?.onHotKey?(action)
        }
    }
}
