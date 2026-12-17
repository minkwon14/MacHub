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
            let accessed = source.startAccessingSecurityScopedResource()
            defer { if accessed { source.stopAccessingSecurityScopedResource() } }
            do {
                let dest = uniqueDestination(for: source.lastPathComponent, in: currentDirectory)
                switch mode {
                case .copy:
                    try copyRecursively(from: source, to: dest)
                case .move:
                    // Prefer move; if it fails (cross-volume), copy recursively then remove source.
                    do {
                        try FileManager.default.moveItem(at: source, to: dest)
                    } catch {
                        try copyRecursively(from: source, to: dest)
                        try FileManager.default.removeItem(at: source)
                    }
                }
                tightenPermissions(at: dest)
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
        ensureVault()
        var success = 0
        var failures: [String] = []

        for provider in providers {
            do {
                if let staged = await materializeDrop(provider) {
                    defer { try? FileManager.default.removeItem(at: staged.cleanupRoot) }
                    let dest = uniqueDestination(for: staged.fileName, in: currentDirectory)
                    switch mode {
                    case .copy:
                        try copyRecursively(from: staged.url, to: dest)
                    case .move:
                        // Dropped items are usually still owned by the source app; copy then
                        // attempt to remove the original path when we have a real file URL.
                        try copyRecursively(from: staged.url, to: dest)
                        if let original = staged.originalURL {
                            let accessed = original.startAccessingSecurityScopedResource()
                            defer { if accessed { original.stopAccessingSecurityScopedResource() } }
                            try? FileManager.default.trashItem(at: original, resultingItemURL: nil)
                        }
                    }
                    tightenPermissions(at: dest)
                    success += 1
                } else if let url = await loadFileURL(from: provider) {
                    let count = stash(urls: [url], mode: mode)
                    success += count
                    continue
                }
            } catch {
                failures.append(error.localizedDescription)
            }
        }

        reload()
        if success > 0 || !failures.isEmpty {
            if failures.isEmpty {
                lastTransferSummary = "\(mode.title)ed \(success) item(s) into \(isAtRoot ? "vault" : currentDirectory.lastPathComponent)."
                lastError = nil
            } else {
                lastTransferSummary = "Stashed \(success); \(failures.count) failed."
                lastError = failures.joined(separator: "\n")
            }
        }
    }

    private struct StagedDrop {
        var url: URL
        var fileName: String
        var cleanupRoot: URL
        var originalURL: URL?
    }

    /// Materialize a dropped file/folder (including contents) into a temp directory.
    private func materializeDrop(_ provider: NSItemProvider) async -> StagedDrop? {
        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            if let staged = await materializeViaFileRepresentation(provider) {
                return staged
            }
            if let url = await loadFileURL(from: provider) {
                return await stageByCopying(original: url)
            }
        }
        return nil
    }

    private func materializeViaFileRepresentation(_ provider: NSItemProvider) async -> StagedDrop? {
        await withCheckedContinuation { continuation in
            provider.loadFileRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { url, _ in
                guard let url else {
                    continuation.resume(returning: nil)
                    return
                }
                // Must copy before this callback returns — the temp URL is invalidated after.
                do {
                    let tempRoot = FileManager.default.temporaryDirectory
                        .appendingPathComponent("MacHubDrop-\(UUID().uuidString)", isDirectory: true)
                    try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
                    let dest = tempRoot.appendingPathComponent(url.lastPathComponent)
                    try Self.copyRecursivelyStatic(from: url, to: dest)
                    continuation.resume(returning: StagedDrop(
                        url: dest,
                        fileName: url.lastPathComponent,
                        cleanupRoot: tempRoot,
                        originalURL: nil
                    ))
                } catch {
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    private func stageByCopying(original: URL) async -> StagedDrop? {
        let accessed = original.startAccessingSecurityScopedResource()
        defer { if accessed { original.stopAccessingSecurityScopedResource() } }
        do {
            let tempRoot = FileManager.default.temporaryDirectory
                .appendingPathComponent("MacHubDrop-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
            let dest = tempRoot.appendingPathComponent(original.lastPathComponent)
            try copyRecursively(from: original, to: dest)
            return StagedDrop(
                url: dest,
                fileName: original.lastPathComponent,
                cleanupRoot: tempRoot,
                originalURL: original
            )
        } catch {
            return nil
        }
    }

    private func copyRecursively(from source: URL, to destination: URL) throws {
        try Self.copyRecursivelyStatic(from: source, to: destination)
    }

    /// Recursive copy so folder drops keep all nested files (not just an empty shell).
    nonisolated private static func copyRecursivelyStatic(from source: URL, to destination: URL) throws {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: source.path, isDirectory: &isDir) else {
            throw NSError(
                domain: "MacHub.Vault",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Source missing: \(source.lastPathComponent)"]
            )
        }

        if isDir.boolValue {
            try fm.createDirectory(at: destination, withIntermediateDirectories: true)
            // Copy packages (e.g. .app) as wholes; recurse into normal directories.
            let allChildren = try fm.contentsOfDirectory(
                at: source,
                includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey],
                options: []
            )
            for child in allChildren {
                if child.lastPathComponent == ".DS_Store" { continue }
                let childDest = destination.appendingPathComponent(child.lastPathComponent)
                var childIsDir: ObjCBool = false
                let values = try? child.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
                let isPackage = values?.isPackage ?? false
                fm.fileExists(atPath: child.path, isDirectory: &childIsDir)
                if childIsDir.boolValue && !isPackage {
                    try copyRecursivelyStatic(from: child, to: childDest)
                } else {
                    try fm.copyItem(at: child, to: childDest)
                }
            }
        } else {
            try fm.copyItem(at: source, to: destination)
        }
    }

    private func tightenPermissions(at url: URL) {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { return }
        if isDir.boolValue {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
            if let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.isDirectoryKey]) {
                for case let fileURL as URL in enumerator {
                    var childDir: ObjCBool = false
                    FileManager.default.fileExists(atPath: fileURL.path, isDirectory: &childDir)
                    let mode: Int = childDir.boolValue ? 0o700 : 0o600
                    try? FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: fileURL.path)
                }
            }
        } else {
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        }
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
