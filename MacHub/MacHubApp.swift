import AppKit
import SwiftUI

@main
struct MacHubApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Settings {
            EmptyView()
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var appState: AppState!
    private var panelController: PanelController!
    private var statusItemController: StatusItemController!
    private var hotKeyManager: HotKeyManager!
    private var hotKeyObserver: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        let state = AppState()
        let panel = PanelController(appState: state)
        let status = StatusItemController(appState: state, panelController: panel)
        let hotKeys = HotKeyManager()

        self.appState = state
        self.panelController = panel
        self.statusItemController = status
        self.hotKeyManager = hotKeys

        // Accessibility: check without prompting. Prefer ~/Applications/MacHub.app for TCC stability.
        _ = SelectionCapture.refreshTrustStatus()
        if !SelectionCapture.isRunningFromCanonicalLocation {
            NSLog(
                "MacHub launched from %@ — use %@ to keep Accessibility permission stable.",
                Bundle.main.bundleURL.path,
                SelectionCapture.canonicalAppURL.path
            )
        }

        hotKeys.onHotKey = { [weak self] action in
            guard let self else { return }
            switch action {
            case .clipboardSave:
                // Silent save — do not open the panel.
                _ = self.appState.saveClipboardFromCapture()
            case .clipboardLoad:
                _ = self.appState.loadClipboardForPaste()
                self.panelController.refreshVisibility(
                    near: self.statusItemController.statusButton,
                    anchor: .mouseCursor
                )
            case .vaultPanel:
                self.appState.togglePanel(tab: .vault)
                self.panelController.refreshVisibility(
                    near: self.statusItemController.statusButton,
                    anchor: .mouseCursor
                )
            }
        }
        hotKeys.register(settings: state.settings.hotKeys)

        hotKeyObserver = NotificationCenter.default.addObserver(
            forName: .macHubHotKeysDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in
                self.hotKeyManager.register(settings: self.appState.settings.hotKeys)
            }
        }

        state.vault.ensureVault()
        state.clipboard.reload()
    }

    func applicationWillTerminate(_ notification: Notification) {
        hotKeyManager?.unregister()
        if let hotKeyObserver {
            NotificationCenter.default.removeObserver(hotKeyObserver)
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        appState?.showPanel(tab: .clipboard)
        panelController?.show(near: statusItemController?.statusButton, anchor: .mouseCursor)
        return false
    }
}
