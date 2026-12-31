#!/usr/bin/env python3
"""Which names `LoomApp` lacks, per app file that imports LoomCore or LoomUI. By type and function names, not compiled.

usage: missing-names.py <Loom Sources folder> <telegram-macos checkout> <out.tsv>
"""
import collections
import pathlib
import re
import subprocess
import sys

ENGINE = ["LoomCore", "LoomUI", "LoomCoreAnimation", "LoomCoreAnimationCA", "LoomNavigation", "LoomGeometry", "LoomAtomic", "LoomGlassHosting"]
MODIFIERS = r"(?:@\w+(?:\([^)]*\))?\s+)*(?:public|open)\s+(?:(?:final|indirect|nonisolated)\s+)*"
DECL = re.compile(r"^" + MODIFIERS + r"(struct|class|enum|protocol|typealias|func|let|var)\s+([A-Za-z_]\w*)", re.M)
EXPORTED = re.compile(r"^@_exported import \w+ \w+\.(\w+)", re.M)
IMPORT = re.compile(r"(^|; *)((@testable|@_exported|@_spi\(\w+\)|public|package|internal) +)*import +((struct|class|enum|protocol|func|typealias) +)?(LoomCore|LoomUI)\b", re.M)
OWN = re.compile(r"\b(?:struct|class|enum|protocol|typealias|associatedtype)\s+([A-Z]\w*)")


def strip(text):
    text = re.sub(r"/\*.*?\*/", " ", text, flags=re.S)
    text = re.sub(r'"""(.|\n)*?"""', '""', text)
    text = re.sub(r'"(\\.|[^"\\\n])*"', '""', text)
    return re.sub(r"//.*", "", text)


def main(loom, app, out):
    loom, app = pathlib.Path(loom), pathlib.Path(app)
    engine = {}
    for module in ENGINE:
        for path in (loom / module).rglob("*.swift"):
            for kind, name in DECL.findall(path.read_text(errors="ignore")):
                if kind not in ("let", "var"):
                    engine.setdefault(name, module)
    named = set()
    for path in (loom / "LoomApp").rglob("*.swift"):
        text = path.read_text(errors="ignore")
        named.update(EXPORTED.findall(text))
        named.update(name for _, name in DECL.findall(text))
    files = subprocess.check_output(["git", "-C", app, "ls-files", "*.swift"], text=True).split("\n")
    files = [f for f in files if f and not f.startswith("packages/Loom/") and "/Tests/" not in f]
    own = collections.defaultdict(set)
    texts = {}
    for f in files:
        if not (app / f).is_file():
            continue
        text = strip((app / f).read_text(errors="ignore"))
        package = f.split("/")[1] if f.startswith("packages/") else f.split("/")[0]
        own[package].update(OWN.findall(text))
        if IMPORT.search(text):
            texts[f] = (package, text)
    rows = []
    for f, (package, text) in sorted(texts.items()):
        body = re.sub(r"^.*\bimport\b.*$", "", text, flags=re.M)
        words = set(re.findall(r"(?<![\w.])([A-Z]\w*)", body))
        words |= set(re.findall(r"(?<![\w.])(?<!func )([a-z]\w*)\(", body))
        local = own[package] | set(re.findall(r"\bfunc\s+([a-z]\w*)", body)) | set(re.findall(r"<\s*([A-Z]\w*)\s*[:>,]", body))
        local |= set(re.findall(r"\b([a-z]\w*)\s*:", body))
        missing = sorted(w for w in words if w in engine and w not in named and w not in local)
        rows.append((package, f, missing))
    with open(out, "w") as handle:
        for package, f, missing in rows:
            handle.write(f"{package}\t{f}\t{' '.join(missing)}\n")
    return rows, engine


if __name__ == "__main__":
    rows, engine = main(*sys.argv[1:4])
    two = {"LoomHost", "LoomFontWeight"}
    print("files", len(rows), "packages", len({p for p, _, _ in rows}))
    print("nothing missing", sum(not m for _, _, m in rows))
    print("freed by the two names", sum(bool(m) and set(m) <= two for _, _, m in rows))
    alone = collections.Counter(m[0] for _, _, m in rows if len(m) == 1)
    used = collections.Counter(n for _, _, m in rows for n in m)
    print("alone", " ".join(f"{n}={c}/{used[n]}" for n, c in alone.most_common(25)))
    have, left = set(two), [set(m) for _, _, m in rows if m and not set(m) <= two]
    for step in range(20):
        # the next one or two names that complete the most files
        options = collections.Counter(frozenset(m - have) for m in left if 0 < len(m - have) <= 2)
        if not options:
            break
        best = max(options, key=lambda o: (sum(m - have <= o for m in left) / len(o), -len(o), sorted(o)))
        have |= best
        freed = sum(m <= have for m in left)
        left = [m for m in left if not m <= have]
        print("step", "+".join(sorted(best)), freed)
