#!/bin/bash
# IgnitionDread Builder (v0.0.26): turns your own Orbitals .nup into a Mac app, iPhone/iPad app, and ExoLink apps.
#
#   pipeline/build.sh --nup "/path/to/Orbitals [040032B023CA4000][v327680].nup" [options]
#
# Targets (default: --mac):
#   --mac                     Mac app with PC-style IgnitionDread Launcher
#   --ios                     iPhone / iPad app (see --ios-variant)
#   --ios-variant <mode>      native+lite (default) | lite (unsigned .ipa or Lite XcodeGen bundle)
#   --android-lite            ExoLink app for Android (OrbitalsExoLink.apk; also --viewer-android)
#   --android-native          the full game on Android: prepares your game for it (pipeline/android_native.sh)
#   --android-send            ... and copies it to the device connected by USB
#   --viewer-ios              Alias for --ios --ios-variant lite
#   --viewer-pc               PC viewer (if present)
#
# Default settings baked into the apps:
#   --fps 30|60               frame rate (default 60)
#   --window                  start in a window (default: full screen)
#   --pacing link|low         frame pacing (default: low latency)
#   --no-share                local screen sharing off by default
#   --no-fullscreen-each      each player sees a full picture while sharing: off by default
#   --no-online               without online play (included by default; the Mac app then runs in the macOS App Sandbox)
#   --no-sandbox              an online Mac app without the App Sandbox
#
# Other: --out <folder> (default: ./out), --work <folder> (default: ./work), --yes (no prompts)
set -euo pipefail
HERE=$(cd "$(dirname "$0")/.." && pwd)
NUP=""; OUT=$HERE/out; WORK=$HERE/work; YES=0
T_MAC=0; T_IOS=0; IOS_VARIANT="native+lite"; T_VAND=0; T_VPC=0; T_AND=0; AND_SEND=0
FPS=60; FULLSCREEN=1; PACING=0; SHARE=1; FULLEACH=1; ONLINE=1; SANDBOX=1
while [ $# -gt 0 ]; do
  case "$1" in
    --nup) NUP=$2; shift ;;
    --mac) T_MAC=1 ;; --ios) T_IOS=1 ;; --ios-variant) IOS_VARIANT=$2; shift ;;
    --viewer-ios) T_IOS=1; IOS_VARIANT="lite" ;;
    --android-lite|--viewer-android) T_VAND=1 ;; --viewer-pc) T_VPC=1 ;;
    --android-native) T_AND=1 ;; --android-send) T_AND=1; AND_SEND=1 ;;
    --fps) FPS=$2; shift ;; --window) FULLSCREEN=0 ;; --pacing) [ "$2" = link ] && PACING=1 || PACING=0; shift ;;
    --no-share) SHARE=0 ;; --no-fullscreen-each) FULLEACH=0 ;; --online) ONLINE=1 ;; --no-online) ONLINE=0 ;; --no-sandbox) SANDBOX=0 ;;
    --out) OUT=$2; shift ;; --work) WORK=$2; shift ;; --yes) YES=1 ;;
    -h|--help) sed -n '2,25p' "$0"; exit 0 ;;
    *) echo "unknown option: $1 (see --help)" >&2; exit 64 ;;
  esac; shift
done
[ $((T_MAC + T_IOS + T_VAND + T_VPC + T_AND)) -gt 0 ] || T_MAC=1
say() { printf '\n== %s\n' "$*"; }
die() { printf '\n[ERROR] %s\n' "$*" >&2; exit 1; }
ask() { [ $YES = 1 ] && return 0; read -r -p "$1 [y/N] " a; [ "$a" = y ] || [ "$a" = Y ]; }

# ---------- .nup ownership gate (required for ALL targets including Lite) ----------
[ -n "$NUP" ] || die "please specify your own Orbitals .nup file with --nup"
[ -f "$NUP" ] || die "game file not found: $NUP"
python3 - "$NUP" <<'PY' || die "this file is not a valid .nup game file"
import sys
with open(sys.argv[1], "rb") as f:
    h = f.read(8)
assert len(h) == 8 and h[:4] == b"NUP\x01" and h[6:8] == b"\x01\x00"
PY

# ---------- requirements ----------
say "Checking this Mac"
[ "$(uname -m)" = arm64 ] || die "a Mac with an Apple chip is required (M1 or later)"
need_game=$T_MAC
[ "$T_IOS" = 1 ] && [ "$IOS_VARIANT" = "native+lite" ] && need_game=$((need_game + 1))
if [ $need_game -gt 0 ]; then
  xcodebuild -version >/dev/null 2>&1 || die "Xcode is required. Open it once, then select it with: sudo xcode-select -s /Applications/Xcode.app"
  xcrun -f metal >/dev/null 2>&1 || { echo "Xcode's Metal toolchain is not installed."; ask "Would you like to download it now?" && xcodebuild -downloadComponent MetalToolchain || die "the Metal toolchain is required"; }
