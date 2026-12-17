import Foundation
import Observation

@MainActor
@Observable
final class SettingsStore {
    private(set) var hotKeys: HotKeySettings
    var defaultVaultTransfer: VaultTransferMode = .copy
    var preferMoveWithOptionModifier: Bool = true

    private let fileURL: URL
    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }()
    private let decoder = JSONDecoder()

    init(fileURL: URL = AppPaths.settingsURL) {
        self.fileURL = fileURL
        self.hotKeys = .default
        load()
    }

    func updateHotKeys(_ next: HotKeySettings) {
        hotKeys = next
        save()
    }

    func resetHotKeysToDefaults() {
        hotKeys = .default
        save()
    }

    private struct DiskSettings: Codable {
        var hotKeys: HotKeySettings
        var defaultVaultTransfer: String
        var preferMoveWithOptionModifier: Bool
    }

    private func load() {
        do {
            try AppPaths.ensureSecureDirectory(AppPaths.applicationSupportRoot)
            guard FileManager.default.fileExists(atPath: fileURL.path) else {
                save()
                return
            }
            let data = try Data(contentsOf: fileURL)
            let disk = try decoder.decode(DiskSettings.self, from: data)
            hotKeys = disk.hotKeys
            defaultVaultTransfer = VaultTransferMode(rawValue: disk.defaultVaultTransfer) ?? .copy
            preferMoveWithOptionModifier = disk.preferMoveWithOptionModifier
        } catch {
            hotKeys = .default
        }
    }

    func save() {
        do {
            try AppPaths.ensureSecureDirectory(AppPaths.applicationSupportRoot)
            let disk = DiskSettings(
                hotKeys: hotKeys,
                defaultVaultTransfer: defaultVaultTransfer.rawValue,
                preferMoveWithOptionModifier: preferMoveWithOptionModifier
            )
            let data = try encoder.encode(disk)
            try data.write(to: fileURL, options: [.atomic])
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o600],
                ofItemAtPath: fileURL.path
            )
        } catch {
            // Keep in-memory settings if disk write fails.
        }
    }
}

enum VaultTransferMode: String, CaseIterable, Identifiable, Sendable {
    case copy
    case move

    var id: String { rawValue }

    var title: String {
        switch self {
        case .copy: return "Copy"
        case .move: return "Move"
        }
    }
}
