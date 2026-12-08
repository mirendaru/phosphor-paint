#!/bin/zsh
# Builds "Phosphor Paint.app": the same paint engine as build.sh, behind the amber
# instrument-display shell in SourcesPhosphor/.
set -e
cd "$(dirname "$0")"
APP="build/Phosphor Paint.app"
# Engine files shared with the XP build; everything that draws chrome comes from SourcesPhosphor.
SHARED=(Sources/PixelCanvas.swift Sources/PaintDocument.swift Sources/Tools.swift Sources/CanvasView.swift Sources/Icons.swift Sources/Controller.swift)
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
# Universal binary (Apple silicon + Intel).
for ARCH in arm64 x86_64; do
  swiftc -O -swift-version 5 -target $ARCH-apple-macos15.0 \
    -framework AppKit -framework UniformTypeIdentifiers \
    $SHARED SourcesPhosphor/*.swift -o "build/PhosphorPaint-$ARCH"
done
lipo -create build/PhosphorPaint-arm64 build/PhosphorPaint-x86_64 -output "$APP/Contents/MacOS/PhosphorPaint"
rm -f build/PhosphorPaint-arm64 build/PhosphorPaint-x86_64
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Phosphor Paint</string>
  <key>CFBundleDisplayName</key><string>Phosphor Paint</string>
  <key>CFBundleIdentifier</key><string>local.sortof.phosphorpaint</string>
  <key>CFBundleExecutable</key><string>PhosphorPaint</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>5.1</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>CFBundleDocumentTypes</key>
  <array>
    <dict>
      <key>CFBundleTypeRole</key><string>Editor</string>
      <key>LSItemContentTypes</key>
      <array><string>com.microsoft.bmp</string><string>public.png</string><string>public.jpeg</string><string>com.compuserve.gif</string><string>public.tiff</string></array>
    </dict>
  </array>
</dict>
</plist>
PLIST
codesign --force --sign - "$APP" >/dev/null 2>&1 || true
echo "Built $APP"
