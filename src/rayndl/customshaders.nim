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
## - WGSL source (`.wgsl`, or `@vertex`/`@fragment`/`@group` +
##   `@binding` markers): WebGPU. Entrypoint `main`, following the
##   SDL_GPU binding convention: vertex samplers/storage in
##   `@group(0)`, vertex uniforms in `@group(1)`, fragment
##   samplers/storage in `@group(2)`, fragment uniforms in
##   `@group(3)`. Within the sampler group, sampled textures and
##   their associated samplers interleave in slot order (texture
##   slot N at binding 2N, its sampler at binding 2N+1), storage
##   buffers follow at consecutive bindings, and the uniform block
##   is `@binding(0)` of its group: one `var<uniform>` struct whose
##   fields GetShaderLocation finds by name (nested struct and
##   array fields included, laid out with WGSL uniform alignment,
##   which matches the std140 layout used for SPIR-V). A sampler
##   pair is named after its texture variable (a trailing `Tex`
##   and the sampler variable's `Sampler`/`Smp` suffix are
##   stripped, so `shadowMapTex` + `shadowMap` and `shadowMap` +
##   `shadowMapSampler` both answer to "shadowMap"). Vertex inputs
##   carry `@location` 0..13 as in the SPIR-V convention above.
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
## - WebGPU: GLSL -> WGSL source, compiled by SDL at runtime (no
##   external compiler, so this also covers static-mesh variants
##   and attachStaticVertexShaderVariant stages in WGSL). The
##   WGSL generator covers the subset below plus storage buffers;
##   constructs WGSL cannot express (out/inout helper parameters,
##   do-while, switch fallthrough, gl_PrimitiveID, textureProj/
##   textureGrad/textureOffset, outerProduct/frexp,
##   isnan/isinf, chained or in-expression assignment, ++/-- as an
##   expression) log a clear error and fail the load instead of
##   misrendering. Ternary expressions become select() (both
##   branches evaluate), gl_PointSize is ignored with a logged
##   warning (WebGPU points are 1px), and implicit int->float
##   conversions of non-constant values are not inserted (an int
##   uniform multiplied into a float expression needs float()).
##   Sampler helper parameters, inverse(mat2/3/4) and #if/#ifdef
##   in the body are handled.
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
## bound from rlBindShaderBuffer by binding index; Vulkan and
## WebGPU — Metal/D3D12 log a clear error), varyings
## fragTexCoord/fragColor plus custom varyings matched by name
## across stages (a fragment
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
## variant on desktop, none on Metal/WebGPU): same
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
## mvp/matModel on mesh draws. A precompiled SPIR-V/MSL/WGSL
## vertex shader whose reflected inputs stay within locations 1..8 (no
## clip position at 0, no instance columns at 9..12) is itself
## static-capable for single draws and needs no variant;
## attachStaticVertexShaderVariant registers dedicated
## static/instanced/skinned variants for shaders whose main
## vertex stage is not (lighting shaders do this, including internal
## skinning through a boneMatrices array appended to the uniform
## block; WGSL stages qualify the same way as SPIR-V/MSL).
## Everything else — DXIL/HLSL binaries, exotic
## attributes, a variant that fails to compile — keeps the CPU
## batch path, as do wires/points, VR and dynamic meshes. Note
## gl_VertexID in the static variants is the mesh index (indexed
## draw), not the expanded-vertex counter of the CPU path, and
## gl_InstanceID is the real instance index on the instanced
## variant (the CPU path always reported 0).

import std/[algorithm, os, sequtils, strutils, tables]
# External shader compilers run as child processes on desktop. On
# Android there is no glslc/dxc to run (and osproc's posix_spawn is
# unavailable in bionic before API 28), and on the web
# (emscripten) there are no child processes at all, so compilation
# reports "compiler not found" and callers fall back to embedded
# shaders (GLSL goes to WGSL there, which needs no compiler).
when defined(android) or defined(emscripten):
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
  StageKind = enum skDefault, skSpirv, skMsl, skDxil, skHlsl, skGlsl,
                   skWgsl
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
  FMT_WGSL = 1'u32 shl 6 # SDL 3.6 WebGPU (backend GPU_SHADERFORMAT_WGSL)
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

proc wgslType(t: string): string =
  case t
  of "float": "f32"
  of "int": "i32"
  of "uint": "u32"
  of "vec2": "vec2f"
  of "vec3": "vec3f"
  of "vec4": "vec4f"
  of "ivec2": "vec2i"
  of "ivec3": "vec3i"
  of "ivec4": "vec4i"
  of "uvec2": "vec2u"
  of "uvec3": "vec3u"
  of "uvec4": "vec4u"
  of "bvec2": "vec2<bool>"
  of "bvec3": "vec3<bool>"
  of "bvec4": "vec4<bool>"
  of "mat2", "mat2x2": "mat2x2f"
  of "mat3", "mat3x3": "mat3x3f"
  of "mat4", "mat4x4": "mat4x4f"
  else: t

proc blockType(t: string, lang: int): string =
  ## Type spelling inside the uniform block. lang: 0 GLSL450,
  ## 1 MSL, 2 HLSL, 3 WGSL. bool/bvec become int/ivec outside GLSL
  ## (their MSL/HLSL block layout is not 4 bytes per component,
  ## and bool is not host-shareable in WGSL); accesses are
  ## rewritten with a != 0 comparison where needed.
  case lang
  of 0: t
  of 1:
    case t
    of "bool": "int"
    of "bvec2": "int2"
    of "bvec3": "int3"
    of "bvec4": "int4"
    else: mslType(t)
  of 3:
    case t
    of "bool": "i32"
    of "bvec2": "vec2i"
    of "bvec3": "vec3i"
    of "bvec4": "vec4i"
    else: wgslType(t)
  else:
    case t
    of "bool": "int"
    of "bvec2": "int2"
    of "bvec3": "int3"
    of "bvec4": "int4"
    else: hlslType(t)

proc layoutUniforms(uniforms: var seq[UniformInfo],
                    mslLayout: bool): int =
  ## Assigns offsets. std140 for SPIR-V/HLSL cbuffer; WGSL uniform
  ## layout is the same for the types here (scalar align 4, vec2
  ## 8, vec3 align 16/size 12, vec4/mat columns 16, array stride
  ## rounded up to 16), so generated WGSL blocks reuse it. MSL
  ## struct layout differs for vec3 (16 bytes, 16-aligned).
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
type TargetLang = enum tlGlsl450, tlMsl, tlHlsl, tlWgsl

proc langIndex(lang: TargetLang): int =
  case lang
  of tlGlsl450: 0
  of tlMsl: 1
  of tlHlsl: 2
  of tlWgsl: 3

var wgslGenError: string
  ## Set by the WGSL transform helpers when the GLSL stage uses a
  ## construct WGSL cannot express; generateWgsl resets it on
  ## entry, logs it and returns "" (load fails / CPU path kept)
  ## instead of emitting WGSL that would misrender or not compile
  ## for an opaque reason. Shader loading is single-threaded.

proc uniformPrefix(lang: TargetLang): string =
  ## WGSL uniform struct fields carry a u_ prefix so a uniform
  ## named like a WGSL keyword (sample, filter, ...) stays legal.
  case lang
  of tlHlsl: ""
  of tlWgsl: "rayndlU.u_"
  else: "rayndlU."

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
      if lang == tlWgsl:
        if args.len > 2 and not st.fragment:
          wgslGenError = "texture() with a bias argument is " &
            "fragment-only; use textureLod in the vertex shader"
        if args.len > 2:
          outStr.add "textureSampleBias(" & samplerName & "Tex, " &
                     samplerName & "Smp, " & uv & ", " &
                     args[2].strip() & ")"
        elif st.fragment:
          outStr.add "textureSample(" & samplerName & "Tex, " &
                     samplerName & "Smp, " & uv & ")"
        else:
          # WGSL textureSample is fragment-only (implicit lod).
          outStr.add "textureSampleLevel(" & samplerName & "Tex, " &
                     samplerName & "Smp, " & uv & ", 0.0)"
      elif lang == tlMsl:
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
        if lang == tlWgsl:
          outStr.add "textureSampleLevel(" & samplerName & "Tex, " &
                     samplerName & "Smp, " & uv & ", " & lod & ")"
        elif lang == tlMsl:
          outStr.add samplerName & "Tex.sample(" & samplerName &
                     "Smp, " & uv & ", level(" & lod & "))"
        else:
          outStr.add samplerName & "Tex.SampleLevel(" & samplerName &
                     "Smp, " & uv & ", " & lod & ")"
      of "texelFetch":
        let coord = if args.len > 1: args[1].strip() else: "ivec2(0)"
        let lod = if args.len > 2: args[2].strip() else: "0"
        if lang == tlWgsl:
          outStr.add "textureLoad(" & samplerName & "Tex, " &
                     coord & ", " & lod & ")"
        elif lang == tlMsl:
          outStr.add samplerName & "Tex.read(uint2(" & coord &
                     "), " & lod & ")"
        else:
          outStr.add samplerName & "Tex.Load(int3(" & coord &
                     ", " & lod & "))"
      else: # textureSize
        if lang == tlWgsl:
          var cube = false
          for s in st.samplers:
            if s.name == samplerName: cube = s.cube
          if args.len > 1 and cube and
             args[1].strip() notin ["0", "0.0"]:
            wgslGenError = "textureSize with a lod argument on a " &
              "samplerCube has no WGSL equivalent"
          outStr.add "vec2i(textureDimensions(" & samplerName &
                     "Tex" &
                     (if args.len > 1 and not cube:
                        ", " & args[1].strip() else: "") & "))"
        elif lang == tlMsl:
          outStr.add "int2(" & samplerName & "Tex.get_width(), " &
                     samplerName & "Tex.get_height())"
        else:
          outStr.add "rayndlTextureSize(" & samplerName & "Tex)"
      i = closeParen + 1
    result = outStr

# ------------------------------------------------------- WGSL transform
# GLSL -> WGSL needs more than the word renames MSL/HLSL get: WGSL
# has no ternary operator, no swizzle assignment, no implicit
# declaration syntax (var/let with the type after the name),
# braces are mandatory around control-flow bodies, shift counts
# must be u32, and a list of GLSL builtins has no equivalent.
# The helpers below transform statements and expressions; anything
# outside what they can express sets wgslGenError so the load
# fails with a clear message instead of misrendering.

const WgslReservedNames = ["alias", "array", "atomic", "binding",
  "builtin", "const_assert", "continuing", "diagnostic", "enable",
  "fn", "group", "handle", "let", "location", "loop", "override",
  "private", "ptr", "ref", "requires", "self", "storage", "type",
  "var", "workgroup", "read", "write", "read_write", "function",
  "sample", "filter", "input", "output", "texture", "sampler",
  "final", "register", "namespace", "operator", "this", "new",
  "delete", "mod", "move", "mut", "pub", "where", "async", "await",
  "dyn", "abstract", "super", "match", "trait", "impl", "use",
  "crate", "static", "extern", "unsafe", "virtual", "friend",
  "template", "typename", "union", "enum", "signed", "unsigned",
  "short", "long", "double", "half", "fixed", "sizeof", "cast",
  "goto", "inline", "volatile", "restrict", "readonly",
  "writeonly", "resource", "patch", "subroutine", "common",
  "partition", "active", "asm", "class", "interface", "public",
  "protected", "macro", "target", "partition"]

proc wgslPrivateName(name: string): string =
  ## Module-scope/private WGSL name for a GLSL identifier that may
  ## collide with a WGSL keyword.
  if name in WgslReservedNames: "rayndl_" & name else: name

proc wgslHelperNames(st: GlslStage): seq[string] =
  for g in st.globals:
    let brace = g.find('{')
    if brace < 0: continue
    let head = g[0 ..< brace]
    let paren = head.find('(')
    if paren < 0: continue
    let parts = head[0 ..< paren].strip().splitWhitespace()
    if parts.len >= 2: result.add parts[^1]

proc wgslFindAssignments(src: string):
    seq[tuple[pos, opLen, depth: int]] =
  ## Assignment operators (=, +=, <<=, ...) with bracket depth;
  ## comparisons (==, <=, >=, !=) and shifts are not assignments.
  var depth = 0
  var i = 0
  while i < src.len:
    case src[i]
    of '(', '[', '{': inc depth; inc i
    of ')', ']', '}': dec depth; inc i
    of '=', '<', '>', '!', '+', '-', '*', '/', '%', '&', '|', '^':
      let two = if i + 1 < src.len: src[i .. i + 1] else: ""
      let three = if i + 2 < src.len: src[i .. i + 2] else: ""
      if three in ["<<=", ">>="]:
        result.add (i, 3, depth); i += 3
      elif two in ["==", "<=", ">=", "!=", "<<", ">>", "&&", "||"]:
        i += 2
      elif two in ["+=", "-=", "*=", "/=", "%=", "&=", "|=", "^="]:
        result.add (i, 2, depth); i += 2
      elif src[i] == '=':
        result.add (i, 1, depth); inc i
      else:
        inc i
    else: inc i

proc wgslCheckAssignments(expr: string, allowedTop: int) =
  ## WGSL assignment is a statement, not an expression: chained
  ## assignment and assignment inside parentheses/conditions have
  ## no equivalent.
  var top = 0
  for (pos, opLen, depth) in wgslFindAssignments(expr):
    if depth > 0:
      wgslGenError = "assignment inside an expression is not " &
        "supported by the WGSL generator: " & expr.strip()
      return
    inc top
  if top > allowedTop:
    wgslGenError = "chained assignment is not supported by the " &
      "WGSL generator: " & expr.strip()

type WgslParser = object
  src: string
  pos: int
  depth: int
  st: GlslStage

proc wgslIndent(depth: int): string = "    ".repeat(depth)

