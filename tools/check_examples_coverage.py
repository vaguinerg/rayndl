#!/usr/bin/env python3
"""Check that every raylib 5.5 example (and every rlights example) has a
Nim translation in rayndl.

Usage: python3 tools/check_examples_coverage.py [path-to-raylib-checkout]
                                                  [path-to-rlights-checkout]
Default raylib path: ../raylib-5.5 (sibling of this repo) or $RAYLIB_DIR.
Default rlights path: ../rlights (sibling of this repo) or $RLIGHTS_DIR;
if that checkout is not present, the rlights check is skipped (the
raylib 153/153 check still runs and decides the exit code).
"""
import os
import sys
from pathlib import Path

root = Path(__file__).resolve().parent.parent
raylib = Path(sys.argv[1] if len(sys.argv) > 1
              else os.environ.get("RAYLIB_DIR", root.parent / "raylib-5.5"))
src = raylib / "examples"
if not src.is_dir():
    sys.exit(f"raylib examples not found at {src} "
             "(pass the raylib checkout path or set RAYLIB_DIR)")

categories = ["core", "shapes", "textures", "text", "models",
              "shaders", "audio", "others"]
total = translated = 0
missing = []
for cat in categories:
    c_files = sorted(p.stem for p in (src / cat).glob("*.c"))
    nim_files = {p.stem for p in (root / "examples" / cat).glob("*.nim")}
    ok = [c for c in c_files if c in nim_files]
    miss = [c for c in c_files if c not in nim_files]
    total += len(c_files)
    translated += len(ok)
    missing += [f"{cat}/{m}" for m in miss]
    print(f"{cat:9s} {len(ok):3d}/{len(c_files):3d}")
print(f"total     {translated:3d}/{total:3d} raylib examples translated")

# rlights examples (examples/rlights/*.nim vs <rlights>/examples/*.c).
rlights = Path(sys.argv[2] if len(sys.argv) > 2
               else os.environ.get("RLIGHTS_DIR", root.parent / "rlights"))
rlights_src = rlights / "examples"
if rlights_src.is_dir():
    c_files = sorted(p.stem for p in rlights_src.glob("*.c"))
    nim_files = {p.stem for p in (root / "examples" / "rlights").glob("*.nim")}
    ok = [c for c in c_files if c in nim_files]
    miss = [c for c in c_files if c not in nim_files]
    print(f"{'rlights':9s} {len(ok):3d}/{len(c_files):3d} "
          "rlights examples translated")
    missing += [f"rlights/{m}" for m in miss]
else:
    print(f"rlights   skipped (no checkout at {rlights_src}; pass its path "
          "as 2nd argument or set RLIGHTS_DIR)")

if missing:
    print("missing:", ", ".join(missing))
    sys.exit(1)
print("missing: 0")
