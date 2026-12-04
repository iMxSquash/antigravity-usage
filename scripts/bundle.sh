#!/usr/bin/env bash
# Builds a release binary, wraps it in a menu-bar-only .app bundle (SwiftPM produces no Info.plist)
# and packs that bundle into a .dmg (manual install) and a .zip (in-app updates).
set -euo pipefail

APP_NAME="Antigravity Usage"
BUNDLE_ID="dev.elwen.antigravity-usage"
EXECUTABLE="AntigravityUsage"
VERSION="${VERSION:-1.1.1}"
MIN_MACOS="26.0"
DEVELOPMENT_LANGUAGE="en"
STRING_CATALOG="Localization/Localizable.xcstrings"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUTPUT_DIR="$ROOT/build"
APP="$OUTPUT_DIR/$APP_NAME.app"

cd "$ROOT"
swift build -c release --product "$EXECUTABLE"
BIN_DIR="$(swift build -c release --show-bin-path)"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/$EXECUTABLE" "$APP/Contents/MacOS/$EXECUTABLE"
cp "$ROOT/Assets/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
# The catalog lives outside the SwiftPM targets so SwiftPM creates no resource bundle and Bundle.main
# stays the lookup bundle; compiling it here writes en.lproj and fr.lproj into the app.
xcrun xcstringstool compile "$ROOT/$STRING_CATALOG" --output-directory "$APP/Contents/Resources"

# Declared from what the catalog compiled to, so adding a language needs no change here.
LOCALIZATIONS_XML=""
for lproj in "$APP/Contents/Resources"/*.lproj; do
    LOCALIZATIONS_XML+="        <string>$(basename "$lproj" .lproj)</string>"$'\n'
done
LOCALIZATIONS_XML="${LOCALIZATIONS_XML%$'\n'}"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>$APP_NAME</string>
    <key>CFBundleDisplayName</key><string>$APP_NAME</string>
    <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
    <key>CFBundleExecutable</key><string>$EXECUTABLE</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleDevelopmentRegion</key><string>$DEVELOPMENT_LANGUAGE</string>
    <key>CFBundleLocalizations</key>
    <array>
$LOCALIZATIONS_XML
    </array>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$VERSION</string>
    <key>LSMinimumSystemVersion</key><string>$MIN_MACOS</string>
    <key>LSUIElement</key><true/>
    <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
</dict>
</plist>
PLIST

# Ad-hoc signature: enough to run locally; a downloaded copy needs a Gatekeeper override.
codesign --force --sign - "$APP"
echo "Built $APP"

# Drag-to-install disk image: the app next to an /Applications shortcut.
DMG="$OUTPUT_DIR/$EXECUTABLE-$VERSION.dmg"
STAGING="$OUTPUT_DIR/dmg"
rm -rf "$STAGING" "$DMG"
mkdir -p "$STAGING"
cp -R "$APP" "$STAGING/"
ln -s /Applications "$STAGING/Applications"
hdiutil create -volname "$APP_NAME" -srcfolder "$STAGING" -format UDZO -quiet "$DMG"
rm -rf "$STAGING"
echo "Built $DMG"

# What the in-app updater downloads: unzipping needs no mounted volume, which macOS restricts.
ZIP="$OUTPUT_DIR/$EXECUTABLE-$VERSION.zip"
rm -f "$ZIP"
# --norsrc: extended attributes would become ._ files in the zip.
ditto -c -k --norsrc --keepParent "$APP" "$ZIP"
echo "Built $ZIP"
