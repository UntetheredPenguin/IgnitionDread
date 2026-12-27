#!/bin/bash
# Compiles the IgnitionDread PC-style Builder & Launcher Mac apps (v0.0.25) from pcstyle/PCStyle.swift.
set -euo pipefail
HERE=$(cd "$(dirname "$0")/.." && pwd)
PC="$HERE/pcstyle"
OUT="$HERE/out"
mkdir -p "$OUT"

command -v swiftc >/dev/null || { echo "[ERROR] Xcode Command Line Tools (swiftc) required." >&2; exit 1; }
swiftc -parse-as-library -O -target arm64-apple-macos14 -o "$OUT/PCStyle" "$PC/PCStyle.swift" "$PC/ReportMask.swift" "$PC/BuildProgress.swift"

kinds="builder launcher"; [ -z "${IGD_HELPER:-}" ] || kinds=builder   # installed in ~/IgnitionDread (pipeline/oneapp.sh): only the app that builds, under the name the player knows
for kind in $kinds; do
  if [ "$kind" = "builder" ]; then
    NAME="IgnitionDread Builder"
    BID="org.ignitiondread.builder"
    [ -z "${IGD_HELPER:-}" ] || NAME="Orbitals Builder"
    DEST="$HERE/$NAME.app"
  else
    NAME="IgnitionDread Launcher"
    BID="org.ignitiondread.launcher"
    DEST="$OUT/$NAME.app"
  fi
  rm -rf "$DEST"
  mkdir -p "$DEST/Contents/MacOS" "$DEST/Contents/Resources/fonts"
  cp "$OUT/PCStyle" "$DEST/Contents/MacOS/PCStyle"
  cat > "$DEST/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>PCStyle</string>
<key>CFBundleIdentifier</key><string>$BID</string>
<key>CFBundleName</key><string>$NAME</string>
<key>CFBundleShortVersionString</key><string>0.0.25</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleIconFile</key><string>builder</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
P
  cp "$PC/builder.icns" "$DEST/Contents/Resources/"
  cp "$PC/fonts/"*.ttf "$PC/fonts/OFL-"*.txt "$DEST/Contents/Resources/fonts/"
  codesign --force --sign - "$DEST" >/dev/null 2>&1 || true
done

rm -f "$OUT/PCStyle"
[ -n "${IGD_HELPER:-}" ] || { echo "Built: $HERE/IgnitionDread Builder.app"; echo "Built: $OUT/IgnitionDread Launcher.app"; }
