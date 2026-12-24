#!/usr/bin/env python3
"""Stops a push that would make something private public. The same file in every public repository.

    git config core.hooksPath .githooks              once per clone: runs it before each push
    git config checkpublic.private <private.json>    where the private list is, outside the repository

    .githooks/check-public.py --tree                 checks every file at HEAD, for a first publication
    .githooks/check-public.py --items <terrain.sqlite> <items.tsv>
                                                     writes the list of WaniKani items to look for

It reads every commit the remote does not have, not only the last: a line taken out again later is
still public. In each it checks the added lines, the file names, the message and the author for

- `private`: the patterns and file names in the private list (addresses, host names, test plans);
- `file`: databases, keys and settings files, whatever the list says;
- `address`: a private network address;
- `wanikani`: a WaniKani item's id beside its characters.

Without the private list it refuses, so a clone that was never set up cannot push by mistake.

What it cannot see: pull request and issue text, pictures, WaniKani's meanings or mnemonics quoted
without an id, and anything about David's study that is only words. Read those yourself.

private.json: {"patterns": [{"name": "the sink's host", "regex": "..."}], "files": ["*test-plan.json"],
"items": "items.tsv"}, its paths relative to itself. `.githooks/allow.json` lists what is known to be
fine: [{"file": "test/x.json", "rule": "wanikani", "why": "..."}].
"""

import fnmatch
import json
import os
import re
import sqlite3
import subprocess
import sys
from pathlib import Path

FILES = ("*.sqlite", "*.sqlite-*", "*.sqlite.gz", "*.db", "*.p8", "*.p12", "*.pem", "*.mobileprovision",
         ".env", "*/.env", "*Local.xcconfig")
ADDRESS = re.compile(r"(?<![\d.])(?:10\.\d{1,3}|192\.168|172\.(?:1[6-9]|2\d|3[01]))\.\d{1,3}\.\d{1,3}(?![\d.])")
NUMBER = re.compile(r"(?<![\w.])\d{3,5}(?![\w.]*\w)")
NEAR = 60  # characters either side of an id in which its item's characters count as beside it
EMPTY = "0" * 40


class Problem(Exception):
    """The check could not be made, so nothing may be pushed."""


def git(*args):
    done = subprocess.run(("git", "-c", "core.quotepath=off", *args), capture_output=True)
    if done.returncode:
        raise Problem(f"git {' '.join(args)}: {done.stderr.decode(errors='replace').strip()}")
    return done.stdout.decode("utf-8", errors="replace")


class Rules:
    def __init__(self, private, allowed=()):
        self.patterns, self.files, self.items = [], [], {}
        path = Path(private)
        try:
            listed = json.loads(path.read_text(encoding="utf-8"))
            for p in listed["patterns"]:
                self.patterns.append((p["name"], re.compile(p["regex"], re.IGNORECASE)))
            self.files = list(listed.get("files", ()))
            for line in (path.parent / listed["items"]).read_text(encoding="utf-8").splitlines():
                number, characters = line.split("\t")
                self.items[number] = characters
        except (OSError, ValueError, KeyError, TypeError, re.error) as error:
            raise Problem(f"the private list {path} cannot be read: {error}") from error
        if not self.patterns or not self.items:
            raise Problem(f"the private list {path} has no patterns or no items")
        self.allowed = [(a["file"], a["rule"]) for a in allowed]

    def allows(self, file, rule):
        return any(rule == r and fnmatch.fnmatchcase(file, f) for f, r in self.allowed)

    def name(self, file):
        """What is wrong with a file being there at all: (rule, what)."""
        found = [("file", f"{glob} is never published") for glob in FILES if fnmatch.fnmatch(file, glob)]
        found += [("private", "a private file") for glob in self.files if fnmatch.fnmatch(file, glob)]
        found += [("private", name) for name, regex in self.patterns if regex.search(file)]
        return [f for f in found if not self.allows(file, f[0])]

    def text(self, text, file=""):
        """What is wrong with some text: (rule, what). It never repeats what a private pattern found."""
        found = [("private", name) for name, regex in self.patterns if regex.search(text)]
        if ADDRESS.search(text):
            found.append(("address", "a private network address"))
        beside = {}
        for m in NUMBER.finditer(text):
            characters = self.items.get(m[0])
            if characters and characters in text[max(0, m.start() - NEAR):m.end() + NEAR]:
                beside.setdefault(m[0], None)
        if beside:
            some = ", ".join(list(beside)[:5])
            found.append(("wanikani", f"{len(beside)} WaniKani ids beside their characters: {some}"))
        return [f for f in found if not self.allows(file, f[0])]


