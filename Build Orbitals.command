#!/bin/bash
# Double-click this file to build Orbitals for your Mac (and optionally iPhone/iPad and the viewer apps).
# It asks for your game file and a few choices, then runs pipeline/build.sh in this Terminal window.
cd "$(dirname "$0")" || exit 1
ask_file() {
  osascript -e 'POSIX path of (choose file with prompt "Choose your Orbitals game file (.nup)")' 2>/dev/null
}
choose() {   # $1 = prompt, $2 = preselected item (or ""), rest = items; prints the chosen items, one per line
  local p=$1 d=$2; shift 2; local list=""; for i in "$@"; do list="$list\"$i\","; done; list=${list%,}
  local def=""; [ -n "$d" ] && def="default items {\"$d\"}"
  osascript -e "set r to choose from list {$list} with prompt \"$p\" with multiple selections allowed empty selection allowed $def" \
            -e 'if r is false then return ""' -e 'set AppleScript'"'"'s text item delimiters to linefeed' -e 'return r as text' 2>/dev/null
}
echo "Orbitals Builder"
echo "================"
NUP=$(ask_file); [ -n "$NUP" ] || { echo "No game file was selected."; exit 1; }
echo "Game file: $NUP"
T=$(choose "What would you like to build? (Cmd-click to select several)" "Mac app" "Mac app" "iPhone / iPad app (.ipa)" "ExoLink for iPhone / iPad" "ExoLink for Android" "ExoLink for PC")
[ -n "$T" ] || { echo "Nothing was selected."; exit 1; }
O=$(choose "Default settings, which can be changed later in the launcher. Cmd-click to select several, or none:" "" "Start in a window" "30 fps" "Screen sharing off" "Without online play")
args=(--nup "$NUP")
while IFS= read -r t; do case $t in
  "Mac app") args+=(--mac) ;; "iPhone / iPad app (.ipa)") args+=(--ios) ;; "ExoLink for iPhone / iPad") args+=(--viewer-ios) ;;
  "ExoLink for Android") args+=(--viewer-android) ;; "ExoLink for PC") args+=(--viewer-pc) ;; esac; done <<< "$T"
while IFS= read -r o; do case $o in
  "Start in a window") args+=(--window) ;; "30 fps") args+=(--fps 30) ;; "Screen sharing off") args+=(--no-share) ;; "Without online play") args+=(--no-online) ;; esac; done <<< "$O"
echo "Running: pipeline/build.sh ${args[*]}"
pipeline/build.sh "${args[@]}"
rc=$?
[ $rc = 0 ] && open out 2>/dev/null
echo; echo "Finished (exit $rc). You can close this window."
exit $rc
