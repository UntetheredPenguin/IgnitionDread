#!/bin/bash
# Builds share/android into share/out/OrbitalsShare.apk without Gradle: aapt2, javac, d8, zipalign, apksigner from the Android SDK.
# Signed with the local debug key (~/.android/debug.keystore, made on first use). Install: adb install -r share/out/OrbitalsShare.apk
set -euo pipefail
cd "$(dirname "$0")/android"
SDK="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/Library/Android/sdk}}"
[ -d "$SDK" ] || [ ! -d "$HOME/Android/Sdk" ] || SDK="$HOME/Android/Sdk"
BT_VER=$(ls "$SDK/build-tools" 2>/dev/null | sort -V | tail -1)
[ -d "$SDK/build-tools/34.0.0" ] && BT_VER="34.0.0"
BT="$SDK/build-tools/$BT_VER"
PLAT_VER=$(ls "$SDK/platforms" 2>/dev/null | sort -V | tail -1)
[ -f "$SDK/platforms/android-34/android.jar" ] && PLAT_VER="android-34"
AJ="$SDK/platforms/$PLAT_VER/android.jar"
B=build; OUT=../out
mkdir -p "$B" "$OUT"
find "$B" -mindepth 1 -delete
"$BT/aapt2" compile --dir res -o "$B/res.zip"
"$BT/aapt2" link -I "$AJ" --manifest AndroidManifest.xml -A assets -o "$B/base.apk" "$B/res.zip" --java "$B/gen" --min-sdk-version 26 --target-sdk-version 34 ${EXO_TEST_PKG:+--rename-manifest-package "$EXO_TEST_PKG"} ${EXO_TEST_VER:+--version-name "$EXO_TEST_VER" --replace-version}
mkdir -p "$B/classes" "$B/dex"
javac -nowarn -Xlint:-options --release 8 -classpath "$AJ" -d "$B/classes" $(find src "$B/gen" -name '*.java')
"$BT/d8" --release --min-api 26 --lib "$AJ" --output "$B/dex" $(find "$B/classes" -name '*.class')
cp "$B/base.apk" "$B/unsigned.apk"
(cd "$B/dex" && zip -q -u ../unsigned.apk classes.dex)
# The online link (online GameShare, android/PLAN_online_gameshare.md): the hosts' own C files (Banana Native's ldn_link.c variant, ldn_rendezvous.c,
# hle_sharelink.c, Monocypher) beside jni/hle.h (logging only) → lib/arm64-v8a/libsharelink.so
BN="${BN_TREE:-/nonexistent}"   # (25 Dec) always the published copies in jni/deps, unless BN_TREE names another folder
[ -d "$BN/dm/host" ] || BN_DEPS="$(pwd)/jni/deps"
NDK="$SDK/ndk/$(ls "$SDK/ndk" | sort -V | tail -1)"
case "$(uname -s)" in
  Darwin) HOST_TAG="darwin-x86_64" ;;
  Linux) HOST_TAG="linux-x86_64" ;;
  MINGW*|MSYS*|CYGWIN*) HOST_TAG="windows-x86_64" ;;
  *) HOST_TAG="$(ls "$NDK/toolchains/llvm/prebuilt" | head -1)" ;;
esac
[ -d "$NDK/toolchains/llvm/prebuilt/$HOST_TAG" ] || HOST_TAG="$(ls "$NDK/toolchains/llvm/prebuilt" | head -1)"
CC="$NDK/toolchains/llvm/prebuilt/$HOST_TAG/bin/aarch64-linux-android26-clang"
J="$B/jni"; mkdir -p "$J/host" "$J/third_party/monocypher" "$J/third_party/dht" "$B/lib/lib/arm64-v8a"
cp jni/hle.h jni/link_jni.c "$J/host/"
if [ -n "${BN_DEPS:-}" ]; then
  cp "$BN_DEPS/host/"* "$J/host/"
  cp "$BN_DEPS/third_party/monocypher/"* "$J/third_party/monocypher/"
  cp "$BN_DEPS/third_party/dht/"* "$J/third_party/dht/"
else
  cp "$BN/dm/host/hle_net.h" "$BN/dm/host/ldn_link.c" "$BN/dm/host/ldn_rendezvous.c" "$BN/dm/host/hle_sharelink.c" "$J/host/"
  cp "$BN/dm/third_party/monocypher/monocypher.c" "$BN/dm/third_party/monocypher/monocypher.h" "$J/third_party/monocypher/"
  cp "$BN/dm/third_party/dht/dht.c" "$BN/dm/third_party/dht/dht.h" "$J/third_party/dht/"
fi
"$CC" -shared -fPIC -O2 -DDHT_SEARCH_RETRANSMIT=2 -Wall -Wno-unused-function -o "$B/lib/lib/arm64-v8a/libsharelink.so" "$J/host/link_jni.c" "$J/host/ldn_link.c" "$J/host/ldn_rendezvous.c" \
    "$J/host/hle_sharelink.c" "$J/third_party/monocypher/monocypher.c" "$J/third_party/dht/dht.c" -llog
(cd "$B/lib" && zip -q -u ../unsigned.apk lib/arm64-v8a/libsharelink.so)
# the update button needs the key of the update files (only the ready-made app has it): a copy built here shows no button. EXO_UPDATE_CONF: that file; EXO_TEST_PKG: another package name for tests
if [ -n "${EXO_UPDATE_CONF:-}" ]; then mkdir -p "$B/conf/assets" && cp "$EXO_UPDATE_CONF" "$B/conf/assets/update.txt" && (cd "$B/conf" && zip -q -u ../unsigned.apk assets/update.txt); fi
"$BT/zipalign" -f 4 "$B/unsigned.apk" "$B/aligned.apk"
mkdir -p "$OUT"; cp -f "$B/aligned.apk" "$OUT/OrbitalsShare-unsigned.apk"   # (24 Dec) for the Lite Builder: it signs this one with the player's own key, no Android tools needed
KS="$HOME/.android/debug.keystore"
if [ ! -f "$KS" ]; then
  mkdir -p "$HOME/.android"
  keytool -genkeypair -keystore "$KS" -storepass android -keypass android -alias androiddebugkey -keyalg RSA -keysize 2048 -validity 10000 -dname "CN=Android Debug,O=Android,C=US" >/dev/null
fi
"$BT/apksigner" sign --ks "$KS" --ks-pass pass:android --key-pass pass:android --out "$OUT/OrbitalsShare.apk" "$B/aligned.apk"
"$BT/apksigner" verify "$OUT/OrbitalsShare.apk"
ls -la "$OUT/OrbitalsShare.apk"
