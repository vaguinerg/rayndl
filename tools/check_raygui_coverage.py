#!/usr/bin/env python3
"""Compare the public raygui.h API against rayndl's raygui module.

Extracts, from the public section of raygui.h (everything before
RAYGUI_IMPLEMENTATION):

1. Functions: every RAYGUIAPI declaration.
2. Types: every public typedef (GuiStyleProp + the enums; the
   RAYGUI_STANDALONE raylib-type stand-ins are skipped, rayndl
   already provides those types).
3. Enum values: every enumerator of the public enums, with its
   value (implicit values are computed), including the 256
   GuiIconName values.
4. Constants: RAYGUI_VERSION*, SCROLLBAR_LEFT/RIGHT_SIDE.

...and checks each name is exported from src/rayndl/raygui.nim
(functions as `proc Name*`, types as `Name* =`, enum values with
the same ordinal, constants as `NAME* =`).

Usage: check_raygui_coverage.py [path/to/raygui.h]
Default header path: ../raylib-5.5/examples/shapes/raygui.h
relative to this project (i.e. ~/workspace/raylib-5.5/... for
the usual layout). Exits 1 if anything is missing.
"""
import pathlib
import re
import sys

PROJECT = pathlib.Path(__file__).resolve().parent.parent
MODULE = PROJECT / "src" / "rayndl" / "raygui.nim"
DEFAULT_HEADER = (PROJECT.parent / "raylib-5.5" / "examples" /
                  "shapes" / "raygui.h")


def strip_comments(txt):
    txt = re.sub(r"/\*.*?\*/", "", txt, flags=re.S)
    return re.sub(r"//[^\n]*", "", txt)


def public_section(txt):
    txt = strip_comments(txt)
    i = txt.find("RAYGUI_IMPLEMENTATION")
    if i != -1:
        txt = txt[:txt.rfind("\n", 0, i)]
    return txt


# RAYGUI_STANDALONE stand-ins for raylib types: rayndl already
# provides the real ones, they are not raygui API.
STANDALONE_TYPES = {"Vector2", "Vector3", "Color", "Rectangle",
                    "Texture2D", "Image", "GlyphInfo", "Font",
                    "bool"}


def c_api(txt):
    """(functions, types, {enum: {value: ordinal}}, constants)."""
    functions = []
    for m in re.finditer(r"RAYGUIAPI\s+[\w\s\*]+?\b(Gui\w+)\s*\(", txt):
        if m.group(1) not in functions:
            functions.append(m.group(1))

    types, enums = [], {}
    for m in re.finditer(
            r"typedef\s+enum\s*\{(.*?)\}\s*(\w+)\s*;", txt, re.S):
        name = m.group(2)
        if name in STANDALONE_TYPES:
            continue
        types.append(name)
        values = {}
        next_value = 0
        for part in m.group(1).split(","):
            part = part.strip()
            if not part:
                continue
            vm = re.fullmatch(r"([A-Za-z_]\w*)\s*(?:=\s*(-?\d+))?", part)
            if not vm:
                continue
            if vm.group(2) is not None:
                next_value = int(vm.group(2))
            values[vm.group(1)] = next_value
            next_value += 1
        enums[name] = values
    for m in re.finditer(
            r"typedef\s+struct\s*(?:\w+\s*)?\{(.*?)\}\s*(\w+)\s*;",
            txt, re.S):
        if m.group(2) not in types and \
                m.group(2) not in STANDALONE_TYPES:
            types.append(m.group(2))

    constants = []
    for m in re.finditer(
            r"#\s*define\s+(RAYGUI_VERSION\w*|SCROLLBAR_\w+_SIDE)\b",
            txt):
        if m.group(1) not in constants:
            constants.append(m.group(1))
    return functions, types, enums, constants


def nim_exports(txt):
    """(functions, types, {enum value: ordinal}, constants)."""
    functions = set(re.findall(r"^proc\s+(Gui\w+)\*", txt, re.M))
    types = set(re.findall(
        r"^\s*(?:type\s+)?(\w+)\*\s*=\s*(?:enum|object)", txt, re.M))
    constants = set(re.findall(r"^  (\w+)\*\s*=", txt, re.M))

    values = {}
    # Enum bodies: lines "  NAME = 123" or bare "  NAME" inside a
    # "type X* = enum" block (indented fields until dedent).
    lines = txt.splitlines()
    i = 0
    while i < len(lines):
        tm = re.match(r"^(\s*)(?:type\s+)?\w+\*\s*=\s*enum\s*$",
                      lines[i])
        if tm:
            field_indent = " " * (len(tm.group(1)) + 2)
            next_value = 0
            i += 1
            while i < len(lines):
                line = lines[i]
                if line.strip() == "" or \
                        line.startswith(field_indent + "##"):
                    i += 1
                    continue
                m = re.match(r"^" + field_indent +
                             r"([A-Z][A-Z0-9_]*)\s*"
                             r"(?:=\s*(-?\d+))?\s*(?:##.*)?$", line)
                if not m:
                    break
                if m.group(2) is not None:
                    next_value = int(m.group(2))
                values[m.group(1)] = next_value
                next_value += 1
                i += 1
            continue
        i += 1
    return functions, types, values, constants


def main():
    header = pathlib.Path(sys.argv[1]) if len(sys.argv) > 1 \
        else DEFAULT_HEADER
    if not header.exists():
        print(f"raygui.h not found: {header}")
        return 1
    c_funcs, c_types, c_enums, c_consts = c_api(
        public_section(header.read_text()))
    n_funcs, n_types, n_values, n_consts = nim_exports(
        MODULE.read_text())

    missing = []
    for name in c_funcs:
        if name not in n_funcs:
            missing.append(f"function {name}")
    for name in c_types:
        if name not in n_types:
            missing.append(f"type {name}")
    enum_value_count = 0
    for enum, values in c_enums.items():
        for name, ordinal in values.items():
            enum_value_count += 1
            if name not in n_values:
                missing.append(f"enum value {enum}.{name}")
            elif n_values[name] != ordinal:
                missing.append(
                    f"enum value {enum}.{name} = {n_values[name]} "
                    f"(header: {ordinal})")
    for name in c_consts:
        if name not in n_consts:
            missing.append(f"constant {name}")

    print(f"raygui.h public API: {len(c_funcs)} functions, "
          f"{len(c_types)} types, {len(c_enums)} enums, "
          f"{enum_value_count} enum values, "
          f"{len(c_consts)} constants")
    print(f"rayndl raygui module exports: {len(n_funcs)} Gui* "
          f"functions (incl. overloads counted once), "
          f"{len(n_values)} enum values")
    if missing:
        print(f"MISSING {len(missing)}:")
        for name in missing:
            print(f"  - {name}")
        return 1
    print("missing: 0 (full raygui coverage)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
