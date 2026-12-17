import Foundation

enum AppPaths {
    static var applicationSupportRoot: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("MacHub", isDirectory: true)
    }

    static var clipboardDirectory: URL {
        applicationSupportRoot.appendingPathComponent("Clipboard", isDirectory: true)
    }

    static var clipboardIndexURL: URL {
        clipboardDirectory.appendingPathComponent("index.json")
    }

    static var vaultDirectory: URL {
        applicationSupportRoot.appendingPathComponent("Vault", isDirectory: true)
    }

    static var settingsURL: URL {
        applicationSupportRoot.appendingPathComponent("settings.json")
    }

    static func ensureSecureDirectory(_ url: URL) throws {
        let fm = FileManager.default
        if !fm.fileExists(atPath: url.path) {
            try fm.createDirectory(at: url, withIntermediateDirectories: true, attributes: [
                .posixPermissions: 0o700
            ])
        } else {
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        }
    }

    /// Marks the vault so Spotlight / Finder search skip it in normal use.
    static func ensureVaultSearchExclusion(at vaultURL: URL) throws {
        let marker = vaultURL.appendingPathComponent(".metadata_never_index")
        if !FileManager.default.fileExists(atPath: marker.path) {
            try Data().write(to: marker, options: .atomic)
        }
        // Also set the directory's exclusion attribute when available.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var mutable = vaultURL
        try? mutable.setResourceValues(values)
    }
}
