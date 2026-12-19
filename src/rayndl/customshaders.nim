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
##   Vulkan. Uniforms, samplers, storage buffers and input locations
##   are reflected from the binary (OpName/OpMemberName +
##   Offset/Binding/Location decorations), so GetShaderLocation
##   works by name. Authoring convention (SDL_GPU): fragment
##   samplers `layout(set = 2, binding = N)` (storage buffers follow
##   the samplers in the same set), fragment uniform block
##   `layout(set = 3, binding = 0)`, vertex samplers/storage
##   `layout(set = 0, ...)`, vertex uniform block
##   `layout(set = 1, binding = 0)`, vertex inputs at location 0
##   (vec4 clip position), 1 (vec4 color), 2 (vec2 uv), 3 (vec2
##   uv2), 4 (vec4 model position), 5 (vec4 normal), 6 (vec4
##   tangent), 7 (vec4 bone ids), 8 (vec4 bone weights), 9..12
##   (instance transform columns), fragment inputs location 0
##   (vec4 color), 1 (vec2 uv), custom varyings from 2.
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
## that stage, as in raylib. A shader that fails to load returns
## id 0 with `locs` still allocated (RL_MAX_SHADER_LOCATIONS
## entries of -1), like raylib's default shader, so indexing
## shader.locs[...] never crashes; IsShaderValid reports false.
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
##   When a compiler IS found but rejects the shader, its stderr
##   is printed and logged verbatim — the "no glslc found" message
##   only appears when there really is none.
##
## Supported subset: `uniform sampler2D`/`samplerCube` in either
## stage (vertex texture fetch included; the drawn texture binds
## to texture0, or to the first sampler when there is no texture0),
## scalar/vector/matrix/bool uniforms and arrays of them (array
## sizes may be #defines or const ints), struct uniforms and
## arrays of structs (`uniform Light lights[4]`, flattened to
## per-field arrays in the uniform block; GetShaderLocation with
## "lights[0].position" works), uniform
## blocks, storage blocks (`layout(std430, binding = N) buffer`,
## bound from rlBindShaderBuffer by binding index; Vulkan only —
## Metal/D3D12 log a clear error), varyings fragTexCoord/fragColor
## plus custom varyings matched by name across stages (a fragment
## varying the vertex stage does not write reads as zero; an
## unused one with no custom vertex shader is dropped), the
## raylib attributes vertexPosition (model-space position),
## vertexTexCoord, vertexTexCoord2, vertexNormal, vertexTangent
## (vec3 or vec4), vertexColor, vertexBoneIds, vertexBoneWeights
## and instanceTransform (mat4), multiple fragment outputs (MRT:
## generated GLSL declares every output at its location; the
## backend currently renders to one color target, so outputs
## beyond location 0 are discarded by the GPU), `out vec4
## finalColor`/`out vec4 fragColor`/gl_FragColor, gl_Position,
## gl_FragCoord, gl_FragDepth, gl_InstanceID/gl_VertexID,
## helper functions, const globals, object- and function-like
## #define, texture()/texture2D() (with bias/lod argument),
## textureSize/texelFetch/textureLod, and the common math builtins
## (mix, fract, mod, atan, dFdx/dFdy, ...). Uniform names that
## collide with function parameters/locals (julia_set's `uniform
## vec2 c` vs `Hsv2rgb(vec3 c)`) are handled scope-sensitively,
## not with #define. Not supported: sampler arrays, image
## uniforms, sampler2DShadow/sampler3D, structs containing
## samplers as uniforms, whole-struct uniform reads
## (`Light l = lights[i];`); on Metal, helper functions also
## cannot reference uniforms/samplers (they are main() parameters
## there). Unsupported constructs log a clear error and the
## shader fails to load instead of silently misrendering.
##
## Positions and auto uniforms: the batch carries clip position
## plus model-space position/normal/etc. per vertex. Like raylib,
## DrawMesh/DrawModel/DrawMeshInstanced feed mvp, matModel,
## matNormal, matView, matProjection and colDiffuse (and bind the
## material maps to the shader's samplers) on every draw; generic
## draws (DrawCube, DrawTexture, ...) feed mvp = viewProj in 3D
## mode / identity in 2D, matModel/matNormal = identity, unless
## the user set those uniforms explicitly with SetShaderValue*.
## matProjection is the Vulkan-clip projection (z in [0, w]),
## matching the CPU transform.
##
## Uniform values are snapshotted per draw command: calling
## SetShaderValue between two draws in one frame affects only the
## second. Sampler slot 0 is the texture being drawn; pinning it
## with SetShaderValueTexture overrides the drawn texture.
##
## Static-mesh variants: DrawMesh/DrawModel/DrawMeshInstanced of
## an UploadMesh mesh under a custom shader draws indexed from
## the persistent GPU buffers (basic 32-byte layout, or the
## 48-byte full layout when the shader inputs tangent/uv2/bone
## data) instead of expanding 192-byte vertices on the CPU every
## frame. For a GLSL vertex shader rayndl generates variants of
## it lazily on the first such draw (one extra glslc/dxc run per
## variant on desktop, none on Metal): same
## uniforms/samplers/varyings and body, but the gl_Position
## preset is mvp * vec4(vertexPosition, 1) instead of the CPU
## clip position, instanceTransform reads as matModel on single
## draws (the DrawMesh transform, as on the CPU path),
## vertexBoneIds are unscaled back from their packed unorm8
## form, and vertexNormal/vertexTangent arrive normalized in
## snorm8 steps (the CPU path passes them raw). The instanced
## variant inputs the instance matrix columns at locations
## 9..12 from a per-frame instance buffer (64 bytes per
## instance, one indexed instanced draw call): instanceTransform
## is the per-instance matrix and the gl_Position preset is
## mvp * instanceTransform * vec4(vertexPosition, 1), so shaders
## that never read instanceTransform still place every instance,
## exactly like the CPU path. A shader declaring boneMatrices
## skins on the GPU from the full layout in both variants (the
## bone matrices are auto-fed per draw; a mesh with more bones
## than the declared array keeps CPU skinning). If the shader
## declares no mvp (or uses instanceTransform without matModel),
## an internal rayndlStaticMvp/rayndlStaticModel mat4 uniform is
## appended to the vertex uniform block and fed like
## mvp/matModel on mesh draws. A precompiled SPIR-V/MSL vertex
## shader whose reflected inputs stay within locations 1..8 (no
## clip position at 0, no instance columns at 9..12) is itself
## static-capable for single draws and needs no variant;
## attachStaticVertexShaderVariant registers dedicated
## static/instanced/skinned variants for shaders whose main
## vertex stage is not (lighting shaders do this, including internal
## skinning through a boneMatrices array appended to the uniform
## block). Everything else — DXIL/HLSL binaries, exotic
## attributes, a variant that fails to compile — keeps the CPU
## batch path, as do wires/points, VR and dynamic meshes. Note
## gl_VertexID in the static variants is the mesh index (indexed
## draw), not the expanded-vertex counter of the CPU path, and
## gl_InstanceID is the real instance index on the instanced
## variant (the CPU path always reported 0).

import std/[algorithm, os, sequtils, strutils, tables]
# External shader compilers run as child processes on desktop. On
# Android there is no glslc/dxc to run (and osproc's posix_spawn is
# unavailable in bionic before API 28), so compilation reports
# "compiler not found" and callers fall back to embedded shaders.
when defined(android):
  proc runCompiler(cmd: string): tuple[output: string, exitCode: int] =
    ("", 1)
else:
  import std/osproc
  proc runCompiler(cmd: string): tuple[output: string, exitCode: int] =
    execCmdEx(cmd, options = {poStdErrToStdOut})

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
    name: string       ## public name ("lights[0].position")
    blockName: string  ## name inside the uniform block
                       ## ("lights_position"); = name for plain
                       ## uniforms and reflected SPIR-V/MSL fields
    glslType: string   ## float/vec4/mat4/int/... ("" if reflected)
    arrayLen: int      ## elements this entry spans (0/1 = scalar,
                       ## >1 = array; struct-field elements are 1)
    blockArrayLen: int ## declared array size of blockName (0=scalar)
    stage: int         ## 0 = vertex, 1 = fragment
    offset: int        ## byte offset in the stage uniform block
    size: int          ## bytes of one element
    arrayStride: int
    init: seq[float32] ## declared initializer values, if any
  SamplerInfo = object
    name: string
    slot: int
    stage: int
    cube: bool
  StorageInfo = object
    blockName: string
    instance: string
    decl: string       ## field declarations, verbatim
    glBinding: int
    readonly: bool
    stage: int
  StructField = object
    name, glslType: string
    arrayLen: int
  StructInfo = object
    name: string
    fields: seq[StructField]
    hasSampler: bool
  StructUniform = object
    ## A struct uniform (or uniform block with instance name),
    ## flattened into per-field arrays; body accesses of the form
    ## prefix[i].field are rewritten to blockPrefix_field[i].
    prefix: string      ## "lights"
    blockPrefix: string ## "lights"
    count: int
    isArray: bool
    fields: seq[StructField]
  VaryingInfo = object
    name, glslType: string
    arrayLen: int
    flat: bool
  OutInfo = object
    name, glslType: string
    location: int
  GlslStage = object
    fragment: bool
    uniforms: seq[UniformInfo]
    samplers: seq[SamplerInfo]
    storage: seq[StorageInfo]
    varyings: seq[VaryingInfo]   ## fragment inputs / vertex outputs
    ioVaryings: seq[VaryingInfo] ## custom varyings matched across
                                 ## stages (set by loadShaderInternal;
                                 ## empty = derive from own customs)
    droppedVaryings: seq[string] ## fragment customs with no vertex
                                 ## writer and no use: read as zero
    attribs: seq[VaryingInfo]    ## vertex inputs
    outs: seq[OutInfo]           ## fragment outputs
    structs: seq[StructInfo]
    structUniforms: seq[StructUniform]
    globals: seq[string]         ## const globals, helper functions
    body: string                 ## main() body
    defines: seq[(string, string)]
    funcDefines: seq[(string, seq[string], string)]
    constInts: Table[string, int]
    error: string
  ShaderEntry = ref object
    gpu: CustomShader
    uniforms: seq[UniformInfo]
    samplers: seq[SamplerInfo]
    attribs: Table[string, int]
    vsStage: GlslStage   ## analyzed GLSL vertex stage, retained
    hasVsStage: bool     ## for the lazy static-mesh variant
    vsOrigin: string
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
  LocBase = 1000 ## GetShaderLocation returns LocBase + index*256
                 ## + element (array element offset, usually 0)
  SamplerLocOffset = 1_000_000 ## sampler locations live far above
                 ## uniform locations: a shader may declare hundreds
                 ## of flattened uniforms (a lighting model shader can
                 ## have ~170), which the old +10000 offset aliased

proc shaderError(msg: string) = logMsg("shader: " & msg)

proc failedShader(): Shader =
  ## raylib returns its default shader on failure, with locs
  ## allocated; rayndl returns id 0 but the same locs shape, so
  ## shader.locs[X] = ... after a failed load cannot crash.
  result = Shader(id: 0, locs: newSeq[int](RL_MAX_SHADER_LOCATIONS))
  for i in 0 ..< result.locs.len: result.locs[i] = -1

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
proc isSamplerType(t: string): bool =
  t in ["sampler2D", "samplerCube", "sampler3D", "sampler2DShadow",
        "sampler1D", "sampler2DArray", "isampler2D", "usampler2D"]
proc isIntegerType(t: string): bool =
  t.startsWith("i") or t.startsWith("u") or t in ["int", "uint"]

proc typeColumns(t: string): int =
  ## Varying locations a type occupies (mat3 = 3, mat4 = 4).
  case t
  of "mat2": 2
  of "mat3": 3
  of "mat4": 4
  else: 1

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

proc blockType(t: string, lang: int): string =
  ## Type spelling inside the uniform block. lang: 0 GLSL450,
  ## 1 MSL, 2 HLSL. bool/bvec become int/ivec outside GLSL (their
  ## MSL/HLSL block layout is not 4 bytes per component); accesses
  ## are rewritten with a != 0 comparison where needed.
  case lang
  of 0: t
  of 1:
    case t
    of "bool": "int"
    of "bvec2": "int2"
    of "bvec3": "int3"
    of "bvec4": "int4"
    else: mslType(t)
  else:
    case t
    of "bool": "int"
    of "bvec2": "int2"
    of "bvec3": "int3"
    of "bvec4": "int4"
    else: hlslType(t)

proc layoutUniforms(uniforms: var seq[UniformInfo],
                    mslLayout: bool): int =
  ## Assigns offsets. std140 for SPIR-V/HLSL cbuffer; MSL struct
  ## layout differs for vec3 (16 bytes, 16-aligned) and arrays.
  ## Entries are laid out in order; flattened struct fields were
  ## emitted field-major with arrayLen=1 each, which reproduces
  ## the std140 per-field array stride (16 bytes per element).
  ## Returns the block size in bytes (rounded up to 16).
  var offset = 0
  for u in uniforms.mitems:
    let comps = typeComponents(u.glslType)
    var align, size: int
    if isMatrixType(u.glslType):
      let cols = typeColumns(u.glslType)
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
    if u.arrayLen > 1 or u.blockArrayLen > 1:
      align = 16
      if not isMatrixType(u.glslType): u.arrayStride = 16
    offset = (offset + align - 1) div align * align
    u.offset = offset
    u.size = size
    offset += (if u.arrayLen > 1: u.arrayStride * u.arrayLen
               elif u.blockArrayLen > 1: u.arrayStride
               else: size)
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
  if word.len == 0: return src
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

proc containsCall(src, word: string): bool =
  ## word used as a function call: `word(` (whitespace allowed).
  var i = 0
  while i < src.len:
    let j = src.find(word, i)
    if j < 0: return false
    if (j == 0 or not isIdentChar(src[j - 1])) and
       (j + word.len >= src.len or not isIdentChar(src[j + word.len])):
      var k = j + word.len
      while k < src.len and src[k] in Whitespace: inc k
      if k < src.len and src[k] == '(': return true
    i = j + 1
  false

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
  ## and function/struct/block definitions ending in '}' (+ ';').
  var i = 0
  while i < src.len:
    while i < src.len and src[i] in Whitespace: inc i
    if i >= src.len: break
    if src[i] == '#':
      var j = i
      while j < src.len and src[j] != '\n':
        # line continuation in a #define
        if src[j] == '\\' and j + 1 < src.len and src[j + 1] == '\n':
          j += 2
        else:
          inc j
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
          # instance name after a block: `} instance;`
          var k = j
          while k < src.len and src[k] in Whitespace: inc k
          if k < src.len and (src[k].isAlphaAscii or src[k] == '_'):
            var e = k
            while e < src.len and isIdentChar(src[e]): inc e
            var s2 = e
            while s2 < src.len and src[s2] in Whitespace: inc s2
            if s2 < src.len and src[s2] == ';':
              j = s2 + 1
          break
      of ';':
        if depth == 0:
          inc j
          break
      else: discard
      inc j
    result.add src[i ..< j].strip()
    i = j

proc splitTopCommas(src: string): seq[string] =
  var depth = 0
  var start = 0
  for i, c in src:
    case c
    of '(', '[', '{': inc depth
    of ')', ']', '}': dec depth
    of ',':
      if depth == 0:
        result.add src[start ..< i].strip()
        start = i + 1
    else: discard
  result.add src[start .. ^1].strip()

