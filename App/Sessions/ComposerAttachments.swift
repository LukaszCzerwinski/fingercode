import AppKit
import FingerCodeCore
import SwiftUI
import UniformTypeIdentifiers

extension ComposerAttachments {
    /// What was dropped, to carry into a task. Item providers are not marked sendable, but loading from
    /// them is safe on any thread.
    struct Dropped: @unchecked Sendable {
        let providers: [NSItemProvider]
    }

    /// What was dropped, for the prompt: files by path, pictures saved and named by path, links as they are.
    static func pieces(from dropped: Dropped, projectRoot: String) async -> [PromptPiece] {
        var pieces: [PromptPiece] = []
        for provider in dropped.providers {
            // A file is named by where it is, also when the drag carries its content: a picture dragged
            // from the explorer offers only that (`public.png`), with the file itself behind it.
            let link = provider.canLoadObject(ofClass: URL.self) ? await url(from: provider) : nil
            var file = link.flatMap { $0.isFileURL ? $0 : nil }
            if file == nil { file = await fileInPlace(from: provider) }
            if let file {
                pieces.append(.reference(ComposerState.reference(to: file.path, projectRoot: projectRoot)))
            } else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier),
                let data = await data(from: provider, type: .image), let saved = PastedImages.save(data)
            {
                pieces.append(.reference(ComposerState.reference(to: saved.path, projectRoot: projectRoot)))
            } else if let link {
                pieces.append(.text(link.absoluteString))
            }
        }
        return pieces
    }

    private static func url(from provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            _ = provider.loadObject(ofClass: URL.self) { url, _ in continuation.resume(returning: url) }
        }
    }

    /// The file a provider stands for, when it hands out the file itself rather than a copy of it.
    private static func fileInPlace(from provider: NSItemProvider) async -> URL? {
        guard let type = provider.registeredTypeIdentifiers.first else { return nil }
        return await withCheckedContinuation { continuation in
            _ = provider.loadInPlaceFileRepresentation(forTypeIdentifier: type) { file, isInPlace, _ in
                continuation.resume(returning: isInPlace ? file : nil)
            }
        }
    }

    private static func data(from provider: NSItemProvider, type: UTType) async -> Data? {
        await withCheckedContinuation { continuation in
            _ = provider.loadDataRepresentation(for: type) { data, _ in continuation.resume(returning: data) }
        }
    }
}
