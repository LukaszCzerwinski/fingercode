import AppKit
import Foundation

/// Pictures pasted or dropped into a prompt as data (a screenshot, an image from a web page). They are
/// written to the app's cache so the prompt can name them by path, which Claude Code attaches as images.
public enum PastedImages {
    public static let folder = URL.cachesDirectory
        .appendingPathComponent(AppInfo.bundleIdentifier, isDirectory: true)
        .appendingPathComponent("pasted-images", isDirectory: true)

    /// Saves the picture as PNG and returns where. Pictures older than a week are cleared on the way.
    public static func save(_ data: Data, in folder: URL = folder, now: Date = Date()) -> URL? {
        guard let image = NSBitmapImageRep(data: data), let png = image.representation(using: .png, properties: [:])
        else { return nil }
        let files = FileManager.default
        try? files.createDirectory(at: folder, withIntermediateDirectories: true)
        for old in (try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey])) ?? [] {
            let created = (try? old.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? now
            if now.timeIntervalSince(created) > 7 * 24 * 3_600 { try? files.removeItem(at: old) }
        }
        let stamp = now.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false))
            .replacingOccurrences(of: ":", with: "")
        let file = folder.appendingPathComponent("image-\(stamp)-\(UUID().uuidString.prefix(4)).png")
        return (try? png.write(to: file, options: .atomic)) == nil ? nil : file
    }
}

/// What a paste or a drop adds to a prompt.
public enum ComposerAttachments {
    /// What to put in for a pasteboard that holds files, a picture or a link rather than plain text; nil
    /// when it holds text, which goes in as it is.
    public static func pieces(
        from pasteboard: NSPasteboard, projectRoot: String, imagesFolder: URL = PastedImages.folder
    ) -> [PromptPiece]? {
        let files =
            (pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
                as? [URL]) ?? []
        if !files.isEmpty {
            return files.map { .reference(ComposerState.reference(to: $0.path, projectRoot: projectRoot)) }
        }
        let text = pasteboard.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let isLinkOrNothing = text.isEmpty || (URL(string: text)?.scheme?.hasPrefix("http") ?? false)
        if isLinkOrNothing, let data = pasteboard.data(forType: .png) ?? pasteboard.data(forType: .tiff),
            let saved = PastedImages.save(data, in: imagesFolder)
        {
            return [.reference(ComposerState.reference(to: saved.path, projectRoot: projectRoot))]
        }
        if text.isEmpty, let link = NSURL(from: pasteboard) as URL? { return [.text(link.absoluteString)] }
        return nil
    }

    /// The same as one piece of text.
    public static func text(from pasteboard: NSPasteboard, projectRoot: String, imagesFolder: URL = PastedImages.folder)
        -> String?
    {
        pieces(from: pasteboard, projectRoot: projectRoot, imagesFolder: imagesFolder)?
            .map(\.written).joined(separator: " ")
    }

    public static func references(to files: [URL], projectRoot: String) -> String {
        files.map { ComposerState.reference(to: $0.path, projectRoot: projectRoot) }.joined(separator: " ")
    }
}