proc wgslSkipWs(p: var WgslParser) =
  while p.pos < p.src.len and p.src[p.pos] in Whitespace: inc p.pos

proc wgslPeekWord(p: WgslParser): string =
  var q = p
  q.wgslSkipWs()
  var e = q.pos
  while e < q.src.len and isIdentChar(q.src[e]): inc e
  q.src[q.pos ..< e]

proc wgslReadWord(p: var WgslParser): string =
  p.wgslSkipWs()
  let start = p.pos
  while p.pos < p.src.len and isIdentChar(p.src[p.pos]): inc p.pos
  p.src[start ..< p.pos]

proc wgslCollectParen(p: var WgslParser): string =
  ## Inner text of the parenthesized group at the cursor.
  p.wgslSkipWs()
  if p.pos >= p.src.len or p.src[p.pos] != '(':
    wgslGenError = "expected '(' in GLSL control flow"
    return ""
  var depth = 0
  let start = p.pos + 1
  var i = p.pos
  while i < p.src.len:
    case p.src[i]
    of '(': inc depth
    of ')':
      dec depth
      if depth == 0:
        result = p.src[start ..< i]
        p.pos = i + 1
        return
    else: discard
    inc i
  wgslGenError = "unbalanced parentheses in GLSL shader"
  p.pos = p.src.len

proc wgslCollectUntilSemi(p: var WgslParser): string =
  ## Text up to the next top-level ';' (consumed).
  var depth = 0
  let start = p.pos
  var i = p.pos
  while i < p.src.len:
    case p.src[i]
    of '(', '[', '{': inc depth
    of ')', ']', '}':
      if depth == 0: break
      dec depth
    of ';':
      if depth == 0:
        result = p.src[start ..< i]
        p.pos = i + 1
        return
    else: discard
    inc i
  result = p.src[start ..< i]
  p.pos = i

const WgslDeclTypes = ["float", "int", "uint", "bool", "vec2",
  "vec3", "vec4", "ivec2", "ivec3", "ivec4", "uvec2", "uvec3",
  "uvec4", "bvec2", "bvec3", "bvec4", "mat2", "mat3", "mat4",
  "mat2x2", "mat3x3", "mat4x4"]

proc wgslIsDeclStart(p: WgslParser): bool =
  var q = p
  var word = q.wgslReadWord()
  if word == "const": word = q.wgslReadWord()
  while word in ["highp", "mediump", "lowp"]:
    word = q.wgslReadWord()
  if word notin WgslDeclTypes and findStruct(p.st, word) < 0:
    return false
  let name = q.wgslReadWord()
  if name.len == 0: return false
  q.wgslSkipWs()
  q.pos < q.src.len and q.src[q.pos] in {';', '=', ',', '['}

proc wgslParseDecl(p: var WgslParser, inForInit: bool): string =
  ## "[const] type a [= init], b[N] [= init];" ->
  ## "var/let a: type [= init]; ..." (no trailing ';' in a for
  ## header, where the header supplies the separators).
  var constDecl = false
  if p.wgslPeekWord() == "const":
    discard p.wgslReadWord()
    constDecl = true
  while p.wgslPeekWord() in ["highp", "mediump", "lowp"]:
    discard p.wgslReadWord()
  let typ = p.wgslReadWord()
  let rest = p.wgslCollectUntilSemi()
  let declarators = splitTopCommas(rest)
  if inForInit and declarators.len > 1:
    wgslGenError = "multiple declarators in a for-loop initializer " &
      "are not supported by the WGSL generator"
  var emitted: seq[string]
  for decl in declarators:
    var q = WgslParser(src: decl, st: p.st)
    let name = q.wgslReadWord()
    if name.len == 0: continue
    q.wgslSkipWs()
    var arraySize = ""
    var isArray = false
    if q.pos < decl.len and decl[q.pos] == '[':
      isArray = true
      let close = decl.find(']', q.pos)
      if close < 0:
        wgslGenError = "unbalanced '[' in declaration: " & decl
        continue
      arraySize = decl[q.pos + 1 ..< close].strip()
      q.pos = close + 1
      q.wgslSkipWs()
    var init = ""
    if q.pos < decl.len and decl[q.pos] == '=':
      init = decl[q.pos + 1 .. ^1].strip()
      wgslCheckAssignments(init, 0)
    if isArray and arraySize.len == 0:
      # Unsized array: infer from the initializer's element count.
      if init.startsWith("{") and init.endsWith("}"):
        arraySize = $splitTopCommas(init[1 ..< init.len - 1]).len
      else:
        let paren = init.find('(')
        if paren >= 0:
          let (args, _) = splitCallArgs(init, paren)
          arraySize = $args.len
      if arraySize.len == 0 or arraySize == "0":
        wgslGenError = "unsized array declaration without a sized " &
          "initializer is not supported by the WGSL generator: " &
          decl.strip()
        arraySize = "1"
    if init.startsWith("{") and init.endsWith("}"):
      let inner = init[1 ..< init.len - 1]
      init = if isArray: "array<" & typ & ", " & arraySize & ">(" &
               inner & ")"
             else: typ & "(" & inner & ")"
    let wtype = if isArray: "array<" & typ & ", " & arraySize & ">"
                else: typ
    emitted.add (if constDecl: "let " else: "var ") & name & ": " &
      wtype & (if init.len > 0: " = " & init else: "") &
      (if inForInit: "" else: ";")
  emitted.join("\n" & wgslIndent(p.depth))

proc wgslIsLvalueChain(expr: string): bool =
  if expr.len == 0 or not (expr[0].isAlphaAscii or expr[0] == '_'):
    return false
  var depth = 0
  for c in expr:
    case c
    of '[': inc depth
    of ']': dec depth
    else:
      if depth == 0 and not (isIdentChar(c) or c == '.'):
        return false
  depth == 0

proc wgslExprStatement(exprRaw: string): string =
  let expr = exprRaw.strip()
  if expr.len == 0: return ";"
  if expr.endsWith("++") or expr.endsWith("--"):
    let core = expr[0 ..< expr.len - 2].strip()
    if wgslIsLvalueChain(core): return expr & ";"
    wgslGenError = "++/-- on a non-lvalue is not supported by " &
      "the WGSL generator: " & expr
    return expr & ";"
  if expr.startsWith("++") or expr.startsWith("--"):
    let core = expr[2 .. ^1].strip()
    if wgslIsLvalueChain(core):
      return core & expr[0 .. 1] & ";"
    wgslGenError = "++/-- on a non-lvalue is not supported by " &
      "the WGSL generator: " & expr
    return expr & ";"
  if expr.contains("++") or expr.contains("--"):
    wgslGenError = "++/-- as an expression is not supported by " &
      "the WGSL generator: " & expr
    return expr & ";"
  wgslCheckAssignments(expr, 1)
  let assignments = wgslFindAssignments(expr)
  if assignments.len == 1 and assignments[0].depth == 0:
    let (pos, opLen, _) = assignments[0]
    let lhs = expr[0 ..< pos].strip()
    let rhs = expr[pos + opLen .. ^1].strip()
    let op = expr[pos ..< pos + opLen]
    # Swizzle assignment: WGSL only assigns single components.
    let dot = lhs.rfind('.')
    if dot > 0 and op in ["=", "+=", "-=", "*=", "/=", "%="]:
      let swizzle = lhs[dot + 1 .. ^1]
      let sets = ["xyzw", "rgba", "stpq"]
      var isSwizzle = swizzle.len >= 2 and swizzle.len <= 4
      if isSwizzle:
        var inSet = false
        for set in sets:
          if swizzle.allIt(it in set): inSet = true
        isSwizzle = inSet
      if isSwizzle:
        let base = lhs[0 ..< dot]
        let tmpInit = if op == "=": rhs
                      else: "(" & lhs & ") " & op[0] & " (" &
                            rhs & ")"
        result = "{\n    let rayndlSwz = " & tmpInit & ";\n"
        for i, c in swizzle:
          result.add "    " & base & "." & c & " = rayndlSwz." &
                     "xyzw"[i] & ";\n"
        result.add "}"
        return
  expr & ";"

proc wgslWrapBody(p: WgslParser, stmt: string): string =
  if stmt.startsWith("{"): stmt
  else: "{\n" & wgslIndent(p.depth + 1) & stmt & "\n" &
        wgslIndent(p.depth) & "}"

proc wgslParseStatement(p: var WgslParser): string
proc wgslParseStatements(p: var WgslParser,
                         stopAtCase: bool = false): seq[string] =
  while true:
    p.wgslSkipWs()
    if p.pos >= p.src.len: break
    if p.src[p.pos] == '}': break
    if stopAtCase and p.wgslPeekWord() in ["case", "default"]:
      break
    let stmt = p.wgslParseStatement()
    if stmt.len > 0: result.add stmt
    if wgslGenError.len > 0 and p.pos >= p.src.len: break

proc wgslJoinStatements(p: WgslParser, stmts: seq[string]): string =
  for i, stmt in stmts:
    if i > 0: result.add "\n"
    result.add wgslIndent(p.depth) & stmt

proc wgslSplitTopSemis(src: string): seq[string] =
  var depth = 0
  var start = 0
  for i, c in src:
    case c
    of '(', '[', '{': inc depth
    of ')', ']', '}': dec depth
    of ';':
      if depth == 0:
        result.add src[start ..< i]
        start = i + 1
    else: discard
  result.add src[start .. ^1]

proc wgslParseStatement(p: var WgslParser): string =
  p.wgslSkipWs()
  if p.pos >= p.src.len: return ""
  if p.src[p.pos] == '{':
    inc p.pos
    inc p.depth
    let inner = p.wgslParseStatements()
    dec p.depth
    p.wgslSkipWs()
    if p.pos < p.src.len and p.src[p.pos] == '}': inc p.pos
    return "{\n" & wgslJoinStatements(
      WgslParser(depth: p.depth + 1), inner) & "\n" &
      wgslIndent(p.depth) & "}"
  let word = p.wgslPeekWord()
  case word
  of "if":
    discard p.wgslReadWord()
    let cond = p.wgslCollectParen()
    wgslCheckAssignments(cond, 0)
    let thenStmt = p.wgslParseStatement()
    result = "if (" & cond.strip() & ") " & p.wgslWrapBody(thenStmt)
    if p.wgslPeekWord() == "else":
      discard p.wgslReadWord()
      let elseStmt = p.wgslParseStatement()
      if elseStmt.startsWith("if "):
        result.add " else " & elseStmt
      else:
        result.add " else " & p.wgslWrapBody(elseStmt)
  of "while":
    discard p.wgslReadWord()
    let cond = p.wgslCollectParen()
    wgslCheckAssignments(cond, 0)
    let body = p.wgslParseStatement()
    result = "while (" & cond.strip() & ") " & p.wgslWrapBody(body)
  of "do":
    wgslGenError = "do-while loops are not supported by the " &
      "WGSL generator; rewrite as while"
    discard p.wgslReadWord()
    discard p.wgslParseStatement()
    if p.wgslPeekWord() == "while":
      discard p.wgslReadWord()
      discard p.wgslCollectParen()
      discard p.wgslCollectUntilSemi()
    result = ";"
  of "for":
    discard p.wgslReadWord()
    let header = p.wgslCollectParen()
    let parts = wgslSplitTopSemis(header)
    if parts.len != 3:
      wgslGenError = "malformed for-loop header: " & header.strip()
      discard p.wgslParseStatement()
      return ";"
    var init = parts[0].strip()
    if init.len > 0:
      var q = WgslParser(src: init & ";", st: p.st, depth: p.depth)
      if q.wgslIsDeclStart():
        init = q.wgslParseDecl(inForInit = true)
      else:
        init = wgslExprStatement(init)
        if init.endsWith(";"): init.setLen(init.len - 1)
    let cond = parts[1].strip()
    wgslCheckAssignments(cond, 0)
    var updates: seq[string]
    if parts[2].strip().len > 0:
      for upd in splitTopCommas(parts[2]):
        var u = wgslExprStatement(upd)
        if u.endsWith(";"): u.setLen(u.len - 1)
        updates.add u
    let body = p.wgslParseStatement()
    if updates.len > 1:
      # WGSL for-update is a single statement; move extra updates
      # to the end of the body (continue would skip them, so that
      # combination is rejected instead).
      if containsWord(body, "continue"):
        wgslGenError = "for-loop with multiple update expressions " &
          "and a continue in its body is not supported by the " &
          "WGSL generator"
      var inner = if body.startsWith("{") and body.endsWith("}"):
                    body[1 ..< body.len - 1].strip()
                  else: body
      for u in updates:
        inner.add "\n" & wgslIndent(p.depth + 1) & u & ";"
      result = "for (" & init & "; " & cond & ";) {\n" &
        wgslIndent(p.depth + 1) & inner & "\n" &
        wgslIndent(p.depth) & "}"
    else:
      result = "for (" & init & "; " & cond & "; " &
        (if updates.len > 0: updates[0] else: "") & ") " &
        p.wgslWrapBody(body)
  of "switch":
    discard p.wgslReadWord()
    let cond = p.wgslCollectParen()
    wgslCheckAssignments(cond, 0)
    p.wgslSkipWs()
    if p.pos < p.src.len and p.src[p.pos] == '{': inc p.pos
    type WgslCase = object
      selectors: seq[string]
      stmts: seq[string]
    var cases: seq[WgslCase]
    var pending: seq[string]
    while true:
      p.wgslSkipWs()
      if p.pos >= p.src.len: break
      if p.src[p.pos] == '}':
        inc p.pos
        break
      let label = p.wgslPeekWord()
      var selector = ""
      if label == "case":
        discard p.wgslReadWord()
        let start = p.pos
        var depth = 0
        while p.pos < p.src.len:
          case p.src[p.pos]
          of '(', '[': inc depth
          of ')', ']': dec depth
          of ':':
            if depth == 0: break
          else: discard
          inc p.pos
        selector = p.src[start ..< p.pos].strip()
        if p.pos < p.src.len: inc p.pos # ':'
      elif label == "default":
        discard p.wgslReadWord()
        p.wgslSkipWs()
        if p.pos < p.src.len and p.src[p.pos] == ':': inc p.pos
        selector = "default"
      else:
        wgslGenError = "expected case/default inside switch"
        break
      p.depth += 2
      let stmts = p.wgslParseStatements(stopAtCase = true)
      p.depth -= 2
      if stmts.len == 0:
        pending.add selector
      else:
        cases.add WgslCase(selectors: pending & selector,
                           stmts: stmts)
        pending = @[]
    if pending.len > 0:
      cases.add WgslCase(selectors: pending, stmts: @[])
    for i in 0 ..< cases.len - 1:
      let stmts = cases[i].stmts
      if stmts.len > 0:
        let last = stmts[^1]
        if last != "break;" and not last.startsWith("return") and
           last != "discard;":
          wgslGenError = "switch fallthrough is not supported by " &
            "the WGSL generator (case " &
            cases[i].selectors.join(", ") & ")"
    result = "switch (" & cond.strip() & ") {\n"
    for c in cases:
      let head = if c.selectors == @["default"]: "default"
                 else: "case " & c.selectors.join(", ")
      result.add wgslIndent(p.depth + 1) & head & ": {\n"
      result.add wgslJoinStatements(
        WgslParser(depth: p.depth + 2), c.stmts)
      if c.stmts.len > 0: result.add "\n"
      result.add wgslIndent(p.depth + 1) & "}\n"
    result.add wgslIndent(p.depth) & "}"
  of "return":
    discard p.wgslReadWord()
    let rest = p.wgslCollectUntilSemi().strip()
    wgslCheckAssignments(rest, 0)
    result = "return" & (if rest.len > 0: " " & rest else: "") & ";"
  of "break", "continue", "discard":
    discard p.wgslReadWord()
    discard p.wgslCollectUntilSemi()
    result = word & ";"
  else:
    if p.wgslIsDeclStart():
      result = p.wgslParseDecl(inForInit = false)
    else:
      result = wgslExprStatement(p.wgslCollectUntilSemi())

