import AppKit
import DesignSystem
import FingerCodeCore
import SwiftUI
import UniformTypeIdentifiers

/// A file named in a prompt, as the field shows it: one marker with the file's name in place of its
/// path. In the field's text it is a single character; the prompt that is sent, kept and copied has
/// `reference` there instead.
final class ReferenceAttachment: NSTextAttachment {
    /// The file as the prompt writes it.
    let reference: String
    /// Where the file is.
    let path: String

    /// The lines of the file the reference names (`#L24-26`), counted from 1; nil for the whole file.
    var lines: ClosedRange<Int>? { PromptReferences.lines(of: reference) }

    @MainActor
    init(reference: String, path: String, projectTint: NSColor? = nil) {
        self.reference = reference
        self.path = path
        super.init(data: nil, ofType: nil)
        attachmentCell = ReferenceCell(
            path: path, lines: PromptReferences.lines(of: reference), projectTint: projectTint)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }
}

/// How the prompt field's text looks.
@MainActor
enum PromptStyle {
    static let lineHeight: CGFloat = 20

    /// What typed text has. Every line is as tall as a marker, so a line does not grow when one lands on it.
    static var attributes: [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = lineHeight
        paragraph.maximumLineHeight = lineHeight
        return [
            .font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor(Palette.ink),
            .paragraphStyle: paragraph, .baselineOffset: 1.5,
        ]
    }

    /// `projectTint`: the colour of the project, when the path is a project of the workspace.
    static func marker(reference: String, path: String, projectTint: NSColor? = nil) -> NSAttributedString {
        let marker = NSMutableAttributedString(
            attachment: ReferenceAttachment(reference: reference, path: path, projectTint: projectTint))
        var attributes = attributes
        let lines = PromptReferences.lines(of: reference).map { ReferenceCell.linesLabel($0, long: true) }
        attributes[.toolTip] =
            (projectTint == nil ? "" : "Project ") + path.abbreviatingHome + (lines.map { ", " + $0 } ?? "")
        marker.addAttributes(attributes, range: NSRange(location: 0, length: marker.length))
        return marker
    }
}

extension NSAttributedString {
    /// The prompt in a range of the field's text: each marker written out as the path it stands for.
    func promptText(in range: NSRange) -> String {
        var text = ""
        enumerateAttribute(.attachment, in: range) { value, run, _ in
            if let marker = value as? ReferenceAttachment {
                text += String(repeating: marker.reference, count: run.length)
            } else {
                text += attributedSubstring(from: run).string.replacingOccurrences(of: "\u{FFFC}", with: "")
            }
        }
        return text
    }

    var promptText: String { promptText(in: NSRange(location: 0, length: length)) }
}

/// Draws a marker: a small box with a picture of the file's kind (the picture itself for an image) and
/// the file's name.
final class ReferenceCell: NSTextAttachmentCell {
    private enum Kind {
        case file, folder, image, project
    }

    /// For a project of the workspace: its colour, drawn as the mark the project has everywhere else.
    private let projectTint: NSColor?

    private nonisolated static let height: CGFloat = 17
    private nonisolated static let widestName: CGFloat = 220
    private nonisolated static let iconSide: CGFloat = 13

    private let path: String
    private let kind: Kind
    private let name: NSAttributedString
    private let nameWidth: CGFloat
    /// `:24–26` after the name when the reference names lines; it is never cut, the name is.
    private let linesText: NSAttributedString?
    private let linesWidth: CGFloat

    /// How a marker writes the lines it names: `24–26`, or `line 24` / `lines 24–26` in a sentence.
    nonisolated static func linesLabel(_ lines: ClosedRange<Int>, long: Bool = false) -> String {
        let span = lines.count == 1 ? "\(lines.lowerBound)" : "\(lines.lowerBound)–\(lines.upperBound)"
        guard long else { return span }
        return (lines.count == 1 ? "line " : "lines ") + span
    }

