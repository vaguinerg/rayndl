#!/usr/bin/env bash
# Build a rayndl program for the web (WebGPU via SDL_GPU, never WebGL).
#
# Usage:
#   tools/build_web.sh [example.nim] [output-dir]
#   tools/build_web.sh examples/others/tech_demo.nim build/web
#
# What it does, in order:
#   1. Ensures an Emscripten SDK (cloned + installed under
#      $RAYNDL_WEB_HOME/emsdk, default ~/.cache/rayndl-web) — skipped
#      when `emcc` is already on PATH or $EMSDK points at an SDK.
#   2. Ensures SDL preview-3.5.2 built statically for wasm with the
#      SDL_GPU WebGPU backend (SDL_OPENGL/SDL_OPENGLES/SDL_RENDER OFF,
#      so no WebGL path exists in the binary).
#   3. Compiles the Nim program to wasm and links it against that
#      libSDL3.a with Asyncify (mandatory: the SDL WebGPU backend
#      refuses to create a device without it) and memory growth.
#   4. Preloads the example category's resources/ directory into the
#      Emscripten filesystem when one exists next to the source.
#
# The upfront cost: steps 1+2 download and compile a toolchain
# and SDL once (several minutes, ~1-2 GB of cache). After that, each
# program build is a normal Nim compile. See WEB.md.
set -euo pipefail

# emcc is a Python program with its own `tools` package; never let
# this repo's tools/ (or any caller PYTHONPATH/cwd) shadow it.
export PYTHONSAFEPATH=1
unset PYTHONPATH

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="${1:-examples/others/tech_demo.nim}"
OUT="${2:-build/web}"
SDL_TAG="preview-3.5.2"
WEB_HOME="${RAYNDL_WEB_HOME:-$HOME/.cache/rayndl-web}"
NIM="${NIM:-nim}"
mkdir -p "$WEB_HOME" "$OUT"
# Serialize the one-time emsdk/SDL setup: parallel callers (the
# Pages build runs 4 workers) must not clone/install into the same
# cache at once — a worker that sees a half-extracted emcc runs it
# and dies with ImportError inside emscripten's tools package.
if command -v flock >/dev/null 2>&1; then
  exec 9>"$WEB_HOME/.setup.lock"
  flock 9
