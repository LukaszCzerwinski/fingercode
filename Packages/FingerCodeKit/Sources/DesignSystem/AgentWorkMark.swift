import AppKit
import SwiftUI

/// The mark for "an agent has this file in hand": a short bar gliding back and forth in a faint track.
/// Animated by Core Animation, so it costs the app no redraws however long the agent works. Still when
/// Reduce Motion is on.
public struct AgentWorkMark: View {
    let color: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(_ color: Color = Palette.working) {
        self.color = color
    }

    public var body: some View {
        Glider(color: color, isMoving: !reduceMotion)
            .frame(width: 16, height: 3)
            .accessibilityHidden(true)
    }
}

/// The mark itself, for lists drawn with AppKit views. 16 by 3 points.
public final class AgentWorkMarkView: NSView {
    public static let size = CGSize(width: 16, height: 3)

    private let runner = CALayer()
    public var color = NSColor.clear {
        didSet { if color != oldValue { needsDisplay = true } }
    }
    public var isMoving = true {
        didSet { if isMoving != oldValue { needsDisplay = true } }
    }

    override public init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.addSublayer(runner)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override public var wantsUpdateLayer: Bool { true }

    override public func updateLayer() {
        guard let layer else { return }
        let width = bounds.width / 2.4
        // Resolved here so the colours follow the window's appearance.
        layer.backgroundColor = color.withAlphaComponent(0.22).cgColor
        layer.cornerRadius = bounds.height / 2
        layer.masksToBounds = true
        runner.backgroundColor = color.cgColor
        runner.cornerRadius = bounds.height / 2
        runner.bounds = CGRect(x: 0, y: 0, width: width, height: bounds.height)
        runner.position = CGPoint(x: isMoving ? width / 2 : bounds.midX, y: bounds.midY)
        guard isMoving else { return runner.removeAnimation(forKey: "glide") }
        guard runner.animation(forKey: "glide") == nil else { return }
        let glide = CABasicAnimation(keyPath: "position.x")
        glide.fromValue = width / 2
        glide.toValue = bounds.width - width / 2
        glide.duration = 0.8
        glide.autoreverses = true
        glide.repeatCount = .infinity
        glide.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        runner.add(glide, forKey: "glide")
    }

    override public func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // Animations are dropped when a layer leaves its window.
        needsDisplay = true
    }
}

private struct Glider: NSViewRepresentable {
    let color: Color
    let isMoving: Bool

    func makeNSView(context: Context) -> AgentWorkMarkView { AgentWorkMarkView() }

    func updateNSView(_ view: AgentWorkMarkView, context: Context) {
        view.color = NSColor(color)
        view.isMoving = isMoving
    }
}
