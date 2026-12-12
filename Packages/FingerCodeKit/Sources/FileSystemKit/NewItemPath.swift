import Foundation

/// What was typed to create something in the explorer: a name, or a path such as `src/ui/Button.tsx`
/// whose missing folders are made too. A trailing slash asks for a folder, as it does in a shell.
public enum NewItemPath {
    /// A typed path checked against the disk, ready to create.
    public struct Plan: Equatable, Sendable {
        /// The file or folder that will exist once created.
        public let target: URL
        public let isDirectory: Bool
        /// The path as it will be created, relative to the folder it was typed in.
        public let relativePath: String
        /// Folders on the way to the target that do not exist yet, outermost first. The target is not one.
        public let missingFolders: [URL]
        /// A part of the path starts or ends with whitespace: allowed, but rarely meant.
        public let hasEdgeWhitespace: Bool
    }

    public enum Problem: Error, Equatable, Sendable {
        case empty
        case startsWithSlash
        case startsWithTilde
        /// A part of the path that cannot be a name, and why.
        case invalidName(String, Reason)
        case exists(String)
        /// A part of the path that should be a folder is a file.
        case notAFolder(String)

        public enum Reason: Equatable, Sendable { case dots, colon, control, tooLong, blank }

        public var message: String {
            switch self {
            case .empty: "Type a name, or a path such as src/new.ts."
            case .startsWithSlash: "Type a path inside this folder: it cannot start with a slash."
            case .startsWithTilde: "“~” is not your home folder here: type a path inside this folder."
            case .invalidName(let name, .dots): "“\(name)” cannot be used: new items stay inside this folder."
            case .invalidName(let name, .colon): "“\(name)” has a colon, which macOS does not allow in names."
            case .invalidName(let name, .control): "“\(name)” has a control character."
            case .invalidName(let name, .tooLong): "“\(name.prefix(40))…” is longer than 255 bytes."
            case .invalidName(_, .blank): "A part of the path is only spaces."
            case .exists(let path): "“\(path)” already exists here."
            case .notAFolder(let path): "“\(path)” is a file, so nothing can go inside it."
            }
        }
    }

    /// The longest name APFS and HFS+ accept, in UTF-8 bytes.
    static let maxNameBytes = 255

    /// Checks `input` typed in `folder`. `isDirectory` is what was asked for; a trailing slash makes a
    /// folder either way. Empty parts (`a//b`) are dropped, like the shell does.
    public static func plan(
        _ input: String, in folder: URL, isDirectory: Bool, fileManager: FileManager = .default
    ) -> Result<Plan, Problem> {
        let text = input.trimmingCharacters(in: CharacterSet(charactersIn: "\t\r\n"))
        if text.hasPrefix("/") { return .failure(.startsWithSlash) }
        let wantsFolder = isDirectory || text.hasSuffix("/")
        let parts = text.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard !parts.isEmpty else { return .failure(.empty) }
        if parts[0] == "~" { return .failure(.startsWithTilde) }
        for part in parts {
            if let reason = invalidReason(part) { return .failure(.invalidName(part, reason)) }
        }

        let base = URL(fileURLWithPath: folder.path, isDirectory: true)
        var current = base
        var missing: [URL] = []
        for (index, part) in parts.enumerated() {
            let isLast = index == parts.count - 1
            current = current.appendingPathComponent(part, isDirectory: isLast ? wantsFolder : true)
            // Once a folder is missing, nothing below it can exist.
            guard missing.isEmpty else {
                if !isLast { missing.append(current) }
                continue
            }
            var isFolder: ObjCBool = false
            let exists = fileManager.fileExists(atPath: current.path, isDirectory: &isFolder)
            let typed = parts[...index].joined(separator: "/")
            if isLast {
                if exists || isBrokenLink(current, fileManager) { return .failure(.exists(typed)) }
            } else if exists {
                if !isFolder.boolValue { return .failure(.notAFolder(typed)) }
            } else if isBrokenLink(current, fileManager) {
                return .failure(.notAFolder(typed))
            } else {
                missing.append(current)
            }
        }
        return .success(
            Plan(
                target: current, isDirectory: wantsFolder, relativePath: parts.joined(separator: "/"),
                missingFolders: missing,
                hasEdgeWhitespace: parts.contains { $0.first?.isWhitespace == true || $0.last?.isWhitespace == true }
            ))
    }

    /// Makes the missing folders, then the target. Never replaces anything that appeared meanwhile.
    public static func create(_ plan: Plan, fileManager: FileManager = .default) throws {
        let parent = plan.target.deletingLastPathComponent()
        try fileManager.createDirectory(at: parent, withIntermediateDirectories: true)
        if plan.isDirectory {
            try fileManager.createDirectory(at: plan.target, withIntermediateDirectories: false)
        } else {
            try Data().write(to: plan.target, options: .withoutOverwriting)
        }
    }

    static func invalidReason(_ name: String) -> Problem.Reason? {
        if name == "." || name == ".." { return .dots }
        if name.contains(":") { return .colon }
        if name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) { return .control }
        if name.utf8.count > maxNameBytes { return .tooLong }
        if name.allSatisfy(\.isWhitespace) { return .blank }
        return nil
    }

    /// A symbolic link whose destination is gone: `fileExists` says no, yet the name is taken.
    private static func isBrokenLink(_ url: URL, _ fileManager: FileManager) -> Bool {
        (try? fileManager.destinationOfSymbolicLink(atPath: url.path)) != nil
    }
}
