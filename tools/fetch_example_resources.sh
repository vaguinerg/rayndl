#!/usr/bin/env bash
# Fetch the example resources (models, textures, fonts, sounds, shaders)
# from the official raylib 5.5 tag, plus the rlights example resources
# and shader sources from Bigfoot71/rlights (pinned commit). They are not
# stored in this repository (about 39 MB of raylib binary assets plus
# about 49 MB of rlights textures); this script downloads them into
# examples/<category>/resources/ (and examples/rlights/shaders/), where
# the examples expect them.
#
# Usage: tools/fetch_example_resources.sh
set -euo pipefail

RAYLIB_TAG="5.5"
RLIGHTS_COMMIT="e7c35c1d0ba97a7b91e97c4d010f6d8e02cad57c"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

echo "Downloading raylib $RAYLIB_TAG example resources..."
curl -fsSL "https://github.com/raysan5/raylib/archive/refs/tags/${RAYLIB_TAG}.tar.gz" \
    -o "$TMP/raylib.tar.gz"

for cat in core shapes textures text models shaders audio others; do
    mkdir -p "$ROOT/examples/$cat/resources"
    # Extract only this category's resources, stripping the leading path.
    tar -xzf "$TMP/raylib.tar.gz" -C "$TMP" \
        "raylib-${RAYLIB_TAG}/examples/${cat}/resources" 2>/dev/null || true
    if [ -d "$TMP/raylib-${RAYLIB_TAG}/examples/${cat}/resources" ]; then
        cp -r "$TMP/raylib-${RAYLIB_TAG}/examples/${cat}/resources/." \
            "$ROOT/examples/$cat/resources/"
        echo "  examples/$cat/resources: $(find "$ROOT/examples/$cat/resources" -type f | wc -l) files"
    fi
done

# rlights (https://github.com/Bigfoot71/rlights, MIT): example resources
# go to examples/rlights/resources/; the shader sources go to
# examples/rlights/shaders/ (the external example loads
# shaders/glsl330/model.vs/.fs from there -- examples/shaders/ is already
# the raylib shaders category, so the original ../shaders/ path cannot
# be kept).
echo "Downloading rlights example resources (commit $RLIGHTS_COMMIT)..."
curl -fsSL "https://github.com/Bigfoot71/rlights/archive/${RLIGHTS_COMMIT}.tar.gz" \
    -o "$TMP/rlights.tar.gz"

mkdir -p "$ROOT/examples/rlights/resources" "$ROOT/examples/rlights/shaders"
tar -xzf "$TMP/rlights.tar.gz" -C "$TMP" \
    "rlights-${RLIGHTS_COMMIT}/examples/resources" \
    "rlights-${RLIGHTS_COMMIT}/shaders"
cp -r "$TMP/rlights-${RLIGHTS_COMMIT}/examples/resources/." \
    "$ROOT/examples/rlights/resources/"
cp -r "$TMP/rlights-${RLIGHTS_COMMIT}/shaders/." \
    "$ROOT/examples/rlights/shaders/"
echo "  examples/rlights/resources: $(find "$ROOT/examples/rlights/resources" -type f | wc -l) files"
echo "  examples/rlights/shaders: $(find "$ROOT/examples/rlights/shaders" -type f | wc -l) files"

echo "Done. Build an example with, e.g.:"
echo "  nim c -d:release -o:build/core_basic_window examples/core/core_basic_window.nim"
echo "and run it from its category directory so resources/ resolves:"
echo "  cd examples/core && ../../build/core_basic_window"