proc wgslStatementTransform(src: string, st: GlslStage): string =
  var p = WgslParser(src: src, st: st, depth: 1)
  let stmts = p.wgslParseStatements()
  wgslJoinStatements(WgslParser(depth: 1), stmts) &
    (if stmts.len > 0: "\n" else: "")

proc wgslCallTransform(src, fname: string,
                       build: proc(args: seq[string]): string): string =
  result = src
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
    if closeParen < 0:
      outStr.add result[i .. ^1]
      i = result.len
      break
    outStr.add result[i ..< j]
    outStr.add build(args)
    i = closeParen + 1
  result = outStr

proc wgslTernaryTransform(src: string): string =
  ## cond ? a : b -> select(b, a, cond), recursively. WGSL has no
  ## ternary operator; both branches evaluate under select().
  let q = src.find('?')
  if q < 0: return src
  # Matching ':' for this '?'.
  var depth = 0
  var nested = 1
  var colon = -1
  var i = q + 1
  while i < src.len:
    case src[i]
    of '(', '[', '{': inc depth
    of ')', ']', '}': dec depth
    of '?':
      if depth == 0: inc nested
    of ':':
      if depth == 0:
        dec nested
        if nested == 0:
          colon = i
          break
    else: discard
    inc i
  if colon < 0: return src
  # Condition start: scan back to a top-level delimiter.
  depth = 0
  var start = 0
  i = q - 1
  while i >= 0:
    case src[i]
    of ')', ']', '}': inc depth
    of '(', '[', '{':
      if depth == 0:
        start = i + 1
        break
      dec depth
    of ';', ',', '?', ':':
      if depth == 0:
        start = i + 1
        break
    of '=':
      if depth == 0:
        let prev = if i > 0: src[i - 1] else: ' '
        let next = if i + 1 < src.len: src[i + 1] else: ' '
        if prev notin {'=', '<', '>', '!'} and next != '=':
          start = i + 1
          break
    else: discard
    dec i
  var prefix = src[0 ..< start]
  var cond = src[start ..< q].strip()
  if cond.startsWith("return "):
    prefix.add "return "
    cond = cond[7 .. ^1].strip()
  let trueBranch = src[q + 1 ..< colon].strip()
  # False branch extent: to a top-level delimiter or an outer ':'.
  depth = 0
  nested = 0
  var stop = src.len
  i = colon + 1
  while i < src.len:
    case src[i]
    of '(', '[', '{': inc depth
    of ')', ']', '}':
      if depth == 0:
        stop = i
        break
      dec depth
    of '?':
      if depth == 0: inc nested
    of ':':
      if depth == 0:
        if nested == 0:
          stop = i
          break
        dec nested
    of ';', ',':
      if depth == 0:
        stop = i
        break
    else: discard
    inc i
  let falseBranch = src[colon + 1 ..< stop].strip()
  let suffix = src[stop .. ^1]
  prefix & (if prefix.len > 0 and
               prefix[^1] notin Whitespace + {'(', '['}: " "
            else: "") &
    "select(" & wgslTernaryTransform(falseBranch) & ", " &
    wgslTernaryTransform(trueBranch) & ", " &
    wgslTernaryTransform(cond) & ")" &
    wgslTernaryTransform(suffix)

proc wgslShiftTransform(src: string): string =
  ## WGSL shift counts must be u32 (or vec<u32>); GLSL counts are
  ## usually int literals/variables.
  result = src
  var outStr = ""
  var i = 0
  while i < result.len:
    var opLen = 0
    if result.continuesWith("<<=", i) or
       result.continuesWith(">>=", i):
      opLen = 3
    elif result.continuesWith("<<", i) or
         result.continuesWith(">>", i):
      opLen = 2
    if opLen == 0:
      outStr.add result[i]
      inc i
      continue
    outStr.add result[i ..< i + opLen]
    var j = i + opLen
    while j < result.len and result[j] in Whitespace: inc j
    # RHS extent: stops at lower-precedence operators/delimiters.
    var depth = 0
    var k = j
    while k < result.len:
      let c = result[k]
      if c in {'(', '[', '{'}: inc depth
      elif c in {')', ']', '}'}:
        if depth == 0: break
        dec depth
      elif depth == 0:
        if c in {';', ',', '?', ':'}: break
        let two = if k + 1 < result.len: result[k .. k + 1]
                  else: ""
        if two in ["==", "!=", "<=", ">=", "&&", "||", "<<", ">>"]:
          break
        if c in {'<', '>'}: break
        if c == '=' and (k == 0 or result[k - 1] notin
                         {'=', '<', '>', '!'}):
          break
      inc k
    let span = result[j ..< k].strip()
    if span.len == 0:
      i = j
      continue
    var wrapped = span
    if span.startsWith("ivec"):
      wrapped = "vec" & span[4] & "u" & span[5 .. ^1]
    elif span.startsWith("uvec"):
      wrapped = "vec" & span[4] & "u" & span[5 .. ^1]
    elif span.startsWith("u32(") or span.startsWith("vec"):
      wrapped = span
    elif span[^1] == 'u' and span[0].isDigit:
      wrapped = span
    else:
      wrapped = "u32(" & span & ")"
    outStr.add " " & wrapped
    i = k
  result = outStr

proc wgslSamplerParamFuncs(st: GlslStage):
    seq[tuple[name: string, samplerParams: seq[int]]]

proc wgslExprTransform(src: string, st: GlslStage): string =
  result = src
  # Calls to helpers with sampler parameters: the sampler
  # argument expands to its texture+sampler pair.
  var samplerNames: seq[string]
  for s in st.samplers: samplerNames.add s.name
  for (fname, samplerParams) in wgslSamplerParamFuncs(st):
    let fnameCopy = fname
    let positions = samplerParams
    let knownSamplers = samplerNames
    result = wgslCallTransform(result, fname,
      proc(args: seq[string]): string =
        var expanded: seq[string]
        for i, arg in args:
          let a = arg.strip()
          if i in positions and a in knownSamplers:
            expanded.add a & "Tex"
            expanded.add a & "Smp"
          elif i in positions:
            # Forwarding a sampler parameter of the enclosing
            # helper (its Tex/Smp parameters are in scope).
            expanded.add a & "Tex"
            expanded.add a & "Smp"
          else:
            expanded.add arg
        fnameCopy & "(" & expanded.join(", ") & ")")
  # inverse(matN): WGSL has none; rayndlInverseN helpers are
  # emitted by generateWgsl when used.
  result = wgslCallTransform(result, "inverse",
    proc(args: seq[string]): string =
      if args.len != 1:
        return "inverse(" & args.join(", ") & ")"
      let a = args[0].strip()
      for n in [2, 3, 4]:
        if a.startsWith("mat" & $n & "(") or
           a.startsWith("mat" & $n & "x" & $n & "("):
          return "rayndlInverse" & $n & "(" & a & ")"
      for u in st.uniforms:
        if u.name == a and u.glslType in ["mat2", "mat3", "mat4"]:
          return "rayndlInverse" & u.glslType[3] & "(" & a & ")"
      wgslGenError = "inverse() of '" & a & "': cannot tell the " &
        "matrix size for the WGSL generator; write inverse(mat3" &
        "(...)) / inverse(mat4(...)) explicitly"
      "inverse(" & a & ")")
  result = wgslCallTransform(result, "mod",
    proc(args: seq[string]): string =
      if args.len == 2:
        "((" & args[0].strip() & ") - (" & args[1].strip() &
          ") * floor((" & args[0].strip() & ") / (" &
          args[1].strip() & ")))"
      else: "mod(" & args.join(", ") & ")")
  for (fname, op) in [("lessThan", "<"), ("greaterThan", ">"),
                      ("lessThanEqual", "<="),
                      ("greaterThanEqual", ">="),
                      ("equal", "=="), ("notEqual", "!=")]:
    let oper = op
    let fnameCopy = fname
    result = wgslCallTransform(result, fname,
      proc(args: seq[string]): string =
        if args.len == 2:
          "((" & args[0].strip() & ") " & oper & " (" &
            args[1].strip() & "))"
        else: fnameCopy & "(" & args.join(", ") & ")")
  result = wgslCallTransform(result, "not",
    proc(args: seq[string]): string =
      if args.len == 1: "(!(" & args[0].strip() & "))"
      else: "not(" & args.join(", ") & ")")
  for (fname, wtype) in [("floatBitsToInt", "i32"),
                         ("floatBitsToUint", "u32"),
                         ("intBitsToFloat", "f32"),
                         ("uintBitsToFloat", "f32")]:
    let target = wtype
    let fnameCopy = fname
    result = wgslCallTransform(result, fname,
      proc(args: seq[string]): string =
        if args.len == 1:
          "bitcast<" & target & ">(" & args[0].strip() & ")"
        else: fnameCopy & "(" & args.join(", ") & ")")
  # Array constructors: float[3](...) -> array<float, 3>(...)
  var types = @WgslDeclTypes
  for s in st.structs: types.add s.name
  for typ in types:
    var outStr = ""
    var i = 0
    while i < result.len:
      let j = result.find(typ & "[", i)
      if j < 0:
        outStr.add result[i .. ^1]
        break
      if j > 0 and (isIdentChar(result[j - 1]) or
                    result[j - 1] == '.'):
        outStr.add result[i ..< j + typ.len]
        i = j + typ.len
        continue
      let closeB = result.find(']', j)
      var k = closeB + 1
      while k < result.len and result[k] in Whitespace: inc k
      if closeB < 0 or k >= result.len or result[k] != '(':
        outStr.add result[i ..< j + typ.len]
        i = j + typ.len
        continue
      var size = result[j + typ.len + 1 ..< closeB].strip()
      if size.len == 0:
        let (args, _) = splitCallArgs(result, k)
        size = $args.len
      outStr.add result[i ..< j]
      outStr.add "array<" & typ & ", " & size & ">"
      i = k
    result = outStr
  # matN(scalar literal) diagonal constructor: WGSL has none.
  for (mname, n) in [("mat2", 2), ("mat3", 3), ("mat4", 4)]:
    let cols = n
    let mnameCopy = mname
    result = wgslCallTransform(result, mname,
      proc(args: seq[string]): string =
        if args.len == 1:
          let a = args[0].strip()
          var numeric = a.len > 0 and
            (a[0].isDigit or a[0] == '.' or
             (a[0] == '-' and a.len > 1 and
              (a[1].isDigit or a[1] == '.')))
          if numeric:
            for c in a:
              if not (c.isDigit or c in {'.', 'e', 'E', '+', '-',
                                         'f'}):
                numeric = false
          if numeric:
            var colStrs: seq[string]
            for col in 0 ..< cols:
              var comps: seq[string]
              for row in 0 ..< cols:
                comps.add(if col == row: a else: "0.0")
              colStrs.add "vec" & $cols & "(" & comps.join(", ") &
                          ")"
            return mnameCopy & "(" & colStrs.join(", ") & ")"
        mnameCopy & "(" & args.join(", ") & ")")
  result = wgslShiftTransform(result)
  result = wgslTernaryTransform(result)
  # atan(y, x) -> atan2(y, x); one-argument atan stays.
  var atanOut = ""
  var ai = 0
  while ai < result.len:
    let j = result.find("atan(", ai)
    if j < 0:
      atanOut.add result[ai .. ^1]
      break
    if j > 0 and isIdentChar(result[j - 1]):
      atanOut.add result[ai ..< j + 5]
      ai = j + 5
      continue
    let (args, _) = splitCallArgs(result, j + 4)
    atanOut.add result[ai ..< j]
    atanOut.add(if args.len > 1: "atan2(" else: "atan(")
    ai = j + 5
  result = atanOut
  for (g, t) in [("vec2", "vec2f"), ("vec3", "vec3f"),
                 ("vec4", "vec4f"), ("ivec2", "vec2i"),
                 ("ivec3", "vec3i"), ("ivec4", "vec4i"),
                 ("uvec2", "vec2u"), ("uvec3", "vec3u"),
                 ("uvec4", "vec4u"), ("bvec2", "vec2<bool>"),
                 ("bvec3", "vec3<bool>"), ("bvec4", "vec4<bool>"),
                 ("mat2", "mat2x2f"), ("mat3", "mat3x3f"),
                 ("mat4", "mat4x4f"), ("mat2x2", "mat2x2f"),
                 ("mat3x3", "mat3x3f"), ("mat4x4", "mat4x4f"),
                 ("float", "f32"), ("int", "i32"), ("uint", "u32"),
                 ("dFdx", "dpdx"), ("dFdy", "dpdy"),
                 ("bitCount", "countOneBits"),
                 ("findMSB", "firstLeadingBit"),
                 ("findLSB", "firstTrailingBit"),
                 ("roundEven", "round"),
                 ("faceforward", "faceForward"),
                 ("packUnorm4x8", "pack4x8unorm"),
                 ("unpackUnorm4x8", "unpack4x8unorm"),
                 ("packSnorm4x8", "pack4x8snorm"),
                 ("unpackSnorm4x8", "unpack4x8snorm"),
                 ("packHalf2x16", "pack2x16float"),
                 ("unpackHalf2x16", "unpack2x16float"),
                 ("packUnorm2x16", "pack2x16unorm"),
                 ("unpackUnorm2x16", "unpack2x16unorm"),
                 ("packSnorm2x16", "pack2x16snorm"),
                 ("unpackSnorm2x16", "unpack2x16snorm")]:
    result = replaceWord(result, g, t)
  # Struct fields named like WGSL keywords were renamed in the
  # generated struct declaration; rename member accesses too.
  for s in st.structs:
    for f in s.fields:
      if f.name in WgslReservedNames:
        var outStr = ""
        var i = 0
        let needle = "." & f.name
        while i < result.len:
          let j = result.find(needle, i)
          if j < 0:
            outStr.add result[i .. ^1]
            break
          let after = j + needle.len
          if after < result.len and isIdentChar(result[after]):
            outStr.add result[i ..< after]
            i = after
            continue
          outStr.add result[i ..< j]
          outStr.add ".rayndl_" & f.name
          i = after
        result = outStr

