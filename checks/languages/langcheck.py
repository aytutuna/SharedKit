#!/usr/bin/env python3
"""Checks an app's string files against its base language and the shared language list (languages.json).

  langcheck.py --repo APP --format FORMAT --dir DIR [--file F] [--base-file F --base-name NAME [--lang-in-base CODE=NAME]] [--section KEY]
               [--base-lang en] [--wave 2] [--skip CODES] [--ignore KEY] [--exclude STEM] [--alias CODE=KIT] [--partial] [--report FILE]
  langcheck.py --compare-list FILE      how another language list differs from languages.json

Formats (the app's files stay as they are):
  json     DIR/<code>.json, one object per language; --section picks a sub-object; base is DIR/<base>.json or --base-file
           (an object whose keys are the English texts, compared as the base text)
  android  DIR/values*/strings.xml (string and plurals; translatable="false" is skipped)
  xcstrings  one or more --file catalogs, languages read from the catalog
  js       DIR/<code>.js or .ts holding LANG['code'] = {...}, I18n.add('code', {...}) or const x: T = {...}; the base
           is DIR/<base-lang> or --base-file with --base-name (const NAME = {...}); --section picks a key inside
Reports missing languages, missing and extra keys, empty texts, placeholder mismatches ({name}, %s, %1$d) and plurals
that differ in shape from the base. Exit 1 on any problem; --partial lets missing keys and languages through.
Paths are relative to --repo."""
import argparse
import json
import re
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import jsliteral

HERE = Path(__file__).resolve().parent
PLURALS = {"zero", "one", "two", "few", "many", "other"}
PLACEHOLDER = re.compile(r"\{[A-Za-z_][\w.]*\}|\{\d+\}|%(?:\d+\$)?[-+0#]*\d*(?:\.\d+)?(?:ll|l|h)?[@dfsuxXcgeEi]")
DEFAULT_ALIASES = {
    "no": "nb", "es-ES": "es", "es-MX": "es-419", "es-US": "es-419", "fr-FR": "fr", "iw": "he", "in": "id", "pt": "pt-BR",
    "zh": "zh-Hans", "zh-CN": "zh-Hans", "zh-TW": "zh-Hant", "zh-HK": "zh-Hant",
}


def is_plural(value):
    return isinstance(value, dict) and value and set(value) <= PLURALS and all(isinstance(v, str) for v in value.values())


def flatten(value, prefix=""):
    """{dotted key: str | plural dict | None}. Arrays use the index as the key part; an empty object is a key without text."""
    if isinstance(value, str) or is_plural(value):
        return {prefix: value}
    if not isinstance(value, (dict, list)):
        return {prefix: None}
    items = value.items() if isinstance(value, dict) else enumerate(value)
    out = {}
    for k, v in items:
        out.update(flatten(v, f"{prefix}.{k}" if prefix else str(k)))
    return out or {prefix: None}


def pick(table, section):
    for part in section.split(".") if section else []:
        table = table.get(part) if isinstance(table, dict) else None
    return table or {}


# adapters: each returns (base messages, {code: messages}) with messages = {key: value}

class KeyText(str):
    """A base text taken from a key; the translation may be a plural where the key is not."""


def read_json(path):
    return json.loads(path.read_text(encoding="utf-8"))


def load_json(repo, args):
    folder = repo / args.dir
    langs = {f.stem: flatten(pick(read_json(f), args.section)) for f in sorted(folder.glob("*.json"))
             if f.stem not in args.exclude and f != (repo / args.base_file if args.base_file else None)}
    if args.base_file:
        base = {k: KeyText(k) for k in read_json(repo / args.base_file)}
    else:
        base = langs.pop(args.base_lang)
    langs.pop(args.base_lang, None)
    return base, langs


def android_code(folder):
    name = folder.name[len("values-"):] if folder.name != "values" else ""
    m = re.fullmatch(r"b\+(.+)", name)
    if m:
        return m.group(1).replace("+", "-")
    return re.sub(r"-r", "-", name)


def read_android(path):
    out = {}
    for el in ET.parse(path).getroot():
        if el.get("translatable") == "false":
            continue
        name = el.get("name")
        if el.tag == "string":
            out[name] = "".join(el.itertext())
        elif el.tag == "plurals":
            out[name] = {i.get("quantity"): "".join(i.itertext()) for i in el.findall("item")}
        elif el.tag == "string-array":
            for n, i in enumerate(el.findall("item")):
                out[f"{name}.{n}"] = "".join(i.itertext())
    return out


def load_android(repo, args):
    folder = repo / args.dir
    base = read_android(folder / "values" / "strings.xml")
    langs = {}
    for f in sorted(folder.glob("values-*/strings.xml")):
        langs[android_code(f.parent)] = read_android(f)
    return base, langs


