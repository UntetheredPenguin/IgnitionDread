#!/bin/bash
# IgnitionDread: one app. Everything about where things live and how the finished app gets into Applications; the building itself is build.sh.
#
#   pipeline/oneapp.sh install                       "Install Orbitals.command": puts the builder in ~/IgnitionDread and Orbitals in Applications
#   pipeline/oneapp.sh build --nup <file> [options]  builds (options of build.sh; --out is for the other apps) and puts the Mac app into Applications
#   pipeline/oneapp.sh update                        downloads the newest version, checks it, and builds again with the settings of the last time
#   pipeline/oneapp.sh deploy                        puts a finished app from "New app" into Applications (used by build)
#
# ~/IgnitionDread: Builder (this folder), Build files (about 20 GB; delete it if you need the space, the next update then takes longer), New app and Previous app (only during an
# update), Update (the last download), Saves (copies of your saves, made by the game's launcher).
# Every removal names its folder as ${x:?}: an empty variable stops the script instead of reaching further up.
set -euo pipefail
HERE=$(cd "$(dirname "$0")/.." && pwd); H=${IGD_HOME:-${HOME:?}/IgnitionDread}; NAME=Orbitals.app; HELPER="Orbitals Builder.app"
BASE=${IGD_BASE:-https://github.com/UntetheredPenguin/IgnitionDread/releases}   # tests: another address, with a key of its own
PUB=${IGD_PUB:-MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEXR7i+rM8IJ04OQ9LnAjIcokyFu5wX6WFKTDJyIgsEdAaqdVCcx686voi8whMueoHF+ryBiATC3VAiCiAwhGIgw==}   # the public half of the update key
LSREG=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
say() { printf '\n== %s\n' "$*"; }
die() { printf '\n[ERROR] %s\n' "$*" >&2; exit 1; }
gb() { df -g "$1" | awk 'END{print $4}'; }
isgame() { [ -d "$1/Contents/PlugIns/GameData.bundle" ]; }   # the game, not the small app that only builds
apps() {   # where Orbitals lives: where it is already, else Applications, else the player's own Applications folder
  if [ -n "${IGD_APPS:-}" ]; then echo "$IGD_APPS"; elif [ -d "/Applications/$NAME" ]; then echo /Applications; elif [ -d "$HOME/Applications/$NAME" ]; then echo "$HOME/Applications"
  elif [ -w /Applications ]; then echo /Applications; else mkdir -p "$HOME/Applications"; echo "$HOME/Applications"; fi
}
ingame() { pgrep -f "^$1/Contents/MacOS/dmhost" >/dev/null 2>&1; }
running() { pgrep -f "^$1/Contents/MacOS/(nxnative|dmhost)" >/dev/null 2>&1; }   # the game or its launcher; the small building app has another program inside

install_builder() {   # $1 = the unpacked builder: its files into $H/Builder, the helper made anew; the old builder stays until the new one is whole
  rm -rf "${H:?}/Builder.new"; mkdir -p "$H/Builder.new"
  ( cd "$1" && tar -cf - --exclude ./work --exclude ./out --exclude './*.app' --exclude .git . ) | ( cd "$H/Builder.new" && tar -xf - )
  xattr -dr com.apple.quarantine "$H/Builder.new" 2>/dev/null || true
  IGD_HELPER=1 bash "$H/Builder.new/tools/build_mac_builder.sh" > "$H/Update/helper.log" 2>&1 || { tail -5 "$H/Update/helper.log"; die "The builder could not be made. Xcode is required: install it from the App Store and open it once"; }
  rm -rf "${H:?}/Builder.old"; [ ! -d "$H/Builder" ] || mv "$H/Builder" "$H/Builder.old"; mv "$H/Builder.new" "$H/Builder"; rm -rf "${H:?}/Builder.old"
}

cmd_install() {
  [ "$(uname -m)" = arm64 ] || die "A Mac with an Apple chip (M1 or later) is required"
  command -v swiftc >/dev/null 2>&1 && xcodebuild -version >/dev/null 2>&1 || die "Xcode is required. Install it from the App Store, open it once, then open this file again"
  mkdir -p "$H/Update" "$H/Saves" "$H/Build files"; say "Setting up Orbitals in $H"
  install_builder "$HERE"; dirname "$HERE" > "$H/Builder/.from"   # where this was unpacked: an earlier version's files may lie beside it
  cat > "$H/Saves/Your saves are in here.txt" <<'T'
These are copies of your Orbitals saves. The launcher makes them each time it opens and after each game.
The game itself keeps its saves in your Library folder. If they are missing there, for example after reinstalling macOS,
the launcher offers to restore them from this folder. To back up everything: copy Orbitals.app and this folder.
T
  local a; a=$(apps)
  if [ ! -d "$a/$NAME" ]; then
    rm -rf "${a:?}/.Orbitals.app.new"; cp -Rcp "$H/Builder/$HELPER" "$a/.Orbitals.app.new" 2>/dev/null || cp -Rp "$H/Builder/$HELPER" "$a/.Orbitals.app.new"; mv "$a/.Orbitals.app.new" "$a/$NAME"; "$LSREG" -f "$a/$NAME" 2>/dev/null || true
    say "Orbitals is in $a"; [ -n "${IGD_NOOPEN:-}" ] || open "$a/$NAME"
  else say "Orbitals is ready to build the new version"; [ -n "${IGD_NOOPEN:-}" ] || open "$H/Builder/$HELPER" --args --page build; fi
  echo "You can delete the folder you downloaded, unless it holds an earlier version whose files you want to use."
}

cmd_build() {
  local mac=0 out="" args=() keep=()
  while [ $# -gt 0 ]; do case "$1" in --out) out=$2; shift ;; --mac) mac=1; args+=("$1"); keep+=("$1") ;; --yes) args+=("$1") ;; *) args+=("$1"); keep+=("$1") ;; esac; shift; done
  case "$out" in ""|/Applications|/Applications/*|"$HOME"/Applications|"$HOME"/Applications/*) out="$H/Apps" ;; esac   # (27 Dec) the other apps never go into Applications (an old choice)
  local n="$H/New app"; mkdir -p "$H/Build files" "$n" "$H/Update"; rm -rf "${H:?}/New app/Orbitals.app.partial"
  [ "$(gb "$H")" -ge "${IGD_MIN_GB:-25}" ] || die "Only $(gb "$H") GB are free on this disk. Please make room: a first build needs about 45 GB, an update about 25 GB"
  printf '%s\n' "${keep[@]}" "--out" "$out" > "$H/last-build.txt"   # an update uses the same choices
  # the app of the last time beside the output: build.sh then takes over the parts that have not changed (clones, no extra space)
  local a; a=$(apps)
  if [ $mac = 1 ] && [ ! -d "$n/$NAME" ] && isgame "$a/$NAME"; then
    if cp -Rcp "$a/$NAME" "$n/$NAME" 2>/dev/null; then [ ! -f "$H/Build files/Orbitals.app.key" ] || cp "$H/Build files/Orbitals.app.key" "$n/$NAME.key"; else rm -rf "${H:?}/New app/Orbitals.app"; fi
  fi
  bash "$HERE/pipeline/build.sh" "${args[@]}" --work "$H/Build files" --out "$n"
  [ ! -f "$n/$NAME.key" ] || cp "$n/$NAME.key" "$H/Build files/Orbitals.app.key"
  if [ -n "$out" ]; then   # the other apps go where the player wants them; one of the same name there is replaced
    mkdir -p "$out"; local f b
    for f in "$n"/*; do b=$(basename "$f"); case "$b" in "$NAME"|"$NAME".*|'*') ;; *) [ ! -d "$out/$b" ] || rm -rf "${out:?}/${b:?}"; mv -f "$f" "$out/" ;; esac; done
  fi
  if [ $mac = 1 ]; then cmd_deploy; fi
}

cmd_deploy() {
  local n="$H/New app/$NAME" a dst prev="$H/Previous app"; a=$(apps); dst="$a/$NAME"
  isgame "$n" || die "The new app is not complete"
  say "Checking the new app"; echo "macOS reads a new app once before its first start. This takes about a minute."
  codesign --verify "$n" 2>/dev/null || die "The new app is damaged. Please build again"
  "$n/Contents/MacOS/nxnative" --first-check >/dev/null 2>&1 || true
  if running "$dst"; then
    say "Update ready"
    # a running game is never closed: this waits until the player leaves it. The launcher's window alone (no dmhost) holds nothing unsaved and is closed
    local i=0
    while running "$dst"; do
      if ingame "$dst"; then [ $((i % 15)) != 0 ] || echo "You are in a game. The update continues when you leave it"
      elif [ $i -ge 1 ]; then pkill -TERM -f "^$dst/Contents/MacOS/nxnative" 2>/dev/null || true; fi
      sleep 2; i=$((i+1))
    done
  fi
  say "Moving Orbitals to $a"
  # a previous app still here means an earlier swap was cut off: it is the only good copy when Applications has none, so it goes back first
  if [ ! -d "$dst" ]; then if isgame "$prev/$NAME"; then mv "$prev/$NAME" "$dst"; elif isgame "$a/.Orbitals.app.old"; then mv "$a/.Orbitals.app.old" "$dst"; fi; fi
  rm -rf "${H:?}/Previous app" "${a:?}/.Orbitals.app.old"; mkdir -p "$prev"
  local same=1 old="$prev/$NAME"; [ "$(stat -f %d "$H")" = "$(stat -f %d "$a")" ] || { same=0; old="$a/.Orbitals.app.old"; }
  if [ $same = 0 ]; then rm -rf "${a:?}/.Orbitals.app.new"; cp -Rp "$n" "$a/.Orbitals.app.new" || { rm -rf "${a:?}/.Orbitals.app.new"; die "There is not enough space in $a"; }; n="$a/.Orbitals.app.new"; fi
  if [ -d "$dst" ]; then mv "$dst" "$old" || die "Orbitals in $a could not be replaced. Please check that you may change this folder"; fi
  if ! mv "$n" "$dst"; then [ ! -d "$old" ] || mv "$old" "$dst"; die "The new app could not be moved to $a. The old one is back"; fi
  "$LSREG" -f "$dst" 2>/dev/null || true; rm -f "${H:?}/Saves/.started"
  if [ -z "${IGD_NOOPEN:-}" ]; then
    say "Starting Orbitals"; open "$dst" || true; local i ok=0
    for i in $(seq 1 90); do [ -e "$H/Saves/.started" ] && { ok=1; break; }; running "$dst" && [ "$i" -gt 40 ] && { ok=1; break; }; sleep 1; done
    if [ $ok = 0 ] && isgame "$old"; then
      rm -rf "${H:?}/New app/failed.app"; mkdir -p "$H/New app"; mv "$dst" "$H/New app/failed.app" && mv "$old" "$dst"; "$LSREG" -f "$dst" 2>/dev/null || true
      die "The new version did not start. Your previous version is back"
    fi
  fi
  rm -rf "${H:?}/Previous app" "${a:?}/.Orbitals.app.old" "${H:?}/New app"; say "Orbitals is ready in $a"
}

field() { plutil -extract "$2" raw -o - "$1" 2>/dev/null; }
newer() { [ "$1" != "$2" ] && [ "$(printf '%s\n%s\n' "$1" "$2" | sort -t. -k1,1n -k2,2n -k3,3n -k4,4n | tail -1)" = "$1" ]; }
get() { curl -fsSL --connect-timeout 20 --speed-limit 1000 --speed-time 60 --retry 2 -A IgnitionDread -o "$2" "$1"; }

cmd_update() {
  local u="$H/Update" j s v n size sum f have d z from=""; mkdir -p "$u"; j="$u/update.json"; s="$u/update.json.sig"; have=$(tr -d 'v \n' < "$HERE/VERSION")
  say "Looking for a newer version"; rm -f "$j" "$s"
  get "$BASE/latest/download/update.json" "$j" && get "$BASE/latest/download/update.json.sig" "$s" || die "The release page could not be reached. Please check your internet connection and try again"
  printf '%s' "$PUB" | base64 -D > "$u/.pub.der"; base64 -D < "$s" > "$u/.sig" 2>/dev/null || true
  /usr/bin/openssl pkey -pubin -inform DER -in "$u/.pub.der" -out "$u/.pub.pem" 2>/dev/null && /usr/bin/openssl dgst -sha256 -verify "$u/.pub.pem" -signature "$u/.sig" "$j" >/dev/null 2>&1 || die "The update could not be verified. Nothing was changed"
  v=$(field "$j" version) || v=""; n=$(field "$j" files.mac.name) || n=""; size=$(field "$j" files.mac.size) || size=""; sum=$(field "$j" files.mac.sha256) || sum=""
  printf '%s' "$v" | grep -Eq '^[0-9]{1,4}(\.[0-9]{1,4}){1,3}$' || die "The update could not be verified. Nothing was changed"
  newer "$v" "$have" || { say "You have the latest version, $have"; return 0; }
  printf '%s' "$n" | grep -Eq '^[A-Za-z0-9][A-Za-z0-9._-]{0,99}\.zip$' && printf '%s' "$sum" | grep -Eq '^[0-9a-f]{64}$' || die "This version has no update for the Mac app. Please download the builder from the release page"
  f="$u/$n"; say "Downloading version $v"
  if [ ! -f "$f" ] || [ "$(shasum -a 256 "$f" | cut -d' ' -f1)" != "$sum" ]; then
    get "$BASE/download/v$v/$n" "$f.part" || { rm -f "$f.part"; die "The download was interrupted. Nothing was changed"; }
    [ "$(stat -f %z "$f.part")" = "$size" ] && [ "$(shasum -a 256 "$f.part" | cut -d' ' -f1)" = "$sum" ] || { rm -f "$f.part"; die "The download is not complete. Nothing was changed. Please try again"; }
    mv -f "$f.part" "$f"; for z in "$u"/*.zip; do [ "$z" = "$f" ] || rm -f "$z"; done   # the download before this one
  fi
  say "Preparing version $v"; rm -rf "${H:?}/Update/unpacked"; mkdir "$u/unpacked"; ditto -xk "$f" "$u/unpacked"
  d=$(find "$u/unpacked" -maxdepth 4 -path '*/pipeline/oneapp.sh' | head -1); [ -n "$d" ] && d=$(cd "$(dirname "$d")/.." && pwd) && [ "$(tr -d 'v \n' < "$d/VERSION")" = "$v" ] || die "The download is not the version it says. Nothing was changed"
  [ ! -f "$H/Builder/.from" ] || from=$(cat "$H/Builder/.from"); install_builder "$d"; [ -z "$from" ] || echo "$from" > "$H/Builder/.from"; rm -rf "${H:?}/Update/unpacked"
  [ -s "$H/last-build.txt" ] || { say "Version $v of the builder is ready. Open Orbitals to build it"; return 0; }
  local a=() l; while IFS= read -r l || [ -n "$l" ]; do a+=("$l"); done < "$H/last-build.txt"
  exec bash "$H/Builder/pipeline/oneapp.sh" build "${a[@]}" --yes
}

c=${1:-}; [ $# = 0 ] || shift
case "$c" in install) cmd_install ;; build) cmd_build "$@" ;; update) cmd_update ;; deploy) cmd_deploy ;; *) sed -n '2,12p' "$0"; exit 64 ;; esac
