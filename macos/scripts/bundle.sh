#!/bin/bash
# Builds "AI Profiler.app": the SwiftUI menu bar shell plus the session
# collector compiled into a Node single executable, so the app needs no Node
# on the machine it runs on.
#
#   macos/scripts/bundle.sh            → macos/build/AI Profiler.app
#   macos/scripts/bundle.sh --stage    → build separately while the existing app runs
#   SIGN_IDENTITY="Developer ID Application: …" macos/scripts/bundle.sh
#                                      → signed for distribution (hardened runtime)
#
# Needs Node >= 25.5 (for `node --build-sea`), pnpm and the Swift toolchain
# (the Command Line Tools are enough). Without SIGN_IDENTITY the app is signed ad
# hoc: it runs on this machine; on another one Gatekeeper asks once.
set -euo pipefail

MACOS_DIR="$(cd "$(dirname "$0")/.." && pwd)"
REPO_DIR="$(cd "$MACOS_DIR/.." && pwd)"
BUILD_DIR="$MACOS_DIR/build"
if [[ "${1:-}" == "--stage" ]]; then
  mkdir -p "$BUILD_DIR"
  BUILD_DIR="$(mktemp -d "$BUILD_DIR/staged.XXXXXXXX")"
fi
APP="$BUILD_DIR/AI Profiler.app"
VERSION="$(node -p "require('$REPO_DIR/package.json').version")"

node_major="$(node -p 'process.versions.node.split(".")[0]')"
node_minor="$(node -p 'process.versions.node.split(".")[1]')"
if (( node_major < 25 || (node_major == 25 && node_minor < 5) )); then
  echo "error: node --build-sea needs Node >= 25.5 (found $(node --version))" >&2
  exit 1
fi

if [[ "${1:-}" != "--stage" ]]; then
  rm -rf "$BUILD_DIR"
fi
mkdir -p "$BUILD_DIR/sea"

echo "› bundling the collector"
(cd "$REPO_DIR" && pnpm exec esbuild src/live/main.ts \
  --bundle --platform=node --format=cjs --target=node22 \
  --log-level=warning --log-override:empty-import-meta=silent \
  --define:PROFILER_VERSION="\"$VERSION\"" \
  --outfile="$BUILD_DIR/sea/live.cjs")

cat > "$BUILD_DIR/sea/sea-config.json" <<EOF
{
  "main": "$BUILD_DIR/sea/live.cjs",
  "output": "$BUILD_DIR/sea/aiprof-live",
  "disableExperimentalSEAWarning": true
}
EOF
echo "› building the collector executable"
node --build-sea "$BUILD_DIR/sea/sea-config.json" >/dev/null

echo "› building the Swift app"
swift build --package-path "$MACOS_DIR" -c release
BIN_DIR="$(swift build --package-path "$MACOS_DIR" -c release --show-bin-path)"

echo "› assembling $APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/AIProfilerBar" "$APP/Contents/MacOS/AIProfilerBar"
cp "$BUILD_DIR/sea/aiprof-live" "$APP/Contents/Resources/aiprof-live"
cp "$MACOS_DIR/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>AI Profiler</string>
  <key>CFBundleDisplayName</key><string>AI Profiler</string>
  <key>CFBundleIdentifier</key><string>io.github.islamelawdy.ai-profiler</string>
  <key>CFBundleExecutable</key><string>AIProfilerBar</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSAppleEventsUsageDescription</key><string>Go to Chat selects the session's tab in Terminal or iTerm2.</string>
</dict>
</plist>
EOF

# External volumes (exFAT, FAT) store extended attributes as AppleDouble
# "._" files next to the file they belong to. Signing the collector writes
# such a file, and signing the bundle would then seal it as a resource: every
# copy of the app without it, the one in a disk image included, would fail
# verification. So they go before each signature that seals the bundle.
drop_appledouble() { find "$APP" -type f -name '._*' -delete; }
drop_appledouble

# Inside out: the embedded executable first, then the bundle that seals it.
if [[ -n "${SIGN_IDENTITY:-}" ]]; then
  echo "› signing as $SIGN_IDENTITY"
  # Hardened runtime and a secure timestamp are what notarization requires.
  codesign --force --timestamp --options runtime --sign "$SIGN_IDENTITY" \
    --entitlements "$MACOS_DIR/scripts/collector.entitlements" "$APP/Contents/Resources/aiprof-live"
  drop_appledouble
  codesign --force --timestamp --options runtime --sign "$SIGN_IDENTITY" \
    --entitlements "$MACOS_DIR/scripts/app.entitlements" "$APP"
else
  echo "› signing (ad hoc)"
  codesign --force --sign - "$APP/Contents/Resources/aiprof-live"
  drop_appledouble
  codesign --force --sign - "$APP"
fi

rm -rf "$BUILD_DIR/sea"
echo "✓ $APP"
