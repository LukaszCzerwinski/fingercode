import AVKit
import DesignSystem
import SwiftUI
import WebKit

// MARK: SVG

/// An SVG file drawn as a picture. It follows the buffer, so edits by hand or by a session show as they land.
///
/// WebKit draws it, as a browser would, from an `<img>`: in that place an SVG runs no scripts and loads
/// nothing from outside, whatever it contains. The page around it also forbids scripts and any load but the
/// picture itself, and keeps nothing on disk.
struct SVGPreview: View {
    @Environment(\.colorScheme) private var colorScheme
    let document: EditorDocument
    @State private var actualSize = false
    @State private var page = ""

    var body: some View {
        VStack(spacing: 0) {
            SVGWebView(html: page)
                .accessibilityLabel("Picture drawn from \(document.name)")
            Rectangle().fill(Palette.line).frame(height: 1)
            HStack(spacing: Space.m) {
                Text(SVGSize.describe(document.text))
                    .font(.fcCaption)
                    .foregroundStyle(Palette.inkSecondary)
                    .textSelection(.enabled)
                Spacer()
                Picker("Size", selection: $actualSize) {
                    Text("Fit").tag(false)
                    Text("Actual Size").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
                .fixedSize()
                .help("Fit the picture to the pane, or draw it at the size the file gives")
            }
            .padding(.horizontal, Space.m)
            .frame(height: 30)
            .background(Palette.surface)
        }
        .background(Palette.canvas)
        // A short pause while typing, so the picture is not redrawn on every key.
        .task(id: PageKey(version: document.contentVersion, actualSize: actualSize, dark: colorScheme == .dark)) {
            if !page.isEmpty { try? await Task.sleep(for: .milliseconds(120)) }
            guard !Task.isCancelled else { return }
            page = SVGPage.html(svg: document.text, actualSize: actualSize, dark: colorScheme == .dark)
        }
    }

    private struct PageKey: Equatable {
        let version: Int
        let actualSize: Bool
        let dark: Bool
    }
}

/// The page that shows one SVG.
enum SVGPage {
    static func html(svg: String, actualSize: Bool, dark: Bool) -> String {
        let source = "data:image/svg+xml;base64," + Data(svg.utf8).base64EncodedString()
        // A checkerboard shows where the picture is transparent.
        let (square, other) = dark ? ("#262324", "#1d1b1c") : ("#f3f1ed", "#e6e2dc")
        let fit =
            actualSize
            ? "max-width: none; max-height: none;"
            : "width: calc(100vw - 48px); height: calc(100vh - 48px); object-fit: contain;"
        return """
            <!DOCTYPE html>
            <html><head><meta charset="utf-8">
            <meta http-equiv="Content-Security-Policy"
              content="default-src 'none'; img-src data:; style-src 'unsafe-inline'">
            <style>
            html, body { margin: 0; }
            body {
              min-height: 100vh; box-sizing: border-box; padding: 24px; display: flex;
              background-color: \(other);
              background-image: linear-gradient(45deg, \(square) 25%, transparent 25%, transparent 75%, \(square) 75%),
                linear-gradient(45deg, \(square) 25%, transparent 25%, transparent 75%, \(square) 75%);
              background-size: 16px 16px; background-position: 0 0, 8px 8px;
              font: 13px -apple-system; color: \(dark ? "#a8a09a" : "#5f5852");
            }
            img { display: block; margin: auto; \(fit) }
            </style></head>
            <body><img src="\(source)" alt="This SVG cannot be drawn. Switch to Edit to see its source."></body></html>
            """
    }
}

/// The size an SVG gives itself, read from the attributes of its root element.
enum SVGSize {
    static func describe(_ svg: String) -> String {
        guard let tag = rootTag(of: svg) else { return "No <svg> element" }
        let width = attribute("width", in: tag)
        let height = attribute("height", in: tag)
        let viewBox = attribute("viewBox", in: tag)
        var parts: [String] = []
        if let width, let height { parts.append("\(width) × \(height)") }
        if let viewBox { parts.append("viewBox \(viewBox)") }
        if parts.isEmpty { parts.append("No size given") }
        parts.append(ByteCountFormatter.string(fromByteCount: Int64(svg.utf8.count), countStyle: .file))
        return parts.joined(separator: " · ")
    }

