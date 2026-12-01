#!/usr/bin/env python3
"""Fails when the docs advertise a BarShelf release that is not the current one.

The repo once shipped a README promising "the current v0.1.4 build is Developer
ID signed, notarized, and stapled" while the newest release — and the cask, and
every other doc — was v0.1.3. Anyone following the README looked for an asset
that did not exist, and anyone running that unreleased build was told forever
that they were up to date.

`RELEASED_VERSION` is the source of truth here: `scripts/release.sh` writes it
only after a notarized public release exists, so whatever it says is genuinely
downloadable. Every `vX.Y.Z` reference in the user-facing docs has to match it.

It replaced a Homebrew cask that lived in this repo and served the same purpose.
That cask turned out to be a second copy of one in Open330/homebrew-tap, and the
two drifted three releases apart — a user who installed from the tap was told by
the app to run `brew upgrade`, and brew told them they were already current. The
tap is the only cask now; its own `sync-upstream` workflow (in
Open330/homebrew-tap) keeps it in step with the release, and `scripts/verify-release.sh` fails if it ever falls behind again.

Run directly, or via CI. Exits non-zero with the offending file:line.
"""
from __future__ import annotations

import io
import json
import pathlib
import re
import subprocess
import sys
import zipfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
RELEASED = ROOT / "RELEASED_VERSION"
# Files that tell a user which build to download.
CHECKED = ["README.md", "docs/INSTALL.md", "site/index.html"]

# The version this tree is *becoming*, which is a different thing from the
# version that is currently downloadable. It is written in three places and
# nothing kept them in sync: a stale CLI constant (0.1.4 against an app already
# at 0.2.0) surfaced only when `release.sh` refused to package the release.
BUILD_SCRIPT = ROOT / "scripts" / "build_app.sh"
CLI_SOURCE = ROOT / "Sources" / "BarShelfCLI" / "BarShelfKit" / "BarShelfMain.swift"
NOTES = ROOT / "RELEASE_NOTES.md"
LEGACY_GALLERY_TAG = "v0.7.45"
LEGACY_PACKAGE_URL = "https://raw.githubusercontent.com/Open330/barshelf/main/registry/packages"

APP_VERSION = re.compile(r"^APP_VERSION=\$\{APP_VERSION:-([0-9][^}]*)\}", re.MULTILINE)
CLI_VERSION = re.compile(r'public static let version = "([^"]+)"')
NOTES_VERSION = re.compile(r"^#\s*BarShelf\s+([0-9][0-9A-Za-z.\-]*)", re.MULTILINE)

# Only "vX.Y.Z" — the form used to name a release. Bare numbers are left alone
# so macOS/Swift versions and shell examples do not trip the check.
#
# Deliberately not `\bv...\b`. A trailing `\b` needs a non-word character
# after the version, and Korean is word characters to `re`: "v0.2.1은" has no
# boundary after the 1, so every version carrying a Korean particle was
# invisible to this check. Most of this project's docs are Korean, and one such
# line had been advertising a superseded release on the live site.
DOC_VERSION = re.compile(r"(?<![\w.])v(\d+\.\d+\.\d+)(?!\d)")

# Other projects' versions that legitimately appear in these docs. Adding to
# this list should be a deliberate edit, not something that quietly passes —
# that is the whole point of failing on an unrecognized version.
EXTERNAL_VERSIONS: list[str] = []


def is_external(line: str, version: str) -> bool:
    return any(
        phrase.endswith(f"v{version}") and phrase in line
        for phrase in EXTERNAL_VERSIONS
    )


def main() -> int:
    if not RELEASED.exists():
        print(f"error: {RELEASED.name} is missing", file=sys.stderr)
        return 1
    current = RELEASED.read_text().strip()
    if not re.fullmatch(r"\d+\.\d+\.\d+", current):
        print(f"error: {RELEASED.name} does not hold a version: {current!r}", file=sys.stderr)
        return 1

    problems: list[str] = []
    for name in CHECKED:
        path = ROOT / name
        if not path.exists():
            problems.append(f"{name}: missing")
            continue
        for number, line in enumerate(path.read_text().splitlines(), start=1):
            for found in DOC_VERSION.findall(line):
                if found != current and not is_external(line, found):
                    problems.append(
                        f"{name}:{number}: advertises v{found}, "
                        f"but the current release is v{current}"
                    )

    development_problems = check_development_version()
    widget_problems = check_widget_versions(current) + check_registry_versions()
    registry_problems = check_legacy_registry()

    if problems or development_problems or widget_problems or registry_problems:
        print("error: version references are out of sync", file=sys.stderr)
        for problem in problems + development_problems + widget_problems + registry_problems:
            print(f"  {problem}", file=sys.stderr)
        if problems:
            print(
                "\nThe docs advertise a build that is not the current release:"
                "\neither cut it (see docs/RELEASING.md) or correct the docs.",
                file=sys.stderr,
            )
        if development_problems:
            print(
                "\nThe app, the CLI and the release notes have to agree on the"
                "\nversion this tree builds, or release.sh refuses to package it.",
                file=sys.stderr,
            )
        if widget_problems:
            print(
                "\nA widget whose version does not move with its files is a"
                "\nchange that reaches nobody: the app replaces an installed"
                "\nwidget only when the bundled copy declares a newer version,"
                "\nand the gallery offers an update only when the registry"
                "\ndoes. Bump `version` in the widget's widget.json and copy it"
                "\ninto registry/preview.json.",
                file=sys.stderr,
            )
        return 1

    print(f"ok: docs advertise v{current}, the released build")
    return 0