proc evalConstExpr(expr: string, constInts: Table[string, int],
                   defines: seq[(string, string)]): int =
  ## Evaluates an array-size expression: integer literals, const
  ## ints, #defines, + - * / and parentheses. -1 when unknown.
  var s = expr.strip()
  for _ in 0 ..< 4:
    var changed = false
    for (name, value) in defines:
      if containsWord(s, name):
        s = replaceWord(s, name, "(" & value & ")")
        changed = true
    for name, value in constInts:
      if containsWord(s, name):
        s = replaceWord(s, name, $value)
        changed = true
    if not changed: break
  var pos = 0
  proc parseExpr(): int =
    proc parseFactor(): int =
      while pos < s.len and s[pos] in Whitespace: inc pos
      if pos < s.len and s[pos] == '(':
        inc pos
        result = parseExpr()
        while pos < s.len and s[pos] in Whitespace: inc pos
        if pos < s.len and s[pos] == ')': inc pos
      elif pos < s.len and s[pos] == '-':
        inc pos
        result = -parseFactor()
      elif pos < s.len and s[pos].isDigit:
        var j = pos
        while j < s.len and s[j].isDigit: inc j
        try: result = parseInt(s[pos ..< j])
        except ValueError: result = -1
        pos = j
        if pos < s.len and s[pos] in {'u', 'U'}: inc pos
      else:
        result = -1
        pos = s.len
    proc parseTerm(): int =
      result = parseFactor()
      while true:
        while pos < s.len and s[pos] in Whitespace: inc pos
        if pos < s.len and s[pos] in {'*', '/'}:
          let op = s[pos]; inc pos
          let rhs = parseFactor()
          if result < 0 or rhs < 0: result = -1
          elif op == '*': result *= rhs
          elif rhs != 0: result = result div rhs
          else: result = -1
        else: break
    result = parseTerm()
    while true:
      while pos < s.len and s[pos] in Whitespace: inc pos
      if pos < s.len and s[pos] in {'+', '-'}:
        let op = s[pos]; inc pos
        let rhs = parseTerm()
        if result < 0 or rhs < 0: result = -1
        elif op == '+': result += rhs
        else: result -= rhs
      else: break
  result = parseExpr()
  while pos < s.len and s[pos] in Whitespace: inc pos
  if pos < s.len: result = -1

type Decl = object
  qual: seq[string]
  typ, name: string
  arrayLen: int       ## resolved; -1 = unsized/unknown
  init: string
  location: int       ## layout(location = N), -1 if absent
  binding: int        ## layout(binding = N), -1 if absent

proc parseLayoutValue(layout, key: string): int =
  let j = layout.find(key)
  if j < 0: return -1
  var k = j + key.len
  while k < layout.len and layout[k] in Whitespace + {'='}: inc k
  var e = k
  while e < layout.len and layout[e].isDigit: inc e
  if e == k: return -1
  try: parseInt(layout[k ..< e])
  except ValueError: -1

proc parseDecl(chunk: string, constInts: Table[string, int],
               defines: seq[(string, string)]): Decl =
  ## Parses "[layout(...)] qualifier type name[[expr]] [= init];"
  result.location = -1
  result.binding = -1
  result.arrayLen = 0
  var s = chunk.strip()
  if s.endsWith(';'): s.setLen(s.len - 1)
  s = s.strip()
  if s.startsWith("layout"):
    let open = s.find('(')
    if open >= 0:
      var depth = 0
      var close = -1
      for i in open ..< s.len:
        if s[i] == '(': inc depth
        elif s[i] == ')':
          dec depth
          if depth == 0: close = i; break
      if close > open:
        let layout = s[open + 1 ..< close]
        result.location = parseLayoutValue(layout, "location")
        result.binding = parseLayoutValue(layout, "binding")
        s = s[close + 1 .. ^1].strip()
  # initializer: first top-level '=' that is not '=='
  var depth = 0
  var eq = -1
  for i, c in s:
    case c
    of '(', '[', '{': inc depth
    of ')', ']', '}': dec depth
    of '=':
      if depth == 0 and (i + 1 >= s.len or s[i + 1] != '=') and
         (i == 0 or s[i - 1] notin {'=', '!', '<', '>'}):
        eq = i; break
    else: discard
  if eq >= 0:
    result.init = s[eq + 1 .. ^1].strip()
    s = s[0 ..< eq].strip()
  # array suffix may be attached to the name or stand alone
  let bracket = s.find('[')
  if bracket >= 0:
    let closeB = s.find(']', bracket)
    if closeB > bracket:
      let expr = s[bracket + 1 ..< closeB].strip()
      result.arrayLen = if expr.len == 0: -1
                        else: evalConstExpr(expr, constInts, defines)
      s = (s[0 ..< bracket] & " " & s[closeB + 1 .. ^1]).strip()
  let parts = s.splitWhitespace()
  if parts.len < 2: return
  result.name = parts[^1]
  result.typ = parts[^2]
  for q in parts[0 ..< parts.len - 2]:
    if q notin ["highp", "mediump", "lowp"]:
      result.qual.add q

proc parseStructFields(inner: string, constInts: Table[string, int],
                       defines: seq[(string, string)]): seq[StructField] =
  for part in inner.split(';'):
    let p = part.strip()
    if p.len == 0: continue
    for seg in splitTopCommas(p):
      let d = if seg == p or not seg.contains(' '):
                # continuation declarator: reuse the type of the
                # first segment, handled by caller shape below
                parseDecl(seg, constInts, defines)
              else:
                parseDecl(seg, constInts, defines)
      if d.name.len > 0 and d.typ.len > 0:
        result.add StructField(name: d.name, glslType: d.typ,
                               arrayLen: max(d.arrayLen, 0))
      elif d.name.len > 0 and result.len > 0:
        # `float a, b;` second declarator has no type token pair
        result.add StructField(name: d.name,
                               glslType: result[^1].glslType,
                               arrayLen: max(d.arrayLen, 0))

proc findStruct(st: GlslStage, name: string): int =
  for i, s in st.structs:
    if s.name == name: return i
  -1

proc addStructUniform(st: var GlslStage, prefix, blockPrefix: string,
                      structIdx, count: int, isArray: bool,
                      stage: int) =
  ## Flattens a struct uniform into per-field array entries.
  let fields = st.structs[structIdx].fields
  st.structUniforms.add StructUniform(prefix: prefix,
    blockPrefix: blockPrefix, count: count, isArray: isArray,
    fields: fields)
  for f in fields:
    let fieldCount = max(f.arrayLen, 1)
    let total = count * fieldCount
    let blockName = blockPrefix & "_" & f.name
    let nested = findStruct(st, f.glslType)
    if nested >= 0:
      # Nested struct field: recurse with a dotted prefix. The
      # access rewrite matches the longest prefix first.
      if total == 1:
        addStructUniform(st, prefix & "." & f.name, blockName,
                         nested, 1, false, stage)
      else:
        for i in 0 ..< total:
          let idxName = if isArray and fieldCount == 1:
                          prefix & "[" & $i & "]." & f.name
                        elif fieldCount > 1 and not isArray:
                          prefix & "." & f.name & "[" & $i & "]"
                        else:
                          prefix & "[" & $(i div fieldCount) & "]." &
                            f.name & "[" & $(i mod fieldCount) & "]"
          addStructUniform(st, idxName, blockName & "_" & $i,
                           nested, 1, false, stage)
      continue
    if isSamplerType(f.glslType):
      st.error = "struct uniform " & prefix & " contains a sampler (" &
                 f.name & "), which is not supported"
      return
    if not isUniformType(f.glslType):
      st.error = "unsupported field type '" & f.glslType & "' in " &
                 "struct uniform " & prefix
      return
    for i in 0 ..< total:
      let elemName = if isArray and fieldCount == 1:
                       prefix & "[" & $i & "]." & f.name
                     elif fieldCount > 1 and not isArray:
                       prefix & "." & f.name & "[" & $i & "]"
                     elif isArray and fieldCount > 1:
                       prefix & "[" & $(i div fieldCount) & "]." &
                         f.name & "[" & $(i mod fieldCount) & "]"
                     else:
                       prefix & "." & f.name
      st.uniforms.add UniformInfo(name: elemName, blockName: blockName,
        glslType: f.glslType,
        arrayLen: if total > 1: 1 else: 0,
        blockArrayLen: if total > 1: total else: 0,
        stage: stage)

proc analyzeGlsl(code: string, fragment: bool): GlslStage =
  result.fragment = fragment
  let src = stripComments(code)
  let chunks = splitTopLevel(src)
  # Pass 1: #defines, const ints, struct definitions (they may be
  # used by declarations that follow; collecting first also covers
  # forward references in array sizes).
  for chunk in chunks:
    if chunk.len == 0: continue
    if chunk.startsWith('#'):
      let rest = chunk[1 .. ^1].strip()
      if rest.startsWith("define") and
         (rest.len == 6 or rest[6] in Whitespace):
        var defn = rest[6 .. ^1].strip()
        # name, possibly with (params) attached
        var i = 0
        while i < defn.len and isIdentChar(defn[i]): inc i
        let name = defn[0 ..< i]
        if name.len == 0: continue
        if i < defn.len and defn[i] == '(':
          let close = defn.find(')', i)
          if close < 0: continue
          let params = defn[i + 1 ..< close].split(',')
            .mapIt(it.strip()).filterIt(it.len > 0)
          var value = defn[close + 1 .. ^1].strip()
          value = value.replace("\\\n", " ")
          result.funcDefines.add (name, params, value)
        else:
          var value = defn[i .. ^1].strip()
          value = value.replace("\\\n", " ")
          if value.len > 0:
            result.defines.add (name, value)
      continue
    if chunk.contains('{'):
      let brace = chunk.find('{')
      let head = chunk[0 ..< brace].strip()
      if head.startsWith("struct"):
        let nameParts = head.splitWhitespace()
        if nameParts.len >= 2:
          let closeBrace = chunk.rfind('}')
          let fields = parseStructFields(
            chunk[brace + 1 ..< closeBrace], result.constInts,
            result.defines)
          var hasSampler = false
          for f in fields:
            if isSamplerType(f.glslType): hasSampler = true
          result.structs.add StructInfo(name: nameParts[1],
            fields: fields, hasSampler: hasSampler)
      continue
    if chunk.startsWith("const "):
      let d = parseDecl(chunk, result.constInts, result.defines)
      if d.typ in ["int", "uint"] and d.name.len > 0 and
         d.init.len > 0:
        let v = evalConstExpr(d.init, result.constInts, result.defines)
        if v >= 0: result.constInts[d.name] = v
  # Pass 2: everything else, in order.
  var mainFound = false
  let stage = if fragment: 1 else: 0
  for chunk in chunks:
    if chunk.len == 0 or chunk.startsWith('#'): continue
    if chunk.startsWith("precision"): continue
    if chunk.contains('{'):
      let brace = chunk.find('{')
      let head = chunk[0 ..< brace].strip()
      let closeBrace = chunk.rfind('}')
      let inner = chunk[brace + 1 ..< closeBrace]
      let tail = chunk[closeBrace + 1 .. ^1].strip()
        .replace(";", "").strip()
      if head.startsWith("struct"):
        # Keep the declaration for local struct use, unless it
        # contains a sampler (invalid as a plain struct in
        # GLSL 450; fog.fs's unused MaterialProperty).
        let nameParts = head.splitWhitespace()
        let idx = if nameParts.len >= 2:
                    findStruct(result, nameParts[1]) else: -1
        if idx >= 0 and not result.structs[idx].hasSampler:
          result.globals.add chunk
        elif tail.len > 0:
          result.error = "struct with sampler field used as " &
                         "variable: " & tail
          return
        continue
      let headDecl = parseDecl(head & " dummy;", result.constInts,
                               result.defines)
      let isBuffer = "buffer" in headDecl.qual or
                     headDecl.typ == "buffer"
      let isUniformBlock = not isBuffer and
        ("uniform" in headDecl.qual or headDecl.typ == "uniform")
      if isBuffer or isUniformBlock:
        # Block name is the last token of the head.
        let headParts = head.splitWhitespace()
        var blockName = headParts[^1]
        if blockName.startsWith("layout"):
          blockName = "RayndlBlock"
        if isBuffer:
          result.storage.add StorageInfo(blockName: blockName,
            instance: tail, decl: inner,
            glBinding: headDecl.binding,
            readonly: "readonly" in headDecl.qual, stage: stage)
        else:
          # Uniform block: flatten fields like a struct uniform.
          let fields = parseStructFields(inner, result.constInts,
                                         result.defines)
          if tail.len > 0:
            result.structUniforms.add StructUniform(prefix: tail,
              blockPrefix: tail, count: 1, isArray: false,
              fields: fields)
            for f in fields:
              let total = max(f.arrayLen, 1)
              for i in 0 ..< total:
                result.uniforms.add UniformInfo(
                  name: tail & "." & f.name &
                    (if total > 1: "[" & $i & "]" else: ""),
                  blockName: tail & "_" & f.name,
                  glslType: f.glslType,
                  arrayLen: if total > 1: 1 else: 0,
                  blockArrayLen: if total > 1: total else: 0,
                  stage: stage)
          else:
            for f in fields:
              result.uniforms.add UniformInfo(name: f.name,
                blockName: f.name, glslType: f.glslType,
                arrayLen: f.arrayLen,
                blockArrayLen: f.arrayLen, stage: stage)
        continue
      let paren = head.find('(')
      if paren < 0:
        result.error = "unsupported top-level block: " & head
        return
      let nameParts = head[0 ..< paren].strip().splitWhitespace()
      let fname = if nameParts.len > 0: nameParts[^1] else: ""
      if fname == "main":
        result.body = inner
        mainFound = true
      else:
        result.globals.add chunk
      continue
    # Plain declaration, possibly several declarators.
    var decls: seq[Decl]
    let segments = splitTopCommas(chunk)
    if segments.len == 1:
      decls.add parseDecl(chunk, result.constInts, result.defines)
    else:
      let first = parseDecl(segments[0] & ";", result.constInts,
                            result.defines)
      decls.add first
      for seg in segments[1 .. ^1]:
        var d = parseDecl(first.qual.join(" ") & " " & first.typ &
                          " " & seg & ";", result.constInts,
                          result.defines)
        d.location = first.location
        d.binding = first.binding
        decls.add d
    for decl in decls:
      if decl.name.len == 0 or decl.typ.len == 0: continue
      let qual = decl.qual
      if "uniform" in qual:
        if isSamplerType(decl.typ):
          if decl.typ notin ["sampler2D", "samplerCube"]:
            result.error = decl.typ & " uniforms are not supported (" &
                           decl.name & ")"
            return
          if decl.arrayLen != 0:
            result.error = "sampler arrays are not supported (" &
                           decl.name & ")"
            return
          result.samplers.add SamplerInfo(name: decl.name, stage: stage,
            cube: decl.typ == "samplerCube")
        elif isUniformType(decl.typ):
          if decl.arrayLen < 0:
            result.error = "unsized uniform array " & decl.name
            return
          result.uniforms.add UniformInfo(name: decl.name,
            blockName: decl.name, glslType: decl.typ,
            arrayLen: decl.arrayLen, blockArrayLen: decl.arrayLen,
            stage: stage, init: parseInitValues(decl.init))
        elif findStruct(result, decl.typ) >= 0:
          let idx = findStruct(result, decl.typ)
          if result.structs[idx].hasSampler:
            result.error = "struct uniform " & decl.name &
              " contains a sampler, which is not supported"
            return
          if decl.arrayLen < 0:
            result.error = "unsized struct uniform array " & decl.name
            return
          addStructUniform(result, decl.name, decl.name, idx,
                           max(decl.arrayLen, 1), decl.arrayLen > 0,
                           stage)
          if result.error.len > 0: return
        else:
          result.error = "unsupported uniform type '" & decl.typ &
                         "' for " & decl.name
          return
      elif "in" in qual or "varying" in qual or "attribute" in qual:
        let v = VaryingInfo(name: decl.name, glslType: decl.typ,
          arrayLen: max(decl.arrayLen, 0), flat: "flat" in qual)
        if fragment: result.varyings.add v
        else: result.attribs.add v
      elif "out" in qual:
        if fragment:
          result.outs.add OutInfo(name: decl.name,
            glslType: decl.typ, location: decl.location)
        else:
          result.varyings.add VaryingInfo(name: decl.name,
            glslType: decl.typ, arrayLen: max(decl.arrayLen, 0),
            flat: "flat" in qual)
      elif "const" in qual:
        result.globals.add chunk
      elif decl.typ.len > 0 and
           (isUniformType(decl.typ) or
            findStruct(result, decl.typ) >= 0):
        result.globals.add chunk
      else:
        result.error = "unsupported declaration: " & chunk
        return
  if not mainFound:
    result.error = "no main() function found"
    return
  # Fragment output locations: explicit ones win, the rest fill
  # the lowest free locations in declaration order.
  var usedLocs: seq[int]
  for o in result.outs:
    if o.location >= 0: usedLocs.add o.location
  var nextLoc = 0
  for o in result.outs.mitems:
    if o.location < 0:
      while nextLoc in usedLocs: inc nextLoc
      o.location = nextLoc
      usedLocs.add nextLoc
  # Sampler slots per stage: texture0 (the drawn texture) first
  # when present, otherwise the first declared sampler is the
  # primary one (tiling.fs's diffuseMap, pbr.fs's albedoMap);
  # the rest follow in declaration order.
  for stg in [0, 1]:
    var primary = -1
    var firstIdx = -1
    for i, s in result.samplers:
      if s.stage != stg: continue
      if firstIdx < 0: firstIdx = i
      if s.name == "texture0": primary = i
    if primary < 0: primary = firstIdx
    if primary < 0: continue
    result.samplers[primary].slot = 0
    var slot = 0
    for i, s in result.samplers.mpairs:
      if s.stage != stg or i == primary: continue
      inc slot
      s.slot = slot
  # Unsupported constructs: fail loudly instead of misrendering.
  # A declared uniform/varying/function with the same name (the
  # classic `uniform vec2 textureSize`) is not the builtin.
  var declared: seq[string]
  for u in result.uniforms: declared.add u.name
  for s in result.samplers: declared.add s.name
  for v in result.varyings: declared.add v.name
  for a in result.attribs: declared.add a.name
  for o in result.outs: declared.add o.name
  for su in result.structUniforms: declared.add su.prefix
  let allCode = result.body & "\n" & result.globals.join("\n")
  for bad in ["imageLoad", "imageStore", "textureGather",
              "gl_PrimitiveID"]:
    if bad == "gl_PrimitiveID":
      if not fragment and containsWord(allCode, bad):
        result.error = bad & " is only available in fragment shaders"
        return
      continue
    if bad notin declared and containsCall(allCode, bad):
      result.error = bad & " is not supported by the rayndl GLSL subset"
      return

