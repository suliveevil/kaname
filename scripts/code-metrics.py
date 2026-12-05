import json, os, re, sys, glob
from collections import defaultdict

# One script, two trees: every number in the review's metrics table comes from here, so a
# column is only ever compared with a column measured the same way.
# Counting rule: strip comments first (see review section 5) and count app + tests together.


def strip_comments(src):
    out = []
    i, n = 0, len(src)
    while i < n:
        if src[i:i + 3] == '"""':
            j = src.find('"""', i + 3)
            j = n if j < 0 else j + 3
            out.append('\n' * src.count('\n', i, j)); i = j; continue
        if src[i:i + 2] == '//':
            j = src.find('\n', i)
            j = n if j < 0 else j
            out.append('\n' * src.count('\n', i, j)); i = j; continue
        if src[i:i + 2] == '/*':
            j = src.find('*/', i + 2)
            j = n if j < 0 else j + 2
            out.append('\n' * src.count('\n', i, j)); i = j; continue
        out.append(src[i]); i += 1
    return ''.join(out)


root = sys.argv[1].rstrip('/')
app = sorted(glob.glob(root + '/Kaname/**/*.swift', recursive=True))
tst = sorted(glob.glob(root + '/Tests/**/*.swift', recursive=True))
core = sorted(glob.glob(root + '/Kaname/Core/**/*.swift', recursive=True))
allf = app + tst


def nlines(fs):
    return sum(len(open(f).read().splitlines()) for f in fs)


def count(pat, fs=allf):
    rx = re.compile(pat)
    return sum(len(rx.findall(strip_comments(open(f).read()))) for f in fs)


def long_funcs(fs):
    out = []
    for f in fs:
        lines = strip_comments(open(f).read()).split('\n')
        start = None
        depth = 0
        for idx, l in enumerate(lines):
            if start is None and re.match(
                    r'\s*(?:@\w+\s+)*(?:public |private |fileprivate |internal |open )*'
                    r'(?:nonisolated |static |final |override |mutating |required )*func\b', l):
                start = idx; depth = 0
            if start is not None:
                depth += l.count('{') - l.count('}')
                if depth <= 0 and '{' in '\n'.join(lines[start:idx + 1]):
                    if idx - start + 1 > 80:
                        out.append((idx - start + 1, f.replace(root + '/', '')))
                    start = None
    return out


def dup_blocks(fs, N=5):
    def meaningful(b):
        ls = [l.strip() for l in b]
        return all(ls) and len(set(ls)) >= 3 and sum(1 for l in ls if len(l) >= 20) >= 2
    seen = defaultdict(set)
    for f in fs:
        ls = [l.rstrip() for l in strip_comments(open(f).read()).split('\n')]
        for i in range(len(ls) - N + 1):
            b = ls[i:i + N]
            if meaningful(b):
                seen['\n'.join(b)].add(f)
    return sum(1 for v in seen.values() if len(v) > 1)


mx = max(app, key=lambda f: len(open(f).read().splitlines()))
lf = long_funcs(allf)

PATTERNS = [
    # `\b` matters: without it, `monitorRetry?.cancel()` matches the bare `try?` inside the
    # identifier. `try? await Task.sleep(...)` is counted separately because it discards
    # cancellation, not an error -- it is not what P0-4 is about.
    ("try?", r'\btry\?'),
    ("try? (swallowing a real error)", r'\btry\?(?!\s*await\s+Task\.sleep)'),
    ("try? await Task.sleep", r'\btry\?\s*await\s+Task\.sleep'),
    ("try!", r'try!'),
    ("MainActor.assumeIsolated", r'MainActor\.assumeIsolated'),
    ("@unchecked Sendable", r'@unchecked\s+Sendable'),
    ("nonisolated(unsafe)", r'nonisolated\(unsafe\)'),
    ("unsafeBitCast", r'unsafeBitCast'),
    ("unsafeDowncast", r'unsafeDowncast'),
    ("ObservableObject", r'ObservableObject'),
    ("@Observable", r'@Observable\b'),
    (".contentShape", r'\.contentShape'),
    (".frame(width|height", r'\.frame\((?:width|height)'),
    ("lock()", r'\.lock\(\)'),
    ("unlock()", r'\.unlock\(\)'),
]

# Metrics that may only go down. Each one is a place where the compiler stops helping and a
# reader has to: a function too long to hold in the head, a block copied between two files, an
# isolation or unwrap the type system was asked to trust instead of prove.
RATCHETED = [
    "functions_over_80_lines",
    "core_duplicate_blocks",
    "try!",
    "MainActor.assumeIsolated",
    "@unchecked Sendable",
    "nonisolated(unsafe)",
    "unsafeDowncast",
]

counts = {name: count(pat) for name, pat in PATTERNS}
metrics = {
    "app_files": len(app),
    "app_lines": nlines(app),
    "test_files": len(tst),
    "test_lines": nlines(tst),
    "core_files": len(core),
    "functions_over_80_lines": len(lf),
    "max_file_lines": len(open(mx).read().splitlines()),
    "core_duplicate_blocks": dup_blocks(core),
    "counts": counts,
}

flags = sys.argv[2:]
baseline_path = os.path.join(root, "scripts", "code-metrics-baseline.json")


def ratcheted_values():
    """Every ratcheted metric as one flat name -> number map."""
    return {key: counts.get(key, metrics.get(key)) for key in RATCHETED}


if "--json" in flags:
    print(json.dumps(metrics, indent=2, sort_keys=True))
elif "--update-baseline" in flags:
    with open(baseline_path, "w", encoding="utf-8") as handle:
        json.dump(ratcheted_values(), handle, indent=2, sort_keys=True)
        handle.write("\n")
    print(f"wrote {baseline_path}")
elif "--check" in flags:
    with open(baseline_path, encoding="utf-8") as handle:
        baseline = json.load(handle)
    failures = []
    for key, now in ratcheted_values().items():
        was = baseline.get(key)
        if was is None:
            failures.append(f"{key}: missing from the baseline -- run --update-baseline")
        elif now > was:
            failures.append(f"{key}: {was} -> {now} (may only go down)")
    for failure in failures:
        print(f"error: {failure}")
    if not failures:
        print("code metrics: no ratcheted metric got worse")
    sys.exit(1 if failures else 0)
else:
    print(f"root                  : {root}")
    print(f"app files / lines     : {len(app)} / {metrics['app_lines']}")
    print(f"test files / lines    : {len(tst)} / {metrics['test_lines']}")
    print(f"Core files            : {len(core)}")
    print(f"functions >80 lines   : {len(lf)}  {sorted(lf, reverse=True)}")
    print(f"max file              : {mx.replace(root + '/', '')} {metrics['max_file_lines']}")
    print(f"Core dup >=5-line blk : {metrics['core_duplicate_blocks']}")
    for name, _ in PATTERNS:
        print(f"{name:24s}: {counts[name]}")
