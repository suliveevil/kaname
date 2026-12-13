#!/usr/bin/env bash
#
# Regenerates the README screenshots from the app's built-in preview fixture.
#
#   ./scripts/capture_screenshots.sh              # rewrite docs/images/*.png
#   ./scripts/capture_screenshots.sh --verify     # generate, check, write nothing
#   KANAME_APP=/path/to/Kaname.app ./scripts/capture_screenshots.sh
#
# The fixture (`KANAME_PREVIEW=<mode>`) drives the app into a named state, waits for it to
# settle and writes `<mode>-<n>.png` plus a JSON frame description to $KANAME_SHOTS_DIR.
# This script maps those to the filenames the README links to.
#
# It quits any running Kaname first: two instances fight over the same window server state,
# and the second one refuses to start (the crash sentinel reports a live instance).
#
# --verify exists for CI. It proves the fixture still produces a usable image for every mode
# without touching the repository — the screenshots themselves stay a deliberate local step,
# because `search` is not byte-stable between runs and committing it from CI would produce a
# diff on every run that says nothing about the code.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP="${KANAME_APP:-/Applications/Kaname.app}"
BINARY="$APP/Contents/MacOS/Kaname"
# The fixture writes here unless `KANAME_PREVIEW_OUT` redirects it, and this script does not
# redirect it: `/tmp/kaname-shots` is where the local screenshot workflow has always read from.
SHOTS="/tmp/kaname-shots"
OUT="$ROOT/docs/images"

VERIFY=0
if [ "${1:-}" = "--verify" ]; then
    VERIFY=1
fi

# mode:README filename. `overlay.png` is the two-card layout (the app's menu items beside the
# system hotkeys), which is the `overlay-system` fixture rather than the single-card `panel`.
MODES=(
    "overlay-system:overlay.png"
    "overlay-narrow:overlay-narrow.png"
    "overlay-latch:overlay-latch.png"
    "overlay-held:overlay-held.png"
    "overlay-noshortcut:overlay-noshortcut.png"
    "search:search.png"
    "settings:settings.png"
    "permissions:permissions.png"
)

# The fixture waits 1.2 s after building the state, then writes. Waiting for the JSON sidecar
# rather than sleeping a fixed amount keeps this honest on a slow machine: the sidecar is
# written after the PNG, so its presence means the image is on disk.
TIMEOUT_TICKS=150
POLL=0.2

if [ ! -x "$BINARY" ]; then
    echo "error: no Kaname binary at $BINARY" >&2
    echo "       Build and install one, or point KANAME_APP at a build." >&2
    exit 1
fi

if [ "$VERIFY" -eq 0 ]; then
    mkdir -p "$OUT"
fi

quit_running() {
    # SIGTERM first: it reaches the app's clean shutdown path (`TerminationSignal`), which
    # deletes the crash sentinel on the way out.
    pkill -x Kaname 2>/dev/null || true
    # The sentinel check rejects a second instance, so a still-running app means no screenshot.
    for _ in $(seq 1 25); do
        pgrep -x Kaname >/dev/null 2>&1 || return 0
        sleep 0.2
    done
    # A build older than `TerminationSignal`, or a shell that handed the app a blocked mask,
    # can leave an instance that ignores SIGTERM. SIGKILL cannot be caught or blocked, so this
    # is the only remaining way to get a screenshot — and a stale sentinel is cheaper than a
    # run that fails after five seconds of waiting.
    pkill -9 -x Kaname 2>/dev/null || true
    for _ in $(seq 1 10); do
        pgrep -x Kaname >/dev/null 2>&1 || return 0
        sleep 0.2
    done
    echo "error: a Kaname instance is still running and would block the fixture" >&2
    exit 1
}

failures=0
for entry in "${MODES[@]}"; do
    mode="${entry%%:*}"
    target="${entry##*:}"

    quit_running
    rm -rf "$SHOTS"

    KANAME_PREVIEW="$mode" "$BINARY" >/dev/null 2>&1 &
    # `disown` so the later pkill does not make the shell print "Terminated: 15" for a job we
    # killed on purpose; that line would be the only thing a reader sees in --verify output.
    disown $! 2>/dev/null || true

    sidecar="$SHOTS/$mode-0.json"
    waited=0
    while [ ! -f "$sidecar" ]; do
        if [ "$waited" -ge "$TIMEOUT_TICKS" ]; then
            break
        fi
        sleep "$POLL"
        waited=$((waited + 1))
    done

    quit_running

    png="$SHOTS/$mode-0.png"
    if [ ! -f "$png" ]; then
        echo "error: $mode produced no screenshot (looked for $png)" >&2
        failures=$((failures + 1))
        continue
    fi

    size="$(stat -f%z "$png" 2>/dev/null || stat -c%s "$png")"
    # A window that rendered as a blank or near-blank surface is a fixture failure, not a
    # screenshot: the smallest real one in this set is around 90 KB.
    if [ "$size" -lt 20000 ]; then
        echo "error: $mode produced a $size-byte image, which is too small to be a real window" >&2
        failures=$((failures + 1))
        continue
    fi

    if [ "$VERIFY" -eq 1 ]; then
        echo "ok: $mode -> $target ($size bytes)"
    else
        cp "$png" "$OUT/$target"
        echo "wrote docs/images/$target from $mode ($size bytes)"
    fi
done

if [ "$failures" -gt 0 ]; then
    echo "error: $failures of ${#MODES[@]} modes failed" >&2
    exit 1
fi

if [ "$VERIFY" -eq 1 ]; then
    echo "all ${#MODES[@]} preview modes produced a usable screenshot"
fi
