## customshaders.nim — custom shaders (raylib Shader API) on SDL_GPU,
## plus the rlgl blend-factor commands (BeginBlendMode itself lives
## in window.nim; the modes, including BLEND_CUSTOM and
## BLEND_CUSTOM_SEPARATE, are resolved in backend.nim).
##
## ## Accepted shader formats
##
## Per stage, LoadShader/LoadShaderFromMemory accept:
##
## - SPIR-V binary (`.spv`, or code starting with the SPIR-V magic):
##   Vulkan. Uniforms and samplers are reflected from the binary
##   (OpName/OpMemberName + Offset/Binding decorations), so
##   GetShaderLocation works by name. Authoring convention (SDL_GPU):
##   fragment samplers `layout(set = 2, binding = N)`, fragment
##   uniform block `layout(set = 3, binding = 0)`, vertex uniform
##   block `layout(set = 1, binding = 0)`, vertex inputs at
##   location 0 (vec4 clip position), 1 (vec4 color), 2 (vec2 uv),
##   fragment inputs location 0 (vec4 color), 1 (vec2 uv).
## - MSL source (`.msl`/`.metal`, or Metal markers): macOS. Samplers
##   `[[texture(N)]]`/`[[sampler(N)]]`, uniforms one
##   `constant Uniforms &u [[buffer(0)]]` struct (fields are found by
##   GetShaderLocation). Entrypoint `main0` (or `main` if present).
## - DXIL binary (`.dxil`, DXBC container): D3D12. No name reflection
##   is available for DXIL, so GetShaderLocation returns -1 there
##   (the shader still runs; uniforms stay zero). Windows forces the
##   Vulkan driver anyway, so SPIR-V is the practical path.
## - HLSL source: compiled with an external `dxc` when one is found
##   ($RAYNDL_DXC or PATH); otherwise a clear error is logged.
## - GLSL, raylib style (see below).
##
## An empty file name / empty code selects the default shader for
## that stage, as in raylib.
##
## ## GLSL support and the compiler decision
##
## raylib shaders are GLSL compiled by OpenGL at runtime. SDL_GPU has
## no GLSL compiler: Vulkan wants SPIR-V, Metal wants MSL, D3D12
## wants DXIL. Vendoring glslang+SPIRV-Cross would add several MB of
## C++ to a deliberately lean library (the NDK's glslc alone is
## ~7 MB and platform-specific), and it does not exist at runtime on
## the user's phone. Instead rayndl transpiles the documented
## raylib-style GLSL subset:
##
## - Metal: GLSL -> MSL source, compiled by SDL at runtime. Works
##   everywhere the Metal backend runs.
## - D3D12: GLSL -> HLSL, then an external `dxc` if available.
## - Vulkan: GLSL -> GLSL 450 with explicit sets/bindings, then an
##   external `glslc`/`glslangValidator` if one is found
##   ($RAYNDL_GLSLC, PATH, or the Android NDK shader-tools under
##   ~/android-sdk). That covers desktop development machines. On a
##   device without a compiler (Android phone) GLSL loading fails
##   with a logged error telling you to precompile to `.spv` at build
##   time (tools/build_shaders.sh shows how) and ship the binary.
##
## Supported subset: `uniform sampler2D` (texture0 is slot 0, others
## follow in declaration order), scalar/vector/matrix uniforms and
## arrays of them (packed into one std140 uniform block; declared
## initializers and colDiffuse=white are honoured), varyings
## fragTexCoord/fragColor plus custom varyings when both stages are
## custom, attributes vertexPosition (NDC position, vec3),
## vertexTexCoord, vertexColor (vertexNormal/vertexTangent read as
## zero: the batcher has no such attribute yet), `out vec4 finalColor`
## or gl_FragColor, gl_Position, gl_FragCoord, helper functions,
## const globals, simple #define, texture()/texture2D() with two
## arguments, and the common math builtins (mix, fract, mod, atan,
## dFdx/dFdy, ...). Not supported: textureSize/texelFetch, sampler
## arrays, structs as uniforms, dynamic loop indexing of uniforms,
## vertex texture fetch; on Metal, helper functions also cannot
## reference uniforms/samplers (they are main() parameters there).
## Unsupported constructs log a clear error
## and the shader fails to load instead of silently misrendering.
##
## Positions: rayndl transforms vertices on the CPU, so the vertex
## shader receives clip-space position and `mvp` defaults to the
## identity matrix (matModel/matView/matProjection/matNormal too).
## Set them with SetShaderValueMatrix if your shader needs values.
##
## Uniform values are snapshotted per draw command: calling
## SetShaderValue between two draws in one frame affects only the
## second. Sampler slot 0 is the texture being drawn; pinning it
## with SetShaderValueTexture overrides the drawn texture.

import std/[os, osproc, sequtils, strutils, tables]
import ./types
import ./backend

# ------------------------------------------------------------------ types
type
  Shader* = object
    id*: uint32        ## 0 = invalid
    locs*: seq[int]    ## RL_MAX_SHADER_LOCATIONS entries, -1 = absent

  ShaderLocationIndex* = enum
    SHADER_LOC_VERTEX_POSITION = 0
    SHADER_LOC_VERTEX_TEXCOORD01
    SHADER_LOC_VERTEX_TEXCOORD02
    SHADER_LOC_VERTEX_NORMAL
    SHADER_LOC_VERTEX_TANGENT
    SHADER_LOC_VERTEX_COLOR
    SHADER_LOC_MATRIX_MVP
    SHADER_LOC_MATRIX_VIEW
    SHADER_LOC_MATRIX_PROJECTION
    SHADER_LOC_MATRIX_MODEL
    SHADER_LOC_MATRIX_NORMAL
    SHADER_LOC_VECTOR_VIEW
    SHADER_LOC_COLOR_DIFFUSE
    SHADER_LOC_COLOR_SPECULAR
    SHADER_LOC_COLOR_AMBIENT
    SHADER_LOC_MAP_ALBEDO
    SHADER_LOC_MAP_METALNESS
    SHADER_LOC_MAP_NORMAL
    SHADER_LOC_MAP_ROUGHNESS
    SHADER_LOC_MAP_OCCLUSION
    SHADER_LOC_MAP_EMISSION
    SHADER_LOC_MAP_HEIGHT
    SHADER_LOC_MAP_CUBEMAP
    SHADER_LOC_MAP_IRRADIANCE
    SHADER_LOC_MAP_PREFILTER
    SHADER_LOC_MAP_BRDF
    SHADER_LOC_VERTEX_BONEIDS
    SHADER_LOC_VERTEX_BONEWEIGHTS
    SHADER_LOC_BONE_MATRICES

  ShaderUniformDataType* = enum
    SHADER_UNIFORM_FLOAT = 0
    SHADER_UNIFORM_VEC2
    SHADER_UNIFORM_VEC3
    SHADER_UNIFORM_VEC4
    SHADER_UNIFORM_INT
    SHADER_UNIFORM_IVEC2
    SHADER_UNIFORM_IVEC3
    SHADER_UNIFORM_IVEC4
    SHADER_UNIFORM_SAMPLER2D

  ShaderAttributeDataType* = enum
    SHADER_ATTRIB_FLOAT = 0
    SHADER_ATTRIB_VEC2
    SHADER_ATTRIB_VEC3
    SHADER_ATTRIB_VEC4

const
  RL_MAX_SHADER_LOCATIONS* = 32
  SHADER_LOC_MAP_DIFFUSE* = SHADER_LOC_MAP_ALBEDO
  SHADER_LOC_MAP_SPECULAR* = SHADER_LOC_MAP_METALNESS
  # OpenGL blend factors/equations (rlgl.h), for rlSetBlendFactors*.
  RL_ZERO* = 0
  RL_ONE* = 1
  RL_SRC_COLOR* = 0x0300
  RL_ONE_MINUS_SRC_COLOR* = 0x0301
  RL_SRC_ALPHA* = 0x0302
  RL_ONE_MINUS_SRC_ALPHA* = 0x0303
  RL_DST_ALPHA* = 0x0304
  RL_ONE_MINUS_DST_ALPHA* = 0x0305
  RL_DST_COLOR* = 0x0306
  RL_ONE_MINUS_DST_COLOR* = 0x0307
  RL_SRC_ALPHA_SATURATE* = 0x0308
  RL_CONSTANT_COLOR* = 0x8001
  RL_ONE_MINUS_CONSTANT_COLOR* = 0x8002
  RL_CONSTANT_ALPHA* = 0x8003
  RL_ONE_MINUS_CONSTANT_ALPHA* = 0x8004
  RL_FUNC_ADD* = 0x8006
  RL_MIN* = 0x8007
  RL_MAX* = 0x8008
  RL_FUNC_SUBTRACT* = 0x800A
  RL_FUNC_REVERSE_SUBTRACT* = 0x800B