def added(diff):
    """{file: its added lines} from a diff with no context, plain or combined."""
    lines, file, columns, header = {}, None, 1, True
    for line in diff.split("\n"):
        if line.startswith("diff --"):
            file, header = None, True
        elif header and line.startswith("+++ "):
            name = line[4:].rstrip("\t").strip('"')
            file = None if name == "/dev/null" else name[2:]
        elif line.startswith("@@"):
            header = False
            columns = len(line) - len(line.lstrip("@")) - 1
        elif not header and file and "+" in line[:columns] and "-" not in line[:columns]:
            lines.setdefault(file, []).append(line[columns:])
    return {name: "\n".join(body) for name, body in lines.items()}


def check_commit(rules, sha):
    message = git("show", "-s", "--format=%an <%ae>%n%cn <%ce>%n%B", sha)
    found = [(sha[:10], "its message or author", *f) for f in rules.text(message)]
    names = git("diff-tree", "--root", "--no-commit-id", "--name-only", "--no-renames", "--diff-filter=AM", "-r", "-c", "-z", sha)
    for file in filter(None, names.split("\0")):
        found += [(sha[:10], file, *f) for f in rules.name(file)]
    diff = git("diff-tree", "--root", "--no-commit-id", "--no-renames", "--no-ext-diff", "--no-textconv",
               "--src-prefix=a/", "--dst-prefix=b/", "-r", "--cc", "-U0", "-p", sha)
    for file, text in added(diff).items():
        found += [(sha[:10], file, *f) for f in rules.text(text, file)]
    return found


def check_tree(rules, rev="HEAD"):
    found = []
    for entry in filter(None, git("ls-tree", "-r", "-z", rev).split("\0")):
        info, file = entry.split("\t", 1)
        _, kind, sha = info.split()
        found += [(rev, file, *f) for f in rules.name(file)]
        if kind == "blob":
            text = git("cat-file", "blob", sha)
            if "\0" not in text[:8000]:
                found += [(rev, file, *f) for f in rules.text(text, file)]
    return found


def pushed(remote, updates):
    """The commits a push would add to `remote`, oldest first. `updates`: the hook's own lines."""
    commits = {}
    for line in updates:
        if not line.strip():
            continue
        _, local, _, there = line.split()
        if local == EMPTY:  # a branch being deleted
            continue
        known = [f"--remotes={remote}"]
        if there != EMPTY and subprocess.run(("git", "cat-file", "-e", there), capture_output=True).returncode == 0:
            known.append(there)
        for sha in git("rev-list", "--reverse", local, "--not", *known).split():
            commits[sha] = None
    return list(commits)


def rules():
    top = Path(git("rev-parse", "--show-toplevel").strip())
    done = subprocess.run(("git", "config", "--type=path", "checkpublic.private"), capture_output=True, text=True)
    private = done.stdout.strip()
    if not private:
        raise Problem("no private list is set: git config checkpublic.private <private.json>")
    if Path(private).resolve().is_relative_to(top.resolve()):
        raise Problem("the private list is inside this repository: move it out")
    allow = top / ".githooks" / "allow.json"
    try:
        allowed = json.loads(allow.read_text(encoding="utf-8")) if allow.exists() else []
        return Rules(private, allowed)
    except (ValueError, KeyError) as error:
        raise Problem(f"{allow} cannot be read: {error}") from error


def write_items(terrain, out):
    db = sqlite3.connect(f"file:{Path(terrain).resolve()}?mode=ro", uri=True)
    rows = db.execute("SELECT id, characters FROM subject WHERE id > 99 AND characters IS NOT NULL ORDER BY id").fetchall()
    db.close()
    Path(out).write_text("".join(f"{i}\t{c}\n" for i, c in rows), encoding="utf-8")
    print(f"{len(rows)} items written to {out}")


def main(argv):
    if argv[:1] == ["--items"] and len(argv) == 3:
        write_items(*argv[1:])
        return 0
    try:
        os.chdir(git("rev-parse", "--show-toplevel").rstrip("\n"))  # git lists only the folder it runs in
        if argv == ["--tree"]:
            found, what = check_tree(rules()), "HEAD"
        elif len(argv) == 2 and not argv[0].startswith("--"):  # git's own: <remote> <url>
            commits = pushed(argv[0], sys.stdin)
            listed = rules()
            found = [f for sha in commits for f in check_commit(listed, sha)]
            what = f"{len(commits)} commit{'' if len(commits) == 1 else 's'}"
        else:
            print(__doc__, file=sys.stderr)
            return 2
    except Problem as problem:
        print(f"check-public: {problem}\nNothing was pushed.", file=sys.stderr)
        return 1
    for where, file, rule, what_found in found:
        print(f"{where}  {file}: [{rule}] {what_found}", file=sys.stderr)
    if found:
        print(f"check-public: {len(found)} found in {what}. Nothing was pushed.", file=sys.stderr)
        return 1
    print(f"check-public: {what} checked, nothing private found.", file=sys.stderr)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
