import Foundation
import SwiftTreeSitter

/// The trees of code in other languages inside a host document: CSS and JavaScript in HTML, HTML in PHP.
/// Rebuilt on load, updated once per edit (never on scroll). The host tree is searched for regions only near
/// the change; regions elsewhere are checked where they are and keep their trees. A tree the edit touched is
/// re-parsed incrementally from its edited old tree.
@MainActor
final class EmbeddedSyntax {
    private(set) var layers: [SyntaxLayer] = []
    private var parsers: [String: Parser] = [:]
    /// State of one `rebuild` or `update`: the text snapshot, the offsets typed or deleted, and the offsets
    /// whose embedded colours may have changed.
    private var text: NSString = ""
    private var edited = IndexSet()
    private var changed = IndexSet()

    private struct Region {
        let languageID: String
        var ranges: [TSRange]
        var span: Range<Int> { Self.span(of: ranges) }

        /// UTF-16 offsets from the start of the first range to the end of the last.
        static func span(of ranges: [TSRange]) -> Range<Int> {
            guard let first = ranges.first, let last = ranges.last else { return 0..<0 }
            return Int(first.bytes.lowerBound) / 2..<Int(last.bytes.upperBound) / 2
        }
    }

    /// Parses every embedded region of a freshly parsed host tree. `text` must be what the host was parsed from.
    func rebuild(host: MutableTree, grammar: Grammar, text: NSString) {
        self.text = text
        edited = IndexSet()
        layers = children(of: host, grammar: grammar, clip: nil, old: [], affected: nil)
        finish()
    }

    /// Applies one text edit to every embedded tree, before the host is re-parsed.
    func edit(_ inputEdit: InputEdit) {
        func apply(_ layers: [SyntaxLayer]) {
            for layer in layers {
                layer.tree.edit(inputEdit)
                apply(layer.children)
            }
        }
        apply(layers)
    }

    /// Brings the embedded trees up to date with a re-parsed host. `affected` holds the UTF-16 offsets where
    /// the host's structure or text changed, `edited` those where text was typed or deleted. Returns the
    /// offsets whose embedded colours may have changed.
    func update(host: MutableTree, grammar: Grammar, text: NSString, affected: IndexSet, edited: IndexSet) -> IndexSet {
        self.text = text
        self.edited = edited
        changed = IndexSet()
        layers = children(of: host, grammar: grammar, clip: nil, old: layers, affected: affected)
        defer { finish() }
        return changed
    }

    /// Drops the state of one update, so the text snapshot is not kept alive between edits.
    private func finish() {
        text = ""
        edited = IndexSet()
        changed = IndexSet()
    }

    /// The deepest tree whose code covers the character at `offset`.
    func tree(containing offset: Int) -> MutableTree? {
        func search(_ layers: [SyntaxLayer]) -> MutableTree? {
            for layer in layers where layer.ranges.contains(where: { $0.contains(utf16: offset) }) {
                return search(layer.children) ?? layer.tree
            }
            return nil
        }
        return search(layers)
    }

    // MARK: Updating

    /// The layers for the code `grammar`'s injections mark in `tree`, reusing `old` where possible.
    /// `affected` nil means everything is new.
    private func children(
        of tree: MutableTree, grammar: Grammar, clip: [TSRange]?, old: [SyntaxLayer], affected: IndexSet?
    ) -> [SyntaxLayer] {
        guard let injections = grammar.injections, let root = tree.rootNode else {
            for layer in old { changed.insert(integersIn: layer.span) }
            return []
        }
        var found: [Region]
        if let affected {
            var (kept, stale) = partition(old, combined: injections.combined, affected: affected)
            // Changed ranges miss some changes next to an edit, such as a region's edge moving by a token or
            // its parent node changing around it. The kept regions on either side of each change are checked
            // against the tree; checking every one would cost a lookup per region per keystroke.
            for index in Self.neighbours(of: affected, in: kept).sorted(by: >)
            where !stillThere(kept[index], in: tree, root: root, injections: injections, clip: clip) {
                stale.insert(integersIn: kept[index].span)
                kept.remove(at: index)
            }
            found = search(tree, root: root, injections: injections, clip: clip, around: affected.union(stale))
            // One overlapping a region just found has grown or moved, and the new one wins.
            var foundOffsets = IndexSet()
            for range in found.flatMap(\.ranges) { foundOffsets.insert(integersIn: range.utf16Range) }
            found += kept.filter { !$0.ranges.contains { foundOffsets.intersects(integersIn: $0.utf16Range) } }
        } else {
            found = search(tree, root: root, injections: injections, clip: clip, around: nil)
        }
        return match(Self.merge(found, combined: injections.combined), to: old)
    }

