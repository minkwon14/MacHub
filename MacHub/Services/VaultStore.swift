import AppKit
import Foundation
import Observation
import UniformTypeIdentifiers

struct VaultEntry: Identifiable, Hashable, Sendable {
    var id: URL { url }
    var url: URL
    var name: String
    var isDirectory: Bool
    var fileSize: Int64?
    var modifiedAt: Date?
}

@MainActor
@Observable
final class VaultStore {
    private(set) var entries: [VaultEntry] = []
    private(set) var lastError: String?
    private(set) var lastTransferSummary: String?

    let directory: URL

    init(directory: URL = AppPaths.vaultDirectory) {
        self.directory = directory
        ensureVault()
        reload()
    }

    func ensureVault() {
        do {
            try AppPaths.ensureSecureDirectory(AppPaths.applicationSupportRoot)
            try AppPaths.ensureSecureDirectory(directory)
            try AppPaths.ensureVaultSearchExclusion(at: directory)
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    func reload() {
        ensureVault()
        do {
            let urls = try FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey, .isHiddenKey],
                options: [.skipsHiddenFiles]
            )
            entries = urls.compactMap { url -> VaultEntry? in
                let values = try? url.resourceValues(forKeys: [
                    .isDirectoryKey, .fileSizeKey, .contentModificationDateKey
                ])
                return VaultEntry(
                    url: url,
                    name: url.lastPathComponent,
                    isDirectory: values?.isDirectory ?? false,
                    fileSize: Int64(values?.fileSize ?? 0),
                    modifiedAt: values?.contentModificationDate
                )
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            lastError = nil
        } catch {
            lastError = error.localizedDescription
            entries = []
        }
    }

    @discardableResult
    func stash(urls: [URL], mode: VaultTransferMode) -> Int {
        ensureVault()
        var success = 0
        var failures: [String] = []
        for source in urls {
            do {
                let dest = uniqueDestination(for: source.lastPathComponent)
                switch mode {
                case .copy:
                    try FileManager.default.copyItem(at: source, to: dest)
                case .move:
                    try FileManager.default.moveItem(at: source, to: dest)
                }
                try FileManager.default.setAttributes(
                    [.posixPermissions: 0o600],
                    ofItemAtPath: dest.path
                )
                success += 1
            } catch {
                failures.append("\(source.lastPathComponent): \(error.localizedDescription)")
            }
        }
        reload()
        if failures.isEmpty {
            lastTransferSummary = "\(mode.title)ed \(success) item(s) into vault."
            lastError = nil
        } else {
            lastTransferSummary = "Stashed \(success); \(failures.count) failed."
            lastError = failures.joined(separator: "\n")
        }
        return success
    }

    func delete(_ entry: VaultEntry) {
        do {
            try FileManager.default.trashItem(at: entry.url, resultingItemURL: nil)
            reload()
            lastError = nil
        } catch {
            // Fall back to permanent delete if trash fails.
            do {
                try FileManager.default.removeItem(at: entry.url)
                reload()
                lastError = nil
            } catch {
                lastError = error.localizedDescription
            }
        }
    }

    func revealInFinder(_ entry: VaultEntry) {
        NSWorkspace.shared.activateFileViewerSelecting([entry.url])
    }

    func openVaultInFinder() {
        ensureVault()
        NSWorkspace.shared.open(directory)
    }

    func open(_ entry: VaultEntry) {
        NSWorkspace.shared.open(entry.url)
    }

    func ingestDrop(providers: [NSItemProvider], mode: VaultTransferMode) async {
        var urls: [URL] = []
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            if let url = await loadFileURL(from: provider) {
                // Access security-scoped resources when present.
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                urls.append(url)
            }
        }
        guard !urls.isEmpty else { return }
        _ = stash(urls: urls, mode: mode)
    }

    private func uniqueDestination(for fileName: String) -> URL {
        var candidate = directory.appendingPathComponent(fileName)
        if !FileManager.default.fileExists(atPath: candidate.path) {
            return candidate
        }
        let base = (fileName as NSString).deletingPathExtension
        let ext = (fileName as NSString).pathExtension
        var index = 1
        repeat {
            let suffix = ext.isEmpty ? "\(base)-\(index)" : "\(base)-\(index).\(ext)"
            candidate = directory.appendingPathComponent(suffix)
            index += 1
        } while FileManager.default.fileExists(atPath: candidate.path)
        return candidate
    }

    private func loadFileURL(from provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                if let data = item as? Data,
                   let url = URL(dataRepresentation: data, relativeTo: nil) {
                    continuation.resume(returning: url)
                } else if let url = item as? URL {
                    continuation.resume(returning: url)
                } else if let string = item as? String, let url = URL(string: string) {
                    continuation.resume(returning: url)
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }
}
