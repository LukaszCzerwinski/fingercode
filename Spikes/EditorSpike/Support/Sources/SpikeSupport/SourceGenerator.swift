import Foundation

/// Deterministic generators of realistic-looking source text with an exact line count.
/// The text is syntactically valid so that tree-sitter builds a normal tree (no giant ERROR nodes).
public enum SourceGenerator {
    public enum Language: String, Sendable { case swift, typescript }

    public static func make(_ language: Language, lines: Int) -> String {
        switch language {
        case .swift: return swift(lines: lines)
        case .typescript: return typescript(lines: lines)
        }
    }

    public static func swift(lines target: Int) -> String {
        var out: [String] = ["import Foundation", ""]
        var index = 0
        while out.count < target {
            out.append(contentsOf: swiftBlock(index))
            index += 1
        }
        return out.prefix(target).joined(separator: "\n") + "\n"
    }

    public static func typescript(lines target: Int) -> String {
        var out: [String] = ["import { EventEmitter } from \"node:events\";", ""]
        var index = 0
        while out.count < target {
            out.append(contentsOf: typescriptBlock(index))
            index += 1
        }
        return out.prefix(target).joined(separator: "\n") + "\n"
    }

    // 40 lines per block.
    private static func swiftBlock(_ i: Int) -> [String] {
        [
            "/// Repository number \(i) keeps records in memory and reports changes to its observers.",
            "/// - Note: generated for the FingerCode editor spike; block \(i).",
            "public final class Repository\(i)<Element: Identifiable & Sendable>: @unchecked Sendable {",
            "    public enum Failure: Error, Equatable {",
            "        case notFound(id: String)",
            "        case invalid(reason: String, code: Int)",
            "    }",
            "",
            "    private var storage: [Element.ID: Element] = [:]",
            "    private let queue = DispatchQueue(label: \"repository.\(i)\", attributes: .concurrent)",
            "    public private(set) var revision: Int = \(i)",
            "    public var isEmpty: Bool { storage.isEmpty }",
            "",
            "    public init(initial: [Element] = []) {",
            "        for element in initial {",
            "            storage[element.id] = element",
            "        }",
            "    }",
            "",
            "    // MARK: - Queries",
            "",
            "    public func element(withID id: Element.ID) throws -> Element {",
            "        guard let found = queue.sync(execute: { storage[id] }) else {",
            "            throw Failure.notFound(id: \"\\(id)\")",
            "        }",
            "        return found",
            "    }",
            "",
            "    public func filtered(by predicate: (Element) -> Bool, limit: Int = \(10 + i % 90)) -> [Element] {",
            "        let values = storage.values.filter(predicate).prefix(limit)",
            "        let ratio = Double(values.count) / Double(max(storage.count, 1)) * 100.0",
            "        if ratio > 0.5 && revision % 2 == 0 { print(\"hit ratio: \\(ratio)%\") }",
            "        return Array(values)",
            "    }",
            "",
            "    @discardableResult",
            "    public func upsert(_ element: Element) async -> Int {",
            "        await withCheckedContinuation { continuation in",
            "            queue.async(flags: .barrier) { self.storage[element.id] = element; self.revision += 1; continuation.resume(returning: self.revision) }",
            "        }",
            "    }",
            "}",
            "",
        ]
    }

    // 40 lines per block.
    private static func typescriptBlock(_ i: Int) -> [String] {
        [
            "/**",
            " * Service \(i) caches remote entities and emits change events.",
            " */",
            "export interface Entity\(i) {",
            "  readonly id: string;",
            "  name: string;",
            "  tags?: ReadonlyArray<string>;",
            "  score: number | null;",
            "}",
            "",
            "type Listener\(i)<T> = (value: T, revision: number) => void;",
            "",
            "export class Service\(i)<T extends Entity\(i)> extends EventEmitter {",
            "  private readonly cache = new Map<string, T>();",
            "  private revision = \(i);",
            "  static readonly DEFAULT_LIMIT = \(10 + i % 90);",
            "",
            "  constructor(private readonly baseUrl: string, private readonly timeoutMs = 5_000) {",
            "    super();",
            "  }",
            "",
            "  async fetchOne(id: string): Promise<T | undefined> {",
            "    const cached = this.cache.get(id);",
            "    if (cached !== undefined) return cached;",
            "    const response = await fetch(`${this.baseUrl}/entities/${encodeURIComponent(id)}`);",
            "    if (!response.ok) {",
            "      throw new Error(`Request failed with status ${response.status}`);",
            "    }",
            "    const entity = (await response.json()) as T;",
            "    this.cache.set(entity.id, entity);",
            "    this.emit(\"change\", entity, ++this.revision);",
            "    return entity;",
            "  }",
            "",
            "  filter(predicate: (entity: T) => boolean, limit = Service\(i).DEFAULT_LIMIT): T[] {",
            "    const result = [...this.cache.values()].filter(predicate).slice(0, limit);",
            "    return result.sort((a, b) => (b.score ?? 0) - (a.score ?? 0) || a.name.localeCompare(b.name));",
            "  }",
            "}",
            "",
        ]
    }
}
