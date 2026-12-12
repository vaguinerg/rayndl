#!/bin/bash
# rayndl example APK (Android arm64, sem Gradle).
# Requisitos: Nim em ~/nim-2.2.8 (ou $NIM), bindings nim-lang/sdl3 em
# ~/workspace/nim-sdl3 (ou $NIM_SDL3), SDL3 em ~/workspace/SDL3 (ou $SDL3_SRC),
# JDK 17, Android SDK platform 34/build-tools 34.0.0, NDK r27c.
# Uso: android/build.sh   |   VERSION_CODE=2 VERSION_NAME=1.1 android/build.sh
set -e
export JAVA_HOME=${JAVA_HOME:-$HOME/jdk17}
export PATH=$JAVA_HOME/bin:$PATH

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SDK=${ANDROID_SDK_HOME:-$HOME/android-sdk}
BT=$SDK/build-tools/34.0.0
SDL=${SDL3_SRC:-$HOME/workspace/SDL3}
NIM=${NIM:-$HOME/nim-2.2.8/bin/nim}
[ -x "$NIM" ] || NIM=$(command -v nim)
[ -n "$NIM" ] && [ -x "$NIM" ] || { echo "nim nao encontrado"; exit 1; }
NDK=${ANDROID_NDK_HOME:-$SDK/ndk/27.2.12479018}
[ -d "$NDK" ] || NDK=$(ls -d $SDK/ndk/*/ 2>/dev/null | head -n 1)
[ -d "$NDK" ] || { echo "NDK nao encontrado em $SDK/ndk/"; exit 1; }
VERSION_CODE=${VERSION_CODE:-1}
VERSION_NAME=${VERSION_NAME:-1.0}
echo "Nim: $("$NIM" --version | head -n 1) | NDK: $NDK"

cd "$ROOT"
mkdir -p build/android/lib/arm64-v8a
BUILD=$ROOT/build/android

# 1) libSDL3.so arm64: reaproveita builds anteriores ou compila do fonte.
if [ -f "$BUILD/sdl-android/libSDL3.so" ]; then
  echo "== libSDL3.so (cache) =="
elif [ -f "$HOME/workspace/3d-sdl-test/build/sdl-android/libSDL3.so" ]; then
  echo "== libSDL3.so (reaproveitado do 3d-sdl-test) =="
  mkdir -p "$BUILD/sdl-android"
  cp "$HOME/workspace/3d-sdl-test/build/sdl-android/libSDL3.so" \
     "$BUILD/sdl-android/"
else
  echo "== Compilando SDL3 para Android arm64 =="
  cmake -S "$SDL" -B "$BUILD/sdl-android" \
    -DANDROID_ABI=arm64-v8a -DANDROID_PLATFORM=android-24 \
    -DANDROID_NDK="$NDK" \
    -DCMAKE_TOOLCHAIN_FILE="$NDK/build/cmake/android.toolchain.cmake" \
    -DCMAKE_BUILD_TYPE=Release -DSDL_SHARED=ON -DSDL_STATIC=OFF \
    -DSDL_TEST_LIBRARY=OFF -DSDL_TESTS=OFF -DSDL_EXAMPLES=OFF \
    -DSDL_VULKAN=ON -DSDL_GPU=ON
  cmake --build "$BUILD/sdl-android" -j4
fi
cp "$BUILD/sdl-android/libSDL3.so" "$BUILD/lib/arm64-v8a/libSDL3.so"

# 2) main.nim -> libmain.so (link direto no libSDL3.so).
echo "== Compilando android/main.nim -> libmain.so =="
"$NIM" c -d:release --os:android --cpu:arm64 \
  -d:AndroidApiVersion=24 -d:AndroidNdk="$NDK" \
  --dynlibOverride:libSDL3.so \
  --passL:"-L$BUILD/sdl-android" --passL:-lSDL3 \
  --passL:-lm --passL:-llog --passL:-landroid --passL:-ldl \
  --nimcache:"$BUILD/nimcache" \
  -o:"$BUILD/lib/arm64-v8a/libmain.so" android/main.nim
"$NDK/toolchains/llvm/prebuilt/linux-x86_64/bin/llvm-readelf" -d \
  "$BUILD/lib/arm64-v8a/libmain.so" | grep -i NEEDED || true
"$NDK/toolchains/llvm/prebuilt/linux-x86_64/bin/llvm-nm" -D \
  "$BUILD/lib/arm64-v8a/libmain.so" | grep -i SDL_main
STRIP=$NDK/toolchains/llvm/prebuilt/linux-x86_64/bin/llvm-strip
"$STRIP" "$BUILD/lib/arm64-v8a/libSDL3.so" "$BUILD/lib/arm64-v8a/libmain.so"
ls -lh "$BUILD/lib/arm64-v8a/"

# 3) Java do SDL (org.libsdl.app) -> classes.dex
echo "== Compilando Java do SDL -> classes.dex =="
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
echo "== Empacotando APK v$VERSION_NAME (code $VERSION_CODE) =="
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
  --key-pass pass:android --out "$BUILD/rayndl-example.apk" \
  "$BUILD/app-aligned.apk"
"$BT/apksigner" verify "$BUILD/rayndl-example.apk"
mkdir -p "$HOME/workspace/your_files"
cp "$BUILD/rayndl-example.apk" "$HOME/workspace/your_files/rayndl-example.apk"
ls -lh "$HOME/workspace/your_files/rayndl-example.apk"
echo "OK: rayndl-example.apk v$VERSION_NAME pronto"