proc wgslSamplerParamFuncs(st: GlslStage):
    seq[tuple[name: string, samplerParams: seq[int]]] =
  ## Helper functions taking sampler parameters (cross_stitching's
  ## PostFX(sampler2D tex, ...)): WGSL passes texture and sampler
  ## as two parameters, call sites expand the sampler argument.
  for g in st.globals:
    let brace = g.find('{')
    if brace < 0: continue
    let head = g[0 ..< brace].strip()
    let paren = head.find('(')
    if paren < 0: continue
    let closeParen = head.rfind(')')
    let nameParts = head[0 ..< paren].strip().splitWhitespace()
    if nameParts.len < 2: continue
    let paramStr = head[paren + 1 ..< closeParen].strip()
    var samplerParams: seq[int]
    if paramStr.len > 0 and paramStr != "void":
      for i, param in splitTopCommas(paramStr):
        let d = parseDecl(param & ";", st.constInts, st.defines)
        if isSamplerType(d.typ): samplerParams.add i
    if samplerParams.len > 0:
      result.add (nameParts[^1], samplerParams)

proc wgslEvalCondition(expr: string, st: GlslStage,
                       localDefines: seq[(string, string)]): bool =
  ## #if expression: defined(X), identifiers (define value or 0),
  ## integer arithmetic, comparisons and logical operators.
  var s = expr.strip()
  # defined(X) / defined X
  var outStr = ""
  var i = 0
  while i < s.len:
    if s.continuesWith("defined", i) and
       (i == 0 or not isIdentChar(s[i - 1])):
      var j = i + 7
      while j < s.len and s[j] in Whitespace: inc j
      var name = ""
      if j < s.len and s[j] == '(':
        let close = s.find(')', j)
        if close > j:
          name = s[j + 1 ..< close].strip()
          j = close + 1
      else:
        var e = j
        while e < s.len and isIdentChar(s[e]): inc e
        name = s[j ..< e]
        j = e
      var isDef = name in st.constInts
      for (n, _) in st.defines & localDefines:
        if n == name: isDef = true
      outStr.add(if isDef: "1" else: "0")
      i = j
    else:
      outStr.add s[i]
      inc i
  s = outStr
  # Substitute define values, unknown identifiers become 0.
  for _ in 0 ..< 4:
    var changed = false
    for (name, value) in st.defines & localDefines:
      if containsWord(s, name):
        s = replaceWord(s, name, "(" & value & ")")
        changed = true
    if not changed: break
  var cleaned = ""
  i = 0
  while i < s.len:
    if s[i].isAlphaAscii or s[i] == '_':
      var j = i
      while j < s.len and isIdentChar(s[j]): inc j
      let word = s[i ..< j]
      if word in st.constInts:
        cleaned.add $st.constInts[word]
      else:
        cleaned.add "0"
      i = j
    else:
      cleaned.add s[i]
      inc i
  s = cleaned
  # Recursive descent: ||, &&, comparison, arithmetic via
  # evalConstExpr on leaf spans.
  proc evalOr(text: string): bool =
    var depth = 0
    var i = 0
    while i + 1 < text.len:
      case text[i]
      of '(': inc depth
      of ')': dec depth
      of '|':
        if depth == 0 and text[i + 1] == '|':
          return evalOr(text[0 ..< i]) or
                 evalOr(text[i + 2 .. ^1])
      else: discard
      inc i
    depth = 0
    i = 0
    while i + 1 < text.len:
      case text[i]
      of '(': inc depth
      of ')': dec depth
      of '&':
        if depth == 0 and text[i + 1] == '&':
          return evalOr(text[0 ..< i]) and
                 evalOr(text[i + 2 .. ^1])
      else: discard
      inc i
    let t = text.strip()
    if t.startsWith("!") and not t.startsWith("!="):
      return not evalOr(t[1 .. ^1])
    if t.startsWith("(") and t.endsWith(")"):
      # Only strip when the parens wrap the whole expression.
      var d = 0
      var wraps = true
      for j, c in t:
        case c
        of '(': inc d
        of ')':
          dec d
          if d == 0 and j < t.len - 1: wraps = false
        else: discard
      if wraps: return evalOr(t[1 ..< t.len - 1])
    depth = 0
    i = 0
    while i < t.len:
      case t[i]
      of '(': inc depth
      of ')': dec depth
      else:
        if depth == 0:
          let two = if i + 1 < t.len: t[i .. i + 1] else: ""
          if two in ["==", "!=", "<=", ">="]:
            let lhs = evalConstExpr(t[0 ..< i], st.constInts, @[])
            let rhs = evalConstExpr(t[i + 2 .. ^1],
                                    st.constInts, @[])
            case two
            of "==": return lhs == rhs
            of "!=": return lhs != rhs
            of "<=": return lhs <= rhs
            else: return lhs >= rhs
          if t[i] in {'<', '>'}:
            let lhs = evalConstExpr(t[0 ..< i], st.constInts, @[])
            let rhs = evalConstExpr(t[i + 1 .. ^1],
                                    st.constInts, @[])
            return if t[i] == '<': lhs < rhs else: lhs > rhs
      inc i
    evalConstExpr(t, st.constInts, @[]) != 0
  evalOr(s)

proc wgslPreprocess(src: string, st: GlslStage,
                    localDefines: var seq[(string, string)]): string =
  ## WGSL has no preprocessor: evaluate #if/#ifdef/#elif/#else/
  ## #endif against the collected #defines, drop directive lines,
  ## and record #defines found inside the body.
  type Frame = object
    parentActive, active, taken: bool
  var stack: seq[Frame]
  proc isActive(): bool =
    stack.len == 0 or stack[^1].active
  for line in src.splitLines():
    let trimmed = line.strip()
    if trimmed.startsWith("#"):
      let rest = trimmed[1 .. ^1].strip()
      var wordEnd = 0
      while wordEnd < rest.len and isIdentChar(rest[wordEnd]):
        inc wordEnd
      let directive = rest[0 ..< wordEnd]
      let arg = rest[wordEnd .. ^1].strip()
      case directive
      of "ifdef", "ifndef":
        let parent = isActive()
        var isDef = arg in st.constInts
        for (n, _) in st.defines & localDefines:
          if n == arg: isDef = true
        let cond = if directive == "ifdef": isDef else: not isDef
        stack.add Frame(parentActive: parent,
                        active: parent and cond,
                        taken: parent and cond)
      of "if":
        let parent = isActive()
        let cond = parent and
          wgslEvalCondition(arg, st, localDefines)
        stack.add Frame(parentActive: parent, active: cond,
                        taken: cond)
      of "elif":
        if stack.len > 0:
          let f = stack[^1]
          let cond = f.parentActive and not f.taken and
            wgslEvalCondition(arg, st, localDefines)
          stack[^1].active = cond
          stack[^1].taken = f.taken or cond
      of "else":
        if stack.len > 0:
          let f = stack[^1]
          stack[^1].active = f.parentActive and not f.taken
          stack[^1].taken = true
      of "endif":
        if stack.len > 0: stack.setLen(stack.len - 1)
      of "define":
        if isActive():
          var nameEnd = 0
          while nameEnd < arg.len and isIdentChar(arg[nameEnd]):
            inc nameEnd
          let name = arg[0 ..< nameEnd]
          if name.len > 0 and
             (nameEnd >= arg.len or arg[nameEnd] != '('):
            let value = arg[nameEnd .. ^1].strip()
            if value.len > 0:
              localDefines.add (name, value)
      else:
        discard # version/extension/undef/...: dropped
      continue
    if isActive():
      result.add line & "\n"

const WgslInverseHelpers = """
fn rayndlInverse2(m: mat2x2f) -> mat2x2f {
    let det = m[0][0] * m[1][1] - m[1][0] * m[0][1];
    return mat2x2f(vec2f(m[1][1], -m[0][1]),
                   vec2f(-m[1][0], m[0][0])) / det;
}
fn rayndlInverse3(m: mat3x3f) -> mat3x3f {
    let a = m[0][0]; let b = m[1][0]; let c = m[2][0];
    let d = m[0][1]; let e = m[1][1]; let f = m[2][1];
    let g = m[0][2]; let h = m[1][2]; let i = m[2][2];
    let det = a * (e * i - f * h) - b * (d * i - f * g) +
              c * (d * h - e * g);
    return mat3x3f(
        vec3f(e * i - f * h, f * g - d * i, d * h - e * g),
        vec3f(c * h - b * i, a * i - c * g, b * g - a * h),
        vec3f(b * f - c * e, c * d - a * f, a * e - b * d)) / det;
}
fn rayndlInverse4(m: mat4x4f) -> mat4x4f {
    let a00 = m[0][0]; let a01 = m[1][0];
    let a02 = m[2][0]; let a03 = m[3][0];
    let a10 = m[0][1]; let a11 = m[1][1];
    let a12 = m[2][1]; let a13 = m[3][1];
    let a20 = m[0][2]; let a21 = m[1][2];
    let a22 = m[2][2]; let a23 = m[3][2];
    let a30 = m[0][3]; let a31 = m[1][3];
    let a32 = m[2][3]; let a33 = m[3][3];
    let b00 = a00 * a11 - a01 * a10;
    let b01 = a00 * a12 - a02 * a10;
    let b02 = a00 * a13 - a03 * a10;
    let b03 = a01 * a12 - a02 * a11;
    let b04 = a01 * a13 - a03 * a11;
    let b05 = a02 * a13 - a03 * a12;
    let b06 = a20 * a31 - a21 * a30;
    let b07 = a20 * a32 - a22 * a30;
    let b08 = a20 * a33 - a23 * a30;
    let b09 = a21 * a32 - a22 * a31;
    let b10 = a21 * a33 - a23 * a31;
    let b11 = a22 * a33 - a23 * a32;
    let det = b00 * b11 - b01 * b10 + b02 * b09 + b03 * b08 -
              b04 * b07 + b05 * b06;
    return mat4x4f(
        vec4f(a11 * b11 - a12 * b10 + a13 * b09,
              a02 * b10 - a01 * b11 - a03 * b09,
              a31 * b05 - a32 * b04 + a33 * b03,
              a22 * b04 - a21 * b05 - a23 * b03),
        vec4f(a12 * b08 - a10 * b11 - a13 * b07,
              a00 * b11 - a02 * b08 + a03 * b07,
              a32 * b02 - a30 * b05 - a33 * b01,
              a20 * b05 - a22 * b02 + a23 * b01),
        vec4f(a10 * b10 - a11 * b08 + a13 * b06,
              a01 * b08 - a00 * b10 - a03 * b06,
              a30 * b04 - a31 * b02 + a33 * b00,
              a21 * b02 - a20 * b04 - a23 * b00),
        vec4f(a11 * b07 - a10 * b09 - a12 * b06,
              a00 * b09 - a01 * b07 + a02 * b06,
              a31 * b01 - a30 * b03 - a32 * b00,
              a20 * b03 - a21 * b01 + a22 * b00)) / det;
}
"""


proc transformBody(src: string, st: GlslStage, lang: TargetLang,
                   extraNames: seq[string] = @[]): string

