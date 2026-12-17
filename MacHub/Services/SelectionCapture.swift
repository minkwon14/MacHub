import AppKit
import ApplicationServices

enum SelectionCapture {
    /// Prefer focused-app selected text (Accessibility); otherwise current pasteboard text/image.
    @MainActor
    static func capturePreferredContent() -> CaptureResult {
        if let text = selectedTextViaAccessibility(), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .text(text, source: .selection)
        }
        return capturePasteboard()
    }

    @MainActor
    static func capturePasteboard() -> CaptureResult {
        let board = NSPasteboard.general
        if let text = board.string(forType: .string), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .text(text, source: .pasteboard)
        }
        if let images = board.readObjects(forClasses: [NSImage.self], options: nil) as? [NSImage],
           let image = images.first {
            return .image(image, source: .pasteboard)
        }
        return .empty
    }

    enum Source: String {
        case selection
        case pasteboard
    }

    enum CaptureResult {
        case text(String, source: Source)
        case image(NSImage, source: Source)
        case empty
    }

    private static func selectedTextViaAccessibility() -> String? {
        let system = AXUIElementCreateSystemWide()
        var focusedRef: CFTypeRef?
        let focusedStatus = AXUIElementCopyAttributeValue(
            system,
            kAXFocusedUIElementAttribute as CFString,
            &focusedRef
        )
        guard focusedStatus == .success, let focused = focusedRef else { return nil }

        var selectedRef: CFTypeRef?
        let selectedStatus = AXUIElementCopyAttributeValue(
            focused as! AXUIElement,
            kAXSelectedTextAttribute as CFString,
            &selectedRef
        )
        guard selectedStatus == .success, let selected = selectedRef as? String else { return nil }
        return selected
    }
}
