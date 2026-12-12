#!/usr/bin/env bash
# Build every example (raylib translations, the rlights translations in
# examples/rlights/ + rayndl's own) into build/examples/.
# Usage: tools/build_examples.sh [category]   (e.g. rlights, models, core)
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
        */config.nims|*reasings.nim|*raygui.nim|examples/shaders/rlights.nim|*_data.nim) continue ;;
    esac
    if [ $# -ge 1 ]; then
        case "$f" in examples/$1/*) ;; *) continue ;; esac
    fi
    name="$(basename "$f" .nim)"
    count=$((count + 1))
    if "$NIM" c --hints:off --warnings:off -d:release \
            --nimcache:"$ROOT/build/nimcache-examples" \
            -o:"$OUT/$name" "$f" >"$OUT/$name.log" 2>&1; then
        echo "OK   $f"
    else
        echo "FAIL $f (see build/examples/$name.log)"
        fail=$((fail + 1))
    fi
done
echo "built $((count - fail))/$count examples"
exit "$fail"
