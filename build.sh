#!/bin/zsh
# Builds build.noindex/LitDoc.app, the ad-hoc signed app bundle LitDoc runs from (PLAN.md
# §4, job J01; renamed to LitDoc in J17, PLAN §0). Since J16 the real folder is
# build.noindex/ — Spotlight ignores anything named *.noindex, so searching "LitDoc" finds
# the installed app, not a build copy — and build is a SYMLINK to it, so every existing
# build/LitDoc.app path (tests, install.sh, docs) keeps working unchanged. Re-run after
# editing anything under Sources/.
set -euo pipefail

SRC_DIR=${0:A:h}   # repository root, whatever the current directory is
BUILD_ROOT="$SRC_DIR/build.noindex"
APP="$BUILD_ROOT/LitDoc.app"

mkdir -p "$BUILD_ROOT"
# Swap build/ over: an old real build/ directory (pre-J16) or a stale symlink goes first —
# rm -rf on a symlink removes only the link itself, never build.noindex/. A pre-J17
# build.noindex/Cloppy.app next to it is left alone (harmless, ignored).
if [[ -e "$SRC_DIR/build" || -L "$SRC_DIR/build" ]]; then
  rm -rf "$SRC_DIR/build"
fi
ln -s build.noindex "$SRC_DIR/build"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

# The app icon (J17, PLAN §0: "Light doc", made by the supervisor): Resources/AppIcon.icns
# in the repo; design/litdoc-icon.swift re-renders it.
cp "$SRC_DIR/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"

# Same flags as the sibling projects (AGENTS.md machine facts).
swiftc -O -swift-version 5 -o "$APP/Contents/MacOS/LitDoc" "$SRC_DIR"/Sources/*.swift

cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>com.lez.litdoc</string>
  <key>CFBundleName</key><string>LitDoc</string>
  <key>CFBundleDisplayName</key><string>LitDoc</string>
  <key>CFBundleExecutable</key><string>LitDoc</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.2.0</string>
  <key>CFBundleVersion</key><string>2</string>
  <key>LSUIElement</key><true/>
</dict>
</plist>
EOF

# Ad-hoc signature, so macOS can grant the app folder access later (dmg-installer pattern).
codesign --force -s - --identifier com.lez.litdoc "$APP"

echo "Built $APP (build -> build.noindex)"
