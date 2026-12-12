# ADR 0003: Minimum supported Claude Code version

## Context
FingerCode needs reliable session status from more than one channel, because settings hooks alone miss
user interrupts and API errors (see `docs/DECISIONS.md` items 1–2).

## Decision
- Minimum: **2.1.295**, the first version with exec-form async hooks, `claude agents --json` with `waitingFor`,
  and OSC 7501 terminal status reporting.
- Recommended: **2.1.333+** (adds the mod `session.state` event). Mods themselves need 2.1.287.
- Below the minimum the app shows a warning and still runs sessions as a plain terminal; bridge-dependent
  features are disabled.

## Consequences
The version gate is `CLIVersion.minimum` in ClaudeBridge (`CLI/CLIVersion.swift`), applied by
`CLICompatibility` and `AppModel.sessionBridge` (since 2026-12-10; see ADR 0009). Each time the minimum is raised, the official
VS Code extension of that version is re-checked for IDE protocol drift.
