import AppKit
import Carbon.HIToolbox
import Foundation

struct HotKeyChord: Codable, Equatable, Hashable, Sendable {
    var keyCode: UInt32
    var carbonModifiers: UInt32

    var displayString: String {
        var parts: [String] = []
        if carbonModifiers & UInt32(controlKey) != 0 { parts.append("⌃") }
        if carbonModifiers & UInt32(optionKey) != 0 { parts.append("⌥") }
        if carbonModifiers & UInt32(shiftKey) != 0 { parts.append("⇧") }
        if carbonModifiers & UInt32(cmdKey) != 0 { parts.append("⌘") }
        parts.append(Self.keyName(for: keyCode))
        return parts.joined()
    }

    static func keyName(for keyCode: UInt32) -> String {
        switch Int(keyCode) {
        case kVK_ANSI_A: return "A"
        case kVK_ANSI_B: return "B"
        case kVK_ANSI_C: return "C"
        case kVK_ANSI_D: return "D"
        case kVK_ANSI_E: return "E"
        case kVK_ANSI_F: return "F"
        case kVK_ANSI_G: return "G"
        case kVK_ANSI_H: return "H"
        case kVK_ANSI_I: return "I"
        case kVK_ANSI_J: return "J"
        case kVK_ANSI_K: return "K"
        case kVK_ANSI_L: return "L"
        case kVK_ANSI_M: return "M"
        case kVK_ANSI_N: return "N"
        case kVK_ANSI_O: return "O"
        case kVK_ANSI_P: return "P"
        case kVK_ANSI_Q: return "Q"
        case kVK_ANSI_R: return "R"
        case kVK_ANSI_S: return "S"
        case kVK_ANSI_T: return "T"
        case kVK_ANSI_U: return "U"
        case kVK_ANSI_V: return "V"
        case kVK_ANSI_W: return "W"
        case kVK_ANSI_X: return "X"
        case kVK_ANSI_Y: return "Y"
        case kVK_ANSI_Z: return "Z"
        case kVK_ANSI_0: return "0"
        case kVK_ANSI_1: return "1"
        case kVK_ANSI_2: return "2"
        case kVK_ANSI_3: return "3"
        case kVK_ANSI_4: return "4"
        case kVK_ANSI_5: return "5"
        case kVK_ANSI_6: return "6"
        case kVK_ANSI_7: return "7"
        case kVK_ANSI_8: return "8"
        case kVK_ANSI_9: return "9"
        case kVK_Space: return "Space"
        case kVK_Return: return "↩"
        case kVK_Escape: return "Esc"
        case kVK_Tab: return "⇥"
        default: return "Key\(keyCode)"
        }
    }

    static func from(nsEvent event: NSEvent) -> HotKeyChord? {
        guard event.type == .keyDown else { return nil }
        var mods: UInt32 = 0
        if event.modifierFlags.contains(.control) { mods |= UInt32(controlKey) }
        if event.modifierFlags.contains(.option) { mods |= UInt32(optionKey) }
        if event.modifierFlags.contains(.shift) { mods |= UInt32(shiftKey) }
        if event.modifierFlags.contains(.command) { mods |= UInt32(cmdKey) }
        guard mods != 0 else { return nil }
        return HotKeyChord(keyCode: UInt32(event.keyCode), carbonModifiers: mods)
    }

    static func controlOptionCommand(_ key: Int) -> HotKeyChord {
        HotKeyChord(keyCode: UInt32(key), carbonModifiers: UInt32(controlKey | optionKey | cmdKey))
    }
}

struct HotKeySettings: Codable, Equatable, Sendable {
    /// Save selection / system clipboard into MacHub clipboard. Default ⌃⌥⌘C.
    var clipboardSave: HotKeyChord
    /// Load last clip to pasteboard + open picker. Default ⌃⌥⌘V.
    var clipboardLoad: HotKeyChord
    /// Open vault panel. Default ⌃⌥⌘H.
    var vaultPanel: HotKeyChord

    static let `default` = HotKeySettings(
        clipboardSave: .controlOptionCommand(kVK_ANSI_C),
        clipboardLoad: .controlOptionCommand(kVK_ANSI_V),
        vaultPanel: .controlOptionCommand(kVK_ANSI_H)
    )

    enum CodingKeys: String, CodingKey {
        case clipboardSave, clipboardLoad, vaultPanel
        case clipboardPanel // legacy
    }

    init(clipboardSave: HotKeyChord, clipboardLoad: HotKeyChord, vaultPanel: HotKeyChord) {
        self.clipboardSave = clipboardSave
        self.clipboardLoad = clipboardLoad
        self.vaultPanel = vaultPanel
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        vaultPanel = try c.decodeIfPresent(HotKeyChord.self, forKey: .vaultPanel)
            ?? HotKeySettings.default.vaultPanel
        if let save = try c.decodeIfPresent(HotKeyChord.self, forKey: .clipboardSave),
           let load = try c.decodeIfPresent(HotKeyChord.self, forKey: .clipboardLoad) {
            clipboardSave = save
            clipboardLoad = load
        } else if let legacy = try c.decodeIfPresent(HotKeyChord.self, forKey: .clipboardPanel) {
            // Old builds used ⌃⌥⌘V for panel; map to load and use default save.
            clipboardLoad = legacy
            clipboardSave = HotKeySettings.default.clipboardSave
        } else {
            clipboardSave = HotKeySettings.default.clipboardSave
            clipboardLoad = HotKeySettings.default.clipboardLoad
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(clipboardSave, forKey: .clipboardSave)
        try c.encode(clipboardLoad, forKey: .clipboardLoad)
        try c.encode(vaultPanel, forKey: .vaultPanel)
    }
}
