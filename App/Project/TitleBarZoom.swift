import AppKit

/// Double-clicking a window's title bar does what the system setting says (zoom, unless the user chose
/// minimise or nothing). AppKit does this itself for a plain title bar, but a SwiftUI toolbar with its
/// own background takes the clicks over most of the bar, so the app answers for the whole of it.
@MainActor
enum TitleBarZoom {
    private static var monitor: Any?

    static func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseUp) { event in
            guard event.clickCount == 2, let window = event.window, isInEmptyTitleBar(event, of: window) else {
                return event
            }
            let frame = window.frame
            // After the event has run its course: where AppKit already acted, the window has moved or
            // gone to the Dock, and acting again would undo it.
            DispatchQueue.main.async { [weak window] in
                guard let window, window.frame == frame, !window.isMiniaturized else { return }
                perform(on: window)
            }
            return event
        }
    }

    /// Above the content, and not on a button, a search field or another control of the bar.
    private static func isInEmptyTitleBar(_ event: NSEvent, of window: NSWindow) -> Bool {
        guard window.styleMask.contains(.titled), !window.styleMask.contains(.fullScreen),
            event.locationInWindow.y >= window.contentLayoutRect.maxY,
            let frameView = window.contentView?.superview
        else { return false }
        var view = frameView.hitTest(event.locationInWindow)
        while let current = view {
            if current is NSButton || current is NSSegmentedControl || current is NSSearchField
                || current is NSSlider || current is NSTextView
            {
                return false
            }
            view = current.superview
        }
        return true
    }

    private static func perform(on window: NSWindow) {
        switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
        case "None": break
        case "Minimize": window.performMiniaturize(nil)
        default: window.performZoom(nil)
        }
    }
}
