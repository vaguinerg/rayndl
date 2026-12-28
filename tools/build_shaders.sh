#!/bin/bash
# Regenerates src/rayndl/shaders.nim (embedded blobs) from shaders/.
#   SPIR-V: glslc (NDK or PATH)   -> Vulkan (Linux/Android/Windows)
#   DXIL:   dxc   (PATH or $DXC)  -> D3D12 (Windows, fallback)
#   MSL:    .metal source embedded as a string (SDL compiles it at runtime)
#   WGSL:   .wgsl source embedded as a string (WebGPU; SDL compiles
#           it at runtime, entrypoint "main")
# Without dxc, DXIL blobs are empty and Windows uses Vulkan (forced driver).
# Blobs are embedded as escaped string literals, not byte arrays:
# large const byte arrays corrupt on Android, escaped strings do not.
# The static-mesh vertex shader is one template compiled four ways
# (static / instanced / skinned / instanced+skinned, see
# shaders/rayndl_static.vert); MSL/HLSL variants are produced by
# resolving the template's #ifdef blocks in the python step below.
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
[ -n "$GLSLC" ] || { echo "glslc not found (set GLSLC)"; exit 1; }
echo "glslc: $GLSLC"
"$GLSLC" -fshader-stage=vert shaders/rayndl.vert       -o build/shaders/vert.spv
"$GLSLC" -fshader-stage=vert shaders/rayndl_static.vert -o build/shaders/static_vert.spv
"$GLSLC" -fshader-stage=vert -DINSTANCED shaders/rayndl_static.vert -o build/shaders/static_instanced_vert.spv
"$GLSLC" -fshader-stage=vert -DSKINNED shaders/rayndl_static.vert -o build/shaders/static_skinned_vert.spv
"$GLSLC" -fshader-stage=vert -DINSTANCED -DSKINNED shaders/rayndl_static.vert -o build/shaders/static_instanced_skinned_vert.spv
"$GLSLC" -fshader-stage=vert shaders/rayndl_slim.vert   -o build/shaders/slim_vert.spv
"$GLSLC" -fshader-stage=frag shaders/rayndl_color.frag -o build/shaders/color.spv
"$GLSLC" -fshader-stage=frag shaders/rayndl_tex.frag   -o build/shaders/tex.spv
"$GLSLC" -fshader-stage=frag shaders/rayndl_alpha.frag -o build/shaders/alpha.spv
"$GLSLC" -fshader-stage=frag shaders/rayndl_vr.frag    -o build/shaders/vr.spv
"$GLSLC" -fshader-stage=vert shaders/rayndl_quad.vert  -o build/shaders/quad_vert.spv
"$GLSLC" -fshader-stage=frag shaders/rayndl_quad.frag  -o build/shaders/quad_frag.spv

# Resolve the static template's #ifdef INSTANCED / #ifdef SKINNED
# blocks for MSL and WGSL (embedded per variant) and HLSL (fed
# to dxc).
python3 - <<'PYEOF'
def resolve(src, defines):
    out, stack = [], []
    active = True
    for line in src.splitlines(keepends=True):
        s = line.strip()
        if s.startswith("#ifdef "):
            stack.append(active)
            active = active and s[7:].strip() in defines
        elif s.startswith("#ifndef "):
            stack.append(active)
            active = active and s[8:].strip() not in defines
        elif s == "#else":
            active = stack[-1] and not active
        elif s == "#endif":
            active = stack.pop()
        elif active:
            out.append(line)
    assert not stack, "unbalanced #ifdef in static template"
    return "".join(out)

variants = [("static", set()), ("static_instanced", {"INSTANCED"}),
            ("static_skinned", {"SKINNED"}),
            ("static_instanced_skinned", {"INSTANCED", "SKINNED"})]
for ext, src_path in [("metal", "shaders/rayndl_static_vert.metal"),
                      ("hlsl", "shaders/rayndl_static_vert.hlsl"),
                      ("wgsl", "shaders/rayndl_static_vert.wgsl")]:
    src = open(src_path).read()
    for name, defines in variants:
        with open("build/shaders/%s_vert.%s" % (name, ext), "w") as f:
            f.write(resolve(src, defines))
print("static variants resolved")
PYEOF

DXC="${DXC:-$(command -v dxc || true)}"
if [ -n "$DXC" ]; then
  echo "dxc: $DXC"
  "$DXC" -T vs_6_0 -E main shaders/rayndl_vert.hlsl  -Fo build/shaders/vert.dxil
  for v in static static_instanced static_skinned static_instanced_skinned; do
    "$DXC" -T vs_6_0 -E main "build/shaders/${v}_vert.hlsl" -Fo "build/shaders/${v}_vert.dxil"
  done
  "$DXC" -T vs_6_0 -E main shaders/rayndl_slim_vert.hlsl  -Fo build/shaders/slim_vert.dxil
  "$DXC" -T ps_6_0 -E main shaders/rayndl_color.hlsl -Fo build/shaders/color.dxil
  "$DXC" -T ps_6_0 -E main shaders/rayndl_tex.hlsl   -Fo build/shaders/tex.dxil
  "$DXC" -T ps_6_0 -E main shaders/rayndl_alpha.hlsl -Fo build/shaders/alpha.dxil
  "$DXC" -T ps_6_0 -E main shaders/rayndl_vr.hlsl    -Fo build/shaders/vr.dxil
  "$DXC" -T vs_6_0 -E main shaders/rayndl_quad_vert.hlsl -Fo build/shaders/quad_vert.dxil
  "$DXC" -T ps_6_0 -E main shaders/rayndl_quad_frag.hlsl -Fo build/shaders/quad_frag.dxil