proc rlSetBlendFactors*(glSrcFactor, glDstFactor, glEquation: int) =
  ## rlgl: set factors/equation used by BLEND_CUSTOM. Takes OpenGL
  ## constants (RL_SRC_ALPHA etc.). Call before BeginBlendMode or
  ## between draws; each draw snapshots the current factors.
  setCustomBlendFactors(glSrcFactor, glDstFactor, glEquation)

proc rlSetBlendFactorsSeparate*(glSrcRGB, glDstRGB, glSrcAlpha,
                                glDstAlpha, glEqRGB, glEqAlpha: int) =
  ## rlgl: set separate RGB/alpha factors/equations used by
  ## BLEND_CUSTOM_SEPARATE. OpenGL constants, as above.
  setCustomBlendFactorsSeparate(glSrcRGB, glDstRGB, glSrcAlpha,
                                glDstAlpha, glEqRGB, glEqAlpha)

# ------------------------------------------------------------- internals
type
  UniformInfo = object
    name: string
    glslType: string     ## float/vec4/mat4/int/... ("" if reflected)
    arrayLen: int        ## 0 = not an array
    stage: int           ## 0 = vertex, 1 = fragment
    offset: int          ## byte offset in the stage uniform block
    size: int            ## bytes of one element
    arrayStride: int
    init: seq[float32]   ## declared initializer values, if any
  SamplerInfo = object
    name: string
    slot: int
    stage: int
  ShaderEntry = ref object
    gpu: CustomShader
    uniforms: seq[UniformInfo]
    samplers: seq[SamplerInfo]
    attribs: Table[string, int]
  StageKind = enum skDefault, skSpirv, skMsl, skDxil, skHlsl, skGlsl
  StageInput = object
    kind: StageKind
    code: string         ## source text or binary bytes
    origin: string       ## file name or "<memory>"

var
  registry: Table[uint32, ShaderEntry]
  nextShaderId: uint32 = 1

const
  FMT_SPIRV = 1'u32 shl 1
  FMT_DXIL = 1'u32 shl 3
  FMT_MSL = 1'u32 shl 4
  LocBase = 1000 ## GetShaderLocation returns LocBase + table index

proc shaderError(msg: string) = logMsg("shader: " & msg)

# ---------------------------------------------------------- type helpers
proc typeComponents(t: string): int =
  case t
  of "float", "int", "uint", "bool": 1
  of "vec2", "ivec2", "uvec2", "bvec2": 2
  of "vec3", "ivec3", "uvec3", "bvec3": 3
  of "vec4", "ivec4", "uvec4", "bvec4": 4
  of "mat2": 4
  of "mat3": 9
  of "mat4": 16
  else: 0

proc isMatrixType(t: string): bool = t in ["mat2", "mat3", "mat4"]
proc isUniformType(t: string): bool = typeComponents(t) > 0

proc mslType(t: string): string =
  case t
  of "vec2": "float2"
  of "vec3": "float3"
  of "vec4": "float4"
  of "ivec2": "int2"
  of "ivec3": "int3"
  of "ivec4": "int4"
  of "uvec2": "uint2"
  of "uvec3": "uint3"
  of "uvec4": "uint4"
  of "bvec2": "bool2"
  of "bvec3": "bool3"
  of "bvec4": "bool4"
  of "mat2": "float2x2"
  of "mat3": "float3x3"
  of "mat4": "float4x4"
  else: t

proc hlslType(t: string): string = mslType(t) # same spellings here

proc layoutUniforms(uniforms: var seq[UniformInfo], mslLayout: bool): int =
  ## Assigns offsets. std140 for SPIR-V/HLSL cbuffer; MSL struct
  ## layout differs for vec3 (16 bytes, 16-aligned) and arrays.
  ## Returns the block size in bytes (rounded up to 16).
  var offset = 0
  for u in uniforms.mitems:
    let comps = typeComponents(u.glslType)
    var align, size: int
    if isMatrixType(u.glslType):
      let cols = if u.glslType == "mat2": 2
                 elif u.glslType == "mat3": 3 else: 4
      align = 16
      size = cols * 16
      u.arrayStride = size
    elif comps == 1:
      align = 4; size = 4; u.arrayStride = 16
    elif comps == 2:
      align = 8; size = 8; u.arrayStride = 16
    elif comps == 3:
      align = 16
      size = if mslLayout: 16 else: 12
      u.arrayStride = 16
    else:
      align = 16; size = 16; u.arrayStride = 16
    if u.arrayLen > 0:
      align = 16
      if not isMatrixType(u.glslType): u.arrayStride = 16
    offset = (offset + align - 1) div align * align
    u.offset = offset
    u.size = size
    offset += (if u.arrayLen > 0: u.arrayStride * u.arrayLen else: size)
  (offset + 15) div 16 * 16

# --------------------------------------------------------- text scanning
proc stripComments(src: string): string =
  result = newStringOfCap(src.len)
  var i = 0
  while i < src.len:
    if i + 1 < src.len and src[i] == '/' and src[i + 1] == '/':
      while i < src.len and src[i] != '\n': inc i
    elif i + 1 < src.len and src[i] == '/' and src[i + 1] == '*':
      i += 2
      while i + 1 < src.len and not (src[i] == '*' and src[i + 1] == '/'):
        if src[i] == '\n': result.add '\n'
        inc i
      i += 2
    else:
      result.add src[i]
      inc i

proc isIdentChar(c: char): bool = c.isAlphaNumeric or c == '_'

proc replaceWord(src, word, repl: string): string =
  ## Whole-identifier replacement (not after a '.' member access).
  result = newStringOfCap(src.len)
  var i = 0
  while i < src.len:
    if src.continuesWith(word, i) and
       (i == 0 or not isIdentChar(src[i - 1])) and
       (i == 0 or src[i - 1] != '.') and
       (i + word.len >= src.len or not isIdentChar(src[i + word.len])):
      result.add repl
      i += word.len
    else:
      result.add src[i]
      inc i

proc containsWord(src, word: string): bool =
  var i = 0
  while i < src.len:
    let j = src.find(word, i)
    if j < 0: return false
    if (j == 0 or not isIdentChar(src[j - 1])) and
       (j + word.len >= src.len or not isIdentChar(src[j + word.len])):
      return true
    i = j + 1
  false

type
  VaryingInfo = object
    name, glslType: string
  GlslStage = object
    fragment: bool
    uniforms: seq[UniformInfo]
    samplers: seq[SamplerInfo]
    varyings: seq[VaryingInfo]  ## fragment inputs / vertex outputs
    attribs: seq[VaryingInfo]   ## vertex inputs
    outName: string             ## fragment output variable, if declared
    globals: seq[string]        ## const globals, helper functions
    body: string                ## main() body
    defines: seq[(string, string)]
    error: string

proc parseInitValues(init: string): seq[float32] =
  ## Numbers inside an initializer: vec4(1, 0.22, ...) or a scalar.
  var i = 0
  while i < init.len:
    if init[i].isDigit or (init[i] == '-' and i + 1 < init.len and
                           init[i + 1].isDigit) or
       (init[i] == '.' and i + 1 < init.len and init[i + 1].isDigit):
      var j = i
      if init[j] == '-': inc j
      while j < init.len and (init[j].isDigit or init[j] in {'.', 'e', 'E',
          '+', '-', 'f'}):
        # stop a +/- that is not part of an exponent
        if init[j] in {'+', '-'} and init[j - 1] notin {'e', 'E'}: break
        inc j
      var num = init[i ..< j]
      if num.endsWith('f'): num.setLen(num.len - 1)
      try: result.add parseFloat(num).float32
      except ValueError: discard
      i = j
    else:
      inc i

proc splitTopLevel(src: string): seq[string] =
  ## Splits GLSL into top-level chunks: declarations ending in ';'
  ## and function/struct definitions ending in '}' (+ optional ';').
  var i = 0
  while i < src.len:
    while i < src.len and src[i] in Whitespace: inc i
    if i >= src.len: break
    if src[i] == '#':
      var j = i
      while j < src.len and src[j] != '\n': inc j
      result.add src[i ..< j]
      i = j
      continue
    var depth = 0
    var j = i
    var sawBrace = false
    while j < src.len:
      case src[j]
      of '{': inc depth; sawBrace = true
      of '}':
        dec depth
        if sawBrace and depth == 0:
          inc j
          while j < src.len and src[j] in Whitespace: inc j
          if j < src.len and src[j] == ';': inc j
          break
      of ';':
        if depth == 0:
          inc j
          break
      else: discard
      inc j
    result.add src[i ..< j].strip()
    i = j

