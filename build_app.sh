#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$SCRIPT_DIR"

# Load VERSION and BUILD
source "$SCRIPT_DIR/VERSION"
echo "Building IPKillSwitch v${VERSION} (Build ${BUILD})..."

mkdir -p /tmp/ipkillswitch-module-cache
export CLANG_MODULE_CACHE_PATH=/tmp/ipkillswitch-module-cache
export SWIFT_MODULE_CACHE_PATH=/tmp/ipkillswitch-module-cache
export TMPDIR=/tmp

# 1. Generate macOS AppIcon.icns directly (reuse existing if present)
ICNS_PATH="$SCRIPT_DIR/AppIcon.icns"
if [ ! -f "$ICNS_PATH" ]; then
  echo "Generating macOS App Icon..."
  swift "$SCRIPT_DIR/generate_icon.swift" "$ICNS_PATH"
fi

# 2. Build .app bundle
APP_BUNDLE="$SCRIPT_DIR/IPKillSwitch.app"
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS"
mkdir -p "$APP_BUNDLE/Contents/Resources"

cp "$ICNS_PATH" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"

# Privileged helper: ships inside the bundle; "Install helper" in Settings copies
# it to a root-owned location (see docs/TECHNICAL.md).
bash -n "$SCRIPT_DIR/Resources/ipkillswitch-pf-helper.sh"
install -m 755 "$SCRIPT_DIR/Resources/ipkillswitch-pf-helper.sh" "$APP_BUNDLE/Contents/Resources/ipkillswitch-pf-helper.sh"

echo "Compiling Swift sources..."
swiftc -O \
  -target arm64-apple-macosx13.0 \
  -module-cache-path /tmp/ipkillswitch-module-cache \
  -framework SwiftUI \
  -framework AppKit \
  -framework CoreWLAN \
  -framework SystemConfiguration \
  -framework Network \
  -framework UserNotifications \
  -framework LocalAuthentication \
  -framework Carbon \
  -framework IOKit \
  -framework Charts \
  "$SCRIPT_DIR"/Sources/IPKillSwitch/*.swift \
  -o "$APP_BUNDLE/Contents/MacOS/IPKillSwitch"

chmod +x "$APP_BUNDLE/Contents/MacOS/IPKillSwitch"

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

# 3. Create versioned release archive
mkdir -p "$SCRIPT_DIR/releases"
RELEASE_ZIP="$SCRIPT_DIR/releases/IPKillSwitch-v${VERSION}-macOS-arm64.zip"
rm -f "$RELEASE_ZIP"
ditto -c -k --sequesterRsrc --keepParent "$APP_BUNDLE" "$RELEASE_ZIP"

echo "Done! Built: $APP_BUNDLE"
echo "Versioned release archive: $RELEASE_ZIP"
