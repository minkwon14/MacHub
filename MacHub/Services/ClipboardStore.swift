import AppKit
import Foundation
import Observation
import UniformTypeIdentifiers

@MainActor
@Observable
final class ClipboardStore {
    private(set) var items: [ClipboardItem] = []
    private(set) var lastError: String?

    private let directory: URL
    private let indexURL: URL
    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()
    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    init(
        directory: URL = AppPaths.clipboardDirectory,
        indexURL: URL = AppPaths.clipboardIndexURL
    ) {
        self.directory = directory
        self.indexURL = indexURL
        reload()
    }

    func reload() {
        do {
            try AppPaths.ensureSecureDirectory(AppPaths.applicationSupportRoot)
            try AppPaths.ensureSecureDirectory(directory)
            guard FileManager.default.fileExists(atPath: indexURL.path) else {
                items = []
                try persistIndex()
                return
            }
            let data = try Data(contentsOf: indexURL)
            items = try decoder.decode([ClipboardItem].self, from: data)
                .sorted { $0.updatedAt > $1.updatedAt }
            lastError = nil
        } catch {
            lastError = error.localizedDescription
            items = []
        }
    }

    @discardableResult
    func addText(_ text: String, title: String? = nil) -> ClipboardItem? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        do {
            try prepareStorage()
            let id = UUID()
            let fileName = "\(id.uuidString).txt"
            let url = directory.appendingPathComponent(fileName)
            try Data(trimmed.utf8).write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)

            let preview = title ?? String(trimmed.prefix(80)).replacingOccurrences(of: "\n", with: " ")
            let item = ClipboardItem(id: id, kind: .text, title: preview, payloadFileName: fileName)
            items.insert(item, at: 0)
            try persistIndex()
            lastError = nil
            return item
        } catch {
            lastError = error.localizedDescription
            return nil
        }
    }

    @discardableResult
    func addImage(_ image: NSImage, title: String? = nil) -> ClipboardItem? {
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else {
            lastError = "Could not encode image."
            return nil
        }
        do {
            try prepareStorage()
            let id = UUID()
            let fileName = "\(id.uuidString).png"
            let url = directory.appendingPathComponent(fileName)
            try png.write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)

            let item = ClipboardItem(
                id: id,
                kind: .image,
                title: title ?? "Image \(Self.shortDate.string(from: Date()))",
                payloadFileName: fileName
            )
            items.insert(item, at: 0)
            try persistIndex()
            lastError = nil
            return item
        } catch {
            lastError = error.localizedDescription
            return nil
        }
    }

    func updateText(id: UUID, text: String, title: String?) {
        guard let index = items.firstIndex(where: { $0.id == id }), items[index].kind == .text else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            lastError = "Clip text cannot be empty."
            return
        }
        do {
            let url = directory.appendingPathComponent(items[index].payloadFileName)
            try Data(trimmed.utf8).write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            let cleanedTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            items[index].title = cleanedTitle.isEmpty
                ? String(trimmed.prefix(80)).replacingOccurrences(of: "\n", with: " ")
                : cleanedTitle
            items[index].updatedAt = Date()
            items.sort { $0.updatedAt > $1.updatedAt }
            try persistIndex()
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    func delete(id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        let item = items.remove(at: index)
        let url = directory.appendingPathComponent(item.payloadFileName)
        try? FileManager.default.removeItem(at: url)
        do {
            try persistIndex()
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    func fileURL(for item: ClipboardItem) -> URL {
        directory.appendingPathComponent(item.payloadFileName)
    }

    func text(for item: ClipboardItem) -> String? {
        guard item.kind == .text else { return nil }
        return try? String(contentsOf: fileURL(for: item), encoding: .utf8)
    }

    func image(for item: ClipboardItem) -> NSImage? {
        guard item.kind == .image else { return nil }
        return NSImage(contentsOf: fileURL(for: item))
    }

    /// Places the item on the system pasteboard so the user can paste (⌘V).
    @discardableResult
    func copyToPasteboard(_ item: ClipboardItem) -> Bool {
        let board = NSPasteboard.general
        board.clearContents()
        switch item.kind {
        case .text:
            guard let text = text(for: item) else { return false }
            return board.setString(text, forType: .string)
        case .image:
            guard let image = image(for: item) else { return false }
            return board.writeObjects([image])
        }
    }

    func ingestDrop(providers: [NSItemProvider]) async {
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                if let image = await loadImage(from: provider) {
                    _ = addImage(image)
                    continue
                }
            }
            if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier)
                || provider.hasItemConformingToTypeIdentifier(UTType.utf8PlainText.identifier)
                || provider.canLoadObject(ofClass: NSString.self) {
                if let text = await loadText(from: provider) {
                    _ = addText(text)
                    continue
                }
            }
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                if let url = await loadFileURL(from: provider) {
                    if let image = NSImage(contentsOf: url) {
                        _ = addImage(image, title: url.lastPathComponent)
                    } else if let text = try? String(contentsOf: url, encoding: .utf8) {
                        _ = addText(text, title: url.lastPathComponent)
                    }
                }
            }
        }
    }

    private func prepareStorage() throws {
        try AppPaths.ensureSecureDirectory(AppPaths.applicationSupportRoot)
        try AppPaths.ensureSecureDirectory(directory)
    }

    private func persistIndex() throws {
        let data = try encoder.encode(items)
        try data.write(to: indexURL, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: indexURL.path)
    }

    private func loadText(from provider: NSItemProvider) async -> String? {
        await withCheckedContinuation { continuation in
            _ = provider.loadObject(ofClass: NSString.self) { object, _ in
                continuation.resume(returning: object as? String)
            }
        }
    }

    private func loadImage(from provider: NSItemProvider) async -> NSImage? {
        await withCheckedContinuation { continuation in
            _ = provider.loadObject(ofClass: NSImage.self) { object, _ in
                continuation.resume(returning: object as? NSImage)
            }
        }
    }

    private func loadFileURL(from provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                if let data = item as? Data,
                   let url = URL(dataRepresentation: data, relativeTo: nil) {
                    continuation.resume(returning: url)
                } else if let url = item as? URL {
                    continuation.resume(returning: url)
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    private static let shortDate: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .short
        f.timeStyle = .short
        return f
    }()
}
