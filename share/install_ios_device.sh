#!/bin/bash
# Builds Orbitals Share signed with your Xcode account (automatic signing) and installs it on a connected iPhone / iPad.
#   share/install_ios_device.sh [device UDID] [team ID]
# Default device: the first available physical iPhone; default team: the OU of the newest "Apple Development" certificate in the keychain.
set -euo pipefail
cd "$(dirname "$0")/ios"
DEV=${1:-$(xcrun devicectl list devices 2>/dev/null | awk '/ available/ && !/unavailable/ && /physical/ && /iPhone|iPad/ {for (i=1;i<=NF;i++) if ($i ~ /^[0-9A-F]{8}-[0-9A-F]{16}$/) {print $i; exit}}')}
[ -n "$DEV" ] || { echo "no available iPhone / iPad: connect one (USB or the same Wi-Fi) and unlock it" >&2; exit 2; }
if [ -n "${2:-}" ]; then TEAM=$2; else
  TEAM=$(security find-certificate -a -c "Apple Development" -p 2>/dev/null | python3 -c '
import sys, subprocess, re
pems = re.findall(r"-----BEGIN CERTIFICATE-----.*?-----END CERTIFICATE-----", sys.stdin.read(), re.S)
best = None
for p in pems:
    o = subprocess.run(["openssl", "x509", "-noout", "-subject", "-startdate", "-nameopt", "multiline"], input=p, capture_output=True, text=True).stdout
    ou = re.search(r"organizationalUnitName\s*=\s*(\S+)", o); nb = re.search(r"notBefore=(.*)", o)
    if ou and nb:
        t = subprocess.run(["date", "-j", "-f", "%b %d %H:%M:%S %Y %Z", nb.group(1).strip(), "+%s"], capture_output=True, text=True).stdout.strip() or "0"
        if not best or int(t) > best[0]: best = (int(t), ou.group(1))
print(best[1] if best else "")
')
fi
[ -n "$TEAM" ] || { echo "no Apple Development certificate: add your Apple ID in Xcode > Settings > Accounts" >&2; exit 2; }
echo "device $DEV, team $TEAM"
xcodegen generate -q
xcodebuild -project OrbitalsShare.xcodeproj -scheme OrbitalsShare -configuration Release -destination "id=$DEV" -derivedDataPath build-signed \
  CODE_SIGNING_ALLOWED=YES CODE_SIGNING_REQUIRED=YES CODE_SIGN_STYLE=Automatic DEVELOPMENT_TEAM="$TEAM" CODE_SIGN_IDENTITY="Apple Development" \
  -allowProvisioningUpdates -allowProvisioningDeviceRegistration -quiet build
xcrun devicectl device install app --device "$DEV" build-signed/Build/Products/Release-iphoneos/OrbitalsShare.app
echo "installed. First start: allow Local Network. If iOS says 'Untrusted Developer': Settings > General > VPN & Device Management > trust your Apple ID."
