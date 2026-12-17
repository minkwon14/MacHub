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
        case clipboardSave = 1
        case clipboardLoad = 2
        case vaultPanel = 3
    }

    var onHotKey: ((Action) -> Void)?

    private var saveHotKeyRef: EventHotKeyRef?
    private var loadHotKeyRef: EventHotKeyRef?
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

        var saveID = EventHotKeyID(signature: OSType(0x4D484331), id: Action.clipboardSave.rawValue)
        let saveStatus = RegisterEventHotKey(
            settings.clipboardSave.keyCode,
            settings.clipboardSave.carbonModifiers,
            saveID,
            GetApplicationEventTarget(),
            0,
            &saveHotKeyRef
        )
        if saveStatus != noErr {
            NSLog("MacHub: RegisterEventHotKey save failed status=%d (chord may be taken)", saveStatus)
        }

        var loadID = EventHotKeyID(signature: OSType(0x4D484332), id: Action.clipboardLoad.rawValue)
        let loadStatus = RegisterEventHotKey(
            settings.clipboardLoad.keyCode,
            settings.clipboardLoad.carbonModifiers,
            loadID,
            GetApplicationEventTarget(),
            0,
            &loadHotKeyRef
        )
        if loadStatus != noErr {
            NSLog("MacHub: RegisterEventHotKey load failed status=%d", loadStatus)
        }

        var vaultID = EventHotKeyID(signature: OSType(0x4D484333), id: Action.vaultPanel.rawValue)
        let vaultStatus = RegisterEventHotKey(
            settings.vaultPanel.keyCode,
            settings.vaultPanel.carbonModifiers,
            vaultID,
            GetApplicationEventTarget(),
            0,
            &vaultHotKeyRef
        )
        if vaultStatus != noErr {
            NSLog("MacHub: RegisterEventHotKey vault failed status=%d", vaultStatus)
        }
    }

    func unregister() {
        if let saveHotKeyRef {
            UnregisterEventHotKey(saveHotKeyRef)
            self.saveHotKeyRef = nil
        }
        if let loadHotKeyRef {
            UnregisterEventHotKey(loadHotKeyRef)
            self.loadHotKeyRef = nil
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
