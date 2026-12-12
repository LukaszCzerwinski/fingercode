import Foundation

/// One line of an interactive rebase: what to do with one commit.
public struct RebaseStep: Sendable, Equatable {
    public enum Action: Sendable, Equatable {
        /// Keep the commit as it is.
        case pick
        /// Keep the commit's changes under a new message.
        case reword(newMessage: String)
        /// Fold the commit into the one before it and join their messages.
        case squash
        /// Fold the commit into the one before it and throw its message away.
        case fixup
        /// Leave the commit out.
        case drop

        var command: String {
            switch self {
            case .pick: "pick"
            case .reword: "reword"
            case .squash: "squash"
            case .fixup: "fixup"
            case .drop: "drop"
            }
        }
    }

    public var action: Action
    /// The commit, as a full or abbreviated hash or any other revision.
    public var hash: String

    public init(action: Action, hash: String) {
        self.action = action
        self.hash = hash
    }
}

extension GitClient {
    /// Rewrites history as the steps describe, oldest first, in the order given: `git rebase --interactive`.
    ///
    /// Nothing interactive happens. `GIT_SEQUENCE_EDITOR` is pointed at a command that replaces git's proposed
    /// todo list with one made from `steps`, and `GIT_EDITOR` at a generated script that hands each reworded
    /// commit its new message. Squashed commits get the joined message git proposes.
    ///
    /// When a step conflicts the outcome is `.stopped(.rebasing, …)`; after resolving, `continueOperation`
    /// carries on, still applying the remaining new messages.
    ///
    /// - Parameters:
    ///   - steps: Every commit after `base` up to HEAD that should survive, plus optionally the dropped ones.
    ///     A commit that is not listed is dropped, as when its line is deleted from the todo list.
    ///   - base: The commit the steps are replayed onto, normally the parent of the oldest one. Nil rewrites
    ///     from the very first commit (`--root`).
    public func interactiveRebase(
        _ steps: [RebaseStep], onto base: String?, at directory: URL
    ) async throws -> GitOperationOutcome {
        guard let first = steps.first(where: { $0.action != .drop }) else {
            throw GitError(message: "An interactive rebase needs at least one commit to keep.")
        }
        guard first.action != .squash, first.action != .fixup else {
            throw GitError(message: "The first commit cannot be squashed: there is nothing before it to fold it into.")
        }
        let gitDirectory = try await gitDirectory(at: directory)
        let revisions = steps.map { "\($0.hash)^{commit}" }
        let hashes = try await text(["rev-parse"] + revisions, in: directory).split(separator: "\n")
        guard hashes.count == steps.count else { throw GitError(message: "Could not resolve the commits to rebase.") }

        let plan = RebasePlan(gitDirectory: gitDirectory)
        try plan.write(zip(steps, hashes).map { RebaseStep(action: $0.action, hash: String($1)) })
        let environment = [
            "GIT_SEQUENCE_EDITOR": "cp \(RebasePlan.shellQuoted(plan.todo.path))",
            "GIT_EDITOR": RebasePlan.shellQuoted(plan.editor.path),
            "GIT_MERGE_AUTOEDIT": "no",
        ]
        let arguments = ["rebase", "--interactive", "--no-autosquash"] + (base.map { [$0] } ?? ["--root"])
        do {
            return try await operate(arguments, environment: environment, at: directory)
        } catch {
            plan.remove()
            throw error
        }
    }

    /// The `GIT_EDITOR` value of the rebase plan in this git directory, when one is waiting to be finished.
    static func rebasePlanEditor(inGitDirectory gitDirectory: URL) -> String? {
        let editor = RebasePlan(gitDirectory: gitDirectory).editor.path
        return FileManager.default.isExecutableFile(atPath: editor) ? RebasePlan.shellQuoted(editor) : nil
    }

    static func removeRebasePlan(inGitDirectory gitDirectory: URL) {
        RebasePlan(gitDirectory: gitDirectory).remove()
    }
}

/// The files that steer one interactive rebase, kept in the git directory for as long as it runs.
///
/// They live there, not in a temporary directory, so that a rebase which stops for conflicts can be continued
/// later, even after the app restarted, and still reword the commits it has not reached yet.
private struct RebasePlan {
    let directory: URL
    let rebaseState: URL

    init(gitDirectory: URL) {
        directory = gitDirectory.appendingPathComponent("fingercode-rebase", isDirectory: true)
        rebaseState = gitDirectory.appendingPathComponent("rebase-merge", isDirectory: true)
    }

    var todo: URL { directory.appendingPathComponent("todo") }
    var editor: URL { directory.appendingPathComponent("editor.sh") }
    var messages: URL { directory.appendingPathComponent("messages", isDirectory: true) }

    /// Writes the todo list, the new messages (one file per reworded commit, named by its hash) and the editor.
    func write(_ steps: [RebaseStep]) throws {
        remove()
        try FileManager.default.createDirectory(at: messages, withIntermediateDirectories: true)
        let lines = steps.map { "\($0.action.command) \($0.hash)\n" }
        try Data(lines.joined().utf8).write(to: todo)
        for step in steps {
            guard case .reword(let message) = step.action else { continue }
            try Data(message.utf8).write(to: messages.appendingPathComponent(step.hash))
        }
        try Data(editorScript.utf8).write(to: editor)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: editor.path)
    }

    func remove() {
        try? FileManager.default.removeItem(at: directory)
    }

    /// Git runs this with the path of the message file to edit.
    ///
    /// It has to know which commit that message belongs to, and counting invocations would not do: git also
    /// opens the editor for squashes and after conflicts. But git appends each todo line to `done` just before
    /// running it, so the last line there names the commit in hand. Only a `reword` line makes the script act.
    private var editorScript: String {
        """
        #!/bin/sh
        # Generated by FingerCode for one interactive rebase; removed when the rebase ends.
        done_file=\(Self.shellQuoted(rebaseState.appendingPathComponent("done").path))
        messages=\(Self.shellQuoted(messages.path))
        [ -f "$done_file" ] || exit 0
        step=$(sed -n '$p' "$done_file")
        command=${step%% *}
        rest=${step#* }
        hash=${rest%% *}
        case "$command" in
            reword | r) ;;
            *) exit 0 ;;
        esac
        [ -n "$hash" ] || exit 0
        for message in "$messages"/"$hash"*; do
            if [ -f "$message" ]; then
                cat "$message" > "$1"
            fi
            break
        done
        exit 0

        """
    }

    /// Wraps `text` in single quotes for `sh`, which is how git runs its editors.
    static func shellQuoted(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
