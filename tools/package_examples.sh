#!/usr/bin/env bash
# Package the built desktop examples into a distributable folder:
# executables grouped by category (mirroring examples/<category>/),
# each category's raylib resources/ next to its executables so the
# relative "resources/..." paths resolve when an example is run
# from its category folder, and a copy of the SDL3 shared library
# in every folder that holds executables (Windows looks for
# SDL3.dll next to the .exe; on Linux/macOS it makes
# LD_LIBRARY_PATH=. / DYLD_LIBRARY_PATH=. work from that folder).
#
# Usage: tools/package_examples.sh <dist-dir> <sdl-lib> <platform>
#   platform: linux | windows | macos (only picks README wording)
# Run tools/fetch_example_resources.sh first; packaging fails
# loudly when the resources are missing instead of shipping
# examples that cannot find their assets.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIST="${1:?usage: package_examples.sh <dist-dir> <sdl-lib> <platform>}"
SDL_LIB="${2:?usage: package_examples.sh <dist-dir> <sdl-lib> <platform>}"
PLATFORM="${3:-linux}"
case "$DIST" in
    /*) ;;
    *) DIST="$PWD/$DIST" ;;
esac
case "$SDL_LIB" in
    /*) ;;
    *) SDL_LIB="$PWD/$SDL_LIB" ;;
esac

if [ ! -d "$ROOT/build/examples" ]; then
    echo "package_examples: build/examples missing; run tools/build_examples.sh first" >&2
    exit 1
fi
if [ ! -f "$SDL_LIB" ]; then
    echo "package_examples: SDL library not found: $SDL_LIB" >&2
    exit 1
fi
if [ ! -f "$ROOT/examples/raylib-LICENSE.txt" ]; then
    echo "package_examples: examples/raylib-LICENSE.txt missing; run tools/fetch_example_resources.sh first" >&2
    exit 1
fi

case "$DIST" in
    /|"$HOME"|"$ROOT")
        echo "package_examples: refusing to clear $DIST" >&2
        exit 1
        ;;
esac
rm -rf "$DIST"
mkdir -p "$DIST"

# Executables, preserving the category layout build_examples.sh
# produced (top-level examples stay at the root). Logs stay out.
exe_count=0
while IFS= read -r -d '' f; do
    rel="${f#"$ROOT/build/examples/"}"
    mkdir -p "$DIST/$(dirname "$rel")"
    cp "$f" "$DIST/$rel"
    exe_count=$((exe_count + 1))
done < <(find "$ROOT/build/examples" -type f ! -name '*.log' -print0)
if [ "$exe_count" -eq 0 ]; then
    echo "package_examples: no executables under build/examples" >&2
    exit 1
fi

# Raylib example resources, per category. Only the raylib 5.5
# categories fetched by fetch_example_resources.sh are packaged;
# rayndl's own aseprite/tilemap assets are not raylib resources
# (and those examples embed what they need at compile time).
res_cats=0
res_files=0
for cat in core shapes textures text models shaders audio others; do
    src="$ROOT/examples/$cat/resources"
    if [ -d "$src" ] && [ -n "$(find "$src" -type f | head -n 1)" ]; then
        mkdir -p "$DIST/$cat"
        cp -r "$src" "$DIST/$cat/resources"
        res_cats=$((res_cats + 1))
        res_files=$((res_files + $(find "$src" -type f | wc -l)))
    fi
done
if [ "$res_cats" -eq 0 ]; then
    echo "package_examples: no example resources found; run tools/fetch_example_resources.sh first" >&2
    exit 1
fi

# SDL3 shared library next to every executable (root + categories).
sdl_name="$(basename "$SDL_LIB")"
for d in "$DIST" "$DIST"/*/; do
    [ -d "$d" ] || continue
    if [ -n "$(find "$d" -maxdepth 1 -type f ! -name '*.log' | head -n 1)" ]; then
        cp -L "$SDL_LIB" "$d/$sdl_name"
    fi
done

# Licenses: rayndl, raylib, and the per-category asset LICENSE.md
# files already inside each resources/ folder.
mkdir -p "$DIST/LICENSES"
cp "$ROOT/LICENSE" "$DIST/LICENSES/rayndl-LICENSE.txt"
cp "$ROOT/examples/raylib-LICENSE.txt" "$DIST/LICENSES/raylib-LICENSE.txt"

case "$PLATFORM" in
    windows)
        cat > "$DIST/README.txt" <<'EOF'
rayndl examples (Windows x64)

Examples are grouped by category, mirroring the source tree.
Run each example from its category folder so its relative
resources/... paths resolve, e.g. open textures\ and double-click
textures_image_loading.exe. SDL3.dll sits next to every .exe;
keep it there. Introductory examples are in intro\ and need
no resources; the tech demo is in others\.

Asset licenses: LICENSES\ plus LICENSE.md inside each
category's resources\ folder.
EOF
        ;;
    macos)
        cat > "$DIST/README.txt" <<'EOF'
rayndl examples (macOS)

Examples are grouped by category, mirroring the source tree.
Run each example from its category folder so its relative
resources/... paths resolve, with the bundled SDL3:

  cd textures
  DYLD_LIBRARY_PATH=. ./textures_image_loading

Asset licenses: LICENSES/ plus LICENSE.md inside each
category's resources/ folder.
EOF
        ;;
    *)
        cat > "$DIST/README.txt" <<'EOF'
rayndl examples (Linux)

Examples are grouped by category, mirroring the source tree.
Run each example from its category folder so its relative
resources/... paths resolve, with the bundled SDL3:

  cd textures
  LD_LIBRARY_PATH=. ./textures_image_loading

Asset licenses: LICENSES/ plus LICENSE.md inside each
category's resources/ folder.
EOF
        ;;
esac

echo "package_examples: $exe_count executables, $res_files resource files in $res_cats categories -> $DIST"
