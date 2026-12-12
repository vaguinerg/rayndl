#!/bin/bash
# Regenera src/rayndl/shaders.nim (blobs embutidos) a partir de shaders/.
#   SPIR-V: glslc (NDK ou PATH)   -> Vulkan (Linux/Android/Windows)
#   DXIL:   dxc   (PATH ou $DXC)  -> D3D12 (Windows, fallback)
#   MSL:    fonte .metal embutida como string (o SDL compila em runtime)
# Sem dxc, o blob DXIL sai vazio e o Windows usa Vulkan (driver forcado).
set -e
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
mkdir -p build/shaders

GLSLC="${GLSLC:-$(command -v glslc || true)}"
if [ -z "$GLSLC" ]; then
  for c in "$HOME"/android-sdk/ndk/*/shader-tools/linux-x86_64/glslc \
           "$HOME"/android-sdk/ndk/*/shader-tools/darwin-x86_64/glslc; do
    [ -x "$c" ] && GLSLC="$c" && break
  done
fi
[ -n "$GLSLC" ] || { echo "glslc nao encontrado (defina GLSLC)"; exit 1; }
echo "glslc: $GLSLC"
"$GLSLC" -fshader-stage=vert shaders/rayndl.vert       -o build/shaders/vert.spv
"$GLSLC" -fshader-stage=frag shaders/rayndl_color.frag -o build/shaders/color.spv
"$GLSLC" -fshader-stage=frag shaders/rayndl_tex.frag   -o build/shaders/tex.spv
"$GLSLC" -fshader-stage=frag shaders/rayndl_alpha.frag -o build/shaders/alpha.spv

DXC="${DXC:-$(command -v dxc || true)}"
if [ -n "$DXC" ]; then
  echo "dxc: $DXC"
  "$DXC" -T vs_6_0 -E main shaders/rayndl_vert.hlsl  -Fo build/shaders/vert.dxil
  "$DXC" -T ps_6_0 -E main shaders/rayndl_color.hlsl -Fo build/shaders/color.dxil
  "$DXC" -T ps_6_0 -E main shaders/rayndl_tex.hlsl   -Fo build/shaders/tex.dxil
  "$DXC" -T ps_6_0 -E main shaders/rayndl_alpha.hlsl -Fo build/shaders/alpha.dxil
else
  echo "AVISO: dxc nao encontrado; blobs DXIL vazios (Windows usa Vulkan)."
  : > build/shaders/vert.dxil; : > build/shaders/color.dxil
  : > build/shaders/tex.dxil;  : > build/shaders/alpha.dxil
fi

python3 - <<'PYEOF'
def emit_bytes(name, path, out):
    data = open(path, 'rb').read()
    out.write("const %s*: array[%d, uint8] = [" % (name, max(len(data), 1)))
    if not data:
        out.write("0'u8]\n\n"); return
    out.write("\n")
    for i in range(0, len(data), 12):
        out.write("  " + ", ".join("0x%02x'u8" % b for b in data[i:i+12]) + ",\n")
    out.write("]\n\n")

def emit_msl(name, path, out):
    src = open(path).read()
    assert '"""' not in src
    out.write('const %s* = """%s"""\n\n' % (name, src))

with open("src/rayndl/shaders.nim", "w") as out:
    out.write("## GERADO por tools/build_shaders.sh a partir de shaders/.\n")
    out.write("## Nao edite a mao; rode o script para regenerar.\n\n")
    for name, f in [("vertSpirv", "vert.spv"), ("colorSpirv", "color.spv"),
                    ("texSpirv", "tex.spv"), ("alphaSpirv", "alpha.spv"),
                    ("vertDxil", "vert.dxil"), ("colorDxil", "color.dxil"),
                    ("texDxil", "tex.dxil"), ("alphaDxil", "alpha.dxil")]:
        emit_bytes(name, "build/shaders/" + f, out)
    for name, f in [("vertMsl", "rayndl_vert.metal"),
                    ("colorMsl", "rayndl_color.metal"),
                    ("texMsl", "rayndl_tex.metal"),
                    ("alphaMsl", "rayndl_alpha.metal")]:
        emit_msl(name, "shaders/" + f, out)
print("src/rayndl/shaders.nim ok")
PYEOF
ls -lh build/shaders/ src/rayndl/shaders.nim
