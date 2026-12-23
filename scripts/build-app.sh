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

# Generate a clean native AppIcon.icns using Swift + AppKit
ICONSET_DIR="$BUILD_DIR/AppIcon.iconset"
rm -rf "$ICONSET_DIR"
mkdir -p "$ICONSET_DIR"

swift - "$ICONSET_DIR" << 'SWIFT'
import AppKit

let outDir = CommandLine.arguments[1]
let sizes: [(Int, String)] = [
    (16, "icon_16x16.png"),
    (32, "icon_16x16@2x.png"),
    (32, "icon_32x32.png"),
    (64, "icon_32x32@2x.png"),
    (128, "icon_128x128.png"),
    (256, "icon_128x128@2x.png"),
    (256, "icon_256x256.png"),
    (512, "icon_256x256@2x.png"),
    (512, "icon_512x512.png"),
    (1024, "icon_512x512@2x.png")
]

for (px, filename) in sizes {
    let size = CGSize(width: px, height: px)
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: px,
        pixelsHigh: px,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    rep.size = size

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    let rect = CGRect(origin: .zero, size: size)
    let inset = CGFloat(px) * 0.08
    let rounded = rect.insetBy(dx: inset, dy: inset)
    let radius = CGFloat(px) * 0.22
    let path = NSBezierPath(roundedRect: rounded, xRadius: radius, yRadius: radius)

    // Deep slate-blue to vibrant indigo gradient
    let grad = NSGradient(colors: [
        NSColor(calibratedRed: 0.10, green: 0.28, blue: 0.62, alpha: 1.0),
        NSColor(calibratedRed: 0.08, green: 0.14, blue: 0.28, alpha: 1.0)
    ])!
    grad.draw(in: path, angle: -90)

    // Subtle rim highlight
    NSColor.white.withAlphaComponent(0.18).setStroke()
    path.lineWidth = max(1, CGFloat(px) * 0.015)
    path.stroke()

    // Crisp Ω glyph centered
    let font = NSFont.systemFont(ofSize: CGFloat(px) * 0.56, weight: .semibold)
    let attrs: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: NSColor.white
    ]
    let str = NSAttributedString(string: "Ω", attributes: attrs)
    let strSize = str.size()
    let strOrigin = CGPoint(
        x: (CGFloat(px) - strSize.width) / 2.0,
        y: (CGFloat(px) - strSize.height) / 2.0 + CGFloat(px) * 0.02
    )
    str.draw(at: strOrigin)

    NSGraphicsContext.restoreGraphicsState()

    if let png = rep.representation(using: .png, properties: [:]) {
        let url = URL(fileURLWithPath: outDir).appendingPathComponent(filename)
        try! png.write(to: url)
    }
}
SWIFT

iconutil -c icns "$ICONSET_DIR" -o "$RESOURCES_DIR/AppIcon.icns"
rm -rf "$ICONSET_DIR"

# Ad-hoc codesign so macOS runs it smoothly
codesign --force --deep --sign - "$APP_BUNDLE"
codesign --force --sign - "$BUILD_DIR/ohms"

echo "Built:"
echo "  App: $APP_BUNDLE"
echo "  CLI: $BUILD_DIR/ohms"
