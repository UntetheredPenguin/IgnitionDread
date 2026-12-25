#!/bin/bash
# Install IgnitionDread ExoLink Builder into ~/Applications/IgnitionDread/ (SteamOS / Linux safe, no sudo required)
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
DEST="$HOME/Applications/IgnitionDread"
mkdir -p "$DEST" "$HOME/.local/share/applications"

BIN="IgnitionDread-ExoLink-Builder-v0.0.22-linux-x86_64"
[ -f "$HERE/$BIN" ] || { echo "Missing $BIN in $HERE" >&2; exit 1; }
cp "$HERE/$BIN" "$DEST/$BIN"
chmod +x "$DEST/$BIN"
for i in "$HERE/icon.png" "$HERE/src/icon.png"; do if [ -f "$i" ]; then cp "$i" "$DEST/icon.png"; break; fi; done

# the files the program makes the app from: beside it (the ZIP) or one folder up (the source)
SHARE=""; for d in "$HERE/share" "$HERE/../share" "$HERE/../../share"; do if [ -d "$d/prebuilt" ]; then SHARE=$d; break; fi; done
[ -n "$SHARE" ] || { echo "Missing the folder share: unpack the whole ZIP first" >&2; exit 1; }
rm -rf "$DEST/share"; cp -R "$SHARE" "$DEST/share"

sed -e "s|@BIN_PATH@|$DEST/$BIN|g" -e "s|^Icon=.*|Icon=$DEST/icon.png|" "$HERE/IgnitionDread-ExoLink-Builder.desktop" > "$HOME/.local/share/applications/IgnitionDread-ExoLink-Builder.desktop"
echo "Installed to $DEST/$BIN"
echo "Desktop shortcut written to $HOME/.local/share/applications/IgnitionDread-ExoLink-Builder.desktop"
echo "On Steam Deck, you can also add $DEST/$BIN as a Non-Steam Game."
