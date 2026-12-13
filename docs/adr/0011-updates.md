# 0011: Updates of FingerCode itself

Status: accepted (2026-12-13)

## Context

Version 0.1.0 had no way to learn about a newer version: an update meant looking at the releases page and
dragging a new disk image into Applications. The owner asked for automatic updates.

Two things the app says about itself stand against it. "It makes no network requests of its own" and "It
does not install anything by itself" were both true without exception, and an updater asks a server for a
list of versions and replaces the app.

What was looked at (2026-12-13):

- Sparkle 2.10.1, the usual updater of Mac apps outside the App Store: MIT, a Swift package with a binary
  framework, needs macOS 12. It checks a feed (an "appcast"), shows what is new, downloads, checks an
  EdDSA signature and Apple's code signature, replaces the app and starts it again. Since 2.7.3 it can
  check the signature before a download is unpacked, and since 2.9 the feed itself can be signed. It sends
  a system profile only when asked to (`SUEnableSystemProfiling`, off by default).
- Writing it ourselves: fetching a list is little work; replacing a running, signed app safely is not, and
  mistakes there are security holes.
- The Mac App Store: FingerCode runs outside the sandbox, as a terminal and editor must.

## Decision

1. **Sparkle 2.10.1 with its standard window**, pinned exactly like the other packages. It is linked by the
   app target only (`project.yml`), since `FingerCodeKit` has no interface.
2. **The user is asked first.** `SUEnableAutomaticChecks` is left unset, so no request is made until the
   user answers Sparkle's question on the second launch, or chooses Check for Updates. After a yes the
   feed is read once a day. Installing without asking is a second choice, off until the user turns it on.
   Both are in Settings › General and shown in Settings › Privacy.
3. **What a check sends**: one GET for the feed. It carries what any request does (the address it comes
   from) and a User-Agent with the versions of FingerCode and Sparkle. No system profile, no identifier.
4. **The feed is `https://fingercode.dev/appcast.xml`**, an address of ours that is baked into every copy.
   Today the site answers it with a redirect to `appcast.xml` of the latest GitHub release, so a release
   is published in one place, and the feed can move without stranding installed copies.
5. **Three signatures.** The disk image is signed with a Developer ID and notarised, as before. It is also
   signed with an EdDSA key whose public half is in `Info.plist` (`SUPublicEDKey`) and checked before the
   image is opened (`SUVerifyUpdateBeforeExtraction`). The feed, with the release notes inside it, is
   signed with the same key (`SURequireSignedFeed`), so whoever serves the feed cannot change what an
   update says or where it comes from. The private key is in the owner's login keychain and nowhere else.
6. **The update is the disk image people download**, not a second archive, and there are no delta updates:
   the image is about 15 MB, and one file per release keeps publishing to one upload.
7. **A development build does not update.** The updater is not started in a debug build, and not in a
   build without `SUFeedURL`.
8. **Builds signed ad hoc turn library validation off** (`App/AdHoc.entitlements`). Without a team, the
   hardened runtime refuses to load Sparkle's framework and the app does not start; this was seen on the
   first build with Sparkle. `Tools/dist.sh` signs a Developer ID build without the entitlement.

## Consequences

- "No network requests of its own" becomes "one, for its own updates, after you agreed". The README,
  SECURITY.md, CONTRIBUTING.md and Settings › Privacy say so. Telemetry stays out.
- Each release needs a higher `CURRENT_PROJECT_VERSION`: Sparkle compares build numbers, not the version
  people read. `Tools/appcast.sh` refuses a build number that is not above the newest in the feed.
- The feed must not be edited by hand: a changed feed fails its signature and the app ignores it.
- Losing the private key does not end updates but makes the next one harder: Sparkle accepts a new key
  when the update is signed with the same Developer ID, which the disk image is. Keep a copy of the key
  outside the Mac (`generate_keys -x <file>`), and never in a repository.
- 0.1.0 has no updater. Whoever has it installs 0.2.0, the first version with updates, by hand, once.
- Quitting for an update goes through the same questions as any quit: sessions that are working and
  unsaved files are asked about first.
- A fork that is distributed needs its own feed and key, as it needs its own name and icon.

Checked on 2026-12-13 with builds signed ad hoc and Sparkle's own command-line updater against a local
feed: 0.1.0 (1) was replaced by a 0.1.1 (2) made by `Tools/appcast.sh`; an image changed after signing, a
feed changed after signing and a feed signed with another key were each refused; a second release was
added to an existing feed. A build signed with the Developer ID started with Sparkle loaded.

After 0.2.0 was published the same day: a copy with build number 1 and the real key was updated from
`https://fingercode.dev/appcast.xml` to the notarised 0.2.0 (2) by the command-line updater. Not checked:
the update window itself in the app (`docs/manual-tests.md`), which needs a release after 0.2.0.