    /// Layers for `regions`: an old layer where one is still right, otherwise a new parse.
    private func match(_ regions: [Region], to old: [SyntaxLayer]) -> [SyntaxLayer] {
        // Read once: each read copies the ranges out of the tree.
        let oldRanges = old.map(\.ranges)
        var byStart: [UInt32: Int] = [:]
        for (index, ranges) in oldRanges.enumerated() {
            if let first = ranges.first { byStart[first.bytes.lowerBound] = index }
        }
        var unused = Set(old.indices)
        var result: [SyntaxLayer] = []
        for region in regions {
            if !edited.touches(region.span), let start = region.ranges.first?.bytes.lowerBound,
                let index = byStart[start], unused.contains(index), old[index].languageID == region.languageID,
                Self.sameBytes(oldRanges[index], region.ranges)
            {
                // Same place, no edit inside: neither this tree nor anything embedded in it changed.
                unused.remove(index)
                result.append(old[index])
                continue
            }
            let previous = unused.sorted().first {
                old[$0].languageID == region.languageID && Region.span(of: oldRanges[$0]).touches(region.span)
            }
            if let previous { unused.remove(previous) }
            if let layer = parse(region, previous: previous.map { old[$0] }) { result.append(layer) }
        }
        for index in unused { changed.insert(integersIn: Region.span(of: oldRanges[index])) }
        return result
    }

    /// Parses one region, then its own embedded regions. The parse is incremental when the region replaces
    /// `previous` with the same ranges (moved along by the edits). When the ranges themselves changed, as when
    /// a `<?php` tag cuts a piece out of the HTML, it starts afresh: an incremental parse over changed included
    /// ranges was seen to keep a stale token and differ from a fresh parse.
    private func parse(_ region: Region, previous: SyntaxLayer?) -> SyntaxLayer? {
        guard let grammar = Grammar.load(for: region.languageID), let parser = parser(for: region.languageID)
        else { return nil }
        parser.includedRanges = region.ranges
        let sameRanges = previous.map { Self.sameBytes($0.ranges, region.ranges) } ?? false
        let old = sameRanges ? previous?.tree : nil
        guard let tree = parser.parse(tree: old, readBlock: Parser.readBlock(of: text)) else { return nil }
        let layer = SyntaxLayer(languageID: region.languageID, grammar: grammar, tree: tree)
        var affected: IndexSet?
        if let previous {
            var local = edited
            for range in tree.changedRanges(from: previous.tree) { local.insert(integersIn: range.utf16Range) }
            if !sameRanges { local.formUnion(Self.differences(previous.ranges, region.ranges)) }
            changed.formUnion(local)
            affected = local
        } else {
            changed.insert(integersIn: region.span)
        }
        layer.children = children(
            of: tree, grammar: grammar, clip: region.ranges, old: previous?.children ?? [], affected: affected)
        return layer
    }

    /// The regions the injection query finds in the whole tree, or only around the offsets `around`.
    private func search(
        _ tree: MutableTree, root: Node, injections: Grammar.Injections, clip: [TSRange]?, around: IndexSet?
    ) -> [Region] {
        // One character wider on each side: the cursor skips nodes that end where its range starts, and a
        // region that merely touches a change may have changed with it.
        let searched =
            around?.rangeView.map { UInt32(max($0.lowerBound - 1, 0) * 2)..<UInt32(($0.upperBound + 1) * 2) }
            ?? [root.byteRange]
        var regions: [Region] = []
        var seen = Set<UInt32>()
        for byteRange in searched {
            for region in captures(in: tree, under: root, bytes: byteRange, injections: injections, clip: clip) {
                if let first = region.ranges.first, seen.insert(first.bytes.lowerBound).inserted {
                    regions.append(region)
                }
            }
        }
        return regions
    }

