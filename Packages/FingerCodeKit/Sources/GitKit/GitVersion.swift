import Foundation
import os

/// The version of a git executable, for choosing between flags that newer releases added.
public struct GitVersion: Sendable, Equatable, Comparable, CustomStringConvertible {
    public let major: Int
    public let minor: Int
    public let patch: Int

    public init(major: Int, minor: Int, patch: Int = 0) {
        self.major = major
        self.minor = minor
        self.patch = patch
    }

    public var description: String { "\(major).\(minor).\(patch)" }

    public static func < (lhs: GitVersion, rhs: GitVersion) -> Bool {
        (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
    }

    /// Reads `git version 2.39.5 (Apple Git-154)` and its variants; nil when no version number is present.
    public static func parse(_ text: String) -> GitVersion? {
        let words = text.split(whereSeparator: \.isWhitespace)
        guard let number = words.first(where: { $0.first?.isNumber == true }) else { return nil }
        let parts = number.split(separator: ".").map { Int($0.prefix(while: \.isNumber)) ?? 0 }
        guard parts.count >= 2 else { return nil }
        return GitVersion(major: parts[0], minor: parts[1], patch: parts.count > 2 ? parts[2] : 0)
    }
}

extension GitClient {
    private static let knownVersions = OSAllocatedUnfairLock(initialState: [URL: GitVersion]())

    /// The version of this client's git, from `git version`. Asked once per executable, then remembered.
    public func version() async throws -> GitVersion {
        if let known = Self.knownVersions.withLock({ $0[executable] }) { return known }
        let text = try await text(["version"], in: nil)
        guard let version = GitVersion.parse(text) else {
            throw GitError(message: "Unrecognised git version: \(text)")
        }
        Self.knownVersions.withLock { $0[executable] = version }
        return version
    }

    /// The top-level directory of the work tree containing `directory`: `git rev-parse --show-toplevel`.
    public func repositoryRoot(at directory: URL) async throws -> URL {
        URL(fileURLWithPath: try await text(["rev-parse", "--show-toplevel"], in: directory), isDirectory: true)
    }

    /// The git directory of the work tree containing `directory`: `git rev-parse --absolute-git-dir`.
    ///
    /// For a linked worktree this is its private directory under `.git/worktrees`, which is where git keeps
    /// that worktree's `HEAD`, index and in-progress operation state.
    public func gitDirectory(at directory: URL) async throws -> URL {
        URL(fileURLWithPath: try await text(["rev-parse", "--absolute-git-dir"], in: directory), isDirectory: true)
    }
}
