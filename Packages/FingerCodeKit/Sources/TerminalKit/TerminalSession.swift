import AppKit
import FingerCodeCore
import Observation
import SwiftTerm

/// The terminal view with the two things SwiftTerm leaves to the host: dropped files become quoted paths,
/// and links to local files open in our editor instead of the default app.
final class HostedTerminalView: LocalProcessTerminalView {
    var workingDirectory = URL(fileURLWithPath: NSHomeDirectory())
    var onOpenFile: ((TerminalLink.FileTarget) -> Void)?

    override init(frame: CGRect, font: NSFont?, options: TerminalOptions) {
        super.init(frame: frame, font: font, options: options)
        registerForDraggedTypes([.fileURL])
        Self.installKeypadMonitor()
    }

    // MARK: Numeric keypad

    /// Key codes of the keypad's digits, decimal point and arithmetic keys.
    private static let keypadKeyCodes: Set<UInt16> = [65, 67, 69, 75, 78, 81, 82, 83, 84, 85, 86, 87, 88, 89, 91, 92]
    private static var keypadMonitor: Any?

    /// Shells switch the keypad to "application mode", where its keys send escape sequences that most
    /// setups (zsh included) leave unbound, so digits typed on the keypad vanish. Like Terminal.app,
    /// we always send the character printed on the key.
    private static func installKeypadMonitor() {
        guard keypadMonitor == nil else { return }
        keypadMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard keypadKeyCodes.contains(event.keyCode),
                event.modifierFlags.isDisjoint(with: [.command, .control, .option]),
                let terminal = event.window?.firstResponder as? HostedTerminalView,
                let characters = event.characters, !characters.isEmpty
            else { return event }
            terminal.send(txt: characters)
            return nil
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func requestOpenLink(source: TerminalView, request: TerminalLinkRequest) {
        if let target = TerminalLink.fileTarget(for: request.link, workingDirectory: workingDirectory), let onOpenFile {
            onOpenFile(target)
        } else {
            // SwiftTerm checks the URL against its policy and asks before opening anything unusual.
            super.requestOpenLink(source: source, request: request)
        }
    }

    // MARK: Dropping files

    private func droppedPaths(_ sender: NSDraggingInfo) -> [String] {
        let urls = sender.draggingPasteboard.readObjects(
            forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
        return (urls as? [URL] ?? []).map(\.path)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        droppedPaths(sender).isEmpty ? [] : .copy
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let paths = droppedPaths(sender)
        guard !paths.isEmpty else { return false }
        send(txt: paths.map(TerminalLink.quoted).joined(separator: " ") + " ")
        window?.makeFirstResponder(self)
        return true
    }
}

/// One terminal tab: a process in a pseudo-terminal and the view that shows it. The view lives as long as
/// the session, so switching tabs never loses the screen or the scrollback.
@MainActor
@Observable
public final class TerminalSession: Identifiable {
    public enum State: Equatable, Sendable {
        case notStarted
        case running
        case exited(code: Int32?)
        case failedToStart(String)
    }

    public nonisolated let id: UUID
    public private(set) var state: State = .notStarted
    /// The title the program asked for (OSC 0/2), if any.
    public private(set) var reportedTitle: String?
    /// Status the program reports about itself (OSC 7501), newest record per program.
    public private(set) var programStatus: [TerminalProgramStatus] = []
    /// Rings when the program rings the bell.
    public private(set) var bellCount = 0

    @ObservationIgnored public var onOpenFile: ((TerminalLink.FileTarget) -> Void)? {
        didSet { terminalView.onOpenFile = onOpenFile }
    }

    /// Called when the process ends or fails to start.
    @ObservationIgnored public var onExit: (() -> Void)?
    /// Called when the program's reported status changes.
    @ObservationIgnored public var onProgramStatus: (([TerminalProgramStatus]) -> Void)?

    @ObservationIgnored private let terminalView: HostedTerminalView
    @ObservationIgnored private var relay: Relay?
    @ObservationIgnored private var closing = false

    public static let scrollbackLines = 100_000

    public init(id: UUID = UUID(), theme: TerminalTheme, font: NSFont) {
        self.id = id
        var options = TerminalOptions.default
        options.scrollback = Self.scrollbackLines
        terminalView = HostedTerminalView(
            frame: NSRect(x: 0, y: 0, width: 640, height: 400), font: font, options: options)
        theme.apply(to: terminalView)
        terminalView.optionAsMetaKey = true
        let relay = Relay(session: self)
        self.relay = relay
        terminalView.processDelegate = relay
    }

    /// The AppKit view to place in the window.
    public var view: NSView { terminalView }

    public var isRunning: Bool { state == .running }

    public func start(_ launch: ProcessLaunch) {
        guard state != .running else { return }
        closing = false
        terminalView.workingDirectory = URL(fileURLWithPath: launch.workingDirectory, isDirectory: true)
        state = .running
        terminalView.startProcess(
            executable: launch.executable, args: launch.arguments, environment: launch.environmentList,
            execName: launch.processName, currentDirectory: launch.workingDirectory)
    }

    public func apply(theme: TerminalTheme, font: NSFont) {
        theme.apply(to: terminalView)
        if terminalView.font != font { terminalView.font = font }
    }

    public func focus() {
        terminalView.window?.makeFirstResponder(terminalView)
    }

    public var isFocused: Bool {
        guard let responder = terminalView.window?.firstResponder as? NSView else { return false }
        return responder === terminalView || responder.isDescendant(of: terminalView)
    }

    /// Whether the terminal is in the window the user is working in.
    public var isInKeyWindow: Bool { terminalView.window?.isKeyWindow ?? false }

    /// What the terminal shows now, row by row, without colours. For reading a dialog the program draws
    /// only here.
    public func screenRows() -> [String] {
        // The range is clamped to the screen, so a generous one reads all of it.
        terminalView.visibleRowsText(0..<1000)
    }

    /// What the terminal shows now, row by row, with which of its text is drawn faint. For reading
    /// what the program shows as a hint rather than as text of the user's.
    public func styledScreenRows() -> [StyledRow] {
        guard let snapshot = terminalView.terminalContentSnapshot(region: .history(maximumScrollbackRows: -1))
        else { return [] }
        return snapshot.rows.map { row in
            var styled = StyledRow()
            for cell in row.cells {
                // A wide character's second cell carries no text of its own; a cell nothing was written
                // to holds a NUL, which reads as a space.
                let text = cell.width == 0 ? "" : (cell.isBlank || cell.text == "\0" ? " " : cell.text)
                guard !text.isEmpty else { continue }
                styled.append(text, isFaint: Self.isFaint(cell.attribute))
            }
            return styled
        }
    }

    /// Dimmed, or in a grey: how terminal programs draw a placeholder.
    private static func isFaint(_ attribute: Attribute) -> Bool {
        if attribute.style.contains(.dim) { return true }
        switch attribute.fg {
        case .ansi256(let code): return code == 8 || (236...250).contains(code)
        case .trueColor(let red, let green, let blue):
            let levels = [Int(red), Int(green), Int(blue)]
            guard let low = levels.min(), let high = levels.max() else { return false }
            return high - low <= 12 && (60...190).contains(high)
        case .defaultColor, .defaultInvertedColor: return false
        }
    }

    /// Whether the terminal has the keyboard: it is the window's first responder and the window is key.
    public var hasFocus: Bool { terminalView.hasFocus }

    /// Tells the program whether the terminal has the user's attention, in the words the terminal
    /// itself uses when focus moves. Claude Code's dialogs take no keys and hide which option is
    /// selected while they believe the terminal is out of focus, and that is the case whenever the
    /// answer is given from elsewhere in the window. Only to a program that asked for these reports
    /// (DECSET 1004), as a terminal does: any other program reads them as keys typed into its input.
    public func reportFocus(_ focused: Bool) {
        guard terminalView.terminalInputStateSnapshot()?.focusReportingEnabled == true else { return }
        terminalView.send(txt: focused ? "\u{1B}[I" : "\u{1B}[O")
    }

    /// Types text into the program, as if pasted.
    public func send(_ text: String) {
        terminalView.send(txt: text)
    }

    /// Pastes text where the program's cursor is, without pressing Return: bracketed when the program
    /// asked for that, so it arrives as one piece and is not read as keys.
    public func paste(_ text: String) {
        terminalView.pasteText(text)
    }

    /// Pastes a prompt into the program and presses Return. The paste is bracketed when the program
    /// asked for that, so a prompt of several lines arrives as one piece. Return follows a moment later:
    /// a program reading a paste may take a key that arrives in the same burst as part of it.
    public func submit(_ text: String) {
        terminalView.pasteText(text)
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(120))
            self?.terminalView.send(txt: "\r")
        }
    }

