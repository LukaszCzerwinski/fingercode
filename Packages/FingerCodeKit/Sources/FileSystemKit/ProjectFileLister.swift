import Foundation

public enum ProjectFileLister {
    /// Directories never worth indexing when there is no git to consult.
    static let skippedDirectories: Set<String> = [".git", "node_modules", ".build", "DerivedData"]

    /// Walks `root` and returns relative file paths. Used for folders that are not git repositories;
    /// repositories are listed through git so `.gitignore` is honoured exactly.
    public static func walk(_ root: URL, limit: Int = 500_000) -> [String] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey]
        guard
            let enumerator = FileManager.default.enumerator(
                at: root, includingPropertiesForKeys: keys, options: [], errorHandler: { _, _ in true })
        else { return [] }
        let prefix = root.standardizedFileURL.path.count + 1
        var paths: [String] = []
        for case let url as URL in enumerator {
            let values = try? url.resourceValues(forKeys: Set(keys))
            if values?.isDirectory == true {
                if skippedDirectories.contains(url.lastPathComponent) { enumerator.skipDescendants() }
                continue
            }
            if url.lastPathComponent == ".DS_Store" { continue }
            paths.append(String(url.standardizedFileURL.path.dropFirst(prefix)))
            if paths.count >= limit || Task.isCancelled { break }
        }
        return paths
    }
}

public enum FileOperations {
    /// A sibling name that does not exist yet: "name copy.ext", "name copy 2.ext", …
    public static func duplicateURL(for url: URL) -> URL {
        let directory = url.deletingLastPathComponent()
        let base = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension
        for attempt in 1... {
            let suffix = attempt == 1 ? " copy" : " copy \(attempt)"
            var candidate = directory.appendingPathComponent(base + suffix)
            if !ext.isEmpty { candidate.appendPathExtension(ext) }
            if !FileManager.default.fileExists(atPath: candidate.path) { return candidate }
        }
        return url
    }

    /// Whether `name` can be used as a single path component.
    public static func isValidName(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.contains("/") && !name.contains(":")
    }
}
