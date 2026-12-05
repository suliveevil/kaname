#!/usr/bin/env bash
#
# Builds a Release .app, signs it (Developer ID, stable Kaname Local, or ad-hoc),
# optionally notarizes it, and packages a DMG under build/.
#
# Usage:
#   ./scripts/build_release.sh
#   KANAME_SIGN_IDENTITY="Developer ID Application: Name (TEAMID)" ./scripts/build_release.sh
#   KANAME_NOTARY_PROFILE="kaname-notary" ./scripts/build_release.sh   # requires notarytool credentials
#   KANAME_SKIP_DMG=1 ./scripts/build_release.sh                        # app only

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

if ! command -v xcodebuild >/dev/null 2>&1; then
    echo "error: xcodebuild not found. Install Xcode and run: sudo xcode-select -s /Applications/Xcode.app" >&2
    exit 1
fi
# xcodebuild refuses to run when xcode-select points at the Command Line Tools.
# Fall back to an installed Xcode (stable, then beta) instead of failing.
if ! xcodebuild -version >/dev/null 2>&1; then
    for candidate in /Applications/Xcode.app /Applications/Xcode-beta.app; do
        if [ -d "$candidate/Contents/Developer" ]; then
            export DEVELOPER_DIR="$candidate/Contents/Developer"
            break
        fi
    done
fi
if ! xcodebuild -version >/dev/null 2>&1; then
    echo "error: xcodebuild requires full Xcode (Command Line Tools are not enough)." >&2
    echo "       sudo xcode-select -s /Applications/Xcode.app" >&2
    exit 1
fi

VERSION="$(sed -n 's/.*MARKETING_VERSION = \(.*\);/\1/p' Kaname.xcodeproj/project.pbxproj | head -1)"
BUILD_DIR="$ROOT/build"
DERIVED="$BUILD_DIR/DerivedData"
APP="$DERIVED/Build/Products/Release/Kaname.app"

echo "==> Building Kaname ${VERSION} (Release)"
# Swift 6.4 expands external macros (@Observable, SwiftUI @State, …) in a
# swift-plugin-server subprocess wrapped in sandbox-exec. macOS 27.3 refuses that call
# ("sandbox_apply: Operation not permitted"), so the server exits before answering and the
# compiler reports the misleading "macro implementation could not be found … produced
# malformed response" — the macro libraries in the toolchain are intact. Probe the host once:
# only where the sandbox is unavailable, ask the compiler to run those subprocesses without
# it. A host that still has sandbox-exec keeps the default, sandboxed macro expansion.
# The target sets no OTHER_SWIFT_FLAGS of its own, so a command-line value cannot overwrite a
# project setting; merge the values here if one is ever added to project.pbxproj.
SWIFT_SANDBOX_FLAG=""
if ! /usr/bin/sandbox-exec -p '(version 1)(allow default)' /usr/bin/true >/dev/null 2>&1; then
    echo "    sandbox-exec is unavailable; disabling the Swift macro subprocess sandbox"
    SWIFT_SANDBOX_FLAG="-disable-sandbox"
fi

build_with_xcode() {
    if [ -n "$SWIFT_SANDBOX_FLAG" ]; then
        xcodebuild -project Kaname.xcodeproj -scheme Kaname -configuration Release \
            -derivedDataPath "$DERIVED" CODE_SIGNING_ALLOWED=NO \
            OTHER_SWIFT_FLAGS="$SWIFT_SANDBOX_FLAG" build
    else
        xcodebuild -project Kaname.xcodeproj -scheme Kaname -configuration Release \
            -derivedDataPath "$DERIVED" CODE_SIGNING_ALLOWED=NO build
    fi
}

if ! build_with_xcode; then
    # install.sh has used this fallback since the first Xcode build failed on this machine:
    # compile the same sources with swiftc and load the SwiftUI, Swift and Observation macros
    # explicitly, which never starts a plugin server. That build is arm64 only; the Xcode path
    # above produces the universal binary the published DMG is meant to carry.
    echo "==> xcodebuild failed; falling back to the swiftc build" >&2
    "$ROOT/scripts/build_swiftc.sh" Release
    # Every later step here, and install.sh, read the bundle at $APP. Mirror the fallback
    # there so a successful fallback cannot leave them installing a stale Xcode product.
    # The codesign below re-signs after stamp_commit.sh writes the commit into the plist.
    mkdir -p "$(dirname "$APP")"
    rm -rf "$APP"
    ditto "$ROOT/build/manual/Kaname.app" "$APP"
