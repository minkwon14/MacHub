import AppKit
import Foundation
import UniformTypeIdentifiers

/// Resolves Finder / SwiftUI file drops to real on-disk URLs.
/// Avoid `loadFileRepresentation(public.file-url)` — it creates a bogus temp named `fileURL`.
enum FileDropResolver {
    /// Read file URLs from the drag pasteboard (most reliable for Finder → SwiftUI drops).
    static func urlsFromDragPasteboard() -> [URL] {
        var boards: [NSPasteboard] = [NSPasteboard.general]
        // Classic drag pasteboard name (NSDragPboard).
        boards.insert(NSPasteboard(name: NSPasteboard.Name("Apple CFPasteboard drag")), at: 0)
        if #available(macOS 14.0, *) {
            boards.insert(NSPasteboard(name: .drag), at: 0)
        }

        for board in boards {
            if let urls = board.readObjects(forClasses: [NSURL.self], options: [
                .urlReadingFileURLsOnly: true
            ]) as? [URL], !urls.isEmpty {
                return urls.map { $0.standardizedFileURL }
            }
        }
        return []
    }

    static func resolveURLs(from providers: [NSItemProvider]) async -> [URL] {
        // Prefer live drag pasteboard (works even when NSItemProvider decoding fails).
        let fromPasteboard = urlsFromDragPasteboard()
        if !fromPasteboard.isEmpty {
            return fromPasteboard
        }

        var urls: [URL] = []
        for provider in providers {
            if let url = await resolveFileURL(from: provider) {
                urls.append(url)
            }
        }
        var seen = Set<URL>()
        return urls.filter { seen.insert($0).inserted }
    }

    static func resolveFileURL(from provider: NSItemProvider) async -> URL? {
        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            if let url = await loadItemURL(provider, typeIdentifier: UTType.fileURL.identifier),
               isUsableFileURL(url) {
                return url.standardizedFileURL
            }
        }

        if provider.canLoadObject(ofClass: NSURL.self) {
            if let url = await loadNSURL(from: provider), isUsableFileURL(url) {
                return url.standardizedFileURL
            }
        }

        if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
            if let url = await loadItemURL(provider, typeIdentifier: UTType.url.identifier),
               isUsableFileURL(url) {
                return url.standardizedFileURL
            }
        }

        return nil
    }

    private static func isUsableFileURL(_ url: URL) -> Bool {
        url.isFileURL && FileManager.default.fileExists(atPath: url.path)
    }

    private static func loadNSURL(from provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            _ = provider.loadObject(ofClass: NSURL.self) { object, _ in
                continuation.resume(returning: (object as? NSURL) as URL?)
            }
        }
    }

    private static func loadItemURL(_ provider: NSItemProvider, typeIdentifier: String) async -> URL? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: typeIdentifier, options: nil) { item, _ in
                continuation.resume(returning: decodeFileURL(item))
            }
        }
    }

    nonisolated static func decodeFileURL(_ item: Any?) -> URL? {
        if let url = item as? URL, url.isFileURL {
            return url
        }
        if let url = item as? NSURL {
            let asURL = url as URL
            if asURL.isFileURL { return asURL }
            if let path = url.path, path.hasPrefix("/") {
                return URL(fileURLWithPath: path)
            }
        }
        if let data = item as? Data {
            // Finder encoding: URL dataRepresentation (do NOT use isAbsolute: true).
            if let url = URL(dataRepresentation: data, relativeTo: nil), url.isFileURL {
                return url
            }
            if let string = String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) {
                if let url = URL(string: string), url.isFileURL {
                    return url
                }
                if string.hasPrefix("/") {
                    return URL(fileURLWithPath: string)
                }
            }
        }
        if let string = item as? String {
            let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
            if let url = URL(string: trimmed), url.isFileURL { return url }
            if trimmed.hasPrefix("/") { return URL(fileURLWithPath: trimmed) }
        }
        if let nsString = item as? NSString {
            let trimmed = nsString as String
            if let url = URL(string: trimmed), url.isFileURL { return url }
            if trimmed.hasPrefix("/") { return URL(fileURLWithPath: trimmed) }
        }
        return nil
    }
}
