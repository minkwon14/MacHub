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
    /// Folder currently being browsed (always under `directory`).
    private(set) var currentDirectory: URL

    let directory: URL

    var isAtRoot: Bool {
        currentDirectory.standardizedFileURL == directory.standardizedFileURL
    }

    /// Relative path components from vault root for breadcrumb UI.
    var breadcrumbComponents: [String] {
        let root = directory.standardizedFileURL.path
        let current = currentDirectory.standardizedFileURL.path
        guard current.hasPrefix(root) else { return [] }
        let remainder = String(current.dropFirst(root.count))
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !remainder.isEmpty else { return [] }
        return remainder.split(separator: "/").map(String.init)
    }

    init(directory: URL = AppPaths.vaultDirectory) {
        self.directory = directory
        self.currentDirectory = directory
        ensureVault()
        reload()
    }

    func ensureVault() {
        do {
            try AppPaths.ensureSecureDirectory(AppPaths.applicationSupportRoot)
            try AppPaths.ensureSecureDirectory(directory)
            try AppPaths.ensureVaultSearchExclusion(at: directory)
            if !isPathInsideVault(currentDirectory) {
                currentDirectory = directory
            }
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    func reload() {
        ensureVault()
        do {
            let urls = try FileManager.default.contentsOfDirectory(
                at: currentDirectory,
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
            .sorted { lhs, rhs in
                if lhs.isDirectory != rhs.isDirectory {
                    return lhs.isDirectory && !rhs.isDirectory
                }
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }
            lastError = nil
        } catch {
            lastError = error.localizedDescription
            entries = []
        }
    }

    func enterFolder(_ entry: VaultEntry) {
        guard entry.isDirectory, isPathInsideVault(entry.url) else { return }
        currentDirectory = entry.url.standardizedFileURL
        reload()
    }

    func goUp() {
        guard !isAtRoot else { return }
        let parent = currentDirectory.deletingLastPathComponent().standardizedFileURL
        currentDirectory = isPathInsideVault(parent) ? parent : directory
        reload()
    }

    func goToRoot() {
        currentDirectory = directory
        reload()
    }

    /// Navigate to a breadcrumb depth (0 = first folder under root).
    func goToBreadcrumb(depth: Int) {
        guard depth >= 0 else {
            goToRoot()
            return
        }
        let comps = breadcrumbComponents
        guard depth < comps.count else { return }
        var url = directory
        for i in 0...depth {
            url = url.appendingPathComponent(comps[i], isDirectory: true)
        }
        guard isPathInsideVault(url) else { return }
        currentDirectory = url.standardizedFileURL
        reload()
    }

    @discardableResult
    func stash(urls: [URL], mode: VaultTransferMode) -> Int {
        ensureVault()
        var success = 0
        var failures: [String] = []
        for source in urls {
            do {
                let dest = uniqueDestination(for: source.lastPathComponent, in: currentDirectory)
                switch mode {
                case .copy:
                    try FileManager.default.copyItem(at: source, to: dest)
                case .move:
                    try FileManager.default.moveItem(at: source, to: dest)
                }
                var isDir: ObjCBool = false
                if FileManager.default.fileExists(atPath: dest.path, isDirectory: &isDir), !isDir.boolValue {
                    try FileManager.default.setAttributes(
                        [.posixPermissions: 0o600],
                        ofItemAtPath: dest.path
                    )
                }
                success += 1
            } catch {
                failures.append("\(source.lastPathComponent): \(error.localizedDescription)")
            }
        }
        reload()
        if failures.isEmpty {
            lastTransferSummary = "\(mode.title)ed \(success) item(s) into \(isAtRoot ? "vault" : currentDirectory.lastPathComponent)."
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
        NSWorkspace.shared.open(currentDirectory)
    }

    func openExternally(_ entry: VaultEntry) {
        NSWorkspace.shared.open(entry.url)
    }

    /// Double-click / Open: enter folders in-app; open files externally.
    func activate(_ entry: VaultEntry) {
        if entry.isDirectory {
            enterFolder(entry)
        } else {
            openExternally(entry)
        }
    }

    func ingestDrop(providers: [NSItemProvider], mode: VaultTransferMode) async {
        var urls: [URL] = []
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            if let url = await loadFileURL(from: provider) {
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                urls.append(url)
            }
        }
        guard !urls.isEmpty else { return }
        _ = stash(urls: urls, mode: mode)
    }

    private func isPathInsideVault(_ url: URL) -> Bool {
        let root = directory.standardizedFileURL.path
        let path = url.standardizedFileURL.path
        return path == root || path.hasPrefix(root + "/")
    }

    private func uniqueDestination(for fileName: String, in folder: URL) -> URL {
        var candidate = folder.appendingPathComponent(fileName)
        if !FileManager.default.fileExists(atPath: candidate.path) {
            return candidate
        }
        let base = (fileName as NSString).deletingPathExtension
        let ext = (fileName as NSString).pathExtension
        var index = 1
        repeat {
            let suffix = ext.isEmpty ? "\(base)-\(index)" : "\(base)-\(index).\(ext)"
            candidate = folder.appendingPathComponent(suffix)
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
