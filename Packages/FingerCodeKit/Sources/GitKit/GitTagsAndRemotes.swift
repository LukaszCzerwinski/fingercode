import Foundation

public struct GitTag: Sendable, Equatable, Identifiable {
    public let name: String
    /// The commit the tag leads to; for an annotated tag that is the tagged commit, not the tag object.
    public let commit: String
    /// Annotated tags are objects of their own, with a message, a tagger and a date.
    public let isAnnotated: Bool
    /// When an annotated tag was made, or the commit date for a lightweight one.
    public let date: Date
    /// First line of the tag message, or of the commit message for a lightweight tag.
    public let subject: String

    public var id: String { name }
}

public struct GitRemote: Sendable, Equatable, Identifiable {
    public let name: String
    public let fetchURL: String
    /// Set only when pushes go somewhere other than `fetchURL`.
    public let pushURL: String?

    public var id: String { name }

    /// Parses `git remote --verbose`: one `name<TAB>url (fetch)` and one `(push)` line per remote.
    static func parse(_ text: String) -> [GitRemote] {
        var order: [String] = []
        var urls: [String: (fetch: String?, push: String?)] = [:]
        for line in text.split(separator: "\n") {
            guard let tab = line.firstIndex(of: "\t") else { continue }
            let name = String(line[..<tab])
            let rest = line[line.index(after: tab)...]
            if urls[name] == nil { order.append(name) }
            // Newer versions append the partial-clone filter in brackets, so look for the marker from the right.
            if let marker = rest.range(of: " (fetch)", options: .backwards) {
                urls[name, default: (nil, nil)].fetch = String(rest[..<marker.lowerBound])
            } else if let marker = rest.range(of: " (push)", options: .backwards) {
                urls[name, default: (nil, nil)].push = String(rest[..<marker.lowerBound])
            }
        }
        return order.compactMap { name in
            guard let entry = urls[name], let fetch = entry.fetch ?? entry.push else { return nil }
            return GitRemote(name: name, fetchURL: fetch, pushURL: entry.push == fetch ? nil : entry.push)
        }
    }
}

extension GitClient {
    /// All tags, sorted by name: `git for-each-ref refs/tags`.
    public func tags(at directory: URL) async throws -> [GitTag] {
        let fields = [
            "%(refname)", "%(objectname)", "%(*objectname)", "%(objecttype)", "%(creatordate:unix)",
            "%(contents:subject)",
        ]
        return try await refRecords(fields: fields, patterns: ["refs/tags"], at: directory).compactMap { values in
            guard values.count == fields.count else { return nil }
            return GitTag(
                name: String(values[0].dropFirst("refs/tags/".count)),
                commit: values[2].isEmpty ? values[1] : values[2], isAnnotated: values[3] == "tag",
                date: Date(timeIntervalSince1970: TimeInterval(values[4]) ?? 0), subject: values[5])
        }
    }

    /// Tags `revision` (HEAD when nil): `git tag <name>`, or an annotated `git tag --annotate --file=-` when a
    /// message is given.
    public func createTag(
        _ name: String, revision: String? = nil, message: String? = nil, at directory: URL
    ) async throws {
        var arguments = ["tag"]
        if message != nil { arguments += ["--annotate", "--file=-"] }
        arguments += ["--", name] + (revision.map { [$0] } ?? [])
        try await checked(arguments, in: directory, stdin: message.map { Data($0.utf8) })
    }

    /// Deletes a local tag: `git tag --delete <name>`.
    public func deleteTag(_ name: String, at directory: URL) async throws {
        try await checked(["tag", "--delete", "--", name], in: directory)
    }

    /// The configured remotes with their URLs, as git resolves them: `git remote --verbose`.
    public func remotes(at directory: URL) async throws -> [GitRemote] {
        GitRemote.parse(String(decoding: try await checked(["remote", "--verbose"], in: directory), as: UTF8.self))
    }

    /// Adds a remote: `git remote add <name> <url>`.
    public func addRemote(name: String, url: String, at directory: URL) async throws {
        try await checked(["remote", "add", name, url], in: directory)
    }

    /// Removes a remote together with its remote-tracking branches: `git remote remove <name>`.
    public func removeRemote(name: String, at directory: URL) async throws {
        try await checked(["remote", "remove", name], in: directory)
    }
}