proc customVaryings(st: GlslStage): seq[VaryingInfo] =
  for v in st.varyings:
    if v.name notin ["fragColor", "fragTexCoord"]:
      result.add v

proc ioVaryingsOf(st: GlslStage): seq[VaryingInfo] =
  if st.ioVaryings.len > 0: st.ioVaryings
  else: customVaryings(st)

proc varyingLocations(varyings: seq[VaryingInfo]): seq[int] =
  var loc = 2
  for v in varyings:
    result.add loc
    loc += typeColumns(v.glslType) * max(v.arrayLen, 1)

# ------------------------------------------------------------ transforms
type TargetLang = enum tlGlsl450, tlMsl, tlHlsl

proc langIndex(lang: TargetLang): int =
  case lang
  of tlGlsl450: 0
  of tlMsl: 1
  of tlHlsl: 2

proc uniformPrefix(lang: TargetLang): string =
  if lang == tlHlsl: "" else: "rayndlU."

proc declaredNamesIn(src: string, st: GlslStage): seq[string] =
  ## Names declared inside a chunk (function parameters and local
  ## variables): a uniform with the same name is shadowed there
  ## and must not be rewritten (julia_set.fs: `uniform vec2 c`
  ## vs the parameter of Hsv2rgb(vec3 c)).
  var types = @["float", "int", "uint", "bool", "vec2", "vec3",
    "vec4", "ivec2", "ivec3", "ivec4", "uvec2", "uvec3", "uvec4",
    "bvec2", "bvec3", "bvec4", "mat2", "mat3", "mat4"]
  for s in st.structs: types.add s.name
  var i = 0
  while i < src.len:
    if src[i].isAlphaAscii or src[i] == '_':
      var j = i
      while j < src.len and isIdentChar(src[j]): inc j
      let word = src[i ..< j]
      if word in types:
        var k = j
        while k < src.len and src[k] in Whitespace: inc k
        if k < src.len and (src[k].isAlphaAscii or src[k] == '_'):
          var e = k
          while e < src.len and isIdentChar(src[e]): inc e
          var after = e
          while after < src.len and src[after] in Whitespace: inc after
          # `type name(` is a function declaration, not a variable;
          # `type name` in a parameter list or local declaration is.
          if after >= src.len or src[after] != '(':
            result.add src[k ..< e]
          i = e
          continue
      i = j
    else:
      inc i

proc expandFuncDefines(src: string, st: GlslStage): string =
  result = src
  for _ in 0 ..< 3:
    var changed = false
    for (name, params, value) in st.funcDefines:
      var outStr = ""
      var i = 0
      while i < result.len:
        let j = result.find(name & "(", i)
        if j < 0:
          outStr.add result[i .. ^1]
          break
        if j > 0 and (isIdentChar(result[j - 1]) or
                      result[j - 1] == '.'):
          outStr.add result[i ..< j + name.len]
          i = j + name.len
          continue
        var depth = 0
        var k = j + name.len
        while k < result.len:
          case result[k]
          of '(': inc depth
          of ')':
            dec depth
            if depth == 0: break
          else: discard
          inc k
        if k >= result.len:
          outStr.add result[i .. ^1]
          i = result.len
          break
        let argStr = result[j + name.len + 1 ..< k]
        let args = if argStr.strip().len == 0: @[]
                   else: splitTopCommas(argStr)
        var expansion = value
        for pi, param in params:
          if pi < args.len:
            expansion = replaceWord(expansion, param,
                                    "(" & args[pi] & ")")
        outStr.add result[i ..< j]
        outStr.add "(" & expansion & ")"
        i = k + 1
        changed = true
      result = outStr
    if not changed: break

proc rewriteStructAccess(src: string, st: GlslStage,
                         lang: TargetLang): string =
  ## lights[i].position -> rayndlU.lights_position[i] (and the
  ## non-array / field-array variants). Longest prefix first so
  ## nested struct uniforms win over their parent.
  result = src
  var entries = st.structUniforms
  entries.sort(proc(a, b: StructUniform): int =
    cmp(b.prefix.len, a.prefix.len))
  let prefix = uniformPrefix(lang)
  for su in entries:
    var outStr = ""
    var i = 0
    while i < result.len:
      let j = result.find(su.prefix, i)
      if j < 0:
        outStr.add result[i .. ^1]
        break
      let beforeOk = j == 0 or
        (not isIdentChar(result[j - 1]) and result[j - 1] != '.')
      var k = j + su.prefix.len
      let afterOk = k >= result.len or not isIdentChar(result[k])
      if not beforeOk or not afterOk:
        outStr.add result[i ..< j + su.prefix.len]
        i = j + su.prefix.len
        continue
      # optional [index]
      var indexExpr = ""
      var p = k
      while p < result.len and result[p] in Whitespace: inc p
      if su.isArray and p < result.len and result[p] == '[':
        var depth = 0
        var e = p
        while e < result.len:
          case result[e]
          of '[': inc depth
          of ']':
            dec depth
            if depth == 0: break
          else: discard
          inc e
        if e >= result.len:
          outStr.add result[i .. ^1]
          i = result.len
          break
        indexExpr = result[p + 1 ..< e].strip()
        p = e + 1
        while p < result.len and result[p] in Whitespace: inc p
      if p >= result.len or result[p] != '.':
        # Whole-struct use: leave it (unsupported, will not
        # compile; analyze cannot easily tell it apart here).
        outStr.add result[i ..< k]
        i = k
        continue
      var fstart = p + 1
      var fend = fstart
      while fend < result.len and isIdentChar(result[fend]): inc fend
      let fieldName = result[fstart ..< fend]
      var field: StructField
      var found = false
      for f in su.fields:
        if f.name == fieldName:
          field = f; found = true; break
      if not found:
        outStr.add result[i ..< k]
        i = k
        continue
      # optional field [index]
      var fieldIndex = ""
      var q = fend
      while q < result.len and result[q] in Whitespace: inc q
      if field.arrayLen > 1 and q < result.len and result[q] == '[':
        var depth = 0
        var e = q
        while e < result.len:
          case result[e]
          of '[': inc depth
          of ']':
            dec depth
            if depth == 0: break
          else: discard
          inc e
        if e < result.len:
          fieldIndex = result[q + 1 ..< e].strip()
          q = e + 1
        else:
          q = fend
      else:
        q = fend
      outStr.add result[i ..< j]
      outStr.add prefix & su.blockPrefix & "_" & fieldName
      let fieldCount = max(field.arrayLen, 1)
      if su.isArray and fieldCount > 1:
        outStr.add "[(" & indexExpr & ") * " & $fieldCount &
                   " + (" & fieldIndex & ")]"
      elif su.isArray:
        outStr.add "[" & indexExpr & "]"
      elif fieldCount > 1:
        outStr.add "[" & fieldIndex & "]"
      i = q
    result = outStr

proc rewriteUniformRefs(src: string, st: GlslStage,
                        lang: TargetLang): string =
  ## Plain uniforms -> rayndlU.name (no #define: a uniform named
  ## `c` must not rewrite a parameter named `c`). Struct-flattened
  ## entries were handled by rewriteStructAccess.
  result = src
  let shadowed = declaredNamesIn(src, st)
  let prefix = uniformPrefix(lang)
  var done: seq[string]
  for u in st.uniforms:
    if u.name != u.blockName: continue
    if u.name in done or u.name in shadowed: continue
    done.add u.name
    var access = prefix & u.blockName
    if lang != tlGlsl450 and u.glslType == "bool":
      access = "(" & access & " != 0)"
    result = replaceWord(result, u.name, access)

proc splitCallArgs(src: string, openParen: int):
    tuple[args: seq[string], closeParen: int] =
  ## Arguments of the call whose '(' is at openParen.
  var depth = 0
  var k = openParen
  while k < src.len:
    case src[k]
    of '(': inc depth
    of ')':
      dec depth
      if depth == 0: break
    else: discard
    inc k
  if k >= src.len:
    return (@[], -1)
  let inner = src[openParen + 1 ..< k]
  result.args = if inner.strip().len == 0: @[]
                else: splitTopCommas(inner)
  result.closeParen = k

proc transformTextureCalls(src: string, st: GlslStage,
                           lang: TargetLang): string =
  ## texture(name, uv[, bias/lod]) / texture2D / textureCube ->
  ## target sampling. GLSL 450 keeps the call, only the old
  ## texture2D/textureCube spellings are normalized.
  result = src
  if lang == tlGlsl450:
    result = replaceWord(result, "texture2D", "texture")
    result = replaceWord(result, "textureCube", "texture")
    return
  for fname in ["texture2D", "textureCube", "texture"]:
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
      let (args, closeParen) = splitCallArgs(result, j + fname.len)
      if closeParen < 0 or args.len < 2:
        outStr.add result[i .. ^1]
        i = result.len
        break
      let samplerName = args[0].strip()
      let uv = args[1].strip()
      outStr.add result[i ..< j]
      if lang == tlMsl:
        outStr.add samplerName & "Tex.sample(" & samplerName & "Smp, " &
                   uv
        if args.len > 2:
          outStr.add ", bias(" & args[2].strip() & ")"
        outStr.add ")"
      else:
        if args.len > 2:
          outStr.add samplerName & "Tex.SampleBias(" & samplerName &
                     "Smp, " & uv & ", " & args[2].strip() & ")"
        else:
          outStr.add samplerName & "Tex.Sample(" & samplerName &
                     "Smp, " & uv & ")"
      i = closeParen + 1
    result = outStr
  # textureLod / texelFetch / textureSize for MSL/HLSL.
  for fname in ["textureLod", "texelFetch", "textureSize"]:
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
      let (args, closeParen) = splitCallArgs(result, j + fname.len)
      if closeParen < 0 or args.len < 1:
        outStr.add result[i .. ^1]
        i = result.len
        break
      let samplerName = args[0].strip()
      outStr.add result[i ..< j]
      case fname
      of "textureLod":
        let uv = if args.len > 1: args[1].strip() else: "vec2(0.0)"
        let lod = if args.len > 2: args[2].strip() else: "0.0"
        if lang == tlMsl:
          outStr.add samplerName & "Tex.sample(" & samplerName &
                     "Smp, " & uv & ", level(" & lod & "))"
        else:
          outStr.add samplerName & "Tex.SampleLevel(" & samplerName &
                     "Smp, " & uv & ", " & lod & ")"
      of "texelFetch":
        let coord = if args.len > 1: args[1].strip() else: "ivec2(0)"
        let lod = if args.len > 2: args[2].strip() else: "0"
        if lang == tlMsl:
          outStr.add samplerName & "Tex.read(uint2(" & coord &
                     "), " & lod & ")"
        else:
          outStr.add samplerName & "Tex.Load(int3(" & coord &
                     ", " & lod & "))"
      else: # textureSize
        if lang == tlMsl:
          outStr.add "int2(" & samplerName & "Tex.get_width(), " &
                     samplerName & "Tex.get_height())"
        else:
          outStr.add "rayndlTextureSize(" & samplerName & "Tex)"
      i = closeParen + 1
    result = outStr

proc transformBody(src: string, st: GlslStage, lang: TargetLang): string =
  result = expandFuncDefines(src, st)
  let shadowed = declaredNamesIn(result, st)
  for (name, value) in st.defines:
    if name notin shadowed:
      result = replaceWord(result, name, "(" & value & ")")
  result = rewriteStructAccess(result, st, lang)
  result = rewriteUniformRefs(result, st, lang)
  result = transformTextureCalls(result, st, lang)
  if lang != tlGlsl450:
    # Identifiers that are reserved in MSL/HLSL but legal GLSL
    # locals (color_mix.fs: `float final = ...`).
    for name in declaredNamesIn(result, st):
      if name in ["final", "sample", "filter", "input", "output",
                  "texture", "sampler", "register", "namespace",
                  "operator", "this", "new", "delete"]:
        result = replaceWord(result, name, "rayndl_" & name)
    for (g, t) in [("vec2", "float2"), ("vec3", "float3"),
                   ("vec4", "float4"), ("ivec2", "int2"),
                   ("ivec3", "int3"), ("ivec4", "int4"),
                   ("uvec2", "uint2"), ("uvec3", "uint3"),
                   ("uvec4", "uint4"), ("bvec2", "bool2"),
                   ("bvec3", "bool3"), ("bvec4", "bool4"),
                   ("mat2", "float2x2"), ("mat3", "float3x3"),
                   ("mat4", "float4x4"), ("mod", "fmod"),
                   ("dFdx", if lang == tlMsl: "dfdx" else: "ddx"),
                   ("dFdy", if lang == tlMsl: "dfdy" else: "ddy")]:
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
      let (args, _) = splitCallArgs(result, j + 4)
      outStr.add result[i ..< j]
      outStr.add(if args.len > 1: "atan2(" else: "atan(")
      i = j + 5
    result = outStr
  # Fragment output / position builtins. Injected locals use
  # rayndl-prefixed names where the user might declare their own
  # (reload.fs declares `vec2 fragCoord` and a DrawCircle
  # parameter of the same name).
  if st.fragment:
    let outVar = if st.outs.len > 0: st.outs[0].name
                 else: "finalColor"
    result = replaceWord(result, "gl_FragColor", outVar)
    if lang != tlGlsl450:
      result = replaceWord(result, "gl_FragDepth", "rayndlFragDepth")
      result = replaceWord(result, "gl_PrimitiveID",
                           "rayndlPrimitiveId")
  result = replaceWord(result, "gl_FragCoord", "rayndlFragCoord")
  if lang == tlGlsl450:
    result = replaceWord(result, "gl_InstanceID", "gl_InstanceIndex")
    result = replaceWord(result, "gl_VertexID", "gl_VertexIndex")
  else:
    result = replaceWord(result, "gl_InstanceID", "rayndlInstanceId")
    result = replaceWord(result, "gl_VertexID", "rayndlVertexId")
    if not st.fragment:
      result = replaceWord(result, "gl_PointSize", "rayndlPointSize")
      result = replaceWord(result, "gl_Position",
        if lang == tlMsl: "out.pos" else: "output.pos")

proc usesWord(st: GlslStage, word: string): bool =
  containsWord(st.body, word) or
    st.globals.join("\n").containsWord(word)

# ------------------------------------------------------------ generation
proc uniformBlockDecl(st: GlslStage, lang: TargetLang): string =
  if st.uniforms.len == 0: return ""
  # Group by blockName: flattened struct fields declare one array
  # per field, plain uniforms declare themselves.
  var seen: seq[string]
  var decls: seq[string]
  for u in st.uniforms:
    if u.blockName in seen: continue
    seen.add u.blockName
    let t = blockType(u.glslType, langIndex(lang))
    decls.add "    " & t & " " & u.blockName &
      (if u.blockArrayLen > 0: "[" & $u.blockArrayLen & "]"
       else: "") & ";\n"
  case lang
  of tlGlsl450:
    let set = if st.fragment: 3 else: 1
    result = "layout(set = " & $set & ", binding = 0) uniform " &
             "RayndlUniforms {\n" & decls.join("") & "} rayndlU;\n"
  of tlMsl:
    result = "struct RayndlUniforms {\n" & decls.join("") & "};\n"
  of tlHlsl:
    let space = if st.fragment: 3 else: 1
    result = "cbuffer RayndlUniforms : register(b0, space" & $space &
             ") {\n" & decls.join("") & "};\n"

