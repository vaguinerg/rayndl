#!/bin/bash
# rayndl example APK (Android arm64, no Gradle).
# Requirements: Nim 2.2.14 at ~/nim-2.2.14 (or $NIM), nim-lang/sdl3 bindings at
# ~/workspace/nim-sdl3 (or $NIM_SDL3), SDL3 at ~/workspace/SDL3 (or $SDL3_SRC),
# JDK 17, Android SDK platform 34/build-tools 34.0.0, NDK r30 LTS
# (30.0.16248370; ANDROID_NDK_HOME overrides).
# Usage: android/build.sh   |   VERSION_CODE=2 VERSION_NAME=1.1 android/build.sh
#        EXAMPLE_MAIN=examples/others/tech_demo.nim OUTPUT_APK=rayndl-tech-demo.apk android/build.sh
# LTO is on by default (full, -O3 link step); NIM_LTO=0 android/build.sh disables it.
#        NIM_EXTRA_FLAGS="..." android/build.sh  # extra Nim flags
set -e
export JAVA_HOME=${JAVA_HOME:-$HOME/jdk17}
export PATH=$JAVA_HOME/bin:$PATH

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SDK=${ANDROID_SDK_HOME:-$HOME/android-sdk}
BT=$SDK/build-tools/34.0.0
SDL=${SDL3_SRC:-$HOME/workspace/SDL3}
NIM=${NIM:-$HOME/nim-2.2.14/bin/nim}
[ -x "$NIM" ] || NIM=$(command -v nim)
[ -n "$NIM" ] && [ -x "$NIM" ] || { echo "nim not found"; exit 1; }
NDK=${ANDROID_NDK_HOME:-$SDK/ndk/30.0.16248370}
[ -d "$NDK" ] || NDK=$(ls -d $SDK/ndk/*/ 2>/dev/null | head -n 1)
[ -d "$NDK" ] || { echo "NDK not found in $SDK/ndk/"; exit 1; }
EXAMPLE_MAIN=${EXAMPLE_MAIN:-android/main.nim}
OUTPUT_APK=${OUTPUT_APK:-rayndl-example.apk}
VERSION_CODE=${VERSION_CODE:-1}
VERSION_NAME=${VERSION_NAME:-1.0}
echo "Nim: $("$NIM" --version | head -n 1) | NDK: $NDK"

cd "$ROOT"
mkdir -p build/android/lib/arm64-v8a
BUILD=$ROOT/build/android

# 1) libSDL3.so arm64: reuse the cache only when it was built
# with the same NDK (stamp file); an NDK upgrade rebuilds SDL.
if [ -f "$BUILD/sdl-android/libSDL3.so" ] &&
   [ "$(cat "$BUILD/sdl-android/.ndk-stamp" 2>/dev/null)" = "$NDK" ]; then
  echo "== libSDL3.so (cache, $NDK) =="
else
  rm -rf "$BUILD/sdl-android"
  echo "== Building SDL3 for Android arm64 =="
  cmake -S "$SDL" -B "$BUILD/sdl-android" \
    -DANDROID_ABI=arm64-v8a -DANDROID_PLATFORM=android-24 \
    -DANDROID_NDK="$NDK" \
    -DCMAKE_TOOLCHAIN_FILE="$NDK/build/cmake/android.toolchain.cmake" \
    -DCMAKE_BUILD_TYPE=Release -DSDL_SHARED=ON -DSDL_STATIC=OFF \
    -DSDL_TEST_LIBRARY=OFF -DSDL_TESTS=OFF -DSDL_EXAMPLES=OFF \
    -DSDL_VULKAN=ON -DSDL_GPU=ON
  cmake --build "$BUILD/sdl-android" -j4
  echo "$NDK" > "$BUILD/sdl-android/.ndk-stamp"
fi
cp "$BUILD/sdl-android/libSDL3.so" "$BUILD/lib/arm64-v8a/libSDL3.so"

# 2) main.nim -> libmain.so (linked directly against libSDL3.so).
# An example outside android/ is built through a generated wrapper
# in android/ so android/config.nims (NDK toolchain) applies.
MAIN_NIM="$EXAMPLE_MAIN"
if [ "$EXAMPLE_MAIN" != "android/main.nim" ]; then
  MAIN_NIM="android/build_example_main.nim"
  printf 'include "%s"\n' "$ROOT/$EXAMPLE_MAIN" > "$MAIN_NIM"
fi
echo "== Building $EXAMPLE_MAIN -> libmain.so =="
LTO_FLAGS=(--passC:-flto --passL:-flto --passL:-O3)
[ "${NIM_LTO:-1}" = "0" ] && LTO_FLAGS=()
read -ra EXTRA_FLAGS <<< "${NIM_EXTRA_FLAGS:-}"
"$NIM" c -d:release --os:android --cpu:arm64 "${LTO_FLAGS[@]}" "${EXTRA_FLAGS[@]}" \
  -d:AndroidApiVersion=24 -d:AndroidNdk="$NDK" \
  --dynlibOverride:libSDL3.so \
  --passL:"-L$BUILD/sdl-android" --passL:-lSDL3 \
  --passL:-lm --passL:-llog --passL:-landroid --passL:-ldl \
  --nimcache:"$BUILD/nimcache" \
  -o:"$BUILD/lib/arm64-v8a/libmain.so" "$MAIN_NIM"
[ "$MAIN_NIM" != "$EXAMPLE_MAIN" ] && rm -f "$MAIN_NIM"
"$NDK/toolchains/llvm/prebuilt/linux-x86_64/bin/llvm-readelf" -d \
  "$BUILD/lib/arm64-v8a/libmain.so" | grep -i NEEDED || true
"$NDK/toolchains/llvm/prebuilt/linux-x86_64/bin/llvm-nm" -D \
  "$BUILD/lib/arm64-v8a/libmain.so" | grep -i SDL_main
STRIP=$NDK/toolchains/llvm/prebuilt/linux-x86_64/bin/llvm-strip
"$STRIP" "$BUILD/lib/arm64-v8a/libSDL3.so" "$BUILD/lib/arm64-v8a/libmain.so"
ls -lh "$BUILD/lib/arm64-v8a/"

# 3) SDL Java sources (org.libsdl.app) -> classes.dex
echo "== Building SDL Java -> classes.dex =="
rm -rf "$BUILD/classes" "$BUILD/dex"
mkdir -p "$BUILD/classes" "$BUILD/dex"
javac -encoding UTF-8 -source 8 -target 8 -nowarn \
  -cp "$SDK/platforms/android-34/android.jar" \
  -d "$BUILD/classes" \
  "$SDL"/android-project/app/src/main/java/org/libsdl/app/*.java
find "$BUILD/classes" -name '*.class' > "$BUILD/class-list.txt"
"$BT/d8" --min-api 24 --lib "$SDK/platforms/android-34/android.jar" \
  --output "$BUILD/dex" @"$BUILD/class-list.txt"

# 4) APK
echo "== Packaging APK v$VERSION_NAME (code $VERSION_CODE) =="
"$BT/aapt2" link -o "$BUILD/app-unsigned.apk" \
  --manifest android/AndroidManifest.xml \
  -I "$SDK/platforms/android-34/android.jar" \
  --min-sdk-version 24 --target-sdk-version 34 \
  --version-code "$VERSION_CODE" --version-name "$VERSION_NAME"
(cd "$BUILD" && zip -j app-unsigned.apk dex/classes.dex)
(cd "$BUILD" && zip -0 -r app-unsigned.apk lib)
"$BT/zipalign" -f 4 "$BUILD/app-unsigned.apk" "$BUILD/app-aligned.apk"
[ -f "$BUILD/debug.keystore" ] || keytool -genkeypair \
  -keystore "$BUILD/debug.keystore" -alias androiddebugkey \
  -storepass android -keypass android -keyalg RSA -keysize 2048 \
  -validity 10000 -dname "CN=Android Debug,O=Android,C=US" -noprompt
"$BT/apksigner" sign --ks "$BUILD/debug.keystore" --ks-pass pass:android \
  --key-pass pass:android --out "$BUILD/$OUTPUT_APK" \
  "$BUILD/app-aligned.apk"
"$BT/apksigner" verify "$BUILD/$OUTPUT_APK"
mkdir -p "$HOME/workspace/your_files"
cp "$BUILD/$OUTPUT_APK" "$HOME/workspace/your_files/$OUTPUT_APK"
ls -lh "$HOME/workspace/your_files/$OUTPUT_APK"
echo "OK: $OUTPUT_APK v$VERSION_NAME ready"
