#!/bin/bash
# The full game on Android, prepared on this computer: a Mac (called by pipeline/build.sh --android-native) or 64-bit Linux (run it yourself).
# The app itself comes from the Releases page. On Windows: "Prepare Orbitals for Android.bat".
#
#   pipeline/android_native.sh --nup <file.nup> [--out <folder>] [--work <folder>] [--yes] [--send]
#
# 1. downloads the public source this part is based on (android-native/UPSTREAM) and applies our changes (android-native/orbitals-android.patch)
# 2. prepares your game: its code and shaders are translated for Android. Result: <out>/Android/  (your game stays as it is)
# 3. --send: copies the game and the prepared data to a device connected by USB, and installs the app if its .apk is in <out>/Android or in Downloads
# The device can also prepare the game by itself; a computer is only faster.
set -euo pipefail
HERE=$(cd "$(dirname "$0")/.." && pwd); AN=$HERE/android-native; ID=040032B023CA4000
NUP=""; OUT=$HERE/out; WORK=$HERE/work; YES=0; SEND=0
while [ $# -gt 0 ]; do case "$1" in --nup) NUP=$2; shift ;; --out) OUT=$2; shift ;; --work) WORK=$2; shift ;; --yes) YES=1 ;; --send) SEND=1 ;; *) echo "unknown option: $1" >&2; exit 64 ;; esac; shift; done
say() { printf '\n== %s\n' "$*"; }; die() { printf '\n[ERROR] %s\n' "$*" >&2; exit 1; }
ask() { [ $YES = 1 ] && return 0; read -r -p "$1 [y/N] " a; [ "$a" = y ] || [ "$a" = Y ]; }
if [ "$(uname -s)" = Darwin ]; then MAC=1; size_of() { stat -f %z "$1"; }; sha() { shasum -a 256 "$1"; }
else MAC=0; size_of() { stat -c %s "$1"; }; sha() { sha256sum "$1"; }; for t in git curl sha256sum; do command -v $t >/dev/null || die "$t is missing. Install it with your system's package manager (on Debian and Ubuntu: sudo apt install git curl coreutils)"; done; fi
[ -f "$NUP" ] || die "please specify your Orbitals .nup file with --nup"
[ -s "$AN/UPSTREAM" ] && [ -s "$AN/orbitals-android.patch" ] || die "this version of the builder does not include the native Android app"
free=$(df -Pk "$HERE" | awk 'NR==2{print int($4 / 1048576)}'); [ "$free" -ge 8 ] || die "about 8 GB of free disk space is required, but only $free GB is available"
mkdir -p "$OUT/Android" "$WORK"

read -r URL COMMIT < "$AN/UPSTREAM"; BN=$WORK/android-source; STAMP="$COMMIT $(sha "$AN/orbitals-android.patch" | cut -c1-16)"
if [ "$(cat "$BN/.orbitals-stamp" 2>/dev/null)" != "$STAMP" ]; then
  say "Downloading the Android source (public, GPL-3.0-or-later)"
  [ -d "$BN/.git" ] || { git init -q "$BN"; git -C "$BN" remote add origin "$URL"; }
  git -C "$BN" cat-file -e "$COMMIT^{commit}" 2>/dev/null || git -C "$BN" fetch -q --depth 1 origin "$COMMIT" 2>/dev/null || git -C "$BN" fetch -q origin || die "the download failed. Please check your internet connection and start again"
  git -C "$BN" cat-file -e "$COMMIT^{commit}" 2>/dev/null || die "version $COMMIT of the Android source is no longer available. Please download a newer version of this builder"
  git -C "$BN" checkout -q --force --detach "$COMMIT"; git -C "$BN" clean -qfdx -e .online-deps -e .bananative-env   # (also ignored files: an older patch leaves some behind)
  git -C "$BN" apply --whitespace=nowarn "$AN/orbitals-android.patch" || die "our changes do not apply to the Android source"
  echo "$STAMP" > "$BN/.orbitals-stamp"
fi

say "Tools for preparing (once, about 400 MB)"
if [ $MAC = 0 ] && [ ! -s "$BN/.bananative-env" ] && ! command -v micromamba >/dev/null && [ ! -x "$WORK/android-tools/bananative/micromamba" ]; then   # the source's own script only knows the Mac's download
  case $(uname -m) in x86_64) arch=linux-64 ;; aarch64|arm64) arch=linux-aarch64 ;; *) die "this requires 64-bit Linux on an Intel, AMD or ARM processor" ;; esac
  mm=$WORK/android-tools/bananative/micromamba; mkdir -p "$(dirname "$mm")"
  curl -fL --progress-bar -o "$mm.part" "https://github.com/mamba-org/micromamba-releases/releases/latest/download/micromamba-$arch" || die "the download failed. Please check your internet connection and start again"
  chmod +x "$mm.part"; mv "$mm.part" "$mm"