proc samplerDeclGlsl(s: SamplerInfo, fragment: bool): string =
  let set = if fragment: 2 else: 0
  "layout(set = " & $set & ", binding = " & $s.slot & ") uniform " &
    (if s.cube: "samplerCube" else: "sampler2D") & " " & s.name & ";\n"

proc storageDeclGlsl(st: GlslStage): string =
  ## SSBO blocks after the samplers in the stage's descriptor set
  ## (SDL_GPU convention), whatever binding the GLSL declared —
  ## that index is what rlBindShaderBuffer matches against.
  let set = if st.fragment: 2 else: 0
  var samplerCount = 0
  for s in st.samplers:
    samplerCount = max(samplerCount, s.slot + 1)
  for i, sb in st.storage:
    result.add "layout(std430, set = " & $set & ", binding = " &
      $(samplerCount + i) & ") " &
      (if sb.readonly: "readonly " else: "") & "buffer " &
      sb.blockName & " {\n" & sb.decl & "\n}" &
      (if sb.instance.len > 0: " " & sb.instance else: "") & ";\n"

proc zeroInit(glslType: string, lang: TargetLang): string =
  let t = if lang == tlGlsl450: glslType
          elif lang == tlMsl: mslType(glslType)
          else: hlslType(glslType)
  if glslType == "bool": "false"
  elif isMatrixType(glslType): t & "(0.0)"
  elif typeComponents(glslType) == 1:
    if isIntegerType(glslType): "0" else: "0.0"
  else: t & "(0.0)"

proc convertExpr(expr, srcType, dstType: string,
                 lang: TargetLang): string =
  ## Attribute value (vec4/vec2 source) as the declared type.
  if srcType == dstType: return expr
  let dst = if lang == tlGlsl450: dstType
            elif lang == tlMsl: mslType(dstType)
            else: hlslType(dstType)
  let srcComps = typeComponents(srcType)
  let dstComps = typeComponents(dstType)
  if dstType == "mat4": return expr
  if dstComps == 1:
    return expr & ".x"
  if dstComps <= srcComps:
    return expr & "." & "xyzw"[0 ..< dstComps]
  # widen: vec2 -> vec4(uv, 0, 1), vec3 -> vec4(xyz, 1)
  var parts = expr & "." & "xyzw"[0 ..< srcComps]
  for i in srcComps ..< dstComps:
    parts.add ", " & (if i == 3: "1.0" else: "0.0")
  dst & "(" & parts & ")"

const AttribLocations = [
  ("vertexTexCoord2", 3), ("vertexPosition", 4), ("vertexNormal", 5),
  ("vertexTangent", 6), ("vertexBoneIds", 7),
  ("vertexBoneWeights", 8), ("instanceTransform", 9)]

proc attribLocation(name: string): int =
  case name
  of "vertexColor": 1
  of "vertexTexCoord": 2
  else:
    for (n, loc) in AttribLocations:
      if n == name: return loc
    -1

