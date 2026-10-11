#!/bin/zsh
# Builds build/Cloppy.app, the ad-hoc signed app bundle Cloppy runs from (PLAN.md §4, job J01).
# Re-run after editing anything under Sources/. No install step yet; that arrives with job J07.
set -euo pipefail

SRC_DIR=${0:A:h}   # repository root, whatever the current directory is
APP="$SRC_DIR/build/Cloppy.app"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"

# Same flags as the sibling projects (AGENTS.md machine facts).
swiftc -O -swift-version 5 -o "$APP/Contents/MacOS/Cloppy" "$SRC_DIR"/Sources/*.swift

cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>com.lez.cloppy</string>
  <key>CFBundleName</key><string>Cloppy</string>
  <key>CFBundleExecutable</key><string>Cloppy</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSUIElement</key><true/>
</dict>
</plist>
EOF

# Ad-hoc signature, so macOS can grant the app folder access later (dmg-installer pattern).
codesign --force -s - --identifier com.lez.cloppy "$APP"

echo "Built $APP"
