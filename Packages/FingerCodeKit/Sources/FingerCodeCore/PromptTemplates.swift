import Foundation

/// A prompt the project keeps ready: a Markdown file in `.fingercode/prompts`, so a team can share it.
public struct PromptTemplate: Sendable, Equatable, Identifiable {
    /// The file's name without `.md`.
    public var name: String
    /// The first line of the prompt, for the list.
    public var summary: String
    /// The whole prompt.
    public var text: String
    public var id: String { name }
}

public enum PromptTemplates {
    public static func folder(in project: URL) -> URL {
        project.appendingPathComponent(".fingercode", isDirectory: true)
            .appendingPathComponent("prompts", isDirectory: true)
    }

    /// The project's templates by name. Files over 64 KB and files that are not UTF-8 are skipped.
    public static func all(in project: URL) -> [PromptTemplate] {
        let files =
            (try? FileManager.default.contentsOfDirectory(at: folder(in: project), includingPropertiesForKeys: nil))
            ?? []
        return files.filter { $0.pathExtension == "md" }.compactMap { file -> PromptTemplate? in
            guard let data = try? Data(contentsOf: file), data.count <= 65_536,
                let text = String(data: data, encoding: .utf8)
            else { return nil }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            let first = trimmed.split(separator: "\n").first.map(String.init) ?? ""
            let summary = first.drop { $0 == "#" || $0 == " " }
            return PromptTemplate(
                name: file.deletingPathExtension().lastPathComponent, summary: String(summary.prefix(120)),
                text: trimmed)
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    public static func matching(_ query: String, in templates: [PromptTemplate], limit: Int = 4) -> [PromptTemplate] {
        let typed = query.lowercased()
        guard !typed.isEmpty else { return Array(templates.prefix(limit)) }
        return Array(templates.filter { $0.name.lowercased().contains(typed) }.prefix(limit))
    }
}
