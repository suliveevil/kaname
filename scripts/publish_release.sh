#!/usr/bin/env bash
#
# Publishes the GitHub release for the current MARKETING_VERSION.
# Requires the GitHub CLI to be authenticated:  gh auth login
#
#   ./scripts/publish_release.sh
#   ./scripts/publish_release.sh --prerelease
#
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

VERSION="$(sed -n 's/.*MARKETING_VERSION = \(.*\);/\1/p' Kaname.xcodeproj/project.pbxproj | head -1)"
TAG="v${VERSION}"
DMG="build/Kaname-${VERSION}.dmg"
NOTES="docs/en/releases/${TAG}.md"
HEAD_COMMIT="$(git rev-parse HEAD)"
TAG_COMMIT="$(git rev-parse --verify "$TAG^{}" 2>/dev/null || true)"

if ! gh auth status >/dev/null 2>&1; then
    echo "error: GitHub CLI is not authenticated. Run: gh auth login" >&2
    exit 1
fi

# STATUS is what AGENTS.md tells anyone to read before deciding whether something is verified,
# and a release commit has to name its own tag there. Publishing a tag STATUS does not name
# would ship a release whose own verification record points at the previous build.
for pair in "docs/zh-CN/STATUS.md:代码 HEAD：\`${TAG}\`" "docs/en/STATUS.md:Code HEAD: \`${TAG}\`"; do
    STATUS_FILE="${pair%%:*}"
    STATUS_LINE="${pair#*:}"
    if ! grep -qF "$STATUS_LINE" "$STATUS_FILE"; then
        echo "error: $STATUS_FILE does not record $TAG" >&2
        echo "       re-run every check in its table, then:" >&2
        echo "       python3 scripts/update_status.py . --tag $TAG --verified" >&2
        exit 1
    fi
done

# A DMG that merely exists is not a DMG for *this* commit: the version number is what names
# the file, so an unchanged version after a fix would publish the previous build under the
# new tag. `build_release.sh` stamps its output with the version and the commit it was built
# from; anything else — no stamp, an older commit, a dirty tree — rebuilds first.
STAMP="$ROOT/build/.release-stamp"
EXPECTED="$(printf '%s %s' "$VERSION" "$HEAD_COMMIT")"
STAMPED="$(cat "$STAMP" 2>/dev/null || true)"
if [ ! -f "$DMG" ] || [ "$STAMPED" != "$EXPECTED" ]; then
    echo "==> $DMG is missing or stale (stamp: ${STAMPED:-none}, expected: $EXPECTED); rebuilding"
    ./scripts/build_release.sh
    STAMPED="$(cat "$STAMP" 2>/dev/null || true)"
    if [ "$STAMPED" != "$EXPECTED" ]; then
        echo "warning: the fresh DMG is stamped '$STAMPED' rather than '$EXPECTED' (uncommitted changes?); publishing it as $TAG" >&2
    fi
fi

# The notes are a per-release file when one exists (a hand-written body), and otherwise the
# commits since the previous tag. Hand-written bodies are the normal case for a release that
# shipped notes — docs/*/releases/<tag>.md exists for every version from v2.2.0 on — so the
# generated body is the fallback for a release published without them, not a failure.
# The merged record of user-visible changes is the root CHANGELOG.md; docs/*/RELEASES.md is the
# product description and upgrade notes and carries no per-version entries.
if [ ! -f "$NOTES" ]; then
    # On a retry the current tag already points at HEAD. Describe its parent so the
    # generated notes still cover this release instead of producing "changes since itself".
    if [ -n "$TAG_COMMIT" ]; then
        PREVIOUS="$(git describe --tags --abbrev=0 "$TAG^" 2>/dev/null || true)"
    else
        PREVIOUS="$(git describe --tags --abbrev=0 HEAD 2>/dev/null || true)"
    fi
    NOTES="$(mktemp -t kaname-release-notes)"
    trap 'rm -f "$NOTES"' EXIT
    {
        echo "Kaname ${VERSION}"
        echo
        if [ -n "$PREVIOUS" ]; then
            echo "## Changes since ${PREVIOUS}"
            git log --no-merges --pretty='- %s' "${PREVIOUS}..HEAD"
        else
            # No tag can reach HEAD (a squashed history, or the first release): the last 20
            # subjects are a better body than the entire history.
            echo "## Changes"
            git log --no-merges --pretty='- %s' -n 20
        fi
        echo
        echo "Full record: https://github.com/suliveevil/kaname/blob/main/CHANGELOG.md"
    } > "$NOTES"
    echo "==> No hand-written notes for $TAG; generated them from the commits"
