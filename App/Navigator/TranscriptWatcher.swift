import Foundation

/// Calls back on the main actor when a transcript file is written to, appears, or is replaced.
/// Only watches: the file is opened for events, never for writing.
@MainActor
final class TranscriptWatcher {
    private let file: URL
    private let onChange: @MainActor () -> Void
    private var source: DispatchSourceFileSystemObject?
    private var waiting: Task<Void, Never>?

    init(file: URL, onChange: @escaping @MainActor () -> Void) {
        self.file = file
        self.onChange = onChange
        attach()
    }

    deinit {
        source?.cancel()
        waiting?.cancel()
    }

    private func attach() {
        let descriptor = open(file.path, O_EVTONLY)
        guard descriptor >= 0 else {
            // Not there yet (a new session before its first prompt): look again shortly.
            waiting = Task { [weak self] in
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self else { return }
                if FileManager.default.fileExists(atPath: self.file.path) { self.onChange() }
                self.attach()
            }
            return
        }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor, eventMask: [.write, .extend, .delete, .rename], queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                let replaced = !source.data.isDisjoint(with: [.delete, .rename])
                self.onChange()
                if replaced {
                    source.cancel()
                    self.source = nil
                    self.attach()
                }
            }
        }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        self.source = source
    }
}
