#!/bin/bash
# Builds share/ios into share/out/OrbitalsShare.ipa, unsigned (sideload it the same way as the game's IPA).
set -euo pipefail
cd "$(dirname "$0")/ios"
xcodegen generate -q
rm -rf build
xcodebuild -project OrbitalsShare.xcodeproj -scheme OrbitalsShare -configuration Release -sdk iphoneos -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" -quiet build
APP=build/Build/Products/Release-iphoneos/OrbitalsShare.app
mkdir -p ../out build/ipa/Payload
cp -R "$APP" build/ipa/Payload/
xcrun strip -Sx build/ipa/Payload/OrbitalsShare.app/OrbitalsShare   # without the names of the folders it was built in
(cd build/ipa && rm -f ../../../out/OrbitalsShare.ipa && zip -qr ../../../out/OrbitalsShare.ipa Payload)
ls -la ../out/OrbitalsShare.ipa
