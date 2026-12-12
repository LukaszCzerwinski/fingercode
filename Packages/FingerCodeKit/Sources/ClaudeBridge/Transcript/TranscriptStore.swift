import Foundation

/// Finds the transcripts Claude Code keeps for a project folder.
public struct TranscriptStore: Sendable {
    public let claudeDirectory: URL

    public init(
        claudeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude")
    ) {
        self.claudeDirectory = claudeDirectory
    }

    /// Claude Code truncates folder names to this many characters and appends a hash of the full path.
    static let folderNameLimit = 200

    /// The folder Claude Code uses for a project: the path with every non-alphanumeric character as "-".
    ///
    /// For a path whose name would exceed 200 characters Claude Code appends a hash this reader cannot
    /// reproduce, so the folder is found by its 200-character prefix and the `cwd` its transcripts record.
    /// When there is no such folder the result is the prefix alone, which does not exist.
    public func folder(forProject project: URL) -> URL {
        let projects = claudeDirectory.appendingPathComponent("projects", isDirectory: true)
        // Claude Code encodes its working directory as the system reports it, with symlinks resolved
        // (`/private/tmp/x`, never `/tmp/x`). Foundation's own path standardising would strip `/private`.
        let path = Self.realPath(project.path) ?? project.path
        let name = Self.folderName(forPath: path)
        guard name.utf16.count > Self.folderNameLimit else {
            let folder = projects.appendingPathComponent(name, isDirectory: true)
            if Self.isDirectory(folder) { return folder }
            // The path as given, then composed and decomposed accents, which encode differently.
            let spellings = [
                project.path, path.precomposedStringWithCanonicalMapping, path.decomposedStringWithCanonicalMapping,
            ]
            let existing = spellings.lazy
                .map { projects.appendingPathComponent(Self.folderName(forPath: $0), isDirectory: true) }
                .first(where: Self.isDirectory)
            return existing ?? folder
        }
        let prefix = String(decoding: Array(name.utf16.prefix(Self.folderNameLimit)), as: UTF16.self)
        return truncatedFolder(prefix: prefix, path: path, in: projects)
            ?? projects.appendingPathComponent(prefix, isDirectory: true)
    }

    /// Sessions of a project, newest first. Subagent transcripts and set-aside copies are not sessions.
    public func sessions(forProject project: URL) -> [SessionSummary] {
        let files = Self.transcripts(in: folder(forProject: project))
        return ConcurrentWork.map(count: files.count) { TranscriptParser.summary(of: files[$0]) }
            .compactMap { $0 }
            .sorted { $0.modifiedAt > $1.modifiedAt }
    }

    /// The transcript of one session, wherever Claude Code keeps it: where it was last seen, else in the
    /// folder of the directory it was started in, else in any project's folder (a session started in a
    /// work tree or another folder of a workspace is kept under that folder's name).
    public func transcript(ofSession id: String, startedIn directory: URL? = nil, lastSeenAt path: String? = nil)
        -> URL?
    {
        // An id is a file name here: nothing that could lead out of the folder is looked for.
        guard !id.isEmpty, !id.contains("/"), !id.hasPrefix(".") else { return nil }
        let name = id + ".jsonl"
        let files = FileManager.default
        if let path, (path as NSString).lastPathComponent == name, files.fileExists(atPath: path) {
            return URL(fileURLWithPath: path)
        }
        if let directory {
            let file = folder(forProject: directory).appendingPathComponent(name)
            if files.fileExists(atPath: file.path) { return file }
        }
        let projects = claudeDirectory.appendingPathComponent("projects", isDirectory: true)
        let folders = (try? files.contentsOfDirectory(at: projects, includingPropertiesForKeys: nil)) ?? []
        return folders.lazy.map { $0.appendingPathComponent(name) }.first { files.fileExists(atPath: $0.path) }
    }

    /// Claude Code's name for the conversation in a transcript: the one the user gave it, else the
    /// title it wrote itself, else the first prompt. Nil when nothing in it can serve as a name.
    public func title(ofTranscript file: URL) -> String? {
        guard let title = TranscriptParser.summary(of: file)?.title, title != TranscriptSummaryReader.untitled
        else { return nil }
        return title
    }

    public func conversation(for summary: SessionSummary) throws -> Conversation {
        let data = try Data(contentsOf: summary.file, options: .mappedIfSafe)
        return TranscriptParser.conversation(from: data, sessionID: summary.id)
    }

    /// Where Claude Code keeps the transcript of a subagent started in a session.
    public static func subagentTranscript(ofSession transcript: URL, agentID: String) -> URL {
        transcript.deletingPathExtension().appendingPathComponent("subagents/agent-\(agentID).jsonl")
    }

    static func realPath(_ path: String) -> String? {
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    /// `re.sub('[^A-Za-z0-9]', '-', path)`, per UTF-16 code unit as Claude Code (JavaScript) does it.
    static func folderName(forPath path: String) -> String {
        let units = path.utf16.map { unit -> UInt8 in
            switch unit {
            case 0x30...0x39, 0x41...0x5A, 0x61...0x7A: UInt8(unit)
            default: UInt8(ascii: "-")
            }
        }
        return String(decoding: units, as: UTF8.self)
    }

    /// The session transcripts directly in `folder`.
    static func transcripts(in folder: URL) -> [URL] {
        let files = try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey])
        return (files ?? []).filter { file in
            let name = file.lastPathComponent
            return file.pathExtension == "jsonl" && !name.contains(".orphaned-") && !name.contains(".superseded-")
        }
    }

    private func truncatedFolder(prefix: String, path: String, in projects: URL) -> URL? {
        let folders = try? FileManager.default.contentsOfDirectory(at: projects, includingPropertiesForKeys: nil)
        return (folders ?? []).first { folder in
            folder.lastPathComponent.hasPrefix(prefix)
                && Self.transcripts(in: folder).contains { file in
                    TranscriptSummaryReader.workingDirectory(of: file).map {
                        URL(fileURLWithPath: $0).standardizedFileURL.path
                    }
                        == path
                }
        }
    }

    private static func isDirectory(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }
}
