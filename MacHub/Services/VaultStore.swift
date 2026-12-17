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

    func isInsideVault(_ url: URL) -> Bool {
        isPathInsideVault(url)
    }

    /// Stash into the current folder (Finder / menu-bar drops).
    @discardableResult
    func stash(urls: [URL], mode: VaultTransferMode) -> Int {
        transfer(urls: urls, into: currentDirectory, mode: mode)
    }

    /// Stash into a specific folder (e.g. drop onto a folder row).
    @discardableResult
    func stash(urls: [URL], into destinationFolder: URL, mode: VaultTransferMode) -> Int {
        guard isPathInsideVault(destinationFolder) else { return 0 }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: destinationFolder.path, isDirectory: &isDir),
              isDir.boolValue else {
            return 0
        }
        return transfer(urls: urls, into: destinationFolder, mode: mode)
    }

    /// Move/copy items already in the vault (Finder-like internal drag).
    @discardableResult
    func relocate(urls: [URL], into destinationFolder: URL, copy: Bool) -> Int {
        let mode: VaultTransferMode = copy ? .copy : .move
        return stash(urls: urls, into: destinationFolder, mode: mode)
    }

    @discardableResult
    private func transfer(urls: [URL], into destinationFolder: URL, mode: VaultTransferMode) -> Int {
        ensureVault()
        var success = 0
        var failures: [String] = []

        for source in urls {
            let standardized = source.standardizedFileURL
            // Skip no-op drops (onto self or already in target).
            if standardized.deletingLastPathComponent().standardizedFileURL
                == destinationFolder.standardizedFileURL {
                continue
            }
            // Don't move a folder into itself / a descendant.
            if isPathInsideVault(standardized),
               destinationFolder.path.hasPrefix(standardized.path + "/") {
                failures.append("\(standardized.lastPathComponent): can’t move a folder into itself")
                continue
            }

            let accessed = standardized.startAccessingSecurityScopedResource()
            defer { if accessed { standardized.stopAccessingSecurityScopedResource() } }

            guard FileManager.default.fileExists(atPath: standardized.path) else {
                failures.append("\(standardized.lastPathComponent): source missing")
                continue
            }

            do {
                let dest = uniqueDestination(for: standardized.lastPathComponent, in: destinationFolder)
                let internalItem = isPathInsideVault(standardized)

                switch mode {
                case .copy:
                    try copyRecursively(from: standardized, to: dest)
                case .move:
                    if internalItem {
                        try FileManager.default.moveItem(at: standardized, to: dest)
                    } else {
                        do {
                            try FileManager.default.moveItem(at: standardized, to: dest)
                        } catch {
                            try copyRecursively(from: standardized, to: dest)
                            try FileManager.default.removeItem(at: standardized)
                        }
                    }
                }
                tightenPermissions(at: dest)
                success += 1
            } catch {
                failures.append("\(standardized.lastPathComponent): \(error.localizedDescription)")
            }
        }

        reload()
        let destName = destinationFolder.standardizedFileURL == directory.standardizedFileURL
            ? "vault"
            : destinationFolder.lastPathComponent
        if failures.isEmpty {
            lastTransferSummary = "\(mode.title)ed \(success) item(s) into \(destName)."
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

    func activate(_ entry: VaultEntry) {
        if entry.isDirectory {
            enterFolder(entry)
        } else {
            openExternally(entry)
        }
    }

    /// Resolve real file URLs from drop providers and ingest them.
    /// - Important: Do **not** use `loadFileRepresentation(UTType.fileURL)` — that creates a bogus temp file named `fileURL`.
    /// - In-vault drags: **move** by default; **copy** when `optionDown` (Finder-like).
    /// - Finder (external) drags: use `externalMode` (settings default / Option flip from UI).
    func ingestDrop(
        providers: [NSItemProvider],
        into destinationFolder: URL? = nil,
        externalMode: VaultTransferMode,
        optionDown: Bool
    ) async {
        let target = destinationFolder ?? currentDirectory
        var urls: [URL] = []
        for provider in providers {
            if let url = await resolveFileURL(from: provider) {
                urls.append(url)
            }
        }
        guard !urls.isEmpty else {
            lastError = "Drop did not contain readable file URLs."
            return
        }

        let allInternal = urls.allSatisfy { isPathInsideVault($0) }
        let effectiveMode: VaultTransferMode
        if allInternal {
            effectiveMode = optionDown ? .copy : .move
        } else {
            effectiveMode = externalMode
        }

        _ = stash(urls: urls, into: target, mode: effectiveMode)
    }

    /// Resolve a Finder / SwiftUI drop to a real on-disk URL (never a fake "fileURL" temp).
    private func resolveFileURL(from provider: NSItemProvider) async -> URL? {
        // 1) Preferred: load as URL object.
        if provider.canLoadObject(ofClass: URL.self) {
            if let url = await loadURLObject(from: provider), FileManager.default.fileExists(atPath: url.path) {
                return url.standardizedFileURL
            }
        }

        // 2) public.file-url item payload (Data / URL / String).
        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            if let url = await loadFileURLItem(from: provider), FileManager.default.fileExists(atPath: url.path) {
                return url.standardizedFileURL
            }
        }

        // 3) Broader public.url
        if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
            if let url = await loadURLType(from: provider, typeIdentifier: UTType.url.identifier),
               url.isFileURL,
               FileManager.default.fileExists(atPath: url.path) {
                return url.standardizedFileURL
            }
        }

        return nil
    }

    private func loadURLObject(from provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            _ = provider.loadObject(ofClass: URL.self) { object, _ in
                continuation.resume(returning: object)
            }
        }
    }

    private func loadFileURLItem(from provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                continuation.resume(returning: Self.decodeFileURL(item))
            }
        }
    }

    private func loadURLType(from provider: NSItemProvider, typeIdentifier: String) async -> URL? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: typeIdentifier, options: nil) { item, _ in
                continuation.resume(returning: Self.decodeFileURL(item))
            }
        }
    }

    nonisolated private static func decodeFileURL(_ item: Any?) -> URL? {
        if let url = item as? URL {
            return url
        }
        if let data = item as? Data {
            // Finder typically vends file URLs as UTF-8 path bytes or bookmark/URL data.
            if let url = URL(dataRepresentation: data, relativeTo: nil, isAbsolute: true) {
                return url
            }
            if let string = String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
               let url = URL(string: string) {
                return url
            }
            // Sometimes it's a file-system path without file://
            if let path = String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
               path.hasPrefix("/") {
                return URL(fileURLWithPath: path)
            }
        }
        if let string = item as? String {
            let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
            if let url = URL(string: trimmed), url.isFileURL {
                return url
            }
            if trimmed.hasPrefix("/") {
                return URL(fileURLWithPath: trimmed)
            }
        }
        if let nsString = item as? NSString {
            let trimmed = nsString as String
            if let url = URL(string: trimmed), url.isFileURL {
                return url
            }
            if trimmed.hasPrefix("/") {
                return URL(fileURLWithPath: trimmed)
            }
        }
        return nil
    }

    private func copyRecursively(from source: URL, to destination: URL) throws {
        try Self.copyRecursivelyStatic(from: source, to: destination)
    }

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
}