def check_development_version() -> list[str]:
    """The app, the CLI and the release notes must agree on the next version."""
    found: dict[str, str | None] = {}
    for label, path, pattern in [
        ("scripts/build_app.sh (APP_VERSION)", BUILD_SCRIPT, APP_VERSION),
        ("Sources/BarShelfCLI/BarShelfKit/BarShelfMain.swift", CLI_SOURCE, CLI_VERSION),
        ("RELEASE_NOTES.md", NOTES, NOTES_VERSION),
    ]:
        if not path.exists():
            found[label] = None
            continue
        match = pattern.search(path.read_text())
        found[label] = match.group(1) if match else None

    missing = [label for label, value in found.items() if value is None]
    if missing:
        return [f"{label}: no version found" for label in missing]

    distinct = set(found.values())
    if len(distinct) == 1:
        print(f"ok: this tree builds v{distinct.pop()} consistently")
        return []
    return ["in-development version disagrees:"] + [
        f"  {label}: {value}" for label, value in found.items()
    ]


def check_registry_versions() -> list[str]:
    """Check the source catalog against the widgets and host it ships with."""
    path = "registry/preview.json"
    index = ROOT / path
    if not index.exists():
        return [f"{path}: missing"]
    entries = json.loads(index.read_text()).get("widgets", [])
    build = APP_VERSION.search(BUILD_SCRIPT.read_text())

    problems = check_catalog_host(path, entries, build[1]) if build else []
    checked = 0
    for entry in entries:
        bundled = (entry.get("install") or {}).get("bundled")
        if not bundled:
            continue  # installed from a URL — the archive carries its version
        manifest = ROOT / "widgets" / bundled / "widget.json"
        if not manifest.exists():
            problems.append(
                f"{path}: {entry.get('id')} installs bundled "
                f"\"{bundled}\", which is not in widgets/"
            )
            continue
        checked += 1
        widget = json.loads(manifest.read_text())
        for key in ("id", "version", "minHostVersion"):
            if entry.get(key) != widget.get(key):
                problems.append(
                    f"{path}: {entry.get('id')} {key} is {entry.get(key)}, "
                    f"widgets/{bundled} declares {widget.get(key)}"
                )
    if not problems:
        print(f"ok: {checked} bundled registry entries match their widgets")
    return problems


def check_catalog_host(path: str, entries: list[dict], host: str) -> list[str]:
    host_version = re.match(r"(\d+)\.(\d+)\.(\d+)(.*)", host)
    if not host_version:
        return [f"{path}: cannot compare catalog requirements with host {host}"]
    major, minor, patch, suffix = host_version.groups()
    host_order = (int(major), int(minor), int(patch), not suffix)
    problems = []
    seen: set[str] = set()
    for entry in entries:
        widget_id = entry["id"]
        if widget_id in seen:
            problems.append(f"{path}: duplicate widget id {widget_id}")
        seen.add(widget_id)
        required = entry.get("minHostVersion")
        if required is None:
            continue
        if not re.fullmatch(r"\d+\.\d+\.\d+", required):
            problems.append(f"{path}: {widget_id} has invalid minHostVersion {required}")
        elif (*map(int, required.split(".")), True) > host_order:
            problems.append(f"{path}: {widget_id} requires {required}, newer than host {host}")
    return problems


