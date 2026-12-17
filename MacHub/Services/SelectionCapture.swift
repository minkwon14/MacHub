import AppKit
import ApplicationServices
import Carbon.HIToolbox

enum SelectionCapture {
    /// Prefer **currently selected text** in the frontmost app. Pasteboard only if there is no selection.
    @MainActor
    static func capturePreferredContent() -> CaptureResult {
        _ = ensureAccessibilityPermission(prompt: true)

        if let text = selectedTextViaAccessibility(),
           !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .text(text, source: .selection)
        }

        // Accessibility may not expose selectedText in some apps; Cmd+C reads the live selection.
        if AXIsProcessTrusted(), let text = selectedTextViaCopyShortcut(),
           !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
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

    /// Prompt once (system dialog) if MacHub is not trusted for Accessibility.
    @discardableResult
    static func ensureAccessibilityPermission(prompt: Bool) -> Bool {
        if AXIsProcessTrusted() { return true }
        guard prompt else { return false }
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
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

    // MARK: - Accessibility

    private static func selectedTextViaAccessibility() -> String? {
        let system = AXUIElementCreateSystemWide()

        if let text = selectedText(from: focusedElement(systemWide: system)), !text.isEmpty {
            return text
        }

        // Some apps put selection on the focused application’s focused UI element.
        var appRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            system,
            kAXFocusedApplicationAttribute as CFString,
            &appRef
        ) == .success,
              let app = appRef else {
            return nil
        }
        let appElement = app as! AXUIElement

        var focusedInApp: CFTypeRef?
        if AXUIElementCopyAttributeValue(
            appElement,
            kAXFocusedUIElementAttribute as CFString,
            &focusedInApp
        ) == .success,
           let focusedInApp,
           let text = selectedText(from: focusedInApp as! AXUIElement),
           !text.isEmpty {
            return text
        }

        return nil
    }

    private static func focusedElement(systemWide: AXUIElement) -> AXUIElement? {
        var focusedRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            systemWide,
            kAXFocusedUIElementAttribute as CFString,
            &focusedRef
        ) == .success,
              let focusedRef else {
            return nil
        }
        return (focusedRef as! AXUIElement)
    }

    private static func selectedText(from element: AXUIElement?) -> String? {
        guard let element else { return nil }

        var current: AXUIElement? = element
        for _ in 0..<6 {
            guard let node = current else { break }

            var selectedRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(
                node,
                kAXSelectedTextAttribute as CFString,
                &selectedRef
            ) == .success,
               let selected = selectedRef as? String,
               !selected.isEmpty {
                return selected
            }

            // Fallback: selected range + full value (common in some text views).
            if let ranged = selectedTextFromRange(on: node), !ranged.isEmpty {
                return ranged
            }

            var parentRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(
                node,
                kAXParentAttribute as CFString,
                &parentRef
            ) == .success,
               let parentRef {
                current = (parentRef as! AXUIElement)
            } else {
                break
            }
        }
        return nil
    }

    private static func selectedTextFromRange(on element: AXUIElement) -> String? {
        var rangeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            element,
            kAXSelectedTextRangeAttribute as CFString,
            &rangeRef
        ) == .success,
              let rangeRef else {
            return nil
        }

        var range = CFRange()
        guard AXValueGetValue(rangeRef as! AXValue, .cfRange, &range), range.length > 0 else {
            return nil
        }

        var valueRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            element,
            kAXValueAttribute as CFString,
            &valueRef
        ) == .success,
              let full = valueRef as? String else {
            return nil
        }

        let ns = full as NSString
        let nsRange = NSRange(location: range.location, length: range.length)
        guard nsRange.location != NSNotFound,
              nsRange.location + nsRange.length <= ns.length else {
            return nil
        }
        return ns.substring(with: nsRange)
    }

    /// Temporarily Cmd+C to capture the live selection, then restore the pasteboard.
    private static func selectedTextViaCopyShortcut() -> String? {
        let board = NSPasteboard.general
        let saved = board.pasteboardItems?.compactMap { item -> [NSPasteboard.PasteboardType: Data]? in
            var dict: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types {
                if let data = item.data(forType: type) {
                    dict[type] = data
                }
            }
            return dict.isEmpty ? nil : dict
        }

        let changeCountBefore = board.changeCount
        postKeyChord(keyCode: CGKeyCode(kVK_ANSI_C), flags: .maskCommand)

        // Wait briefly for the frontmost app to update the pasteboard.
        let deadline = Date().addingTimeInterval(0.35)
        while Date() < deadline {
            if board.changeCount != changeCountBefore { break }
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }

        let didChange = board.changeCount != changeCountBefore
        let captured = board.string(forType: .string)
        restorePasteboard(saved)

        // If changeCount never moved, Cmd+C likely did nothing (no selection / blocked).
        guard didChange,
              let captured,
              !captured.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return captured
    }

    private static func postKeyChord(keyCode: CGKeyCode, flags: CGEventFlags) {
        let source = CGEventSource(stateID: .hidSystemState)
        let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true)
        let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false)
        down?.flags = flags
        up?.flags = flags
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
    }

    private static func restorePasteboard(_ saved: [[NSPasteboard.PasteboardType: Data]]?) {
        let board = NSPasteboard.general
        board.clearContents()
        guard let saved, !saved.isEmpty else { return }
        var items: [NSPasteboardItem] = []
        for dict in saved {
            let item = NSPasteboardItem()
            for (type, data) in dict {
                item.setData(data, forType: type)
            }
            items.append(item)
        }
        board.writeObjects(items)
    }
}