fi
OUT="$(cd "$OUT" && pwd)"
case "$SRC" in
  /*) ;;
  *) SRC="$ROOT/$SRC" ;;
esac
NAME="$(basename "$SRC" .nim)"

# ---------------------------------------------------------- emscripten
if command -v emcc >/dev/null 2>&1; then
  echo "emcc: $(command -v emcc)"
elif [ -n "${EMSDK:-}" ] && [ -x "$EMSDK/upstream/emscripten/emcc" ]; then
  export PATH="$EMSDK/upstream/emscripten:$EMSDK/upstream/bin:$PATH"
else
  if [ ! -d "$WEB_HOME/emsdk" ]; then
    echo "Cloning emsdk into $WEB_HOME/emsdk (one-time)..."
    git clone --depth 1 https://github.com/emscripten-core/emsdk \
      "$WEB_HOME/emsdk"
  fi
  if [ ! -x "$WEB_HOME/emsdk/upstream/emscripten/emcc" ]; then
    echo "Installing Emscripten (one-time, several minutes)..."
    (cd "$WEB_HOME/emsdk" && ./emsdk install latest && ./emsdk activate latest)
  fi
  export PATH="$WEB_HOME/emsdk/upstream/emscripten:$WEB_HOME/emsdk/upstream/bin:$PATH"
fi
emcc --version | head -1

# ----------------------------------------------------------------- SDL
SDL_SRC="$WEB_HOME/SDL-$SDL_TAG"
SDL_BUILD="$SDL_SRC/build-webgpu"
if [ ! -f "$SDL_BUILD/libSDL3.a" ]; then
  if [ ! -d "$SDL_SRC" ]; then
    echo "Cloning SDL $SDL_TAG (one-time)..."
    git clone --depth 1 --branch "$SDL_TAG" \
      https://github.com/libsdl-org/SDL "$SDL_SRC"
  fi
  echo "Building SDL $SDL_TAG static wasm/WebGPU (one-time)..."
  emcmake cmake -S "$SDL_SRC" -B "$SDL_BUILD" \
    -DCMAKE_BUILD_TYPE=Release \
    -DSDL_STATIC=ON -DSDL_SHARED=OFF \
    -DSDL_GPU=ON -DSDL_WEBGPU=ON -DSDL_WEBGPU_EMSCRIPTEN=ON \
    -DSDL_OPENGL=OFF -DSDL_OPENGLES=OFF -DSDL_RENDER=OFF \
    -DSDL_TESTS=OFF -DSDL_EXAMPLES=OFF -DSDL_TEST_LIBRARY=OFF
  cmake --build "$SDL_BUILD" -j"$(nproc 2>/dev/null || echo 4)"
fi
echo "libSDL3.a: $SDL_BUILD/libSDL3.a ($(du -h "$SDL_BUILD/libSDL3.a" | cut -f1))"
# Toolchain ready: release the setup lock so parallel program
# builds proceed concurrently.
if command -v flock >/dev/null 2>&1; then
  flock -u 9
  exec 9>&-
fi

# ------------------------------------------------------------ resources
PRELOAD=()
RES_DIR="$(dirname "$SRC")/resources"
# RAYNDL_WEB_PRELOAD=0 skips the category resources (procedural
# programs like the tech demo ship no .data file then).
# RAYNDL_WEB_RESOURCES_DIR overrides the preloaded directory
# (tools/build_pages.py passes a per-example subset so the Pages
# site does not duplicate whole category resources/ folders).
if [ -n "${RAYNDL_WEB_RESOURCES_DIR:-}" ]; then
  PRELOAD=(--preload-file "$RAYNDL_WEB_RESOURCES_DIR@${RAYNDL_WEB_RESOURCES_DST:-resources}")
  echo "Preloading assets: $RAYNDL_WEB_RESOURCES_DIR -> ${RAYNDL_WEB_RESOURCES_DST:-resources}"
elif [ "${RAYNDL_WEB_PRELOAD:-1}" != "0" ] && [ -d "$RES_DIR" ]; then
  PRELOAD=(--preload-file "$RES_DIR@resources")
  echo "Preloading assets: $RES_DIR -> /resources"
fi

# ----------------------------------------------------------------- build
# Asyncify is mandatory for SDL's WebGPU backend. ALLOW_MEMORY_GROWTH
# because games allocate; MAXIMUM_MEMORY caps the reservation.
# RAYNDL_WEB_SIZE_OPT=1 trades some speed for roughly half the
# wasm/js size (the Pages site builds 173 examples into a 1 GB
# limit; a single game build should keep the default speed flags).
SIZE_FLAGS=()
if [ "${RAYNDL_WEB_SIZE_OPT:-0}" = "1" ]; then
  SIZE_FLAGS=(--opt:size --passC:-Oz --passL:-Oz)
fi
"$NIM" c \
  "${SIZE_FLAGS[@]}" \
  --hints:off --warnings:off \
  -d:release -d:emscripten \
  --cpu:wasm32 --os:linux --threads:off \
  --cc:clang \
  --clang.exe:emcc --clang.linkerexe:em++ \
  --nimcache:"${RAYNDL_WEB_NIMCACHE:-$OUT/nimcache-$NAME}" \
  --passL:"$SDL_BUILD/libSDL3.a" \
  --passL:"--use-port=emdawnwebgpu" \
  --passL:"-sASYNCIFY=1" \
  --passL:"-sALLOW_MEMORY_GROWTH=1" \
  --passL:"-sMAXIMUM_MEMORY=1gb" \
  --passL:"-sSTACK_SIZE=1mb" \
  "${PRELOAD[@]/#/--passL:}" \
  -o:"$OUT/$NAME.html" \
  "$SRC"

echo "Built: $OUT/$NAME.html (+ .js/.wasm)"
ls -lh "$OUT/$NAME".*
echo "Serve it (file:// will not work):"
echo "  python3 -m http.server -d \"$OUT\" 8000"
echo "  open http://localhost:8000/$NAME.html in a WebGPU browser"
