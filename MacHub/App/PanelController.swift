import AppKit
import SwiftUI

enum PanelAnchor {
    case statusItem
    case mouseCursor
}

@MainActor
final class PanelController: NSObject, NSWindowDelegate {
    private var panel: NSPanel?
    private let appState: AppState
    private var hosting: NSHostingView<HubPanelRoot>?
    private var resizeSaveWorkItem: DispatchWorkItem?

    init(appState: AppState) {
        self.appState = appState
        super.init()
    }

    func show(near statusButton: NSStatusBarButton?, anchor: PanelAnchor = .statusItem) {
        let panel = ensurePanel()
        applyRememberedSize(to: panel)
        position(panel, near: statusButton, anchor: anchor)
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        appState.isPanelVisible = true
    }

    func hide() {
        persistCurrentSize()
        panel?.orderOut(nil)
        appState.isPanelVisible = false
    }

    func toggle(near statusButton: NSStatusBarButton?, anchor: PanelAnchor = .statusItem) {
        if appState.isPanelVisible {
            hide()
        } else {
            show(near: statusButton, anchor: anchor)
        }
    }

    func refreshVisibility(near statusButton: NSStatusBarButton?, anchor: PanelAnchor = .statusItem) {
        if appState.isPanelVisible {
            show(near: statusButton, anchor: anchor)
        } else {
            hide()
        }
    }

    private func ensurePanel() -> NSPanel {
        if let panel {
            return panel
        }

        let size = appState.settings.panelSize.cgSize
        let root = HubPanelRoot(appState: appState) { [weak self] in
            self?.hide()
        }
        let hostingView = NSHostingView(rootView: root)
        hostingView.frame = NSRect(origin: .zero, size: size)

        let panel = NSPanel(
            contentRect: hostingView.frame,
            styleMask: [.titled, .closable, .resizable, .utilityWindow, .nonactivatingPanel, .fullSizeContentView],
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
        panel.minSize = NSSize(width: 360, height: 420)
        panel.maxSize = NSSize(width: 900, height: 1200)
        panel.delegate = self

        self.hosting = hostingView
        self.panel = panel
        return panel
    }

    private func applyRememberedSize(to panel: NSPanel) {
        let size = appState.settings.panelSize.cgSize
        let frame = panel.frame
        // Keep top-left stable when applying size if already on screen.
        var newFrame = frame
        newFrame.size = size
        if frame.width > 1, frame.height > 1 {
            newFrame.origin.y = frame.maxY - size.height
        }
        panel.setFrame(newFrame, display: false)
        panel.setContentSize(size)
    }

    private func position(_ panel: NSPanel, near statusButton: NSStatusBarButton?, anchor: PanelAnchor) {
        switch anchor {
        case .mouseCursor:
            positionNearMouse(panel)
        case .statusItem:
            positionNearStatusItem(panel, statusButton: statusButton)
        }
    }

    private func positionNearStatusItem(_ panel: NSPanel, statusButton: NSStatusBarButton?) {
        if let button = statusButton, let window = button.window {
            let buttonRect = button.convert(button.bounds, to: nil)
            let screenRect = window.convertToScreen(buttonRect)
            let x = screenRect.midX - panel.frame.width / 2
            let y = screenRect.minY - panel.frame.height - 8
            panel.setFrameOrigin(clampOrigin(NSPoint(x: x, y: y), for: panel))
        } else {
            positionNearMouse(panel)
        }
    }

    /// Place the panel in empty space near the pointer — not under it.
    /// Prefer right of the pointer; fall back left, then below/above as needed.
    private func positionNearMouse(_ panel: NSPanel) {
        let mouse = NSEvent.mouseLocation
        let size = panel.frame.size
        let gap: CGFloat = 14
        let margin: CGFloat = 8

        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else {
            panel.setFrameOrigin(NSPoint(x: mouse.x + gap, y: mouse.y - size.height / 2))
            return
        }

        let minX = visible.minX + margin
        let minY = visible.minY + margin
        let maxX = visible.maxX - size.width - margin
        let maxY = visible.maxY - size.height - margin

        let rightX = mouse.x + gap
        let leftX = mouse.x - gap - size.width
        let roomRight = visible.maxX - (mouse.x + gap)
        let roomLeft = (mouse.x - gap) - visible.minX

        // Horizontal preference: right, then left, else side with more room (clamped).
        let preferredX: CGFloat
        if roomRight >= size.width {
            preferredX = rightX
        } else if roomLeft >= size.width {
            preferredX = leftX
        } else if roomRight >= roomLeft {
            preferredX = min(max(minX, rightX), maxX)
        } else {
            preferredX = min(max(minX, leftX), maxX)
        }

        // Vertically center on the pointer when sitting beside it.
        var preferredY = mouse.y - size.height / 2
        preferredY = min(max(minY, preferredY), maxY)

        var origin = NSPoint(x: preferredX, y: preferredY)
        var frame = NSRect(origin: origin, size: size)

        // If clamping put the panel over the pointer, shift below then above.
        if frame.insetBy(dx: -2, dy: -2).contains(mouse) {
            let belowY = mouse.y - gap - size.height
            let aboveY = mouse.y + gap
            if belowY >= minY {
                origin.y = belowY
            } else if aboveY <= maxY {
                origin.y = aboveY
            } else {
                // Pick whichever keeps more of the panel on-screen and clear of the pointer.
                let clampedBelow = min(max(minY, belowY), maxY)
                let clampedAbove = min(max(minY, aboveY), maxY)
                let belowFrame = NSRect(origin: NSPoint(x: origin.x, y: clampedBelow), size: size)
                origin.y = belowFrame.insetBy(dx: -2, dy: -2).contains(mouse) ? clampedAbove : clampedBelow
            }
            // Also nudge horizontally if still overlapping after vertical move.
            frame = NSRect(origin: origin, size: size)
            if frame.insetBy(dx: -2, dy: -2).contains(mouse) {
                if roomRight >= roomLeft {
                    origin.x = min(max(minX, mouse.x + gap), maxX)
                } else {
                    origin.x = min(max(minX, mouse.x - gap - size.width), maxX)
                }
            }
        }

        origin.x = min(max(minX, origin.x), maxX)
        origin.y = min(max(minY, origin.y), maxY)
        panel.setFrameOrigin(origin)
    }

    private func clampOrigin(_ origin: NSPoint, for panel: NSPanel) -> NSPoint {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else {
            return NSPoint(x: max(12, origin.x), y: max(40, origin.y))
        }
        let maxX = visible.maxX - panel.frame.width - 8
        let maxY = visible.maxY - panel.frame.height - 8
        return NSPoint(
            x: min(max(visible.minX + 8, origin.x), maxX),
            y: min(max(visible.minY + 8, origin.y), maxY)
        )
    }

    private func persistCurrentSize() {
        guard let panel else { return }
        let size = panel.frame.size
        appState.settings.updatePanelSize(width: size.width, height: size.height)
    }

    // MARK: - NSWindowDelegate

    func windowDidResize(_ notification: Notification) {
        resizeSaveWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.persistCurrentSize()
        }
        resizeSaveWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    func windowWillClose(_ notification: Notification) {
        persistCurrentSize()
        appState.isPanelVisible = false
    }
}

struct HubPanelRoot: View {
    @Bindable var appState: AppState
    var onClose: () -> Void

    var body: some View {
        HubPanelView(appState: appState, onClose: onClose)
            .frame(minWidth: 360, minHeight: 420)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