proc parseDecl(chunk: string): tuple[qual, typ, name: string,
                                     arrayLen: int, init: string] =
  ## Parses "[layout(...)] qualifier type name[[N]] [= init];"
  var s = chunk.strip()
  if s.endsWith(';'): s.setLen(s.len - 1)
  s = s.strip()
  if s.startsWith("layout"):
    let close = s.find(')')
    if close >= 0: s = s[close + 1 .. ^1].strip()
  let eq = s.find('=')
  if eq >= 0:
    result.init = s[eq + 1 .. ^1].strip()
    s = s[0 ..< eq].strip()
  let parts = s.splitWhitespace()
  if parts.len < 2: return
  var namePart = parts[^1]
  let bracket = namePart.find('[')
  if bracket >= 0:
    let closeB = namePart.find(']', bracket)
    if closeB > bracket + 1:
      try: result.arrayLen = parseInt(namePart[bracket + 1 ..< closeB])
      except ValueError: result.arrayLen = 0
    namePart = namePart[0 ..< bracket]
  result.name = namePart
  result.typ = parts[^2]
  result.qual = parts[0 ..< parts.len - 2].join(" ")

proc analyzeGlsl(code: string, fragment: bool): GlslStage =
  result.fragment = fragment
  let src = stripComments(code)
  var mainFound = false
  for chunk in splitTopLevel(src):
    if chunk.len == 0: continue
    if chunk.startsWith('#'):
      let parts = chunk[1 .. ^1].strip().splitWhitespace()
      if parts.len >= 3 and parts[0] == "define" and
         not parts[1].contains('('):
        result.defines.add (parts[1], parts[2 .. ^1].join(" "))
      continue
    if chunk.startsWith("precision"): continue
    if chunk.contains('{'):
      # Function or struct definition.
      let brace = chunk.find('{')
      let head = chunk[0 ..< brace].strip()
      if head.startsWith("struct"):
        result.globals.add chunk
        continue
      let paren = head.find('(')
      if paren < 0:
        result.error = "unsupported top-level block: " & head
        return
      let nameParts = head[0 ..< paren].strip().splitWhitespace()
      let fname = if nameParts.len > 0: nameParts[^1] else: ""
      let closeBrace = chunk.rfind('}')
      let body = chunk[brace + 1 ..< closeBrace]
      if fname == "main":
        result.body = body
        mainFound = true
      else:
        result.globals.add chunk
      continue
    let decl = parseDecl(chunk)
    if decl.name.len == 0: continue
    case decl.qual
    of "uniform":
      if decl.typ in ["sampler2D", "samplerCube"]:
        if decl.arrayLen > 0:
          result.error = "sampler arrays are not supported (" &
                         decl.name & ")"
          return
        if not fragment:
          result.error = "vertex texture fetch is not supported (" &
                         decl.name & ")"
          return
        result.samplers.add SamplerInfo(name: decl.name, stage: 1)
      elif isUniformType(decl.typ):
        result.uniforms.add UniformInfo(name: decl.name,
          glslType: decl.typ, arrayLen: decl.arrayLen,
          stage: if fragment: 1 else: 0,
          init: parseInitValues(decl.init))
      else:
        result.error = "unsupported uniform type '" & decl.typ &
                       "' for " & decl.name
        return
    of "varying", "in":
      if fragment:
        result.varyings.add VaryingInfo(name: decl.name,
                                        glslType: decl.typ)
      else:
        result.attribs.add VaryingInfo(name: decl.name,
                                       glslType: decl.typ)
    of "attribute":
      result.attribs.add VaryingInfo(name: decl.name, glslType: decl.typ)
    of "out":
      if fragment:
        result.outName = decl.name
      else:
        result.varyings.add VaryingInfo(name: decl.name,
                                        glslType: decl.typ)
    of "const":
      result.globals.add chunk
    else:
      # Plain global variable: keep it (zero-initialised by the
      # target languages only if it has an initializer; GLSL ES
      # requires one for const, plain globals are rare in shaders).
      if decl.typ.len > 0 and isUniformType(decl.typ):
        result.globals.add chunk
      else:
        result.error = "unsupported declaration: " & chunk
        return
  if not mainFound:
    result.error = "no main() function found"
    return
  # Sampler slots: texture0 first (the drawn texture), then the rest
  # in declaration order.
  var slot = 0
  for s in result.samplers.mitems:
    if s.name == "texture0": s.slot = 0
  for s in result.samplers.mitems:
    if s.name != "texture0":
      inc slot
      s.slot = slot
  # Unsupported constructs: fail loudly instead of misrendering.
  for bad in ["textureSize", "texelFetch", "textureLod", "textureProj",
              "textureGather", "imageLoad", "imageStore", "gl_InstanceID",
              "gl_VertexID", "gl_PrimitiveID"]:
    if containsWord(result.body, bad) or
       result.globals.join("\n").containsWord(bad):
      result.error = bad & " is not supported by the rayndl GLSL subset"
      return

type TargetLang = enum tlGlsl450, tlMsl, tlHlsl

proc transformTextureCalls(src: string, st: GlslStage,
                           lang: TargetLang): string =
  ## texture(name, uv) / texture2D(name, uv) -> target sampling.
  result = src
  if lang == tlGlsl450:
    result = replaceWord(result, "texture2D", "texture")
    return
  for fname in ["texture2D", "texture"]:
    var outStr = ""
    var i = 0
    while i < result.len:
      let j = result.find(fname & "(", i)
      if j < 0:
        outStr.add result[i .. ^1]
        break
      if j > 0 and (isIdentChar(result[j - 1]) or result[j - 1] == '.'):
        outStr.add result[i ..< j + fname.len]
        i = j + fname.len
        continue
      # find matching close paren and top-level comma
      var depth = 0
      var comma = -1
      var k = j + fname.len
      while k < result.len:
        case result[k]
        of '(': inc depth
        of ')':
          dec depth
          if depth == 0: break
        of ',':
          if depth == 1 and comma < 0: comma = k
        else: discard
        inc k
      if k >= result.len or comma < 0:
        outStr.add result[i .. ^1]
        i = result.len
        break
      let samplerName = result[j + fname.len + 1 ..< comma].strip()
      let uv = result[comma + 1 ..< k].strip()
      outStr.add result[i ..< j]
      if lang == tlMsl:
        outStr.add samplerName & "Tex.sample(" & samplerName & "Smp, " &
                   uv & ")"
      else:
        outStr.add samplerName & "Tex.Sample(" & samplerName & "Smp, " &
                   uv & ")"
      i = k + 1
    result = outStr

proc transformBody(src: string, st: GlslStage, lang: TargetLang): string =
  result = src
  for (name, value) in st.defines:
    result = replaceWord(result, name, "(" & value & ")")
  result = transformTextureCalls(result, st, lang)
  if lang != tlGlsl450:
    # Type constructors and builtins with different spellings.
    for (g, t) in [("vec2", "float2"), ("vec3", "float3"),
                   ("vec4", "float4"), ("ivec2", "int2"),
                   ("ivec3", "int3"), ("ivec4", "int4"),
                   ("uvec2", "uint2"), ("uvec3", "uint3"),
                   ("uvec4", "uint4"), ("bvec2", "bool2"),
                   ("bvec3", "bool3"), ("bvec4", "bool4"),
                   ("mat2", "float2x2"), ("mat3", "float3x3"),
                   ("mat4", "float4x4"), ("mod", "fmod"),
                   ("dFdx", if lang == tlMsl: "dfdx" else: "ddx"),
                   ("dFdy", if lang == tlMsl: "dfdy" else: "ddy"),
                   ("fwidth", if lang == tlMsl: "fwidth" else: "fwidth")]:
      result = replaceWord(result, g, t)
    if lang == tlHlsl:
      result = replaceWord(result, "mix", "lerp")
      result = replaceWord(result, "fract", "frac")
    # atan(y, x) two-argument form -> atan2 (one-arg stays atan).
    var outStr = ""
    var i = 0
    while i < result.len:
      let j = result.find("atan(", i)
      if j < 0:
        outStr.add result[i .. ^1]; break
      if j > 0 and isIdentChar(result[j - 1]):
        outStr.add result[i ..< j + 5]; i = j + 5; continue
      var depth = 0
      var hasComma = false
      var k = j + 4
      while k < result.len:
        case result[k]
        of '(': inc depth
        of ')':
          dec depth
          if depth == 0: break
        of ',':
          if depth == 1: hasComma = true
        else: discard
        inc k
      outStr.add result[i ..< j]
      outStr.add(if hasComma: "atan2(" else: "atan(")
      i = j + 5
    result = outStr
  # Fragment output / position builtins.
  if st.fragment:
    let outVar = if st.outName.len > 0: st.outName else: "finalColor"
    result = replaceWord(result, "gl_FragColor", outVar)
  result = replaceWord(result, "gl_FragCoord", "fragCoord")
  if not st.fragment:
    result = replaceWord(result, "gl_Position",
      case lang
      of tlGlsl450: "gl_Position"
      of tlMsl: "out.pos"
      of tlHlsl: "output.pos")

