import AppKit
import SwiftUI

/// The small mark that says what an agent is doing. One shape per state, so a glance down a list tells
/// them apart without reading, and motion only where something is happening:
///
/// - `thinking`: three cells lit in turn, like a cursor stepping through a line;
/// - `running`: a bar gliding in a track, the same mark the file tree puts on a file an agent has in hand;
/// - `waiting`: a dot with a ring that spreads and fades, the one mark meant to draw the eye;
/// - `unread`, `error`: a still, filled dot; `idle`: a hollow one; `paused`: two bars; `ended`: a dash.
///
/// Every animation is a Core Animation layer animation: it runs in the window server and costs the app
/// no redraws, however many sessions work for however long. With Reduce Motion on, each state keeps its
/// shape and stands still.
public struct ActivityGlyph: View {
    public enum Kind: Sendable, Equatable {
        case thinking, running, waiting, unread, error, idle, paused, ended
    }

    let kind: Kind
    let color: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(_ kind: Kind, color: Color) {
        self.kind = kind
        self.color = color
    }

    public var body: some View {
        GlyphHost(kind: kind, color: color, isMoving: !reduceMotion)
            .frame(width: 14, height: 14)
            .accessibilityHidden(true)
    }
}

private struct GlyphHost: NSViewRepresentable {
    let kind: ActivityGlyph.Kind
    let color: Color
    let isMoving: Bool

    func makeNSView(context: Context) -> GlyphView { GlyphView() }

    func updateNSView(_ view: GlyphView, context: Context) {
        view.color = NSColor(color)
        view.kind = kind
        view.isMoving = isMoving
    }

    final class GlyphView: NSView {
        var kind = ActivityGlyph.Kind.idle {
            didSet { if kind != oldValue { needsDisplay = true } }
        }
        var color = NSColor.clear {
            didSet { needsDisplay = true }
        }
        var isMoving = true {
            didSet { if isMoving != oldValue { needsDisplay = true } }
        }
        /// What the layers were last built for; they are rebuilt only when it changes.
        private var built: (kind: ActivityGlyph.Kind, isMoving: Bool, size: CGSize)?

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { nil }

        override var wantsUpdateLayer: Bool { true }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // Animations are dropped when a layer leaves its window.
            built = nil
            needsDisplay = true
        }

        override func updateLayer() {
            guard let layer, bounds.width > 0 else { return }
            if built?.kind != kind || built?.isMoving != isMoving || built?.size != bounds.size {
                layer.sublayers?.forEach { $0.removeFromSuperlayer() }
                build(in: layer)
                built = (kind, isMoving, bounds.size)
            }
            // Resolved on every pass, so the colours follow the window's appearance.
            let solid = color.cgColor
            let layers = (layer.sublayers ?? []).flatMap { [$0] + ($0.sublayers ?? []) }
            for sublayer in layers {
                switch sublayer.name {
                case "fill": sublayer.backgroundColor = solid
                case "track": sublayer.backgroundColor = color.withAlphaComponent(0.22).cgColor
                case "stroke": sublayer.borderColor = solid
                default: break
                }
            }
        }

        private func build(in layer: CALayer) {
            let center = CGPoint(x: bounds.midX, y: bounds.midY)
            switch kind {
            case .thinking: buildCells(in: layer, center: center)
            case .running: buildGlider(in: layer, center: center)
            case .waiting: buildBeacon(in: layer, center: center)
            case .unread, .error: layer.addSublayer(dot(diameter: 7, at: center))
            case .idle:
                let ring = dot(diameter: 7, at: center)
                ring.name = "stroke"
                ring.borderWidth = 1.5
                layer.addSublayer(ring)
            case .paused:
                for offset in [-2.25, 2.25] {
                    let bar = CALayer()
                    bar.name = "fill"
                    bar.bounds = CGRect(x: 0, y: 0, width: 2, height: 8)
                    bar.cornerRadius = 1
                    bar.position = CGPoint(x: center.x + offset, y: center.y)
                    layer.addSublayer(bar)
                }
            case .ended:
                let dash = CALayer()
                dash.name = "fill"
                dash.bounds = CGRect(x: 0, y: 0, width: 7, height: 1.5)
                dash.cornerRadius = 0.75
                dash.position = center
                layer.addSublayer(dash)
            }
        }

