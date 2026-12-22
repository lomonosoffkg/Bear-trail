#!/usr/bin/env python3
"""Prepare a pinned SEO candidate in a new local directory. Never deploys."""
import argparse
import hashlib
import json
from pathlib import Path
import shutil
import subprocess

PLAN = json.loads(Path(__file__).with_name("production-rebase-2026-12-22.json").read_text(encoding="utf-8"))

def blob(data):
    return hashlib.sha1(b"blob " + str(len(data)).encode() + b"\0" + data).hexdigest()

def require(ok, message):
    if not ok:
        raise SystemExit(message)

def apply(data, before, after):
    require(blob(data) == before, "Unexpected source HTML Git blob")
    text = data.decode("utf-8")
    for edit in PLAN["edits"]:
        require(bool(edit["old"]) and text.count(edit["old"]) == 1, "Missing or ambiguous rebase anchor")
        text = text.replace(edit["old"], edit["new"], 1)
    output = text.encode("utf-8")
    require(blob(output) == after, "Unexpected result HTML Git blob")
    return output

def payloads():
    files = {}
    allowed = {"public/assets/rental-seo.css", "public/en/index.html", "public/robots.txt", "public/sitemap.xml"}
    require(set(PLAN["files"]) == allowed, "Unexpected release file list")
    for path, record in PLAN["files"].items():
        data = record["content"].encode("utf-8")
        require(blob(data) == record["after"], "Release payload hash mismatch: " + path)
        files[path] = data
    return files

def git(repo, *args):
    return subprocess.check_output(["git", "-C", str(repo), *args], text=True).strip()

def prepare(repo, output):
    repo = repo.resolve(strict=True)
    output = output.resolve()
    require(not output.exists() and repo not in output.parents and output != repo,
            "Use a new output directory outside the source checkout")
    require(git(repo, "rev-parse", "HEAD") == PLAN["production_commit"], "Production HEAD changed")
    require(not git(repo, "status", "--porcelain"), "Source checkout must be clean")
    public = repo / "public"
    require(public.is_dir() and not public.is_symlink() and not any(p.is_symlink() for p in public.rglob("*")), "Unexpected symlink")
    index = apply((public / "index.html").read_bytes(), PLAN["production_index_blob"], PLAN["rebased_index_blob"])
    require(blob((public / "_headers").read_bytes()) == PLAN["production_headers_blob"], "Headers changed")
    files = payloads()
    for path, data in files.items():
        src = repo / path
        expected = PLAN["files"][path]["before"]
        require((not src.exists()) if expected is None else (src.is_file() and blob(src.read_bytes()) == expected), "Unexpected input: " + path)
    # No source changes, no network, no git write, no deployment.
    output.mkdir(parents=True, exist_ok=False)
    shutil.copytree(public, output / "public")
    (output / "public/index.html").write_bytes(index)
    for path, data in files.items():
        dest = output / path
        dest.parent.mkdir(parents=True, exist_ok=True)
        dest.write_bytes(data)
    print("BT_REBASED_SEO_PREPARED:", PLAN["rebased_index_blob"], "(not deployed)")

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--self-test", type=Path, help="original, pinned 8a6ee1a HTML fixture")
    parser.add_argument("repo", nargs="?", type=Path)
    parser.add_argument("output", nargs="?", type=Path)
    args = parser.parse_args()
    if args.self_test is not None:
        require(args.repo is None and args.output is None, "Self-test only")
        apply(args.self_test.read_bytes(), PLAN["legacy_input_blob"], PLAN["legacy_output_blob"])
        payloads()
        print("BT_REBASE_LEGACY_ANCHORS_PASS: prior fixture and four payload hashes; not the current production checkout")
    else:
        require(args.repo is not None and args.output is not None, "Supply production checkout and new output directory")
        prepare(args.repo, args.output)

if __name__ == "__main__":
    main()