def xc_value(loc):
    if "stringUnit" in loc:
        return loc["stringUnit"].get("value", "")
    plural = loc.get("variations", {}).get("plural")
    if plural:
        return {k: v.get("stringUnit", {}).get("value", "") for k, v in plural.items()}
    return None


def load_xcstrings(repo, args):
    base, langs = {}, {}
    for name in args.file:
        catalog = read_json(repo / name)
        source = catalog.get("sourceLanguage", "en")
        for key, entry in catalog.get("strings", {}).items():
            if entry.get("shouldTranslate") is False or entry.get("extractionState") == "stale" or not key:
                continue
            locs = entry.get("localizations", {})
            tag = f"{Path(name).as_posix()}:{key}"
            base[tag] = xc_value(locs[source]) if source in locs else key
            for code, loc in locs.items():
                if code != source:
                    langs.setdefault(code, {})[tag] = xc_value(loc)
    return base, langs


LOCALE_PATTERNS = [
    r"LANG\[[^\]]*\]\s*=",
    r"LANG\.\w+\s*=",
    r"I18n\.add\(\s*[^,]+,",
    r"\bconst\s+\w+(?:\s*:\s*[\w<>.]+)?\s*=",
]


def const_pattern(name):
    return rf"\b(?:const|let|var)\s+{re.escape(name)}(?:\s*:\s*[^=]+?)?\s*="


def read_js(path, patterns, section):
    try:
        table = jsliteral.find_object(path.read_text(encoding="utf-8"), patterns)
    except jsliteral.LiteralError as err:
        raise SystemExit(f"{path}: {err}")
    if table is None:
        raise SystemExit(f"{path}: no string table found")
    return flatten(pick(table, section)) if section else flatten(table)


def load_js(repo, args):
    folder = repo / args.dir
    files = sorted(f for f in folder.iterdir() if f.suffix in (".js", ".ts") and f.stem not in args.exclude)
    if args.base_file:
        base = read_js(repo / args.base_file, [const_pattern(args.base_name)], "")
        files = [f for f in files if f != repo / args.base_file]
    else:
        base = read_js(folder / f"{args.base_lang}.js", LOCALE_PATTERNS, "")
        files = [f for f in files if f.stem != args.base_lang]
    langs = {f.stem: read_js(f, LOCALE_PATTERNS, args.section) for f in files}
    for pair in args.lang_in_base:
        code, name = pair.split("=", 1)
        langs[code] = read_js(repo / args.base_file, [const_pattern(name)], "")
    return base, langs


ADAPTERS = {"json": load_json, "android": load_android, "xcstrings": load_xcstrings, "js": load_js}


# comparison

def tokens(text):
    """Placeholders of one text; plain printf marks get the position they stand at, so %s %d equals %2$d %1$s only
    when the types sit at the same positions."""
    out, position = [], 0
    for m in PLACEHOLDER.finditer(text):
        token = m.group(0)
        if token.startswith("%"):
            numbered = re.match(r"%(\d+)\$(.*)", token)
            if numbered:
                token = f"%{numbered.group(1)}${numbered.group(2)}"
            else:
                position += 1
                token = f"%{position}${token[1:]}"
        out.append(token)
    return out


def placeholders(value):
    if isinstance(value, dict):
        return sorted({t for text in value.values() for t in tokens(text)})
    return sorted(tokens(value))


def compare(base, messages):
    problems = {"missing": [], "extra": [], "empty": [], "placeholders": [], "shape": []}
    for key, expected in base.items():
        if key not in messages:
            problems["missing"].append(key)
            continue
        got = messages[key]
        if isinstance(got, str) and not got.strip():
            problems["empty"].append(key)
            continue
        if expected is None or got is None:
            continue
        if isinstance(expected, dict) != isinstance(got, dict) and not isinstance(expected, KeyText):
            problems["shape"].append(f"{key}: plural in one, plain text in the other")
            continue
        if isinstance(got, dict):
            if "other" not in got:
                problems["shape"].append(f"{key}: plural without other")
            if any(not v.strip() for v in got.values()):
                problems["empty"].append(key)
        if isinstance(expected, KeyText) and isinstance(got, dict):
            if not set(placeholders(expected)) <= set(placeholders(got)):
                problems["placeholders"].append(f"{key}: {placeholders(expected)} vs {placeholders(got)}")
        elif placeholders(expected) != placeholders(got):
            problems["placeholders"].append(f"{key}: {placeholders(expected)} vs {placeholders(got)}")
    problems["extra"] = [k for k in messages if k not in base]
    return problems


class Languages:
    def __init__(self, rows, aliases):
        self.rows = rows
        self.aliases = {**DEFAULT_ALIASES, **aliases}
        self.index = {}
        for r in rows:
            for field in ("apple", "web", "windows"):
                self.index.setdefault(r[field].lower(), r["apple"])

    def resolve(self, code):
        code = self.aliases.get(code, code)
        return self.index.get(code.lower())


def under(repo, path):
    return Path(path) if Path(path).is_absolute() else repo / path


