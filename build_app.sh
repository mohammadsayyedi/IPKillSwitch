#!/bin/bash
# Builds IPKillSwitch.app (universal arm64 + x86_64), bundles the pf helper,
# signs ad-hoc and writes a versioned zip to releases/.
#
#   ./build_app.sh            build + run all tests first
#   SKIP_TESTS=1 ./build_app.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$SCRIPT_DIR"

# shellcheck source=VERSION
source "$SCRIPT_DIR/VERSION"
echo "Building IPKillSwitch v${VERSION} (Build ${BUILD})..."

CACHE_DIR="${TMPDIR:-/tmp}/ipkillswitch-module-cache"
mkdir -p "$CACHE_DIR"
export CLANG_MODULE_CACHE_PATH="$CACHE_DIR"
export SWIFT_MODULE_CACHE_PATH="$CACHE_DIR"

# 0. Tests: a release is only built from a tree whose tests pass.
if [[ "${SKIP_TESTS:-0}" != "1" ]]; then
  echo "Running tests..."
  bash "$SCRIPT_DIR/tests/run_all.sh"
fi

# 1. App icon
echo "Generating macOS App Icon..."
ICNS_PATH="$SCRIPT_DIR/AppIcon.icns"
swift "$SCRIPT_DIR/generate_icon.swift" "$ICNS_PATH"

# 2. Universal binary: one release build per architecture, then lipo.
STAGE="$(mktemp -d "${TMPDIR:-/tmp}/ipks-build.XXXXXX")"
trap 'rm -rf "$STAGE"' EXIT
for ARCH in arm64 x86_64; do
  echo "Compiling for $ARCH..."
  swift build -c release --triple "$ARCH-apple-macosx13.0" --product IPKillSwitch
  BIN_DIR="$(swift build -c release --triple "$ARCH-apple-macosx13.0" --show-bin-path)"
  cp "$BIN_DIR/IPKillSwitch" "$STAGE/IPKillSwitch-$ARCH"
done

APP_BUNDLE="$SCRIPT_DIR/IPKillSwitch.app"
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"
lipo -create "$STAGE/IPKillSwitch-arm64" "$STAGE/IPKillSwitch-x86_64" -output "$APP_BUNDLE/Contents/MacOS/IPKillSwitch"
chmod +x "$APP_BUNDLE/Contents/MacOS/IPKillSwitch"
lipo -info "$APP_BUNDLE/Contents/MacOS/IPKillSwitch"

cp "$ICNS_PATH" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
# The privileged helper ships inside the bundle; "Install" copies it to a root-owned location.
install -m 755 "$SCRIPT_DIR/Resources/ipkillswitch-pf-helper.sh" "$APP_BUNDLE/Contents/Resources/ipkillswitch-pf-helper.sh"

cat > "$APP_BUNDLE/Contents/Info.plist" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>IPKillSwitch</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.ipkillswitch.app</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>IP Kill Switch</string>
    <key>CFBundleDisplayName</key>
    <string>IP Kill Switch</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD}</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSLocalNetworkUsageDescription</key>
    <string>IP Kill Switch monitors local network and Wi-Fi changes to protect against IP leaks.</string>
    <key>NSLocationWhenInUseUsageDescription</key>
    <string>IP Kill Switch reads the current Wi-Fi network name (SSID) to detect Wi-Fi switching.</string>
</dict>
</plist>
EOF

echo "Signing app bundle (ad-hoc)..."
codesign --force --deep --sign - "$APP_BUNDLE"
codesign --verify --deep --strict "$APP_BUNDLE"

# 3. Versioned release archive
mkdir -p "$SCRIPT_DIR/releases"
RELEASE_ZIP="$SCRIPT_DIR/releases/IPKillSwitch-v${VERSION}-macOS-universal.zip"
rm -f "$RELEASE_ZIP"
ditto -c -k --sequesterRsrc --keepParent "$APP_BUNDLE" "$RELEASE_ZIP"

echo "Done! Built: $APP_BUNDLE"
echo "Versioned release archive: $RELEASE_ZIP"
