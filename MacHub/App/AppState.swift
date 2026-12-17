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

    /// ⌃⌥⌘C — save **current selection** (Accessibility); pasteboard only if nothing is selected.
    @discardableResult
    func saveClipboardFromCapture() -> Bool {
        if !SelectionCapture.refreshTrustStatus() {
            // Prompt at most once per launch; tell the user to use the canonical app + relaunch.
            _ = SelectionCapture.ensureAccessibilityPermission(promptIfNeeded: true)
            if !SelectionCapture.refreshTrustStatus() {
                flash(SelectionCapture.accessibilityNeedsRelaunchMessage())
                return false
            }
        }

        switch SelectionCapture.capturePreferredContent() {
        case .text(let text, let source):
            guard clipboard.addText(text) != nil else { return false }
            flash(source == .selection ? "Saved selection" : "Saved pasteboard text")
            return true
        case .image(let image, _):
            guard clipboard.addImage(image) != nil else { return false }
            flash("Saved pasteboard image")
            return true
        case .empty:
            flash("Nothing to save (no selection)")
            return false
        }
    }

    /// ⌃⌥⌘V — toggle clipboard panel; when opening, load newest clip onto the pasteboard.
    @discardableResult
    func loadClipboardForPaste() -> Bool {
        if isPanelVisible && selectedTab == .clipboard {
            hidePanel()
            return true
        }

        showPanel(tab: .clipboard)
        guard let item = clipboard.items.first else {
            flash("Clipboard is empty — save with ⌃⌥⌘C")
            return false
        }
        guard clipboard.copyToPasteboard(item) else {
            flash("Could not load clip to pasteboard")
            return false
        }
        flash("Loaded “\(item.title)” — press ⌘V to paste (or pick another)")
        return true
    }
}
