#!/usr/bin/env python3
"""Collects the licences of everything linked into the app into App/Resources/Acknowledgements.json.

Run after changing a dependency: `make acknowledgements`. It reads the package checkouts of the last
build (build/SourcePackages/checkouts) and the pinned versions in Package.resolved (project.yml for the
packages the app itself adds), and fails if a linked package has no licence file, so a new dependency cannot ship without its licence.
"""
import json
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
CHECKOUTS = ROOT / "build" / "SourcePackages" / "checkouts"
RESOLVED = ROOT / "Packages" / "FingerCodeKit" / "Package.resolved"
PROJECT = ROOT / "project.yml"
# Packages whose code is in the app. Build tools and test-only packages are left out.
LINKED = [
    "SwiftTerm", "CodeEditTextView", "TextStory", "Rearrange", "swift-collections", "swift-tree-sitter",
    "tree-sitter", "tree-sitter-swift", "tree-sitter-typescript", "tree-sitter-javascript",
    "tree-sitter-python", "tree-sitter-json", "tree-sitter-markdown", "tree-sitter-html", "tree-sitter-css",
    "tree-sitter-php", "tree-sitter-xml", "tree-sitter-yaml", "tree-sitter-bash", "tree-sitter-java",
    "tree-sitter-kotlin", "Sparkle",
]


def main():
    pins = {}
    for pin in json.loads(RESOLVED.read_text())["pins"]:
        name = pin["location"].rstrip("/").removesuffix(".git").split("/")[-1]
        pins[name.lower()] = (pin["location"].removesuffix(".git"), pin["state"].get("version", ""))
    # Packages of the app target are pinned in project.yml: `url:` followed by `exactVersion:`.
    for url, version in re.findall(r"url: (\S+)\n\s+exactVersion: (\S+)", PROJECT.read_text()):
        pins[url.rstrip("/").split("/")[-1].lower()] = (url, version)
    entries = []
    for name in LINKED:
        folder = CHECKOUTS / name
        licences = sorted(p for p in folder.iterdir() if p.name.lower().startswith(("license", "licence")))
        if not licences:
            sys.exit(f"{name}: no licence file in {folder}")
        url, version = pins.get(name.lower(), ("", ""))
        entries.append({"name": name, "version": version, "url": url, "licence": licences[0].read_text().strip()})
    font = ROOT / "Packages" / "FingerCodeKit" / "Sources" / "EditorKit" / "Fonts" / "OFL.txt"
    entries.append({
        "name": "JetBrains Mono", "version": "2.304", "url": "https://github.com/JetBrains/JetBrainsMono",
        "licence": font.read_text().strip(),
    })
    entries.sort(key=lambda entry: entry["name"].lower())
    out = ROOT / "App" / "Resources" / "Acknowledgements.json"
    out.write_text(json.dumps(entries, indent=2, ensure_ascii=False) + "\n")
    print(f"{len(entries)} licences written to {out.relative_to(ROOT)}")


main()
