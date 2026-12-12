import Foundation

public struct RecentProject: Codable, Hashable, Identifiable, Sendable {
    public var url: URL
    public var lastOpened: Date

    public var id: URL { url }
    public var name: String { url.lastPathComponent }

    public init(url: URL, lastOpened: Date) {
        self.url = Self.normalize(url)
        self.lastOpened = lastOpened
    }

    /// Projects are folders; a trailing slash or `..` must not make the same folder look different.
    static func normalize(_ url: URL) -> URL {
        URL(fileURLWithPath: url.standardizedFileURL.path, isDirectory: true)
    }
}

/// Ordered most-recent-first list of opened projects, persisted as JSON.
public struct RecentProjects: Sendable {
    public private(set) var items: [RecentProject]
    public let limit: Int

    public init(items: [RecentProject] = [], limit: Int = 30) {
        self.items = items
        self.limit = limit
    }

    public mutating func noteOpened(_ url: URL, at date: Date = .now) {
        let entry = RecentProject(url: url, lastOpened: date)
        items.removeAll { $0.url == entry.url }
        items.insert(entry, at: 0)
        if items.count > limit { items.removeLast(items.count - limit) }
    }

    public mutating func remove(_ url: URL) {
        let target = RecentProject.normalize(url)
        items.removeAll { $0.url == target }
    }

    public static func load(from file: URL) -> RecentProjects {
        guard let data = try? Data(contentsOf: file),
            let items = try? JSONDecoder().decode([RecentProject].self, from: data)
        else { return RecentProjects() }
        return RecentProjects(items: items)
    }

    public func save(to file: URL) throws {
        try JSONEncoder().encode(items).write(to: file, options: .atomic)
    }
}
