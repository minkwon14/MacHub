import Foundation

enum AppVersion {
    /// CFBundleShortVersionString (e.g. 0.1.1)
    static var marketing: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    }

    /// CFBundleVersion (e.g. 2)
    static var build: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
    }

    static var summaryLine: String {
        "Version \(marketing) (\(build))"
    }
}
