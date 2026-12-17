import Foundation
import Observation

struct PanelSizePreference: Codable, Equatable, Sendable {
    var width: Double
    var height: Double

    static let `default` = PanelSizePreference(width: 420, height: 560)

    var cgSize: CGSize {
        CGSize(
            width: max(360, width),
            height: max(420, height)
        )
    }
}

@MainActor
@Observable
final class SettingsStore {
    private(set) var hotKeys: HotKeySettings
    var defaultVaultTransfer: VaultTransferMode = .copy
    var preferMoveWithOptionModifier: Bool = true
    var panelSize: PanelSizePreference = .default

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

    func updatePanelSize(width: Double, height: Double) {
        let next = PanelSizePreference(
            width: max(360, width),
            height: max(420, height)
        )
        guard next != panelSize else { return }
        panelSize = next
        save()
    }

    private struct DiskSettings: Codable {
        var hotKeys: HotKeySettings
        var defaultVaultTransfer: String
        var preferMoveWithOptionModifier: Bool
        var panelSize: PanelSizePreference?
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
            panelSize = disk.panelSize ?? .default
        } catch {
            hotKeys = .default
            panelSize = .default
        }
    }

    func save() {
        do {
            try AppPaths.ensureSecureDirectory(AppPaths.applicationSupportRoot)
            let disk = DiskSettings(
                hotKeys: hotKeys,
                defaultVaultTransfer: defaultVaultTransfer.rawValue,
                preferMoveWithOptionModifier: preferMoveWithOptionModifier,
                panelSize: panelSize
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