proc wgslTransformGlobal(chunk: string, st: GlslStage): string =
  ## One top-level GLSL chunk (struct, const/var global, helper
  ## function) as WGSL. Uniforms/samplers/varyings/attributes are
  ## not in globals (analyzeGlsl separated them); helpers may
  ## reference them because they are module-scope in WGSL.
  let trimmed = chunk.strip()
  if trimmed.startsWith("struct"):
    let brace = trimmed.find('{')
    let closeBrace = trimmed.rfind('}')
    let nameParts = trimmed[0 ..< brace].strip().splitWhitespace()
    if nameParts.len < 2 or closeBrace < 0:
      wgslGenError = "malformed struct declaration: " & trimmed
      return ""
    let fields = parseStructFields(
      trimmed[brace + 1 ..< closeBrace], st.constInts, st.defines)
    result = "struct " & nameParts[1] & " {\n"
    for f in fields:
      let ftype = if f.arrayLen > 0:
                    "array<" & wgslType(f.glslType) & ", " &
                      $f.arrayLen & ">"
                  else: wgslType(f.glslType)
      result.add "    " & wgslPrivateName(f.name) & ": " & ftype &
                 ",\n"
    result.add "}\n"
    return
  let brace = trimmed.find('{')
  if brace >= 0:
    let head = trimmed[0 ..< brace].strip()
    let paren = head.find('(')
    if paren < 0:
      wgslGenError = "unsupported top-level block for WGSL: " & head
      return ""
    let closeParen = head.rfind(')')
    let nameParts = head[0 ..< paren].strip().splitWhitespace()
    if nameParts.len < 2:
      wgslGenError = "malformed function declaration: " & head
      return ""
    let returnType = nameParts[^2]
    let fname = nameParts[^1]
    let paramStr = head[paren + 1 ..< closeParen].strip()
    var params: seq[string]
    var paramNames: seq[string]
    var paramCopies: seq[string]
    if paramStr.len > 0 and paramStr != "void":
      for param in splitTopCommas(paramStr):
        let d = parseDecl(param & ";", st.constInts, st.defines)
        if "out" in d.qual or "inout" in d.qual:
          wgslGenError = "out/inout parameter '" & d.name & "' of " &
            fname & "() is not supported by the WGSL generator"
          return ""
        if isSamplerType(d.typ):
          # Texture + sampler become two WGSL parameters; call
          # sites expand the sampler argument (wgslExprTransform).
          paramNames.add d.name
          params.add d.name & "Tex: " &
            (if d.typ == "samplerCube": "texture_cube<f32>"
             else: "texture_2d<f32>") & ", " &
            d.name & "Smp: sampler"
          continue
        if d.name.len == 0 or d.typ.len == 0:
          wgslGenError = "malformed parameter of " & fname &
            "(): " & param
          return ""
        if d.arrayLen < 0:
          wgslGenError = "unsized array parameter '" & d.name &
            "' of " & fname & "() is not supported by the WGSL " &
            "generator"
          return ""
        paramNames.add d.name
        let ptype = if d.arrayLen > 0:
                      "array<" & wgslType(d.typ) & ", " &
                        $d.arrayLen & ">"
                    else: wgslType(d.typ)
        # WGSL parameters are immutable, GLSL parameters are
        # mutable copies: take a mutable local copy under the
        # original name.
        params.add "rayndlParam_" & d.name & ": " & ptype
        paramCopies.add "    var " & wgslPrivateName(d.name) &
          ": " & ptype & " = rayndlParam_" & d.name & ";\n"
    let closeBrace = trimmed.rfind('}')
    let inner = trimmed[brace + 1 ..< closeBrace]
    result = "fn " & wgslPrivateName(fname) & "(" &
      params.join(", ") & ")" &
      (if returnType == "void": ""
       else: " -> " & wgslType(returnType)) & " {\n" &
      paramCopies.join("") &
      transformBody(inner, st, tlWgsl, paramNames) & "}\n"
    return
  # Const or mutable global variable(s).
  var p = WgslParser(src: trimmed, st: st)
  var constDecl = false
  if p.wgslPeekWord() == "const":
    discard p.wgslReadWord()
    constDecl = true
  while p.wgslPeekWord() in ["highp", "mediump", "lowp"]:
    discard p.wgslReadWord()
  let typ = p.wgslReadWord()
  let rest = p.wgslCollectUntilSemi()
  for decl in splitTopCommas(rest):
    var q = WgslParser(src: decl, st: st)
    let name = q.wgslReadWord()
    if name.len == 0: continue
    q.wgslSkipWs()
    var arraySize = ""
    var isArray = false
    if q.pos < decl.len and decl[q.pos] == '[':
      isArray = true
      let close = decl.find(']', q.pos)
      if close >= 0:
        arraySize = decl[q.pos + 1 ..< close].strip()
        q.pos = close + 1
        q.wgslSkipWs()
    var init = ""
    if q.pos < decl.len and decl[q.pos] == '=':
      init = decl[q.pos + 1 .. ^1].strip()
    if init.len > 0:
      # Initializer expressions get the same WGSL treatment.
      var initStage = st
      init = transformBody(init & ";", initStage, tlWgsl).strip()
      if init.endsWith(";"): init.setLen(init.len - 1)
    let wtype = if isArray:
                  "array<" & wgslType(typ) & ", " & arraySize & ">"
                else: wgslType(typ)
    result.add (if constDecl: "const " else: "var<private> ") &
      wgslPrivateName(name) & ": " & wtype &
      (if init.len > 0: " = " & init else: "") & ";\n"

proc transformBody(src: string, st: GlslStage, lang: TargetLang,
                   extraNames: seq[string] = @[]): string =
  if lang == tlWgsl:
    var localDefines: seq[(string, string)]
    result = wgslPreprocess(src, st, localDefines)
    result = expandFuncDefines(result, st)
    let shadowed = declaredNamesIn(result, st) & extraNames
    for (name, value) in st.defines & localDefines:
      if name notin shadowed:
        result = replaceWord(result, name, "(" & value & ")")
    # Names that are legal GLSL identifiers but WGSL keywords:
    # locals/params declared here, plus the module-scope private
    # variables (varyings/attributes/outputs) and helper
    # functions generateWgsl declared under rayndl_ names.
    var reservedRenames: seq[string]
    for name in shadowed:
      if name in WgslReservedNames and name notin reservedRenames:
        reservedRenames.add name
    for v in st.varyings:
      if v.name in WgslReservedNames and
         v.name notin reservedRenames:
        reservedRenames.add v.name
    for a in st.attribs:
      if a.name in WgslReservedNames and
         a.name notin reservedRenames:
        reservedRenames.add a.name
    for o in st.outs:
      if o.name in WgslReservedNames and
         o.name notin reservedRenames:
        reservedRenames.add o.name
    for name in wgslHelperNames(st):
      if name in WgslReservedNames and name notin reservedRenames:
        reservedRenames.add name
    result = rewriteStructAccess(result, st, lang)
    result = rewriteUniformRefs(result, st, lang)
    result = wgslStatementTransform(result, st)
    result = transformTextureCalls(result, st, lang)
    result = wgslExprTransform(result, st)
    for name in reservedRenames:
      result = replaceWord(result, name, "rayndl_" & name)
    if st.fragment:
      let outVar = if st.outs.len > 0:
                     wgslPrivateName(st.outs[0].name)
                   else: "finalColor"
      result = replaceWord(result, "gl_FragColor", outVar)
      result = replaceWord(result, "gl_FragDepth",
                           "rayndlFragDepth")
      result = replaceWord(result, "gl_FrontFacing",
                           "rayndlFrontFacing")
    else:
      result = replaceWord(result, "gl_Position",
                           "rayndlPosition")
      result = replaceWord(result, "gl_PointSize",
                           "rayndlPointSize")
    result = replaceWord(result, "gl_FragCoord", "rayndlFragCoord")
    result = replaceWord(result, "gl_InstanceID",
                         "rayndlInstanceId")
    result = replaceWord(result, "gl_VertexID", "rayndlVertexId")
    return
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
  of tlWgsl:
    var wdecls: seq[string]
    seen = @[]
    for u in st.uniforms:
      if u.blockName in seen: continue
      seen.add u.blockName
      let t = blockType(u.glslType, langIndex(lang))
      wdecls.add "    u_" & u.blockName & ": " &
        (if u.blockArrayLen > 0:
           "array<" & t & ", " & $u.blockArrayLen & ">"
         else: t) & ",\n"
    let group = if st.fragment: 3 else: 1
    result = "struct RayndlUniforms {\n" & wdecls.join("") &
             "}\n@group(" & $group & ") @binding(0) " &
             "var<uniform> rayndlU: RayndlUniforms;\n"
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
          elif lang == tlWgsl: wgslType(glslType)
          else: hlslType(glslType)
  if glslType == "bool": "false"
  elif isMatrixType(glslType):
    # WGSL matrix constructors take columns, not a scalar;
    # mat4x4f() is the zero matrix.
    if lang == tlWgsl: t & "()" else: t & "(0.0)"
  elif typeComponents(glslType) == 1:
    if isIntegerType(glslType): "0" else: "0.0"
  else: t & "(0.0)"

proc convertExpr(expr, srcType, dstType: string,
                 lang: TargetLang): string =
  ## Attribute value (vec4/vec2 source) as the declared type.
  if srcType == dstType: return expr
  let dst = if lang == tlGlsl450: dstType
            elif lang == tlMsl: mslType(dstType)
            elif lang == tlWgsl: wgslType(dstType)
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
            elif lang == tlWgsl: wgslType(a.glslType)
            else: hlslType(a.glslType)
    let aname = if lang == tlWgsl: wgslPrivateName(a.name)
                else: a.name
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
      result.add "    " & (if declare: t & " " else: "") & aname &
                 " = " & expr & ";\n"
    else:
      result.add "    " & (if declare: t & " " else: "") & aname &
                 " = " & zeroInit(a.glslType, lang) & ";\n"

proc staticMvpExpr(st: GlslStage, lang: TargetLang): string =
  ## The mvp the static variant presets gl_Position from: the
  ## shader's own mvp uniform when declared, else the internal
  ## rayndlStaticMvp appended at load (see loadShaderInternal).
  let prefix = uniformPrefix(lang)
  for u in st.uniforms:
    if u.name == "mvp": return prefix & "mvp"
  prefix & "rayndlStaticMvp"

proc staticModelExpr(st: GlslStage, lang: TargetLang): string =
  ## instanceTransform in the static variant: the draw transform,
  ## i.e. matModel (or the internal rayndlStaticModel).
  let prefix = uniformPrefix(lang)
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

proc storageDeclWgsl(st: GlslStage): string =
  ## SSBO blocks after the sampler pairs in the stage's group
  ## (SDL_GPU WGSL order: texture/sampler pairs, then storage
  ## buffers), whatever binding the GLSL declared — that index is
  ## what rlBindShaderBuffer matches against. WGSL storage layout
  ## matches std430 for the common scalar/vector/matrix/array
  ## field types.
  let group = if st.fragment: 2 else: 0
  var samplerCount = 0
  for s in st.samplers:
    samplerCount = max(samplerCount, s.slot + 1)
  for i, sb in st.storage:
    let binding = 2 * samplerCount + i
    let access = if sb.readonly: "read" else: "read_write"
    let fields = parseStructFields(sb.decl, st.constInts,
                                   st.defines)
    if fields.len == 0:
      wgslGenError = "empty storage block " & sb.blockName
      continue
    for f in fields:
      if f.glslType in ["bool", "bvec2", "bvec3", "bvec4"]:
        wgslGenError = "bool field '" & f.name & "' in storage " &
          "block " & sb.blockName & " is not host-shareable in WGSL"
    if sb.instance.len == 0 and fields.len == 1:
      # Body accesses the field name directly.
      let f = fields[0]
      let ftype = if f.arrayLen > 0:
                    "array<" & wgslType(f.glslType) & ", " &
                      $f.arrayLen & ">"
                  elif sb.decl.contains('['):
                    "array<" & wgslType(f.glslType) & ">"
                  else: wgslType(f.glslType)
      result.add "@group(" & $group & ") @binding(" & $binding &
        ") var<storage, " & access & "> " &
        wgslPrivateName(f.name) & ": " & ftype & ";\n"
    elif sb.instance.len > 0:
      let structName = "RayndlStorage" & $i
      result.add "struct " & structName & " {\n"
      for fi, f in fields:
        let unsized = f.arrayLen == 0 and sb.decl.contains('[')
        if unsized and fi < fields.len - 1:
          wgslGenError = "unsized array field '" & f.name &
            "' must be last in storage block " & sb.blockName &
            " for WGSL"
        let ftype = if f.arrayLen > 0:
                      "array<" & wgslType(f.glslType) & ", " &
                        $f.arrayLen & ">"
                    elif unsized:
                      "array<" & wgslType(f.glslType) & ">"
                    else: wgslType(f.glslType)
        result.add "    " & wgslPrivateName(f.name) & ": " &
                   ftype & ",\n"
      result.add "}\n@group(" & $group & ") @binding(" & $binding &
        ") var<storage, " & access & "> " &
        wgslPrivateName(sb.instance) & ": " & structName & ";\n"
    else:
      wgslGenError = "storage block " & sb.blockName & " without " &
        "an instance name and with several fields is not " &
        "supported by the WGSL generator; give it an instance name"

