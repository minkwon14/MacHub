import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Transparent AppKit overlay that accepts Finder / in-vault file drops over the vault list.
/// Clicks pass through (hitTest returns nil unless a file drag is active). Do not forward
/// mouse events — that recurses through SwiftUI’s AppKitPlatformViewHost and overflows the stack.
struct VaultListDropOverlay: NSViewRepresentable {
    var entries: [VaultEntry]
    var currentDirectory: URL
    /// When non-nil, the list shows a leading “..” row that targets this parent URL.
    var parentDirectory: URL?
    var onTargeted: (Bool) -> Void
    var onDropURLs: ([URL], URL, Bool) -> Bool

    func makeNSView(context: Context) -> ClickThroughDropView {
        let view = ClickThroughDropView()
        apply(to: view)
        return view
    }

    func updateNSView(_ nsView: ClickThroughDropView, context: Context) {
        apply(to: nsView)
    }

    private func apply(to view: ClickThroughDropView) {
        view.entries = entries
        view.currentDirectory = currentDirectory
        view.parentDirectory = parentDirectory
        view.onTargeted = onTargeted
        view.onDropURLs = onDropURLs
    }

    final class ClickThroughDropView: NSView {
        var entries: [VaultEntry] = []
        var currentDirectory: URL = URL(fileURLWithPath: "/")
        var parentDirectory: URL?
        var onTargeted: ((Bool) -> Void)?
        var onDropURLs: (([URL], URL, Bool) -> Bool)?

        /// Matches VaultRow padding + thumbnail + divider.
        private let rowHeight: CGFloat = 57
        private let topPadding: CGFloat = 4

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            wantsLayer = true
            layer?.backgroundColor = NSColor.clear.cgColor
            registerForDraggedTypes([
                .fileURL,
                NSPasteboard.PasteboardType(UTType.fileURL.identifier),
                NSPasteboard.PasteboardType(UTType.url.identifier)
            ])
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        /// Claim hits only while a file drag is in progress so Finder drops land here.
        /// Otherwise return nil so SwiftUI under the overlay receives clicks/scroll.
        override func hitTest(_ point: NSPoint) -> NSView? {
            // `point` is in the superview’s coordinate system.
            let local = convert(point, from: superview)
            guard bounds.contains(local) else { return nil }
            return isFileDragActive() ? self : nil
        }

        private func isFileDragActive() -> Bool {
            let pb = NSPasteboard(name: .drag)
            if pb.availableType(from: [.fileURL]) != nil {
                return true
            }
            let fileURLType = NSPasteboard.PasteboardType(UTType.fileURL.identifier)
            if pb.availableType(from: [fileURLType]) != nil {
                return true
            }
            // In-app SwiftUI .draggable also puts file URLs on the drag pasteboard.
            if let urls = pb.readObjects(forClasses: [NSURL.self], options: [
                .urlReadingFileURLsOnly: true
            ]) as? [URL], !urls.isEmpty {
                return true
            }
            return false
        }

        override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
            guard hasFiles(sender) else { return [] }
            onTargeted?(true)
            return dragOperation(sender)
        }

        override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
            guard hasFiles(sender) else { return [] }
            return dragOperation(sender)
        }

        override func draggingExited(_ sender: NSDraggingInfo?) {
            onTargeted?(false)
        }

        override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
            hasFiles(sender)
        }

        override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
            defer { onTargeted?(false) }
            let urls = readURLs(sender)
            guard !urls.isEmpty else { return false }
            let optionDown = NSEvent.modifierFlags.contains(.option)
            let local = convert(sender.draggingLocation, from: nil)
            let destination = resolveDestination(atY: local.y)
            return onDropURLs?(urls, destination, optionDown) ?? false
        }

        /// Map drop Y (AppKit bottom-origin) onto the “..” row, a folder row, or the current folder.
        func resolveDestination(atY y: CGFloat) -> URL {
            let topDown = bounds.height - y - topPadding + enclosingScrollOffsetY()
            guard topDown >= 0 else { return currentDirectory }

            var index = Int(floor(topDown / rowHeight))
            if let parentDirectory {
                if index == 0 {
                    return parentDirectory
                }
                index -= 1
            }

            if index >= 0, index < entries.count {
                let entry = entries[index]
                if entry.isDirectory {
                    return entry.url
                }
            }
            return currentDirectory
        }

        private func enclosingScrollOffsetY() -> CGFloat {
            var view: NSView? = superview
            while let current = view {
                if let scroll = current as? NSScrollView {
                    return scroll.contentView.bounds.origin.y
                }
                view = current.superview
            }
            return 0
        }

        private func hasFiles(_ sender: NSDraggingInfo) -> Bool {
            sender.draggingPasteboard.availableType(from: [.fileURL]) != nil
                || !readURLs(sender).isEmpty
        }

        private func readURLs(_ sender: NSDraggingInfo) -> [URL] {
            let pb = sender.draggingPasteboard
            if let urls = pb.readObjects(forClasses: [NSURL.self], options: [
                .urlReadingFileURLsOnly: true
            ]) as? [URL], !urls.isEmpty {
                return urls.map { $0.standardizedFileURL }
            }
            return FileDropResolver.urlsFromDragPasteboard()
        }

        private func dragOperation(_ sender: NSDraggingInfo) -> NSDragOperation {
            if NSEvent.modifierFlags.contains(.option) { return .copy }
            if sender.draggingSourceOperationMask.contains(.move) { return .move }
            return .copy
        }
    }
}
