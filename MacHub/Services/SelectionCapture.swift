import AppKit
import ApplicationServices
import Carbon.HIToolbox

enum SelectionCapture {
    /// Canonical install the user should launch (stable TCC identity for local builds).
    static var canonicalAppURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Applications/MacHub.app", isDirectory: true)
    }

    private static var didPromptAccessibilityThisSession = false
    private static var didWarnNonCanonicalPath = false

    private static var promptStateURL: URL {
        AppPaths.applicationSupportRoot.appendingPathComponent("accessibility-prompt-state.json")
    }

    private struct PromptState: Codable {
        var lastPromptedCDHash: String?
        var lastPromptedAt: Double?
    }

    /// Prefer **currently selected text** in the frontmost app. Pasteboard only if there is no selection.
    @MainActor
    static func capturePreferredContent() -> CaptureResult {
        warnIfNonCanonicalLaunchPath()

        // Caller should ensure trust / prompt-once; never re-prompt here.
        guard AXIsProcessTrusted() else { return .empty }

        if let text = selectedTextViaAccessibility(),
           !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .text(text, source: .selection)
        }

        // Only when already trusted: some apps omit AXSelectedText; Cmd+C reads the live selection.
        if let text = selectedTextViaCopyShortcut(),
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

    /// Check trust without prompting. Call once at launch.
    @discardableResult
    static func refreshTrustStatus() -> Bool {
        AXIsProcessTrusted()
    }

    /// System Accessibility sheet at most **once per process** by default.
    /// Pass `force: true` (Settings) to clear the skip and show the sheet again.
    @discardableResult
    static func ensureAccessibilityPermission(promptIfNeeded: Bool, force: Bool = false) -> Bool {
        if AXIsProcessTrusted() {
            return true
        }
        guard promptIfNeeded else { return false }

        if force {
            clearPromptState()
            didPromptAccessibilityThisSession = false
        }

        guard !didPromptAccessibilityThisSession else { return false }

        let hash = currentCDHash() ?? "unknown"
        var state = loadPromptState()
        // Skip only if we already prompted for this CDHash *and* it was recent (< 24h).
        // Prevents permanent lockout after `tccutil reset` / user toggling permission off.
        if !force,
           state.lastPromptedCDHash == hash,
           let at = state.lastPromptedAt,
           Date().timeIntervalSince1970 - at < 24 * 60 * 60 {
            didPromptAccessibilityThisSession = true
            NSLog("MacHub: skipping Accessibility system prompt (already prompted for CDHash %@)", hash)
            return false
        }

        didPromptAccessibilityThisSession = true
        state.lastPromptedCDHash = hash
        state.lastPromptedAt = Date().timeIntervalSince1970
        savePromptState(state)

        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    /// Clears the once-per-CDHash skip so Settings can re-show the system sheet.
    static func clearPromptState() {
        didPromptAccessibilityThisSession = false
        try? FileManager.default.removeItem(at: promptStateURL)
    }

    static func accessibilityNeedsRelaunchMessage() -> String {
        let extras = duplicateInstallSummary()
        var message = """
        Enable MacHub under System Settings → Privacy & Security → Accessibility \
        for \(canonicalAppURL.path), then quit and run scripts/open-macHub.sh only.
        """
        if !extras.isEmpty {
            message += " " + extras
        }
        return message
    }

    static var isRunningFromCanonicalLocation: Bool {
        let running = Bundle.main.bundleURL.resolvingSymlinksInPath().standardizedFileURL.path
        let canonical = canonicalAppURL.resolvingSymlinksInPath().standardizedFileURL.path
        return running == canonical
    }

    /// Short status lines for Settings (trust, path, signature, duplicates).
    static func accessibilityDiagnosticsLines() -> [String] {
        var lines: [String] = []
        lines.append(AXIsProcessTrusted() ? "Accessibility: trusted" : "Accessibility: not trusted")
        lines.append(
            isRunningFromCanonicalLocation
                ? "Launch path: canonical (~/Applications/MacHub.app)"
                : "Launch path: NON-canonical — use scripts/open-macHub.sh"
        )
        if let hash = currentCDHash() {
            lines.append("CDHash: \(hash.prefix(16))…")
        }
        if let authority = signingAuthority() {
            lines.append("Signed by: \(authority)")
        } else {
            lines.append("Signed by: ad-hoc / unknown (TCC resets on rebuild)")
        }
        let dupes = discoverMacHubAppURLs().filter {
            $0.resolvingSymlinksInPath().standardizedFileURL
                != canonicalAppURL.resolvingSymlinksInPath().standardizedFileURL
        }
        if dupes.isEmpty {
            lines.append("Other MacHub installs: none found")
        } else {
            lines.append("Other MacHub installs (\(dupes.count)) — remove stale Accessibility rows:")
            for url in dupes.prefix(6) {
                lines.append("  • \(url.path)")
            }
        }
        return lines
    }

    /// All discovered MacHub.app bundles with bundle id `com.local.MacHub`.
    static func discoverMacHubAppURLs() -> [URL] {
        var found: [URL] = []
        var seen = Set<String>()

        func consider(_ url: URL) {
            let standardized = url.resolvingSymlinksInPath().standardizedFileURL
            guard standardized.pathExtension == "app" else { return }
            guard Bundle(url: standardized)?.bundleIdentifier == "com.local.MacHub"
                    || (try? isMacHubBundle(at: standardized)) == true else { return }
            let key = standardized.path
            guard !seen.contains(key) else { return }
            seen.insert(key)
            found.append(standardized)
        }

        consider(canonicalAppURL)
        consider(Bundle.main.bundleURL)

        let probeRoots: [URL] = [
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications"),
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents/Projects/MacHub"),
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Developer/Xcode/DerivedData"),
            URL(fileURLWithPath: "/Applications")
        ]
        let fm = FileManager.default
        for root in probeRoots where fm.fileExists(atPath: root.path) {
            if let enumerator = fm.enumerator(
                at: root,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) {
                var budget = 4000
                for case let item as URL in enumerator {
                    budget -= 1
                    if budget <= 0 { break }
                    if item.lastPathComponent == "MacHub.app" {
                        consider(item)
                        enumerator.skipDescendants()
                    }
                }
            }
        }

        // Spotlight (may miss some DerivedData paths).
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/mdfind")
        task.arguments = ["kMDItemCFBundleIdentifier == 'com.local.MacHub'"]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = Pipe()
        do {
            try task.run()
            task.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let text = String(data: data, encoding: .utf8) ?? ""
            for line in text.split(separator: "\n") {
                consider(URL(fileURLWithPath: String(line)))
            }
        } catch {
            // Optional.
        }

        return found.sorted { $0.path < $1.path }
    }

    static func currentCDHash() -> String? {
        codesignField("CDHash=")
    }

    static func signingAuthority() -> String? {
        let authority = codesignField("Authority=")
        if authority == nil || authority == "adhoc" {
            // Ad-hoc dumps often omit Authority= or only show Signature=adhoc.
            if codesignDump().contains("Signature=adhoc") {
                return nil
            }
        }
        return authority
    }

    private static func codesignField(_ prefix: String) -> String? {
        for line in codesignDump().split(separator: "\n") {
            let s = String(line)
            if s.hasPrefix(prefix) {
                return String(s.dropFirst(prefix.count))
            }
        }
        return nil
    }

    private static func codesignDump() -> String {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        task.arguments = ["-dv", "--verbose=4", Bundle.main.bundleURL.path]
        let err = Pipe()
        // codesign writes details to stderr.
        task.standardError = err
        task.standardOutput = Pipe()
        do {
            try task.run()
            task.waitUntilExit()
            let data = err.fileHandleForReading.readDataToEndOfFile()
            return String(data: data, encoding: .utf8) ?? ""
        } catch {
            return ""
        }
    }

    private static func isMacHubBundle(at url: URL) throws -> Bool {
        let plist = url.appendingPathComponent("Contents/Info.plist")
        let data = try Data(contentsOf: plist)
        let obj = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        guard let dict = obj as? [String: Any] else { return false }
        return (dict["CFBundleIdentifier"] as? String) == "com.local.MacHub"
    }

    private static func duplicateInstallSummary() -> String {
        let dupes = discoverMacHubAppURLs().filter {
            $0.resolvingSymlinksInPath().standardizedFileURL
                != canonicalAppURL.resolvingSymlinksInPath().standardizedFileURL
        }
        guard !dupes.isEmpty else { return "" }
        return "Also remove \(dupes.count) duplicate MacHub Accessibility entry(ies) for other installs."
    }

    private static func loadPromptState() -> PromptState {
        do {
            try AppPaths.ensureSecureDirectory(AppPaths.applicationSupportRoot)
            guard FileManager.default.fileExists(atPath: promptStateURL.path) else {
                return PromptState()
            }
            let data = try Data(contentsOf: promptStateURL)
            return try JSONDecoder().decode(PromptState.self, from: data)
        } catch {
            return PromptState()
        }
    }

    private static func savePromptState(_ state: PromptState) {
        do {
            try AppPaths.ensureSecureDirectory(AppPaths.applicationSupportRoot)
            let data = try JSONEncoder().encode(state)
            try data.write(to: promptStateURL, options: [.atomic])
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o600],
                ofItemAtPath: promptStateURL.path
            )
        } catch {
            // Best-effort.
        }
    }

    private static func warnIfNonCanonicalLaunchPath() {
        guard !didWarnNonCanonicalPath else { return }
        guard !isRunningFromCanonicalLocation else { return }
        didWarnNonCanonicalPath = true
        NSLog(
            "MacHub: running from %@ — prefer %@ so Accessibility (TCC) stays stable across launches.",
            Bundle.main.bundleURL.path,
            canonicalAppURL.path
        )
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
    /// Requires Accessibility trust already (caller must check).
    private static func selectedTextViaCopyShortcut() -> String? {
        guard AXIsProcessTrusted() else { return nil }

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

        let deadline = Date().addingTimeInterval(0.35)
        while Date() < deadline {
            if board.changeCount != changeCountBefore { break }
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }

        let didChange = board.changeCount != changeCountBefore
        let captured = board.string(forType: .string)
        restorePasteboard(saved)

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
