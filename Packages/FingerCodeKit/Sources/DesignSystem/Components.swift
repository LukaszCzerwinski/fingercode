import AppKit
import SwiftUI

/// Filled accent button for the one primary action in a view.
public struct PrimaryButtonStyle: ButtonStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.fcHeading)
            .foregroundStyle(Palette.onAccent)
            .padding(.horizontal, Space.l)
            .frame(height: 30)
            .background(
                Palette.accent.opacity(configuration.isPressed ? 0.8 : 1), in: .rect(cornerRadius: Radius.control)
            )
            .contentShape(.rect(cornerRadius: Radius.control))
    }
}

/// Outlined button for secondary actions.
public struct QuietButtonStyle: ButtonStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.fcBody)
            .foregroundStyle(Palette.ink)
            .padding(.horizontal, Space.l)
            .frame(height: 30)
            .background(
                configuration.isPressed ? Palette.raised : Palette.surface, in: .rect(cornerRadius: Radius.control)
            )
            .overlay(RoundedRectangle(cornerRadius: Radius.control).strokeBorder(Palette.line))
            .contentShape(.rect(cornerRadius: Radius.control))
    }
}

/// A keyboard shortcut hint such as ⌘O.
public struct KeyHint: View {
    let keys: String

    public init(_ keys: String) { self.keys = keys }

    public var body: some View {
        Text(keys)
            .font(.fcCaption)
            .foregroundStyle(Palette.inkTertiary)
            .accessibilityHidden(true)
    }
}

/// Small filled dot used wherever a state needs a color cue. Always pair it with text.
public struct StatusDot: View {
    let color: Color
    let isPulsing: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// `isPulsing`: breathe slowly, for work in progress. Still when Reduce Motion is on.
    public init(_ color: Color, isPulsing: Bool = false) {
        self.color = color
        self.isPulsing = isPulsing
    }

    public var body: some View {
        Group {
            if isPulsing && !reduceMotion {
                PulsingDot(color: color)
            } else {
                Circle().fill(color)
            }
        }
        .frame(width: 7, height: 7)
        .accessibilityHidden(true)
    }
}

/// The breathing dot, animated by Core Animation. The animation runs in the window server, so a session
/// that works for an hour costs the app no redraws; a SwiftUI animation would re-render its window on
/// every frame for as long as it repeats.
private struct PulsingDot: NSViewRepresentable {
    let color: Color

    final class DotView: NSView {
        var color = NSColor.clear {
            didSet { needsDisplay = true }
        }

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { nil }

        override var wantsUpdateLayer: Bool { true }

        override func updateLayer() {
            guard let layer else { return }
            // Resolved here so the colour follows the window's appearance.
            layer.backgroundColor = color.cgColor
            layer.cornerRadius = min(bounds.width, bounds.height) / 2
            guard layer.animation(forKey: "pulse") == nil else { return }
            let pulse = CABasicAnimation(keyPath: "opacity")
            pulse.fromValue = 1
            pulse.toValue = 0.35
            pulse.duration = 0.9
            pulse.autoreverses = true
            pulse.repeatCount = .infinity
            pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            layer.add(pulse, forKey: "pulse")
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // Animations are dropped when a layer leaves its window.
            needsDisplay = true
        }
    }

    func makeNSView(context: Context) -> DotView { DotView() }

    func updateNSView(_ view: DotView, context: Context) {
        view.color = NSColor(color)
    }
}

/// The app mark: a single keycap carrying a prompt and a cursor.
public struct AppMark: View {
    let size: CGFloat

    public init(size: CGFloat = 52) { self.size = size }

    public var body: some View {
        let unit = size / 52
        ZStack(alignment: .top) {
            RoundedRectangle(cornerRadius: 12 * unit, style: .continuous)
                .fill(Palette.raised)
                .overlay(RoundedRectangle(cornerRadius: 12 * unit, style: .continuous).strokeBorder(Palette.line))
            RoundedRectangle(cornerRadius: 9 * unit, style: .continuous)
                .fill(Palette.canvas)
                .overlay(
                    RoundedRectangle(cornerRadius: 9 * unit, style: .continuous).strokeBorder(Palette.line.opacity(0.7))
                )
                .overlay {
                    HStack(spacing: 3 * unit) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 15 * unit, weight: .bold))
                            .foregroundStyle(Palette.ink)
                        RoundedRectangle(cornerRadius: 1.5 * unit)
                            .fill(Palette.accent)
                            .frame(width: 8 * unit, height: 17 * unit)
                    }
                }
                .padding(.horizontal, 5 * unit)
                .padding(.top, 4 * unit)
                .padding(.bottom, 9 * unit)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// A full-width row button: icon, title, optional shortcut. Used for lists of actions.
public struct ActionRowStyle: ButtonStyle {
    let isProminent: Bool

    public init(isProminent: Bool = false) { self.isProminent = isProminent }

    public func makeBody(configuration: Configuration) -> some View {
        Row(configuration: configuration, isProminent: isProminent)
    }

    private struct Row: View {
        let configuration: Configuration
        let isProminent: Bool
        @State private var isHovered = false
        @Environment(\.isFocused) private var isFocused

        var body: some View {
            configuration.label
                .font(isProminent ? .fcHeading : .fcBody)
                .foregroundStyle(isProminent ? Palette.onAccent : Palette.ink)
                .padding(.horizontal, Space.m)
                .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                .background(background, in: .rect(cornerRadius: Radius.control))
                .overlay(
                    RoundedRectangle(cornerRadius: Radius.control + 3)
                        .strokeBorder(Palette.accent.opacity(isFocused ? 0.55 : 0), lineWidth: 2)
                        .padding(-3)
                )
                .contentShape(.rect(cornerRadius: Radius.control))
                .onHover { isHovered = $0 }
                .focusEffectDisabled()
        }

        private var background: Color {
            if isProminent { return Palette.accent.opacity(configuration.isPressed ? 0.8 : 1) }
            return configuration.isPressed || isHovered ? Palette.raised : .clear
        }
    }
}
