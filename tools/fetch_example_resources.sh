#!/usr/bin/env bash
# Fetch the example resources (models, textures, fonts, sounds, shaders)
# from the official raylib 5.5 tag. They are not stored in this
# repository (about 39 MB of raylib binary assets); this script
# downloads them into examples/<category>/resources/, where the
# examples expect them.
#
# Usage: tools/fetch_example_resources.sh
set -euo pipefail

RAYLIB_TAG="5.5"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

echo "Downloading raylib $RAYLIB_TAG example resources..."
curl -fsSL "https://github.com/raysan5/raylib/archive/refs/tags/${RAYLIB_TAG}.tar.gz" \
    -o "$TMP/raylib.tar.gz"

# Keep raylib's own license next to the fetched assets so the
# example packages can ship it (tools/package_examples.sh).
tar -xzf "$TMP/raylib.tar.gz" -C "$TMP" \
    "raylib-${RAYLIB_TAG}/LICENSE"
cp "$TMP/raylib-${RAYLIB_TAG}/LICENSE" \
    "$ROOT/examples/raylib-LICENSE.txt"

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

echo "Done. Build an example with, e.g.:"
echo "  nim c -d:release -o:build/core_basic_window examples/core/core_basic_window.nim"
echo "and run it from its category directory so resources/ resolves:"
echo "  cd examples/core && ../../build/core_basic_window"
