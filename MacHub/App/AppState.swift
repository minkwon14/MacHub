import AppKit
import Foundation
import Observation
import SwiftUI

enum HubPanelTab: String, CaseIterable, Identifiable {
    case clipboard
    case vault
    case settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .clipboard: return "Clipboard"
        case .vault: return "Vault"
        case .settings: return "Settings"
        }
    }
}

@MainActor
@Observable
final class AppState {
    let clipboard: ClipboardStore
    let vault: VaultStore
    let settings: SettingsStore

    var selectedTab: HubPanelTab = .clipboard
    var isPanelVisible: Bool = false
    var statusMessage: String?

    init(
        clipboard: ClipboardStore,
        vault: VaultStore,
        settings: SettingsStore
    ) {
        self.clipboard = clipboard
        self.vault = vault
        self.settings = settings
    }

    convenience init() {
        self.init(
            clipboard: ClipboardStore(),
            vault: VaultStore(),
            settings: SettingsStore()
        )
    }

    func showPanel(tab: HubPanelTab? = nil) {
        if let tab {
            selectedTab = tab
        }
        isPanelVisible = true
        statusMessage = nil
    }

    func hidePanel() {
        isPanelVisible = false
    }

    func togglePanel(tab: HubPanelTab) {
        if isPanelVisible && selectedTab == tab {
            hidePanel()
        } else {
            showPanel(tab: tab)
        }
    }

    func resolveVaultTransferMode(optionModifierDown: Bool) -> VaultTransferMode {
        if settings.preferMoveWithOptionModifier && optionModifierDown {
            return .move
        }
        return settings.defaultVaultTransfer
    }

    func flash(_ message: String) {
        statusMessage = message
    }
}
