import AppKit
import SwiftUI

@MainActor
final class PanelController {
    private var panel: NSPanel?
    private let appState: AppState
    private var hosting: NSHostingView<HubPanelRoot>?

    init(appState: AppState) {
        self.appState = appState
    }

    func show(near statusButton: NSStatusBarButton?) {
        let panel = ensurePanel()
        position(panel, near: statusButton)
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        appState.isPanelVisible = true
    }

    func hide() {
        panel?.orderOut(nil)
        appState.isPanelVisible = false
    }

    func toggle(near statusButton: NSStatusBarButton?) {
        if appState.isPanelVisible {
            hide()
        } else {
            show(near: statusButton)
        }
    }

    func refreshVisibility(near statusButton: NSStatusBarButton?) {
        if appState.isPanelVisible {
            show(near: statusButton)
        } else {
            hide()
        }
    }

    private func ensurePanel() -> NSPanel {
        if let panel {
            return panel
        }

        let root = HubPanelRoot(appState: appState) { [weak self] in
            self?.hide()
        }
        let hostingView = NSHostingView(rootView: root)
        hostingView.frame = NSRect(x: 0, y: 0, width: 380, height: 480)

        let panel = NSPanel(
            contentRect: hostingView.frame,
            styleMask: [.titled, .closable, .utilityWindow, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.title = "MacHub"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.backgroundColor = NSColor.windowBackgroundColor
        panel.contentView = hostingView
        panel.isMovableByWindowBackground = true

        self.hosting = hostingView
        self.panel = panel
        return panel
    }

    private func position(_ panel: NSPanel, near statusButton: NSStatusBarButton?) {
        panel.setContentSize(NSSize(width: 380, height: 480))
        if let button = statusButton, let window = button.window {
            let buttonRect = button.convert(button.bounds, to: nil)
            let screenRect = window.convertToScreen(buttonRect)
            let x = screenRect.midX - panel.frame.width / 2
            let y = screenRect.minY - panel.frame.height - 8
            panel.setFrameOrigin(NSPoint(x: max(12, x), y: max(40, y)))
        } else if let screen = NSScreen.main {
            let frame = screen.visibleFrame
            let x = frame.midX - panel.frame.width / 2
            let y = frame.midY - panel.frame.height / 2
            panel.setFrameOrigin(NSPoint(x: x, y: y))
        }
    }
}

struct HubPanelRoot: View {
    @Bindable var appState: AppState
    var onClose: () -> Void

    var body: some View {
        HubPanelView(appState: appState, onClose: onClose)
            .frame(minWidth: 360, minHeight: 440)
    }
}
