import AppKit
import UniformTypeIdentifiers

@MainActor
final class StatusItemController: NSObject, NSMenuDelegate {
    private let appState: AppState
    private let panelController: PanelController
    private let statusItem: NSStatusItem
    private var contextMenu: NSMenu?

    var statusButton: NSStatusBarButton? { statusItem.button }

    private var flashObserver: NSObjectProtocol?
    private var flashResetWork: DispatchWorkItem?

    init(appState: AppState, panelController: PanelController) {
        self.appState = appState
        self.panelController = panelController
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()
        configure()
    }

    private func configure() {
        if let button = statusItem.button {
            button.image = NSImage(
                systemSymbolName: "shippingbox.fill",
                accessibilityDescription: "MacHub"
            )
            button.image?.isTemplate = true
            button.toolTip = "MacHub — drop files or click"
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.target = self
            button.action = #selector(statusItemClicked(_:))

            let dropView = StatusItemDropView(frame: button.bounds)
            dropView.autoresizingMask = [.width, .height]
            dropView.onDragEntered = { [weak self] in
                self?.handleDragEntered()
            }
            dropView.onPerformDrag = { [weak self] info in
                self?.handlePerformDrag(info) ?? false
            }
            button.addSubview(dropView)
        }

        // Silent ⌃⌥⌘C feedback when the panel is closed.
        flashObserver = NotificationCenter.default.addObserver(
            forName: .macHubStatusFlash,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let message = note.object as? String ?? ""
            Task { @MainActor in
                self?.showMenuBarFlash(message)
            }
        }

        let menu = NSMenu()
        menu.delegate = self
        menu.addItem(withTitle: "Open Clipboard", action: #selector(openClipboard), keyEquivalent: "")
        menu.addItem(withTitle: "Open Vault", action: #selector(openVault), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit MacHub", action: #selector(quit), keyEquivalent: "q")
        for item in menu.items where item.action != nil {
            item.target = self
        }
        statusItem.menu = nil
        contextMenu = menu
    }

    private func showMenuBarFlash(_ message: String) {
        guard let button = statusItem.button else { return }
        button.toolTip = message
        let previousTitle = button.title
        button.title = "✓"
        flashResetWork?.cancel()
        let work = DispatchWorkItem { [weak self, weak button] in
            button?.title = previousTitle
            button?.toolTip = "MacHub — drop files or click"
            self?.flashResetWork = nil
        }
        flashResetWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6, execute: work)
    }

    @objc private func statusItemClicked(_ sender: Any?) {
        guard let event = NSApp.currentEvent else {
            panelController.toggle(near: statusButton)
            return
        }
        if event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            if let menu = contextMenu, let button = statusButton {
                let location = NSPoint(x: 0, y: button.bounds.height + 2)
                menu.popUp(positioning: nil, at: location, in: button)
            }
        } else {
            panelController.toggle(near: statusButton)
        }
    }

    @objc private func openClipboard() {
        appState.showPanel(tab: .clipboard)
        panelController.show(near: statusButton)
    }

    @objc private func openVault() {
        appState.showPanel(tab: .vault)
        panelController.show(near: statusButton)
    }

    @objc private func openSettings() {
        appState.showPanel(tab: .settings)
        panelController.show(near: statusButton)
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    private func handleDragEntered() {
        appState.showPanel(tab: .vault)
        panelController.show(near: statusButton)
    }

    private func handlePerformDrag(_ info: NSDraggingInfo) -> Bool {
        let optionDown = NSEvent.modifierFlags.contains(.option)
        let pb = info.draggingPasteboard

        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [
            .urlReadingFileURLsOnly: true
        ]) as? [URL], !urls.isEmpty {
            let mode = appState.resolveVaultTransferMode(optionModifierDown: optionDown)
            _ = appState.vault.stash(urls: urls, mode: mode)
            appState.showPanel(tab: .vault)
            panelController.show(near: statusButton)
            appState.flash(appState.vault.lastTransferSummary ?? "Stashed files.")
            return true
        }

        if let string = pb.string(forType: .string), !string.isEmpty {
            _ = appState.clipboard.addText(string)
            appState.showPanel(tab: .clipboard)
            panelController.show(near: statusButton)
            return true
        }

        if let images = pb.readObjects(forClasses: [NSImage.self], options: nil) as? [NSImage],
           let image = images.first {
            _ = appState.clipboard.addImage(image)
            appState.showPanel(tab: .clipboard)
            panelController.show(near: statusButton)
            return true
        }

        return false
    }
}

/// Overlay drop target on the status item. Forwards clicks to the button; handles drag-enter.
final class StatusItemDropView: NSView {
    var onDragEntered: (() -> Void)?
    var onPerformDrag: ((NSDraggingInfo) -> Bool)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([
            .fileURL,
            .png,
            .tiff,
            .string,
            NSPasteboard.PasteboardType(UTType.image.identifier),
            NSPasteboard.PasteboardType(UTType.plainText.identifier)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func mouseDown(with event: NSEvent) {
        superview?.mouseDown(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        superview?.mouseUp(with: event)
    }

    override func rightMouseDown(with event: NSEvent) {
        superview?.rightMouseDown(with: event)
    }

    override func rightMouseUp(with event: NSEvent) {
        superview?.rightMouseUp(with: event)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        onDragEntered?()
        if sender.draggingPasteboard.availableType(from: [.fileURL]) != nil {
            return NSEvent.modifierFlags.contains(.option) ? .move : .copy
        }
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        if sender.draggingPasteboard.availableType(from: [.fileURL]) != nil {
            return NSEvent.modifierFlags.contains(.option) ? .move : .copy
        }
        return .copy
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        onPerformDrag?(sender) ?? false
    }
}