        private func dot(diameter: CGFloat, at center: CGPoint) -> CALayer {
            let dot = CALayer()
            dot.name = "fill"
            dot.bounds = CGRect(x: 0, y: 0, width: diameter, height: diameter)
            dot.cornerRadius = diameter / 2
            dot.position = center
            return dot
        }

        /// Three cells; each brightens in turn and the wave repeats.
        private func buildCells(in layer: CALayer, center: CGPoint) {
            let side: CGFloat = 3
            let gap: CGFloat = 2
            let period = 1.2
            let now = layer.convertTime(CACurrentMediaTime(), from: nil)
            for index in 0..<3 {
                let cell = CALayer()
                cell.name = "fill"
                cell.bounds = CGRect(x: 0, y: 0, width: side, height: side)
                cell.cornerRadius = 0.75
                cell.position = CGPoint(x: center.x + CGFloat(index - 1) * (side + gap), y: center.y)
                cell.opacity = isMoving ? 0.28 : (index == 1 ? 1 : 0.5)
                layer.addSublayer(cell)
                guard isMoving else { continue }
                let wave = CAKeyframeAnimation(keyPath: "opacity")
                wave.values = [0.28, 1, 0.28, 0.28]
                wave.keyTimes = [0, 0.22, 0.5, 1]
                wave.duration = period
                wave.repeatCount = .infinity
                wave.beginTime = now + Double(index) * period / 5
                wave.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                cell.add(wave, forKey: "wave")
            }
        }

        /// A bar going back and forth in a faint track.
        private func buildGlider(in layer: CALayer, center: CGPoint) {
            let size = CGSize(width: 13, height: 3)
            let track = CALayer()
            track.name = "track"
            track.bounds = CGRect(origin: .zero, size: size)
            track.cornerRadius = size.height / 2
            track.masksToBounds = true
            track.position = center
            layer.addSublayer(track)
            let width = size.width / 2.4
            let runner = CALayer()
            runner.name = "fill"
            runner.bounds = CGRect(x: 0, y: 0, width: width, height: size.height)
            runner.cornerRadius = size.height / 2
            runner.position = CGPoint(x: isMoving ? width / 2 : size.width / 2, y: size.height / 2)
            track.addSublayer(runner)
            guard isMoving else { return }
            let glide = CABasicAnimation(keyPath: "position.x")
            glide.fromValue = width / 2
            glide.toValue = size.width - width / 2
            glide.duration = 0.8
            glide.autoreverses = true
            glide.repeatCount = .infinity
            glide.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            runner.add(glide, forKey: "glide")
        }

        /// A dot, and a ring that leaves it and fades.
        private func buildBeacon(in layer: CALayer, center: CGPoint) {
            if isMoving {
                let ring = dot(diameter: 7, at: center)
                ring.opacity = 0
                layer.addSublayer(ring)
                let spread = CABasicAnimation(keyPath: "transform.scale")
                spread.fromValue = 1
                spread.toValue = 2
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = 0.45
                fade.toValue = 0
                let pulse = CAAnimationGroup()
                pulse.animations = [spread, fade]
                pulse.duration = 1.6
                pulse.repeatCount = .infinity
                pulse.timingFunction = CAMediaTimingFunction(name: .easeOut)
                ring.add(pulse, forKey: "pulse")
            }
            layer.addSublayer(dot(diameter: 7, at: center))
        }
    }
}

