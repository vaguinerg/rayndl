#!/usr/bin/env python3
"""Regenerate src/rayndl/defaultfontdata.nim (embedded default font).

Subsets Liberation Sans Regular to Latin coverage, renames it
"Rayndl Default Sans" (the SIL OFL 1.1 reserved font name
"Liberation" must not be used by a modified version), and stores
the TTF as a byte array so the repository stays text-only. This
is the default font on every platform. License text:
LICENSES/OFL-1.1.txt.

The array form matters: a const string built from hundreds of
concatenated chunks makes the Nim compiler recurse deep enough
to overflow the 1 MB main-thread stack on Windows, breaking
every build there. A flat array literal compiles fine.

Usage: tools/build_default_font.py [path-to-LiberationSans-Regular.ttf]
Requires fonttools (pip install fonttools).
"""
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SOURCE = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(
    "/usr/share/fonts/truetype/liberation/LiberationSans-Regular.ttf")
UNICODES = ("U+0020-007E,U+00A0-00FF,U+0100-017F,U+2010-2027,"
            "U+2030-205E,U+20AC,U+2190-2193,U+2212,U+2260,"
            "U+2264,U+2265")

with tempfile.TemporaryDirectory() as tmp:
    subset = Path(tmp) / "subset.ttf"
    subprocess.run(
        [sys.executable, "-m", "fontTools.subset", str(SOURCE),
         f"--output-file={subset}", f"--unicodes={UNICODES}",
         "--layout-features=kern", "--no-hinting",
         "--desubroutinize"],
        check=True)
    from fontTools.ttLib import TTFont
    font = TTFont(subset)
    names = {1: "Rayndl Default Sans", 2: "Regular",
             3: "Rayndl Default Sans Regular",
             4: "Rayndl Default Sans Regular",
             6: "RayndlDefaultSans-Regular",
             16: "Rayndl Default Sans", 17: "Regular"}
    for name_id, value in names.items():
        font["name"].setName(value, name_id, 3, 1, 0x409)
        font["name"].setName(value, name_id, 1, 0, 0)
    renamed = Path(tmp) / "rayndl-default-sans.ttf"
    font.save(renamed)
    data = renamed.read_bytes()

lines = []
for i in range(0, len(data), 16):
    lines.append("  " + ", ".join(str(b) for b in data[i:i + 16]))
body = ",\n".join(lines)
out = f'''## Embedded default font for every platform: a Latin subset of
## Liberation Sans Regular, renamed "Rayndl Default Sans" as the
## SIL Open Font License 1.1 requires for modified versions (the
## reserved font name "Liberation" is not used). Copyright and
## license: see LICENSES/OFL-1.1.txt. Regenerate with
## tools/build_default_font.py. Stored as a byte array so the
## repository stays text-only; a concatenated const string would
## overflow the Nim compiler's stack on Windows (see the script).

const embeddedDefaultFont*: array[{len(data)}, uint8] = [
{body}]
'''
target = ROOT / "src/rayndl/defaultfontdata.nim"
target.write_text(out)
print(f"{target}: {len(data)} bytes TTF embedded")
