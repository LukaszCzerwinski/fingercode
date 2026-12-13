# Security

## Reporting a problem

Please do not open a public issue for a security problem. Report it privately instead:

- through [GitHub's private vulnerability reporting](https://github.com/LukaszCzerwinski/fingercode/security/advisories/new), or
- by email to hello@onefinger.dev.

Say what the problem is, how to reproduce it and what an attacker could do with it. You will get an
answer within a few days. Once a fix is out, you are credited in the release notes unless you would
rather not be.

## Supported versions

FingerCode is in development. Fixes are made on the `master` branch and in the latest release only.

## What FingerCode has access to

It helps to know what the app can and cannot reach when judging a report:

- FingerCode runs outside the App Sandbox, as an editor and terminal must: it reads and writes files
  in the projects you open and starts the programs you ask for (`claude`, `git`, language servers,
  the scripts of your project).
- It never handles your Claude credentials. Signing in is done by Claude Code, in its own terminal.
- It has no telemetry. The one network request it makes itself is the check for its own updates: a list
  of versions from `fingercode.dev`, read after the user agreed to it. An update is installed only if the
  list and the download carry the project's EdDSA signature and the app is signed with the project's
  Developer ID (`docs/adr/0011-updates.md`).

Problems in Claude Code itself should be reported to Anthropic, not here.
