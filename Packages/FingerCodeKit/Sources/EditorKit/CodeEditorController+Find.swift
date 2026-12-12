import AppKit
import CodeEditTextView

// MARK: Find bar

extension CodeEditorController {
    /// Places a find bar at the top-right corner of the editor. The bar is shown and hidden with
    /// `find.isVisible`; it should observe `find` and call its methods. Replaces any bar installed before.
    public func installFindBar(_ bar: NSView) {
        loadViewIfNeeded()
        findBar?.removeFromSuperview()
        findBar = bar
        bar.translatesAutoresizingMaskIntoConstraints = false
        bar.isHidden = !find.isVisible
        view.addSubview(bar, positioned: .above, relativeTo: scrollView)
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: view.topAnchor, constant: 8),
            // Clear of the vertical scroller.
            bar.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -22),
            bar.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 8),
        ])
    }

    /// Shows the find bar and focuses its query field (⌘F).
    @objc public func showFind(_ sender: Any? = nil) {
        find.show(replace: false)
    }

    /// Shows the find bar with its replace row (⌥⌘F).
    @objc public func showFindAndReplace(_ sender: Any? = nil) {
        find.show(replace: true)
    }

    /// Selects the next match of the current query (⌘G).
    @objc public func findNext(_ sender: Any? = nil) {
        find.findNext()
    }

    /// Selects the previous match of the current query (⇧⌘G).
    @objc public func findPrevious(_ sender: Any? = nil) {
        find.findPrevious()
    }

    // MARK: Called by FindSession

    /// The selection to search for when the find bar opens from the text: non-empty, short, within one line.
    func findSeed() -> String? {
        guard isFocused, selectedRanges.count == 1, let range = selectedRanges.first, range.length > 0,
            range.length <= 200, range.upperBound <= textView.textStorage.length
        else { return nil }
        let selected = textView.textStorage.mutableString.substring(with: range)
        return selected.contains(where: \.isNewline) ? nil : selected
    }

    func findVisibilityDidChange() {
        findBar?.isHidden = !find.isVisible
        if find.isVisible {
            focusFindField(retrying: true)
        } else {
            focus()
        }
        scheduleDecorationUpdate()
    }

    func selectAndReveal(_ range: NSRange) {
        setSelections([range])
        textView.scrollToRange(range, center: true)
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    /// Gives keyboard focus to the first text field of the find bar, which selects its contents.
    private func focusFindField(retrying: Bool) {
        guard let findBar, let window = view.window, find.isVisible else { return }
        findBar.layoutSubtreeIfNeeded()
        if let field = Self.firstTextField(in: findBar) {
            window.makeFirstResponder(field)
        } else if retrying {
            // A SwiftUI bar builds its fields on the first layout after it becomes visible.
            DispatchQueue.main.async { [weak self] in self?.focusFindField(retrying: false) }
        }
    }

    private static func firstTextField(in view: NSView) -> NSTextField? {
        if let field = view as? NSTextField, field.isEditable, !field.isHidden { return field }
        for subview in view.subviews {
            if let field = firstTextField(in: subview) { return field }
        }
        return nil
    }
}

// MARK: Keys

/// The key commands the editor handles itself, ahead of the text view and the menus.
enum EditorKey: Equatable {
    case toggleComment, moveUp, moveDown, duplicate, newline, tab, backtab
    case find, findAndReplace, findNext, findPrevious, cancel

    private static let fallbackLetters: [UInt16: String] = [44: "/", 3: "f", 5: "g"]

    static func decode(keyCode: UInt16, characters: String?, modifiers: NSEvent.ModifierFlags) -> EditorKey? {
        let flags = modifiers.intersection([.command, .option, .control, .shift])
        switch keyCode {
        case 126: return flags == .option ? .moveUp : nil
        // ⌥⇧↓ copies the lines down. ⇧⌘D is left to the app, where it delegates a task.
        case 125: return flags == .option ? .moveDown : (flags == [.option, .shift] ? .duplicate : nil)
        case 36, 76: return flags.isEmpty ? .newline : nil
        case 48: return flags.isEmpty ? .tab : (flags == .shift ? .backtab : nil)
        case 53: return flags.isEmpty ? .cancel : nil
        default: break
        }
        guard flags.contains(.command), !flags.contains(.control) else { return nil }
        let extra = flags.subtracting(.command)
        // A layout that does not produce Latin letters still has the keys in the usual places.
        var letter = characters?.lowercased() ?? ""
        if letter.unicodeScalars.count != 1 || letter.unicodeScalars.contains(where: { !$0.isASCII }) {
            letter = fallbackLetters[keyCode] ?? ""
        }
        switch letter {
        case "/": return extra.isEmpty || extra == .shift ? .toggleComment : nil
        case "f": return extra.isEmpty ? .find : (extra == .option ? .findAndReplace : nil)
        case "g": return extra.isEmpty ? .findNext : (extra == .shift ? .findPrevious : nil)
        default: return nil
        }
    }
}

extension CodeEditorController {
    /// Watches key presses for this editor's window. A monitor, because the text view's own key handling
    /// cannot be overridden from outside its module.
    func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let handled = MainActor.assumeIsolated { () -> Bool in
                guard let self, let window = self.view.window, event.window === window else { return false }
                return self.handleKeyDown(event)
            }
            return handled ? nil : event
        }
    }

    /// Performs the editor command for a key press, if it is one and keyboard focus is inside this editor.
    /// Returns whether the event was consumed.
    func handleKeyDown(_ event: NSEvent) -> Bool {
        guard let responder = view.window?.firstResponder as? NSView, responder.isDescendant(of: view)
        else { return false }
        // An open list of completions has the arrows, Return, Tab and Esc before anything else.
        if responder === textView, handleCompletionKey(keyCode: event.keyCode, modifiers: event.modifierFlags) {
            return true
        }
        if responder === textView, textView.isEditable, isCompletionKey?(event) == true {
            onCompletionAsked?()
            return true
        }
        let key = EditorKey.decode(
            keyCode: event.keyCode, characters: event.charactersIgnoringModifiers, modifiers: event.modifierFlags)
        guard let key else { return false }
        return responder === textView ? performInText(key) : performInFindBar(key, responder: responder)
    }

    private func performInText(_ key: EditorKey) -> Bool {
        let isTyping = [.newline, .tab, .backtab, .cancel].contains(key)
        // Leave typing keys to the input method while it is composing, and to the text view when read-only.
        if isTyping, textView.hasMarkedText() || !textView.isEditable { return false }
        switch key {
        case .toggleComment: toggleLineComment()
        case .moveUp: moveLinesUp()
        case .moveDown: moveLinesDown()
        case .duplicate: duplicateLines()
        case .newline: insertIndentedNewline()
        case .tab: insertTabOrIndent()
        case .backtab: outdentLines()
        case .find: find.show(replace: false)
        case .findAndReplace: find.show(replace: true)
        case .findNext: find.findNext()
        case .findPrevious: find.findPrevious()
        case .cancel:
            guard find.isVisible else { return false }
            find.close()
        }
        return true
    }

    private func performInFindBar(_ key: EditorKey, responder: NSView) -> Bool {
        switch key {
        case .find: find.show(replace: false)
        case .findAndReplace: find.show(replace: true)
        case .findNext: find.findNext()
        case .findPrevious: find.findPrevious()
        case .cancel:
            if let editor = responder as? NSTextView, editor.hasMarkedText() { return false }
            find.close()
        default: return false
        }
        return true
    }
}
