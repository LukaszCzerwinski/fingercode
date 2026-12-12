import Foundation
import LanguageServerKit

/// A rename waiting for its new name: where the symbol is, and what it is called now.
struct RenameDraft: Equatable {
    var documentID: UUID
    var range: NSRange
    var oldName: String
    var newName: String
}

enum Refactoring {
    /// The identifier around a position in a text, for the rename field's first value.
    static func identifier(in text: String, at location: Int) -> String {
        let source = text as NSString
        func isPart(_ index: Int) -> Bool {
            guard index >= 0, index < source.length, let scalar = Unicode.Scalar(source.character(at: index))
            else { return false }
            return CharacterSet.alphanumerics.contains(scalar) || scalar == "_" || scalar == "$"
        }
        var start = min(max(location, 0), source.length)
        var end = start
        while isPart(start - 1) { start -= 1 }
        while isPart(end) { end += 1 }
        return source.substring(with: NSRange(location: start, length: end - start))
    }
}

extension ProjectModel {
    /// Asks for the new name of the symbol at the cursor.
    func beginRename() {
        guard let document = activeDocument else { return }
        guard languages.hasServer(for: document) else {
            return report("No language server is running for \(document.name).")
        }
        let name = Refactoring.identifier(in: document.text, at: document.selection.location)
        guard !name.isEmpty else { return report("Put the cursor on a name to rename it.") }
        languages.renameDraft = RenameDraft(
            documentID: document.id, range: document.selection, oldName: name, newName: name)
    }

    /// Renames the symbol everywhere the language server says it is used: in open files through their
    /// editors (unsaved, so it can be looked over), in files that are not open on disk.
    func commitRename() {
        guard let draft = languages.renameDraft else { return }
        languages.renameDraft = nil
        let name = draft.newName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, name != draft.oldName,
            let document = openDocuments.first(where: { $0.id == draft.documentID })
        else { return }
        Task {
            guard let edits = await languages.rename(at: draft.range, in: document, to: name), !edits.isEmpty else {
                return report("The language server could not rename “\(draft.oldName)”.")
            }
            let failed = apply(edits)
            if !failed.isEmpty {
                report("Renamed, except in: \(failed.map(\.lastPathComponent).sorted().joined(separator: ", ")).")
            }
        }
    }

    /// Applies edits file by file and returns the files that could not be changed.
    private func apply(_ edits: [URL: [TextEdit]]) -> [URL] {
        var failed: [URL] = []
        for (url, fileEdits) in edits {
            let file = url.standardizedFileURL
            if let open = openDocuments.first(where: { $0.standardizedURL == file }) {
                guard let changed = TextEdits.apply(fileEdits, to: open.text) else {
                    failed.append(file)
                    continue
                }
                open.userEdited(changed, from: UUID())
            } else {
                guard let text = try? String(contentsOf: file, encoding: .utf8),
                    let changed = TextEdits.apply(fileEdits, to: text),
                    (try? changed.write(to: file, atomically: true, encoding: .utf8)) != nil
                else {
                    failed.append(file)
                    continue
                }
            }
        }
        return failed
    }

    /// Formats the active file as its language server would. The file is left unsaved.
    func formatDocument() {
        guard let document = activeDocument else { return }
        guard languages.hasServer(for: document) else {
            return report("No language server is running for \(document.name).")
        }
        Task {
            guard let edits = await languages.formatting(of: document) else {
                return report("The language server for \(document.name) does not format files.")
            }
            guard !edits.isEmpty, let changed = TextEdits.apply(edits, to: document.text), changed != document.text
            else { return }
            document.userEdited(changed, from: UUID())
        }
    }
}