proc generateWgsl(st: GlslStage, staticVariant: bool = false,
                  instancedVariant: bool = false): string =
  ## GLSL subset -> WGSL for the WebGPU backend. Samplers,
  ## uniforms and storage follow the SDL_GPU WGSL group/binding
  ## convention (see module header); varyings/attributes/outputs
  ## and the gl_ builtins become module-scope private variables
  ## so helper functions can reference them exactly as in GLSL,
  ## and the user main() body becomes rayndlMainBody() so an
  ## early return still assembles the stage output. Unsupported
  ## constructs log a clear error and return "".
  wgslGenError = ""
  let customs = ioVaryingsOf(st)
  let locs = varyingLocations(customs)
  let outs = if st.outs.len > 0: st.outs
             else: @[OutInfo(name: "finalColor", glslType: "vec4",
                             location: 0)]
  let fragDepth = st.fragment and usesWord(st, "gl_FragDepth")
  let frontFacing = st.fragment and usesWord(st, "gl_FrontFacing")
  # Unsupported constructs: fail loudly instead of misrendering.
  var declared: seq[string]
  for u in st.uniforms: declared.add u.name
  for s in st.samplers: declared.add s.name
  for v in st.varyings: declared.add v.name
  for a in st.attribs: declared.add a.name
  for o in st.outs: declared.add o.name
  for name in wgslHelperNames(st): declared.add name
  let allCode = st.body & "\n" & st.globals.join("\n")
  for bad in ["textureProj", "textureGrad", "textureOffset",
              "textureProjLod", "textureProjGrad", "texelFetchOffset",
              "textureQueryLod", "textureQueryLevels",
              "interpolateAtCentroid", "interpolateAtSample",
              "interpolateAtOffset", "outerProduct",
              "frexp", "isnan", "isinf", "uaddCarry", "usubBorrow",
              "umulExtended", "imulExtended", "bitfieldExtract",
              "bitfieldInsert", "bitfieldReverse"]:
    if bad notin declared and containsCall(allCode, bad):
      shaderError("GLSL -> WGSL: " & bad &
                  " is not supported by the WGSL generator")
      return ""
  for bad in ["gl_PrimitiveID", "gl_ClipDistance", "gl_CullDistance",
              "gl_Layer", "gl_ViewportIndex", "gl_SampleID",
              "gl_SamplePosition", "gl_HelperInvocation"]:
    if containsWord(allCode, bad):
      shaderError("GLSL -> WGSL: " & bad &
                  " has no WebGPU equivalent")
      return ""
  if st.fragment:
    for bad in ["gl_InstanceID", "gl_VertexID", "gl_Position",
                "gl_PointSize"]:
      if containsWord(allCode, bad):
        shaderError("GLSL -> WGSL: " & bad &
                    " is not available in fragment shaders")
        return ""
  else:
    for bad in ["gl_FragCoord", "gl_FragDepth", "gl_FrontFacing",
                "gl_FragColor"]:
      if containsWord(allCode, bad):
        shaderError("GLSL -> WGSL: " & bad &
                    " is not available in vertex shaders")
        return ""
  for v in customs:
    if v.glslType in ["bool", "bvec2", "bvec3", "bvec4"]:
      shaderError("GLSL -> WGSL: bool varying " & v.name &
                  " cannot cross stages in WGSL")
      return ""
  for o in outs:
    if o.glslType in ["bool", "bvec2", "bvec3", "bvec4"]:
      shaderError("GLSL -> WGSL: bool fragment output " & o.name &
                  " is not supported")
      return ""
  for a in st.attribs:
    if a.glslType in ["bool", "bvec2", "bvec3", "bvec4"]:
      shaderError("GLSL -> WGSL: bool vertex attribute " & a.name &
                  " is not supported")
      return ""
  if not st.fragment and usesWord(st, "gl_PointSize"):
    logMsg("shader: gl_PointSize is ignored on WebGPU " &
           "(points are always 1px)")
  # Flattened IO fields for custom varyings: WGSL stage IO cannot
  # carry matrices or arrays, so they split into one field per
  # column/element at consecutive locations (the same locations
  # varyingLocations reserved for GLSL 450).
  type IoField = object
    fieldName, fieldType: string
    location: int
    varying: int
    element, column: int
  var ioFields: seq[IoField]
  for vi, v in customs:
    let cols = typeColumns(v.glslType)
    let elems = max(v.arrayLen, 1)
    let total = cols * elems
    var idx = 0
    for elem in 0 ..< elems:
      for col in 0 ..< cols:
        let ftype = if isMatrixType(v.glslType):
                      wgslType("vec" & $cols)
                    else: wgslType(v.glslType)
        ioFields.add IoField(
          fieldName: "rayndlIO_" & v.name &
            (if total > 1: "_" & $idx else: ""),
          fieldType: ftype, location: locs[vi] + idx,
          varying: vi, element: elem, column: col)
        inc idx
  proc ioDecl(v: VaryingInfo): string =
    let flat = if v.flat or isIntegerType(v.glslType):
                 "@interpolate(flat) " else: ""
    for f in ioFields:
      if customs[f.varying].name == v.name:
        result.add "    " & flat & "@location(" & $f.location &
                   ") " & f.fieldName & ": " & f.fieldType & ",\n"
  proc varyingType(v: VaryingInfo): string =
    if v.arrayLen > 0:
      "array<" & wgslType(v.glslType) & ", " & $v.arrayLen & ">"
    else: wgslType(v.glslType)
  proc copyIn(v: VaryingInfo): string =
    ## FSIn fields -> private varying variable.
    let elems = max(v.arrayLen, 1)
    var elemExprs: seq[string]
    for elem in 0 ..< elems:
      var colExprs: seq[string]
      for f in ioFields:
        if customs[f.varying].name == v.name and
           f.element == elem:
          colExprs.add "in." & f.fieldName
      elemExprs.add(if isMatrixType(v.glslType):
                      wgslType(v.glslType) & "(" &
                        colExprs.join(", ") & ")"
                    else: colExprs[0])
    let expr = if v.arrayLen > 0:
                 "array<" & wgslType(v.glslType) & ", " &
                   $v.arrayLen & ">(" & elemExprs.join(", ") & ")"
               else: elemExprs[0]
    "    " & wgslPrivateName(v.name) & " = " & expr & ";\n"
  proc copyOut(v: VaryingInfo): string =
    ## Private varying variable -> VSOut fields.
    for f in ioFields:
      if customs[f.varying].name != v.name: continue
      var expr = wgslPrivateName(v.name)
      if v.arrayLen > 0: expr.add "[" & $f.element & "]"
      if isMatrixType(v.glslType):
        expr.add "[" & $f.column & "]"
      result.add "    out." & f.fieldName & " = " & expr & ";\n"
  if st.fragment:
    result.add "struct FSIn {\n" &
               "    @builtin(position) rayndlFragPosition: vec4f,\n" &
               "    @location(0) rayndlInColor: vec4f,\n" &
               "    @location(1) rayndlInUV: vec2f,\n"
    for v in customs:
      if v.name in st.droppedVaryings: continue
      result.add ioDecl(v)
    if frontFacing:
      result.add "    @builtin(front_facing) " &
                 "rayndlFrontFacingIn: bool,\n"
    result.add "}\nstruct FSOut {\n"
    for o in outs:
      result.add "    @location(" & $o.location & ") rayndlOut_" &
                 o.name & ": " & wgslType(o.glslType) & ",\n"
    if fragDepth:
      result.add "    @builtin(frag_depth) rayndlOutDepth: f32,\n"
    result.add "}\n"
  else:
    var mask = attribMaskOf(st)
    if staticVariant:
      mask = mask or (1'u32 shl 4)
      if instancedVariant:
        mask = mask or (0b1111'u32 shl 9)
      else:
        mask = mask and not (0b1111'u32 shl 9)
    result.add "struct VSIn {\n"
    if not staticVariant:
      result.add "    @location(0) rayndlInPos: vec4f,\n"
    result.add "    @location(1) rayndlInColor: vec4f,\n" &
               "    @location(2) rayndlInUV: vec2f,\n"
    const extraInputs = [
      (3, "vec2f", "rayndlInUV2"), (4, "vec4f", "rayndlInModelPos"),
      (5, "vec4f", "rayndlInNormal"), (6, "vec4f", "rayndlInTangent"),
      (7, "vec4f", "rayndlInBoneIds"),
      (8, "vec4f", "rayndlInBoneWeights"),
      (9, "vec4f", "rayndlInInst0"), (10, "vec4f", "rayndlInInst1"),
      (11, "vec4f", "rayndlInInst2"), (12, "vec4f", "rayndlInInst3")]
    for (loc, typ, name) in extraInputs:
      if (mask and (1'u32 shl loc)) != 0:
        result.add "    @location(" & $loc & ") " & name & ": " &
                   typ & ",\n"
    if usesWord(st, "gl_InstanceID"):
      result.add "    @builtin(instance_index) " &
                 "rayndlInstanceIndex: u32,\n"
    if usesWord(st, "gl_VertexID"):
      result.add "    @builtin(vertex_index) " &
                 "rayndlVertexIndex: u32,\n"
    result.add "}\nstruct VSOut {\n" &
               "    @builtin(position) rayndlOutPosition: vec4f,\n" &
               "    @location(0) rayndlOutColor: vec4f,\n" &
               "    @location(1) rayndlOutUV: vec2f,\n"
    for v in customs:
      result.add ioDecl(v)
    result.add "}\n"
  result.add uniformBlockDecl(st, tlWgsl)
  let samplerGroup = if st.fragment: 2 else: 0
  for s in st.samplers:
    result.add "@group(" & $samplerGroup & ") @binding(" &
      $(2 * s.slot) & ") var " & s.name & "Tex: " &
      (if s.cube: "texture_cube<f32>" else: "texture_2d<f32>") &
      ";\n@group(" & $samplerGroup & ") @binding(" &
      $(2 * s.slot + 1) & ") var " & s.name & "Smp: sampler;\n"
  result.add storageDeclWgsl(st)
  # Module-scope private state (see proc doc).
  result.add "var<private> fragColor: vec4f;\n" &
             "var<private> fragTexCoord: vec2f;\n"
  if st.fragment:
    result.add "var<private> rayndlFragCoord: vec4f;\n" &
               "var<private> rayndlFragDepth: f32;\n" &
               "var<private> rayndlFrontFacing: bool;\n"
    for o in outs:
      if o.name notin ["fragColor", "fragTexCoord"]:
        result.add "var<private> " & wgslPrivateName(o.name) &
                   ": " & wgslType(o.glslType) & ";\n"
  else:
    result.add "var<private> rayndlPosition: vec4f;\n" &
               "var<private> rayndlPointSize: f32;\n" &
               "var<private> rayndlInstanceId: i32;\n" &
               "var<private> rayndlVertexId: i32;\n"
    for a in st.attribs:
      result.add "var<private> " & wgslPrivateName(a.name) & ": " &
                 wgslType(a.glslType) & ";\n"
  for v in customs:
    result.add "var<private> " & wgslPrivateName(v.name) & ": " &
               varyingType(v) & ";\n"
  if "inverse" notin declared and containsCall(allCode, "inverse"):
    result.add WgslInverseHelpers
  for g in st.globals:
    result.add wgslTransformGlobal(g, st)
  result.add "fn rayndlMainBody() {\n" &
             transformBody(st.body, st, tlWgsl) & "}\n"
  if st.fragment:
    result.add "@fragment fn main(in: FSIn) -> FSOut {\n"
    result.add "    rayndlFragCoord = in.rayndlFragPosition;\n"
    if frontFacing:
      result.add "    rayndlFrontFacing = in.rayndlFrontFacingIn;\n"
    var outNames: seq[string]
    for o in outs: outNames.add o.name
    if "fragColor" notin outNames:
      result.add "    fragColor = in.rayndlInColor;\n"
    if "fragTexCoord" notin outNames:
      result.add "    fragTexCoord = in.rayndlInUV;\n"
    for v in customs:
      if v.name in st.droppedVaryings:
        result.add "    " & wgslPrivateName(v.name) & " = " &
          (if v.arrayLen > 0:
             "array<" & wgslType(v.glslType) & ", " &
               $v.arrayLen & ">()"
           else: zeroInit(v.glslType, tlWgsl)) & ";\n"
      else:
        result.add copyIn(v)
    for o in outs:
      result.add "    " & wgslPrivateName(o.name) & " = " &
                 zeroInit(o.glslType, tlWgsl) & ";\n"
    if fragDepth:
      result.add "    rayndlFragDepth = in.rayndlFragPosition.z;\n"
    result.add "    rayndlMainBody();\n    var out: FSOut;\n"
    for o in outs:
      result.add "    out.rayndlOut_" & o.name & " = " &
                 wgslPrivateName(o.name) & ";\n"
    if fragDepth:
      result.add "    out.rayndlOutDepth = rayndlFragDepth;\n"
    result.add "    return out;\n}\n"
  else:
    result.add "@vertex fn main(in: VSIn) -> VSOut {\n"
    result.add "    rayndlPosition = " &
      (if staticVariant and instancedVariant:
         staticMvpExpr(st, tlWgsl) &
           " * mat4x4f(in.rayndlInInst0, in.rayndlInInst1, " &
           "in.rayndlInInst2, in.rayndlInInst3) * " &
           "vec4f(in.rayndlInModelPos.xyz, 1.0)"
       elif staticVariant:
         staticMvpExpr(st, tlWgsl) &
           " * vec4f(in.rayndlInModelPos.xyz, 1.0)"
       else: "in.rayndlInPos") & ";\n"
    result.add "    rayndlPointSize = 1.0;\n"
    if usesWord(st, "gl_InstanceID"):
      result.add "    rayndlInstanceId = " &
                 "i32(in.rayndlInstanceIndex);\n"
    if usesWord(st, "gl_VertexID"):
      result.add "    rayndlVertexId = i32(in.rayndlVertexIndex);\n"
    var srcNames = initTable[string, string]()
    srcNames["vertexColor"] = "in.rayndlInColor"
    srcNames["vertexTexCoord"] = "in.rayndlInUV"
    srcNames["vertexPosition"] = "in.rayndlInModelPos"
    srcNames["vertexNormal"] = "in.rayndlInNormal"
    srcNames["vertexTangent"] = "in.rayndlInTangent"
    srcNames["vertexTexCoord2"] = "in.rayndlInUV2"
    srcNames["vertexBoneIds"] =
      if staticVariant: "floor(in.rayndlInBoneIds * 255.0 + 0.5)"
      else: "in.rayndlInBoneIds"
    srcNames["vertexBoneWeights"] = "in.rayndlInBoneWeights"
    srcNames["instanceTransform"] =
      if staticVariant and not instancedVariant:
        staticModelExpr(st, tlWgsl)
      else:
        "mat4x4f(in.rayndlInInst0, in.rayndlInInst1, " &
        "in.rayndlInInst2, in.rayndlInInst3)"
    result.add attribLocalDecls(st, tlWgsl, srcNames,
                                declare = false)
    result.add "    fragColor = in.rayndlInColor;\n" &
               "    fragTexCoord = in.rayndlInUV;\n"
    for v in customs:
      result.add "    " & wgslPrivateName(v.name) & " = " &
        (if v.arrayLen > 0:
           "array<" & wgslType(v.glslType) & ", " & $v.arrayLen &
             ">()"
         else: zeroInit(v.glslType, tlWgsl)) & ";\n"
    result.add "    rayndlMainBody();\n    var out: VSOut;\n" &
               "    out.rayndlOutPosition = rayndlPosition;\n" &
               "    out.rayndlOutColor = fragColor;\n" &
               "    out.rayndlOutUV = fragTexCoord;\n"
    for v in customs:
      result.add copyOut(v)
    result.add "    return out;\n}\n"
  if wgslGenError.len > 0:
    shaderError("GLSL -> WGSL: " & wgslGenError)
    return ""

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
  varyings: seq[(string, int)] ## WGSL stage IO @location fields
  uniformSize: int             ## WGSL uniform block size (0 =
                               ## recompute with layoutUniforms)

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

proc reflectWgsl(code: string, fragment: bool): ReflectedStage =
  ## WGSL reflection for user/lights WGSL following the SDL_GPU
  ## group/binding convention (see module header): one
  ## var<uniform> struct in group 1/3 binding 0 (fields, nested
  ## structs and arrays flattened with WGSL uniform layout so
  ## GetShaderLocation works by name), texture/sampler pairs in
  ## group 0/2 at bindings 2*slot / 2*slot+1, storage buffers
  ## after the pairs, vertex @location inputs, stage varyings.
  ## Anything outside that convention is a clear error, not a
  ## silent descriptor mismatch.
  result.ok = true
  let stage = if fragment: 1 else: 0
  # Strip comments (WGSL block comments nest).
  var src = newStringOfCap(code.len)
  var ci = 0
  while ci < code.len:
    if ci + 1 < code.len and code[ci] == '/' and code[ci + 1] == '/':
      while ci < code.len and code[ci] != '\n': inc ci
    elif ci + 1 < code.len and code[ci] == '/' and
         code[ci + 1] == '*':
      var depth = 1
      ci += 2
      while ci < code.len and depth > 0:
        if ci + 1 < code.len and code[ci] == '/' and
           code[ci + 1] == '*':
          inc depth; ci += 2
        elif ci + 1 < code.len and code[ci] == '*' and
             code[ci + 1] == '/':
          dec depth; ci += 2
        else:
          if code[ci] == '\n': src.add '\n'
          inc ci
    else:
      src.add code[ci]
      inc ci
  type
    WgslField = object
      name, typ: string
      location: int
      alignAttr, sizeAttr: int
    WgslStruct = object
      name: string
      fields: seq[WgslField]
    WgslVar = object
      name, typ, addressSpace, access: string
      group, binding: int
  var structs: seq[WgslStruct]
  var aliases = initTable[string, string]()
  var constInts = initTable[string, int]()
  var vars: seq[WgslVar]
  var entryStage = ""      ## "vertex"/"fragment" of fn main
  var attribs: seq[(string, int)]
  var varyings: seq[(string, int)]
  proc findWgslStruct(name: string): int =
    for i, s in structs:
      if s.name == name: return i
    -1
  proc splitAngle(src: string): seq[string] =
    ## Top-level comma split inside <...>: splitTopCommas also
    ## tracks <> via bracket depth of ()[]{} only, so track here.
    var depth = 0
    var start = 0
    for i, c in src:
      case c
      of '<', '(', '[': inc depth
      of '>', ')', ']': dec depth
      of ',':
        if depth == 0:
          result.add src[start ..< i].strip()
          start = i + 1
      else: discard
    result.add src[start .. ^1].strip()
  proc parseAttrs(text: string): seq[tuple[name, args: string]] =
    var i = 0
    while i < text.len:
      if text[i] == '@':
        var j = i + 1
        while j < text.len and isIdentChar(text[j]): inc j
        let name = text[i + 1 ..< j]
        var args = ""
        var k = j
        while k < text.len and text[k] in Whitespace: inc k
        if k < text.len and text[k] == '(':
          var depth = 0
          var e = k
          while e < text.len:
            case text[e]
            of '(': inc depth
            of ')':
              dec depth
              if depth == 0: break
            else: discard
            inc e
          args = text[k + 1 ..< e].strip()
          j = e + 1
        result.add (name, args)
        i = j
      else:
        inc i
  proc attrInt(attrs: seq[tuple[name, args: string]],
               name: string): int =
    for (n, args) in attrs:
      if n == name:
        try: return parseInt(args.strip())
        except ValueError: return -1
    -1
  proc parseFields(inner: string): seq[WgslField] =
    for part in splitAngle(inner):
      let p = part.strip()
      if p.len == 0: continue
      let colon = p.rfind(':')
      if colon < 0: continue
      # Field name is the last identifier before the colon
      # (attributes precede it).
      let before = p[0 ..< colon].strip()
      var nameStart = before.len
      while nameStart > 0 and isIdentChar(before[nameStart - 1]):
        dec nameStart
      let attrs = parseAttrs(before[0 ..< nameStart])
      result.add WgslField(
        name: before[nameStart .. ^1],
        typ: p[colon + 1 .. ^1].strip(),
        location: attrInt(attrs, "location"),
        alignAttr: attrInt(attrs, "align"),
        sizeAttr: attrInt(attrs, "size"))
  # Top-level scan: attributes, then struct/alias/const/var/fn.
  var pos = 0
  proc skipWs() =
    while pos < src.len and src[pos] in Whitespace: inc pos
  proc readWord(): string =
    skipWs()
    let start = pos
    while pos < src.len and isIdentChar(src[pos]): inc pos
    src[start ..< pos]
  proc collectBalanced(open, close: char): string =
    ## Inner text of the balanced group at the cursor.
    skipWs()
    if pos >= src.len or src[pos] != open: return ""
    var depth = 0
    let start = pos + 1
    var i = pos
    while i < src.len:
      if src[i] == open: inc depth
      elif src[i] == close:
        dec depth
        if depth == 0:
          result = src[start ..< i]
          pos = i + 1
          return
      inc i
    result = src[start .. ^1]
    pos = src.len
  proc collectUntilSemi(): string =
    var depth = 0
    let start = pos
    var i = pos
    while i < src.len:
      case src[i]
      of '(', '[', '{': inc depth
      of ')', ']', '}': dec depth
      of ';':
        if depth == 0:
          result = src[start ..< i]
          pos = i + 1
          return
      else: discard
      inc i
    result = src[start .. ^1]
    pos = src.len
  while true:
    skipWs()
    if pos >= src.len: break
    if src[pos] == ';':
      inc pos
      continue
    # Attributes preceding the declaration.
    var attrText = ""
    while pos < src.len and src[pos] == '@':
      let start = pos
      inc pos
      discard readWord()
      skipWs()
      if pos < src.len and src[pos] == '(':
        discard collectBalanced('(', ')')
      attrText.add src[start ..< pos] & " "
      skipWs()
    let attrs = parseAttrs(attrText)
    let keyword = readWord()
    case keyword
    of "struct":
      let name = readWord()
      let inner = collectBalanced('{', '}')
      structs.add WgslStruct(name: name, fields: parseFields(inner))
    of "alias":
      let name = readWord()
      skipWs()
      if pos < src.len and src[pos] == '=': inc pos
      aliases[name] = collectUntilSemi().strip()
    of "const", "override":
      let name = readWord()
      let rest = collectUntilSemi()
      let eq = rest.find('=')
      if eq >= 0:
        let v = evalConstExpr(rest[eq + 1 .. ^1].strip(),
                              constInts, @[])
        if v >= 0: constInts[name] = v
    of "var":
      var addressSpace, access = ""
      skipWs()
      if pos < src.len and src[pos] == '<':
        let inner = collectBalanced('<', '>')
        let parts = splitAngle(inner)
        if parts.len > 0: addressSpace = parts[0]
        if parts.len > 1: access = parts[1]
      let name = readWord()
      skipWs()
      var typ = ""
      if pos < src.len and src[pos] == ':':
        inc pos
        typ = collectUntilSemi().strip()
        let eq = typ.find('=')
        if eq >= 0: typ = typ[0 ..< eq].strip()
      else:
        discard collectUntilSemi()
      vars.add WgslVar(name: name, typ: typ,
        addressSpace: addressSpace, access: access,
        group: attrInt(attrs, "group"),
        binding: attrInt(attrs, "binding"))
    of "fn":
      let name = readWord()
      let params = collectBalanced('(', ')')
      skipWs()
      var returnType = ""
      if src.continuesWith("->", pos):
        pos += 2
        # Return type runs to the body brace; attributes may
        # precede it (@builtin(position) vec4f).
        let brace = src.find('{', pos)
        if brace >= 0:
          returnType = src[pos ..< brace].strip()
          pos = brace
      discard collectBalanced('{', '}')
      if name == "main":
        for (n, _) in attrs:
          if n in ["vertex", "fragment"]: entryStage = n
        # Stage IO from parameters and the return type.
        for param in splitAngle(params):
          let p = param.strip()
          if p.len == 0: continue
          let colon = p.rfind(':')
          if colon < 0: continue
          let before = p[0 ..< colon].strip()
          var nameStart = before.len
          while nameStart > 0 and
                isIdentChar(before[nameStart - 1]):
            dec nameStart
          let pattrs = parseAttrs(before[0 ..< nameStart])
          let pname = before[nameStart .. ^1]
          let ptype = p[colon + 1 .. ^1].strip()
          let loc = attrInt(pattrs, "location")
          let structIdx = findWgslStruct(ptype)
          if structIdx >= 0:
            for f in structs[structIdx].fields:
              if f.location >= 0:
                if fragment: varyings.add (f.name, f.location)
                else: attribs.add (f.name, f.location)
          elif loc >= 0:
            if fragment: varyings.add (pname, loc)
            else: attribs.add (pname, loc)
        let rattrs = parseAttrs(returnType)
        var rtype = returnType
        # Strip leading attributes from the return type text.
        while rtype.startsWith("@"):
          let close = rtype.find(')')
          if close < 0: break
          rtype = rtype[close + 1 .. ^1].strip()
        let rloc = attrInt(rattrs, "location")
        let rstruct = findWgslStruct(rtype)
        if rstruct >= 0:
          for f in structs[rstruct].fields:
            if f.location >= 0 and not fragment:
              varyings.add (f.name, f.location)
        elif rloc >= 0 and not fragment:
          varyings.add ("main", rloc)
    of "enable", "diagnostic", "requires":
      discard collectUntilSemi()
    else:
      # Unknown top-level construct: skip to ';' or a block.
      var depth = 0
      while pos < src.len:
        case src[pos]
        of '{': inc depth
        of '}':
          dec depth
          if depth == 0:
            inc pos
            break
        of ';':
          if depth == 0:
            inc pos
            break
        else: discard
        inc pos
  if entryStage.len == 0:
    result.ok = false
    result.error = "no @vertex/@fragment fn main entry point " &
                   "found in WGSL"
    return
  if (entryStage == "fragment") != fragment:
    result.ok = false
    result.error = "WGSL fn main is @" & entryStage & " but a " &
      (if fragment: "fragment" else: "vertex") &
      " stage was requested (entrypoint is \"main\")"
    return
  result.attribs = attribs
  result.varyings = varyings
  # ---- type layout (WGSL uniform address space) ----
  proc resolveAlias(typ: string): string =
    result = typ.strip()
    for _ in 0 ..< 8:
      if result in aliases: result = aliases[result].strip()
      else: break
  proc baseGlslType(typ: string): string =
    ## Scalar/vector/matrix WGSL type -> GLSL type name, "" when
    ## not a host-shareable numeric type we can reflect.
    let t = resolveAlias(typ).replace(" ", "")
    case t
    of "f32": "float"
    of "i32": "int"
    of "u32": "uint"
    of "bool": "bool"
    of "vec2f", "vec2<f32>": "vec2"
    of "vec3f", "vec3<f32>": "vec3"
    of "vec4f", "vec4<f32>": "vec4"
    of "vec2i", "vec2<i32>": "ivec2"
    of "vec3i", "vec3<i32>": "ivec3"
    of "vec4i", "vec4<i32>": "ivec4"
    of "vec2u", "vec2<u32>": "uvec2"
    of "vec3u", "vec3<u32>": "uvec3"
    of "vec4u", "vec4<u32>": "uvec4"
    of "vec2<bool>": "bvec2"
    of "vec3<bool>": "bvec3"
    of "vec4<bool>": "bvec4"
    of "mat2x2f", "mat2x2<f32>": "mat2"
    of "mat3x3f", "mat3x3<f32>": "mat3"
    of "mat4x4f", "mat4x4<f32>": "mat4"
    else: ""
  proc roundUp(n, align: int): int =
    (n + align - 1) div align * align
  proc typeLayout(typ: string, depth: int = 0):
      tuple[align, size, stride: int, ok: bool] =
    ## Align/size/element-stride in the uniform address space.
    ## Matches layoutUniforms (std140) for scalar/vector/matrix/
    ## array-of-those; nested structs additionally round their
    ## size up to their (16-rounded) alignment, as WGSL requires.
    if depth > 16: return
    let t = resolveAlias(typ)
    let glsl = baseGlslType(t)
    if glsl.len > 0:
      if glsl in ["bool", "bvec2", "bvec3", "bvec4"]: return
      let comps = typeComponents(glsl)
      if isMatrixType(glsl):
        return (16, typeColumns(glsl) * 16,
                typeColumns(glsl) * 16, true)
      case comps
      of 1: return (4, 4, 16, true)
      of 2: return (8, 8, 16, true)
      of 3: return (16, 12, 16, true)
      else: return (16, 16, 16, true)
    if t.startsWith("array<") and t.endsWith(">"):
      let parts = splitAngle(t[6 ..< t.len - 1])
      if parts.len != 2: return # runtime-sized: not uniform
      let count = evalConstExpr(parts[1], constInts, @[])
      if count <= 0: return
      let elem = typeLayout(parts[0], depth + 1)
      if not elem.ok: return
      let align = roundUp(elem.align, 16)
      let stride = roundUp(elem.size, 16)
      return (align, stride * count, stride, true)
    let structIdx = findWgslStruct(t)
    if structIdx >= 0:
      var align = 1
      var offset = 0
      for f in structs[structIdx].fields:
        let fl = typeLayout(f.typ, depth + 1)
        if not fl.ok: return
        var falign = fl.align
        if f.alignAttr > 0: falign = max(falign, f.alignAttr)
        align = max(align, falign)
        offset = roundUp(offset, falign)
        offset += (if f.sizeAttr > 0: f.sizeAttr else: fl.size)
      align = roundUp(align, 16)
      let size = roundUp(offset, align)
      return (align, size, size, true)
  var flattenError = ""
  var flatUniforms: seq[UniformInfo]
  proc flattenUniform(typ, prefix: string, baseOffset: int,
                      depth: int = 0) =
    ## UniformInfo entries for one uniform value at baseOffset.
    if flattenError.len > 0 or depth > 16: return
    let t = resolveAlias(typ)
    let glsl = baseGlslType(t)
    if glsl.len > 0:
      if glsl in ["bool", "bvec2", "bvec3", "bvec4"]:
        flattenError = "bool uniform '" & prefix &
          "' is not host-shareable in WGSL"
        return
      let layout = typeLayout(t)
      flatUniforms.add UniformInfo(name: prefix,
        blockName: prefix, glslType: glsl, stage: stage,
        offset: baseOffset, size: layout.size,
        arrayStride: layout.stride)
      return
    if t.startsWith("array<") and t.endsWith(">"):
      let parts = splitAngle(t[6 ..< t.len - 1])
      if parts.len != 2:
        flattenError = "runtime-sized array uniform '" & prefix &
          "' is not valid in the uniform address space"
        return
      let count = evalConstExpr(parts[1], constInts, @[])
      if count <= 0:
        flattenError = "cannot resolve array size of uniform '" &
          prefix & "': " & parts[1]
        return
      let elemType = resolveAlias(parts[0])
      let elemGlsl = baseGlslType(elemType)
      let layout = typeLayout(t)
      if not layout.ok:
        flattenError = "unsupported uniform array type '" & typ &
          "' for '" & prefix & "'"
        return
      if elemGlsl.len > 0:
        if elemGlsl in ["bool", "bvec2", "bvec3", "bvec4"]:
          flattenError = "bool uniform array '" & prefix &
            "' is not host-shareable in WGSL"
          return
        flatUniforms.add UniformInfo(name: prefix,
          blockName: prefix, glslType: elemGlsl,
          arrayLen: count, blockArrayLen: count, stage: stage,
          offset: baseOffset,
          size: typeLayout(elemType).size,
          arrayStride: layout.stride)
      elif findWgslStruct(elemType) >= 0:
        for i in 0 ..< count:
          flattenUniform(elemType, prefix & "[" & $i & "]",
                         baseOffset + i * layout.stride,
                         depth + 1)
      else:
        flattenError = "unsupported uniform array element type '" &
          parts[0] & "' for '" & prefix & "'"
      return
    let structIdx = findWgslStruct(t)
    if structIdx >= 0:
      var offset = baseOffset
      for f in structs[structIdx].fields:
        let fl = typeLayout(f.typ, depth + 1)
        if not fl.ok:
          flattenError = "unsupported uniform field type '" &
            f.typ & "' for '" &
            (if prefix.len > 0: prefix & "." else: "") & f.name &
            "'"
          return
        var falign = fl.align
        if f.alignAttr > 0: falign = max(falign, f.alignAttr)
        offset = roundUp(offset - baseOffset, falign) + baseOffset
        flattenUniform(f.typ,
          if prefix.len > 0: prefix & "." & f.name else: f.name,
          offset, depth + 1)
        offset += (if f.sizeAttr > 0: f.sizeAttr else: fl.size)
      return
    flattenError = "unsupported uniform type '" & typ & "' for '" &
      prefix & "'"
  # ---- resources ----
  let samplerGroup = if fragment: 2 else: 0
  let uniformGroup = if fragment: 3 else: 1
  type ResVar = object
    v: WgslVar
    kind: string # texture/sampler/storage/uniform
    cube: bool
  var resources: seq[ResVar]
  for v in vars:
    let t = resolveAlias(v.typ).replace(" ", "")
    if v.addressSpace == "uniform":
      resources.add ResVar(v: v, kind: "uniform")
    elif v.addressSpace == "storage":
      resources.add ResVar(v: v, kind: "storage")
    elif t.startsWith("texture_storage"):
      result.ok = false
      result.error = "storage texture '" & v.name &
        "' is not supported in graphics shaders"
      return
    elif t.startsWith("texture_"):
      resources.add ResVar(v: v, kind: "texture",
        cube: t.startsWith("texture_cube") or
              t.startsWith("texture_depth_cube"))
    elif t in ["sampler", "sampler_comparison"]:
      resources.add ResVar(v: v, kind: "sampler")
    elif v.group >= 0 or v.binding >= 0:
      result.ok = false
      result.error = "unsupported resource variable '" & v.name &
        "' of type '" & v.typ & "'"
      return
    # else: private/workgroup variable, not a resource.
  var textures, samplers, storages, uniforms: seq[ResVar]
  for r in resources:
    if r.v.group < 0 or r.v.binding < 0:
      result.ok = false
      result.error = "resource '" & r.v.name &
        "' needs @group/@binding (SDL_GPU WGSL convention)"
      return
    case r.kind
    of "texture": textures.add r
    of "sampler": samplers.add r
    of "storage": storages.add r
    else: uniforms.add r
  textures.sort(proc(a, b: ResVar): int = cmp(a.v.binding,
                                              b.v.binding))
  samplers.sort(proc(a, b: ResVar): int = cmp(a.v.binding,
                                              b.v.binding))
  storages.sort(proc(a, b: ResVar): int = cmp(a.v.binding,
                                              b.v.binding))
  for i, r in textures:
    if r.v.group != samplerGroup or r.v.binding != 2 * i:
      result.ok = false
      result.error = "sampled texture '" & r.v.name & "' must be " &
        "@group(" & $samplerGroup & ") @binding(" & $(2 * i) &
        ") (SDL_GPU WGSL order: texture/sampler pairs in slot " &
        "order, then storage buffers)"
      return
  if samplers.len != textures.len:
    result.ok = false
    result.error = "WGSL declares " & $textures.len &
      " sampled textures but " & $samplers.len &
      " samplers; SDL_GPU binds them as pairs"
    return
  for i, r in samplers:
    if r.v.group != samplerGroup or r.v.binding != 2 * i + 1:
      result.ok = false
      result.error = "sampler '" & r.v.name & "' must be " &
        "@group(" & $samplerGroup & ") @binding(" & $(2 * i + 1) &
        ") (SDL_GPU WGSL order: texture/sampler pairs in slot " &
        "order, then storage buffers)"
      return
  for i, r in storages:
    if r.v.group != samplerGroup or
       r.v.binding != 2 * textures.len + i:
      result.ok = false
      result.error = "storage buffer '" & r.v.name & "' must be " &
        "@group(" & $samplerGroup & ") @binding(" &
        $(2 * textures.len + i) &
        ") (SDL_GPU WGSL order: texture/sampler pairs in slot " &
        "order, then storage buffers)"
      return
    result.storage.add StorageInfo(blockName: r.v.name,
      instance: r.v.name, decl: r.v.typ,
      glBinding: textures.len + i,
      readonly: r.v.access != "read_write", stage: stage)
  proc samplerPairName(texName, smpName: string): string =
    var tex = texName
    var smp = smpName
    if tex.endsWith("Texture") and tex.len > 7:
      tex.setLen(tex.len - 7)
    elif tex.endsWith("Tex") and tex.len > 3:
      tex.setLen(tex.len - 3)
    if smp.endsWith("Sampler") and smp.len > 7:
      smp.setLen(smp.len - 7)
    elif smp.endsWith("Smp") and smp.len > 3:
      smp.setLen(smp.len - 3)
    if tex == smp: tex
    elif texName.endsWith("Tex") or texName.endsWith("Texture"): tex
    else: texName
  for i, r in textures:
    result.samplers.add SamplerInfo(
      name: samplerPairName(r.v.name, samplers[i].v.name),
      slot: i, stage: stage, cube: r.cube)
  if uniforms.len > 1:
    result.ok = false
    result.error = "WGSL declares " & $uniforms.len &
      " uniform buffers; SDL_GPU graphics shaders bind one per " &
      "stage (@group(" & $uniformGroup & ") @binding(0))"
    return
  if uniforms.len == 1:
    let u = uniforms[0].v
    if u.group != uniformGroup or u.binding != 0:
      result.ok = false
      result.error = "uniform buffer '" & u.name & "' must be " &
        "@group(" & $uniformGroup & ") @binding(0) " &
        "(SDL_GPU WGSL convention)"
      return
    let layout = typeLayout(u.typ)
    if not layout.ok:
      result.ok = false
      result.error = "unsupported uniform buffer type '" & u.typ &
        "' for '" & u.name & "'"
      return
    # A struct uniform block flattens to its field names (like
    # SPIR-V/MSL reflection); anything else keeps the var name.
    if findWgslStruct(resolveAlias(u.typ)) >= 0:
      flattenUniform(u.typ, "", 0)
    else:
      flattenUniform(u.typ, u.name, 0)
    if flattenError.len > 0:
      result.ok = false
      result.error = flattenError
      return
    result.uniforms = flatUniforms
    result.uniformSize = roundUp(layout.size, 16)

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
  if lower.endsWith(".wgsl"): return skWgsl
  let code = input.code
  if code.contains("@vertex") or code.contains("@fragment") or
     (code.contains("@group(") and code.contains("@binding(")):
    return skWgsl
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
  varyings: seq[(string, int)] ## reflected WGSL stage IO
  attribMask: uint32
  actualAttribMask: uint32 ## reflected input locations only
                           ## (SPIR-V/MSL/WGSL; 0 for GLSL/DXIL)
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
  of skWgsl:
    if (formats and FMT_WGSL) == 0:
      shaderError(input.origin & ": WGSL " & stageName &
        " shader, but this backend does not accept WGSL " &
        "(WebGPU only; ship GLSL source or the native format " &
        "for this backend instead)")
      result.ok = false; return
    code = input.code; format = FMT_WGSL
    entrypoint = "main"
    let reflected = reflectWgsl(code, fragment)
    if not reflected.ok:
      shaderError(input.origin & ": " & reflected.error)
      result.ok = false; return
    result.uniforms = reflected.uniforms
    result.samplers = reflected.samplers
    result.storage = reflected.storage
    result.varyings = reflected.varyings
    for (aname, loc) in reflected.attribs:
      result.attribs.add VaryingInfo(name: aname, glslType: "vec4")
      if loc >= 0 and loc < 14: # 13 = instance tint
        result.attribMask = result.attribMask or (1'u32 shl loc)
        result.actualAttribMask =
          result.actualAttribMask or (1'u32 shl loc)
    result.uniformSize = reflected.uniformSize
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
    elif (formats and FMT_WGSL) != 0:
      # WebGPU: only WGSL is available there, and the transpiler
      # needs no external compiler.
      code = generateWgsl(st)
      if code.len == 0:
        result.ok = false; return
      format = FMT_WGSL
      entrypoint = "main"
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
  elif (formats and FMT_WGSL) != 0:
    code = generateWgsl(st, staticVariant = true,
                        instancedVariant = instanced)
    if code.len == 0: return false
    format = FMT_WGSL; entrypoint = "main"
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
  ## some lighting model shaders). vsCode is a precompiled
  ## SPIR-V/MSL/WGSL vertex stage with the same sampler count as the shader's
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
  if built.kind notin {skSpirv, skMsl, skWgsl} or not inputsOk or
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
  # precompiled SPIR-V/MSL/WGSL stage whose inputs fit the static
  # layouts (no clip position, bone ids or instance columns) is
  # itself static-capable; anything else stays on the CPU path.
  if hasVsGlsl:
    gpu.ensureVariant = proc(sh: CustomShader, idx: int): bool =
      buildStaticVariant(entry, idx)
  elif builtVs.gpuShader != nil and
       builtVs.kind in {skSpirv, skMsl, skWgsl} and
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
  ## locations. Accepts .spv/.msl/.dxil/.wgsl and GLSL/HLSL/MSL/WGSL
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