proc varyingLocation(name: string, customIndex: int): int =
  ## Fragment input / vertex output locations: color 0, uv 1,
  ## custom varyings from 2 in declaration order.
  case name
  of "fragColor": 0
  of "fragTexCoord": 1
  else: 2 + customIndex

proc customVaryings(st: GlslStage): seq[VaryingInfo] =
  for v in st.varyings:
    if v.name notin ["fragColor", "fragTexCoord"]:
      result.add v

proc uniformBlockDecl(st: GlslStage, lang: TargetLang): string =
  if st.uniforms.len == 0: return ""
  case lang
  of tlGlsl450:
    let set = if st.fragment: 3 else: 1
    result = "layout(set = " & $set & ", binding = 0) uniform " &
             "RayndlUniforms {\n"
    for u in st.uniforms:
      result.add "    " & u.glslType & " " & u.name &
        (if u.arrayLen > 0: "[" & $u.arrayLen & "]" else: "") & ";\n"
    result.add "} rayndlU;\n"
  of tlMsl, tlHlsl:
    if lang == tlHlsl:
      let space = if st.fragment: 3 else: 1
      result = "cbuffer RayndlUniforms : register(b0, space" & $space &
               ") {\n"
      for u in st.uniforms:
        result.add "    " & hlslType(u.glslType) & " " & u.name &
          (if u.arrayLen > 0: "[" & $u.arrayLen & "]" else: "") & ";\n"
      result.add "};\n"
    else:
      result = "struct RayndlUniforms {\n"
      for u in st.uniforms:
        result.add "    " & mslType(u.glslType) & " " & u.name &
          (if u.arrayLen > 0: "[" & $u.arrayLen & "]" else: "") & ";\n"
      result.add "};\n"
  for u in st.uniforms:
    let prefix = if lang == tlGlsl450: "rayndlU."
                 elif lang == tlMsl: "rayndlU."
                 else: ""
    if prefix.len > 0:
      result.add "#define " & u.name & " " & prefix & u.name & "\n"

proc generateGlsl450(st: GlslStage): string =
  result = "#version 450\n"
  if st.fragment:
    result.add "layout(location = 0) in vec4 vColor;\n"
    result.add "layout(location = 1) in vec2 vUV;\n"
    for i, v in customVaryings(st):
      result.add "layout(location = " & $varyingLocation(v.name, i) &
                 ") in " & v.glslType & " " & v.name & ";\n"
    result.add "layout(location = 0) out vec4 outColor;\n"
    for s in st.samplers:
      result.add "layout(set = 2, binding = " & $s.slot &
                 ") uniform sampler2D " & s.name & ";\n"
  else:
    result.add "layout(location = 0) in vec4 inPos;\n"
    result.add "layout(location = 1) in vec4 inColor;\n"
    result.add "layout(location = 2) in vec2 inUV;\n"
    result.add "layout(location = 0) out vec4 vColor;\n"
    result.add "layout(location = 1) out vec2 vUV;\n"
    for i, v in customVaryings(st):
      result.add "layout(location = " & $varyingLocation(v.name, i) &
                 ") out " & v.glslType & " " & v.name & ";\n"
  result.add uniformBlockDecl(st, tlGlsl450)
  for g in st.globals:
    result.add transformBody(g, st, tlGlsl450) & "\n"
  result.add "void main() {\n"
  if st.fragment:
    result.add "    vec4 fragCoord = gl_FragCoord;\n"
    result.add "    vec4 fragColor = vColor;\n"
    result.add "    vec2 fragTexCoord = vUV;\n"
    let outVar = if st.outName.len > 0: st.outName else: "finalColor"
    result.add "    vec4 " & outVar & " = vec4(0.0);\n"
    result.add transformBody(st.body, st, tlGlsl450)
    result.add "\n    outColor = " & outVar & ";\n}\n"
  else:
    result.add "    vec3 vertexPosition = inPos.xyz / inPos.w;\n"
    result.add "    vec2 vertexTexCoord = inUV;\n"
    result.add "    vec4 vertexColor = inColor;\n"
    result.add "    vec3 vertexNormal = vec3(0.0);\n"
    result.add "    vec4 vertexTangent = vec4(0.0);\n"
    result.add "    vec4 fragColor = inColor;\n"
    result.add "    vec2 fragTexCoord = inUV;\n"
    result.add "    gl_Position = inPos;\n"
    result.add transformBody(st.body, st, tlGlsl450)
    result.add "\n    vColor = fragColor;\n    vUV = fragTexCoord;\n}\n"

proc generateMsl(st: GlslStage): string =
  result = "#include <metal_stdlib>\nusing namespace metal;\n"
  let customs = customVaryings(st)
  if st.fragment:
    result.add "struct FSIn {\n    float4 pos [[position]];\n" &
               "    float4 color;\n    float2 uv;\n"
    for v in customs:
      result.add "    " & mslType(v.glslType) & " " & v.name & ";\n"
    result.add "};\n"
  else:
    result.add "struct VSIn {\n    float4 pos [[attribute(0)]];\n" &
               "    float4 color [[attribute(1)]];\n" &
               "    float2 uv [[attribute(2)]];\n};\n"
    result.add "struct VSOut {\n    float4 pos [[position]];\n" &
               "    float4 color;\n    float2 uv;\n"
    for v in customs:
      result.add "    " & mslType(v.glslType) & " " & v.name & ";\n"
    result.add "    float pointSize [[point_size]];\n};\n"
  result.add uniformBlockDecl(st, tlMsl)
  for g in st.globals:
    result.add transformBody(g, st, tlMsl) & "\n"
  if st.fragment:
    result.add "fragment float4 main0(FSIn in [[stage_in]]"
    for s in st.samplers:
      result.add ",\n    texture2d<float> " & s.name & "Tex [[texture(" &
                 $s.slot & ")]], sampler " & s.name & "Smp [[sampler(" &
                 $s.slot & ")]]"
    if st.uniforms.len > 0:
      result.add ",\n    constant RayndlUniforms &rayndlU [[buffer(0)]]"
    result.add ") {\n"
    result.add "    float4 fragCoord = in.pos;\n"
    result.add "    float4 fragColor = in.color;\n"
    result.add "    float2 fragTexCoord = in.uv;\n"
    for v in customs:
      result.add "    " & mslType(v.glslType) & " " & v.name &
                 " = in." & v.name & ";\n"
    let outVar = if st.outName.len > 0: st.outName else: "finalColor"
    result.add "    float4 " & outVar & " = float4(0.0);\n"
    result.add transformBody(st.body, st, tlMsl)
    result.add "\n    return " & outVar & ";\n}\n"
  else:
    result.add "vertex VSOut main0(VSIn in [[stage_in]]"
    if st.uniforms.len > 0:
      result.add ",\n    constant RayndlUniforms &rayndlU [[buffer(0)]]"
    result.add ") {\n    VSOut out;\n"
    result.add "    out.pos = in.pos;\n    out.color = in.color;\n" &
               "    out.uv = in.uv;\n    out.pointSize = 1.0;\n"
    result.add "    float3 vertexPosition = in.pos.xyz / in.pos.w;\n"
    result.add "    float2 vertexTexCoord = in.uv;\n"
    result.add "    float4 vertexColor = in.color;\n"
    result.add "    float3 vertexNormal = float3(0.0);\n"
    result.add "    float4 vertexTangent = float4(0.0);\n"
    result.add "    float4 fragColor = in.color;\n"
    result.add "    float2 fragTexCoord = in.uv;\n"
    for v in customs:
      result.add "    " & mslType(v.glslType) & " " & v.name &
                 " = " & mslType(v.glslType) & "(0.0);\n"
    result.add transformBody(st.body, st, tlMsl)
    result.add "\n    out.color = fragColor;\n    out.uv = fragTexCoord;\n"
    for v in customs:
      result.add "    out." & v.name & " = " & v.name & ";\n"
    result.add "    return out;\n}\n"