fi

if [ -n "$TAG_COMMIT" ]; then
    if [ "$TAG_COMMIT" != "$HEAD_COMMIT" ]; then
        echo "error: tag $TAG points at $TAG_COMMIT, but the DMG was built from $HEAD_COMMIT" >&2
        echo "       Move or recreate the tag deliberately before publishing." >&2
        exit 1
    fi
    echo "==> Tag $TAG already exists locally and points at HEAD"
else
    git tag -a "$TAG" -m "Kaname $VERSION"
fi

# Repositories cloned over HTTPS need a credential helper; fall back to SSH.
git push origin "$TAG" 2>/dev/null || git push git@github.com:suliveevil/kaname.git "$TAG"

ARGS=(release create "$TAG" "$DMG" --repo suliveevil/kaname --title "Kaname $VERSION" --notes-file "$NOTES")
if [ "${1:-}" = "--prerelease" ]; then
    ARGS+=(--prerelease)
fi

# `gh` picks a repo from the git remotes and can land on the Voltline/Kaname remote when
# one exists; releases belong to the Kaname repository, so the script pins it. The .sha256
# sidecar is what README tells users to verify against, and `release create` uploads only
# the DMG.
gh "${ARGS[@]}"
gh release upload "$TAG" "$DMG.sha256" --repo suliveevil/kaname

# --- Homebrew cask ------------------------------------------------------------
# The cask points at the release asset, so the tap commit must come *after* both
# uploads: pushing it first makes every `brew install` a 404 until the asset lands.
# The rendered cask goes to build/kaname.rb; Distribution/kaname.rb stays a template
# so a tag never depends on a file that has to be edited after the tag is made.
if [ ! -f "$DMG.sha256" ]; then
    echo "error: $DMG.sha256 is missing; cannot render the cask" >&2
    exit 1
fi
SHA256="$(awk '{print $1}' "$DMG.sha256")"
case "$SHA256" in
    *[!0-9a-fA-F]*|"") echo "error: $DMG.sha256 does not contain a hex digest" >&2; exit 1 ;;
esac
if [ "${#SHA256}" -ne 64 ]; then
    echo "error: digest in $DMG.sha256 is ${#SHA256} characters, expected 64" >&2
    exit 1
fi

CASK_SRC="$ROOT/Distribution/kaname.rb"
CASK_OUT="$ROOT/build/kaname.rb"
if [ ! -f "$CASK_SRC" ]; then
    echo "error: cask template not found: $CASK_SRC" >&2
    exit 1
fi
mkdir -p "$ROOT/build"
# The template carries a block of notes that would be wrong in the tap ("this file is a
# template and must never be pushed"): it is stripped here rather than kept in a file that
# is *only* read inside this repository.
sed -e "s|__VERSION__|$VERSION|g" -e "s|__SHA256__|$SHA256|g" \
    -e '/^# TEMPLATE-ONLY-BEGIN$/,/^# TEMPLATE-ONLY-END$/d' "$CASK_SRC" > "$CASK_OUT"
if grep -q '__VERSION__\|__SHA256__' "$CASK_OUT"; then
    echo "error: rendering $CASK_OUT left a placeholder in place" >&2
    exit 1
fi
if grep -q 'TEMPLATE-ONLY' "$CASK_OUT"; then
    echo "error: rendering $CASK_OUT left a template-only block in place" >&2
    exit 1
fi
echo "==> Rendered cask: $CASK_OUT (version $VERSION, sha256 $SHA256)"

if [ -n "${KANAME_TAP_DIR:-}" ]; then
    TAP="$(cd "$KANAME_TAP_DIR" && pwd)"
    if [ ! -d "$TAP/.git" ]; then
        echo "error: KANAME_TAP_DIR is not a git checkout: $TAP" >&2
        exit 1
    fi
    mkdir -p "$TAP/Casks"
    cp "$CASK_OUT" "$TAP/Casks/kaname.rb"
    git -C "$TAP" add Casks/kaname.rb
    if git -C "$TAP" diff --cached --quiet; then
        echo "==> Tap already has kaname $VERSION; nothing to commit"
    else
        git -C "$TAP" commit -m "kaname $VERSION"
        git -C "$TAP" push
        echo "==> Tap updated: $TAP"
    fi
else
    echo "    KANAME_TAP_DIR is not set; no tap was pushed."
    echo "    After the release asset is live, copy build/kaname.rb to"
    echo "    <tap>/Casks/kaname.rb, commit and push it. Verify with:"
    echo "    brew audit --cask --strict suliveevil/tap/kaname"
fi
