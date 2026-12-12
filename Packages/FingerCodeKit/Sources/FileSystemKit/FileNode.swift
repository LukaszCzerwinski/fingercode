import Foundation

public struct FileNode: Identifiable, Hashable, Sendable {
    public let url: URL
    public let isDirectory: Bool
    /// The path and the name as text. A tree asks for them for every row it shows, and a URL works each
    /// of them out again every time it is asked.
    public let path: String
    public let name: String

    public var id: URL { url }

    public init(url: URL, isDirectory: Bool) {
        self.url = url
        self.isDirectory = isDirectory
        path = url.path
        name = url.lastPathComponent
    }

    public static func == (lhs: FileNode, rhs: FileNode) -> Bool {
        lhs.isDirectory == rhs.isDirectory && lhs.path == rhs.path
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(path)
    }
}

public enum DirectoryLister {
    /// Names never shown in the tree. `.gitignore` handling arrives with the full explorer.
    static let alwaysHidden: Set<String> = [".git", ".DS_Store"]

    /// Lists one directory level: folders first, then files, each in Finder-like order.
    public static func children(of directory: URL) throws -> [FileNode] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey]
        let keySet = Set(keys)
        let urls = try FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: keys, options: [])
        var nodes: [FileNode] = []
        nodes.reserveCapacity(urls.count)
        for url in urls {
            let values = try? url.resourceValues(forKeys: keySet)
            let isFolder = (values?.isDirectory ?? false) && !(values?.isPackage ?? false)
            let node = FileNode(url: url, isDirectory: isFolder)
            if !alwaysHidden.contains(node.name) { nodes.append(node) }
        }
        return nodes.sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }
}