    init(path: String, lines: ClosedRange<Int>? = nil, projectTint: NSColor? = nil) {
        self.path = path
        self.projectTint = projectTint
        if let lines {
            let text = NSAttributedString(
                string: ":" + Self.linesLabel(lines),
                attributes: [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium),
                    .foregroundColor: NSColor(Palette.inkSecondary),
                ])
            linesText = text
            linesWidth = ceil(text.size().width)
        } else {
            linesText = nil
            linesWidth = 0
        }
        let url = URL(fileURLWithPath: path)
        var isDirectory: ObjCBool = false
        let isThere = FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory)
        if projectTint != nil {
            kind = .project
        } else if path.hasSuffix("/") || (isThere && isDirectory.boolValue) {
            kind = .folder
        } else if UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) ?? false {
            kind = .image
        } else {
            kind = .file
        }
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingMiddle
        name = NSAttributedString(
            string: url.lastPathComponent,
            attributes: [
                .font: NSFont.systemFont(ofSize: 12, weight: .medium), .foregroundColor: NSColor(Palette.ink),
                .paragraphStyle: paragraph,
            ])
        nameWidth = min(ceil(name.size().width), Self.widestName)
        super.init(textCell: "")
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func cellSize() -> NSSize {
        // A point of air on each side, so two markers in a row do not touch.
        NSSize(width: 1 + 5 + Self.iconSide + 4 + nameWidth + linesWidth + 7 + 1, height: Self.height)
    }

    override func cellBaselineOffset() -> NSPoint { NSPoint(x: 0, y: -4) }

    override func wantsToTrackMouse() -> Bool { false }

    override func draw(
        withFrame cellFrame: NSRect, in controlView: NSView?, characterIndex charIndex: Int,
        layoutManager: NSLayoutManager
    ) {
        let selected = (controlView as? NSTextView)?.selectedRanges ?? []
        draw(in: cellFrame, isSelected: selected.contains { NSLocationInRange(charIndex, $0.rangeValue) })
    }

    override func draw(withFrame cellFrame: NSRect, in controlView: NSView?) {
        draw(in: cellFrame, isSelected: false)
    }

    private func draw(in frame: NSRect, isSelected: Bool) {
        let box = frame.insetBy(dx: 1, dy: 0)
        let shape = NSBezierPath(roundedRect: box.insetBy(dx: 0.5, dy: 0.5), xRadius: 5, yRadius: 5)
        let accent = NSColor(Palette.accent)
        (isSelected ? accent.withAlphaComponent(0.3) : NSColor(Palette.raised)).setFill()
        shape.fill()
        (isSelected ? accent : NSColor(Palette.line)).setStroke()
        shape.stroke()

        let icon = NSRect(
            x: box.minX + 5, y: box.midY - Self.iconSide / 2, width: Self.iconSide, height: Self.iconSide)
        if let projectTint {
            // The same small square the project has in the explorer and the list of sessions.
            projectTint.setFill()
            NSBezierPath(roundedRect: icon.insetBy(dx: 2, dy: 2), xRadius: 2.5, yRadius: 2.5).fill()
        } else if kind == .image, let picture = ReferenceThumbnails.shared.image(for: path) {
            drawPicture(picture, in: icon)
        } else {
            drawSymbol(in: icon)
        }
        let textHeight = ceil(name.size().height)
        name.draw(
            with: NSRect(x: icon.maxX + 4, y: box.midY - textHeight / 2, width: nameWidth, height: textHeight),
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        if let linesText {
            let height = ceil(linesText.size().height)
            linesText.draw(
                with: NSRect(x: icon.maxX + 4 + nameWidth, y: box.midY - height / 2, width: linesWidth, height: height),
                options: [.usesLineFragmentOrigin])
        }
    }

    private func drawSymbol(in rect: NSRect) {
        let symbol: String =
            switch kind {
            case .file: "doc"
            case .folder, .project: "folder"
            case .image: "photo"
            }
        let look = NSImage.SymbolConfiguration(pointSize: 10.5, weight: .medium)
            .applying(.init(paletteColors: [NSColor(Palette.inkSecondary)]))
        guard
            let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(look)
        else { return }
        let size = image.size
        let scale = min(rect.width / size.width, rect.height / size.height, 1)
        let fitted = NSRect(
            x: rect.midX - size.width * scale / 2, y: rect.midY - size.height * scale / 2,
            width: size.width * scale, height: size.height * scale)
        image.draw(in: fitted, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    /// The picture, filling the square and cut to it.
    private func drawPicture(_ picture: NSImage, in rect: NSRect) {
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSBezierPath(roundedRect: rect, xRadius: 3, yRadius: 3).addClip()
        let size = picture.size
        guard size.width > 0, size.height > 0 else { return }
        let scale = max(rect.width / size.width, rect.height / size.height)
        let filled = NSRect(
            x: rect.midX - size.width * scale / 2, y: rect.midY - size.height * scale / 2,
            width: size.width * scale, height: size.height * scale)
        picture.draw(
            in: filled, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true,
            hints: [.interpolation: NSImageInterpolation.high.rawValue])
    }
}

/// Small pictures of the images a prompt names, read off the main thread and kept while the app runs.
@MainActor
final class ReferenceThumbnails {
    static let shared = ReferenceThumbnails()
    /// Posted when a picture has been read: markers showing it draw themselves again.
    static let didLoad = Notification.Name("dev.onefinger.fingercode.referenceThumbnailLoaded")

    private var pictures: [String: NSImage] = [:]
    /// Asked for already; a file that could not be read is not tried again.
    private var asked: Set<String> = []

    /// The picture if it has been read; otherwise it is read now and announced with `didLoad`.
    func image(for path: String) -> NSImage? {
        if let picture = pictures[path] { return picture }
        guard asked.insert(path).inserted else { return nil }
        Task {
            guard let small = await Task.detached(priority: .utility, operation: { Self.read(path) }).value
            else { return }
            if pictures.count > 200 { pictures.removeAll() }
            pictures[path] = NSImage(cgImage: small, size: NSSize(width: small.width / 2, height: small.height / 2))
            NotificationCenter.default.post(name: Self.didLoad, object: nil)
        }
        return nil
    }

    private nonisolated static func read(_ path: String) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 64,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}
