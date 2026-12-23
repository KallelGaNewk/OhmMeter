#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="$ROOT_DIR/build"
APP_BUNDLE="$BUILD_DIR/OhmMeter.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

SDK_VER="$(xcrun --show-sdk-version)"
echo "Building OhmMeter and ohms (release, SDK $SDK_VER)..."
cd "$ROOT_DIR"
swift build -c release -Xlinker -platform_version -Xlinker macos -Xlinker 15.0 -Xlinker "$SDK_VER"

BIN_DIR="$(swift build -c release --show-bin-path)"

rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp "$BIN_DIR/OhmMeter" "$MACOS_DIR/OhmMeter"
cp "$BIN_DIR/ohms" "$BUILD_DIR/ohms"
chmod +x "$MACOS_DIR/OhmMeter" "$BUILD_DIR/ohms"

cat > "$CONTENTS_DIR/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>OhmMeter</string>
    <key>CFBundleExecutable</key>
    <string>OhmMeter</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIconName</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.local.OhmMeter</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>OhmMeter</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>15.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
EOF

# Compile native macOS Liquid Glass icon (Assets.car + fallback AppIcon.icns) via actool
ICON_DOC="$ROOT_DIR/Resources/AppIcon.icon"
PARTIAL_PLIST="$BUILD_DIR/icon-info.plist"
xcrun actool "$ICON_DOC" \
    --compile "$RESOURCES_DIR" \
    --output-format human-readable-text \
    --platform macosx \
    --minimum-deployment-target 15.0 \
    --target-device mac \
    --app-icon AppIcon \
    --include-all-app-icons \
    --output-partial-info-plist "$PARTIAL_PLIST" >/dev/null
rm -f "$PARTIAL_PLIST"

# Export a 512px PNG preview for README / docs when Icon Composer's ictool is installed
ICTOOL="/Applications/Xcode.app/Contents/Applications/Icon Composer.app/Contents/Executables/ictool"
if [[ -x "$ICTOOL" ]]; then
    "$ICTOOL" "$ICON_DOC" \
        --export-image \
        --output-file "$ROOT_DIR/Resources/AppIcon.png" \
        --platform macOS \
        --rendition Default \
        --width 512 --height 512 --scale 1 >/dev/null
fi

# Ad-hoc codesign so macOS runs it smoothly
codesign --force --deep --sign - "$APP_BUNDLE"
codesign --force --sign - "$BUILD_DIR/ohms"

echo "Built:"
echo "  App: $APP_BUNDLE"
echo "  CLI: $BUILD_DIR/ohms"