/// A line of text with a soft light passing over it: "something is going on here" without a spinner.
/// The text is drawn once into a layer and the light is a mask animated by Core Animation, so it costs no
/// redraws. Still, at full strength, when Reduce Motion is on.
public struct ShimmerText: View {
    let text: String
    let size: CGFloat
    let weight: NSFont.Weight
    let isMonospaced: Bool
    let color: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(
        _ text: String, size: CGFloat = 12, weight: NSFont.Weight = .regular, monospaced: Bool = false,
        color: Color = Palette.inkSecondary
    ) {
        self.text = text
        self.size = size
        self.weight = weight
        isMonospaced = monospaced
        self.color = color
    }

    public var body: some View {
        let font =
            isMonospaced
            ? NSFont.monospacedSystemFont(ofSize: size, weight: weight)
            : NSFont.systemFont(ofSize: size, weight: weight)
        ShimmerHost(text: text, font: font, color: color, isMoving: !reduceMotion)
            .accessibilityHidden(true)
    }
}

private struct ShimmerHost: NSViewRepresentable {
    let text: String
    let font: NSFont
    let color: Color
    let isMoving: Bool

    func makeNSView(context: Context) -> ShimmerView { ShimmerView() }

    func updateNSView(_ view: ShimmerView, context: Context) {
        view.set(text: text, font: font, color: NSColor(color), isMoving: isMoving)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: ShimmerView, context: Context) -> CGSize? {
        let natural = nsView.naturalSize
        return CGSize(width: min(proposal.width ?? natural.width, natural.width), height: natural.height)
    }

    final class ShimmerView: NSView {
        private let label = CATextLayer()
        private let light = CAGradientLayer()
        private var text = ""
        private var font = NSFont.systemFont(ofSize: 12)
        private var color = NSColor.labelColor
        private var isMoving = true
        private(set) var naturalSize = CGSize.zero

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            label.truncationMode = .end
            label.alignmentMode = .left
            // The light: dim, bright, dim, passing from the leading edge to the trailing one.
            light.startPoint = CGPoint(x: 0, y: 0.5)
            light.endPoint = CGPoint(x: 1, y: 0.5)
            light.colors = [0.55, 1, 0.55].map { NSColor.black.withAlphaComponent($0).cgColor }
            light.locations = [0, 0.5, 1]
            layer?.addSublayer(label)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { nil }

        override var wantsUpdateLayer: Bool { true }
        override var isFlipped: Bool { true }

        func set(text: String, font: NSFont, color: NSColor, isMoving: Bool) {
            let sizeChanged = text != self.text || font != self.font
            self.text = text
            self.font = font
            self.color = color
            self.isMoving = isMoving
            if sizeChanged {
                let measured = (text as NSString).size(withAttributes: [.font: font])
                naturalSize = CGSize(width: ceil(measured.width) + 1, height: ceil(measured.height))
                invalidateIntrinsicContentSize()
            }
            needsDisplay = true
        }

        override var intrinsicContentSize: NSSize { naturalSize }

        override func layout() {
            super.layout()
            needsDisplay = true
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            light.removeAnimation(forKey: "pass")
            needsDisplay = true
        }

        override func updateLayer() {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            label.contentsScale = window?.backingScaleFactor ?? 2
            label.frame = bounds
            label.string = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
            if isMoving {
                // Three times as wide as the text, so the bright band enters and leaves it completely.
                light.frame = CGRect(x: -bounds.width, y: 0, width: bounds.width * 3, height: bounds.height)
                label.mask = light
            } else {
                label.mask = nil
            }
            CATransaction.commit()
            guard isMoving else { return light.removeAnimation(forKey: "pass") }
            guard light.animation(forKey: "pass") == nil, bounds.width > 0 else { return }
            let pass = CABasicAnimation(keyPath: "locations")
            pass.fromValue = [0.0, 0.12, 0.3]
            pass.toValue = [0.7, 0.88, 1.0]
            pass.duration = 2.2
            pass.repeatCount = .infinity
            pass.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            light.add(pass, forKey: "pass")
        }
    }
}
