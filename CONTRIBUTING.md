# Contributing to FingerCode

Thank you for wanting to help. Bug reports, ideas and pull requests are all welcome.

## Reporting a bug or proposing an idea

Open an [issue](https://github.com/LukaszCzerwinski/fingercode/issues/new/choose). For a bug, say what
you did, what you expected and what happened, with the versions of FingerCode, Claude Code and macOS.
Security problems are reported privately: see [SECURITY.md](SECURITY.md).

For a larger change, please open an issue before writing the code, so that we can agree on the
direction first.

## Setting up

You need macOS 15 or later, Xcode 16 or later, [XcodeGen](https://github.com/yonaskolb/XcodeGen) and
[SwiftLint](https://github.com/realm/SwiftLint).

```sh
brew install xcodegen swiftlint
make build     # debug build into ./build
make run       # build and open
make test      # unit tests of the Swift package
make lint      # SwiftLint and swift-format, both strict
make format    # let swift-format rewrite the sources
```

The Xcode project is generated from `project.yml` and is not committed: run `make project` to open it
in Xcode.

You can work on the interface without Claude Code and without using a model:

```sh
make build
open build/Build/Products/Debug/FingerCode.app --args -claudeExecutablePath "$PWD/Tools/fake-claude"
```

## Where things are

The README has a [map of the code](README.md#how-the-code-is-laid-out). In short: logic without an
interface lives in `Packages/FingerCodeKit` and is unit-tested; the app in `App/` draws it. Decisions
and their reasons are in `docs/adr/` and `docs/DECISIONS.md`: read the relevant one before changing
how something works.

## Pull requests

- Keep a pull request to one subject. Small ones are reviewed sooner.
- Add or update tests for logic in `Packages/FingerCodeKit`.
- `make test` and `make lint` must pass. `make format` fixes most lint findings.
- Write comments and messages in plain English, and say why, not only what.
- If the change departs from an earlier decision, add a note to `docs/DECISIONS.md` or a new ADR.

## What FingerCode does not do

Some limits are part of the design, and a change that crosses them will not be merged:

- It never signs the user in, and never reads, stores or forwards credentials.
- It does not talk to a model itself and does not bundle or modify Claude Code.
- It sends nothing about the user or their work anywhere: no telemetry. Its only request of its own is
  the check for its own updates, which the user is asked about first.
- It does not change the user's Claude Code settings.

## Licence

By contributing you agree that your contribution is licensed under the
[Apache License 2.0](LICENSE), like the rest of the project.