proc generateHlsl(st: GlslStage): string =
  let customs = customVaryings(st)
  if st.fragment:
    for s in st.samplers:
      result.add "Texture2D " & s.name & "Tex : register(t" & $s.slot &
                 ", space2);\nSamplerState " & s.name &
                 "Smp : register(s" & $s.slot & ", space2);\n"
    result.add "struct PSInput {\n    float4 pos : SV_Position;\n" &
               "    float4 color : TEXCOORD0;\n" &
               "    float2 uv : TEXCOORD1;\n"
    for i, v in customs:
      result.add "    " & hlslType(v.glslType) & " " & v.name &
                 " : TEXCOORD" & $(2 + i) & ";\n"
    result.add "};\n"
  else:
    result.add "struct VSInput {\n    float4 pos : TEXCOORD0;\n" &
               "    float4 color : TEXCOORD1;\n" &
               "    float2 uv : TEXCOORD2;\n};\n"
    result.add "struct VSOutput {\n    float4 pos : SV_Position;\n" &
               "    float4 color : TEXCOORD0;\n" &
               "    float2 uv : TEXCOORD1;\n"
    for i, v in customs:
      result.add "    " & hlslType(v.glslType) & " " & v.name &
                 " : TEXCOORD" & $(2 + i) & ";\n"
    result.add "};\n"
  result.add uniformBlockDecl(st, tlHlsl)
  for g in st.globals:
    result.add transformBody(g, st, tlHlsl) & "\n"
  if st.fragment:
    result.add "float4 main(PSInput input) : SV_Target {\n"
    result.add "    float4 fragCoord = input.pos;\n"
    result.add "    float4 fragColor = input.color;\n"
    result.add "    float2 fragTexCoord = input.uv;\n"
    for v in customs:
      result.add "    " & hlslType(v.glslType) & " " & v.name &
                 " = input." & v.name & ";\n"
    let outVar = if st.outName.len > 0: st.outName else: "finalColor"
    result.add "    float4 " & outVar & " = float4(0.0);\n"
    result.add transformBody(st.body, st, tlHlsl)
    result.add "\n    return " & outVar & ";\n}\n"
  else:
    result.add "VSOutput main(VSInput input) {\n    VSOutput output;\n"
    result.add "    output.pos = input.pos;\n" &
               "    output.color = input.color;\n" &
               "    output.uv = input.uv;\n"
    result.add "    float3 vertexPosition = input.pos.xyz / input.pos.w;\n"
    result.add "    float2 vertexTexCoord = input.uv;\n"
    result.add "    float4 vertexColor = input.color;\n"
    result.add "    float3 vertexNormal = float3(0.0);\n"
    result.add "    float4 vertexTangent = float4(0.0);\n"
    result.add "    float4 fragColor = input.color;\n"
    result.add "    float2 fragTexCoord = input.uv;\n"
    for v in customs:
      result.add "    " & hlslType(v.glslType) & " " & v.name &
                 " = " & hlslType(v.glslType) & "(0.0);\n"
    result.add transformBody(st.body, st, tlHlsl)
    result.add "\n    output.color = fragColor;\n" &
               "    output.uv = fragTexCoord;\n"
    for v in customs:
      result.add "    output." & v.name & " = " & v.name & ";\n"
    result.add "    return output;\n}\n"

proc transpileGlslToMsl*(code: string, fragment: bool): string =
  ## rayndl extra: transpiles the documented GLSL subset to MSL
  ## (empty string + logged error when outside the subset). Used by
  ## LoadShader on Metal; exposed for tooling/tests.
  let st = analyzeGlsl(code, fragment)
  if st.error.len > 0:
    shaderError(st.error)
    return ""
  generateMsl(st)

proc transpileGlslToHlsl*(code: string, fragment: bool): string =
  ## rayndl extra: transpiles the documented GLSL subset to HLSL.
  let st = analyzeGlsl(code, fragment)
  if st.error.len > 0:
    shaderError(st.error)
    return ""
  generateHlsl(st)

# ------------------------------------------------------- SPIR-V reflect
proc reflectSpirv(code: string, fragment: bool,
                  uniforms: var seq[UniformInfo],
                  samplers: var seq[SamplerInfo]): int =
  ## Returns the uniform block size in bytes. Reads OpName,
  ## OpMemberName, Binding/Offset decorations and member types.
  if code.len < 20: return 0
  var words = newSeq[uint32](code.len div 4)
  copyMem(addr words[0], unsafeAddr code[0], words.len * 4)
  if words[0] != 0x07230203'u32: return 0
  var names = initTable[uint32, string]()
  var memberNames = initTable[(uint32, uint32), string]()
  var bindings = initTable[uint32, uint32]()
  var memberOffsets = initTable[(uint32, uint32), uint32]()
  var typeSizes = initTable[uint32, int]()   ## byte size of a type id
  var typeKinds = initTable[uint32, string]()
  var structMembers = initTable[uint32, seq[uint32]]()
  var pointerBase = initTable[uint32, uint32]()
  var variables: seq[(uint32, uint32, uint32)] ## typeId, id, storage
  proc wordString(start: int): string =
    var i = start
    while i < words.len:
      let w = words[i]
      for shift in [0, 8, 16, 24]:
        let c = char((w shr shift) and 0xff)
        if c == '\0': return
        result.add c
      inc i
  var i = 5
  while i < words.len:
    let wordCount = int(words[i] shr 16)
    let opcode = int(words[i] and 0xffff)
    if wordCount <= 0 or i + wordCount > words.len: break
    let ops = words[i + 1 ..< i + wordCount]
    case opcode
    of 5: # OpName
      if ops.len >= 2: names[ops[0]] = wordString(i + 2)
    of 6: # OpMemberName
      if ops.len >= 3: memberNames[(ops[0], ops[1])] = wordString(i + 3)
    of 71: # OpDecorate
      if ops.len >= 3 and ops[1] == 33: bindings[ops[0]] = ops[2]
    of 72: # OpMemberDecorate
      if ops.len >= 4 and ops[2] == 35:
        memberOffsets[(ops[0], ops[1])] = ops[3]
    of 20: typeSizes[ops[0]] = 4; typeKinds[ops[0]] = "bool"
    of 21: typeSizes[ops[0]] = 4; typeKinds[ops[0]] = "int"
    of 22: typeSizes[ops[0]] = 4; typeKinds[ops[0]] = "float"
    of 23: # OpTypeVector
      if ops.len >= 3:
        typeSizes[ops[0]] = typeSizes.getOrDefault(ops[1], 4) *
                            ops[2].int
        typeKinds[ops[0]] = "vec" & $ops[2]
    of 24: # OpTypeMatrix
      if ops.len >= 3:
        typeSizes[ops[0]] = 16 * ops[2].int
        typeKinds[ops[0]] = "mat" & $ops[2]
    of 26: typeKinds[ops[0]] = "sampler"
    of 27: typeKinds[ops[0]] = "sampledImage"
    of 28: # OpTypeArray (length is a constant id; size unknown here)
      typeKinds[ops[0]] = "array"
      typeSizes[ops[0]] = 16
    of 30: # OpTypeStruct
      if ops.len >= 1:
        structMembers[ops[0]] = ops[1 .. ^1]
        typeKinds[ops[0]] = "struct"
    of 32: # OpTypePointer
      if ops.len >= 3: pointerBase[ops[0]] = ops[2]
    of 59: # OpVariable
      if ops.len >= 3: variables.add (ops[0], ops[1], ops[2])
    else: discard
    i += wordCount
  for (typeId, id, storage) in variables:
    let base = pointerBase.getOrDefault(typeId, typeId)
    let kind = typeKinds.getOrDefault(base, "")
    if storage == 0 and kind in ["sampledImage", "sampler"]:
      samplers.add SamplerInfo(
        name: names.getOrDefault(id, "texture" & $samplers.len),
        slot: bindings.getOrDefault(id, samplers.len.uint32).int,
        stage: if fragment: 1 else: 0)
    elif storage == 2 and kind == "struct":
      let members = structMembers.getOrDefault(base)
      for m, memberType in members:
        let offset = memberOffsets.getOrDefault(
          (base, m.uint32), 0).int
        let size = typeSizes.getOrDefault(memberType, 16)
        uniforms.add UniformInfo(
          name: memberNames.getOrDefault((base, m.uint32),
                                         "uniform" & $m),
          glslType: typeKinds.getOrDefault(memberType, ""),
          stage: if fragment: 1 else: 0, offset: offset, size: size,
          arrayStride: 16)
        result = max(result, offset + size)
  result = (result + 15) div 16 * 16

