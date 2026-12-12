#!/usr/bin/env python3
"""Compare the public rlights.h API against rayndl's rlights module.

Extracts, from the public section of rlights.h (everything before
RLIGHTS_IMPLEMENTATION):

1. Functions: every RLG_*/EXT_LoadShaderEx declaration.
2. Types: every public typedef (enums, RLG_Skybox, RLG_Context,
   RLG_DrawFunc).
3. Enum values: every enumerator of the four RLG enums.
4. Constants: RLG_MAX_LIGHTS_PER_MATERIAL.

...and checks each name is exported from src/rayndl/rlights.nim.

Usage: check_rlights_coverage.py [path/to/rlights.h]
Default header path: ../rlights/rlights.h relative to this project
(i.e. ~/workspace/rlights/rlights.h for the usual layout).
Exits 1 if anything is missing.
"""
import pathlib
import re
import sys

PROJECT = pathlib.Path(__file__).resolve().parent.parent
MODULE = PROJECT / "src" / "rayndl" / "rlights.nim"
DEFAULT_HEADER = PROJECT.parent / "rlights" / "rlights.h"


def strip_comments(txt):
    txt = re.sub(r"/\*.*?\*/", "", txt, flags=re.S)
    return re.sub(r"//[^\n]*", "", txt)


def public_section(txt):
    txt = strip_comments(txt)
    i = txt.find("RLIGHTS_IMPLEMENTATION")
    if i != -1:
        txt = txt[: txt.rfind("\n", 0, i)]
    return txt


def c_api(txt):
    """(functions, types, {enum: [values]}, constants) from the header."""
    functions = []
    for line in txt.splitlines():
        m = re.match(
            r"\s*(?:[\w\s\*]+?)\b(RLG_\w+|EXT_LoadShaderEx)\s*\(", line)
        if m and not line.lstrip().startswith(("typedef", "#")):
            if m.group(1) not in functions:
                functions.append(m.group(1))

    types, enums = [], {}
    for m in re.finditer(
            r"typedef\s+enum(?:\s+\w+)?\s*\{(.*?)\}\s*(\w+)\s*;",
            txt, re.S):
        types.append(m.group(2))
        vals = []
        for part in m.group(1).split(","):
            part = part.split("=")[0].strip()
            if re.fullmatch(r"[A-Za-z_]\w*", part):
                vals.append(part)
        enums[m.group(2)] = vals
    for m in re.finditer(
            r"typedef\s+struct\s*(?:\w+\s*)?\{(.*?)\}\s*(\w+)\s*;",
            txt, re.S):
        if m.group(2) not in types:
            types.append(m.group(2))
    for m in re.finditer(r"typedef\s+[\w\s\*]+?\b(\w+)\s*;", txt):
        name = m.group(1)
        if name not in types and name not in ("struct", "enum"):
            types.append(name)
    for m in re.finditer(
            r"typedef\s+[\w\s\*]+?\(\s*\*\s*(\w+)\s*\)\s*\(", txt):
        if m.group(1) not in types:
            types.append(m.group(1))

    constants = []
    for m in re.finditer(r"#\s*define\s+(RLG_MAX_LIGHTS_PER_MATERIAL)\b",
                         txt):
        if m.group(1) not in constants:
            constants.append(m.group(1))
    return functions, types, enums, constants


def nim_exports(txt):
    """(exported procs, exported types, exported enum members, consts)."""
    procs = set(re.findall(
        r"^(?:proc|template|func|iterator|converter)\s+`?(\w+)`?\s*\*",
        txt, re.M))
    types = set(re.findall(
        r"^[ \t]{0,2}(?:type[ \t]+)?(\w+)\*\s*=\s*"
        r"(?:object|enum|ref|proc|distinct|\w)", txt, re.M))
    consts = set(re.findall(r"^const\s+(\w+)\*\s*=", txt, re.M))
    consts |= set(re.findall(r"^[ \t]+(\w+)\*\s*=\s*\d", txt, re.M))
    members = set()
    for m in re.finditer(
            r"^[ \t]{0,2}(?:type[ \t]+)?\w+\*\s*=\s*enum\b[^\n]*\n"
            r"((?:[ \t]+[^\n]*\n?)+)", txt, re.M):
        for line in m.group(1).splitlines():
            line = line.split("##")[0].strip().rstrip(",")
            mm = re.match(r"([A-Za-z_]\w*)", line)
            if mm and not line.startswith(("proc ", "type ", "const")):
                members.add(mm.group(1))
    return procs, types, members, consts


def main():
    header = pathlib.Path(sys.argv[1]) if len(sys.argv) > 1 \
        else DEFAULT_HEADER
    if not header.exists():
        print(f"rlights.h not found: {header}")
        return 2
    functions, types, enums, constants = c_api(
        public_section(header.read_text(errors="ignore")))
    procs, nim_types, members, consts = nim_exports(
        MODULE.read_text(errors="ignore"))

    missing = []
    for name in functions:
        if name not in procs:
            missing.append(f"function {name}")
    for name in types:
        if name not in nim_types:
            missing.append(f"type {name}")
    total_vals = 0
    for enum_name, vals in sorted(enums.items()):
        total_vals += len(vals)
        for v in vals:
            if v not in members:
                missing.append(f"enum value {enum_name}.{v}")
    for name in constants:
        if name not in consts:
            missing.append(f"constant {name}")

    print(f"rlights.h: {header}")
    print(f"functions: {len(functions)}")
    print(f"types/enums: {len(types)} ({', '.join(types)})")
    print(f"enum values: {total_vals}")
    print(f"constants: {len(constants)}")
    print(f"missing: {len(missing)}")
    for name in missing:
        print(f"  {name}")
    return 1 if missing else 0


if __name__ == "__main__":
    sys.exit(main())
