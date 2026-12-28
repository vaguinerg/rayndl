#!/usr/bin/env bash
# Build every example (raylib translations + rayndl's own) into
# build/examples/, grouped by category to mirror the source tree:
# build/examples/<category>/<name> (the introductory top-level
# examples go to build/examples/intro/, which also avoids the
# top-level `textures` executable colliding with the textures/
# category folder). The category layout is what
# tools/package_examples.sh ships, so each executable sits next
# to its category's resources/ in the CI zip.
# Usage: tools/build_examples.sh [category]   (e.g. models, core)
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
NIM="${NIM:-nim}"
OUT="$ROOT/build/examples"
mkdir -p "$OUT"
cd "$ROOT"

fail=0
count=0
for f in examples/*.nim examples/*/*.nim; do
    [ -f "$f" ] || continue
    case "$f" in
        */config.nims|*_data.nim) continue ;;
    esac
    if [ $# -ge 1 ]; then
        case "$f" in examples/$1/*) ;; *) continue ;; esac
    fi
    name="$(basename "$f" .nim)"
    dir="$(dirname "$f")"
    if [ "$dir" = "examples" ]; then
        outdir="$OUT/intro"
    else
        outdir="$OUT/$(basename "$dir")"
    fi
    mkdir -p "$outdir"
    count=$((count + 1))
    if "$NIM" c --hints:off --warnings:off -d:release \
            --nimcache:"$ROOT/build/nimcache-examples" \
            -o:"$outdir/$name" "$f" >"$outdir/$name.log" 2>&1; then
        echo "OK   $f"
    else
        echo "FAIL $f (see ${outdir#"$ROOT"/}/$name.log)"
        if [ "$fail" -eq 0 ]; then
            echo "----- first failure log: $f -----"
            tail -n 100 "$outdir/$name.log"
            echo "----- end first failure log -----"
        fi
        fail=$((fail + 1))
    fi
done
echo "built $((count - fail))/$count examples"
exit "$fail"