def check_legacy_registry() -> list[str]:
    """The old URL must remain compatible with the last apps hardcoded to it."""
    path = "registry/index.json"
    tag = LEGACY_GALLERY_TAG
    index = ROOT / path
    if not index.exists():
        return [f"{path}: missing"]
    entries = json.loads(index.read_text())["widgets"]
    problems = check_catalog_host(path, entries, tag.removeprefix("v"))

    release = subprocess.run(
        ["git", "show", f"{tag}:{path}"], cwd=ROOT, capture_output=True
    )
    if release.returncode:
        return problems + [f"{path}: fetch the {tag} tag to verify legacy packages"]
    bundled = {entry["id"]: entry for entry in entries if entry["install"].get("bundled")}
    archived = subprocess.run(
        ["git", "archive", "--format=zip", tag, "widgets"], cwd=ROOT,
        capture_output=True, check=True,
    )
    with zipfile.ZipFile(io.BytesIO(archived.stdout)) as tree:
        for entry in json.loads(release.stdout)["widgets"]:
            slug = entry["install"].get("bundled")
            if not slug:
                continue
            widget_id = entry["id"]
            actual = bundled.pop(widget_id, None)
            entry["install"]["archiveURL"] = f"{LEGACY_PACKAGE_URL}/{tag}/{slug}.mbw"
            if "readme" in entry:
                entry["readme"] = entry["readme"].replace(
                    "https://github.com/Open330/barshelf/blob/main/",
                    f"https://github.com/Open330/barshelf/blob/{tag}/",
                )
            if "screenshot" in entry:
                entry["screenshot"] = entry["screenshot"].replace(
                    "https://raw.githubusercontent.com/Open330/barshelf/main/assets/",
                    f"https://raw.githubusercontent.com/Open330/barshelf/{tag}/assets/",
                )
            if actual != entry:
                problems.append(f"{path}: {widget_id} must match its {tag} entry and archive URL")

            prefix = f"widgets/{slug}/"
            manifest = json.loads(tree.read(f"{prefix}widget.json"))
            for key in ("id", "version", "minHostVersion"):
                if entry.get(key) != manifest.get(key):
                    problems.append(f"{path}: {widget_id} {key} differs from its {tag} manifest")
            package = f"registry/packages/{tag}/{slug}.mbw"
            expected = {
                name.removeprefix(prefix): tree.read(name) for name in tree.namelist()
                if name.startswith(prefix) and not name.endswith("/")
            }
            try:
                with zipfile.ZipFile(ROOT / package) as published:
                    if sorted(published.namelist()) != sorted(expected) or any(
                        published.read(name) != data for name, data in expected.items()
                    ):
                        problems.append(f"{package}: must contain exactly the {tag} widget files")
            except (OSError, zipfile.BadZipFile) as error:
                problems.append(f"{package}: {error}")
    if bundled:
        problems.append(f"{path}: unexpected bundled entries for {tag}: {', '.join(sorted(bundled))}")
    if not problems:
        print(f"ok: legacy registry and fallback packages match {tag}")
    return problems


def check_widget_versions(released: str) -> list[str]:
    """A changed widget has to declare a new version, or the change is inert.

    Widget behaviour is data. The app refreshes an installed widget from its
    own bundle only when the bundled copy declares a *newer* version, so a
    fix to `workflow.json` that forgets `version` ships in the release and
    then reaches nobody — which is exactly how the Sensors widget spent a day
    showing a decimal on one Mac that had been "updated" twice.
    """
    tag = f"v{released}"
    if subprocess.run(
        ["git", "rev-parse", "--verify", "--quiet", f"{tag}^{{commit}}"],
        cwd=ROOT, capture_output=True,
    ).returncode != 0:
        # Shallow clone or a tree without tags: nothing to compare against.
        print(f"skip: no {tag} tag to compare widget versions against")
        return []

    # Against the working tree, not HEAD: the version lives in a file this
    # check reads from disk, so comparing commits would pass a tree whose
    # widget.json was edited back down after the commit.
    changed = subprocess.run(
        ["git", "diff", "--name-only", tag, "--", "widgets/"],
        cwd=ROOT, capture_output=True, text=True, check=True,
    ).stdout.split()
    # A README is documentation, not behaviour: the app never reads it, and
    # bumping a version for one would reinstall every copy for no change.
    names = sorted({
        pathlib.PurePosixPath(path).parts[1]
        for path in changed
        if len(pathlib.PurePosixPath(path).parts) > 2
        and pathlib.PurePosixPath(path).name != "README.md"
    })
    if not names:
        print("ok: no widget changed since the last release")
        return []

    problems: list[str] = []
    checked = 0
    for name in names:
        manifest = ROOT / "widgets" / name / "widget.json"
        if not manifest.exists():
            continue  # removed widget
        released_manifest = subprocess.run(
            ["git", "show", f"{tag}:widgets/{name}/widget.json"],
            cwd=ROOT, capture_output=True, text=True,
        )
        if released_manifest.returncode != 0:
            continue  # new widget — any version is a first version
        checked += 1
        before = json.loads(released_manifest.stdout).get("version")
        after = json.loads(manifest.read_text()).get("version")
        if after is None:
            problems.append(f"widgets/{name}/widget.json: no version declared")
        elif before == after:
            problems.append(
                f"widgets/{name}: files changed since {tag} but version is "
                f"still {after}"
            )
    if not problems and checked:
        print(f"ok: {checked} changed widget(s) declare a new version")
    return problems


if __name__ == "__main__":
    sys.exit(main())
