import Foundation

/// The file that tells Claude Code an IDE is listening: `<claude dir>/ide/<port>.lock`.
///
/// The token in it is a shared secret for this user's processes; it is never logged.
public struct IDELockFile: Sendable, Equatable {
    public var port: UInt16
    public var processID: Int32
    public var workspaceFolders: [String]
    public var ideName: String
    public var authToken: String

    public init(port: UInt16, processID: Int32, workspaceFolders: [String], ideName: String, authToken: String) {
        self.port = port
        self.processID = processID
        self.workspaceFolders = workspaceFolders
        self.ideName = ideName
        self.authToken = authToken
    }

    public static func directory(claudeDirectory: URL) -> URL {
        claudeDirectory.appendingPathComponent("ide", isDirectory: true)
    }

    public static func makeToken() -> String { UUID().uuidString.lowercased() }

    var json: Data {
        let object: [String: Any] = [
            "pid": Int(processID), "workspaceFolders": workspaceFolders, "ideName": ideName, "transport": "ws",
            "runningInWindows": false, "authToken": authToken,
        ]
        return (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
    }

    /// Writes the file for this port: the folder is made private (0700), and the file (0600) is written
    /// beside its final place and renamed, so a reader never sees half of it.
    @discardableResult
    public func write(in directory: URL) throws -> URL {
        let manager = FileManager.default
        try manager.createDirectory(
            at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        let file = directory.appendingPathComponent("\(port).lock")
        let temporary = directory.appendingPathComponent(".\(port).\(UUID().uuidString).tmp")
        guard manager.createFile(atPath: temporary.path, contents: json, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        if rename(temporary.path, file.path) != 0 {
            try? manager.removeItem(at: temporary)
            throw CocoaError(.fileWriteUnknown)
        }
        return file
    }

    public static func remove(port: UInt16, in directory: URL) {
        try? FileManager.default.removeItem(at: directory.appendingPathComponent("\(port).lock"))
    }

    /// Removes lock files left behind by an instance of this IDE that is gone (a crash, a forced quit).
    /// Files of other IDEs are never touched.
    public static func removeStale(
        in directory: URL, ideNamePrefix: String, isAlive: (Int32) -> Bool = { kill($0, 0) == 0 }
    ) {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.pathExtension == "lock" {
            guard let data = try? Data(contentsOf: file),
                let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                let name = object["ideName"] as? String, name.hasPrefix(ideNamePrefix),
                let pid = object["pid"] as? Int, !isAlive(Int32(pid))
            else { continue }
            try? FileManager.default.removeItem(at: file)
        }
    }
}
