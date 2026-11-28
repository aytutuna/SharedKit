#!/usr/bin/env python3
"""Writes THIRD-PARTY-NOTICES.txt for an app from its lock files, or with --check says whether the file is current.

  notices.py --repo APP --name "Lazy Print" [--cargo core/Cargo.toml] [--npm server] [--swift ios/Package.resolved]
             [--gradle android/gradle.lockfile] [--pins native/pins.toml] [--component onnxruntime]
             [--header FILE] [--extra FILE] [--fallback DIR] [--out FILE] [--check]

Paths are relative to --repo. The options may be repeated.
Covered: Rust (all features, normal dependencies on every target; dev and build dependencies and workspace crates left out), npm (package-lock.json, production packages,
texts from node_modules, so run `npm ci --omit=dev` first), Swift (Package.resolved; texts from .build/checkouts or
--swift-checkouts), Gradle (gradle.lockfile, release runtime classpaths only, no POM lookup, texts only from fallback folders), downloaded files
from a pins file. An optional npm package (optional, os or cpu in the lock file) is listed without text unless a
fallback has one, so the output is the same on every platform. A component with no licence text is an error: add the files to a fallback folder as <name>-<version>/ (scoped npm names use __ for /, Gradle uses
group_artifact-version)."""
import argparse
import json
import re
import subprocess
import sys
import tomllib
from pathlib import Path

HERE = Path(__file__).resolve().parent
LICENCE_FILE = re.compile(r"(LICEN[CS]E|COPYING|NOTICE|UNLICENSE)", re.I)
COMPOSED = "no licence file published"
SHIPPED_CONFIG = re.compile(r"(release\w*)?[rR]untimeClasspath")
TEST_CONFIG = re.compile(r"UnitTest|AndroidTest|Test")
UNIFFI_NOTE = "UniFFI (MPL-2.0) is used unmodified; its source is at https://github.com/mozilla/uniffi-rs."


class MissingTexts(Exception):
    pass


def read_files(folder, keep=lambda name: True):
    return [
        (f.name, f.read_text(encoding="utf-8", errors="replace"))
        for f in sorted(folder.iterdir())
        if f.is_file() and keep(f.name)
    ]


def licence_files(folder, fallbacks, key):
    files = read_files(folder, lambda n: LICENCE_FILE.match(n)) if folder and folder.is_dir() else []
    for fb in fallbacks:
        extra = fb / key
        if not files and extra.is_dir():
            files = read_files(extra, lambda n: n != "SOURCE")
            note = extra / "SOURCE"
            if note.is_file() and note.read_text(encoding="utf-8").startswith(COMPOSED):
                mark = f"[{COMPOSED}; text built from the package's SPDX id and author]"
                files = [(n, mark + "\n\n" + t) for n, t in files]
    return files


def guess_licence(files):
    text = "\n".join(t for _, t in files)
    if "Apache License" in text and "Version 2.0" in text:
        return "Apache-2.0"
    if "Permission is hereby granted, free of charge" in text:
        return "MIT"
    if "Redistribution and use in source and binary forms" in text:
        return "BSD-3-Clause" if "Neither the name" in text else "BSD-2-Clause"
    if "Permission to use, copy, modify, and/or distribute" in text:
        return "ISC"
    return "see licence text"


def cargo(manifest, fallbacks):
    def run(*args):
        return subprocess.run(["cargo", *args, "--locked", "--all-features", "--manifest-path", str(manifest)],
                              check=True, capture_output=True, text=True).stdout
    metadata = json.loads(run("metadata", "--format-version", "1"))
    # normal dependency edges on every target: dev and build dependencies do not ship
    tree = run("tree", "--workspace", "-e", "normal", "--target", "all", "--prefix", "none", "--format", "{p}")
    shipped = {m.groups() for m in re.finditer(r"^(\S+) v(\S+)", tree, re.M)}
    return cargo_from_metadata(metadata, fallbacks, shipped)


def cargo_from_metadata(metadata, fallbacks, shipped=None):
    members = set(metadata["workspace_members"])
    found = {}
    for p in metadata["packages"]:
        if p["id"] in members or (shipped is not None and (p["name"], p["version"]) not in shipped):
            continue
        files = licence_files(Path(p["manifest_path"]).parent, fallbacks, f"{p['name']}-{p['version']}")
        found[(p["name"], p["version"])] = (
            p.get("license") or "see source",
            p.get("repository") or "https://crates.io/crates/" + p["name"],
            files,
        )
    return [(n, v, lic, src, files) for (n, v), (lic, src, files) in found.items()]


