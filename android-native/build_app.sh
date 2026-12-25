#!/bin/zsh
# Builds the Orbitals app for Android from its source: build_app.sh <work folder>
# Needs a Mac (Linux: untested) with: git, cmake, ninja, python3, JDK 17 or newer, the .NET 10 SDK, and the Android SDK with NDK 30.0.16248370 and CMake 4.4.5 (ANDROID_HOME).
# About 6 GB of disk and an internet connection. The app holds no part of the game.
# Signed with your own debug key: it installs beside nothing older of the same name. NX_SIGN_STORE, NX_SIGN_ALIAS and NX_SIGN_PASS name another key.
set -e
HERE=${0:A:h}; W=${1:?usage: build_app.sh <work folder>}; mkdir -p $W; W=${W:A}
export ANDROID_HOME=${ANDROID_HOME:-$HOME/Library/Android/sdk}
[ -d "$ANDROID_HOME/ndk" ] || { echo "Android SDK with an NDK not found: set ANDROID_HOME"; exit 1; }
read -r URL COMMIT < $HERE/UPSTREAM; S=$W/source
[ -d $S/.git ] || { git init -q $S; git -C $S remote add origin $URL; }
git -C $S cat-file -e "$COMMIT^{commit}" 2>/dev/null || git -C $S fetch -q --depth 1 origin $COMMIT || git -C $S fetch -q origin
git -C $S checkout -q --force --detach $COMMIT; git -C $S clean -qfdx -e .online-deps
git -C $S apply --whitespace=nowarn $HERE/orbitals-android.patch
echo "== libraries"
(cd $S && python3 scripts/fetch_online_deps.py)
echo "== the part that prepares the game on the device"
zsh $S/android/ondevice/build.sh $W/packer all
# The button icons in the game's text are drawn by a script that needs Python's fontTools; without it they would show as "?"
if ! python3 -c 'import fontTools' 2>/dev/null; then
  echo "== fontTools (into $W/python)"
  python3 -m venv $W/python && $W/python/bin/pip install -q fonttools && export PATH=$W/python/bin:$PATH || { echo "Python's fontTools could not be installed"; exit 1; }
fi
echo "== the app"
cd $S/android/app
./gradlew --no-daemon assembleRelease -PnxGames=040032B023CA4000 -PnxPackStage=$W/packer/stage -PnxOrbitals=true -PnxInternetPlay=true -PnxVersion=0.0.23 -PnxVersionCode=23 -PnxLsfg=false
cp build/outputs/apk/release/*.apk $W/Orbitals-Android.apk
unzip -l $W/Orbitals-Android.apk | grep -q fonts/nintendo_ext.ttf || { echo "The button icons are missing from the app"; exit 1; }
echo "Finished: $W/Orbitals-Android.apk"
