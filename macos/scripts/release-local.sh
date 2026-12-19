#!/bin/bash
# Builds a release of "AI Profiler.app" on this Mac, end to end: the app signed
# with a Developer ID, notarized and stapled, packed into a disk image that is
# itself signed, notarized and stapled, then checked the way a downloading Mac
# would check it. The same steps as the signed path of
# .github/workflows/macos-app.yml, without GitHub.
#
#   SIGN_IDENTITY="Developer ID Application: Name (TEAMID)" macos/scripts/release-local.sh
#
#   → macos/build/AI-Profiler-App-macos-<arm64|x64>.dmg
#
# Set up once (see README → Release a notarized build):
#   - a "Developer ID Application" certificate in the login keychain;
#   - notarization credentials stored in the keychain under a profile name:
#       xcrun notarytool store-credentials ai-profiler --key AuthKey_XXXX.p8 \
#         --key-id XXXX --issuer XXXX
#   - a Node.js 25.5+ with single executable support on PATH (the official
#     nodejs.org build; Homebrew's node lacks it).
#
# Optional:
#   NOTARY_PROFILE  keychain profile for notarytool (default: ai-profiler)
#   ALLOW_DIRTY=1   build even with uncommitted changes
#
# No key, password or token passes through this script: notarytool reads them
# from the keychain profile.
set -euo pipefail

MACOS_DIR="$(cd "$(dirname "$0")/.." && pwd)"
REPO_DIR="$(cd "$MACOS_DIR/.." && pwd)"
BUILD_DIR="$MACOS_DIR/build"
APP="$BUILD_DIR/AI Profiler.app"
NOTARY_PROFILE="${NOTARY_PROFILE:-ai-profiler}"
case "$(uname -m)" in
  arm64) ARCH=arm64 ;;
  x86_64) ARCH=x64 ;;
  *) echo "error: unsupported architecture $(uname -m)" >&2; exit 1 ;;
esac
DMG="$BUILD_DIR/AI-Profiler-App-macos-$ARCH.dmg"

fail() { echo "error: $*" >&2; exit 1; }
step() { echo; echo "› $*"; }

# Everything that can be checked before the long build, so a missing piece
# fails in seconds, not after it.
step "checking prerequisites"
[[ -n "${SIGN_IDENTITY:-}" ]] ||
  fail 'set SIGN_IDENTITY, e.g. SIGN_IDENTITY="Developer ID Application: Name (TEAMID)" (list yours: security find-identity -v -p codesigning)'
[[ "$SIGN_IDENTITY" == "Developer ID Application:"* ]] ||
  fail "SIGN_IDENTITY must be a \"Developer ID Application: …\" identity; Apple notarizes nothing else (got: $SIGN_IDENTITY)"
security find-identity -v -p codesigning | grep -qF "\"$SIGN_IDENTITY\"" ||
  fail "no valid signing identity \"$SIGN_IDENTITY\" in the keychain (list yours: security find-identity -v -p codesigning)"
xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" >/dev/null 2>&1 ||
  fail "notarytool cannot use the keychain profile \"$NOTARY_PROFILE\": store it with xcrun notarytool store-credentials $NOTARY_PROFILE …, or set NOTARY_PROFILE"
grep -q NODE_SEA_FUSE_fce680ab2cc467b6e072b8b5df1996b2 "$(command -v node)" ||
  fail "$(command -v node) cannot build a single executable (Homebrew's node cannot); put the official nodejs.org build first on PATH"
if [[ "${ALLOW_DIRTY:-}" != 1 ]] && [[ -n "$(git -C "$REPO_DIR" status --porcelain)" ]]; then
  fail "uncommitted changes: a release should be a commit (commit them, or set ALLOW_DIRTY=1)"
fi
VERSION="$(node -p "require('$REPO_DIR/package.json').version")"
echo "  version $VERSION · $ARCH · $(git -C "$REPO_DIR" rev-parse --short HEAD) · profile $NOTARY_PROFILE"

# Submits a file and waits; fails with Apple's log when the verdict is not
# Accepted (notarytool's own exit status does not say that).
notarize() {
  local file="$1" result id status
  result="$(mktemp)"
  xcrun notarytool submit "$file" --keychain-profile "$NOTARY_PROFILE" --wait --output-format json >"$result"
  id="$(plutil -extract id raw -o - "$result")"
  status="$(plutil -extract status raw -o - "$result")"
  rm -f "$result"
  echo "  $status ($id)"
  if [[ "$status" != Accepted ]]; then
    xcrun notarytool log "$id" --keychain-profile "$NOTARY_PROFILE" >&2 || true
    fail "Apple did not accept $(basename "$file")"
  fi
}

# Stapling fetches the ticket from Apple's CloudKit, which can lag a moment
# behind the verdict.
staple() {
  local file="$1" attempt
  for attempt in 1 2 3 4 5 6; do
    if xcrun stapler staple "$file" >/dev/null; then echo "  stapled"; return; fi
    echo "  stapling failed (attempt $attempt of 6), retrying in 30s"
    sleep 30
  done
  fail "could not staple $(basename "$file"); it is notarized but would open only online"
}

step "building the signed app"
SIGN_IDENTITY="$SIGN_IDENTITY" "$MACOS_DIR/scripts/bundle.sh"

step "notarizing the app"
zip="$(mktemp -d)/notarize.zip"
# The service takes a zip, not a bundle; this one is thrown away.
ditto -c -k --keepParent "$APP" "$zip"
notarize "$zip"
rm -rf "$(dirname "$zip")"
staple "$APP"

step "building the disk image"
SIGN_IDENTITY="$SIGN_IDENTITY" "$MACOS_DIR/scripts/make-dmg.sh" "$APP" "$DMG"

step "notarizing the disk image"
notarize "$DMG"
staple "$DMG"

# What a downloading Mac sees: Gatekeeper's verdict on the image, then on the
# app dragged out of it, and a collector that starts.
step "checking the disk image"
spctl --assess --type open --context context:primary-signature "$DMG" ||
  fail "Gatekeeper rejects the disk image"
mount="$(mktemp -d)"
copy="$(mktemp -d)"
trap 'hdiutil detach -quiet "$mount" 2>/dev/null || true; rm -rf "$mount" "$copy"' EXIT
hdiutil attach -quiet -nobrowse -readonly -mountpoint "$mount" "$DMG"
[[ -L "$mount/Applications" ]] || fail "the disk image has no Applications shortcut"
ditto "$mount/AI Profiler.app" "$copy/AI Profiler.app"
codesign --verify --deep --strict "$copy/AI Profiler.app"
spctl --assess --type execute "$copy/AI Profiler.app" || fail "Gatekeeper rejects the app"
xcrun stapler validate "$copy/AI Profiler.app" >/dev/null || fail "the app's ticket does not validate"
mkdir "$copy/home"
HOME="$copy/home" "$copy/AI Profiler.app/Contents/Resources/aiprof-live" --once | grep -q '"type":"snapshot"' ||
  fail "the bundled collector does not answer"
echo "  Gatekeeper accepts the image and the app; the collector answers"

echo
echo "✓ $DMG"
echo "  $(du -h "$DMG" | cut -f1) · sha256 $(shasum -a 256 "$DMG" | cut -d' ' -f1)"