def npm(folder, fallbacks):
    lock = json.loads((folder / "package-lock.json").read_text(encoding="utf-8"))
    found = {}
    for path, entry in lock.get("packages", {}).items():
        if not path or "node_modules/" not in path or entry.get("link") or entry.get("dev"):
            continue
        name = path.rsplit("node_modules/", 1)[1]
        version = entry.get("version", "")
        key = f"{name.replace('/', '__')}-{version}"
        platform = "os" in entry or "cpu" in entry or bool(entry.get("optional"))
        # an optional or platform package is only installed where npm finds it fit, so its text never comes from node_modules
        pkg_dir = None if platform else folder / path
        licence = entry.get("license")
        if not isinstance(licence, str):
            licence = None
            manifest = folder / path / "package.json"
            if not platform and manifest.is_file():
                value = json.loads(manifest.read_text(encoding="utf-8")).get("license")
                licence = value if isinstance(value, str) else (value or {}).get("type")
        files = licence_files(pkg_dir, fallbacks, key)
        if platform and not files:
            files = None
        source = f"https://www.npmjs.com/package/{name}/v/{version}"
        found[(name, version)] = (licence or guess_licence(files), source, files)
    return [(n, v, lic, src, files) for (n, v), (lic, src, files) in found.items()]


def swift(resolved, checkouts, fallbacks):
    data = json.loads(resolved.read_text(encoding="utf-8"))
    pins = data["pins"] if "pins" in data else data["object"]["pins"]
    rows = []
    for pin in pins:
        identity = pin.get("identity") or pin["package"].lower()
        location = pin.get("location") or pin["repositoryURL"]
        state = pin["state"]
        version = state.get("version") or state.get("branch") or state["revision"][:12]
        folder = None
        if checkouts and checkouts.is_dir():
            folder = next((d for d in checkouts.iterdir() if d.name.lower() == identity.lower()), None)
        files = licence_files(folder, fallbacks, f"{identity}-{version}")
        rows.append((identity, version, guess_licence(files), location, files))
    return rows


def gradle(lockfile, fallbacks):
    rows = {}
    for line in lockfile.read_text(encoding="utf-8").splitlines():
        if not line or line.startswith("#") or line.startswith("empty="):
            continue
        coords, _, configs = line.partition("=")
        if not any(SHIPPED_CONFIG.fullmatch(c) and not TEST_CONFIG.search(c) for c in configs.split(",")):
            continue
        group, artifact, version = coords.split(":")[:3]
        files = licence_files(None, fallbacks, f"{group}_{artifact}-{version}")
        rows[(f"{group}:{artifact}", version)] = (
            guess_licence(files),
            f"https://central.sonatype.com/artifact/{group}/{artifact}/{version}",
            files,
        )
    return [(n, v, lic, src, files) for (n, v), (lic, src, files) in rows.items()]


def pin_rows(pins_text):
    rows = []
    for pin in tomllib.loads(pins_text).get("pin", []):
        if "url" in pin:
            rows.append((pin["name"], pin.get("version", ""), pin["licence"], pin.get("upstream", pin["url"])))
    return sorted(rows)


def component_text(name, pins_text):
    text = (HERE / "components" / f"{name}.txt").read_text(encoding="utf-8")
    pins = {p["name"]: p for p in tomllib.loads(pins_text).get("pin", [])}

    def fill(m):
        return str(pins[m.group(1)][m.group(2)])

    def attach(m):
        version = pins[m.group(1)]["version"]
        return (HERE / "components" / "files" / f"{m.group(2)}-{version}.txt").read_text(encoding="utf-8").strip(chr(10))

    text = re.sub(r"\{\{pin:([\w.-]+):(\w+)\}\}", fill, text)
    return re.sub(r"\{\{file:([\w.-]+):(\w+)\}\}", attach, text).rstrip(chr(10))


def text_sections(components):
    shared = {}
    for name, version, _, _, files in components:
        for _, text in files or []:
            body = text.replace("\r\n", "\n").strip("\n")
            if body.strip():
                shared.setdefault(body, set()).add(f"{name} {version}")
    return sorted(((sorted(users), body) for body, users in shared.items()), key=lambda e: (e[0], e[1]))


