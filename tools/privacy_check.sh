#!/bin/bash
# Refuse to publish anything that identifies the machine or person it was made on.
#
#   tools/privacy_check.sh            scan every tracked and untracked (not ignored) file, and the commit history's metadata
#   tools/privacy_check.sh --staged   scan only what is staged (the pre-commit hook runs this)
#
# The identifiers are read from THIS Mac when the script runs (user and full name, computer and host names, hardware UUID and serial,
# MAC and IP addresses, git identities, home folder); none of them is stored in the repository. Extra words to refuse can be listed,
# one per line, in .git/privacy-extra (inside .git, so never committed).
# Exit 0 = clean, 1 = something found (each hit is printed with the file and line, the matching value masked).
set -u
cd "$(dirname "$0")/.." && cd "$(git rev-parse --show-toplevel)" || exit 2
mode=${1:-all}

terms=()
add() { local v; v=$(printf '%s' "$1" | tr -d '\r'); [ ${#v} -ge 4 ] && terms+=("$v"); }
add "$(id -un)"
add "$(id -F 2>/dev/null)"
for w in $(id -F 2>/dev/null); do add "$w"; done
add "$HOME"
add "$(scutil --get ComputerName 2>/dev/null)"
add "$(scutil --get LocalHostName 2>/dev/null)"
add "$(scutil --get HostName 2>/dev/null)"
add "$(hostname -s)"
add "$(ioreg -rd1 -c IOPlatformExpertDevice 2>/dev/null | awk -F'"' '/IOPlatformUUID/{print $4}')"
# paired iPhones / iPads (their UDIDs end up in Xcode device lists and logs)
for u in $(perl -e 'alarm 20; exec @ARGV' xcrun xctrace list devices 2>/dev/null | grep -o '([0-9A-Fa-f-]\{24,\})' | tr -d '()' | sort -u); do add "$u"; done
add "$(ioreg -rd1 -c IOPlatformExpertDevice 2>/dev/null | awk -F'"' '/IOPlatformSerialNumber/{print $4}')"
for m in $( { ifconfig 2>/dev/null | awk '/ether /{print $2}'; networksetup -listallhardwareports 2>/dev/null | awk '/Ethernet Address/{print $3}'; } | tr 'A-F' 'a-f' | sort -u); do case $m in ff:ff:ff:ff:ff:ff) continue ;; esac; [ "$(echo "$m" | tr ':' '\n' | grep -vc '^00$')" -le 1 ] && continue; add "$m"; add "$(echo "$m" | tr -d ':')"; done   # placeholder MACs (broadcast, or at most one non-zero byte such as a virtual interface's 02:00:00:00:00:00) identify nothing
for a in $(ifconfig 2>/dev/null | awk '/inet6? /{print $2}' | grep -vE '^(127\.|::1$|fe80:)' | sed 's/%.*//' | sort -u); do add "$a"; done
for k in user.name user.email; do for scope in --global --system; do add "$(git config $scope $k 2>/dev/null)"; done; done
for e in $(git config --global --get-regexp '^user\.' 2>/dev/null | awk '{print $2}'); do add "$e"; done
[ -f .git/privacy-extra ] && while IFS= read -r l; do add "$l"; done < .git/privacy-extra
# Words that are part of the project itself and would otherwise match a short first name etc. are not special-cased: rename instead.

[ ${#terms[@]} -gt 0 ] || { echo "privacy_check: could not read any identifiers" >&2; exit 2; }
pat=$(printf '%s\n' "${terms[@]}" | sort -u | sed 's/[][\.*^$/+?(){}|]/\\&/g' | paste -sd'|' -)

found=0
mask() { sed -E "s/($pat)/[REDACTED]/Ig"; }
if [ "$mode" = --staged ]; then
  files=$(git diff --cached --name-only --diff-filter=ACMR)
  for f in $files; do
    hit=$(git show ":$f" 2>/dev/null | LC_ALL=C grep -naiE "$pat" | mask); [ -n "$hit" ] && { echo "$hit" | sed "s|^|$f:|"; found=1; }
    echo "$f" | LC_ALL=C grep -qiE "$pat" && { echo "file name: $(echo "$f" | mask)"; found=1; }
  done
else
  files=$(git ls-files -co --exclude-standard)
  for f in $files; do
    [ -f "$f" ] || continue
    hit=$(LC_ALL=C grep -naiE "$pat" "$f" | mask); [ -n "$hit" ] && { echo "$hit" | sed "s|^|$f:|"; found=1; }
    echo "$f" | LC_ALL=C grep -qiE "$pat" && { echo "file name: $(echo "$f" | mask)"; found=1; }
  done
  if git rev-parse -q --verify HEAD >/dev/null; then
    hit=$(git log --all --format='%an %ae %cn %ce %B' | LC_ALL=C grep -naiE "$pat" | mask); [ -n "$hit" ] && { echo "$hit" | sed 's|^|history: |'; found=1; }
    git log --all --format='%ad %cd' --date=format:%z | grep -qv '+0000 +0000' && { echo "history: a commit carries a time zone other than UTC (use tools/commit.sh)"; found=1; }
  fi
fi
# Identities the repo's own config would put on the next commit
for k in user.name user.email; do git config --local "$k" | LC_ALL=C grep -qiE "$pat" && { echo "git config $k identifies you"; found=1; }; done
# Metadata inside images (camera, GPS, author fields) is not inspected here: export screenshots with tools/strip_meta.sh
if [ $found = 1 ]; then echo "privacy_check: FAILED (values masked above)" >&2; exit 1; fi
echo "privacy_check: clean (${#terms[@]} identifiers checked)"
