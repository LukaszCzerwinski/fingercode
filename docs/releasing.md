# Releasing

What a release is made of, and the order that keeps installed copies safe. Why it works this way is in
`docs/adr/0011-updates.md`.

Needed once on the Mac that makes releases: a "Developer ID Application" certificate, a `notarytool`
keychain profile, and Sparkle's EdDSA key in the login keychain (`generate_keys`; its public half is
`SUPublicEDKey` in `project.yml`). Keep a copy of the key somewhere safe outside the Mac:
`build/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_keys -x <file>`. Never commit it.

1. In `project.yml`, raise `MARKETING_VERSION` (what people read) and `CURRENT_PROJECT_VERSION` (what
   Sparkle compares; always by at least one).
2. Write `docs/releases/<version>.md`: what changed, in plain Markdown. The update window shows it, and it
   becomes the text of the GitHub release.
3. `SIGN_IDENTITY="Developer ID Application: …" NOTARY_PROFILE=… make dist` builds, signs and notarises
   `dist/FingerCode-<version>.dmg`.
4. `make appcast` writes `dist/appcast.xml`: the live feed plus this version, signed. macOS asks before
   the key is used. Do not edit the file afterwards.
5. Commit, tag `v<version>`, push.
6. Publish both files in one release, with the command `make appcast` printed:
   `gh release create v<version> dist/FingerCode-<version>.dmg dist/appcast.xml …`.
   From that moment installed copies are offered the update: `https://fingercode.dev/appcast.xml`
   redirects to `appcast.xml` of the latest release. A release without `appcast.xml` would break the
   feed until the next one, and a pre-release is never "latest". GitHub took about a minute to point
   "latest" at the new release when 0.2.0 was published; until then the feed answers 404.
7. Update the website's release facts (`src/site.ts` in its repository).

To take a release back, delete it or mark it as a pre-release: the feed then follows the release before.