def render(name, groups, header="", pins_text="", components=(), extra=""):
    lines = [f"Third-party components of {name}", ""]
    if header.strip():
        lines += [header.strip("\n"), ""]
    lines += [
        "The components below keep their own licences; the licence files found in each component's source are copied at the end.",
        "",
    ]
    if any(n == "uniffi" for rows in groups.values() for n, *_ in rows):
        lines += [UNIFFI_NOTE, ""]
    for title, rows in groups.items():
        if rows:
            lines += [title, ""]
            for n, v, lic, src, files in sorted(rows, key=lambda r: (r[0], r[1])):
                note = "\n  (optional package: licence text not copied)" if files is None else ""
                lines.append(f"{n} {v}".rstrip() + f"\n  {lic}\n  {src}{note}")
            lines.append("")
    if pins_text and pin_rows(pins_text):
        lines += ["Downloaded files", ""]
        for n, v, lic, src in pin_rows(pins_text):
            lines.append(f"{n} {v}".rstrip() + f"\n  {lic}\n  {src}")
        lines.append("")
    native = [component_text(c, pins_text) for c in components] + ([extra.strip("\n")] if extra.strip() else [])
    if native:
        lines += ["Native components", ""] + ["\n\n".join(native), ""]
    everyone = [row for rows in groups.values() for row in rows]
    sections = text_sections(everyone)
    if sections:
        lines += ["Licence texts", ""]
        for users, body in sections:
            lines += ["=" * 78, "Used by: " + ", ".join(users), "=" * 78, body, ""]
    return "\n".join(lines).rstrip("\n") + "\n"


def under(root, path):
    return Path(path) if Path(path).is_absolute() else root / path


def collect(args, root):
    fallbacks = [under(root, f) for f in args.fallback] + [HERE / "licences"]
    groups = {}
    groups["Rust crates"] = [r for m in args.cargo for r in cargo(root / m, fallbacks)]
    groups["npm packages"] = [r for d in args.npm for r in npm(root / d, fallbacks)]
    checkouts = under(root, args.swift_checkouts) if args.swift_checkouts else root / ".build" / "checkouts"
    groups["Swift packages"] = [r for f in args.swift for r in swift(root / f, checkouts, fallbacks)]
    groups["Gradle libraries"] = [r for f in args.gradle for r in gradle(root / f, fallbacks)]
    missing = sorted(f"{n} {v}" for rows in groups.values() for n, v, _, _, files in rows if files == [])
    if missing:
        raise MissingTexts("no licence text for " + ", ".join(missing) + ": add the files to a fallback folder as <name>-<version>/")
    return groups


def main(argv=None):
    ap = argparse.ArgumentParser(description="Write or check THIRD-PARTY-NOTICES.txt")
    ap.add_argument("--repo", dest="root", default=".")
    ap.add_argument("--name", required=True)
    ap.add_argument("--cargo", action="append", default=[], help="Cargo.toml of a workspace")
    ap.add_argument("--npm", action="append", default=[], help="folder with package-lock.json")
    ap.add_argument("--swift", action="append", default=[], help="Package.resolved")
    ap.add_argument("--swift-checkouts", help="folder of SwiftPM checkouts (default <repo>/.build/checkouts)")
    ap.add_argument("--gradle", action="append", default=[], help="gradle.lockfile")
    ap.add_argument("--pins", help="native pins file")
    ap.add_argument("--component", action="append", default=[], help="shared text from components/ (needs --pins)")
    ap.add_argument("--header", help="text file put before the generic paragraph")
    ap.add_argument("--extra", help="hand-written text file for the native components section")
    ap.add_argument("--fallback", action="append", default=[], help="folder of <name>-<version>/ licence files")
    ap.add_argument("--out", help="file to write or check (default <repo>/THIRD-PARTY-NOTICES.txt)")
    ap.add_argument("--check", action="store_true")
    args = ap.parse_args(argv)
    if args.component and not args.pins:
        ap.error("--component needs --pins (the shared texts take their versions from it)")
    for name in args.component:
        if not (HERE / "components" / f"{name}.txt").is_file():
            ap.error(f"no shared component text named {name}")
    root = Path(args.root).resolve()
    try:
        groups = collect(args, root)
    except MissingTexts as err:
        print(err, file=sys.stderr)
        return 1
    read = lambda p: under(root, p).read_text(encoding="utf-8") if p else ""
    text = render(args.name, groups, read(args.header), read(args.pins), args.component, read(args.extra))
    target = under(root, args.out) if args.out else root / "THIRD-PARTY-NOTICES.txt"
    if args.check:
        if not target.exists() or target.read_text(encoding="utf-8") != text:
            print(f"{target.name} is out of date: run notices.py without --check", file=sys.stderr)
            return 1
        print(f"{target.name} is current")
        return 0
    target.write_text(text, encoding="utf-8", newline="\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
