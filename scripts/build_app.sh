#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST_DIR="$ROOT_DIR/dist"
PUBLISHED_APP="$DIST_DIR/SentenceCoach.app"
SCRATCH_DIR="${SCRATCH_DIR:-/tmp/sentence-coach-build}"
SWIFT_CACHE_DIR="${SWIFT_CACHE_DIR:-/tmp/swift-cache}"
CLANG_CACHE_DIR="${CLANG_CACHE_DIR:-/tmp/clang-cache}"

APP_VERSION="${APP_VERSION:-1.0.0}"
APP_BUILD="${APP_BUILD:-1}"
SIGNING_IDENTITY="${SIGNING_IDENTITY:--}"

export TMPDIR="/tmp"
export CLANG_MODULE_CACHE_PATH="$CLANG_CACHE_DIR"
mkdir -p "$SCRATCH_DIR" "$SWIFT_CACHE_DIR" "$CLANG_CACHE_DIR" "$DIST_DIR"

echo "==> Building SentenceCoach v${APP_VERSION} (Build ${APP_BUILD}, Release, macOS 14.0+)..."
cd "$ROOT_DIR"
swift build -c release \
  --disable-index-store \
  --disable-sandbox \
  --scratch-path "$SCRATCH_DIR" \
  -Xswiftc -module-cache-path -Xswiftc "$SWIFT_CACHE_DIR" \
  --product SentenceCoach

BIN_PATH="$(swift build -c release \
  --disable-index-store \
  --disable-sandbox \
  --scratch-path "$SCRATCH_DIR" \
  -Xswiftc -module-cache-path -Xswiftc "$SWIFT_CACHE_DIR" \
  --show-bin-path)/SentenceCoach"

if [[ ! -x "$BIN_PATH" ]]; then
  echo "Error: compiled binary not found at $BIN_PATH" >&2
  exit 1
fi

mkdir -p "$DIST_DIR/.backups"
BUILD_DIR="$(mktemp -d "$DIST_DIR/.backups/build-XXXXXX")"
APP_BUNDLE="$BUILD_DIR/SentenceCoach.bundle-backup"
echo "==> Assembling app bundle at $APP_BUNDLE..."
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources" "$APP_BUNDLE/Contents/Frameworks"
cp "$ROOT_DIR/LICENSE" "$ROOT_DIR/THIRD_PARTY_LICENSES.md" "$APP_BUNDLE/Contents/Resources/"
cp "$ROOT_DIR/Sources/SentenceCoachCore/Resources/SentenceCoach.icns" "$APP_BUNDLE/Contents/Resources/"

cp "$BIN_PATH" "$APP_BUNDLE/Contents/MacOS/SentenceCoach"
chmod +x "$APP_BUNDLE/Contents/MacOS/SentenceCoach"

if [[ -d "$ROOT_DIR/Frameworks/llama.framework" ]]; then
  echo "==> Bundling self-contained llama.framework into app bundle..."
  ditto "$ROOT_DIR/Frameworks/llama.framework" "$APP_BUNDLE/Contents/Frameworks/llama.framework"
else
  echo "Warning: Frameworks/llama.framework not found. Run ./scripts/fetch_llama_framework.sh to bundle local GGUF runtime." >&2
fi

cat > "$APP_BUNDLE/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleDisplayName</key>
    <string>写句子</string>
    <key>CFBundleExecutable</key>
    <string>SentenceCoach</string>
    <key>CFBundleIconFile</key>
    <string>SentenceCoach.icns</string>
    <key>CFBundleIdentifier</key>
    <string>com.sentencecoach.app</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>写句子</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${APP_VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${APP_BUILD}</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
</dict>
</plist>
PLIST

echo -n "APPL????" > "$APP_BUNDLE/Contents/PkgInfo"

if [[ "$SIGNING_IDENTITY" == "-" ]]; then
  echo "==> Signing app bundle (ad-hoc)..."
  codesign --force --deep --sign - "$APP_BUNDLE"
else
  echo "==> Signing app bundle with Developer ID: $SIGNING_IDENTITY..."
  if [[ -d "$APP_BUNDLE/Contents/Frameworks/llama.framework" ]]; then
    codesign --force --deep --options runtime --timestamp --sign "$SIGNING_IDENTITY" \
      "$APP_BUNDLE/Contents/Frameworks/llama.framework"
  fi
  codesign --force --deep --options runtime --timestamp --sign "$SIGNING_IDENTITY" "$APP_BUNDLE"
fi
codesign --verify --deep --strict "$APP_BUNDLE"

# Both paths live on the same volume. Atomically publish the signed build and
# preserve the published application directory identity used by Finder and TCC.
swift - "$APP_BUNDLE" "$PUBLISHED_APP" <<'SWIFT'
import Darwin
let staged = CommandLine.arguments[1]
let published = CommandLine.arguments[2]
if renamex_np(staged, published, UInt32(RENAME_EXCL)) != 0 {
    guard errno == EEXIST, renamex_np(staged + "/Contents", published + "/Contents", UInt32(RENAME_SWAP)) == 0 else {
        perror("Publishing SentenceCoach.app")
        exit(1)
    }
    print("==> Swapped previous app contents into \(staged)")
}
SWIFT
rm -rf "$BUILD_DIR"
rmdir "$DIST_DIR/.backups" 2>/dev/null || true
echo "==> Done! Packaged: $PUBLISHED_APP"
