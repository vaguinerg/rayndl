#!/usr/bin/env python3
"""Compare the public reasings.h API against rayndl's reasings module.

Extracts every `EASEDEF float Ease*(float t, float b, float c,
float d)` definition from reasings.h and checks each name is
exported from src/rayndl/reasings.nim with the classic
(t, b, c, d: float32): float32 signature. Also reports any extra
Ease* procs exported by the module that the header does not have.

Usage: check_reasings_coverage.py [path/to/reasings.h]
Default header path: ../raylib-5.5/examples/shapes/reasings.h
relative to this project (i.e. ~/workspace/raylib-5.5/... for the
usual layout). Exits 1 if anything is missing or extra.
"""
import pathlib
import re
import sys

PROJECT = pathlib.Path(__file__).resolve().parent.parent
MODULE = PROJECT / "src" / "rayndl" / "reasings.nim"
DEFAULT_HEADER = (PROJECT.parent / "raylib-5.5" / "examples" /
                  "shapes" / "reasings.h")


def header_functions(path):
    txt = path.read_text()
    txt = re.sub(r"/\*.*?\*/", "", txt, flags=re.S)
    txt = re.sub(r"//[^\n]*", "", txt)
    return re.findall(
        r"EASEDEF\s+float\s+(Ease\w+)\s*\(\s*float\s+t\s*,\s*"
        r"float\s+b\s*,\s*float\s+c\s*,\s*float\s+d\s*\)", txt)


def module_functions(path):
    txt = path.read_text()
    return re.findall(
        r"^proc\s+(Ease\w+)\*\s*\(\s*t\s*,\s*b\s*,\s*c\s*,\s*d\s*:\s*"
        r"float32\s*\)\s*:\s*float32", txt, flags=re.M)


def main():
    header = pathlib.Path(sys.argv[1]) if len(sys.argv) > 1 \
        else DEFAULT_HEADER
    if not header.is_file():
        print(f"reasings.h not found: {header}")
        return 1
    c_funcs = header_functions(header)
    nim_funcs = module_functions(MODULE)
    missing = [f for f in c_funcs if f not in nim_funcs]
    extra = [f for f in nim_funcs if f not in c_funcs]
    dupes = sorted({f for f in nim_funcs if nim_funcs.count(f) > 1})
    print(f"reasings.h functions: {len(c_funcs)}")
    print(f"src/rayndl/reasings.nim exported: {len(nim_funcs)}")
    print(f"missing: {len(missing)} {missing if missing else ''}")
    print(f"extra: {len(extra)} {extra if extra else ''}")
    if dupes:
        print(f"duplicated: {dupes}")
    ok = not missing and not extra and not dupes and \
        len(c_funcs) == len(nim_funcs)
    print("reasings coverage: OK" if ok else "reasings coverage: FAILED")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
