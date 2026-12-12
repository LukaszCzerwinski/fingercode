import Foundation

/// Single source of truth for product naming. Change a name here and nowhere else.
public enum AppInfo {
    public static let name = "FingerCode"
    public static let brand = "onefinger.dev"
    public static let bundleIdentifier = "dev.onefinger.fingercode"

    public static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
    }

    /// `~/Library/Application Support/FingerCode`, created on first access.
    public static var supportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let url = base.appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
