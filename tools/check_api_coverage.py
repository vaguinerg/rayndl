#!/usr/bin/env python3
"""Compare the raylib/rlgl/raymath C API against rayndl's exports.

Checks, for raylib.h + rlgl.h + raymath.h (raylib 5.5, expected at
~/workspace/raylib-5.5/src):

1. Functions: every RLAPI/RMAPI declaration vs exported Nim procs.
2. Types: every public typedef (struct, enum, alias, callback) in the
   API section of each header vs exported Nim type names. Typedefs in
   the implementation section (rlglData, rl_float16, rlglLoadProc in
   rlgl.h) are internal to the C implementation, not public API, and
   are excluded. `bool` is a Nim builtin.
3. Enum values: every enumerator vs exported Nim names (enum members
   of exported enum types, plus exported consts/procs).

Exits 1 if anything is missing.
"""
import re, sys, pathlib

RAY = pathlib.Path.home() / "workspace/raylib-5.5/src"
SRC = pathlib.Path(__file__).resolve().parent.parent / "src"
HEADERS = [("raylib.h", "RLAPI"), ("rlgl.h", "RLAPI"), ("raymath.h", "RMAPI")]


def strip_comments(txt):
    txt = re.sub(r"/\*.*?\*/", "", txt, flags=re.S)
    return re.sub(r"//[^\n]*", "", txt)


def api_section(txt):
    """Header text before the implementation section, comments stripped."""
    txt = strip_comments(txt)
    for marker in ("RLGL_IMPLEMENTATION", "RAYMATH_IMPLEMENTATION"):
        i = txt.find(marker)
        if i != -1:
            txt = txt[:txt.rfind("\n", 0, i)]
            break
    return txt


def c_functions(header, marker):
    names = []
    for line in (RAY / header).read_text(errors="ignore").splitlines():
        m = re.match(rf"\s*{marker}\s+[\w\s\*]+?\b([A-Za-z_]\w*)\s*\(", line)
        if m:
            names.append(m.group(1))
    return names


def c_types_and_enum_values(header):
    """(type names, {enum name: [values]}) from the public API section."""
    txt = api_section((RAY / header).read_text(errors="ignore"))
    types, enums = {}, {}
    for m in re.finditer(r"typedef\s+struct\s+(\w+)\s*(?:\{.*?\}\s*\w+\s*|(\w+)\s*;)",
                         txt, re.S):
        types.setdefault(m.group(2) or m.group(1), header)
    for m in re.finditer(r"typedef\s+enum(?:\s+\w+)?\s*\{(.*?)\}\s*(\w+)\s*;",
                         txt, re.S):
        types.setdefault(m.group(2), header)
        vals = []
        for part in m.group(1).split(","):
            part = part.split("=")[0].strip()
            if re.fullmatch(r"[A-Za-z_]\w*", part):
                vals.append(part)
        enums.setdefault(m.group(2), (header, vals))
    for m in re.finditer(r"typedef\s+(\w+)\s+(\w+)\s*;", txt):
        if m.group(1) not in ("struct", "enum"):
            types.setdefault(m.group(2), header)
    for m in re.finditer(r"typedef\s+[\w\s\*]+?\(\s*\*\s*(\w+)\s*\)\s*\(", txt):
        types.setdefault(m.group(1), header)
    return types, enums


def nim_exports():
    """Exported names, exported type names and exported enum members."""
    names, types, enum_members = set(), set(), set()
    for f in SRC.rglob("*.nim"):
        txt = f.read_text(errors="ignore")
        names |= set(re.findall(r"\b([A-Za-z_]\w*)\*", txt))
        types |= set(re.findall(
            r"^[ \t]{0,2}(?:type[ \t]+)?([A-Za-z_]\w*)\*\s*=\s*(?:object|enum|ref|proc|distinct|\w)",
            txt, re.M))
        for m in re.finditer(
                r"^[ \t]{0,2}(?:type[ \t]+)?\w+\*\s*=\s*enum\b[^\n]*\n((?:[ \t]+[^\n]*\n?)+)",
                txt, re.M):
            for line in m.group(1).splitlines():
                line = line.split("##")[0].strip().rstrip(",")
                mm = re.match(r"([A-Za-z_]\w*)", line)
                if mm and not line.startswith(("proc ", "type ", "const")):
                    enum_members.add(mm.group(1))
    return names, types, enum_members


want_fn = {}
for h, mk in HEADERS:
    for n in c_functions(h, mk):
        want_fn.setdefault(n, h)

have = set()
for f in SRC.rglob("*.nim"):
    txt = f.read_text(errors="ignore")
    have |= set(re.findall(
        r"^(?:proc|template|func|iterator|converter)\s+`?([A-Za-z_]\w*)`?\s*\*",
        txt, re.M))
    have |= set(re.findall(
        r"^(?:proc|template|func)\s+`?([A-Za-z_]\w*)`?\s*[\(\[]", txt, re.M))

missing_fn = sorted(n for n in want_fn if n not in have)
print(f"raylib+rlgl+raymath functions: {len(want_fn)}")
print(f"implemented in rayndl: {len(want_fn) - len(missing_fn)}")
print(f"missing: {len(missing_fn)}")
for n in missing_fn:
    print(f"  {want_fn[n]}: {n}")

want_types, want_enums = {}, {}
for h, _ in HEADERS:
    t, e = c_types_and_enum_values(h)
    for n, hdr in t.items():
        want_types.setdefault(n, hdr)
    for n, hv in e.items():
        want_enums.setdefault(n, hv)

nim_names, nim_types, nim_enum_members = nim_exports()
builtin = {"bool"}  # Nim builtin type, not something rayndl exports
n_builtin = len(builtin & set(want_types))
missing_types = sorted(n for n in want_types
                       if n not in builtin and n not in nim_types
                       and n not in nim_names)
print(f"raylib+rlgl+raymath types/enums: {len(want_types)}"
      f" ({n_builtin} Nim builtin: "
      f"{', '.join(sorted(builtin & set(want_types)))})")
print(f"implemented in rayndl: "
      f"{len(want_types) - len(missing_types) - n_builtin}")
print(f"missing types: {len(missing_types)}")
for n in missing_types:
    print(f"  {want_types[n]}: {n}")

missing_vals, total_vals = [], 0
for enum_name, (hdr, vals) in sorted(want_enums.items()):
    if enum_name in builtin:
        continue
    total_vals += len(vals)
    for v in vals:
        if v not in nim_enum_members and v not in nim_names:
            missing_vals.append((hdr, enum_name, v))
print(f"enum values: {total_vals}")
print(f"missing enum values: {len(missing_vals)}")
for hdr, enum_name, v in missing_vals:
    print(f"  {hdr}: {enum_name}.{v}")

sys.exit(1 if (missing_fn or missing_types or missing_vals) else 0)