    /// Asks the program to finish the way a user would (end of input), then insists: SIGTERM after
    /// `grace`, SIGKILL after another `grace`. Returns once the process is gone.
    public func close(grace: Duration = .seconds(2)) async {
        guard state == .running, !closing else { return }
        closing = true
        let pid = terminalView.process.shellPid
        // Ctrl-D twice: Claude Code asks for a second press to confirm; a shell exits on the first.
        terminalView.send([0x04])
        try? await Task.sleep(for: .milliseconds(150))
        if state == .running { terminalView.send([0x04]) }
        if await waitForExit(grace) { return }
        if pid > 0 { kill(pid, SIGTERM) }
        if await waitForExit(grace) { return }
        if pid > 0 { kill(pid, SIGKILL) }
        _ = await waitForExit(grace)
        if state == .running { state = .exited(code: nil) }
    }

    /// Stops the process at once. For app termination, where there is no time to wait.
    public func terminateNow() {
        guard state == .running else { return }
        let pid = terminalView.process.shellPid
        if pid > 0 { kill(pid, SIGHUP) }
    }

    private func waitForExit(_ limit: Duration) async -> Bool {
        let deadline = ContinuousClock.now + limit
        while state == .running, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(40))
        }
        return state != .running
    }

    // MARK: Events from the view

    fileprivate func processEnded(code: Int32?) {
        state = .exited(code: code)
        programStatus = []
        onExit?()
    }

    fileprivate func processFailed(_ error: LocalProcessError) {
        state = .failedToStart(String(describing: error))
        onExit?()
    }

    fileprivate func titleChanged(_ title: String) {
        reportedTitle = title.isEmpty ? nil : title
    }

    fileprivate func statusChanged(_ records: [TerminalProgramStatus]) {
        programStatus = records
        onProgramStatus?(records)
    }

    fileprivate func bell() {
        bellCount += 1
    }

    /// SwiftTerm's delegate is a class protocol with many optional parts; keeping it off the session
    /// keeps the session's public surface small.
    private final class Relay: LocalProcessTerminalViewDelegate {
        weak var session: TerminalSession?
        init(session: TerminalSession) { self.session = session }

        func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}
        func setTerminalTitle(source: LocalProcessTerminalView, title: String) { session?.titleChanged(title) }
        func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {
            guard let directory, let url = URL(string: directory), url.isFileURL else { return }
            (source as? HostedTerminalView)?.workingDirectory = url
        }
        func processTerminated(source: TerminalView, exitCode: Int32?) { session?.processEnded(code: exitCode) }
        func processFailedToStart(source: TerminalView, error: LocalProcessError) { session?.processFailed(error) }
        func programStatusChanged(source: TerminalView, records: [TerminalProgramStatus]) {
            session?.statusChanged(records)
        }
        func bellRang(source: LocalProcessTerminalView, style: BellStyle) { session?.bell() }
    }
}