    /// The regions the injection query captures in the subtree of `node`, among nodes touching `bytes`.
    private func captures(
        in tree: MutableTree, under node: Node, bytes: Range<UInt32>, injections: Grammar.Injections,
        clip: [TSRange]?
    ) -> [Region] {
        let context = SwiftTreeSitter.Predicate.Context(textProvider: { [text] range, _ in
            NSMaxRange(range) <= text.length ? text.substring(with: range) : nil
        })
        let cursor = injections.query.execute(node: node, in: tree)
        cursor.setByteRange(range: bytes)
        var regions: [Region] = []
        for match in cursor.resolve(with: context) {
            // Captures starting with `_` only help a pattern match, such as a tag's name.
            for capture in match.captures {
                guard let languageID = capture.name, !languageID.hasPrefix("_") else { continue }
                let ranges = Self.clip(capture.node.tsRange, to: clip)
                if !ranges.isEmpty { regions.append(Region(languageID: languageID, ranges: ranges)) }
            }
        }
        return regions
    }

    /// Whether the tree still captures `region` with exactly its ranges. Looks only at the node where the
    /// region starts and its parent, which is as far as any injection pattern here reaches.
    private func stillThere(
        _ region: Region, in tree: MutableTree, root: Node, injections: Grammar.Injections, clip: [TSRange]?
    ) -> Bool {
        guard let start = region.ranges.first?.bytes.lowerBound,
            let node = root.descendant(in: start..<(start + 1))
        else { return false }
        let found = captures(
            in: tree, under: node.parent ?? node, bytes: start..<(start + 1), injections: injections, clip: clip)
        return found.contains { $0.languageID == region.languageID && Self.sameBytes($0.ranges, region.ranges) }
    }

    /// Splits the old regions into those away from `affected`, kept without searching the tree again (the
    /// parent's structure did not change there), and the offsets of those beside a change, to search again.
    /// The tree's own record of where a change ended is not enough: applying an edit moves the edge of a range
    /// that started right after it onto the edit, wherever the region really starts now.
    private func partition(
        _ old: [SyntaxLayer], combined: Set<String>, affected: IndexSet
    ) -> (kept: [Region], stale: IndexSet) {
        var kept: [Region] = []
        var stale = IndexSet()
        for layer in old {
            // Read once: each read copies the ranges out of the tree.
            let ranges = layer.ranges
            let isStale = ranges.map { affected.touches($0.utf16Range) }
            for (range, isStale) in zip(ranges, isStale) where isStale {
                stale.insert(integersIn: range.utf16Range)
            }
            if combined.contains(layer.languageID) {
                for (range, isStale) in zip(ranges, isStale) where !isStale {
                    kept.append(Region(languageID: layer.languageID, ranges: [range]))
                }
            } else if !isStale.contains(true) {
                kept.append(Region(languageID: layer.languageID, ranges: ranges))
            } else if let first = ranges.first, let last = ranges.last {
                // The region goes as a whole; search all of it, not only the pieces beside the change.
                stale.insert(integersIn: first.utf16Range.lowerBound..<last.utf16Range.upperBound)
            }
        }
        return (kept.sorted { $0.span.lowerBound < $1.span.lowerBound }, stale)
    }

    private func parser(for languageID: String) -> Parser? {
        if let parser = parsers[languageID] { return parser }
        guard let grammar = Grammar.load(for: languageID) else { return nil }
        let parser = Parser()
        guard (try? parser.setLanguage(grammar.language)) != nil else { return nil }
        parsers[languageID] = parser
        return parser
    }
}

/// Region arithmetic, kept apart from the update logic.
extension EmbeddedSyntax {
    /// Joins the regions of each combined language into one, in document order, as the parser requires.
    private static func merge(_ regions: [Region], combined: Set<String>) -> [Region] {
        var result: [Region] = []
        var joined: [String: [TSRange]] = [:]
        for region in regions {
            if combined.contains(region.languageID) {
                joined[region.languageID, default: []] += region.ranges
            } else {
                result.append(region)
            }
        }
        for (languageID, ranges) in joined {
            let sorted = ranges.sorted { $0.bytes.lowerBound < $1.bytes.lowerBound }
            result.append(Region(languageID: languageID, ranges: sorted))
        }
        return result.sorted { $0.span.lowerBound < $1.span.lowerBound }
    }