fi

# The bundle is the only single source of truth for the version: the project file carries
# MARKETING_VERSION twice (Debug and Release) and a `sed` that matches the wrong one, or
# nothing at all, would silently produce "Kaname-.dmg" and a "v" release tag.
BUILT_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist" 2>/dev/null || true)"
if [ -z "$BUILT_VERSION" ]; then
    echo "error: could not read CFBundleShortVersionString from $APP" >&2
    exit 1
fi
if [ -n "$VERSION" ] && [ "$VERSION" != "$BUILT_VERSION" ]; then
    echo "error: MARKETING_VERSION ($VERSION) does not match the built bundle ($BUILT_VERSION)" >&2
    exit 1
fi
VERSION="$BUILT_VERSION"

# xcodebuild is incremental: replacing the app icon does not remove the old
# .icns from a previously built bundle, so a stale AppIcon.icns can be copied
# into /Applications and signed alongside the new Kaname.icns. Keep only the
# icon file named by the built plist. This has to happen before stamp_commit.sh
# and codesign, otherwise the signature covers a resource we meant to drop.
ICON_FILE="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIconFile' "$APP/Contents/Info.plist" 2>/dev/null || true)"
if [ -z "$ICON_FILE" ]; then
    ICON_FILE="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIconName' "$APP/Contents/Info.plist" 2>/dev/null || true)"
fi
if [ -n "$ICON_FILE" ]; then
    case "$ICON_FILE" in
        *.icns) ;;
        *) ICON_FILE="$ICON_FILE.icns" ;;
    esac
    find "$APP/Contents/Resources" -maxdepth 1 -type f -name '*.icns' \
        ! -name "$ICON_FILE" -print -delete
fi

# The About page shows this commit; it has to be in the plist before signing.
"$ROOT/scripts/stamp_commit.sh" "$APP"

# An interrupted `codesign` leaves a `.cstemp` file inside the bundle; the next
# `codesign --verify` then fails with "invalid or unsupported format for signature".
find "$APP" -name '*.cstemp' -print -delete

# The self-signed `Kaname Local` key lives in its own keychain. Unlocking it with the
# passphrase file keeps `codesign` non-interactive; a locked keychain makes it wait for
# authorization. The passphrase is read, never printed, never stored in the repository.
SIGN_KEYCHAIN_FILE="${KANAME_SIGNING_KEYCHAIN:-$HOME/Library/Keychains/kaname-signing.keychain-db}"
SIGN_PASS_FILE="${KANAME_SIGNING_PASS_FILE:-${XDG_CONFIG_HOME:-$HOME/.config}/kaname/signing/keychain-pass}"
# The passphrase used to live in the app's data folder; scripts/setup_signing.sh moves it, and
# until that has run the old location is still read here.
if [ -z "${KANAME_SIGNING_PASS_FILE:-}" ] && [ ! -r "$SIGN_PASS_FILE" ]; then
    SIGN_PASS_FILE="$HOME/Library/Application Support/Kaname/signing/keychain-pass"
fi
SIGN_KEYCHAIN=""
if [ -f "$SIGN_KEYCHAIN_FILE" ] && [ -r "$SIGN_PASS_FILE" ]; then
    security unlock-keychain -p "$(<"$SIGN_PASS_FILE")" "$SIGN_KEYCHAIN_FILE" >/dev/null 2>&1 || true
fi

IDENTITY="${KANAME_SIGN_IDENTITY:-}"
if [ -z "$IDENTITY" ]; then
    IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | sed -n 's/.*"\(Developer ID Application:.*\)"/\1/p' | head -1)"
fi
if [ -z "$IDENTITY" ] && [ -f "$SIGN_KEYCHAIN_FILE" ]; then
    # Stable self-signed identity created by scripts/setup_signing.sh. Looking it up
    # in its own keychain also proves that keychain is the one to pass to codesign.
    IDENTITY="$(security find-identity -v -p codesigning "$SIGN_KEYCHAIN_FILE" 2>/dev/null | sed -n 's/.*"\(Kaname Local\)"/\1/p' | head -1)"
    [ -n "$IDENTITY" ] && SIGN_KEYCHAIN="$SIGN_KEYCHAIN_FILE"