proc attribMaskOf(st: GlslStage): uint32 =
  result = 0b111'u32
  for a in st.attribs:
    let loc = attribLocation(a.name)
    if loc >= 3:
      result = result or (1'u32 shl loc)
      if a.name == "instanceTransform":
        result = result or (0b1111'u32 shl 9)

proc attribLocalDecls(st: GlslStage, lang: TargetLang,
                      srcNames: Table[string, string],
                      declare: bool = true): string =
  ## Locals for the declared raylib attributes, initialized from
  ## the batch attribute inputs (srcNames maps attribute name to
  ## the input expression). Unknown attributes read as zero.
  for a in st.attribs:
    let t = if lang == tlGlsl450: a.glslType
            elif lang == tlMsl: mslType(a.glslType)
            else: hlslType(a.glslType)
    if a.name in srcNames:
      let srcType = if a.name in ["vertexTexCoord", "vertexTexCoord2"]:
                      "vec2"
                    elif a.name == "vertexColor": "vec4"
                    elif a.name == "instanceTransform": "mat4"
                    else: "vec4"
      var expr = convertExpr(srcNames[a.name], srcType, a.glslType,
                             lang)
      if isIntegerType(a.glslType) and
         not isIntegerType(srcType):
        expr = t & "(" & expr & ")"
      result.add "    " & (if declare: t & " " else: "") & a.name &
                 " = " & expr & ";\n"
    else:
      result.add "    " & (if declare: t & " " else: "") & a.name &
                 " = " & zeroInit(a.glslType, lang) & ";\n"

proc staticMvpExpr(st: GlslStage, lang: TargetLang): string =
  ## The mvp the static variant presets gl_Position from: the
  ## shader's own mvp uniform when declared, else the internal
  ## rayndlStaticMvp appended at load (see loadShaderInternal).
  let prefix = if lang == tlHlsl: "" else: "rayndlU."
  for u in st.uniforms:
    if u.name == "mvp": return prefix & "mvp"
  prefix & "rayndlStaticMvp"

proc staticModelExpr(st: GlslStage, lang: TargetLang): string =
  ## instanceTransform in the static variant: the draw transform,
  ## i.e. matModel (or the internal rayndlStaticModel).
  let prefix = if lang == tlHlsl: "" else: "rayndlU."
  for u in st.uniforms:
    if u.name == "matModel": return prefix & "matModel"
  prefix & "rayndlStaticModel"

proc generateGlsl450(st: GlslStage, staticVariant: bool = false,
                  instancedVariant: bool = false): string =
  result = "#version 450\n"
  let customs = ioVaryingsOf(st)
  let locs = varyingLocations(customs)
  if st.fragment:
    result.add "layout(location = 0) in vec4 rayndlInColor;\n"
    result.add "layout(location = 1) in vec2 rayndlInUV;\n"
    for i, v in customs:
      if v.name in st.droppedVaryings: continue
      let flat = if v.flat or isIntegerType(v.glslType):
                   "flat " else: ""
      result.add "layout(location = " & $locs[i] & ") " & flat &
                 "in " & v.glslType & " " & v.name &
                 (if v.arrayLen > 0: "[" & $v.arrayLen & "]"
                  else: "") & ";\n"
    let outs = if st.outs.len > 0: st.outs
               else: @[OutInfo(name: "finalColor",
                               glslType: "vec4", location: 0)]
    for o in outs:
      result.add "layout(location = " & $o.location & ") out " &
                 o.glslType & " rayndlOut_" & o.name & ";\n"
    for s in st.samplers:
      result.add samplerDeclGlsl(s, true)
  else:
    if not staticVariant:
      result.add "layout(location = 0) in vec4 rayndlInPos;\n"
    result.add "layout(location = 1) in vec4 rayndlInColor;\n"
    result.add "layout(location = 2) in vec2 rayndlInUV;\n"
    var mask = attribMaskOf(st)
    if staticVariant:
      # modelPos feeds the gl_Position preset; instance columns
      # are only in the instanced variant's layout (otherwise
      # instanceTransform reads matModel, see srcNames below).
      # The instanced variant always inputs them: the preset
      # gl_Position applies the instance transform even when the
      # shader body never reads instanceTransform, matching the
      # CPU path where clip position already includes it.
      mask = mask or (1'u32 shl 4)
      if instancedVariant:
        mask = mask or (0b1111'u32 shl 9)
      else:
        mask = mask and not (0b1111'u32 shl 9)
    const extraInputs = [
      (3, "vec2", "rayndlInUV2"), (4, "vec4", "rayndlInModelPos"),
      (5, "vec4", "rayndlInNormal"), (6, "vec4", "rayndlInTangent"),
      (7, "vec4", "rayndlInBoneIds"), (8, "vec4", "rayndlInBoneWeights"),
      (9, "vec4", "rayndlInInst0"), (10, "vec4", "rayndlInInst1"),
      (11, "vec4", "rayndlInInst2"), (12, "vec4", "rayndlInInst3")]
    for (loc, typ, name) in extraInputs:
      if (mask and (1'u32 shl loc)) != 0:
        result.add "layout(location = " & $loc & ") in " & typ &
                   " " & name & ";\n"
    result.add "layout(location = 0) out vec4 rayndlOutColor;\n"
    result.add "layout(location = 1) out vec2 rayndlOutUV;\n"
    for i, v in customs:
      let flat = if v.flat or isIntegerType(v.glslType):
                   "flat " else: ""
      result.add "layout(location = " & $locs[i] & ") " & flat &
                 "out " & v.glslType & " " & v.name &
                 (if v.arrayLen > 0: "[" & $v.arrayLen & "]"
                  else: "") & ";\n"
    for s in st.samplers:
      result.add samplerDeclGlsl(s, false)
  result.add storageDeclGlsl(st)
  result.add uniformBlockDecl(st, tlGlsl450)
  # fragColor/fragTexCoord, outputs and attributes are globals
  # (not main locals) so helper functions can reference them, as
  # they could in the original GLSL (pbr.fs's ComputePBR reads
  # fragTexCoord).
  if st.fragment:
    let outs = if st.outs.len > 0: st.outs
               else: @[OutInfo(name: "finalColor",
                               glslType: "vec4", location: 0)]
    var outNames: seq[string]
    for o in outs: outNames.add o.name
    if "fragColor" notin outNames:
      result.add "vec4 fragColor;\n"
    if "fragTexCoord" notin outNames:
      result.add "vec2 fragTexCoord;\n"
    for v in customs:
      if v.name in st.droppedVaryings:
        result.add v.glslType & " " & v.name & ";\n"
    for o in outs:
      result.add o.glslType & " " & o.name & ";\n"
  else:
    for a in st.attribs:
      result.add a.glslType & " " & a.name & ";\n"
    result.add "vec4 fragColor;\nvec2 fragTexCoord;\n"
  for g in st.globals:
    result.add transformBody(g, st, tlGlsl450) & "\n"
  result.add "void main() {\n"
  if st.fragment:
    result.add "    vec4 rayndlFragCoord = gl_FragCoord;\n"
    let outs = if st.outs.len > 0: st.outs
               else: @[OutInfo(name: "finalColor",
                               glslType: "vec4", location: 0)]
    var outNames: seq[string]
    for o in outs: outNames.add o.name
    if "fragColor" notin outNames:
      result.add "    fragColor = rayndlInColor;\n"
    if "fragTexCoord" notin outNames:
      result.add "    fragTexCoord = rayndlInUV;\n"
    for v in customs:
      if v.name in st.droppedVaryings:
        result.add "    " & v.name & " = " &
                   zeroInit(v.glslType, tlGlsl450) & ";\n"
    for o in outs:
      result.add "    " & o.name & " = " &
                 zeroInit(o.glslType, tlGlsl450) & ";\n"
    result.add transformBody(st.body, st, tlGlsl450)
    for o in outs:
      result.add "\n    rayndlOut_" & o.name & " = " & o.name & ";"
    result.add "\n}\n"
  else:
    var srcNames = initTable[string, string]()
    srcNames["vertexColor"] = "rayndlInColor"
    srcNames["vertexTexCoord"] = "rayndlInUV"
    srcNames["vertexPosition"] = "rayndlInModelPos"
    srcNames["vertexNormal"] = "rayndlInNormal"
    srcNames["vertexTangent"] = "rayndlInTangent"
    srcNames["vertexTexCoord2"] = "rayndlInUV2"
    srcNames["vertexBoneIds"] =
      if staticVariant: "floor(rayndlInBoneIds * 255.0 + 0.5)"
      else: "rayndlInBoneIds"
    srcNames["vertexBoneWeights"] = "rayndlInBoneWeights"
    srcNames["instanceTransform"] =
      if staticVariant and not instancedVariant:
        staticModelExpr(st, tlGlsl450)
      else: "mat4(rayndlInInst0, rayndlInInst1, rayndlInInst2, rayndlInInst3)"
    result.add attribLocalDecls(st, tlGlsl450, srcNames,
                               declare = false)
    result.add "    fragColor = rayndlInColor;\n"
    result.add "    fragTexCoord = rayndlInUV;\n"
    for v in customs:
      if v.arrayLen > 0:
        result.add "    for (int rayndlI = 0; rayndlI < " &
                   $v.arrayLen & "; rayndlI++) " & v.name &
                   "[rayndlI] = " & zeroInit(v.glslType, tlGlsl450) &
                   ";\n"
      else:
        result.add "    " & v.name & " = " &
                   zeroInit(v.glslType, tlGlsl450) & ";\n"
    result.add "    gl_Position = " &
      (if staticVariant and instancedVariant:
         staticMvpExpr(st, tlGlsl450) &
           " * mat4(rayndlInInst0, rayndlInInst1, rayndlInInst2, " &
           "rayndlInInst3) * vec4(rayndlInModelPos.xyz, 1.0)"
       elif staticVariant:
         staticMvpExpr(st, tlGlsl450) &
           " * vec4(rayndlInModelPos.xyz, 1.0)"
       else: "rayndlInPos") & ";\n"
    result.add transformBody(st.body, st, tlGlsl450)
    result.add "\n    rayndlOutColor = fragColor;\n" &
               "    rayndlOutUV = fragTexCoord;\n}\n"

proc generateMsl(st: GlslStage, staticVariant: bool = false,
               instancedVariant: bool = false): string =
  if st.storage.len > 0:
    shaderError("storage buffers (SSBO) in graphics shaders are " &
                "not supported on the Metal backend yet")
    return ""
  result = "#include <metal_stdlib>\nusing namespace metal;\n"
  let customs = ioVaryingsOf(st)
  let fragDepth = st.fragment and usesWord(st, "gl_FragDepth")
  let outs = if st.outs.len > 0: st.outs
             else: @[OutInfo(name: "finalColor", glslType: "vec4",
                             location: 0)]
  let mrt = st.fragment and (outs.len > 1 or fragDepth)
  if st.fragment:
    result.add "struct FSIn {\n    float4 pos [[position]];\n" &
               "    float4 color;\n    float2 uv;\n"
    for v in customs:
      if v.name in st.droppedVaryings: continue
      result.add "    " & mslType(v.glslType) & " " & v.name &
        (if v.arrayLen > 0: "[" & $v.arrayLen & "]" else: "") & ";\n"
    result.add "};\n"
    if mrt:
      result.add "struct FSOut {\n"
      for o in outs:
        result.add "    " & mslType(o.glslType) & " " & o.name &
                   " [[color(" & $o.location & ")]];\n"
      if fragDepth:
        result.add "    float depth [[depth(any)]];\n"
      result.add "};\n"
  else:
    result.add "struct VSIn {\n" &
               (if staticVariant: ""
                else: "    float4 pos [[attribute(0)]];\n") &
               "    float4 color [[attribute(1)]];\n" &
               "    float2 uv [[attribute(2)]];\n"
    const extraInputs = [
      (3, "float2", "uv2"), (4, "float4", "modelPos"),
      (5, "float4", "normal"), (6, "float4", "tangent"),
      (7, "float4", "boneIds"), (8, "float4", "boneWeights"),
      (9, "float4", "inst0"), (10, "float4", "inst1"),
      (11, "float4", "inst2"), (12, "float4", "inst3")]
    var mask = attribMaskOf(st)
    if staticVariant:
      mask = mask or (1'u32 shl 4)
      if instancedVariant:
        mask = mask or (0b1111'u32 shl 9)
      else:
        mask = mask and not (0b1111'u32 shl 9)
    for (loc, typ, name) in extraInputs:
      if (mask and (1'u32 shl loc)) != 0:
        result.add "    " & typ & " " & name & " [[attribute(" &
                   $loc & ")]];\n"
    result.add "};\n"
    result.add "struct VSOut {\n    float4 pos [[position]];\n" &
               "    float4 color;\n    float2 uv;\n"
    for v in customs:
      result.add "    " & mslType(v.glslType) & " " & v.name &
        (if v.arrayLen > 0: "[" & $v.arrayLen & "]" else: "") & ";\n"
    result.add "    float pointSize [[point_size]];\n};\n"
  result.add uniformBlockDecl(st, tlMsl)
  for g in st.globals:
    result.add transformBody(g, st, tlMsl) & "\n"
  if st.fragment:
    result.add "fragment " & (if mrt: "FSOut" else: "float4") &
               " main0(FSIn in [[stage_in]]"
    for s in st.samplers:
      let texType = if s.cube: "texturecube<float>"
                    else: "texture2d<float>"
      result.add ",\n    " & texType & " " & s.name & "Tex [[texture(" &
                 $s.slot & ")]], sampler " & s.name & "Smp [[sampler(" &
                 $s.slot & ")]]"
    if st.uniforms.len > 0:
      result.add ",\n    constant RayndlUniforms &rayndlU [[buffer(0)]]"
    if usesWord(st, "gl_PrimitiveID"):
      result.add ",\n    uint rayndlPrimitiveId [[primitive_id]]"
    result.add ") {\n"
    result.add "    float4 rayndlFragCoord = in.pos;\n"
    var outNames: seq[string]
    for o in outs: outNames.add o.name
    if "fragColor" notin outNames:
      result.add "    float4 fragColor = in.color;\n"
    if "fragTexCoord" notin outNames:
      result.add "    float2 fragTexCoord = in.uv;\n"
    for v in customs:
      if v.name in st.droppedVaryings:
        result.add "    " & mslType(v.glslType) & " " & v.name &
                   " = " & zeroInit(v.glslType, tlMsl) & ";\n"
      else:
        result.add "    " & mslType(v.glslType) & " " & v.name &
                   " = in." & v.name & ";\n"
    for o in outs:
      result.add "    " & mslType(o.glslType) & " " & o.name &
                 " = " & zeroInit(o.glslType, tlMsl) & ";\n"
    if fragDepth:
      result.add "    float rayndlFragDepth = in.pos.z;\n"
    result.add transformBody(st.body, st, tlMsl)
    if mrt:
      result.add "\n    FSOut rayndlOut;\n"
      for o in outs:
        result.add "    rayndlOut." & o.name & " = " & o.name & ";\n"
      if fragDepth:
        result.add "    rayndlOut.depth = rayndlFragDepth;\n"
      result.add "    return rayndlOut;\n}\n"
    else:
      result.add "\n    return " & outs[0].name & ";\n}\n"
  else:
    result.add "vertex VSOut main0(VSIn in [[stage_in]]"
    for s in st.samplers:
      let texType = if s.cube: "texturecube<float>"
                    else: "texture2d<float>"
      result.add ",\n    " & texType & " " & s.name & "Tex [[texture(" &
                 $s.slot & ")]], sampler " & s.name & "Smp [[sampler(" &
                 $s.slot & ")]]"
    if st.uniforms.len > 0:
      result.add ",\n    constant RayndlUniforms &rayndlU [[buffer(0)]]"
    if usesWord(st, "gl_InstanceID"):
      result.add ",\n    uint rayndlInstanceId [[instance_id]]"
    if usesWord(st, "gl_VertexID"):
      result.add ",\n    uint rayndlVertexId [[vertex_id]]"
    result.add ") {\n    VSOut out;\n"
    result.add "    out.pos = " &
               (if staticVariant and instancedVariant:
                  staticMvpExpr(st, tlMsl) &
                    " * float4x4(in.inst0, in.inst1, in.inst2, " &
                    "in.inst3) * float4(in.modelPos.xyz, 1.0)"
                elif staticVariant:
                  staticMvpExpr(st, tlMsl) &
                    " * float4(in.modelPos.xyz, 1.0)"
                else: "in.pos") &
               ";\n    out.color = in.color;\n" &
               "    out.uv = in.uv;\n    out.pointSize = 1.0;\n"
    result.add "    float rayndlPointSize = 1.0;\n"
    var srcNames = initTable[string, string]()
    srcNames["vertexColor"] = "in.color"
    srcNames["vertexTexCoord"] = "in.uv"
    srcNames["vertexPosition"] = "in.modelPos"
    srcNames["vertexNormal"] = "in.normal"
    srcNames["vertexTangent"] = "in.tangent"
    srcNames["vertexTexCoord2"] = "in.uv2"
    srcNames["vertexBoneIds"] =
      if staticVariant: "floor(in.boneIds * 255.0 + 0.5)"
      else: "in.boneIds"
    srcNames["vertexBoneWeights"] = "in.boneWeights"
    srcNames["instanceTransform"] =
      if staticVariant and not instancedVariant:
        staticModelExpr(st, tlMsl)
      else: "float4x4(in.inst0, in.inst1, in.inst2, in.inst3)"
    result.add attribLocalDecls(st, tlMsl, srcNames)
    result.add "    float4 fragColor = in.color;\n"
    result.add "    float2 fragTexCoord = in.uv;\n"
    for v in customs:
      result.add "    " & mslType(v.glslType) & " " & v.name &
        (if v.arrayLen > 0: "[" & $v.arrayLen & "]" else: "") &
        " = " & zeroInit(v.glslType, tlMsl) & ";\n"
    result.add transformBody(st.body, st, tlMsl)
    result.add "\n    out.color = fragColor;\n    out.uv = fragTexCoord;\n"
    result.add "    out.pointSize = rayndlPointSize;\n"
    for v in customs:
      result.add "    out." & v.name & " = " & v.name & ";\n"
    result.add "    return out;\n}\n"

proc generateHlsl(st: GlslStage, staticVariant: bool = false,
               instancedVariant: bool = false): string =
  if st.storage.len > 0:
    shaderError("storage buffers (SSBO) in graphics shaders are " &
                "not supported on the D3D12 backend yet")
    return ""
  let customs = ioVaryingsOf(st)
  let fragDepth = st.fragment and usesWord(st, "gl_FragDepth")
  let outs = if st.outs.len > 0: st.outs
             else: @[OutInfo(name: "finalColor", glslType: "vec4",
                             location: 0)]
  let mrt = st.fragment and (outs.len > 1 or fragDepth)
  if usesWord(st, "textureSize"):
    result.add "int2 rayndlTextureSize(Texture2D t) {\n" &
               "    uint w, h; t.GetDimensions(w, h);\n" &
               "    return int2(w, h);\n}\n"
  # Sampler declarations (fragment space2, vertex space0: the
  # SDL_GPU HLSL register convention).
  for s in st.samplers:
    let texType = if s.cube: "TextureCube" else: "Texture2D"
    let space = if st.fragment: 2 else: 0
    result.add texType & " " & s.name & "Tex : register(t" & $s.slot &
               ", space" & $space & ");\nSamplerState " & s.name &
               "Smp : register(s" & $s.slot & ", space" & $space &
               ");\n"
  if st.fragment:
    result.add "struct PSInput {\n    float4 pos : SV_Position;\n" &
               "    float4 color : TEXCOORD0;\n" &
               "    float2 uv : TEXCOORD1;\n"
    var semantic = 2
    for v in customs:
      if v.name in st.droppedVaryings: continue
      result.add "    " & hlslType(v.glslType) & " " & v.name &
        (if v.arrayLen > 0: "[" & $v.arrayLen & "]" else: "") &
        " : TEXCOORD" & $semantic & ";\n"
      semantic += typeColumns(v.glslType) * max(v.arrayLen, 1)
    if usesWord(st, "gl_PrimitiveID"):
      result.add "    uint rayndlPrimitiveId : SV_PrimitiveID;\n"
    result.add "};\n"
    if mrt:
      result.add "struct PSOutput {\n"
      for o in outs:
        result.add "    " & hlslType(o.glslType) & " " & o.name &
                   " : SV_Target" & $o.location & ";\n"
      if fragDepth:
        result.add "    float depth : SV_Depth;\n"
      result.add "};\n"
  else:
    result.add "struct VSInput {\n" &
               (if staticVariant: ""
                else: "    float4 pos : TEXCOORD0;\n") &
               "    float4 color : TEXCOORD1;\n" &
               "    float2 uv : TEXCOORD2;\n"
    const extraInputs = [
      (3, "float2", "uv2"), (4, "float4", "modelPos"),
      (5, "float4", "normal"), (6, "float4", "tangent"),
      (7, "float4", "boneIds"), (8, "float4", "boneWeights"),
      (9, "float4", "inst0"), (10, "float4", "inst1"),
      (11, "float4", "inst2"), (12, "float4", "inst3")]
    var mask = attribMaskOf(st)
    if staticVariant:
      mask = mask or (1'u32 shl 4)
      if instancedVariant:
        mask = mask or (0b1111'u32 shl 9)
      else:
        mask = mask and not (0b1111'u32 shl 9)
    for (loc, typ, name) in extraInputs:
      if (mask and (1'u32 shl loc)) != 0:
        result.add "    " & typ & " " & name & " : TEXCOORD" &
                   $loc & ";\n"
    if usesWord(st, "gl_InstanceID"):
      result.add "    uint rayndlInstanceId : SV_InstanceID;\n"
    if usesWord(st, "gl_VertexID"):
      result.add "    uint rayndlVertexId : SV_VertexID;\n"
    result.add "};\n"
    result.add "struct VSOutput {\n    float4 pos : SV_Position;\n" &
               "    float4 color : TEXCOORD0;\n" &
               "    float2 uv : TEXCOORD1;\n"
    var semantic = 2
    for v in customs:
      result.add "    " & hlslType(v.glslType) & " " & v.name &
        (if v.arrayLen > 0: "[" & $v.arrayLen & "]" else: "") &
        " : TEXCOORD" & $semantic & ";\n"
      semantic += typeColumns(v.glslType) * max(v.arrayLen, 1)
    result.add "};\n"
  result.add uniformBlockDecl(st, tlHlsl)
  for g in st.globals:
    result.add transformBody(g, st, tlHlsl) & "\n"
  if st.fragment:
    result.add (if mrt: "PSOutput" else: "float4") &
               " main(PSInput input) " &
               (if mrt: "" else: ": SV_Target ") & "{\n"
    result.add "    float4 rayndlFragCoord = input.pos;\n"
    var outNames: seq[string]
    for o in outs: outNames.add o.name
    if "fragColor" notin outNames:
      result.add "    float4 fragColor = input.color;\n"
    if "fragTexCoord" notin outNames:
      result.add "    float2 fragTexCoord = input.uv;\n"
    for v in customs:
      if v.name in st.droppedVaryings:
        result.add "    " & hlslType(v.glslType) & " " & v.name &
                   " = " & zeroInit(v.glslType, tlHlsl) & ";\n"
      else:
        result.add "    " & hlslType(v.glslType) & " " & v.name &
                   " = input." & v.name & ";\n"
    for o in outs:
      result.add "    " & hlslType(o.glslType) & " " & o.name &
                 " = " & zeroInit(o.glslType, tlHlsl) & ";\n"
    if fragDepth:
      result.add "    float rayndlFragDepth = input.pos.z;\n"
    if usesWord(st, "gl_PrimitiveID"):
      result.add "    uint rayndlPrimitiveId = " &
                 "input.rayndlPrimitiveId;\n"
    result.add transformBody(st.body, st, tlHlsl)
    if mrt:
      result.add "\n    PSOutput rayndlOut;\n"
      for o in outs:
        result.add "    rayndlOut." & o.name & " = " & o.name & ";\n"
      if fragDepth:
        result.add "    rayndlOut.depth = rayndlFragDepth;\n"
      result.add "    return rayndlOut;\n}\n"
    else:
      result.add "\n    return " & outs[0].name & ";\n}\n"
  else:
    result.add "VSOutput main(VSInput input) {\n    VSOutput output;\n"
    result.add "    output.pos = " &
               (if staticVariant and instancedVariant:
                  "mul(" & staticMvpExpr(st, tlHlsl) &
                    ", mul(float4x4(input.inst0, input.inst1, " &
                    "input.inst2, input.inst3), " &
                    "float4(input.modelPos.xyz, 1.0)))"
                elif staticVariant:
                  "mul(" & staticMvpExpr(st, tlHlsl) &
                    ", float4(input.modelPos.xyz, 1.0))"
                else: "input.pos") &
               ";\n    output.color = input.color;\n" &
               "    output.uv = input.uv;\n"
    result.add "    float rayndlPointSize = 1.0;\n"
    var srcNames = initTable[string, string]()
    srcNames["vertexColor"] = "input.color"
    srcNames["vertexTexCoord"] = "input.uv"
    srcNames["vertexPosition"] = "input.modelPos"
    srcNames["vertexNormal"] = "input.normal"
    srcNames["vertexTangent"] = "input.tangent"
    srcNames["vertexTexCoord2"] = "input.uv2"
    srcNames["vertexBoneIds"] =
      if staticVariant: "floor(input.boneIds * 255.0 + 0.5)"
      else: "input.boneIds"
    srcNames["vertexBoneWeights"] = "input.boneWeights"
    srcNames["instanceTransform"] =
      if staticVariant and not instancedVariant:
        staticModelExpr(st, tlHlsl)
      else: "float4x4(input.inst0, input.inst1, input.inst2, input.inst3)"
    result.add attribLocalDecls(st, tlHlsl, srcNames)
    result.add "    float4 fragColor = input.color;\n"
    result.add "    float2 fragTexCoord = input.uv;\n"
    if usesWord(st, "gl_InstanceID"):
      result.add "    uint rayndlInstanceId = input.rayndlInstanceId;\n"
    if usesWord(st, "gl_VertexID"):
      result.add "    uint rayndlVertexId = input.rayndlVertexId;\n"
    for v in customs:
      result.add "    " & hlslType(v.glslType) & " " & v.name &
        (if v.arrayLen > 0: "[" & $v.arrayLen & "]" else: "") &
        " = " & zeroInit(v.glslType, tlHlsl) & ";\n"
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

proc transpileGlslToGlsl450*(code: string, fragment: bool): string =
  ## rayndl extra: transpiles the documented GLSL subset to
  ## GLSL 450 with SDL_GPU descriptor sets (what LoadShader feeds
  ## to glslc on Vulkan). Exposed for tooling/tests.
  let st = analyzeGlsl(code, fragment)
  if st.error.len > 0:
    shaderError(st.error)
    return ""
  generateGlsl450(st)

# ------------------------------------------------------------- reflection
type ReflectedStage = object
  ok: bool
  error: string
  uniforms: seq[UniformInfo]
  samplers: seq[SamplerInfo]
  storage: seq[StorageInfo]
  attribs: seq[(string, int)]

proc reflectSpirv(code: string, fragment: bool): ReflectedStage =
  ## Minimal SPIR-V reflection for user-supplied SPIR-V shaders
  ## following the SDL_GPU set convention (see module header).
  result.ok = true
  let stage = if fragment: 1 else: 0
  if code.len < 20 or code.len mod 4 != 0:
    result.error = "not SPIR-V (bad size)"
    result.ok = false
    return
  proc word(i: int): uint32 =
    uint32(uint8(code[i * 4])) or (uint32(uint8(code[i * 4 + 1])) shl 8) or
      (uint32(uint8(code[i * 4 + 2])) shl 16) or
      (uint32(uint8(code[i * 4 + 3])) shl 24)
  if word(0) != 0x07230203'u32:
    result.error = "not SPIR-V (bad magic)"
    result.ok = false
    return
  let total = code.len div 4
  var names = initTable[uint32, string]()
  var bindings = initTable[uint32, int]()
  var sets = initTable[uint32, int]()
  var locations = initTable[uint32, int]()
  var varTypes = initTable[uint32, uint32]()  # variable id -> type id
  var varStorage = initTable[uint32, uint32]()
  var pointerTypes = initTable[uint32, uint32]() # ptr id -> pointee id
  var structMembers = initTable[uint32, seq[uint32]]()
  var memberNames = initTable[(uint32, int), string]()
  var typeKind = initTable[uint32, string]()
  var arrayLens = initTable[uint32, int]()
  var constInts = initTable[uint32, int]()
  var bufferBlocks = initTable[uint32, bool]() # BufferBlock structs
  var i = 5
  while i < total:
    let w = word(i)
    let op = int(w and 0xFFFF)
    let wc = int(w shr 16)
    if wc <= 0 or i + wc > total: break
    case op
    of 5: # OpName
      var s = ""
      var done = false
      for k in i + 2 ..< i + wc:
        let v = word(k)
        for b in 0 .. 3:
          let c = char((v shr (b * 8)) and 0xFF)
          if c == '\0': done = true; break
          s.add c
        if done: break
      names[word(i + 1)] = s
    of 6: # OpMemberName
      var s = ""
      var done = false
      for k in i + 3 ..< i + wc:
        let v = word(k)
        for b in 0 .. 3:
          let c = char((v shr (b * 8)) and 0xFF)
          if c == '\0': done = true; break
          s.add c
        if done: break
      memberNames[(word(i + 1), int(word(i + 2)))] = s
    of 71: # OpDecorate
      let target = word(i + 1)
      let decoration = int(word(i + 2))
      if decoration == 3: # BufferBlock: SSBO in SPIR-V 1.0, where
        bufferBlocks[target] = true # the variable's storage class
        # is Uniform, not StorageBuffer (that class is SPIR-V 1.3+;
        # glslc's default target here is 1.0). Missing this made
        # SDL_CreateGPUShader count zero storage buffers for a
        # shader that declares one: descriptor mismatch, and on
        # Mali the block read back as zeros.
      if wc >= 4:
        case decoration
        of 33: bindings[target] = int(word(i + 3))   # Binding
        of 34: sets[target] = int(word(i + 3))       # DescriptorSet
        of 30: locations[target] = int(word(i + 3))  # Location
        else: discard
    of 59: # OpVariable: resultType, resultId, storageClass
      varTypes[word(i + 2)] = word(i + 1)
      varStorage[word(i + 2)] = word(i + 3)
    of 32: # OpTypePointer: resultId, storage, pointee
      pointerTypes[word(i + 1)] = word(i + 3)
    of 30: # OpTypeStruct
      var members: seq[uint32]
      for k in i + 2 ..< i + wc: members.add word(k)
      structMembers[word(i + 1)] = members
    of 28: # OpTypeArray: resultId, elementType, lengthId
      arrayLens[word(i + 1)] = constInts.getOrDefault(word(i + 3), 0)
      typeKind[word(i + 1)] = "array"
      pointerTypes[word(i + 1)] = word(i + 2) # element type reuse
    of 43: # OpConstant
      if wc >= 4: constInts[word(i + 2)] = int(word(i + 3))
    of 21: typeKind[word(i + 1)] = "int"
    of 22: typeKind[word(i + 1)] = "float"
    of 23: typeKind[word(i + 1)] = "vec" & $word(i + 3)
    of 24: typeKind[word(i + 1)] = "mat" & $word(i + 3)
    of 25: # OpTypeImage: sampledType, dim, ...
      typeKind[word(i + 1)] = if word(i + 3) == 3: "cube" else: "image"
    of 27: typeKind[word(i + 1)] = "sampler"
    of 26: # OpTypeSampledImage
      typeKind[word(i + 1)] = typeKind.getOrDefault(word(i + 2), "image")
    else: discard
    i += wc
  proc memberSize(typeId: uint32): tuple[glslType: string,
                                          arrayLen: int] =
    ## Best-effort type name for a uniform block member. Exact
    ## offsets are recomputed with the std140 layout, which
    ## matches what glslc emits for these blocks.
    if typeKind.getOrDefault(typeId, "") == "array":
      let (inner, _) = memberSize(pointerTypes.getOrDefault(typeId, 0))
      return (inner, arrayLens.getOrDefault(typeId, 0))
    let kind = typeKind.getOrDefault(typeId, "")
    case kind
    of "int": ("int", 0)
    of "float": ("float", 0)
    of "vec2", "vec3", "vec4": ("vec" & kind[3], 0)
    of "mat2", "mat3", "mat4": ("mat" & kind[3], 0)
    else: ("vec4", 0)
  for varId, ptrType in varTypes:
    let storage = varStorage.getOrDefault(varId, 0)
    let set = sets.getOrDefault(varId, -1)
    let binding = bindings.getOrDefault(varId, -1)
    let name = names.getOrDefault(varId, "")
    if storage == 1: # Input: vertex attributes carry locations
      if not fragment and name.len > 0:
        result.attribs.add (name, locations.getOrDefault(varId, -1))
      continue
    if set < 0: continue
    let pointee = pointerTypes.getOrDefault(ptrType, 0)
    if storage == 12 or pointee in bufferBlocks:
      # StorageBuffer (SPIR-V 1.3+) or BufferBlock (SPIR-V 1.0).
      result.storage.add StorageInfo(blockName: name, instance: name,
        glBinding: binding, stage: stage, readonly: true)
      continue
    if storage notin [0'u32, 2]: continue # UniformConstant/Uniform
    let kind = typeKind.getOrDefault(pointee, "")
    if kind in ["image", "cube", "sampler"]:
      result.samplers.add SamplerInfo(name: name,
        slot: max(binding, 0), stage: stage, cube: kind == "cube")
    elif pointee in structMembers:
      for mi, memberType in structMembers[pointee]:
        let (glslType, arrayLen) = memberSize(memberType)
        let mname = memberNames.getOrDefault((pointee, mi), "")
        if mname.len > 0:
          result.uniforms.add UniformInfo(name: mname,
            blockName: mname, glslType: glslType,
            arrayLen: arrayLen, blockArrayLen: arrayLen,
            stage: stage)

proc reflectMsl(code: string, fragment: bool): ReflectedStage =
  ## Minimal MSL reflection: the rayndl uniform struct, texture
  ## parameters with [[texture(N)]] and vertex [[attribute(N)]]
  ## fields, as written by hand or generated by the transpiler.
  result.ok = true
  let stage = if fragment: 1 else: 0
  let src = stripComments(code)
  let structPos = src.find("struct RayndlUniforms")
  if structPos >= 0:
    let brace = src.find('{', structPos)
    let closeBrace = src.find('}', brace)
    if brace >= 0 and closeBrace > brace:
      for part in src[brace + 1 ..< closeBrace].split(';'):
        let p = part.strip()
        if p.len == 0: continue
        let parts = p.splitWhitespace()
        if parts.len >= 2:
          var name = parts[^1]
          var arrayLen = 0
          let bracket = name.find('[')
          if bracket >= 0:
            let closeB = name.find(']', bracket)
            try:
              arrayLen = parseInt(name[bracket + 1 ..< closeB])
            except ValueError:
              arrayLen = 0
            name = name[0 ..< bracket]
          let glslType = case parts[^2]
            of "float": "float"
            of "int": "int"
            of "uint": "uint"
            of "float2": "vec2"
            of "float3": "vec3"
            of "float4": "vec4"
            of "int2": "ivec2"
            of "int3": "ivec3"
            of "int4": "ivec4"
            of "float2x2": "mat2"
            of "float3x3": "mat3"
            of "float4x4": "mat4"
            else: ""
          if glslType.len > 0:
            result.uniforms.add UniformInfo(name: name,
              blockName: name, glslType: glslType,
              arrayLen: arrayLen, blockArrayLen: arrayLen,
              stage: stage)
  var i = 0
  while i < src.len:
    let j = src.find("[[texture(", i)
    if j < 0: break
    let close = src.find(")]]", j)
    if close < 0: break
    var slot = 0
    try: slot = parseInt(src[j + 10 ..< close].strip())
    except ValueError: discard
    # The parameter before it: `texture2d<float> nameTex`
    let before = src[0 ..< j]
    let texPos = max(before.rfind("texture2d"), before.rfind("texturecube"))
    if texPos >= 0:
      let cube = before.rfind("texturecube") > before.rfind("texture2d")
      let gt = before.find('>', texPos)
      if gt >= 0:
        let nameParts = before[gt + 1 .. ^1].strip().splitWhitespace()
        if nameParts.len > 0:
          var name = nameParts[0]
          if name.endsWith("Tex"): name.setLen(name.len - 3)
          result.samplers.add SamplerInfo(name: name, slot: slot,
                                          stage: stage, cube: cube)
    i = close + 3
  # Storage buffers: `device const T *name [[buffer(N)]]` with
  # N >= 1 (SDL_GPU MSL order: uniform buffers first, then
  # storage buffers; [[buffer(0)]] is the uniform block).
  # glBinding follows the Vulkan convention the rest of rayndl
  # uses for rlBindShaderBuffer: fragment samplers take
  # bindings 0.. and storage follows, so [[buffer(1)]] with one
  # uniform block maps to binding 2 when two samplers precede
  # it. We record slot + 1, which matches the lights module
  # (2 samplers, storage at binding 2); the backend binds by
  # this index into boundStorageBuffers.
  i = 0
  while i < src.len:
    let j = src.find("[[buffer(", i)
    if j < 0: break
    let close = src.find(")]]", j)
    if close < 0: break
    var slot = 0
    try: slot = parseInt(src[j + 9 ..< close].strip())
    except ValueError: discard
    if slot >= 1:
      let before = src[max(0, j - 120) ..< j]
      if "device" in before:
        let nameParts = before.strip().splitWhitespace()
        var name = if nameParts.len > 0: nameParts[^1] else: ""
        name = name.strip(chars = {'*'})
        result.storage.add StorageInfo(blockName: name,
          instance: name, glBinding: slot + 1, readonly: true)
    i = close + 3
  if not fragment:
    i = 0
    while i < src.len:
      let j = src.find("[[attribute(", i)
      if j < 0: break
      let close = src.find(")]]", j)
      if close < 0: break
      var loc = -1
      try: loc = parseInt(src[j + 12 ..< close].strip())
      except ValueError: discard
      let before = src[0 ..< j].strip()
      let nameParts = before.splitWhitespace()
      if nameParts.len > 0:
        result.attribs.add (nameParts[^1], loc)
      i = close + 3

# ------------------------------------------------------ external compilers
type CompileResult = object
  code: string
  compilerFound: bool
  stderr: string

proc findGlslc(): string =
  let env = getEnv("RAYNDL_GLSLC")
  if env.len > 0 and fileExists(env): return env
  let inPath = findExe("glslc")
  if inPath.len > 0: return inPath
  let validator = findExe("glslangValidator")
  if validator.len > 0: return validator
  let home = getHomeDir()
  # walkDir instead of walkDirs(pattern): the latter uses POSIX glob(),
  # which Android's bionic does not provide.
  let ndkRoot = home / "android-sdk" / "ndk"
  if not dirExists(ndkRoot): return ""
  for kind, ndk in walkDir(ndkRoot):
    if kind notin {pcDir, pcLinkToDir}: continue
    for cand in [ndk / "shader-tools" / "linux-x86_64" / "glslc",
                 ndk / "shader-tools" / "darwin-x86_64" / "glslc"]:
      if fileExists(cand): return cand
  ""

proc compileWithGlslc(glsl450: string, fragment: bool): CompileResult =
  ## GLSL 450 -> SPIR-V via glslc/glslangValidator. Diagnostics
  ## distinguish "no compiler found" from "compilation failed";
  ## the compiler's stderr is returned, never swallowed.
  let compiler = findGlslc()
  if compiler.len == 0:
    return CompileResult(compilerFound: false)
  result.compilerFound = true
  let tmp = getTempDir() / ("rayndl_shader_" & $getCurrentProcessId())
  let srcPath = tmp & (if fragment: ".frag" else: ".vert")
  let outPath = tmp & (if fragment: ".frag.spv" else: ".vert.spv")
  writeFile(srcPath, glsl450)
  let stage = if fragment: "frag" else: "vert"
  let cmd = if compiler.endsWith("glslangValidator"):
              quoteShell(compiler) & " -V -S " & stage & " " &
              quoteShell(srcPath) & " -o " & quoteShell(outPath)
            else:
              quoteShell(compiler) & " -fshader-stage=" & stage & " " &
              quoteShell(srcPath) & " -o " & quoteShell(outPath)
  let (output, exitCode) = runCompiler(cmd)
  result.stderr = output.strip()
  if exitCode == 0 and fileExists(outPath):
    result.code = readFile(outPath)
  removeFile(srcPath)
  removeFile(outPath)

proc compileWithDxc(hlsl: string, fragment: bool): CompileResult =
  let env = getEnv("RAYNDL_DXC")
  let compiler = if env.len > 0 and fileExists(env): env
                 else: findExe("dxc")
  if compiler.len == 0:
    return CompileResult(compilerFound: false)
  result.compilerFound = true
  let tmp = getTempDir() / ("rayndl_shader_" & $getCurrentProcessId())
  let srcPath = tmp & ".hlsl"
  let outPath = tmp & ".dxil"
  writeFile(srcPath, hlsl)
  let profile = if fragment: "ps_6_0" else: "vs_6_0"
  let (output, exitCode) = runCompiler(quoteShell(compiler) & " -T " &
    profile & " -E main " & quoteShell(srcPath) & " -Fo " &
    quoteShell(outPath))
  result.stderr = output.strip()
  if exitCode == 0 and fileExists(outPath):
    result.code = readFile(outPath)
  removeFile(srcPath)
  removeFile(outPath)

proc reportCompileFailure(origin, stageName: string,
                          res: CompileResult, generated: string,
                          kind: string) =
  if not res.compilerFound:
    if kind == "SPIR-V":
      shaderError(origin & ": GLSL " & stageName &
        " shader on Vulkan needs SPIR-V. No glslc/glslangValidator" &
        " was found ($RAYNDL_GLSLC, PATH, ~/android-sdk NDK), and" &
        " rayndl does not vendor a GLSL compiler. Precompile at" &
        " build time (glslc shader.frag -o shader.spv; see" &
        " tools/build_shaders.sh) and load the .spv instead.")
    else:
      shaderError(origin & ": GLSL " & stageName &
        " shader on D3D12 needs an external dxc ($RAYNDL_DXC or" &
        " PATH) to compile the transpiled HLSL, or a .dxil file")
  else:
    shaderError(origin & ": " & kind & " compilation of the " &
      stageName & " shader failed" &
      (if res.stderr.len > 0: ":\n" & res.stderr else: "") &
      "\n--- generated source ---\n" & generated)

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
  storage: seq[StorageInfo]
  attribs: seq[VaryingInfo]
  attribMask: uint32
  actualAttribMask: uint32 ## reflected input locations only
                           ## (SPIR-V/MSL; 0 for GLSL/DXIL)
  kind: StageKind
  uniformSize: int
  ok: bool

proc buildStage(input: StageInput, fragment: bool,
                analyzed: GlslStage, hasAnalyzed: bool): BuiltStage =
  result.ok = true
  result.attribMask = 0b111'u32
  let kind = classify(input)
  result.kind = kind
  if kind == skDefault: return
  let formats = supportedShaderFormats()
  let stageName = if fragment: "fragment" else: "vertex"
  let stage = if fragment: 1 else: 0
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
    let reflected = reflectSpirv(code, fragment)
    if not reflected.ok:
      shaderError(input.origin & ": " & reflected.error)
      result.ok = false; return
    result.uniforms = reflected.uniforms
    result.samplers = reflected.samplers
    result.storage = reflected.storage
    for (aname, loc) in reflected.attribs:
      result.attribs.add VaryingInfo(name: aname, glslType: "vec4")
      if loc >= 0 and loc < 14: # 13 = instance tint
        result.attribMask = result.attribMask or (1'u32 shl loc)
        result.actualAttribMask =
          result.actualAttribMask or (1'u32 shl loc)
    result.uniformSize = layoutUniforms(result.uniforms,
                                        mslLayout = false)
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
    let reflected = reflectMsl(code, fragment)
    result.uniforms = reflected.uniforms
    result.samplers = reflected.samplers
    result.storage = reflected.storage
    for (aname, loc) in reflected.attribs:
      result.attribs.add VaryingInfo(name: aname, glslType: "vec4")
      if loc >= 0 and loc < 14: # 13 = instance tint
        result.attribMask = result.attribMask or (1'u32 shl loc)
        result.actualAttribMask =
          result.actualAttribMask or (1'u32 shl loc)
    result.uniformSize = layoutUniforms(result.uniforms,
                                        mslLayout = true)
  of skHlsl:
    if (formats and FMT_DXIL) == 0:
      shaderError(input.origin & ": HLSL " & stageName &
        " shader needs the D3D12 backend")
      result.ok = false; return
    let compiled = compileWithDxc(input.code, fragment)
    if compiled.code.len == 0:
      reportCompileFailure(input.origin, stageName, compiled,
                           input.code, "DXIL")
      result.ok = false; return
    code = compiled.code; format = FMT_DXIL
    result.uniformSize = 256
  of skGlsl:
    let st = if hasAnalyzed: analyzed
             else: analyzeGlsl(input.code, fragment)
    if st.error.len > 0:
      shaderError(input.origin & ": " & st.error)
      result.ok = false; return
    result.uniforms = st.uniforms
    result.samplers = st.samplers
    result.storage = st.storage
    result.attribs = st.attribs
    result.attribMask = attribMaskOf(st)
    if (formats and FMT_SPIRV) != 0:
      let glsl450 = generateGlsl450(st)
      let compiled = compileWithGlslc(glsl450, fragment)
      if compiled.code.len == 0:
        reportCompileFailure(input.origin, stageName, compiled,
                             glsl450, "SPIR-V")
        result.ok = false; return
      code = compiled.code
      format = FMT_SPIRV
      result.uniformSize = layoutUniforms(result.uniforms,
                                          mslLayout = false)
    elif (formats and FMT_MSL) != 0:
      code = generateMsl(st)
      if code.len == 0:
        result.ok = false; return
      format = FMT_MSL
      entrypoint = "main0"
      result.uniformSize = layoutUniforms(result.uniforms,
                                          mslLayout = true)
    elif (formats and FMT_DXIL) != 0:
      let hlsl = generateHlsl(st)
      if hlsl.len == 0:
        result.ok = false; return
      let compiled = compileWithDxc(hlsl, fragment)
      if compiled.code.len == 0:
        reportCompileFailure(input.origin, stageName, compiled,
                             hlsl, "DXIL")
        result.ok = false; return
      code = compiled.code
      format = FMT_DXIL
      result.uniformSize = layoutUniforms(result.uniforms,
                                          mslLayout = false)
    else:
      shaderError("no supported shader format on this backend")
      result.ok = false; return
  of skDefault:
    return
  var numSamplers = 0
  for s in result.samplers:
    if s.stage == stage:
      numSamplers = max(numSamplers, s.slot + 1)
  let numUniformBuffers = if result.uniformSize > 0: 1 else: 0
  result.gpuShader = createGpuShader(
    code.toOpenArrayByte(0, code.len - 1), format, fragment,
    numSamplers, numUniformBuffers, entrypoint, result.storage.len)
  if result.gpuShader == nil:
    shaderError(input.origin & ": SDL_CreateGPUShader failed for the " &
                stageName & " stage")
    result.ok = false

proc applyUniformDefaults(entry: ShaderEntry) =
  ## Declared initializers, colDiffuse = white, matrices = identity.
  inc entry.gpu.uniformVersion # snapshot cache invalidation
  for u in entry.uniforms:
    let data = if u.stage == 0: addr entry.gpu.vertUniformData
               else: addr entry.gpu.fragUniformData
    if data[].len == 0: continue
    var values = u.init
    if values.len == 0 and u.name in ["colDiffuse", "albedoColor",
                                      "difColor"]:
      values = @[1'f32, 1, 1, 1]
    if values.len == 0 and u.glslType == "mat4" and u.arrayLen <= 1:
      values = @[1'f32, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]
    if values.len == 0 and u.glslType == "mat3":
      values = @[1'f32, 0, 0, 0, 1, 0, 0, 0, 1]
    if values.len == 0: continue
    if isMatrixType(u.glslType):
      let cols = typeColumns(u.glslType)
      let rows = typeComponents(u.glslType) div cols
      for col in 0 ..< cols:
        for row in 0 ..< rows:
          let idx = col * rows + row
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

const MapSamplerNames: array[12, seq[string]] = [
  @["texture0", "albedoMap", "diffuseMap", "diffuseTexture"],
  @["texture1", "mraMap", "specularMap", "specularTexture",
    "metalnessMap"],
  @["texture2", "normalMap"],
  @["texture3", "roughnessMap"],
  @["texture4", "occlusionMap", "aoMap"],
  @["texture5", "emissiveMap", "emissionMap"],
  @["texture6", "heightMap"],
  @["texture7", "environmentMap", "cubemapMap"],
  @["texture8", "irradianceMap"],
  @["texture9", "prefilterMap"],
  @["texture10", "brdfMap"],
  @["texture11"]]

proc buildStaticVariant(entry: ShaderEntry, idx: int): bool =
  ## Lazily build one static-mesh variant (SV_* index) of a GLSL
  ## vertex shader (see module doc). Runs on the first DrawMesh /
  ## DrawModel / DrawMeshInstanced of an uploaded mesh under this
  ## shader that needs the variant; failure is remembered and the
  ## CPU batch path keeps being used for that combination.
  ## Skinned variants of a GLSL shader only exist when the shader
  ## declares boneMatrices itself (user GPU skinning): the variant
  ## then aliases the corresponding non-skinned variant, whose
  ## generated code already inputs the bone attributes the shader
  ## declared. Internal skinning (boneCount > 0) is only available
  ## through attachStaticVertexShaderVariant and the
  ## embedded default family.
  let gpu = entry.gpu
  if gpu.variants[idx].state != 0:
    return gpu.variants[idx].state == 1
  if not ready:
    return false # retry once the device is up
  gpu.variants[idx].state = 2 # until proven ready
  if not entry.hasVsStage:
    return false
  let st = entry.vsStage
  if idx >= SV_SKINNED:
    var declaresBones = false
    for u in st.uniforms:
      if u.name == "boneMatrices": declaresBones = true
    if not declaresBones:
      return false
    if not buildStaticVariant(entry, idx - SV_SKINNED):
      return false
    gpu.variants[idx] = gpu.variants[idx - SV_SKINNED]
    gpu.variants[idx].owns = false # alias, released via base
    return true
  let instanced = idx == SV_INSTANCED
  let formats = supportedShaderFormats()
  var code: string
  var format: uint32
  var entrypoint = "main"
  if (formats and FMT_SPIRV) != 0:
    let glsl450 = generateGlsl450(st, staticVariant = true,
                                  instancedVariant = instanced)
    let compiled = compileWithGlslc(glsl450, false)
    if compiled.code.len == 0:
      reportCompileFailure(entry.vsOrigin & " (static variant)",
                           "vertex", compiled, glsl450, "SPIR-V")
      return false
    code = compiled.code; format = FMT_SPIRV
  elif (formats and FMT_MSL) != 0:
    code = generateMsl(st, staticVariant = true,
                       instancedVariant = instanced)
    if code.len == 0: return false
    format = FMT_MSL; entrypoint = "main0"
  elif (formats and FMT_DXIL) != 0:
    let hlsl = generateHlsl(st, staticVariant = true,
                            instancedVariant = instanced)
    if hlsl.len == 0: return false
    let compiled = compileWithDxc(hlsl, false)
    if compiled.code.len == 0:
      reportCompileFailure(entry.vsOrigin & " (static variant)",
                           "vertex", compiled, hlsl, "DXIL")
      return false
    code = compiled.code; format = FMT_DXIL
  else:
    return false
  let handle = createGpuShader(
    code.toOpenArrayByte(0, code.len - 1), format, false,
    gpu.vertSamplers, if gpu.vertUniformSize > 0: 1 else: 0,
    entrypoint, st.storage.len)
  if handle == nil:
    shaderError(entry.vsOrigin &
      " (static variant): SDL_CreateGPUShader failed; " &
      "static meshes keep the CPU path under this shader")
    return false
  gpu.variants[idx].shader = handle
  gpu.variants[idx].owns = true
  gpu.variants[idx].attribMask =
    (attribMaskOf(st) or (1'u32 shl 4) or
     (if instanced: 0b1111'u32 shl 9 else: 0'u32)) and
    not ((1'u32 shl 0) or
         (if instanced: 0'u32 else: 0b1111'u32 shl 9))
  gpu.variants[idx].state = 1
  true

proc attachStaticVertexShaderVariant*(shader: Shader, vsCode: string,
                                      instanced: bool = false,
                                      skinned: bool = false): bool =
  ## rayndl extension (not raylib): register a dedicated
  ## static-mesh vertex shader variant for a shader whose main
  ## vertex stage cannot draw from the persistent static buffers
  ## (e.g. it inputs the clip position at location 0, like
  ## some lighting model shaders). vsCode is a precompiled SPIR-V/MSL
  ## vertex stage with the same sampler count as the shader's
  ## vertex stage, computing gl_Position itself (typically
  ## mvp * model position). Variants:
  ## - static (default): inputs only locations 1..8 (color, uv,
  ##   uv2, model position, normal, tangent, bone ids/weights;
  ##   normals/tangents arrive normalized in snorm8 steps, bone
  ##   ids/weights as unorm8) and the same uniform block layout
  ##   as the main vertex stage.
  ## - instanced: additionally inputs the instance matrix columns
  ##   at locations 9..12 (at least one of them; the draw is one
  ##   indexed instanced draw, mvp = proj*view, matModel =
  ##   identity, as in raylib's DrawMeshInstanced).
  ## - skinned: inputs bone ids/weights (7/8) and declares a
  ##   `boneMatrices[N]` mat4 array appended at the end of the
  ##   vertex uniform block; the backend pushes the mesh bone
  ##   matrices there per draw (zero-padded to N), so the shader
  ##   skins internally and animated meshes qualify for the
  ##   static path without declaring boneMatrices in the main
  ##   stage. Meshes with more than N bones keep CPU skinning.
  ## Returns false (CPU path kept for that combination) when the
  ## stage does not qualify.
  if shader.id notin registry or vsCode.len == 0 or not ready:
    return false
  let entry = registry[shader.id]
  let built = buildStage(StageInput(code: vsCode,
                                    origin: "<static variant>"),
                         false, GlslStage(), false)
  if not built.ok or built.gpuShader == nil:
    return false
  let gpu = entry.gpu
  var samplers = 0
  for smp in built.samplers:
    if smp.stage == 0: samplers = max(samplers, smp.slot + 1)
  let mask = built.actualAttribMask
  var boneCount = 0
  for u in built.uniforms:
    if u.name == "boneMatrices":
      boneCount = max(u.arrayLen, 1)
  let boneOffset = (gpu.vertUniformSize + 15) div 16 * 16
  let uniformOk = if skinned:
                    boneCount > 0 and
                    built.uniformSize ==
                      boneOffset + boneCount * 64
                  else:
                    built.uniformSize == gpu.vertUniformSize
  # Locations 1..13: 13 is the instance tint attribute, only
  # meaningful on the instanced variant (lights lit shader).
  let inputsOk = (mask and not 0b11111111111110'u32) == 0 and
    (instanced or (mask and (1'u32 shl 13)) == 0) and
    (instanced or (mask and (0b1111'u32 shl 9)) == 0) and
    (not instanced or (mask and (0b1111'u32 shl 9)) != 0) and
    (not skinned or (mask and 0b110000000'u32) == 0b110000000'u32)
  if built.kind notin {skSpirv, skMsl} or not inputsOk or
     not uniformOk or samplers != gpu.vertSamplers or
     built.storage.len != gpu.vertStorageGlBindings.len:
    shaderError("attachStaticVertexShaderVariant: stage does not " &
      "match the shader's vertex uniforms/samplers or inputs " &
      "locations outside the variant layout; static meshes keep " &
      "the CPU path for this combination")
    releaseGpuShader(built.gpuShader)
    return false
  let idx = (if instanced: SV_INSTANCED else: 0) +
            (if skinned: SV_SKINNED else: 0)
  # Pipelines cached for this shader may reference the old
  # variant handle; drop them before releasing it.
  releaseShaderPipelines(shader.id)
  if gpu.variants[idx].owns and gpu.variants[idx].shader != nil:
    # A skinned alias variant may point at the handle being
    # replaced; invalidate it instead of leaving it dangling.
    let aliasIdx = idx + SV_SKINNED
    if idx < SV_SKINNED and not gpu.variants[aliasIdx].owns and
       gpu.variants[aliasIdx].shader == gpu.variants[idx].shader:
      gpu.variants[aliasIdx] = StaticVariant(state: 2)
    releaseGpuShader(gpu.variants[idx].shader)
  gpu.variants[idx] = StaticVariant(
    shader: built.gpuShader, owns: true, state: 1,
    attribMask: if mask != 0: mask else: 0b110'u32,
    boneOffset: if skinned: boneOffset else: 0,
    boneCount: if skinned: boneCount else: 0)
  true

proc attachStaticVertexShader*(shader: Shader, vsCode: string): bool =
  ## Static (non-instanced, non-skinned) variant; see
  ## attachStaticVertexShaderVariant.
  attachStaticVertexShaderVariant(shader, vsCode)

proc loadShaderInternal(vs, fs: StageInput): Shader =
  if not ready:
    shaderError("LoadShader before InitWindow")
    return failedShader()
  # Analyze GLSL stages first so custom varyings can be matched
  # across stages (a fragment input the vertex shader does not
  # write still needs a vertex output, zero-filled).
  var vsGlsl, fsGlsl: GlslStage
  var hasVsGlsl, hasFsGlsl = false
  if classify(vs) == skGlsl:
    vsGlsl = analyzeGlsl(vs.code, false)
    hasVsGlsl = vsGlsl.error.len == 0
  if classify(fs) == skGlsl:
    fsGlsl = analyzeGlsl(fs.code, true)
    hasFsGlsl = fsGlsl.error.len == 0
  if hasVsGlsl and hasFsGlsl:
    var io = customVaryings(vsGlsl)
    var ioNames: seq[string]
    for v in io: ioNames.add v.name
    for v in customVaryings(fsGlsl):
      if v.name notin ioNames:
        io.add v
        ioNames.add v.name
    vsGlsl.ioVaryings = io
    fsGlsl.ioVaryings = io
  elif hasFsGlsl:
    # Default vertex shader writes color+uv only: custom inputs
    # the body actually reads cannot be satisfied; unused ones
    # (color_mix.fs's vertexPos) become zero locals.
    for v in customVaryings(fsGlsl):
      if containsWord(fsGlsl.body, v.name):
        shaderError(fs.origin & ": fragment input " & v.name &
          " needs a custom vertex shader that writes it")
        return failedShader()
      fsGlsl.droppedVaryings.add v.name
    fsGlsl.ioVaryings = customVaryings(fsGlsl)
  elif hasVsGlsl:
    vsGlsl.ioVaryings = customVaryings(vsGlsl)
  if hasVsGlsl:
    # Internal uniforms for the static-mesh variant (see module
    # doc): appended last so existing offsets do not move. The
    # main vertex shader declares but does not use them.
    var hasMvp, hasMatModel, usesInstance = false
    for u in vsGlsl.uniforms:
      if u.name == "mvp": hasMvp = true
      if u.name == "matModel": hasMatModel = true
    for a in vsGlsl.attribs:
      if a.name == "instanceTransform": usesInstance = true
    if not hasMvp:
      vsGlsl.uniforms.add UniformInfo(name: "rayndlStaticMvp",
        blockName: "rayndlStaticMvp", glslType: "mat4", stage: 0)
    if usesInstance and not hasMatModel:
      vsGlsl.uniforms.add UniformInfo(name: "rayndlStaticModel",
        blockName: "rayndlStaticModel", glslType: "mat4", stage: 0)
  let builtVs = buildStage(vs, false, vsGlsl, hasVsGlsl)
  if not builtVs.ok: return failedShader()
  let builtFs = buildStage(fs, true, fsGlsl, hasFsGlsl)
  if not builtFs.ok:
    releaseGpuShader(builtVs.gpuShader)
    return failedShader()
  let gpu = CustomShader(
    id: nextShaderId,
    vertShader: builtVs.gpuShader,
    fragShader: builtFs.gpuShader,
    attribMask: builtVs.attribMask,
    vertUniformSize: builtVs.uniformSize,
    fragUniformSize: builtFs.uniformSize,
    vertUniformData: newSeq[uint8](builtVs.uniformSize),
    fragUniformData: newSeq[uint8](builtFs.uniformSize),
    valid: true)
  inc nextShaderId
  for s in builtVs.samplers & builtFs.samplers:
    if s.stage == 0:
      gpu.vertSamplers = max(gpu.vertSamplers, s.slot + 1)
      if s.cube:
        gpu.vertCubeMask = gpu.vertCubeMask or (1'u32 shl s.slot)
    else:
      gpu.fragSamplers = max(gpu.fragSamplers, s.slot + 1)
      if s.cube:
        gpu.fragCubeMask = gpu.fragCubeMask or (1'u32 shl s.slot)
      while gpu.fragSamplerSlots.len <= s.slot:
        gpu.fragSamplerSlots.add -1
      gpu.fragSamplerSlots[s.slot] = s.slot
  for i in 0 ..< 12: gpu.mapSlots[i] = -1
  for mapType in 0 ..< 12:
    for s in builtFs.samplers:
      if s.name in MapSamplerNames[mapType]:
        gpu.mapSlots[mapType] = s.slot
        break
  for sb in builtVs.storage:
    gpu.vertStorageGlBindings.add sb.glBinding
  for sb in builtFs.storage:
    gpu.fragStorageGlBindings.add sb.glBinding
  let entry = ShaderEntry(gpu: gpu,
    uniforms: builtVs.uniforms & builtFs.uniforms,
    samplers: builtVs.samplers & builtFs.samplers,
    attribs: {"vertexPosition": 0, "vertexColor": 1,
              "vertexTexCoord": 2}.toTable,
    vsStage: vsGlsl, hasVsStage: hasVsGlsl, vsOrigin: vs.origin)
  for a in builtVs.attribs:
    let loc = attribLocation(a.name)
    if loc >= 0:
      entry.attribs[a.name] = loc
  for u in entry.uniforms:
    let kind = case u.name
      of "mvp", "rayndlStaticMvp": 0
      of "matModel", "rayndlStaticModel": 1
      of "matNormal": 2
      of "matView": 3
      of "matProjection": 4
      of "colDiffuse", "albedoColor", "difColor": 5
      of "boneMatrices": 6
      else: -1
    if kind >= 0:
      gpu.autoUniforms.add AutoUniform(kind: kind, stage: u.stage,
        offset: u.offset, count: max(u.arrayLen, 1),
        # Internal static-variant uniforms: mesh draws feed them,
        # generic draws must not overwrite them (unused there).
        manual: u.name in ["rayndlStaticMvp", "rayndlStaticModel"])
  applyUniformDefaults(entry)
  # Static-mesh variant readiness (see module doc): a GLSL vertex
  # stage builds its variant lazily on first static mesh draw; a
  # precompiled SPIR-V/MSL stage whose inputs fit the static
  # layouts (no clip position, bone ids or instance columns) is
  # itself static-capable; anything else stays on the CPU path.
  if hasVsGlsl:
    gpu.ensureVariant = proc(sh: CustomShader, idx: int): bool =
      buildStaticVariant(entry, idx)
  elif builtVs.gpuShader != nil and
       builtVs.kind in {skSpirv, skMsl} and
       (builtVs.actualAttribMask and
        not 0b111111110'u32) == 0:
    # The main stage itself is the static variant; other
    # combinations stay unavailable unless attached explicitly.
    gpu.variants[SV_STATIC] = StaticVariant(
      shader: builtVs.gpuShader, owns: false, state: 1,
      attribMask: if builtVs.actualAttribMask != 0:
                    builtVs.actualAttribMask
                  else: 0b110'u32)
    for idx in [SV_INSTANCED, SV_SKINNED, SV_INSTANCED_SKINNED]:
      gpu.variants[idx].state = 2
  registry[gpu.id] = entry
  shaderById[gpu.id] = gpu
  result = Shader(id: gpu.id, locs: newSeq[int](RL_MAX_SHADER_LOCATIONS))
  for i in 0 ..< result.locs.len: result.locs[i] = -1
  result.locs[SHADER_LOC_VERTEX_POSITION.ord] = 0
  result.locs[SHADER_LOC_VERTEX_TEXCOORD01.ord] = 2
  result.locs[SHADER_LOC_VERTEX_COLOR.ord] = 1
  if "vertexTexCoord2" in entry.attribs:
    result.locs[SHADER_LOC_VERTEX_TEXCOORD02.ord] = 3
  if "vertexNormal" in entry.attribs:
    result.locs[SHADER_LOC_VERTEX_NORMAL.ord] = 5
  if "vertexTangent" in entry.attribs:
    result.locs[SHADER_LOC_VERTEX_TANGENT.ord] = 6
  if "vertexBoneIds" in entry.attribs:
    result.locs[SHADER_LOC_VERTEX_BONEIDS.ord] = 7
  if "vertexBoneWeights" in entry.attribs:
    result.locs[SHADER_LOC_VERTEX_BONEWEIGHTS.ord] = 8
  proc findLoc(name: string): int =
    for i, u in entry.uniforms:
      if u.name == name: return LocBase + i * 256
    for i, s in entry.samplers:
      if s.name == name: return LocBase + SamplerLocOffset + i
    -1
  result.locs[SHADER_LOC_MATRIX_MVP.ord] = findLoc("mvp")
  result.locs[SHADER_LOC_MATRIX_VIEW.ord] = findLoc("matView")
  result.locs[SHADER_LOC_MATRIX_PROJECTION.ord] =
    findLoc("matProjection")
  result.locs[SHADER_LOC_MATRIX_MODEL.ord] =
    if "instanceTransform" in entry.attribs: 9
    else: findLoc("matModel")
  result.locs[SHADER_LOC_MATRIX_NORMAL.ord] = findLoc("matNormal")
  result.locs[SHADER_LOC_VECTOR_VIEW.ord] =
    max(findLoc("viewPos"), findLoc("viewPosition"))
  result.locs[SHADER_LOC_COLOR_DIFFUSE.ord] = findLoc("colDiffuse")
  result.locs[SHADER_LOC_COLOR_SPECULAR.ord] = findLoc("colSpecular")
  result.locs[SHADER_LOC_COLOR_AMBIENT.ord] = findLoc("colAmbient")
  for mapType in 0 ..< 12:
    for name in MapSamplerNames[mapType]:
      let loc = findLoc(name)
      if loc >= 0:
        result.locs[SHADER_LOC_MAP_ALBEDO.ord + mapType] = loc
        break
  result.locs[SHADER_LOC_BONE_MATRICES.ord] = findLoc("boneMatrices")

# -------------------------------------------------------------- public API
proc LoadShader*(vsFileName, fsFileName: string): Shader =
  ## Load shader from files ("" = default stage) and bind default
  ## locations. Accepts .spv/.msl/.dxil binaries and GLSL/HLSL/MSL
  ## source; see the module header for formats and conventions.
  ## A missing file logs a warning and selects the default stage,
  ## as raylib does. A shader that fails to compile returns id 0
  ## with locs still allocated (all -1), like raylib's default
  ## shader, so shader.locs[...] never crashes.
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
  shaderById.del(shader.id)
  if activeShader == entry.gpu:
    activeShader = nil
  shaderStack.keepItIf(it != entry.gpu)
  entry.gpu.valid = false
  releaseShaderPipelines(shader.id)
  releaseGpuShader(entry.gpu.vertShader)
  releaseGpuShader(entry.gpu.fragShader)
  for idx in 0 .. 3:
    if entry.gpu.variants[idx].owns:
      releaseGpuShader(entry.gpu.variants[idx].shader)
    entry.gpu.variants[idx] = StaticVariant(state: 2)
  entry.gpu.vertShader = nil
  entry.gpu.fragShader = nil
  entry.gpu.ensureVariant = nil

proc UnloadShader*(shader: Shader) =
  ## Unload shader from GPU memory.
  unloadShaderImpl(shader)

proc UnloadShader*(shader: var Shader) =
  unloadShaderImpl(shader)
  shader.id = 0
  shader.locs = newSeq[int](RL_MAX_SHADER_LOCATIONS)
  for i in 0 ..< shader.locs.len: shader.locs[i] = -1

proc GetShaderLocation*(shader: Shader, uniformName: string): int =
  ## Location of a uniform or sampler by name, -1 if absent. The
  ## value is opaque: pass it (or shader.locs[...]) to
  ## SetShaderValue*. Struct fields work with their GLSL names
  ## ("lights[0].position", "lights[0]", "lights"), as do array
  ## elements ("palette[2]").
  if shader.id notin registry: return -1
  let entry = registry[shader.id]
  for i, u in entry.uniforms:
    if u.name == uniformName: return LocBase + i * 256
  for i, s in entry.samplers:
    if s.name == uniformName: return LocBase + SamplerLocOffset + i
  let bracket = uniformName.find('[')
  if bracket > 0 and uniformName.endsWith(']'):
    let base = uniformName[0 ..< bracket]
    var elem = -1
    try: elem = parseInt(uniformName[bracket + 1 ..< uniformName.len - 1])
    except ValueError: discard
    if elem >= 0:
      for i, u in entry.uniforms:
        if u.name == base: return LocBase + i * 256 + elem
      # Struct array element without field: lights[0] -> first field
      for i, u in entry.uniforms:
        if u.name.startsWith(uniformName & "."):
          return LocBase + i * 256
  for i, u in entry.uniforms:
    if u.name.startsWith(uniformName & "[") or
       u.name.startsWith(uniformName & "."):
      return LocBase + i * 256
  -1

proc GetShaderLocationAttrib*(shader: Shader, attribName: string): int =
  ## Vertex attribute location: vertexPosition 0, vertexColor 1,
  ## vertexTexCoord 2, vertexTexCoord2 3, vertexNormal 5,
  ## vertexTangent 6, vertexBoneIds 7, vertexBoneWeights 8,
  ## instanceTransform 9 (the batcher's fixed layout); -1 if the
  ## shader does not declare it.
  if shader.id notin registry: return -1
  registry[shader.id].attribs.getOrDefault(attribName, -1)

proc resolveLoc(shader: Shader, locIndex: int): int =
  ## Accepts a GetShaderLocation result or a ShaderLocationIndex.
  if locIndex >= LocBase: locIndex
  elif locIndex >= 0 and locIndex < shader.locs.len:
    shader.locs[locIndex]
  else: -1

proc uniformAt(shader: Shader, locIndex: int):
    tuple[entry: ShaderEntry, uniform: UniformInfo, element: int,
          ok: bool] =
  if shader.id notin registry: return
  let loc = resolveLoc(shader, locIndex)
  if loc < LocBase or loc >= LocBase + SamplerLocOffset: return
  let entry = registry[shader.id]
  let idx = (loc - LocBase) div 256
  let element = (loc - LocBase) mod 256
  if idx < 0 or idx >= entry.uniforms.len: return
  (entry, entry.uniforms[idx], element, true)

proc markAutoManual(entry: ShaderEntry, u: UniformInfo) =
  ## A user SetShaderValue on an auto uniform (mvp, matView, ...)
  ## wins over the backend's automatic patching on generic draws.
  for au in entry.gpu.autoUniforms.mitems:
    if au.stage == u.stage and au.offset == u.offset:
      au.manual = true

proc writeUniform(entry: ShaderEntry, u: UniformInfo, element: int,
                  value: pointer, byteCount, count: int) =
  let data = if u.stage == 0: addr entry.gpu.vertUniformData
             else: addr entry.gpu.fragUniformData
  if data[].len == 0 or value == nil: return
  inc entry.gpu.uniformVersion # snapshot cache invalidation
  markAutoManual(entry, u)
  let stride = if u.arrayLen > 1 or u.blockArrayLen > 1 or count > 1:
                 max(u.arrayStride, 16)
               else: byteCount
  let elements = min(count, max(u.arrayLen, 1) - element)
  for i in 0 ..< elements:
    let dstOff = u.offset + (element + i) * stride
    let srcOff = i * byteCount
    let n = min(byteCount, data[].len - dstOff)
    if n > 0:
      copyMem(addr data[][dstOff],
              cast[pointer](cast[uint](value) + srcOff.uint), n)

proc uniformTypeSize(uniformType: int): int =
  case uniformType
  of SHADER_UNIFORM_FLOAT.ord, SHADER_UNIFORM_INT.ord,
     SHADER_UNIFORM_SAMPLER2D.ord: 4
  of SHADER_UNIFORM_VEC2.ord, SHADER_UNIFORM_IVEC2.ord: 8
  of SHADER_UNIFORM_VEC3.ord, SHADER_UNIFORM_IVEC3.ord: 12
  of SHADER_UNIFORM_VEC4.ord, SHADER_UNIFORM_IVEC4.ord: 16
  else: 0

proc bindSamplerUnit(entry: ShaderEntry, samplerIdx, unit: int) =
  ## raylib SetShaderValue(samplerLoc, &unit, INT): binds the
  ## texture currently on that rlgl texture unit.
  if samplerIdx < 0 or samplerIdx >= entry.samplers.len: return
  if unit < 0 or unit >= externalTexSlots.len: return
  let ext = externalTexSlots[unit]
  if ext.tex == nil: return
  let s = entry.samplers[samplerIdx]
  entry.gpu.extraTextures.keepItIf(
    not (it.slot == s.slot and it.vertex == (s.stage == 0)))
  entry.gpu.extraTextures.add ShaderTexBinding(slot: s.slot,
    vertex: s.stage == 0, tex: ext.tex, sampler: ext.sampler)

proc SetShaderValue*(shader: Shader, locIndex: int, value: pointer,
                     uniformType: int) =
  ## Set one uniform value (value points to float/int/vec data).
  ## With a sampler location and SHADER_UNIFORM_INT, value points
  ## to a texture unit number, as in raylib.
  if value == nil: return
  let loc = resolveLoc(shader, locIndex)
  if loc >= LocBase + SamplerLocOffset:
    if uniformType == SHADER_UNIFORM_INT.ord and
       shader.id in registry:
      bindSamplerUnit(registry[shader.id], loc - LocBase - SamplerLocOffset,
                      cast[ptr int32](value)[].int)
    return
  let (entry, u, element, ok) = uniformAt(shader, locIndex)
  if not ok: return
  let size = uniformTypeSize(uniformType)
  if size > 0: writeUniform(entry, u, element, value, size, 1)

proc SetShaderValue*(shader: Shader, locIndex: int, value: pointer,
                     uniformType: ShaderUniformDataType) =
  SetShaderValue(shader, locIndex, value, uniformType.ord)

proc SetShaderValueV*(shader: Shader, locIndex: int, value: pointer,
                      uniformType, count: int) =
  ## Set an array of uniform values (std140 element stride).
  let (entry, u, element, ok) = uniformAt(shader, locIndex)
  if not ok or count <= 0: return
  let size = uniformTypeSize(uniformType)
  if size > 0: writeUniform(entry, u, element, value, size, count)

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
  let (entry, u, element, ok) = uniformAt(shader, locIndex)
  if not ok: return
  let data = if u.stage == 0: addr entry.gpu.vertUniformData
             else: addr entry.gpu.fragUniformData
  if data[].len == 0: return
  inc entry.gpu.uniformVersion # snapshot cache invalidation
  markAutoManual(entry, u)
  var m = mat
  # Matrix fields are stored column-major (m0,m4,m8,m12,m1,...), so
  # the object memory is already the std140 column layout.
  let off = u.offset + element * max(u.arrayStride, 64)
  let n = min(64, data[].len - off)
  if n > 0: copyMem(addr data[][off], addr m, n)

proc SetShaderValueTexture*(shader: Shader, locIndex: int,
                            texture: Texture2D) =
  ## Bind a texture to a sampler uniform. Slot 0 (texture0) is
  ## normally the texture being drawn; setting it pins that slot.
  if shader.id notin registry: return
  let loc = resolveLoc(shader, locIndex)
  let entry = registry[shader.id]
  let idx = loc - LocBase - SamplerLocOffset
  if idx < 0 or idx >= entry.samplers.len: return
  let s = entry.samplers[idx]
  let vertex = s.stage == 0
  entry.gpu.extraTextures.keepItIf(
    not (it.slot == s.slot and it.vertex == vertex))
  let texture = resolveTexture(texture)
  if texture.internalTex != nil:
    entry.gpu.extraTextures.add ShaderTexBinding(slot: s.slot,
      vertex: vertex, tex: texture.internalTex,
      sampler: texture.internalSampler)
    if vertex:
      entry.gpu.vertSamplers = max(entry.gpu.vertSamplers, s.slot + 1)
    elif s.slot >= entry.gpu.fragSamplers:
      entry.gpu.fragSamplers = s.slot + 1

proc BeginShaderMode*(shader: Shader) =
  ## Begin custom shader drawing. Nesting is allowed (raylib
  ## replaces; rayndl stacks, EndShaderMode restores the previous).
  ## An invalid shader (failed load, id 0) draws with the default
  ## shader without per-frame log spam.
  shaderStack.add activeShader
  if shader.id in registry:
    activeShader = registry[shader.id].gpu
  else:
    if shader.id != 0:
      logMsg("BeginShaderMode: invalid shader, using default")
    activeShader = nil

proc EndShaderMode*() =
  ## End custom shader drawing (back to the previous/default shader).
  if shaderStack.len > 0:
    activeShader = shaderStack[^1]
    shaderStack.setLen(shaderStack.len - 1)
  else:
    activeShader = nil
