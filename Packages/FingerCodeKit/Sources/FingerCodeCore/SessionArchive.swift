import CryptoKit
import Foundation

/// The sessions of one project that were put away in the history. Kept by FingerCode only: the
/// transcripts themselves are Claude Code's and are never moved or changed.
public struct SessionArchive {
    public private(set) var ids: Set<String>
    private let key: String
    private let defaults: UserDefaults

    public init(project: URL, defaults: UserDefaults = .standard) {
        let digest = SHA256.hash(data: Data(project.standardizedFileURL.path.utf8))
        key = "archivedSessions." + digest.prefix(12).map { String(format: "%02x", $0) }.joined()
        self.defaults = defaults
        ids = Set(defaults.stringArray(forKey: key) ?? [])
    }

    public func contains(_ sessionID: String) -> Bool { ids.contains(sessionID) }

    public mutating func set(_ sessionID: String, archived: Bool) {
        if archived { ids.insert(sessionID) } else { ids.remove(sessionID) }
        if ids.isEmpty { defaults.removeObject(forKey: key) } else { defaults.set(ids.sorted(), forKey: key) }
    }
}