    private static func rootTag(of svg: String) -> Substring? {
        guard let start = svg.range(of: "<svg", options: .caseInsensitive) else { return nil }
        guard let end = svg[start.upperBound...].firstIndex(of: ">") else { return nil }
        return svg[start.lowerBound..<end]
    }

    private static func attribute(_ name: String, in tag: Substring) -> String? {
        let pattern = "(?:^|\\s)\(name)\\s*=\\s*([\"'])(.*?)\\1"
        guard let expression = try? NSRegularExpression(pattern: pattern),
            let match = expression.firstMatch(in: String(tag), range: NSRange(location: 0, length: tag.utf16.count)),
            let range = Range(match.range(at: 2), in: String(tag))
        else { return nil }
        let value = String(String(tag)[range]).trimmingCharacters(in: .whitespaces)
        return value.isEmpty ? nil : value
    }
}

/// A web view that shows a page built here, with no scripts from the page and nothing kept on disk.
private struct SVGWebView: NSViewRepresentable {
    let html: String

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.allowsMagnification = true
        view.allowsBackForwardNavigationGestures = false
        view.navigationDelegate = context.coordinator
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        guard context.coordinator.shown != html, !html.isEmpty else { return }
        context.coordinator.shown = html
        view.loadHTMLString(html, baseURL: nil)
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    @MainActor final class Coordinator: NSObject, WKNavigationDelegate {
        var shown = ""

        /// Only the page itself loads in the view; a link in it goes nowhere.
        func webView(
            _ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
            decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
        ) {
            decisionHandler(action.navigationType == .other ? .allow : .cancel)
        }
    }
}

// MARK: Video and audio

/// A film or a sound, played with the system's controls, with what the file says about itself.
struct MediaPreview: View {
    let url: URL
    let kind: EditorDocument.MediaKind
    @State private var player: AVPlayer?
    @State private var facts: MediaFacts?
    @State private var unplayable = false

    var body: some View {
        Group {
            if unplayable {
                VStack(alignment: .leading, spacing: Space.s) {
                    Text("\(url.lastPathComponent) cannot be played").font(.fcHeading).foregroundStyle(Palette.ink)
                    Text(
                        "macOS does not play this file. It plays MP4, MOV and M4V films, and MP3, M4A, AAC, WAV, "
                            + "AIFF, CAF and FLAC sounds."
                    )
                    .font(.fcBody)
                    .foregroundStyle(Palette.inkSecondary)
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                        .padding(.top, Space.xs)
                }
                .padding(Space.xxl)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                VStack(spacing: 0) {
                    // An MP4 or MOV with no picture in it, such as a sound saved as MP4, shows as a sound.
                    if kind == .audio || facts?.hasPicture == false {
                        soundCard
                    } else if let player, facts != nil {
                        PlayerView(player: player)
                    } else {
                        Spacer()
                    }
                    if let facts {
                        Rectangle().fill(Palette.line).frame(height: 1)
                        Text(facts.summary)
                            .font(.fcCaption)
                            .foregroundStyle(Palette.inkSecondary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, Space.m)
                            .frame(height: 30)
                            .background(Palette.surface)
                    }
                }
            }
        }
        .background(Palette.canvas)
        .task(id: url) { await prepare() }
        .onDisappear { player?.pause() }
    }