def run(args, out):
    repo = Path(args.repo)
    rows = json.loads(under(repo, args.languages).read_text(encoding="utf-8"))
    langs = Languages(rows, dict(a.split("=", 1) for a in args.alias))
    base, found = ADAPTERS[args.format](repo, args)
    base = {k: v for k, v in base.items() if k not in args.ignore}
    skip = set(filter(None, args.skip.split(",")))
    expected = {r["apple"] for r in rows if r["wave"] <= args.wave and r["apple"] != args.base_lang} - skip
    results, unlisted, seen = {}, [], set()
    for code, messages in sorted(found.items()):
        kit = langs.resolve(code)
        if kit is None:
            unlisted.append(code)
            continue
        seen.add(kit)
        results[code] = compare(base, messages)
    missing_langs = sorted(expected - seen)
    errors = 0
    print(f"{args.format}: {len(results)} languages checked against {args.base_lang} ({len(base)} keys)", file=out)
    if missing_langs:
        print(f"missing languages ({len(missing_langs)}): {', '.join(missing_langs)}", file=out)
        errors += 0 if args.partial else len(missing_langs)
    if unlisted:
        print(f"files with a code that is not in the list: {', '.join(unlisted)}", file=out)
    for code, p in results.items():
        counts = ", ".join(f"{len(v)} {k}" for k, v in p.items() if v)
        print(f"{code}: {counts or 'ok'}", file=out)
        for kind, items in p.items():
            for item in items[: args.examples]:
                print(f"    {kind}: {item}", file=out)
            if len(items) > args.examples:
                print(f"    {kind}: and {len(items) - args.examples} more", file=out)
            if kind != "extra":
                errors += 0 if (args.partial and kind == "missing") else len(items)
    return 1 if errors else 0


def compare_list(path, out):
    """What differs between a language list and ours, matched on the Apple code."""
    ours = {r["apple"]: r for r in json.loads((HERE / "languages.json").read_text(encoding="utf-8"))}
    theirs = {(r.get("apple") or r["code"]): r for r in json.loads(Path(path).read_text(encoding="utf-8"))}
    print(f"ours {len(ours)}, theirs {len(theirs)}", file=out)
    print("only in ours: " + ", ".join(sorted(set(ours) - set(theirs))), file=out)
    print("only in theirs: " + ", ".join(sorted(set(theirs) - set(ours))), file=out)
    shared = set(ours) & set(theirs)
    for field in sorted({k for r in theirs.values() for k in r} - {"code"}):
        if field in {k for r in ours.values() for k in r}:
            diff = [c for c in sorted(shared) if field in theirs[c] and theirs[c][field] != ours[c][field]]
            if diff:
                print(f"{field} differs for: {', '.join(diff)}", file=out)
        else:
            print(f"field only in theirs: {field}", file=out)
    print("fields only in ours: " + ", ".join(sorted({k for r in ours.values() for k in r} - {k for r in theirs.values() for k in r})), file=out)


def main(argv=None):
    ap = argparse.ArgumentParser(description="Check an app's string files")
    ap.add_argument("--repo", default=".")
    ap.add_argument("--format", choices=sorted(ADAPTERS))
    ap.add_argument("--dir", default=".")
    ap.add_argument("--file", action="append", default=[])
    ap.add_argument("--base-file")
    ap.add_argument("--base-name")
    ap.add_argument("--base-lang", default="en")
    ap.add_argument("--lang-in-base", action="append", default=[], metavar="CODE=NAME", help="another language held in --base-file")
    ap.add_argument("--section", default="")
    ap.add_argument("--wave", type=int, default=2)
    ap.add_argument("--skip", default="")
    ap.add_argument("--exclude", action="append", default=[], metavar="STEM", help="a file in --dir that is not a language")
    ap.add_argument("--ignore", action="append", default=[], metavar="KEY", help="a base key that is not a text")
    ap.add_argument("--alias", action="append", default=[])
    ap.add_argument("--languages", default=str(HERE / "languages.json"))
    ap.add_argument("--examples", type=int, default=3)
    ap.add_argument("--partial", action="store_true")
    ap.add_argument("--report")
    ap.add_argument("--compare-list")
    args = ap.parse_args(argv)
    report = under(Path(args.repo), args.report) if args.report else None
    out = open(report, "w", encoding="utf-8", newline="\n") if report else sys.stdout
    try:
        if args.compare_list:
            compare_list(args.compare_list, out)
            return 0
        if not args.format:
            ap.error("--format is required")
        if args.lang_in_base and not args.base_file:
            ap.error("--lang-in-base needs --base-file")
        if args.base_file and args.format == "js" and not args.base_name:
            ap.error("--base-file with the js format needs --base-name")
        if args.format == "xcstrings" and not args.file:
            ap.error("the xcstrings format needs --file")
        return run(args, out)
    finally:
        if args.report:
            out.close()


if __name__ == "__main__":
    sys.exit(main())
