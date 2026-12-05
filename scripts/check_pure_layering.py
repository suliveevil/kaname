import json
import os
import re
import sys

# Keeps the pure layer's five directories honest.
#
# `Kaname/Core/Pure` is one Swift module, so the compiler enforces nothing between the
# groups the tree is now divided into: a file under `Keys/` can reference a type under
# `Search/` and the build stays green. This script measures those crossings and holds them
# to a baseline, so a crossing that already exists stays visible and a new one fails CI.
# The direction rule is deliberately not "A may never reference B": the layer has a
# 44-file strongly connected component (see deliverables/pure-target-split-analysis), so
# forbidding crossings outright would fail on the code as it stands. What this pins is
# that the count may only go down, which is the same shape as scripts/code-metrics.py.
#
# The measurement is approximate in the same direction as the analysis it came from: type
# names are matched as identifiers with comments and string literals stripped, so a name
# that appears only in prose is not counted, while a same-named type declared in two files
# is attributed to both. It over-counts coupling rather than under-counting it, which is
# the safe direction for a ratchet.

ROOT = sys.argv[1].rstrip("/") if len(sys.argv) > 1 else "."
PURE = os.path.join(ROOT, "Kaname", "Core", "Pure")
BASELINE = os.path.join(ROOT, "scripts", "pure-layering-baseline.json")
GROUPS = ["Keys", "Panel", "Search", "Config", "Support"]

DECL = re.compile(
    r"^(?:@\w+(?:\([^)]*\))?\s+)*"
    r"(?:public\s+|internal\s+|private\s+|fileprivate\s+|open\s+|final\s+|nonisolated\s+)*"
    r"(?:struct|enum|class|actor|protocol|typealias|extension)\s+([A-Z]\w*)",
    re.MULTILINE,
)
IDENT = re.compile(r"\b[A-Z]\w*\b")


def strip_noise(src):
    """Comments and string literals carry type names that are not references."""
    out = []
    i, n = 0, len(src)
    while i < n:
        two = src[i:i + 2]
        if two == "//":
            j = src.find("\n", i)
            j = n if j < 0 else j
            out.append("\n" * src.count("\n", i, j))
            i = j
            continue
        if two == "/*":
            j = src.find("*/", i + 2)
            j = n if j < 0 else j + 2
            out.append("\n" * src.count("\n", i, j))
            i = j
            continue
        if src[i] == '"':
            j = i + 1
            while j < n:
                if src[j] == "\\":
                    j += 2
                    continue
                if src[j] == '"':
                    j += 1
                    break
                j += 1
            out.append("\n" * src.count("\n", i, j))
            i = j
            continue
        out.append(src[i])
        i += 1
    return "".join(out)


def group_of(relpath):
    parts = relpath.split(os.sep)
    return parts[0] if len(parts) > 1 else None


def collect():
    files = {}
    ungrouped = []
    for dirpath, _, names in os.walk(PURE):
        for name in sorted(names):
            if not name.endswith(".swift"):
                continue
            path = os.path.join(dirpath, name)
            rel = os.path.relpath(path, PURE)
            group = group_of(rel)
            if group not in GROUPS:
                ungrouped.append(rel)
                continue
            with open(path, encoding="utf-8") as handle:
                files[rel] = (group, strip_noise(handle.read()))
    return files, ungrouped


def measure():
    files, ungrouped = collect()
    owners = {}
    for rel, (_, source) in files.items():
        for type_name in DECL.findall(source):
            owners.setdefault(type_name, set()).add(rel)

    pairs = {}
    for rel, (group, source) in files.items():
        for type_name in set(IDENT.findall(source)):
            for other in owners.get(type_name, ()):
                if other == rel:
                    continue
                other_group = files[other][0]
                if other_group == group:
                    continue
                key = f"{group}->{other_group}"
                pairs.setdefault(key, set()).add((rel, other))
    counts = {key: len(value) for key, value in pairs.items()}
    return counts, ungrouped


def main():
    flags = sys.argv[2:]
    counts, ungrouped = measure()

    if "--json" in flags:
        print(json.dumps({"crossings": counts, "ungrouped": ungrouped}, indent=2, sort_keys=True))
        return 0

    if "--update-baseline" in flags:
        with open(BASELINE, "w", encoding="utf-8") as handle:
            json.dump(counts, handle, indent=2, sort_keys=True)
            handle.write("\n")
        print(f"wrote {BASELINE}")
        return 0

    failures = []
    if ungrouped:
        failures.append(
            "files outside the five groups: " + ", ".join(sorted(ungrouped))
        )

    if "--check" in flags:
        with open(BASELINE, encoding="utf-8") as handle:
            baseline = json.load(handle)
        for key in sorted(set(counts) | set(baseline)):
            now, was = counts.get(key, 0), baseline.get(key, 0)
            if now > was:
                failures.append(f"{key}: {was} -> {now} file pair(s) cross this way (may only go down)")
            elif now < was:
                print(f"note: {key} went down {was} -> {now}; run --update-baseline to record it")

    for failure in failures:
        print(f"error: {failure}")
    if not failures:
        total = sum(counts.values())
        print(f"pure layering: {total} crossing file pair(s), none worse than the baseline")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