fi
[ -s "$BN/.bananative-env" ] || { mkdir -p "$WORK/android-tools"; "$BN/scripts/bananative.command" setup "$WORK/android-tools"; }
# The game's shaders are packed with a decoder that is part of the game itself (ARM code). The Mac app's build runs it and keeps the result; without that folder the device makes the shaders
UE=$(ls -dt "$WORK"/build/extract/*/ue_shaders 2>/dev/null | head -1 || true); [ -n "$UE" ] && [ -s "$UE/stamp" ] || UE=""
if [ -n "$UE" ]; then export DM_UE_SHADERS=$UE; more=""; say "Preparing the game for Android: code and shaders (10 to 60 minutes the first time)"
else more=--no-shaders; say "Preparing the game for Android: code only (a few minutes)"
  echo "The shaders are not included. The device prepares them in the last step."
  [ $MAC = 0 ] || echo "If you would like this Mac to prepare them as well, build the Mac app first (switch on \"Mac app\" in the builder), then start again."
fi
"$BN/scripts/bananative.command" pack "$NUP" --out "$OUT/Android/$ID-work/android-pack" --work-dir "$WORK/android-pack-work" $more
[ -s "$OUT/Android/$ID-work/android-pack/pack.tsv" ] || die "the preparation did not finish. Start again to continue where it stopped"
echo "Prepared: $OUT/Android/$ID-work ($(du -sh "$OUT/Android/$ID-work" | cut -f1 | tr -d ' '))"

after_note() { [ -n "$UE" ] || echo "After selecting it, press Play. When asked whether to build the shaders first, choose Build them now, then Build shaders. This takes about 30 minutes; keep the device on its charger, with the screen off if you like. If you play before the shaders are ready, the game will stutter while it prepares them."; }
by_hand() { cat <<T

To copy it yourself: make a folder "Orbitals" in the device's storage and put two things into it:
  1. your game file:   $NUP
  2. this folder:      $OUT/Android/$ID-work
Then open the app, tap Allow access to files, and choose the game file there. It finds the prepared data by itself.
T
after_note; }
[ $SEND = 1 ] || { by_hand; exit 0; }

say "Sending to your device"
ADB=$(command -v adb || true); for a in "$HOME/Library/Android/sdk/platform-tools/adb" /opt/homebrew/bin/adb; do [ -n "$ADB" ] || { [ -x "$a" ] && ADB=$a; }; done
if [ -z "$ADB" ] && [ $MAC = 0 ]; then echo "Google's small USB tool (adb) is missing. Install it (on Debian and Ubuntu: sudo apt install adb) and start again. The prepared files are kept."; by_hand; exit 0; fi
if [ -z "$ADB" ]; then ask "Google's small USB tool (adb) is missing. Would you like to install it with Homebrew?" && HOMEBREW_NO_AUTO_UPDATE=1 brew install --cask android-platform-tools || { by_hand; exit 0; }; ADB=$(command -v adb) || die "adb was not installed"; fi
found=0; for try in 1 2 3; do
  list=$("$ADB" devices | awk 'NR>1 && NF>=2 {print $1, $2}'); ok=$(echo "$list" | awk '$2=="device"{print $1}')
  [ -n "$ok" ] && { found=1; break; }
  if echo "$list" | grep -q unauthorized; then echo "Please check the device and allow USB debugging for this computer (tick \"Always allow\")."
  else cat <<'T'
No device found. On the device:
  1. Settings, About: tap "Build number" seven times. That switches on the developer options.
  2. Settings, System, Developer options: switch on "USB debugging".
  3. Connect it to this computer with a USB cable that can carry data, and allow the question on its screen.
T
  fi
  [ $YES = 1 ] && break; read -r -p "Press Return to look again. " _
done
[ $found = 1 ] || { by_hand; exit 0; }
name() { "$ADB" -s "$1" shell getprop ro.product.model 2>/dev/null | tr -d '\r'; }
n=$(echo "$ok" | wc -l | tr -d ' '); DEV=$ok
if [ "$n" -gt 1 ]; then
  [ $YES = 1 ] && { echo "$n devices are connected. Please connect only the one you want to use."; by_hand; exit 0; }
  echo "More than one device is connected:"; i=0; for s in $ok; do i=$((i+1)); echo "  $i) $(name "$s")"; done
  read -r -p "Which one? [1-$n] " i; DEV=$(echo "$ok" | sed -n "${i:-0}p"); [ -n "$DEV" ] || die "no device was selected"
fi
sh_() { "$ADB" -s "$DEV" shell "$@" < /dev/null | tr -d '\r'; }
echo "Device: $(name "$DEV"), Android $(sh_ getprop ro.build.version.release), $(( $(sh_ cat /proc/meminfo | awk '/MemTotal/{print $2}') / 1000000 )) GB of memory"
T=/sdcard/Orbitals; F="$T/$(basename "$NUP" | tr -d "'\"\`\$\\\\")"; size=$(size_of "$NUP"); have=$(sh_ "stat -c %s '$F' 2>/dev/null" || true)
kb=$(sh_ df -k /sdcard | awk 'END{print $(NF-2)}'); need=$(( ( $([ "$have" = "$size" ] && echo 0 || echo $size) / 1024 + $(du -sk "$OUT/Android/$ID-work" | cut -f1) ) * 105 / 100 ))
[ "$kb" -gt "$need" ] || die "the device has $((kb / 1048576)) GB of free storage, but $((need / 1048576 + 1)) GB is required"
sh_ mkdir -p "$T"
if [ "$have" = "$size" ]; then echo "Your game file is already on the device."; else say "Copying your game ($((size / 1073741824)) GB). This takes a few minutes; please leave the cable connected"; "$ADB" -s "$DEV" push "$NUP" "$F" || die "copying was interrupted. Please check the cable and start again"; fi
say "Copying the prepared data"; sh_ rm -rf "$T/$ID-work/android-pack"; sh_ mkdir -p "$T/$ID-work"; "$ADB" -s "$DEV" push "$OUT/Android/$ID-work/android-pack" "$T/$ID-work/" || die "copying was interrupted. Please start again"
APK=$(ls -t "$OUT"/Android/IgnitionDread-Android*.apk "$HOME"/Downloads/IgnitionDread-Android*.apk 2>/dev/null | head -1 || true)
if [ -n "$APK" ]; then say "Installing the app"; "$ADB" -s "$DEV" install -r "$APK" || echo "The app was not installed. Copy $(basename "$APK") to the device and open it there."; else echo "Now install the app by downloading IgnitionDread-Android from the Releases page on the device."; fi
say "Done. Open the app on the device, tap Allow access to files, and select the game file in the Orbitals folder."
after_note