proc reflectMsl(code: string, fragment: bool,
                uniforms: var seq[UniformInfo],
                samplers: var seq[SamplerInfo]): int =
  ## Finds `struct Uniforms {...}`-style blocks and [[texture(N)]]
  ## parameters in user MSL. Returns uniform block size.
  let src = stripComments(code)
  for chunk in splitTopLevel(src):
    if chunk.startsWith("struct") and chunk.contains('{'):
      let brace = chunk.find('{')
      let closeBrace = chunk.rfind('}')
      let fields = chunk[brace + 1 ..< closeBrace]
      var found: seq[UniformInfo]
      for line in fields.split(';'):
        let decl = parseDecl(line.strip() & ";")
        # MSL field types float2/int3/float4x4 -> GLSL spellings
        var glsl = ""
        for (g, m) in [("float", "float"), ("int", "int"),
                       ("vec2", "float2"), ("vec3", "float3"),
                       ("vec4", "float4"), ("ivec2", "int2"),
                       ("ivec3", "int3"), ("ivec4", "int4"),
                       ("mat2", "float2x2"), ("mat3", "float3x3"),
                       ("mat4", "float4x4")]:
          if decl.typ == m: glsl = g
        if glsl.len > 0 and decl.name.len > 0 and
           decl.name notin ["pos", "color", "uv", "pointSize"]:
          found.add UniformInfo(name: decl.name, glslType: glsl,
            arrayLen: decl.arrayLen, stage: if fragment: 1 else: 0)
      # The uniform struct is the one referenced by [[buffer(0)]] or,
      # failing that, a struct that is not the stage IO struct.
      let head = chunk[0 ..< brace]
      if found.len > 0 and not head.contains("FSIn") and
         not head.contains("VSIn") and not head.contains("VSOut"):
        uniforms = found
  var searchFrom = 0
  while true:
    let j = src.find("[[texture(", searchFrom)
    if j < 0: break
    let closeP = src.find(')', j)
    if closeP < 0: break
    var slot = 0
    try: slot = parseInt(src[j + 10 ..< closeP].strip())
    except ValueError: discard
    # parameter name: last identifier before [[texture(
    let before = src[0 ..< j].strip()
    let parts = before.splitWhitespace()
    var name = "texture" & $slot
    if parts.len > 0:
      name = parts[^1]
      if name.endsWith("Tex"): name.setLen(name.len - 3)
    samplers.add SamplerInfo(name: name, slot: slot,
                             stage: if fragment: 1 else: 0)
    searchFrom = closeP
  if uniforms.len > 0:
    result = layoutUniforms(uniforms, mslLayout = true)
  elif src.contains("[[buffer("):
    result = 256 # unknown layout: reserve a block, names unavailable

# ---------------------------------------------------- external compilers
proc findGlslc(): string =
  let env = getEnv("RAYNDL_GLSLC")
  if env.len > 0 and fileExists(env): return env
  let inPath = findExe("glslc")
  if inPath.len > 0: return inPath
  let validator = findExe("glslangValidator")
  if validator.len > 0: return validator
  let home = getHomeDir()
  for ndk in walkDirs(home / "android-sdk" / "ndk" / "*"):
    for cand in [ndk / "shader-tools" / "linux-x86_64" / "glslc",
                 ndk / "shader-tools" / "darwin-x86_64" / "glslc"]:
      if fileExists(cand): return cand
  ""

proc compileWithGlslc(glsl450: string, fragment: bool): string =
  ## Returns SPIR-V bytes, or "" with the compiler output logged.
  let compiler = findGlslc()
  if compiler.len == 0: return ""
  let tmp = getTempDir() / ("rayndl_shader_" & $getCurrentProcessId())
  let srcPath = tmp & (if fragment: ".frag" else: ".vert")
  let outPath = tmp & ".spv"
  writeFile(srcPath, glsl450)
  let stage = if fragment: "frag" else: "vert"
  let cmd = if compiler.endsWith("glslangValidator"):
              quoteShell(compiler) & " -V -S " & stage & " " &
              quoteShell(srcPath) & " -o " & quoteShell(outPath)
            else:
              quoteShell(compiler) & " -fshader-stage=" & stage & " " &
              quoteShell(srcPath) & " -o " & quoteShell(outPath)
  let (output, exitCode) = execCmdEx(cmd)
  if exitCode != 0 or not fileExists(outPath):
    shaderError("GLSL compilation failed:\n" & output &
                "\n--- generated GLSL 450 ---\n" & glsl450)
    return ""
  result = readFile(outPath)
  removeFile(srcPath)
  removeFile(outPath)

proc compileWithDxc(hlsl: string, fragment: bool): string =
  let env = getEnv("RAYNDL_DXC")
  let compiler = if env.len > 0 and fileExists(env): env
                 else: findExe("dxc")
  if compiler.len == 0: return ""
  let tmp = getTempDir() / ("rayndl_shader_" & $getCurrentProcessId())
  let srcPath = tmp & ".hlsl"
  let outPath = tmp & ".dxil"
  writeFile(srcPath, hlsl)
  let profile = if fragment: "ps_6_0" else: "vs_6_0"
  let (output, exitCode) = execCmdEx(quoteShell(compiler) & " -T " &
    profile & " -E main " & quoteShell(srcPath) & " -Fo " &
    quoteShell(outPath))
  if exitCode != 0 or not fileExists(outPath):
    shaderError("HLSL compilation failed:\n" & output)
    return ""
  result = readFile(outPath)
  removeFile(srcPath)
  removeFile(outPath)

# ------------------------------------------------------------ stage build
proc classify(input: StageInput): StageKind =
  if input.code.len == 0: return skDefault
  let lower = input.origin.toLowerAscii()
  if input.code.len >= 4 and input.code[0] == '\x03' and
     input.code[1] == '\x02' and input.code[2] == '\x23' and
     input.code[3] == '\x07':
    return skSpirv
  if input.code.startsWith("DXBC"): return skDxil
  if lower.endsWith(".spv"): return skSpirv
  if lower.endsWith(".dxil"): return skDxil
  if lower.endsWith(".msl") or lower.endsWith(".metal"): return skMsl
  if lower.endsWith(".hlsl"): return skHlsl
  let code = input.code
  if code.contains("[[stage_in]]") or code.contains("metal_stdlib") or
     code.contains("[[texture("):
    return skMsl
  if code.contains("SV_Target") or code.contains("SV_Position") or
     code.contains("Texture2D"):
    return skHlsl
  skGlsl

type BuiltStage = object
  gpuShader: pointer
  uniforms: seq[UniformInfo]
  samplers: seq[SamplerInfo]
  uniformSize: int
  glsl: GlslStage
  hasGlsl: bool
  ok: bool