    /// A sound has no picture: its name and tags, with the player's controls under them.
    private var soundCard: some View {
        VStack(spacing: Space.l) {
            Spacer()
            Image(systemName: "waveform")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(Palette.inkTertiary)
                .accessibilityHidden(true)
            VStack(spacing: 4) {
                Text(facts?.title ?? url.lastPathComponent).font(.fcHeading).foregroundStyle(Palette.ink)
                if let artist = facts?.artist { Text(artist).font(.fcBody).foregroundStyle(Palette.inkSecondary) }
            }
            .multilineTextAlignment(.center)
            if let player {
                SoundControls(player: player, duration: facts?.duration ?? 0).frame(maxWidth: 520)
            }
            Spacer()
        }
        .padding(Space.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func prepare() async {
        let asset = AVURLAsset(url: url)
        guard (try? await asset.load(.isPlayable)) == true else {
            unplayable = true
            return
        }
        let read = await MediaFacts.read(asset, url: url)
        player = AVPlayer(playerItem: AVPlayerItem(asset: asset))
        facts = read
    }
}

/// Play, pause and a position to drag, for a sound. The system player view would put an empty picture
/// area above its controls.
private struct SoundControls: View {
    let player: AVPlayer
    let duration: Double
    @State private var position: Double = 0
    @State private var isPlaying = false
    @State private var isDragging = false

    var body: some View {
        HStack(spacing: Space.m) {
            Button(action: toggle) {
                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .frame(width: 32, height: 32)
                    .background(Palette.raised, in: .circle)
                    .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .foregroundStyle(Palette.ink)
            .accessibilityLabel(isPlaying ? "Pause" : "Play")
            Text(MediaFacts.time(position)).monospacedDigit()
            Slider(value: $position, in: 0...max(duration, 0.1)) { editing in
                isDragging = editing
                if !editing { player.seek(to: CMTime(seconds: position, preferredTimescale: 600)) }
            }
            .controlSize(.small)
            .accessibilityLabel("Position")
            Text(MediaFacts.time(duration)).monospacedDigit()
        }
        .font(.fcCaption)
        .foregroundStyle(Palette.inkSecondary)
        .padding(.horizontal, Space.m)
        .padding(.vertical, Space.s)
        .background(Palette.surface, in: .rect(cornerRadius: Radius.control + 4))
        .overlay(RoundedRectangle(cornerRadius: Radius.control + 4).strokeBorder(Palette.line))
        // Follows the player while the view is shown; a few times a second is enough for a time in seconds.
        .task {
            while !Task.isCancelled {
                isPlaying = player.timeControlStatus != .paused
                if !isDragging { position = min(max(player.currentTime().seconds, 0), duration) }
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
    }

    private func toggle() {
        if isPlaying {
            player.pause()
        } else {
            // From the start again once it has played to the end.
            if duration > 0, position >= duration - 0.1 { player.seek(to: .zero) }
            player.play()
        }
        isPlaying.toggle()
    }
}

/// The system player view for a film: play, pause, scrub, volume, full screen and picture in picture.
private struct PlayerView: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .inline
        view.showsFullScreenToggleButton = true
        view.allowsPictureInPicturePlayback = true
        view.player = player
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        if view.player !== player { view.player = player }
    }

    static func dismantleNSView(_ view: AVPlayerView, coordinator: ()) {
        view.player?.pause()
        view.player = nil
    }
}

/// What a media file says about itself, as one line under the player.
struct MediaFacts: Equatable {
    var duration: Double?
    var dimensions: CGSize?
    var title: String?
    var artist: String?
    var bytes: Int64?

    var hasPicture: Bool { dimensions.map { $0.width > 0 && $0.height > 0 } ?? false }

    var summary: String {
        var parts: [String] = []
        if let duration, duration.isFinite, duration > 0 { parts.append(Self.time(duration)) }
        if let dimensions, dimensions.width > 0 { parts.append("\(Int(dimensions.width)) × \(Int(dimensions.height))") }
        if let bytes { parts.append(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)) }
        return parts.joined(separator: " · ")
    }

    static func time(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        let (hours, minutes, rest) = (total / 3600, total / 60 % 60, total % 60)
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, rest) : String(format: "%d:%02d", minutes, rest)
    }

    static func read(_ asset: AVURLAsset, url: URL) async -> MediaFacts {
        var facts = MediaFacts()
        facts.bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init)
        if let duration = try? await asset.load(.duration) { facts.duration = duration.seconds }
        if let track = try? await asset.loadTracks(withMediaType: .video).first,
            let (size, transform) = try? await track.load(.naturalSize, .preferredTransform)
        {
            let shown = size.applying(transform)
            facts.dimensions = CGSize(width: abs(shown.width), height: abs(shown.height))
        }
        if let metadata = try? await asset.load(.commonMetadata) {
            facts.title = await string(.commonIdentifierTitle, in: metadata)
            facts.artist = await string(.commonIdentifierArtist, in: metadata)
        }
        return facts
    }

    private static func string(_ identifier: AVMetadataIdentifier, in metadata: [AVMetadataItem]) async -> String? {
        guard let item = AVMetadataItem.metadataItems(from: metadata, filteredByIdentifier: identifier).first,
            let value = try? await item.load(.stringValue), !value.isEmpty
        else { return nil }
        return value
    }
}