fi
command -v brew >/dev/null || die "Homebrew is required; see https://brew.sh"
missing=(); for t in git xcodegen zstd glslangValidator python3; do command -v "$t" >/dev/null || missing+=("$t"); done
if [ ${#missing[@]} -gt 0 ]; then
  pk=(); for t in "${missing[@]}"; do case $t in glslangValidator) pk+=(glslang) ;; python3) pk+=(python@3.13) ;; *) pk+=("$t") ;; esac; done
  echo "Missing tools: ${missing[*]}"; ask "Would you like to install them with Homebrew (brew install ${pk[*]})?" && HOMEBREW_NO_AUTO_UPDATE=1 brew install "${pk[@]}" || die "missing tools: ${missing[*]}"
fi
PY=$(command -v python3)
"$PY" -c 'import sys, platform; assert sys.version_info >= (3, 12) and platform.machine() == "arm64"' 2>/dev/null \
  || die "Python 3.12 or newer for Apple silicon is required. Install it with: brew install python@3.13"
mkdir -p "$WORK" "$OUT"

# ---------- an update: the finished work of an earlier version beside this one ----------
# Everything the new version did not change (the game's code, the shaders) is then taken over instead of being made again. The copy shares its data with the original
# (same disk only), so it takes hardly any space; the earlier version's folder is not changed and can be deleted afterwards.
if [ $need_game -gt 0 ] && [ ! -e "$WORK/build" ] && [ ! -e "$WORK/nxnative" ]; then
  up=$(dirname "$HERE"); places=("$up"/*/work); case "$(basename "$up")" in IgnitionDread*) places+=("$(dirname "$up")"/IgnitionDread*/work "$(dirname "$up")"/IgnitionDread*/*/work) ;; esac
  # installed in ~/IgnitionDread (oneapp.sh): the versions beside it, those beside the folder this one was unpacked in, and Downloads
  if [ "$(basename "$HERE")" = Builder ] && [ -f "$HERE/.from" ]; then f=$(cat "$HERE/.from"); places+=("$up"/*/*/work "$f"/work "$f"/*/work "$HOME"/Downloads/IgnitionDread*/work "$HOME"/Downloads/IgnitionDread*/*/work); fi
  earlier=""
  for d in "${places[@]}"; do
    [ -d "$d/build" ] && [ -d "$d/nxnative/.git" ] && ls "$d"/build/patched_*.key >/dev/null 2>&1 || continue   # (a build that got past the long first part)
    [ "$(stat -f %d "$d")" = "$(stat -f %d "$WORK")" ] || continue
    [ -z "$earlier" ] || [ "$d/build" -nt "$earlier/build" ] && earlier=$d
  done
  if [ -n "$earlier" ] && ask "An earlier version was found in the folder \"$(basename "$(dirname "$earlier")")\". Would you like to use its files? The update is then much faster."; then
    say "Taking over the earlier version's files"
    rm -rf "$WORK/taking-over"; mkdir "$WORK/taking-over"
    if cp -Rcp "$earlier/build" "$earlier/nxnative" "$WORK/taking-over/"; then mv "$WORK/taking-over/nxnative" "$WORK/taking-over/build" "$WORK/"
    else echo "That did not work. Everything will be made again."; fi
    rm -rf "$WORK/taking-over"
  fi
fi

if [ $need_game -gt 0 ]; then
  if [ ! -x "$WORK/venv/bin/python" ]; then
    say "Python packages (once)"
    "$PY" -m venv "$WORK/venv"
    "$WORK/venv/bin/python" -m pip install -q --upgrade pip
    "$WORK/venv/bin/python" -m pip install -q lz4 "capstone>=5,<6" fonttools nsz zbic "backports.zstd; python_version < '3.14'"
  fi
  VPY=$WORK/venv/bin/python

  BASE=$(cat "$HERE/patches/nxnative.base")
  PATCH=$HERE/patches/nxnative.patch
  PRIVATE_PATCH=$HERE/patches/private.patch
  STAMP=$(shasum -a 256 "$PATCH" | cut -c1-16)
  NX=$WORK/nxnative
  # only the version that is needed, not the project's whole history; a transfer that stands still is given up after a minute and tried again
  if ! git -C "$NX" cat-file -e "$BASE^{commit}" 2>/dev/null; then
    say "Downloading nxnative (public, MIT licence; about 110 MB)"
    [ -d "$NX/.git" ] || git init -q "$NX"
    git -C "$NX" remote get-url origin >/dev/null 2>&1 || git -C "$NX" remote add origin https://github.com/seedds/nxnative.git
    for try in 1 2 3; do
      git -C "$NX" -c http.lowSpeedLimit=1000 -c http.lowSpeedTime=60 fetch -q --depth 1 origin "$BASE" && break
      [ $try = 3 ] && die "nxnative could not be downloaded. Please check your internet connection and start again"
      echo "The download was interrupted. Trying again ($((try + 1)) of 3)"; sleep 5
    done
  fi
  if [ "$(cat "$NX/.orbitals-patch" 2>/dev/null)" != "$BASE $STAMP" ]; then
    say "Applying the Orbitals changes"
    git -C "$NX" cat-file -e "$BASE^{commit}" 2>/dev/null || die "nxnative version $BASE is not available"
    git -C "$NX" reset -q --hard "$BASE" && git -C "$NX" clean -qfdx
    git -C "$NX" apply "$PATCH" || die "the Orbitals changes do not apply"
    [ -s "$PRIVATE_PATCH" ] && { git -C "$NX" apply "$PRIVATE_PATCH" || die "private.patch does not apply"; }
    cp "$NX/dm/games/settings.tsv" "$NX/.orbitals-settings.tsv"
    [ -f "$NX/dm/games/040032B023CA4000/game.tsv" ] && cp "$NX/dm/games/040032B023CA4000/game.tsv" "$NX/.orbitals-game.tsv"
    echo "$BASE $STAMP" > "$NX/.orbitals-patch"
  fi
  S=$NX/dm/games/settings.tsv
  cp "$NX/.orbitals-settings.tsv" "$S"
  setdef() { awk -F'\t' -v OFS='\t' -v k="$1" -v v="$2" '$1==k{$4=v}1' "$S" > "$S.tmp" && mv "$S.tmp" "$S"; }
  setdef DM_FULLSCREEN "$FULLSCREEN"; setdef DM_PRESENT_LINK "$PACING"
  setdef DM_SHARE "0|$SHARE"; setdef DM_SHARE_FULL "$FULLEACH"
  P=$NX/dm/games/040032B023CA4000/game.tsv
  [ -f "$P" ] && { cp "$NX/.orbitals-game.tsv" "$P"; sed -i '' -E "s/^fps_target[[:space:]].*/fps_target	$FPS/" "$P"; }
  export DM_BUILD_ONLINE=$ONLINE
fi

build_game() {
  local plat=$1 name=Orbitals
  [ "$plat" = mac-app ] && [ -d "$OUT/$name.app" ] && [ ! -d "$OUT/$name.app/Contents/PlugIns/GameData.bundle" ] && rm -rf "$OUT/$name.app"
  say "Building the $([ "$plat" = mac-app ] && echo Mac || echo iPhone/iPad) app"
  ( cd "$NX" && HOMEBREW_NO_AUTO_UPDATE=1 "$VPY" scripts/build_ipa_from_nsp.py "$NUP" --platform "$plat" --work-dir "$WORK/build" --progress lines \
      -o "$OUT/$name$([ "$plat" = mac-app ] && echo .app || echo .ipa)" )
}
sandbox() {
  local app="$OUT/Orbitals.app"
  codesign --force --sign - --entitlements "$HERE/pipeline/sandbox-host.entitlements" "$app/Contents/MacOS/dmhost" >/dev/null 2>&1 &&
  codesign --force --sign - --entitlements "$HERE/pipeline/sandbox-app.entitlements" "$app" >/dev/null 2>&1 || true
}
if [ $T_MAC = 1 ]; then
  build_game mac-app
  [ $ONLINE = 1 ] && [ $SANDBOX = 1 ] && sandbox
fi
if [ $T_IOS = 1 ]; then
  if [ "$IOS_VARIANT" = "lite" ]; then
    say "ExoLink for iPhone / iPad"
    ( cd "$HERE/share" && ./build_ios_client.sh ) && cp -f "$HERE/share/out/OrbitalsShare.ipa" "$OUT/OrbitalsExoLink.ipa"
  else
    build_game ios
  fi
fi
if [ $T_VAND = 1 ]; then
  say "ExoLink for Android"
  swift "$HERE/tools/unlock.swift" "$NUP" "$HERE/share/prebuilt/ExoLink-Android.locked" "$OUT/OrbitalsExoLink.apk" || die "ExoLink for Android could not be unlocked with this game file"
fi
if [ $T_AND = 1 ]; then
  a=(--nup "$NUP" --out "$OUT" --work "$WORK"); [ $YES = 1 ] && a+=(--yes); [ $AND_SEND = 1 ] && a+=(--send)
  "$HERE/pipeline/android_native.sh" "${a[@]}"
fi
if [ $T_VPC = 1 ]; then
  say "ExoLink for PC"
  for t in Windows:OrbitalsExoLink.exe Linux:OrbitalsExoLink-Linux; do
    swift "$HERE/tools/unlock.swift" "$NUP" "$HERE/share/prebuilt/ExoLink-${t%%:*}.locked" "$OUT/${t#*:}" || die "ExoLink for PC could not be unlocked with this game file"
  done
  chmod +x "$OUT/OrbitalsExoLink-Linux"
fi

say "Done. Your files are in: $OUT"
ls -1 "$OUT"