else
  echo "WARNING: dxc not found; DXIL blobs empty (Windows uses Vulkan)."
  for f in vert static_vert static_instanced_vert static_skinned_vert \
           static_instanced_skinned_vert slim_vert color tex alpha vr quad_vert quad_frag; do
    : > "build/shaders/$f.dxil"
  done
fi

python3 - <<'PYEOF'
def emit_escaped(name, path, out):
    data = open(path, 'rb').read()
    if not data:
        out.write('const %s*: string = ""\n\n' % name)
        return
    parts = []
    for i in range(0, len(data), 96):
        chunk = data[i:i+96]
        parts.append('"' + ''.join('\\x%02x' % b for b in chunk) + '"')
    out.write("const %s*: string =\n    %s\n\n"
              % (name, " &\n    ".join(parts)))

def emit_source(name, path, out):
    # MSL/WGSL source embedded verbatim as a triple-quoted string.
    src = open(path).read()
    assert '"""' not in src
    out.write('const %s* = """%s"""\n\n' % (name, src))

with open("src/rayndl/shaders.nim", "w") as out:
    out.write("## GENERATED by tools/build_shaders.sh from shaders/.\n")
    out.write("## Do not edit by hand; run the script to regenerate.\n")
    out.write("## SPIR-V/DXIL blobs are escaped string literals:\n")
    out.write("## large const byte arrays corrupt on Android.\n\n")
    for name, f in [("vertSpirv", "vert.spv"),
                    ("staticVertSpirv", "static_vert.spv"),
                    ("staticInstancedVertSpirv",
                     "static_instanced_vert.spv"),
                    ("staticSkinnedVertSpirv",
                     "static_skinned_vert.spv"),
                    ("staticInstancedSkinnedVertSpirv",
                     "static_instanced_skinned_vert.spv"),
                    ("colorSpirv", "color.spv"),
                    ("texSpirv", "tex.spv"), ("alphaSpirv", "alpha.spv"),
                    ("vrSpirv", "vr.spv"),
                    ("slimVertSpirv", "slim_vert.spv"),
                    ("quadVertSpirv", "quad_vert.spv"),
                    ("quadFragSpirv", "quad_frag.spv"),
                    ("vertDxil", "vert.dxil"),
                    ("staticVertDxil", "static_vert.dxil"),
                    ("staticInstancedVertDxil",
                     "static_instanced_vert.dxil"),
                    ("staticSkinnedVertDxil",
                     "static_skinned_vert.dxil"),
                    ("staticInstancedSkinnedVertDxil",
                     "static_instanced_skinned_vert.dxil"),
                    ("colorDxil", "color.dxil"),
                    ("texDxil", "tex.dxil"), ("alphaDxil", "alpha.dxil"),
                    ("vrDxil", "vr.dxil"),
                    ("slimVertDxil", "slim_vert.dxil"),
                    ("quadVertDxil", "quad_vert.dxil"),
                    ("quadFragDxil", "quad_frag.dxil")]:
        emit_escaped(name, "build/shaders/" + f, out)
    for name, f in [("vertMsl", "shaders/rayndl_vert.metal"),
                    ("staticVertMsl",
                     "build/shaders/static_vert.metal"),
                    ("staticInstancedVertMsl",
                     "build/shaders/static_instanced_vert.metal"),
                    ("staticSkinnedVertMsl",
                     "build/shaders/static_skinned_vert.metal"),
                    ("staticInstancedSkinnedVertMsl",
                     "build/shaders/static_instanced_skinned_vert.metal"),
                    ("colorMsl", "shaders/rayndl_color.metal"),
                    ("texMsl", "shaders/rayndl_tex.metal"),
                    ("alphaMsl", "shaders/rayndl_alpha.metal"),
                    ("vrMsl", "shaders/rayndl_vr.metal"),
                    ("slimVertMsl", "shaders/rayndl_slim_vert.metal"),
                    ("quadVertMsl", "shaders/rayndl_quad_vert.metal"),
                    ("quadFragMsl", "shaders/rayndl_quad_frag.metal")]:
        emit_source(name, f, out)
    for name, f in [("vertWgsl", "shaders/rayndl_vert.wgsl"),
                    ("staticVertWgsl",
                     "build/shaders/static_vert.wgsl"),
                    ("staticInstancedVertWgsl",
                     "build/shaders/static_instanced_vert.wgsl"),
                    ("staticSkinnedVertWgsl",
                     "build/shaders/static_skinned_vert.wgsl"),
                    ("staticInstancedSkinnedVertWgsl",
                     "build/shaders/static_instanced_skinned_vert.wgsl"),
                    ("colorWgsl", "shaders/rayndl_color.wgsl"),
                    ("texWgsl", "shaders/rayndl_tex.wgsl"),
                    ("alphaWgsl", "shaders/rayndl_alpha.wgsl"),
                    ("vrWgsl", "shaders/rayndl_vr.wgsl"),
                    ("slimVertWgsl", "shaders/rayndl_slim_vert.wgsl"),
                    ("quadVertWgsl", "shaders/rayndl_quad_vert.wgsl"),
                    ("quadFragWgsl", "shaders/rayndl_quad_frag.wgsl")]:
        emit_source(name, f, out)
print("src/rayndl/shaders.nim ok")
PYEOF
ls -lh build/shaders/ src/rayndl/shaders.nim