    /// `range` cut to the parts inside `clip` (the parent layer's own ranges), or whole when there is none.
    private static func clip(_ range: TSRange, to clip: [TSRange]?) -> [TSRange] {
        guard let clip else { return range.bytes.isEmpty ? [] : [range] }
        return clip.compactMap { outer in
            let lower = range.bytes.lowerBound >= outer.bytes.lowerBound ? range : outer
            let upper = range.bytes.upperBound <= outer.bytes.upperBound ? range : outer
            guard lower.bytes.lowerBound < upper.bytes.upperBound else { return nil }
            // Points of ranges that went through an edit can be off (see `Tree.includedRanges`); the bytes
            // decide, and the end point must merely not precede the start.
            let start = lower.points.lowerBound
            return TSRange(
                points: start..<max(start, upper.points.upperBound),
                bytes: lower.bytes.lowerBound..<upper.bytes.upperBound)
        }
    }

    /// Indices of the regions right before and right after each range of `offsets`. `regions` are in document
    /// order and none of them touches `offsets`.
    private static func neighbours(of offsets: IndexSet, in regions: [Region]) -> Set<Int> {
        var result = Set<Int>()
        for range in offsets.rangeView {
            // Binary search for the first region after the range.
            var low = 0
            var high = regions.count
            while low < high {
                let middle = (low + high) / 2
                if regions[middle].span.lowerBound < range.upperBound { low = middle + 1 } else { high = middle }
            }
            if low < regions.count { result.insert(low) }
            if low > 0 { result.insert(low - 1) }
        }
        return result
    }

    private static func sameBytes(_ lhs: [TSRange], _ rhs: [TSRange]) -> Bool {
        lhs.map(\.bytes) == rhs.map(\.bytes)
    }

    /// The offsets of the ranges that are in only one of the two lists.
    private static func differences(_ lhs: [TSRange], _ rhs: [TSRange]) -> IndexSet {
        let both = Set(lhs.map(\.bytes)).intersection(rhs.map(\.bytes))
        var result = IndexSet()
        for range in lhs + rhs where !both.contains(range.bytes) { result.insert(integersIn: range.utf16Range) }
        return result
    }

}

extension EmbeddedSyntax {
    /// One layer's colours within a requested range.
    struct Pass {
        /// Where the layer's code is: painted plain first, so nothing of the host's colouring remains there.
        let ranges: [NSRange]
        /// Capture names and where they apply, already cut to `ranges`.
        let highlights: [(name: String, range: NSRange)]
    }

    /// The embedded colours for `range`, outer layers first: each pass paints over the ones before it.
    func passes(in range: NSRange, context: SwiftTreeSitter.Predicate.Context) -> [Pass] {
        var passes: [Pass] = []
        func visit(_ layers: [SyntaxLayer]) {
            for layer in layers {
                let clips = layer.ranges.compactMap { included -> NSRange? in
                    let piece = NSRange(location: included.utf16Range.lowerBound, length: included.utf16Range.count)
                    return piece.intersection(range).flatMap { $0.length > 0 ? $0 : nil }
                }
                guard let first = clips.first, let last = clips.last, let root = layer.tree.rootNode else { continue }
                let cursor = layer.grammar.highlights.execute(node: root, in: layer.tree)
                cursor.setRange(NSRange(location: first.location, length: last.upperBound - first.location))
                cursor.matchLimit = 256
                var highlights: [(name: String, range: NSRange)] = []
                for named in cursor.resolve(with: context).highlights() {
                    for clip in clips {
                        guard let piece = named.range.intersection(clip), piece.length > 0 else { continue }
                        highlights.append((named.name, piece))
                    }
                }
                passes.append(Pass(ranges: clips, highlights: highlights))
                visit(layer.children)
            }
        }
        visit(layers)
        return passes
    }
}