fi
if [ -z "$IDENTITY" ]; then
    IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | sed -n 's/.*"\(Kaname Local\)"/\1/p' | head -1)"
fi

if [ -n "$IDENTITY" ]; then
    echo "==> Signing with: $IDENTITY"
    if [ "$IDENTITY" = "Kaname Local" ]; then
        echo "    (stable local identity: Accessibility grants survive rebuilds)"
        # A local self-signed build must not depend on Apple's timestamp service: offline
        # builds would otherwise fail at the last step.
        if [ -n "$SIGN_KEYCHAIN" ]; then
            codesign --force --options runtime --sign "$IDENTITY" --keychain "$SIGN_KEYCHAIN" "$APP"
        else
            codesign --force --options runtime --sign "$IDENTITY" "$APP"
        fi
    else
        codesign --force --options runtime --timestamp --sign "$IDENTITY" "$APP"
    fi
else
    echo "==> No code-signing identity found, signing ad-hoc (local use only)."
    echo "    Ad-hoc signatures change on every build, so macOS asks again."
    echo "    Run ./scripts/setup_signing.sh once to create a stable local identity."
    codesign --force --options runtime --sign - "$APP"
fi

# `--deep` is deprecated by Apple: verify the app and every nested item explicitly instead.
codesign --verify --strict --verbose=2 "$APP"

if [ -n "$IDENTITY" ] && [ -n "${KANAME_NOTARY_PROFILE:-}" ]; then
    echo "==> Submitting for notarization"
    ditto -c -k --keepParent "$APP" "$BUILD_DIR/Kaname.zip"
    xcrun notarytool submit "$BUILD_DIR/Kaname.zip" --keychain-profile "$KANAME_NOTARY_PROFILE" --wait
    xcrun stapler staple "$APP"
    codesign --verify --deep --strict "$APP"
fi

if [ "${KANAME_SKIP_DMG:-0}" = "1" ]; then
    echo "==> App: $APP"
    exit 0
fi

DMG="$BUILD_DIR/Kaname-${VERSION}.dmg"
STAGE="$BUILD_DIR/dmg"
rm -rf "$STAGE"
mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"

echo "==> Packaging $DMG"
rm -f "$DMG"
hdiutil create -volname "Kaname" -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null

# The DMG is what users download, so it carries its own signature and notarization: a
# notarized app inside an unsigned disk image is still stopped by Gatekeeper.
if [ -n "$IDENTITY" ]; then
    DMG_SIGN_ARGS=(--force --sign "$IDENTITY")
    # Match app signing: only Developer ID builds depend on Apple's timestamp service.
    if [ "$IDENTITY" != "Kaname Local" ]; then
        DMG_SIGN_ARGS+=(--timestamp)
    fi
    if [ -n "$SIGN_KEYCHAIN" ]; then
        DMG_SIGN_ARGS+=(--keychain "$SIGN_KEYCHAIN")
    fi
    codesign "${DMG_SIGN_ARGS[@]}" "$DMG"
    codesign --verify --strict "$DMG"
    if [ -n "${KANAME_NOTARY_PROFILE:-}" ]; then
        xcrun notarytool submit "$DMG" --keychain-profile "$KANAME_NOTARY_PROFILE" --wait
        xcrun stapler staple "$DMG"
        xcrun stapler validate "$DMG"
    fi
fi

shasum -a 256 "$DMG" | tee "$DMG.sha256"

# `publish_release.sh` skips the build when the DMG already exists, so "already exists" has to
# mean "built from this commit". Without a stamp, a second run under the same version number
# published whatever the previous checkout happened to leave in build/ — the tag and the code
# inside the DMG could disagree, and nothing in the output said so. A dirty tree is recorded
# as such: the DMG then contains code no commit has, which the publisher warns about.
TREE_STATE="$(git rev-parse HEAD)"
if [ -n "$(git status --porcelain)" ]; then
    TREE_STATE="$TREE_STATE-dirty"
fi
printf '%s %s\n' "$VERSION" "$TREE_STATE" > "$BUILD_DIR/.release-stamp"

echo
echo "App: $APP"
echo "DMG: $DMG"
