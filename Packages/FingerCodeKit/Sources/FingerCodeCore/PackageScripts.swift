import Foundation

/// The scripts of a project's `package.json`, and the command that runs one with the package manager
/// the project uses.
public struct PackageScripts: Sendable, Equatable {
    public struct Script: Sendable, Equatable, Identifiable {
        public var name: String
        /// What the script does, as written in `package.json`.
        public var command: String
        public var id: String { name }
    }

    public enum Manager: String, Sendable, CaseIterable {
        case pnpm, yarn, bun, npm

        /// The lock files that say a project uses this manager.
        var lockFiles: [String] {
            switch self {
            case .pnpm: ["pnpm-lock.yaml"]
            case .yarn: ["yarn.lock"]
            case .bun: ["bun.lockb", "bun.lock"]
            case .npm: ["package-lock.json"]
            }
        }
    }

    public var manager: Manager
    /// In the order they are written in the file.
    public var scripts: [Script]
    /// The folder of the `package.json`: where its scripts run.
    public var folder: URL

    public init(manager: Manager, scripts: [Script], folder: URL) {
        self.manager = manager
        self.scripts = scripts
        self.folder = folder
    }

    /// What tells one script from every other: two packages may both have a `dev`.
    public func key(for script: Script) -> String { folder.standardizedFileURL.path + "\n" + script.name }

    /// Reads `package.json` in `folder`; nil when there is none or it has no scripts. The package manager
    /// is the one whose lock file lies in the folder or, for a package inside a larger repository, in a
    /// folder above it up to `top`.
    public static func load(from folder: URL, upTo top: URL? = nil) -> PackageScripts? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("package.json")),
            let scripts = parse(data), !scripts.isEmpty
        else { return nil }
        return PackageScripts(manager: manager(for: folder, upTo: top), scripts: scripts, folder: folder)
    }

    /// The scripts of unsaved text of a `package.json` lying in `folder`.
    public static func read(_ text: String, in folder: URL, upTo top: URL? = nil) -> PackageScripts? {
        guard let scripts = parse(Data(text.utf8)), !scripts.isEmpty else { return nil }
        return PackageScripts(manager: manager(for: folder, upTo: top), scripts: scripts, folder: folder)
    }

    static func manager(for folder: URL, upTo top: URL?) -> Manager {
        var current = folder.standardizedFileURL
        let stop = (top ?? folder).standardizedFileURL.path
        while true {
            let found = Manager.allCases.first { manager in
                manager.lockFiles.contains {
                    FileManager.default.fileExists(atPath: current.appendingPathComponent($0).path)
                }
            }
            if let found { return found }
            guard current.path != stop, current.path.hasPrefix(stop), current.path != "/" else { return .npm }
            current.deleteLastPathComponent()
        }
    }

    /// Folders that are never looked into for packages: dependencies and build output.
    static let skippedFolders: Set<String> = [
        "node_modules", "dist", "build", "out", "target", "vendor", "coverage", "Pods", "DerivedData",
    ]

    /// The packages of a project folder: its own `package.json` first, then those in folders below it
    /// (the packages of a monorepo), by path. Hidden folders, dependencies and build output are skipped;
    /// the search stops at `depth` levels and `limit` packages so a huge tree costs little.
    public static func packages(in root: URL, depth: Int = 3, limit: Int = 40) -> [PackageScripts] {
        var found: [PackageScripts] = []
        var level = [root.standardizedFileURL]
        for _ in 0...depth {
            var next: [URL] = []
            for folder in level {
                if let scripts = load(from: folder, upTo: root) { found.append(scripts) }
                if found.count >= limit { return found }
                let children =
                    (try? FileManager.default.contentsOfDirectory(
                        at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
                next += children.filter { child in
                    !skippedFolders.contains(child.lastPathComponent)
                        && (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
                }.sorted { $0.path < $1.path }
            }
            level = next
            if level.isEmpty { break }
        }
        return found
    }

    /// The package's place as people name it: the project folder's name, then the path below it.
    public func title(under root: URL) -> String {
        let base = root.standardizedFileURL.path
        let own = folder.standardizedFileURL.path
        guard own != base, own.hasPrefix(base + "/") else { return folder.lastPathComponent }
        return root.lastPathComponent + "/" + own.dropFirst(base.count + 1)
    }

    /// The scripts of a `package.json`, in file order. Scripts whose value is not text are skipped.
    static func parse(_ data: Data) -> [Script]? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let scripts = object["scripts"] as? [String: Any]
        else { return nil }
        // JSON objects come back unordered; the order people wrote is found in the text.
        let text = String(decoding: data, as: UTF8.self)
        let section = text.range(of: "\"scripts\"").map { text[$0.upperBound...] } ?? text[...]
        func position(of name: String) -> Int {
            let key = String(decoding: (try? JSONEncoder().encode(name)) ?? Data(), as: UTF8.self)
            return section.range(of: key).map { section.distance(from: section.startIndex, to: $0.lowerBound) }
                ?? Int.max
        }
        return scripts.compactMap { name, value in (value as? String).map { Script(name: name, command: $0) } }
            .sorted { (position(of: $0.name), $0.name) < (position(of: $1.name), $1.name) }
    }

    /// The shell command that runs a script, with its name quoted for the shell.
    public func command(for script: Script) -> String {
        let quoted = "'" + script.name.replacingOccurrences(of: "'", with: "'\\''") + "'"
        return "\(manager.rawValue) run \(quoted)"
    }
}
