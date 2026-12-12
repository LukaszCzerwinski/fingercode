import AppKit
import DesignSystem
import SwiftUI

/// In full screen the window's own buttons are gone from the title bar, and with them the visible way
/// out. This puts one where they were: a button that leaves full screen, shown only while in it.
struct FullScreenExit: ViewModifier {
    @State private var isFullScreen = false
    @State private var window: NSWindow?

    func body(content: Content) -> some View {
        content
            .background(WindowFinder(window: $window, isFullScreen: $isFullScreen))
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEnterFullScreenNotification)) {
                if ($0.object as? NSWindow) === window { isFullScreen = true }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) {
                if ($0.object as? NSWindow) === window { isFullScreen = false }
            }
            .toolbar {
                if isFullScreen {
                    ToolbarItem(placement: .navigation) {
                        Button {
                            window?.toggleFullScreen(nil)
                        } label: {
                            Image(systemName: "arrow.down.right.and.arrow.up.left")
                        }
                        .help("Exit Full Screen (⌃⌘F)")
                        .accessibilityLabel("Exit Full Screen")
                    }
                }
            }
    }
}

/// Finds the window a view is in, and whether it is in full screen already (a window restored that way).
private struct WindowFinder: NSViewRepresentable {
    @Binding var window: NSWindow?
    @Binding var isFullScreen: Bool

    func makeNSView(context: Context) -> Probe {
        let probe = Probe()
        probe.found = { found in
            // Not during a view update: the bindings are state of the view being built.
            DispatchQueue.main.async {
                window = found
                isFullScreen = found?.styleMask.contains(.fullScreen) ?? false
            }
        }
        return probe
    }

    func updateNSView(_ view: Probe, context: Context) {}

    final class Probe: NSView {
        var found: ((NSWindow?) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            found?(window)
        }
    }
}

extension View {
    func fullScreenExit() -> some View { modifier(FullScreenExit()) }
}