proc buildStage(input: StageInput, fragment: bool): BuiltStage =
  result.ok = true
  let kind = classify(input)
  if kind == skDefault: return
  let formats = supportedShaderFormats()
  let stageName = if fragment: "fragment" else: "vertex"
  var code: string
  var format: uint32
  var entrypoint = "main"
  case kind
  of skSpirv:
    if (formats and FMT_SPIRV) == 0:
      shaderError(input.origin & ": SPIR-V " & stageName &
        " shader, but this backend does not accept SPIR-V " &
        "(Metal needs MSL; ship the .msl or GLSL source instead)")
      result.ok = false; return
    code = input.code; format = FMT_SPIRV
    result.uniformSize = reflectSpirv(code, fragment, result.uniforms,
                                      result.samplers)
  of skDxil:
    if (formats and FMT_DXIL) == 0:
      shaderError(input.origin & ": DXIL " & stageName &
        " shader, but this backend does not accept DXIL")
      result.ok = false; return
    code = input.code; format = FMT_DXIL
    # No DXIL name reflection: reserve a block so pushes are legal.
    result.uniformSize = 256
  of skMsl:
    if (formats and FMT_MSL) == 0:
      shaderError(input.origin & ": MSL " & stageName &
        " shader, but this backend does not accept MSL " &
        "(Vulkan needs SPIR-V; ship the .spv or GLSL source instead)")
      result.ok = false; return
    code = input.code; format = FMT_MSL
    entrypoint = if code.contains(" main0("): "main0" else: "main"
    result.uniformSize = reflectMsl(code, fragment, result.uniforms,
                                    result.samplers)
  of skHlsl:
    if (formats and FMT_DXIL) == 0:
      shaderError(input.origin & ": HLSL " & stageName &
        " shader needs the D3D12 backend")
      result.ok = false; return
    code = compileWithDxc(input.code, fragment)
    if code.len == 0:
      shaderError(input.origin & ": HLSL needs an external dxc " &
        "($RAYNDL_DXC or PATH) or a precompiled .dxil file")
      result.ok = false; return
    format = FMT_DXIL
    result.uniformSize = 256
  of skGlsl:
    let st = analyzeGlsl(input.code, fragment)
    if st.error.len > 0:
      shaderError(input.origin & ": " & st.error)
      result.ok = false; return
    result.glsl = st
    result.hasGlsl = true
    result.uniforms = st.uniforms
    result.samplers = st.samplers
    if (formats and FMT_SPIRV) != 0:
      let glsl450 = generateGlsl450(st)
      code = compileWithGlslc(glsl450, fragment)
      if code.len == 0:
        shaderError(input.origin & ": GLSL " & stageName &
          " shader on Vulkan needs SPIR-V. No glslc/glslangValidator" &
          " was found ($RAYNDL_GLSLC, PATH, ~/android-sdk NDK), and" &
          " rayndl does not vendor a GLSL compiler. Precompile at" &
          " build time (glslc shader.frag -o shader.spv; see" &
          " tools/build_shaders.sh) and load the .spv instead.")
        result.ok = false; return
      format = FMT_SPIRV
      result.uniformSize = layoutUniforms(result.uniforms,
                                          mslLayout = false)
    elif (formats and FMT_MSL) != 0:
      code = generateMsl(st)
      format = FMT_MSL
      entrypoint = "main0"
      result.uniformSize = layoutUniforms(result.uniforms,
                                          mslLayout = true)
    elif (formats and FMT_DXIL) != 0:
      code = compileWithDxc(generateHlsl(st), fragment)
      if code.len == 0:
        shaderError(input.origin & ": GLSL " & stageName &
          " shader on D3D12 needs an external dxc ($RAYNDL_DXC or" &
          " PATH) to compile the transpiled HLSL, or a .dxil file")
        result.ok = false; return
      format = FMT_DXIL
      result.uniformSize = layoutUniforms(result.uniforms,
                                          mslLayout = false)
    else:
      shaderError("no supported shader format on this backend")
      result.ok = false; return
  of skDefault:
    return
  var numSamplers = 0
  if fragment:
    for s in result.samplers: numSamplers = max(numSamplers, s.slot + 1)
  let numUniformBuffers = if result.uniformSize > 0: 1 else: 0
  result.gpuShader = createGpuShader(
    code.toOpenArrayByte(0, code.len - 1), format, fragment,
    numSamplers, numUniformBuffers, entrypoint)
  if result.gpuShader == nil:
    shaderError(input.origin & ": SDL_CreateGPUShader failed for the " &
                stageName & " stage")
    result.ok = false

