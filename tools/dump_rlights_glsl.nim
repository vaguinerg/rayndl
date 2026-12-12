## Dumps the transpiled GLSL 450 of every embedded rlights shader
## into build/rlights-shaders/ for glslc precompilation.
import std/os
import rayndl
createDir("build/rlights-shaders")
for kind in RLG_Shader:
  let (vs, fs) = rlgEmbeddedShaderSource(kind)
  let (v450, f450) = transpileGlslForVulkan(vs, fs)
  if v450.len == 0 or f450.len == 0:
    quit("transpile failed for " & $kind)
  writeFile("build/rlights-shaders/" & $kind.ord & ".vert", v450)
  writeFile("build/rlights-shaders/" & $kind.ord & ".frag", f450)
  echo kind, " dumped"
