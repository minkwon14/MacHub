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
        NotificationCenter.default.post(name: .macHubStatusFlash, object: message)
        NSLog("MacHub: %@", message)
    }

    /// ⌃⌥⌘C — prefer focused selection (needs Accessibility); always fall back to pasteboard.
    /// Never hard-fail solely because AX is untrusted (that looked like a “broken” hotkey).
    @discardableResult
    func saveClipboardFromCapture() -> Bool {
        let trustedBefore = SelectionCapture.refreshTrustStatus()
        if !trustedBefore {
            _ = SelectionCapture.ensureAccessibilityPermission(promptIfNeeded: true)
        }
        let trusted = SelectionCapture.refreshTrustStatus()
        NSLog(
            "MacHub: ⌃⌥⌘C capture trusted=%@ path=%@",
            trusted ? "yes" : "no",
            Bundle.main.bundleURL.path
        )

        let result: SelectionCapture.CaptureResult
        if trusted {
            result = SelectionCapture.capturePreferredContent()
        } else {
            // AX not trusted yet (or needs relaunch after grant) — still save pasteboard.
            result = SelectionCapture.capturePasteboard()
        }

        switch result {
        case .text(let text, let source):
            guard clipboard.addText(text) != nil else { return false }
            if source == .selection {
                flash("Saved selection")
            } else if trusted {
                flash("Saved pasteboard text")
            } else {
                flash("Saved pasteboard text (enable Accessibility + relaunch for live selection)")
            }
            return true
        case .image(let image, _):
            guard clipboard.addImage(image) != nil else { return false }
            flash(trusted ? "Saved pasteboard image" : "Saved pasteboard image (enable Accessibility + relaunch for selection)")
            return true
        case .empty:
            if !trusted {
                flash(SelectionCapture.accessibilityNeedsRelaunchMessage())
            } else {
                flash("Nothing to save (no selection / empty pasteboard)")
            }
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