proc applyUniformDefaults(entry: ShaderEntry) =
  ## Declared initializers, colDiffuse = white, matrices = identity.
  for u in entry.uniforms:
    let data = if u.stage == 0: addr entry.gpu.vertUniformData
               else: addr entry.gpu.fragUniformData
    if data[].len == 0: continue
    var values = u.init
    if values.len == 0 and u.name == "colDiffuse":
      values = @[1'f32, 1, 1, 1]
    if values.len == 0 and u.glslType == "mat4":
      values = @[1'f32, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]
    if values.len == 0 and u.glslType == "mat3":
      values = @[1'f32, 0, 0, 0, 1, 0, 0, 0, 1]
    if values.len == 0: continue
    if isMatrixType(u.glslType):
      let cols = if u.glslType == "mat4": 4 else: 3
      for col in 0 ..< cols:
        for row in 0 ..< cols:
          let idx = col * cols + row
          if idx < values.len:
            let off = u.offset + col * 16 + row * 4
            if off + 4 <= data[].len:
              copyMem(addr data[][off], addr values[idx], 4)
    else:
      let count = min(values.len, u.size div 4)
      for i in 0 ..< count:
        let off = u.offset + i * 4
        if off + 4 <= data[].len:
          copyMem(addr data[][off], addr values[i], 4)

proc loadShaderInternal(vs, fs: StageInput): Shader =
  if not ready:
    shaderError("LoadShader before InitWindow")
    return Shader()
  # Analyze GLSL stages first so custom varyings can be matched.
  var vsGlsl, fsGlsl: GlslStage
  var hasVsGlsl, hasFsGlsl = false
  if classify(vs) == skGlsl:
    vsGlsl = analyzeGlsl(vs.code, false)
    hasVsGlsl = vsGlsl.error.len == 0
  if classify(fs) == skGlsl:
    fsGlsl = analyzeGlsl(fs.code, true)
    hasFsGlsl = fsGlsl.error.len == 0
  if hasFsGlsl and not hasVsGlsl and
     customVaryings(fsGlsl).len > 0:
    shaderError(fs.origin & ": custom varyings (" &
      customVaryings(fsGlsl)[0].name &
      ") need a custom vertex shader that writes them")
    return Shader()
  let builtVs = buildStage(vs, false)
  if not builtVs.ok: return Shader()
  let builtFs = buildStage(fs, true)
  if not builtFs.ok:
    releaseGpuShader(builtVs.gpuShader)
    return Shader()
  let gpu = CustomShader(
    id: nextShaderId,
    vertShader: builtVs.gpuShader,
    fragShader: builtFs.gpuShader,
    fragSamplers: (block:
      var n = 0
      for s in builtFs.samplers: n = max(n, s.slot + 1)
      n),
    vertUniformSize: builtVs.uniformSize,
    fragUniformSize: builtFs.uniformSize,
    vertUniformData: newSeq[uint8](builtVs.uniformSize),
    fragUniformData: newSeq[uint8](builtFs.uniformSize),
    valid: true)
  inc nextShaderId
  let entry = ShaderEntry(gpu: gpu,
    uniforms: builtVs.uniforms & builtFs.uniforms,
    samplers: builtVs.samplers & builtFs.samplers,
    attribs: {"vertexPosition": 0, "vertexColor": 1,
              "vertexTexCoord": 2}.toTable)
  applyUniformDefaults(entry)
  registry[gpu.id] = entry
  result = Shader(id: gpu.id, locs: newSeq[int](RL_MAX_SHADER_LOCATIONS))
  for i in 0 ..< result.locs.len: result.locs[i] = -1
  result.locs[SHADER_LOC_VERTEX_POSITION.ord] = 0
  result.locs[SHADER_LOC_VERTEX_TEXCOORD01.ord] = 2
  result.locs[SHADER_LOC_VERTEX_COLOR.ord] = 1
  proc findLoc(name: string): int =
    for i, u in entry.uniforms:
      if u.name == name: return LocBase + i
    for i, s in entry.samplers:
      if s.name == name: return LocBase + entry.uniforms.len + i
    -1
  result.locs[SHADER_LOC_MATRIX_MVP.ord] = findLoc("mvp")
  result.locs[SHADER_LOC_MATRIX_VIEW.ord] = findLoc("matView")
  result.locs[SHADER_LOC_MATRIX_PROJECTION.ord] = findLoc("matProjection")
  result.locs[SHADER_LOC_MATRIX_MODEL.ord] = findLoc("matModel")
  result.locs[SHADER_LOC_MATRIX_NORMAL.ord] = findLoc("matNormal")
  result.locs[SHADER_LOC_VECTOR_VIEW.ord] = findLoc("viewPos")
  result.locs[SHADER_LOC_COLOR_DIFFUSE.ord] = findLoc("colDiffuse")
  result.locs[SHADER_LOC_COLOR_SPECULAR.ord] = findLoc("colSpecular")
  result.locs[SHADER_LOC_COLOR_AMBIENT.ord] = findLoc("colAmbient")
  result.locs[SHADER_LOC_MAP_ALBEDO.ord] = findLoc("texture0")
  result.locs[SHADER_LOC_MAP_METALNESS.ord] = findLoc("texture1")
  result.locs[SHADER_LOC_MAP_NORMAL.ord] = findLoc("texture2")
  result.locs[SHADER_LOC_BONE_MATRICES.ord] = findLoc("boneMatrices")

# -------------------------------------------------------------- public API
proc LoadShader*(vsFileName, fsFileName: string): Shader =
  ## Load shader from files ("" = default stage) and bind default
  ## locations. Accepts .spv/.msl/.dxil binaries and GLSL/HLSL/MSL
  ## source; see the module header for formats and conventions.
  ## A missing file logs a warning and selects the default stage,
  ## as raylib does.
  proc readStage(path: string): StageInput =
    if path.len == 0:
      return StageInput(code: "", origin: "<default>")
    if not fileExists(path):
      logMsg("LoadShader: file not found: " & path &
             " (using default stage)")
      return StageInput(code: "", origin: path)
    StageInput(code: readFile(path), origin: path)
  loadShaderInternal(readStage(vsFileName), readStage(fsFileName))

proc LoadShaderFromMemory*(vsCode, fsCode: string): Shader =
  ## Load shader from code strings ("" = default stage). Binary
  ## SPIR-V/DXIL may be passed as a string holding the raw bytes.
  loadShaderInternal(StageInput(code: vsCode, origin: "<memory vs>"),
                     StageInput(code: fsCode, origin: "<memory fs>"))

proc IsShaderValid*(shader: Shader): bool =
  shader.id != 0 and shader.locs.len == RL_MAX_SHADER_LOCATIONS and
    shader.id in registry

proc unloadShaderImpl(shader: Shader) =
  if shader.id == 0 or shader.id notin registry: return
  let entry = registry[shader.id]
  registry.del(shader.id)
  if activeShader == entry.gpu:
    activeShader = nil
  shaderStack.keepItIf(it != entry.gpu)
  entry.gpu.valid = false
  releaseShaderPipelines(shader.id)
  releaseGpuShader(entry.gpu.vertShader)
  releaseGpuShader(entry.gpu.fragShader)
  entry.gpu.vertShader = nil
  entry.gpu.fragShader = nil

proc UnloadShader*(shader: Shader) =
  ## Unload shader from GPU memory.
  unloadShaderImpl(shader)

proc UnloadShader*(shader: var Shader) =
  unloadShaderImpl(shader)
  shader.id = 0
  shader.locs.setLen(0)

proc GetShaderLocation*(shader: Shader, uniformName: string): int =
  ## Location of a uniform or sampler by name, -1 if absent. The
  ## value is opaque: pass it (or shader.locs[...]) to SetShaderValue*.
  if shader.id notin registry: return -1
  let entry = registry[shader.id]
  for i, u in entry.uniforms:
    if u.name == uniformName: return LocBase + i
  for i, s in entry.samplers:
    if s.name == uniformName:
      return LocBase + entry.uniforms.len + i
  -1

proc GetShaderLocationAttrib*(shader: Shader, attribName: string): int =
  ## Vertex attribute location: vertexPosition 0, vertexColor 1,
  ## vertexTexCoord 2 (the batcher's fixed layout); -1 otherwise.
  if shader.id notin registry: return -1
  registry[shader.id].attribs.getOrDefault(attribName, -1)

proc resolveLoc(shader: Shader, locIndex: int): int =
  ## Accepts a GetShaderLocation result or a ShaderLocationIndex.
  if locIndex >= LocBase: locIndex
  elif locIndex >= 0 and locIndex < shader.locs.len:
    shader.locs[locIndex]
  else: -1

proc uniformAt(shader: Shader, locIndex: int):
    tuple[entry: ShaderEntry, uniform: UniformInfo, ok: bool] =
  if shader.id notin registry: return
  let loc = resolveLoc(shader, locIndex)
  let entry = registry[shader.id]
  let idx = loc - LocBase
  if idx < 0 or idx >= entry.uniforms.len: return
  (entry, entry.uniforms[idx], true)

proc writeUniform(entry: ShaderEntry, u: UniformInfo, value: pointer,
                  byteCount, count: int) =
  let data = if u.stage == 0: addr entry.gpu.vertUniformData
             else: addr entry.gpu.fragUniformData
  if data[].len == 0 or value == nil: return
  let stride = if u.arrayLen > 0 or count > 1: max(u.arrayStride, 16)
               else: byteCount
  for i in 0 ..< count:
    let dstOff = u.offset + i * stride
    let srcOff = i * byteCount
    let n = min(byteCount, data[].len - dstOff)
    if n > 0:
      copyMem(addr data[][dstOff],
              cast[pointer](cast[uint](value) + srcOff.uint), n)

proc uniformTypeSize(uniformType: int): int =
  case uniformType
  of SHADER_UNIFORM_FLOAT.ord, SHADER_UNIFORM_INT.ord: 4
  of SHADER_UNIFORM_VEC2.ord, SHADER_UNIFORM_IVEC2.ord: 8
  of SHADER_UNIFORM_VEC3.ord, SHADER_UNIFORM_IVEC3.ord: 12
  of SHADER_UNIFORM_VEC4.ord, SHADER_UNIFORM_IVEC4.ord: 16
  else: 0

proc SetShaderValue*(shader: Shader, locIndex: int, value: pointer,
                     uniformType: int) =
  ## Set one uniform value (value points to float/int/vec data).
  let (entry, u, ok) = uniformAt(shader, locIndex)
  if not ok: return
  let size = uniformTypeSize(uniformType)
  if size > 0: writeUniform(entry, u, value, size, 1)

proc SetShaderValue*(shader: Shader, locIndex: int, value: pointer,
                     uniformType: ShaderUniformDataType) =
  SetShaderValue(shader, locIndex, value, uniformType.ord)

proc SetShaderValueV*(shader: Shader, locIndex: int, value: pointer,
                      uniformType, count: int) =
  ## Set an array of uniform values (std140 element stride).
  let (entry, u, ok) = uniformAt(shader, locIndex)
  if not ok or count <= 0: return
  let size = uniformTypeSize(uniformType)
  if size > 0: writeUniform(entry, u, value, size, count)

proc SetShaderValueV*(shader: Shader, locIndex: int, value: pointer,
                      uniformType: ShaderUniformDataType, count: int) =
  SetShaderValueV(shader, locIndex, value, uniformType.ord, count)

# Typed convenience overloads (rayndl extra; raylib only has pointers).
proc SetShaderValue*(shader: Shader, locIndex: int, value: float32) =
  var v = value
  SetShaderValue(shader, locIndex, addr v, SHADER_UNIFORM_FLOAT.ord)
proc SetShaderValue*(shader: Shader, locIndex: int, value: int32) =
  var v = value
  SetShaderValue(shader, locIndex, addr v, SHADER_UNIFORM_INT.ord)
proc SetShaderValue*(shader: Shader, locIndex: int, value: Vector2) =
  var v = value
  SetShaderValue(shader, locIndex, addr v, SHADER_UNIFORM_VEC2.ord)
proc SetShaderValue*(shader: Shader, locIndex: int, value: Vector3) =
  var v = value
  SetShaderValue(shader, locIndex, addr v, SHADER_UNIFORM_VEC3.ord)
proc SetShaderValue*(shader: Shader, locIndex: int, value: Vector4) =
  var v = value
  SetShaderValue(shader, locIndex, addr v, SHADER_UNIFORM_VEC4.ord)

proc SetShaderValueMatrix*(shader: Shader, locIndex: int, mat: Matrix) =
  ## Set a mat4 uniform (column-major, as raylib's Matrix).
  let (entry, u, ok) = uniformAt(shader, locIndex)
  if not ok: return
  let data = if u.stage == 0: addr entry.gpu.vertUniformData
             else: addr entry.gpu.fragUniformData
  if data[].len == 0: return
  var m = mat
  # Matrix fields are stored column-major (m0,m4,m8,m12,m1,...), so
  # the object memory is already the std140 column layout.
  let n = min(64, data[].len - u.offset)
  if n > 0: copyMem(addr data[][u.offset], addr m, n)

proc SetShaderValueTexture*(shader: Shader, locIndex: int,
                            texture: Texture2D) =
  ## Bind a texture to a sampler uniform. Slot 0 (texture0) is
  ## normally the texture being drawn; setting it pins that slot.
  if shader.id notin registry: return
  let loc = resolveLoc(shader, locIndex)
  let entry = registry[shader.id]
  let idx = loc - LocBase - entry.uniforms.len
  if idx < 0 or idx >= entry.samplers.len: return
  let slot = entry.samplers[idx].slot
  entry.gpu.extraTextures.keepItIf(it.slot != slot)
  if texture.internalTex != nil:
    entry.gpu.extraTextures.add ShaderTexBinding(slot: slot,
      tex: texture.internalTex, sampler: texture.internalSampler)
    if slot >= entry.gpu.fragSamplers:
      entry.gpu.fragSamplers = slot + 1

proc BeginShaderMode*(shader: Shader) =
  ## Begin custom shader drawing. Nesting is allowed (raylib
  ## replaces; rayndl stacks, EndShaderMode restores the previous).
  shaderStack.add activeShader
  if shader.id in registry:
    activeShader = registry[shader.id].gpu
  else:
    logMsg("BeginShaderMode: invalid shader, using default")
    activeShader = nil

proc EndShaderMode*() =
  ## End custom shader drawing (back to the previous/default shader).
  if shaderStack.len > 0:
    activeShader = shaderStack[^1]
    shaderStack.setLen(shaderStack.len - 1)
  else:
    activeShader = nil
