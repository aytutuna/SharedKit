#!/usr/bin/env python3
"""Prints the shared deny.toml with an app's own git sources allowed, for an app that depends on a git repository.
Usage: merge_deny.py [--deny deny.toml] URL [URL ...] > deny.merged.toml"""
import argparse
import sys
import tomllib
from pathlib import Path

HERE = Path(__file__).resolve().parent


def merge(text, urls):
    if not urls:
        return text
    entries = ", ".join('"%s"' % u for u in urls)
    merged = text.rstrip("\n") + "\nallow-git = [%s]\n" % entries
    tomllib.loads(merged)
    return merged


def main(argv=None):
    ap = argparse.ArgumentParser()
    ap.add_argument("--deny", default=str(HERE / "deny.toml"))
    ap.add_argument("url", nargs="*")
    args = ap.parse_args(argv)
    sys.stdout.write(merge(Path(args.deny).read_text(encoding="utf-8"), args.url))
    return 0


if __name__ == "__main__":
    sys.exit(main())
