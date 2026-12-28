## rlgl.nim — the complete rlgl API (raylib 5.5 rlgl.h, 156 RLAPI
## functions; rlSetBlendFactors/rlSetBlendFactorsSeparate live in
## customshaders.nim and rlSetClipPlanes/rlGetCullDistanceNear/Far
## in camera3d.nim) on top of SDL_GPU. Everything is in English,
## ids are rayndl handles, and every command has real equivalent
## semantics mapped to SDL_GPU — there are no empty stubs. Where
## SDL_GPU has no direct equivalent, the best real equivalent is
## implemented and the difference is documented here, precisely:
##
## ## How drawing works
##
## Immediate mode (rlBegin/rlVertex*/rlEnd) accumulates into the
## active rlRenderBatch exactly like rlgl: the push/pop transform
## is applied per vertex on the CPU, modelview/projection at flush
## time. The batch is flushed by rlDrawRenderBatchActive, by state
## changes that would otherwise capture the vertices (texture,
## shader, framebuffer, blend, scissor, depth, cull, wireframe,
## viewport, color mask), automatically before any regular rayndl
## draw or target switch (backend beforeBatchHook), and at
## EndDrawing. Flushed vertices go into the backend clip-space
## batch, so texture/blend/scissor/depth/cull/color-mask/viewport
## are real GPU pipeline state. Matrices are OpenGL-convention
## (column-major, clip z in [-w, w]); the z range is converted to
## Vulkan/Metal [0, w] when emitting.
##
## Matrix defaults follow the rayndl frame: in 2D the projection
## is rlOrtho(0, targetW, targetH, 0) (pixel coordinates, y down)
## with the Camera2D transform as modelview when one is active; in
## BeginMode3D the modelview/projection are the camera's. Explicit
## matrix commands override the defaults until the camera/target
## changes (raylib's core resets them the same way). Depth test
## defaults to on in 3D, off in 2D, unless toggled explicitly.
##
## Wireframe and point mode are emulated on the CPU (triangles and
## quads become line outlines / small quads, line width > 1 becomes
## thick quads): SDL_GPU does have GPU_FILLMODE_LINE, but on Vulkan
## it needs the fillModeNonSolid feature, which is absent on some
## devices rayndl targets and would fail pipeline creation there.
## Smooth lines have no SDL_GPU equivalent; the state is tracked
## and MSAA (FLAG_MSAA_4X_HINT) is the available antialiasing.
## Backface culling is real pipeline state; front faces are
## counter-clockwise in eye space, as in OpenGL.
##
## Vertex buffers/VAOs keep a CPU mirror plus a real SDL_GPU
## buffer; rlDrawVertexArray* interprets the attributes on the CPU
## (position/texcoord/color; normals are stored but the default
## shader does not use them, and custom vertex shaders read
## vertexNormal as zero — see customshaders.nim) and emits through
## the same batch, so instancing divisors, state pointers and
## default attributes all behave as in rlgl. Element indices are
## unsigned short, as in rlgl's rlDrawVertexArrayElements.
##
## ## Textures, framebuffers
##
## rlLoadTexture stores uncompressed formats as RGBA8 (float/half
## formats keep a float GPU format: R32, R16, RGBA16F, RGBA32F;
## 3-channel float becomes 4-channel), like textures.nim, so
## grayscale swizzling matches raylib. DXT1/3/5 and ASTC upload
## raw as BC1/2/3 / ASTC when the GPU supports them; ETC1/ETC2/
## PVRT have no SDL_GPU format and fail with a logged error and
## id 0. Textures are allocated with a full mip chain when the
## format allows color-target usage, so rlGenTextureMipmaps works
## after the fact. rlTextureParameters anisotropic filtering
## degrades to trilinear while the device anisotropy feature is
## disabled (same limitation as SetTextureFilter); mirror-clamp
## wrap maps to mirrored repeat (SDL_GPU has no mirror-clamp).
##
## Framebuffers are attachment sets rendered through the backend
## segment system (color channel 0 + depth; cubemap faces and mip
## levels are real render targets). Multiple render targets
## (rlActiveDrawBuffers > 1) are recorded but only channel 0 is
## rendered — the backend pipeline has a single color target, so
## deferred-rendering shaders writing several outputs do not work.
## Stencil attachments are recorded but not rendered into (the
## depth format has no stencil and rlgl exposes no stencil state).
## rlBlitFramebuffer follows rlgl.h literally: the "width/height"
## parameters are passed to glBlitFramebuffer as the second corner,
## so they are corner coordinates, not extents. Color blits scale
## with nearest filtering; depth blits copy unscaled regions.
##
## ## Shaders and compute
##
## Graphics shader programs are built with customshaders.nim
## (LoadShaderFromMemory): GLSL raylib-style, SPIR-V, MSL and DXIL
## are accepted with the conventions documented there.
## rlEnableShader/rlSetShader also accept a raylib Shader.id from
## LoadShader directly. Uniform locations are the opaque values
## from rlGetLocationUniform / shader locs; rlSetUniformMatrices
## with count > 1 writes through the array uniform when it was
## declared as a mat4 array (std140 stride), otherwise only the
## first matrix is guaranteed. rlSetUniformSampler binds the
## texture to the sampler slot (registering it in a texture unit,
## as rlgl does).
##
## Compute shaders are real SDL_GPU compute pipelines. Accepted
## code: SPIR-V binary (bindings/thread count reflected), MSL
## source (kernel entry "main0"/"main", thread count parsed from
## a `// threadcount: x y z` comment, default 1x1x1), DXIL binary,
## and raylib-style GLSL compute (#version 430 with
## layout(binding=N) buffer/image/uniform declarations), which is
## rewritten to GLSL 450 with SDL_GPU descriptor sets and compiled
## with an external glslc/glslangValidator when one is found (same
## policy as customshaders.nim; without a compiler, GLSL compute
## fails with a logged error and precompiled SPIR-V should be
## shipped). SDL_GPU binding convention for authored SPIR-V:
## set 0 = sampled textures, then readonly storage textures, then
## readonly storage buffers; set 1 = readwrite storage textures,
## then readwrite storage buffers; set 2 binding 0 = uniform
## block. rlBindShaderBuffer/rlBindImageTexture indices are the
## GLSL layout(binding=N) values (for SPIR-V, the binding numbers
## in order within each category). SSBOs are real SDL_GPU storage
## buffers (read/write/copy/update are GPU operations, queued in
## drawing order inside a frame, synchronous outside). Binding an
## SSBO for a *graphics* shader works on Vulkan: a vertex/fragment
## shader declaring `layout(std430, binding = N) buffer ...` reads
## the buffer bound with rlBindShaderBuffer(id, N) (the raylib
## Game-of-Life render pass). On Metal/D3D12 graphics SSBOs are
## not supported yet and such shaders fail to load with a logged
## error instead of crashing.
##
## ## Ids and integration
##
## rlgl ids are rayndl handles from one counter (starting at
## 100000, so they never alias raylib Texture/Shader ids). The
## two id spaces interoperate through the backend id registry:
## every texture/framebuffer/mesh-VAO created by the library
## registers its public id, so rlSetTexture(font.texture.id),
## rlEnableTexture(perlinNoiseMap.id),
## rlEnableVertexArray(mesh.vaoId), a RenderTexture2D assembled
## from rlLoadFramebuffer/rlLoadTexture ids passed to
## BeginTextureMode/DrawTextureRec, and rlEnableFramebuffer(
## renderTexture.id) all resolve to the real GPU objects, as in
## raylib where the id IS the GL object. rlRegisterTexture /
## rlRegisterRenderTexture remain for explicit registration.
## Shader.id values work without registration.
##
## rlSetUniformSampler(loc, value): raylib's own examples pass a
## texture *unit* (0/1/2 in deferred_render, 1 in
## vertex_displacement), not a texture id, so values below 16 are
## treated as units: the sampler is bound to whatever texture is
## enabled in that unit (rlActiveTextureSlot + rlEnableTexture),
## now and on later rebinds. Real texture ids (>= 100000 from
## rlgl, or a registered raylib Texture.id >= 16) bind directly.
## rlReadTexturePixels/rlReadScreenPixels return calloc'd memory:
## free it with MemFree. Readbacks inside a frame return the last
## completed GPU contents (queued draws of the current frame are
## not included); call them after EndDrawing for current pixels.
##
## rlglInit is called automatically on first use after InitWindow
## (raylib's core calls it for you); rlglClose releases everything
## rlgl created. rlGetVersion reports RL_OPENGL_43: that is the
## rlgl feature level emulated (compute shaders and SSBOs exist),
## not an OpenGL version — there is no OpenGL here.

import std/[math, os, sequtils, strutils, tables]
# External shader compilers run as child processes on desktop. On
# Android there is no glslc/dxc to run (and osproc's posix_spawn is
# unavailable in bionic before API 28), so compilation reports
# "compiler not found" and callers fall back to embedded shaders.
when defined(android) or defined(emscripten):
  proc runCompiler(cmd: string): tuple[output: string, exitCode: int] =
    ("", 1)
else:
  import std/osproc
  proc runCompiler(cmd: string): tuple[output: string, exitCode: int] =
    execCmdEx(cmd, options = {poStdErrToStdOut})

import ./types
import ./backend
import ./customshaders
import ./images
import sdl3 except Color, GamepadButton, GamepadAxis, Texture, BlendMode,
  PixelFormat

# ------------------------------------------------------------ constants
# Values identical to rlgl.h. RL_ZERO..RL_FUNC_REVERSE_SUBTRACT and
# RL_MAX_SHADER_LOCATIONS are already defined in customshaders.nim.
const
  RL_DEFAULT_BATCH_BUFFER_ELEMENTS* = 8192
  RL_DEFAULT_BATCH_BUFFERS* = 1
  RL_DEFAULT_BATCH_DRAWCALLS* = 256
  RL_DEFAULT_BATCH_MAX_TEXTURE_UNITS* = 4
  RL_MAX_MATRIX_STACK_SIZE* = 32
  RL_CULL_DISTANCE_NEAR* = 0.01
  RL_CULL_DISTANCE_FAR* = 1000.0

  RL_TEXTURE_WRAP_S* = 0x2802
  RL_TEXTURE_WRAP_T* = 0x2803
  RL_TEXTURE_MAG_FILTER* = 0x2800
  RL_TEXTURE_MIN_FILTER* = 0x2801
  RL_TEXTURE_FILTER_NEAREST* = 0x2600
  RL_TEXTURE_FILTER_LINEAR* = 0x2601
  RL_TEXTURE_FILTER_MIP_NEAREST* = 0x2700
  RL_TEXTURE_FILTER_NEAREST_MIP_LINEAR* = 0x2702
  RL_TEXTURE_FILTER_LINEAR_MIP_NEAREST* = 0x2701
  RL_TEXTURE_FILTER_MIP_LINEAR* = 0x2703
  RL_TEXTURE_FILTER_ANISOTROPIC* = 0x3000
  RL_TEXTURE_MIPMAP_BIAS_RATIO* = 0x4000
  RL_TEXTURE_WRAP_REPEAT* = 0x2901
  RL_TEXTURE_WRAP_CLAMP* = 0x812F
  RL_TEXTURE_WRAP_MIRROR_REPEAT* = 0x8370
  RL_TEXTURE_WRAP_MIRROR_CLAMP* = 0x8742

  RL_MODELVIEW* = 0x1700
  RL_PROJECTION* = 0x1701
  RL_TEXTURE* = 0x1702

  RL_LINES* = 0x0001
  RL_TRIANGLES* = 0x0004
  RL_QUADS* = 0x0007

  RL_UNSIGNED_BYTE* = 0x1401
  RL_FLOAT* = 0x1406
  RL_UNSIGNED_SHORT* = 0x1403 ## GL_UNSIGNED_SHORT (element indices)
  RL_UNSIGNED_INT* = 0x1405

  RL_STREAM_DRAW* = 0x88E0
  RL_STREAM_READ* = 0x88E1
  RL_STREAM_COPY* = 0x88E2
  RL_STATIC_DRAW* = 0x88E4
  RL_STATIC_READ* = 0x88E5
  RL_STATIC_COPY* = 0x88E6
  RL_DYNAMIC_DRAW* = 0x88E8
  RL_DYNAMIC_READ* = 0x88E9
  RL_DYNAMIC_COPY* = 0x88EA

  RL_FRAGMENT_SHADER* = 0x8B30
  RL_VERTEX_SHADER* = 0x8B31
  RL_COMPUTE_SHADER* = 0x91B9

  RL_BLEND_EQUATION* = 0x8009
  RL_BLEND_EQUATION_RGB* = 0x8009
  RL_BLEND_EQUATION_ALPHA* = 0x883D
  RL_BLEND_DST_RGB* = 0x80C8
  RL_BLEND_SRC_RGB* = 0x80C9
  RL_BLEND_DST_ALPHA* = 0x80CA
  RL_BLEND_SRC_ALPHA* = 0x80CB
  RL_BLEND_COLOR* = 0x8005

  RL_READ_FRAMEBUFFER* = 0x8CA8
  RL_DRAW_FRAMEBUFFER* = 0x8CA9
  RL_FRAMEBUFFER* = 0x8D40 ## GL_FRAMEBUFFER (read+draw)

  RL_COLOR_BUFFER_BIT* = 0x00004000
  RL_DEPTH_BUFFER_BIT* = 0x00000100
  RL_STENCIL_BUFFER_BIT* = 0x00000400

  # Client-state array types for rlEnableStatePointer (GL values;
  # raylib's rmodels.c passes these).
  RL_VERTEX_ARRAY* = 0x8074
  RL_NORMAL_ARRAY* = 0x8075
  RL_COLOR_ARRAY* = 0x8076
  RL_TEXTURE_COORD_ARRAY* = 0x8078

  RL_DEFAULT_SHADER_ATTRIB_LOCATION_POSITION* = 0
  RL_DEFAULT_SHADER_ATTRIB_LOCATION_TEXCOORD* = 1
  RL_DEFAULT_SHADER_ATTRIB_LOCATION_NORMAL* = 2
  RL_DEFAULT_SHADER_ATTRIB_LOCATION_COLOR* = 3
  RL_DEFAULT_SHADER_ATTRIB_LOCATION_TANGENT* = 4
  RL_DEFAULT_SHADER_ATTRIB_LOCATION_TEXCOORD2* = 5
  RL_DEFAULT_SHADER_ATTRIB_LOCATION_INDICES* = 6

# ---------------------------------------------------------------- enums
# Names and values identical to rlgl.h.
type
  rlGlVersion* = enum
    RL_OPENGL_11 = 1
    RL_OPENGL_21
    RL_OPENGL_33
    RL_OPENGL_43
    RL_OPENGL_ES_20
    RL_OPENGL_ES_30

  rlTraceLogLevel* = enum
    RL_LOG_ALL = 0
    RL_LOG_TRACE
    RL_LOG_DEBUG
    RL_LOG_INFO
    RL_LOG_WARNING
    RL_LOG_ERROR
    RL_LOG_FATAL
    RL_LOG_NONE

  rlPixelFormat* = enum
    RL_PIXELFORMAT_UNCOMPRESSED_GRAYSCALE = 1
    RL_PIXELFORMAT_UNCOMPRESSED_GRAY_ALPHA
    RL_PIXELFORMAT_UNCOMPRESSED_R5G6B5
    RL_PIXELFORMAT_UNCOMPRESSED_R8G8B8
    RL_PIXELFORMAT_UNCOMPRESSED_R5G5B5A1
    RL_PIXELFORMAT_UNCOMPRESSED_R4G4B4A4
    RL_PIXELFORMAT_UNCOMPRESSED_R8G8B8A8
    RL_PIXELFORMAT_UNCOMPRESSED_R32
    RL_PIXELFORMAT_UNCOMPRESSED_R32G32B32
    RL_PIXELFORMAT_UNCOMPRESSED_R32G32B32A32
    RL_PIXELFORMAT_UNCOMPRESSED_R16
    RL_PIXELFORMAT_UNCOMPRESSED_R16G16B16
    RL_PIXELFORMAT_UNCOMPRESSED_R16G16B16A16
    RL_PIXELFORMAT_COMPRESSED_DXT1_RGB
    RL_PIXELFORMAT_COMPRESSED_DXT1_RGBA
    RL_PIXELFORMAT_COMPRESSED_DXT3_RGBA
    RL_PIXELFORMAT_COMPRESSED_DXT5_RGBA
    RL_PIXELFORMAT_COMPRESSED_ETC1_RGB
    RL_PIXELFORMAT_COMPRESSED_ETC2_RGB
    RL_PIXELFORMAT_COMPRESSED_ETC2_EAC_RGBA
    RL_PIXELFORMAT_COMPRESSED_PVRT_RGB
    RL_PIXELFORMAT_COMPRESSED_PVRT_RGBA
    RL_PIXELFORMAT_COMPRESSED_ASTC_4x4_RGBA
    RL_PIXELFORMAT_COMPRESSED_ASTC_8x8_RGBA

  rlTextureFilter* = enum
    RL_TEXTURE_FILTER_POINT = 0
    RL_TEXTURE_FILTER_BILINEAR
    RL_TEXTURE_FILTER_TRILINEAR
    RL_TEXTURE_FILTER_ANISOTROPIC_4X
    RL_TEXTURE_FILTER_ANISOTROPIC_8X
    RL_TEXTURE_FILTER_ANISOTROPIC_16X

  rlBlendMode* = enum
    RL_BLEND_ALPHA = 0
    RL_BLEND_ADDITIVE
    RL_BLEND_MULTIPLIED
    RL_BLEND_ADD_COLORS
    RL_BLEND_SUBTRACT_COLORS
    RL_BLEND_ALPHA_PREMULTIPLY
    RL_BLEND_CUSTOM
    RL_BLEND_CUSTOM_SEPARATE

  rlShaderLocationIndex* = enum
    RL_SHADER_LOC_VERTEX_POSITION = 0
    RL_SHADER_LOC_VERTEX_TEXCOORD01
    RL_SHADER_LOC_VERTEX_TEXCOORD02
    RL_SHADER_LOC_VERTEX_NORMAL
    RL_SHADER_LOC_VERTEX_TANGENT
    RL_SHADER_LOC_VERTEX_COLOR
    RL_SHADER_LOC_MATRIX_MVP
    RL_SHADER_LOC_MATRIX_VIEW
    RL_SHADER_LOC_MATRIX_PROJECTION
    RL_SHADER_LOC_MATRIX_MODEL
    RL_SHADER_LOC_MATRIX_NORMAL
    RL_SHADER_LOC_VECTOR_VIEW
    RL_SHADER_LOC_COLOR_DIFFUSE
    RL_SHADER_LOC_COLOR_SPECULAR
    RL_SHADER_LOC_COLOR_AMBIENT
    RL_SHADER_LOC_MAP_ALBEDO
    RL_SHADER_LOC_MAP_METALNESS
    RL_SHADER_LOC_MAP_NORMAL
    RL_SHADER_LOC_MAP_ROUGHNESS
    RL_SHADER_LOC_MAP_OCCLUSION
    RL_SHADER_LOC_MAP_EMISSION
    RL_SHADER_LOC_MAP_HEIGHT
    RL_SHADER_LOC_MAP_CUBEMAP
    RL_SHADER_LOC_MAP_IRRADIANCE
    RL_SHADER_LOC_MAP_PREFILTER
    RL_SHADER_LOC_MAP_BRDF

  rlShaderUniformDataType* = enum
    RL_SHADER_UNIFORM_FLOAT = 0
    RL_SHADER_UNIFORM_VEC2
    RL_SHADER_UNIFORM_VEC3
    RL_SHADER_UNIFORM_VEC4
    RL_SHADER_UNIFORM_INT
    RL_SHADER_UNIFORM_IVEC2
    RL_SHADER_UNIFORM_IVEC3
    RL_SHADER_UNIFORM_IVEC4
    RL_SHADER_UNIFORM_UINT
    RL_SHADER_UNIFORM_UIVEC2
    RL_SHADER_UNIFORM_UIVEC3
    RL_SHADER_UNIFORM_UIVEC4
    RL_SHADER_UNIFORM_SAMPLER2D

  rlShaderAttributeDataType* = enum
    RL_SHADER_ATTRIB_FLOAT = 0
    RL_SHADER_ATTRIB_VEC2
    RL_SHADER_ATTRIB_VEC3
    RL_SHADER_ATTRIB_VEC4

  rlFramebufferAttachType* = enum
    RL_ATTACHMENT_COLOR_CHANNEL0 = 0
    RL_ATTACHMENT_COLOR_CHANNEL1 = 1
    RL_ATTACHMENT_COLOR_CHANNEL2 = 2
    RL_ATTACHMENT_COLOR_CHANNEL3 = 3
    RL_ATTACHMENT_COLOR_CHANNEL4 = 4
    RL_ATTACHMENT_COLOR_CHANNEL5 = 5
    RL_ATTACHMENT_COLOR_CHANNEL6 = 6
    RL_ATTACHMENT_COLOR_CHANNEL7 = 7
    RL_ATTACHMENT_DEPTH = 100
    RL_ATTACHMENT_STENCIL = 200

  rlFramebufferAttachTextureType* = enum
    RL_ATTACHMENT_CUBEMAP_POSITIVE_X = 0
    RL_ATTACHMENT_CUBEMAP_NEGATIVE_X = 1
    RL_ATTACHMENT_CUBEMAP_POSITIVE_Y = 2
    RL_ATTACHMENT_CUBEMAP_NEGATIVE_Y = 3
    RL_ATTACHMENT_CUBEMAP_POSITIVE_Z = 4
    RL_ATTACHMENT_CUBEMAP_NEGATIVE_Z = 5
    RL_ATTACHMENT_TEXTURE2D = 100
    RL_ATTACHMENT_RENDERBUFFER = 200

  rlCullMode* = enum
    RL_CULL_FACE_FRONT = 0
    RL_CULL_FACE_BACK

const
  RL_SHADER_LOC_MAP_DIFFUSE* = RL_SHADER_LOC_MAP_ALBEDO
  RL_SHADER_LOC_MAP_SPECULAR* = RL_SHADER_LOC_MAP_METALNESS

# ---------------------------------------------------------------- types
# Field-equivalent to rlgl.h; C arrays/pointers become seqs and the
# batch is a ref object so identity survives passing it around
# (rlSetRenderBatchActive(nil) selects the default batch).
type
  rlVertexBuffer* = object
    elementCount*: int ## number of elements in the buffer (QUADS)
    vertices*: seq[float32]   ## XYZ per vertex (location 0)
    texcoords*: seq[float32]  ## UV per vertex (location 1)
    normals*: seq[float32]    ## XYZ per vertex (location 2)
    colors*: seq[uint8]       ## RGBA per vertex (location 3)
    indices*: seq[uint32]     ## 6 indices per quad
    vaoId*: uint32
    vboId*: array[5, uint32]

  rlDrawCall* = object
    mode*: int          ## RL_LINES, RL_TRIANGLES or RL_QUADS
    vertexCount*: int
    vertexAlignment*: int
    textureId*: uint32

  rlRenderBatch* = ref object
    bufferCount*: int
    currentBuffer*: int
    vertexBuffer*: seq[rlVertexBuffer]
    draws*: seq[rlDrawCall]
    drawCounter*: int
    currentDepth*: float32
    # rayndl internals (not in rlgl.h):
    internalVertexCounter*: int
    internalDrawStarts*: seq[int]
    internalId*: int

# ------------------------------------------------------------- matrices
proc identityMatrix(): Matrix =
  Matrix(m0: 1, m5: 1, m10: 1, m15: 1)

proc matToArray(m: Matrix): Mat4 =
  [m.m0, m.m1, m.m2, m.m3, m.m4, m.m5, m.m6, m.m7,
   m.m8, m.m9, m.m10, m.m11, m.m12, m.m13, m.m14, m.m15]

proc arrayToMat(a: Mat4): Matrix =
  Matrix(m0: a[0], m1: a[1], m2: a[2], m3: a[3],
         m4: a[4], m5: a[5], m6: a[6], m7: a[7],
         m8: a[8], m9: a[9], m10: a[10], m11: a[11],
         m12: a[12], m13: a[13], m14: a[14], m15: a[15])

proc mulM(a, b: Matrix): Matrix =
  ## Mathematical a * b (column-major, as in OpenGL).
  arrayToMat(mulMat(matToArray(a), matToArray(b)))

proc rlMul(left, right: Matrix): Matrix =
  ## rlgl's rlMatrixMultiply(left, right), which is mathematically
  ## right * left. Kept so every matrix command below matches the
  ## reference implementation's multiplication order exactly.
  mulM(right, left)

proc transformVec4(m: Matrix, x, y, z, w: float32): array[4, float32] =
  [m.m0 * x + m.m4 * y + m.m8 * z + m.m12 * w,
   m.m1 * x + m.m5 * y + m.m9 * z + m.m13 * w,
   m.m2 * x + m.m6 * y + m.m10 * z + m.m14 * w,
   m.m3 * x + m.m7 * y + m.m11 * z + m.m15 * w]

proc orthoMatrix(left, right, bottom, top, znear, zfar: float64): Matrix =
  let rl = (right - left).float32
  let tb = (top - bottom).float32
  let fn = (zfar - znear).float32
  result = identityMatrix()
  result.m0 = 2.0'f32 / rl
  result.m5 = 2.0'f32 / tb
  result.m10 = -2.0'f32 / fn
  result.m12 = -((left + right).float32) / rl
  result.m13 = -((top + bottom).float32) / tb
  result.m14 = -((zfar + znear).float32) / fn

proc frustumMatrix(left, right, bottom, top, znear,
                   zfar: float64): Matrix =
  let rl = (right - left).float32
  let tb = (top - bottom).float32
  let fn = (zfar - znear).float32
  result.m0 = (znear.float32 * 2.0'f32) / rl
  result.m5 = (znear.float32 * 2.0'f32) / tb
  result.m8 = ((right + left).float32) / rl
  result.m9 = ((top + bottom).float32) / tb
  result.m10 = -((zfar + znear).float32) / fn
  result.m11 = -1.0'f32
  result.m14 = -((zfar * znear).float32 * 2.0'f32) / fn

proc glProjFromVk(m: Mat4): Matrix =
  ## Backend projection (clip z in [0, w]) to OpenGL ([-w, w]):
  ## z_gl = 2*z_vk - w.
  var a = m
  a[2] = 2 * m[2] - m[3]
  a[6] = 2 * m[6] - m[7]
  a[10] = 2 * m[10] - m[11]
  a[14] = 2 * m[14] - m[15]
  arrayToMat(a)

# ------------------------------------------------------------ registries
type
  TexEntry = ref object
    id: uint32
    tex: pointer            ## SDL_GPUTexture*
    w, h: int
    format: int             ## rlPixelFormat
    gpuFormat: GPUTextureFormat
    levels: int
    isCube: bool
    isDepth: bool
    isRenderbuffer: bool
    usage: uint32
    filter: int             ## raylib TextureFilter value
    wrapS, wrapT: int       ## raylib TextureWrap values
    minFilter, magFilter: int ## GL filter values
    aniso: int
    mipBias: float32
    own: bool               ## release on rlUnloadTexture/rlglClose
    roCopy: pointer         ## readonly-image temporary copy
    external: Texture2D     ## set when registered from raylib
  AttachEntry = object
    texId: uint32
    tex: pointer
    gpuFormat: GPUTextureFormat
    w, h: int
    mip: int
    layer: int
  FboEntry = ref object
    id: uint32
    color: array[8, AttachEntry]
    hasColor: array[8, bool]
    depth: AttachEntry
    hasDepth: bool
    stencil: AttachEntry
    hasStencil: bool
    drawBuffers: int
    own: bool               ## created by rlgl (vs synthesized alias
                            ## for a raylib RenderTexture2D id)
    ownDepth: pointer       ## auto-created depth when none attached
    ownDepthW, ownDepthH: int
  BufEntry = ref object
    id: uint32
    gpu: pointer            ## SDL_GPUBuffer*
    data: seq[uint8]        ## CPU mirror (vertex/element buffers)
    size: int
    isElement: bool
    dynamic: bool
  AttribEntry = object
    bufferId: uint32
    compSize: int
    typ: int                ## RL_FLOAT / RL_UNSIGNED_BYTE / ...
    normalized: bool
    stride: int
    offset: int
    divisor: int
    enabled: bool
  VaoEntry = ref object
    id: uint32
    attribs: Table[int, AttribEntry]
    elementBufferId: uint32
  StageEntry = ref object
    id: uint32
    typ: int                ## RL_VERTEX/FRAGMENT/COMPUTE_SHADER
    code: string
  ComputeUniform = object
    name: string
    offset: int
    size: int
  ComputeBinding = object
    ## One declared storage/sampler resource of a compute program.
    glBinding: int          ## GLSL layout(binding=N), -1 if unknown
    category: int           ## 0 sampled, 1 roTex, 2 roBuf, 3 rwTex, 4 rwBuf
    slot: int               ## slot within the category
  ProgEntry = ref object
    id: uint32
    isCompute: bool
    shader: Shader          ## graphics program (customshaders)
    locs: seq[int]
    # compute:
    pipeline: pointer       ## SDL_GPUComputePipeline*
    bindings: seq[ComputeBinding]
    numSamplers, numRoTex, numRoBuf, numRwTex, numRwBuf: int
    uniforms: seq[ComputeUniform]
    uniformData: seq[uint8]
    samplerTexIds: Table[int, uint32] ## sampler slot -> texture id

var samplerCache = initTable[string, pointer]()
when defined(emscripten):
  proc releaseSamplerPtr(device: GPUDevice, sampler: pointer)
    {.importc: "SDL_ReleaseGPUSampler", cdecl.}
else:
  proc releaseSamplerPtr(device: GPUDevice, sampler: pointer)
    {.importc: "SDL_ReleaseGPUSampler", cdecl, dynlib: LibName.}

var
  textures = initTable[uint32, TexEntry]()
  framebuffers = initTable[uint32, FboEntry]()
  buffers = initTable[uint32, BufEntry]()
  vaos = initTable[uint32, VaoEntry]()
  shaderStages = initTable[uint32, StageEntry]()
  programs = initTable[uint32, ProgEntry]()
  ssbos = initTable[uint32, BufEntry]()
  nextRlId: uint32 = 100000
  nextBatchId = 1

proc newRlId(): uint32 =
  result = nextRlId
  inc nextRlId

# ----------------------------------------------------------------- state
type StateEntry = object
  initialized: bool
  lastDevice: pointer
  fbWidth, fbHeight: int
  # matrices
  modelview, projection, transform: Matrix
  stack: seq[Matrix]
  matrixMode: int
  transformRequired: bool
  userMatrixKey: string
  lastSyncKey: string
  # immediate-mode current attributes
  curColor: array[4, uint8]
  curTexcoord: array[2, float32]
  curNormal: array[3, float32]
  inBegin: bool
  # render state
  depthTest, depthWrite: bool
  depthUserKey: string
  blendEnabled: bool
  cullEnabled: bool
  cullFace: int             ## RL_CULL_FACE_FRONT/BACK
  scissorEnabled: bool
  scissor: array[4, int]    ## GL coords (origin bottom-left)
  wireMode, pointMode, smoothLines: bool
  lineWidth: float32
  colorMask: uint8
  viewportSet: bool
  viewport: array[4, int]   ## GL coords
  clearColor: Color
  # stereo
  stereoEnabled: bool
  projStereo: array[2, Matrix]
  viewOffsetStereo: array[2, Matrix]
  # textures
  texSlots: array[16, uint32]
  cubeSlots: array[16, bool]
  activeSlot: int
  defaultTexId: uint32
  # shaders
  currentShaderId: uint32   ## rlgl program id or raylib Shader.id
  currentShader: Shader
  currentLocs: seq[int]
  shaderPushedByRl: bool
  defaultShaderId: uint32
  defaultLocs: seq[int]
  computeProgramId: uint32
  ssboBindings: Table[int, uint32]
  imageBindings: Table[int, tuple[texId: uint32, format: int,
                                  readonly: bool]]
  # framebuffers
  activeFbo, readFbo: uint32
  fboTargetPushed: bool ## activeFbo has a target on targetStack
  fboStack: seq[tuple[id: uint32, stackLen: int]]
  # rlSetUniformSampler unit bindings: (shader, loc, unit)
  samplerUnits: seq[tuple[shader: Shader, loc, unit: int]]
  # vertex arrays
  currentVao, currentVbo, currentElementVbo: uint32
  enabledAttribs: seq[bool]
  attribDefaults: Table[int, array[4, float32]]
  statePointers: Table[int, pointer]
  # batches
  defaultBatch, activeBatch: rlRenderBatch

var S: StateEntry

proc resetState() =
  S = StateEntry(
    modelview: identityMatrix(), projection: identityMatrix(),
    transform: identityMatrix(), matrixMode: RL_MODELVIEW,
    curColor: [255'u8, 255, 255, 255],
    depthWrite: true, blendEnabled: true,
    cullEnabled: true, cullFace: RL_CULL_FACE_BACK.ord,
    lineWidth: 1.0, colorMask: 0xF,
    clearColor: BLACK,
    projStereo: [identityMatrix(), identityMatrix()],
    viewOffsetStereo: [identityMatrix(), identityMatrix()],
    enabledAttribs: newSeq[bool](16),
    ssboBindings: initTable[int, uint32](),
    imageBindings: initTable[int, tuple[texId: uint32, format: int,
                                        readonly: bool]](),
    attribDefaults: initTable[int, array[4, float32]](),
    statePointers: initTable[int, pointer]())
  backfaceCullingEnabled = true
  cullFaceMode = 2
  S.defaultLocs = newSeq[int](RL_MAX_SHADER_LOCATIONS)
  for i in 0 ..< S.defaultLocs.len: S.defaultLocs[i] = -1
  S.defaultLocs[RL_SHADER_LOC_VERTEX_POSITION.ord] = 0
  S.defaultLocs[RL_SHADER_LOC_VERTEX_TEXCOORD01.ord] = 2
  S.defaultLocs[RL_SHADER_LOC_VERTEX_COLOR.ord] = 1
  S.currentLocs = S.defaultLocs

resetState()

# Forward declarations (defined in their sections below).
proc flushBatch(batch: rlRenderBatch)
proc rlLoadRenderBatch*(numBuffers, bufferElements: int): rlRenderBatch
proc rlLoadTexture*(data: pointer, width, height, format,
                    mipmapCount: int): uint32
proc rlLoadShaderCode*(vsCode, fsCode: string): uint32
proc syncMatrices()
proc ensureInit()

proc activeBatchOrDefault(): rlRenderBatch =
  if S.activeBatch != nil: S.activeBatch else: S.defaultBatch

proc flushActiveBatch() =
  let batch = activeBatchOrDefault()
  if batch != nil and batch.internalVertexCounter > 0:
    flushBatch(batch)

proc stateChangeFlush() =
  ## State changes flush pending vertices first, so they keep the
  ## state they were accumulated with (rlgl does the same for
  ## shader/blend changes; we do it for every captured state).
  flushActiveBatch()

# ------------------------------------------------------------ init/close
proc releaseAllRlResources(releaseGpu: bool) =
  if releaseGpu and device != nil:
    for _, t in textures:
      if t.own and t.tex != nil:
        releaseGPUTexture(device, cast[GPUTexture](t.tex))
      if t.roCopy != nil:
        releaseGPUTexture(device, cast[GPUTexture](t.roCopy))
    for _, f in framebuffers:
      if f.ownDepth != nil:
        releaseGPUTexture(device, cast[GPUTexture](f.ownDepth))
    for _, b in buffers:
      if b.gpu != nil: releaseGPUBuffer(device, cast[GPUBuffer](b.gpu))
    for _, b in ssbos:
      if b.gpu != nil: releaseGPUBuffer(device, cast[GPUBuffer](b.gpu))
    for _, p in programs:
      if p.isCompute and p.pipeline != nil:
        releaseGPUComputePipeline(device,
          cast[GPUComputePipeline](p.pipeline))
      elif not p.isCompute and p.shader.id != 0:
        UnloadShader(p.shader)
  if releaseGpu and device != nil:
    for _, s in samplerCache: releaseSamplerPtr(device, s)
  samplerCache.clear()
  for _, t in textures:
    if t.own: unregisterTextureId(t.id, t.tex)
  for _, f in framebuffers:
    if f.own: unregisterFramebufferId(f.id)
  textures.clear(); framebuffers.clear(); buffers.clear()
  vaos.clear(); shaderStages.clear(); programs.clear(); ssbos.clear()

proc ensureInit() =
  ## Lazy rlglInit on first use after InitWindow; also detects a
  ## new device (CloseWindow + InitWindow) and drops stale handles
  ## without releasing them into the dead device.
  if not ready or device == nil: return
  let dev = cast[pointer](device)
  if S.initialized and S.lastDevice == dev: return
  if S.initialized and S.lastDevice != dev:
    releaseAllRlResources(releaseGpu = false)
    let fbW = S.fbWidth; let fbH = S.fbHeight
    resetState()
    S.fbWidth = fbW; S.fbHeight = fbH
  S.lastDevice = dev
  S.initialized = true
  if S.fbWidth == 0: S.fbWidth = max(renderW, screenW)
  if S.fbHeight == 0: S.fbHeight = max(renderH, screenH)
  # Default 1x1 white texture and default shader program.
  var white = [255'u8, 255, 255, 255]
  S.defaultTexId = rlLoadTexture(addr white[0], 1, 1,
    RL_PIXELFORMAT_UNCOMPRESSED_R8G8B8A8.ord, 1)
  S.defaultShaderId = rlLoadShaderCode("", "")
  S.currentShaderId = S.defaultShaderId
  if S.defaultShaderId in programs:
    S.currentShader = programs[S.defaultShaderId].shader
    S.currentLocs = programs[S.defaultShaderId].locs
  S.defaultBatch = rlLoadRenderBatch(RL_DEFAULT_BATCH_BUFFERS,
                                     RL_DEFAULT_BATCH_BUFFER_ELEMENTS)
  S.activeBatch = nil
  beforeBatchHook = proc() = flushActiveBatch()
  logMsg("rlgl: initialized (SDL_GPU backend, " &
         $S.fbWidth & "x" & $S.fbHeight & ")")

proc rlglInit*(width, height: int) =
  ## Initialize rlgl (buffers, shaders, textures, states). Called
  ## automatically on first rlgl use after InitWindow; calling it
  ## explicitly (as raylib's core does) is also fine.
  S.fbWidth = width
  S.fbHeight = height
  ensureInit()

proc rlglClose*() =
  ## De-initialize rlgl (buffers, shaders, textures). The window
  ## and device stay alive; rlgl re-initializes on next use.
  flushActiveBatch()
  if S.shaderPushedByRl:
    EndShaderMode()
    S.shaderPushedByRl = false
  # Pop any framebuffer targets we pushed.
  while S.fboStack.len > 0:
    let entry = S.fboStack[^1]
    S.fboStack.setLen(S.fboStack.len - 1)
    if targetStack.len > entry.stackLen:
      targetStack.setLen(entry.stackLen)
      pushSegmentForTarget(flushHook = false)
  releaseAllRlResources(releaseGpu = true)
  let fbW = S.fbWidth; let fbH = S.fbHeight
  resetState()
  S.fbWidth = fbW; S.fbHeight = fbH
  beforeBatchHook = nil

proc rlLoadExtensions*(loader: pointer) =
  ## Load OpenGL extensions (loader function required). There is
  ## no OpenGL to load extensions for; SDL_GPU exposes every
  ## capability rlgl needs, so this only records that it was
  ## called. The loader pointer is ignored.
  ensureInit()
  logMsg("rlgl: rlLoadExtensions ignored (SDL_GPU backend, " &
         "no OpenGL extensions)")

proc rlGetVersion*(): int =
  ## Get current OpenGL version. Reports RL_OPENGL_43, the rlgl
  ## feature level emulated (compute shaders/SSBOs available);
  ## there is no actual OpenGL context.
  RL_OPENGL_43.ord

proc rlSetFramebufferWidth*(width: int) =
  ## Set current framebuffer width.
  S.fbWidth = width
proc rlGetFramebufferWidth*(): int =
  ## Get default framebuffer width.
  if S.fbWidth > 0: S.fbWidth else: max(renderW, screenW)
proc rlSetFramebufferHeight*(height: int) =
  ## Set current framebuffer height.
  S.fbHeight = height
proc rlGetFramebufferHeight*(): int =
  ## Get default framebuffer height.
  if S.fbHeight > 0: S.fbHeight else: max(renderH, screenH)

proc rlGetTextureIdDefault*(): uint32 =
  ## Get default texture id (1x1 white).
  ensureInit()
  S.defaultTexId
proc rlGetShaderIdDefault*(): uint32 =
  ## Get default shader id.
  ensureInit()
  S.defaultShaderId
proc rlGetShaderLocsDefault*(): ptr int =
  ## Get default shader locations (RL_MAX_SHADER_LOCATIONS ints).
  ensureInit()
  if S.defaultLocs.len > 0: addr S.defaultLocs[0] else: nil

# ------------------------------------------------------- matrix syncing
proc syncKey(): string =
  let t = curTarget()
  result = $inMode3d & "|" & $t.w & "x" & $t.h & "|" &
           $cam2dStack.len
  if cam2dStack.len > 0:
    let c = cam2dStack[^1]
    result &= "|" & $c.offset.x & "," & $c.offset.y & "," &
              $c.target.x & "," & $c.target.y & "," &
              $c.rotation & "," & $c.zoom
  if inMode3d:
    result &= "|" & $cam3d.position.x & "," & $cam3d.position.y &
              "," & $cam3d.position.z & "," & $cam3d.target.x &
              "," & $cam3d.target.y & "," & $cam3d.target.z &
              "," & $cam3d.up.x & "," & $cam3d.up.y & "," &
              $cam3d.up.z & "," & $cam3d.fovy & "," &
              $cam3d.projection & "," & $cam3dNear & "," & $cam3dFar

proc syncMatrices() =
  ## Applies the frame's default matrices/depth state unless the
  ## user overrode them since the camera/target last changed.
  let key = syncKey()
  if key == S.lastSyncKey: return
  let userKey = S.userMatrixKey
  S.lastSyncKey = key
  if userKey == key: return # user set matrices for this exact setup
  S.userMatrixKey = ""
  let t = curTarget()
  S.transform = identityMatrix()
  S.transformRequired = S.stack.len > 0 and
                        S.matrixMode == RL_MODELVIEW
  if inMode3d:
    let aspect = t.w.float32 / max(t.h, 1).float32
    S.modelview = arrayToMat(viewMatrix(cam3d))
    S.projection = glProjFromVk(projMatrix(cam3d, aspect))
  else:
    S.projection = orthoMatrix(0, t.w.float64, t.h.float64, 0, 0, 1)
    if cam2dStack.len > 0:
      let c = cam2dStack[^1]
      let a = c.rotation * DEG2RAD
      var m = identityMatrix()
      # offset + zoom * R(rotation) * (p - target), y-down screen
      m.m0 = cos(a) * c.zoom
      m.m1 = sin(a) * c.zoom
      m.m4 = -sin(a) * c.zoom
      m.m5 = cos(a) * c.zoom
      m.m12 = c.offset.x - (m.m0 * c.target.x + m.m4 * c.target.y)
      m.m13 = c.offset.y - (m.m1 * c.target.x + m.m5 * c.target.y)
      S.modelview = m
    else:
      S.modelview = identityMatrix()
  if S.depthUserKey != key:
    S.depthTest = inMode3d
    S.depthUserKey = ""

proc markUserMatrix() =
  S.userMatrixKey = syncKey()
  S.lastSyncKey = S.userMatrixKey

proc markUserDepth() =
  S.depthUserKey = syncKey()

# ------------------------------------------------------------- emitting
type EmitVert = object
  pos: array[3, float32]
  uv: array[2, float32]
  col: array[4, float32]
  nor: array[3, float32] ## vertexNormal for custom shaders

proc samplerForTexFull(t: TexEntry): pointer # forward (textures)
proc samplerForTex(t: TexEntry): pointer = samplerForTexFull(t)

proc texEntry(id: uint32): TexEntry =
  ## rlgl texture entry for an id, materializing an alias entry
  ## for raylib-level textures (font atlas, LoadTexture, render
  ## texture attachments...) found in the backend id registry.
  ## This is what makes rlSetTexture(font.texture.id) work.
  if id == 0: return nil
  if id in textures: return textures[id]
  let reg = resolveTextureId(id)
  if reg.tex == nil: return nil
  result = TexEntry(id: id, tex: reg.tex, w: reg.w, h: reg.h,
    format: 0, gpuFormat: reg.gpuFormat, levels: 1,
    isCube: reg.isCube, isDepth: reg.isDepth, own: false,
    usage: GPU_TEXTUREUSAGE_SAMPLER.uint32 or
           GPU_TEXTUREUSAGE_COLOR_TARGET.uint32,
    filter: TEXTURE_FILTER_POINT.ord,
    wrapS: TEXTURE_WRAP_REPEAT.ord, wrapT: TEXTURE_WRAP_REPEAT.ord,
    minFilter: RL_TEXTURE_FILTER_NEAREST,
    magFilter: RL_TEXTURE_FILTER_NEAREST, aniso: 1,
    external: Texture2D(id: id, width: reg.w, height: reg.h,
                        internalTex: reg.tex,
                        internalSampler: reg.sampler))
  textures[id] = result

proc currentBlendFactors(): array[6, int32] =
  if S.blendEnabled: blendFactorsForMode(blendMode)
  else: [1'i32, 0, 1, 0, 0x8006, 0x8006] # ONE, ZERO: replace

proc emitState(prim: PrimKind, texId: uint32): BatchState =
  let t = curTarget()
  result.prim = prim
  result.depthTest = S.depthTest
  result.depthWrite = S.depthWrite
  result.blendFactors = currentBlendFactors()
  result.cullMode = currentCullMode()
  result.colorMask = S.colorMask
  # Scissor: rlgl's own (GL coords) wins; otherwise BeginScissorMode.
  if S.scissorEnabled:
    result.scissor = [S.scissor[0],
                      t.h - (S.scissor[1] + S.scissor[3]),
                      S.scissor[2], S.scissor[3]]
  elif scissorStack.len > 0:
    result.scissor = scissorStack[^1]
  else:
    result.scissor = [-1, -1, -1, -1]
  if S.viewportSet:
    result.viewportOn = true
    result.viewport = [S.viewport[0],
                       t.h - (S.viewport[1] + S.viewport[3]),
                       S.viewport[2], S.viewport[3]]
  # Texture: the draw's texture, or the default white texture so a
  # custom shader's texture0 is never unbound.
  var entry = texEntry(texId)
  if entry == nil: entry = texEntry(S.defaultTexId)
  if entry != nil and entry.tex != nil:
    result.tex = entry.tex
    result.sampler = samplerForTex(entry)
    result.texKind = if texId != 0 and texEntry(texId) != nil:
                       tkColor else: tkNone
  # Extra texture units for custom shaders (slots 1..).
  if activeShader != nil:
    var extra = activeShader.extraTextures
    for slot in 1 ..< S.texSlots.len:
      let e = texEntry(S.texSlots[slot])
      if e != nil and e.tex != nil:
        extra.keepItIf(it.slot != slot)
        extra.add ShaderTexBinding(slot: slot, tex: e.tex,
                                   sampler: samplerForTex(e))
    result.extraTex = extra
    result.useExtraTex = true

proc clipVert(mvp: Matrix, v: EmitVert): array[4, float32] =
  result = transformVec4(mvp, v.pos[0], v.pos[1], v.pos[2], 1)
  result[2] = (result[2] + result[3]) * 0.5'f32 # GL z -> Vulkan z

proc emitAttrs(v: EmitVert): VertAttrs =
  ## vertexPosition is the emitted (pre-matrix) position, as in
  ## raylib: rlLoadDrawCube's skybox shader reads the cube
  ## position there and applies matView/matProjection itself.
  VertAttrs(modelPos: vec3(v.pos[0], v.pos[1], v.pos[2]),
            hasModelPos: true,
            normal: vec3(v.nor[0], v.nor[1], v.nor[2]))

proc emitClipTri(texId: uint32, clips: array[3, array[4, float32]],
                 vs: array[3, EmitVert]) =
  batchBeginEx(emitState(pkTri, texId))
  for i in 0 ..< 3:
    batchVertFEx(clips[i], vs[i].col[0], vs[i].col[1], vs[i].col[2],
                 vs[i].col[3], vec2(vs[i].uv[0], vs[i].uv[1]),
                 emitAttrs(vs[i]))

proc emitClipLine(texId: uint32, clips: array[2, array[4, float32]],
                  vs: array[2, EmitVert]) =
  if S.lineWidth > 1.0'f32:
    # Thick line as a quad, expanded in viewport pixel space.
    let t = curTarget()
    let vw = if S.viewportSet: max(S.viewport[2], 1) else: max(t.w, 1)
    let vh = if S.viewportSet: max(S.viewport[3], 1) else: max(t.h, 1)
    proc toPx(c: array[4, float32]): array[2, float32] =
      let w = if abs(c[3]) < 1e-9: 1.0'f32 else: c[3]
      [(c[0] / w * 0.5'f32 + 0.5'f32) * vw.float32,
       (0.5'f32 - c[1] / w * 0.5'f32) * vh.float32]
    let a = toPx(clips[0]); let b = toPx(clips[1])
    var dx = b[0] - a[0]; var dy = b[1] - a[1]
    let len = sqrt(dx * dx + dy * dy)
    if len < 1e-6: return
    dx /= len; dy /= len
    let nx = -dy * S.lineWidth * 0.5'f32
    let ny = dx * S.lineWidth * 0.5'f32
    proc offset(c: array[4, float32], ox, oy: float32):
        array[4, float32] =
      result = c
      result[0] += ox / vw.float32 * 2.0'f32 * c[3]
      result[1] -= oy / vh.float32 * 2.0'f32 * c[3]
    let q = [offset(clips[0], nx, ny), offset(clips[1], nx, ny),
             offset(clips[1], -nx, -ny), offset(clips[0], -nx, -ny)]
    let qv = [vs[0], vs[1], vs[1], vs[0]]
    emitClipTri(texId, [q[0], q[1], q[2]], [qv[0], qv[1], qv[2]])
    emitClipTri(texId, [q[0], q[2], q[3]], [qv[0], qv[2], qv[3]])
  else:
    batchBeginEx(emitState(pkLine, texId))
    for i in 0 ..< 2:
      batchVertFEx(clips[i], vs[i].col[0], vs[i].col[1], vs[i].col[2],
                   vs[i].col[3], vec2(vs[i].uv[0], vs[i].uv[1]),
                   emitAttrs(vs[i]))

proc emitClipPoint(texId: uint32, clip: array[4, float32],
                   v: EmitVert) =
  # Point as a small quad (size = line width, at least 1px).
  let t = curTarget()
  let vw = if S.viewportSet: max(S.viewport[2], 1) else: max(t.w, 1)
  let vh = if S.viewportSet: max(S.viewport[3], 1) else: max(t.h, 1)
  let half = max(S.lineWidth, 1.0'f32) * 0.5'f32
  let ox = half / vw.float32 * 2.0'f32 * clip[3]
  let oy = half / vh.float32 * 2.0'f32 * clip[3]
  var q: array[4, array[4, float32]]
  for i, (sx, sy) in [(-1'f32, 1'f32), (1'f32, 1'f32),
                      (1'f32, -1'f32), (-1'f32, -1'f32)]:
    q[i] = clip
    q[i][0] += sx * ox
    q[i][1] += sy * oy
  emitClipTri(texId, [q[0], q[1], q[2]], [v, v, v])
  emitClipTri(texId, [q[0], q[2], q[3]], [v, v, v])

proc emitPrimitive(texId: uint32, mode: int, vs: openArray[EmitVert],
                   mvp: Matrix) =
  ## One primitive (2/3/4 verts) through wire/point emulation.
  var clips: seq[array[4, float32]]
  for v in vs: clips.add clipVert(mvp, v)
  if S.pointMode:
    for i in 0 ..< vs.len: emitClipPoint(texId, clips[i], vs[i])
    return
  case mode
  of RL_LINES:
    if vs.len >= 2:
      emitClipLine(texId, [clips[0], clips[1]], [vs[0], vs[1]])
  of RL_QUADS:
    if vs.len >= 4:
      if S.wireMode:
        for (a, b) in [(0, 1), (1, 2), (2, 3), (3, 0)]:
          emitClipLine(texId, [clips[a], clips[b]], [vs[a], vs[b]])
      else:
        emitClipTri(texId, [clips[0], clips[1], clips[2]],
                    [vs[0], vs[1], vs[2]])
        emitClipTri(texId, [clips[0], clips[2], clips[3]],
                    [vs[0], vs[2], vs[3]])
  else: # RL_TRIANGLES
    if vs.len >= 3:
      if S.wireMode:
        for (a, b) in [(0, 1), (1, 2), (2, 0)]:
          emitClipLine(texId, [clips[a], clips[b]], [vs[a], vs[b]])
      else:
        emitClipTri(texId, [clips[0], clips[1], clips[2]],
                    [vs[0], vs[1], vs[2]])

proc emitVertices(texId: uint32, mode: int, vs: seq[EmitVert]) =
  ## Emits a vertex stream (mode groups), applying the current
  ## matrices and stereo duplication when enabled.
  if vs.len == 0: return
  syncMatrices()
  let group = case mode
    of RL_LINES: 2
    of RL_QUADS: 4
    else: 3
  let stereo = S.stereoEnabled or vrActive
  var i = 0
  while i + group <= vs.len:
    let prim = vs[i ..< i + group]
    if stereo:
      for eye in 0 .. 1:
        var proj, viewOff: Matrix
        if S.stereoEnabled:
          proj = S.projStereo[eye]
          viewOff = S.viewOffsetStereo[eye]
        else:
          proj = glProjFromVk(vrProj[eye])
          viewOff = arrayToMat(vrViewOffset[eye])
        let mvp = mulM(proj, mulM(viewOff, S.modelview))
        # Map into the eye half in clip space (like backend VR).
        var shifted = prim
        var clips: seq[array[4, float32]]
        for v in shifted:
          var c = clipVert(mvp, v)
          c[0] = c[0] * 0.5'f32 +
                 (if eye == 0: -0.5'f32 else: 0.5'f32) * c[3]
          clips.add c
        # Reuse emitPrimitive's wire/point logic by temporarily
        # going through clip-space verts: emulate by identity MVP
        # on pre-transformed positions is wrong for w, so emit
        # directly here.
        if S.pointMode:
          for j in 0 ..< prim.len:
            emitClipPoint(texId, clips[j], prim[j])
        elif mode == RL_LINES:
          emitClipLine(texId, [clips[0], clips[1]], [prim[0], prim[1]])
        elif mode == RL_QUADS:
          if S.wireMode:
            for (a, b) in [(0, 1), (1, 2), (2, 3), (3, 0)]:
              emitClipLine(texId, [clips[a], clips[b]],
                           [prim[a], prim[b]])
          else:
            emitClipTri(texId, [clips[0], clips[1], clips[2]],
                        [prim[0], prim[1], prim[2]])
            emitClipTri(texId, [clips[0], clips[2], clips[3]],
                        [prim[0], prim[2], prim[3]])
        else:
          if S.wireMode:
            for (a, b) in [(0, 1), (1, 2), (2, 0)]:
              emitClipLine(texId, [clips[a], clips[b]],
                           [prim[a], prim[b]])
          else:
            emitClipTri(texId, [clips[0], clips[1], clips[2]],
                        [prim[0], prim[1], prim[2]])
    else:
      let mvp = mulM(S.projection, S.modelview)
      emitPrimitive(texId, mode, prim, mvp)
    i += group

# ---------------------------------------------------------- render batch
proc newBatchBuffer(bufferElements: int): rlVertexBuffer =
  result.elementCount = bufferElements
  let verts = bufferElements * 4
  result.vertices = newSeq[float32](verts * 3)
  result.texcoords = newSeq[float32](verts * 2)
  result.normals = newSeq[float32](verts * 3)
  result.colors = newSeq[uint8](verts * 4)
  result.indices = newSeq[uint32](bufferElements * 6)
  for k in 0 ..< bufferElements:
    let b = k * 6
    result.indices[b] = uint32(4 * k)
    result.indices[b + 1] = uint32(4 * k + 1)
    result.indices[b + 2] = uint32(4 * k + 2)
    result.indices[b + 3] = uint32(4 * k)
    result.indices[b + 4] = uint32(4 * k + 2)
    result.indices[b + 5] = uint32(4 * k + 3)

proc rlLoadRenderBatch*(numBuffers, bufferElements: int): rlRenderBatch =
  ## Load a render batch system.
  ensureInit()
  result = rlRenderBatch(bufferCount: max(numBuffers, 1),
    currentBuffer: 0, drawCounter: 1, currentDepth: 0,
    internalId: nextBatchId)
  inc nextBatchId
  for i in 0 ..< result.bufferCount:
    result.vertexBuffer.add newBatchBuffer(max(bufferElements, 1))
  result.draws = @[rlDrawCall(mode: RL_TRIANGLES, vertexCount: 0,
                              textureId: S.defaultTexId)]
  result.internalDrawStarts = @[0]

proc rlUnloadRenderBatch*(batch: rlRenderBatch) =
  ## Unload render batch system.
  if batch == nil: return
  if S.activeBatch == batch: S.activeBatch = nil
  if S.defaultBatch == batch: S.defaultBatch = nil
  batch.vertexBuffer.setLen(0)
  batch.draws.setLen(0)
  batch.drawCounter = 0
  batch.internalVertexCounter = 0
  batch.internalDrawStarts.setLen(0)

proc resetBatch(batch: rlRenderBatch) =
  batch.internalVertexCounter = 0
  batch.drawCounter = 1
  batch.currentDepth = 0
  if batch.draws.len == 0:
    batch.draws = @[rlDrawCall(mode: RL_TRIANGLES)]
    batch.internalDrawStarts = @[0]
  else:
    batch.draws.setLen(1)
    batch.draws[0] = rlDrawCall(mode: RL_TRIANGLES,
                                textureId: S.defaultTexId)
    batch.internalDrawStarts = @[0]
  if batch.bufferCount > 1:
    batch.currentBuffer = (batch.currentBuffer + 1) mod batch.bufferCount

proc flushBatch(batch: rlRenderBatch) =
  ## Update -> Draw -> Reset, as rlDrawRenderBatch.
  if batch == nil or batch.vertexBuffer.len == 0: return
  if batch.internalVertexCounter == 0:
    # Still reset draw state like rlgl (mode/texture of next draw).
    let mode = if batch.draws.len > 0: batch.draws[0].mode
               else: RL_TRIANGLES
    let tex = if batch.draws.len > 0: batch.draws[0].textureId
              else: S.defaultTexId
    resetBatch(batch)
    batch.draws[0].mode = mode
    batch.draws[0].textureId = tex
    return
  let buf = batch.vertexBuffer[batch.currentBuffer]
  for d in 0 ..< batch.drawCounter:
    if d >= batch.draws.len: break
    let draw = batch.draws[d]
    if draw.vertexCount <= 0: continue
    let start = if d < batch.internalDrawStarts.len:
                  batch.internalDrawStarts[d] else: 0
    var vs: seq[EmitVert]
    for i in 0 ..< draw.vertexCount:
      let vi = start + i
      if vi * 3 + 2 >= buf.vertices.len: break
      vs.add EmitVert(
        pos: [buf.vertices[vi * 3], buf.vertices[vi * 3 + 1],
              buf.vertices[vi * 3 + 2]],
        uv: [buf.texcoords[vi * 2], buf.texcoords[vi * 2 + 1]],
        col: [buf.colors[vi * 4].float32 / 255,
              buf.colors[vi * 4 + 1].float32 / 255,
              buf.colors[vi * 4 + 2].float32 / 255,
              buf.colors[vi * 4 + 3].float32 / 255],
        nor: if vi * 3 + 2 < buf.normals.len:
               [buf.normals[vi * 3], buf.normals[vi * 3 + 1],
                buf.normals[vi * 3 + 2]]
             else: [0'f32, 0, 1])
    emitVertices(draw.textureId, draw.mode, vs)
  resetBatch(batch)

proc rlDrawRenderBatch*(batch: rlRenderBatch) =
  ## Draw render batch data (Update->Draw->Reset).
  ensureInit()
  flushBatch(batch)

proc rlSetRenderBatchActive*(batch: rlRenderBatch) =
  ## Set the active render batch for rlgl (nil for default internal).
  ensureInit()
  flushActiveBatch()
  S.activeBatch = batch

proc rlDrawRenderBatchActive*() =
  ## Update and draw internal render batch.
  ensureInit()
  flushActiveBatch()

proc rlCheckRenderBatchLimit*(vCount: int): bool =
  ## Check internal buffer overflow for a given number of vertex.
  ## Flushes and returns true when the limit would be exceeded.
  ensureInit()
  let batch = activeBatchOrDefault()
  if batch == nil or batch.vertexBuffer.len == 0: return false
  let limit = batch.vertexBuffer[batch.currentBuffer].elementCount * 4
  if batch.internalVertexCounter + vCount >= limit:
    let mode = batch.draws[batch.drawCounter - 1].mode
    let tex = batch.draws[batch.drawCounter - 1].textureId
    flushBatch(batch)
    batch.draws[0].mode = mode
    batch.draws[0].textureId = tex
    return true
  false

proc batchNewDraw(batch: rlRenderBatch, mode: int, texId: uint32) =
  ## Starts a new draw call in the batch (mode/texture change),
  ## with rlgl's vertex alignment padding.
  let cur = addr batch.draws[batch.drawCounter - 1]
  if cur.vertexCount > 0:
    var alignment = 0
    if cur.mode == RL_LINES:
      alignment = if cur.vertexCount < 4: cur.vertexCount
                  else: cur.vertexCount mod 4
    elif cur.mode == RL_TRIANGLES:
      alignment = if cur.vertexCount < 4: 1
                  else: (4 - (cur.vertexCount mod 4)) mod 4
    cur.vertexAlignment = alignment
    if not rlCheckRenderBatchLimit(alignment):
      batch.internalVertexCounter += alignment
      inc batch.drawCounter
      if batch.drawCounter > RL_DEFAULT_BATCH_DRAWCALLS:
        flushBatch(batch)
        batch.draws[0].mode = mode
        batch.draws[0].textureId = texId
        return
      if batch.draws.len < batch.drawCounter:
        batch.draws.add rlDrawCall()
        batch.internalDrawStarts.add batch.internalVertexCounter
      else:
        batch.internalDrawStarts[batch.drawCounter - 1] =
          batch.internalVertexCounter
    else:
      # Batch was flushed by the limit check; draw 0 is current.
      batch.draws[0].mode = mode
      batch.draws[0].textureId = texId
      return
  batch.draws[batch.drawCounter - 1].mode = mode
  batch.draws[batch.drawCounter - 1].vertexCount = 0
  batch.draws[batch.drawCounter - 1].textureId = texId
  batch.internalDrawStarts[batch.drawCounter - 1] =
    batch.internalVertexCounter

proc rlSetTexture*(id: uint32) =
  ## Set current texture for render batch and check buffers limits.
  ## id 0 selects the default white texture.
  ensureInit()
  let batch = activeBatchOrDefault()
  if batch == nil: return
  let texId = if id == 0: S.defaultTexId else: id
  if id != 0 and texEntry(id) == nil:
    logMsg("rlgl: rlSetTexture unknown texture id " & $id)
  let cur = batch.draws[batch.drawCounter - 1]
  if cur.textureId != texId:
    batchNewDraw(batch, cur.mode, texId)
  S.texSlots[0] = id

# -------------------------------------------------------- immediate mode
proc rlBegin*(mode: int) =
  ## Initialize drawing mode (RL_LINES, RL_TRIANGLES, RL_QUADS).
  ensureInit()
  syncMatrices()
  let batch = activeBatchOrDefault()
  if batch == nil: return
  S.inBegin = true
  let cur = batch.draws[batch.drawCounter - 1]
  if cur.mode != mode:
    batchNewDraw(batch, mode, cur.textureId)

proc rlEnd*() =
  ## Finish vertex providing.
  S.inBegin = false
  let batch = activeBatchOrDefault()
  if batch != nil:
    batch.currentDepth += 1.0'f32 / 20000.0'f32

proc rlVertex3f*(x, y, z: float32) =
  ## Define one vertex (position) - 3 float.
  ensureInit()
  let batch = activeBatchOrDefault()
  if batch == nil or batch.vertexBuffer.len == 0: return
  var tx = x; var ty = y; var tz = z
  if S.transformRequired:
    let t = transformVec4(S.transform, x, y, z, 1)
    tx = t[0]; ty = t[1]; tz = t[2]
  let buf = addr batch.vertexBuffer[batch.currentBuffer]
  let limit = buf.elementCount * 4
  if batch.internalVertexCounter > limit - 4:
    let draw = batch.draws[batch.drawCounter - 1]
    let group = case draw.mode
      of RL_LINES: 2
      of RL_QUADS: 4
      else: 3
    if draw.vertexCount mod group == 0:
      discard rlCheckRenderBatchLimit(group + 1)
  let vi = batch.internalVertexCounter
  if vi * 3 + 2 >= buf.vertices.len: return
  buf.vertices[vi * 3] = tx
  buf.vertices[vi * 3 + 1] = ty
  buf.vertices[vi * 3 + 2] = tz - batch.currentDepth
  buf.texcoords[vi * 2] = S.curTexcoord[0]
  buf.texcoords[vi * 2 + 1] = S.curTexcoord[1]
  buf.normals[vi * 3] = S.curNormal[0]
  buf.normals[vi * 3 + 1] = S.curNormal[1]
  buf.normals[vi * 3 + 2] = S.curNormal[2]
  buf.colors[vi * 4] = S.curColor[0]
  buf.colors[vi * 4 + 1] = S.curColor[1]
  buf.colors[vi * 4 + 2] = S.curColor[2]
  buf.colors[vi * 4 + 3] = S.curColor[3]
  inc batch.internalVertexCounter
  inc batch.draws[batch.drawCounter - 1].vertexCount

proc rlVertex2f*(x, y: float32) =
  ## Define one vertex (position) - 2 float.
  rlVertex3f(x, y, 0)
proc rlVertex2i*(x, y: int) =
  ## Define one vertex (position) - 2 int.
  rlVertex3f(x.float32, y.float32, 0)
proc rlTexCoord2f*(x, y: float32) =
  ## Define one vertex (texture coordinate) - 2 float.
  S.curTexcoord = [x, y]
proc rlNormal3f*(x, y, z: float32) =
  ## Define one vertex (normal) - 3 float.
  S.curNormal = [x, y, z]
proc rlColor4ub*(r, g, b, a: uint8) =
  ## Define one vertex (color) - 4 byte.
  S.curColor = [r, g, b, a]
proc rlColor4ub*(r, g, b, a: int) =
  rlColor4ub(uint8(clamp(r, 0, 255)), uint8(clamp(g, 0, 255)),
             uint8(clamp(b, 0, 255)), uint8(clamp(a, 0, 255)))
proc rlColor3f*(x, y, z: float32) =
  ## Define one vertex (color) - 3 float.
  S.curColor = [uint8(clamp(x, 0, 1) * 255),
                uint8(clamp(y, 0, 1) * 255),
                uint8(clamp(z, 0, 1) * 255), 255]
proc rlColor4f*(x, y, z, w: float32) =
  ## Define one vertex (color) - 4 float. Stored as bytes in the
  ## batch, exactly as rlgl does.
  S.curColor = [uint8(clamp(x, 0, 1) * 255),
                uint8(clamp(y, 0, 1) * 255),
                uint8(clamp(z, 0, 1) * 255),
                uint8(clamp(w, 0, 1) * 255)]

# --------------------------------------------------------------- matrices
proc currentMatrixPtr(): ptr Matrix =
  if S.matrixMode == RL_PROJECTION: addr S.projection
  elif S.transformRequired: addr S.transform
  else: addr S.modelview
template currentMatrix(): Matrix = currentMatrixPtr()[]

proc rlMatrixMode*(mode: int) =
  ## Choose the current matrix to be transformed
  ## (RL_MODELVIEW, RL_PROJECTION; RL_TEXTURE is not supported,
  ## as in rlgl).
  ensureInit()
  syncMatrices()
  S.matrixMode = mode

proc rlPushMatrix*() =
  ## Push the current matrix to stack. In modelview mode this
  ## switches to the transform matrix (applied per vertex), as in
  ## rlgl.
  ensureInit()
  syncMatrices()
  if S.stack.len >= RL_MAX_MATRIX_STACK_SIZE:
    logMsg("rlgl: matrix stack overflow (RL_MAX_MATRIX_STACK_SIZE)")
    return
  if S.matrixMode == RL_MODELVIEW:
    S.transformRequired = true
  S.stack.add currentMatrix()
  markUserMatrix()

proc rlPopMatrix*() =
  ## Pop latest inserted matrix from stack.
  ensureInit()
  if S.stack.len > 0:
    currentMatrixPtr()[] = S.stack[^1]
    S.stack.setLen(S.stack.len - 1)
  if S.stack.len == 0 and S.matrixMode == RL_MODELVIEW:
    S.transformRequired = false
    S.transform = identityMatrix()
  markUserMatrix()

proc rlLoadIdentity*() =
  ## Reset current matrix to identity matrix.
  ensureInit()
  syncMatrices()
  currentMatrixPtr()[] = identityMatrix()
  markUserMatrix()

proc rlTranslatef*(x, y, z: float32) =
  ## Multiply the current matrix by a translation matrix.
  ensureInit()
  syncMatrices()
  var m = identityMatrix()
  m.m12 = x; m.m13 = y; m.m14 = z
  currentMatrixPtr()[] = rlMul(m, currentMatrix())
  markUserMatrix()

proc rlRotatef*(angle, x, y, z: float32) =
  ## Multiply the current matrix by a rotation matrix
  ## (angle in degrees).
  ensureInit()
  syncMatrices()
  var ax = x; var ay = y; var az = z
  let lenSq = ax * ax + ay * ay + az * az
  if lenSq != 1.0'f32 and lenSq != 0.0'f32:
    let inv = 1.0'f32 / sqrt(lenSq)
    ax *= inv; ay *= inv; az *= inv
  let s = sin(DEG2RAD * angle)
  let c = cos(DEG2RAD * angle)
  let t = 1.0'f32 - c
  var m = identityMatrix()
  m.m0 = ax * ax * t + c
  m.m1 = ay * ax * t + az * s
  m.m2 = az * ax * t - ay * s
  m.m4 = ax * ay * t - az * s
  m.m5 = ay * ay * t + c
  m.m6 = az * ay * t + ax * s
  m.m8 = ax * az * t + ay * s
  m.m9 = ay * az * t - ax * s
  m.m10 = az * az * t + c
  currentMatrixPtr()[] = rlMul(m, currentMatrix())
  markUserMatrix()

proc rlScalef*(x, y, z: float32) =
  ## Multiply the current matrix by a scaling matrix.
  ensureInit()
  syncMatrices()
  var m = identityMatrix()
  m.m0 = x; m.m5 = y; m.m10 = z
  currentMatrixPtr()[] = rlMul(m, currentMatrix())
  markUserMatrix()

proc rlMultMatrixf*(matf: ptr float32) =
  ## Multiply the current matrix by another matrix
  ## (16 floats, column-major).
  ensureInit()
  syncMatrices()
  if matf == nil: return
  var a: Mat4
  copyMem(addr a[0], matf, 16 * sizeof(float32))
  currentMatrixPtr()[] = rlMul(arrayToMat(a), currentMatrix())
  markUserMatrix()

proc rlMultMatrixf*(matf: openArray[float32]) =
  if matf.len >= 16:
    rlMultMatrixf(unsafeAddr matf[0])

proc rlFrustum*(left, right, bottom, top, znear, zfar: float64) =
  ## Multiply the current matrix by a frustum matrix.
  ensureInit()
  syncMatrices()
  currentMatrixPtr()[] = rlMul(currentMatrix(),
                          frustumMatrix(left, right, bottom, top,
                                        znear, zfar))
  markUserMatrix()

proc rlOrtho*(left, right, bottom, top, znear, zfar: float64) =
  ## Multiply the current matrix by an orthographic matrix.
  ensureInit()
  syncMatrices()
  currentMatrixPtr()[] = rlMul(currentMatrix(),
                          orthoMatrix(left, right, bottom, top,
                                      znear, zfar))
  markUserMatrix()

proc rlViewport*(x, y, width, height: int) =
  ## Set the viewport area (GL coords, origin bottom-left).
  ensureInit()
  stateChangeFlush()
  S.viewport = [x, y, width, height]
  S.viewportSet = true

proc rlGetMatrixModelview*(): Matrix =
  ## Get internal modelview matrix.
  ensureInit(); syncMatrices(); S.modelview
proc rlGetMatrixProjection*(): Matrix =
  ## Get internal projection matrix.
  ensureInit(); syncMatrices(); S.projection
proc rlGetMatrixTransform*(): Matrix =
  ## Get internal accumulated transform matrix.
  ensureInit(); syncMatrices(); S.transform
proc rlGetMatrixProjectionStereo*(eye: int): Matrix =
  ## Get internal projection matrix for stereo render (selected eye).
  ensureInit()
  if eye in 0 .. 1: S.projStereo[eye] else: identityMatrix()
proc rlGetMatrixViewOffsetStereo*(eye: int): Matrix =
  ## Get internal view offset matrix for stereo render (selected eye).
  ensureInit()
  if eye in 0 .. 1: S.viewOffsetStereo[eye] else: identityMatrix()

proc rlSetMatrixModelview*(view: Matrix) =
  ## Set a custom modelview matrix (replaces internal modelview).
  ensureInit(); syncMatrices()
  S.modelview = view
  markUserMatrix()
proc rlSetMatrixProjection*(proj: Matrix) =
  ## Set a custom projection matrix (replaces internal projection).
  ensureInit(); syncMatrices()
  S.projection = proj
  markUserMatrix()
proc rlSetMatrixProjectionStereo*(right, left: Matrix) =
  ## Set eyes projection matrices for stereo rendering.
  ensureInit()
  stateChangeFlush()
  S.projStereo = [left, right]
proc rlSetMatrixViewOffsetStereo*(right, left: Matrix) =
  ## Set eyes view offsets matrices for stereo rendering.
  ensureInit()
  stateChangeFlush()
  S.viewOffsetStereo = [left, right]

# ------------------------------------------------------------------ state
proc rlEnableColorBlend*() =
  ## Enable color blending.
  ensureInit()
  if not S.blendEnabled: stateChangeFlush(); S.blendEnabled = true
proc rlDisableColorBlend*() =
  ## Disable color blending (draws replace the destination).
  ensureInit()
  if S.blendEnabled: stateChangeFlush(); S.blendEnabled = false

proc rlEnableDepthTest*() =
  ## Enable depth test.
  ensureInit(); syncMatrices()
  if not S.depthTest: stateChangeFlush(); S.depthTest = true
  markUserDepth()
proc rlDisableDepthTest*() =
  ## Disable depth test.
  ensureInit(); syncMatrices()
  if S.depthTest: stateChangeFlush(); S.depthTest = false
  markUserDepth()
proc rlEnableDepthMask*() =
  ## Enable depth write.
  ensureInit()
  if not S.depthWrite: stateChangeFlush(); S.depthWrite = true
proc rlDisableDepthMask*() =
  ## Disable depth write.
  ensureInit()
  if S.depthWrite: stateChangeFlush(); S.depthWrite = false

proc rlEnableBackfaceCulling*() =
  ## Enable backface culling (the default, as in raylib; applies
  ## to DrawModel/DrawMesh/opaque 3D primitives and rlgl draws).
  ensureInit()
  if not S.cullEnabled: stateChangeFlush(); S.cullEnabled = true
  backfaceCullingEnabled = true
proc rlDisableBackfaceCulling*() =
  ## Disable backface culling (double-sided/open content).
  ensureInit()
  if S.cullEnabled: stateChangeFlush(); S.cullEnabled = false
  backfaceCullingEnabled = false
proc rlSetCullFace*(mode: int) =
  ## Set face culling mode (RL_CULL_FACE_FRONT/BACK).
  ensureInit()
  if S.cullFace != mode:
    stateChangeFlush()
    S.cullFace = mode
  cullFaceMode = if mode == RL_CULL_FACE_FRONT.ord: 1 else: 2
proc rlColorMask*(r, g, b, a: bool) =
  ## Color mask control.
  ensureInit()
  let mask = (if r: 1'u8 else: 0) or (if g: 2'u8 else: 0) or
             (if b: 4'u8 else: 0) or (if a: 8'u8 else: 0)
  if S.colorMask != mask:
    stateChangeFlush()
    S.colorMask = mask

proc rlEnableScissorTest*() =
  ## Enable scissor test.
  ensureInit()
  if not S.scissorEnabled: stateChangeFlush(); S.scissorEnabled = true
proc rlDisableScissorTest*() =
  ## Disable scissor test.
  ensureInit()
  if S.scissorEnabled: stateChangeFlush(); S.scissorEnabled = false
proc rlScissor*(x, y, width, height: int) =
  ## Scissor test rectangle (GL coords, origin bottom-left).
  ensureInit()
  if S.scissor != [x, y, width, height]:
    stateChangeFlush()
    S.scissor = [x, y, width, height]

proc rlEnableWireMode*() =
  ## Enable wire mode (emulated with line outlines; see header).
  ensureInit()
  if not S.wireMode or S.pointMode:
    stateChangeFlush()
    S.wireMode = true
    S.pointMode = false
proc rlEnablePointMode*() =
  ## Enable point mode (emulated with small quads; see header).
  ensureInit()
  if not S.pointMode or S.wireMode:
    stateChangeFlush()
    S.pointMode = true
    S.wireMode = false
proc rlDisableWireMode*() =
  ## Disable wire (and point) mode.
  ensureInit()
  if S.wireMode or S.pointMode:
    stateChangeFlush()
    S.wireMode = false
    S.pointMode = false
proc rlSetLineWidth*(width: float32) =
  ## Set the line drawing width (emulated above 1px; see header).
  ensureInit()
  if S.lineWidth != width:
    stateChangeFlush()
    S.lineWidth = max(width, 0.0'f32)
proc rlGetLineWidth*(): float32 =
  ## Get the line drawing width.
  S.lineWidth
proc rlEnableSmoothLines*() =
  ## Enable line aliasing (tracked; use FLAG_MSAA_4X_HINT for
  ## real antialiasing — SDL_GPU has no smooth-line state).
  ensureInit()
  S.smoothLines = true
proc rlDisableSmoothLines*() =
  ## Disable line aliasing.
  ensureInit()
  S.smoothLines = false

proc rlEnableStereoRender*() =
  ## Enable stereo rendering (two eye halves, rlSetMatrix*Stereo).
  ensureInit()
  if not S.stereoEnabled: stateChangeFlush(); S.stereoEnabled = true
proc rlDisableStereoRender*() =
  ## Disable stereo rendering.
  ensureInit()
  if S.stereoEnabled: stateChangeFlush(); S.stereoEnabled = false
proc rlIsStereoRenderEnabled*(): bool =
  ## Check if stereo render is enabled.
  S.stereoEnabled

proc rlSetBlendMode*(mode: int) =
  ## Set blending mode (RL_BLEND_*; same values as BlendMode).
  ensureInit()
  if blendMode != mode:
    stateChangeFlush()
    blendMode = mode
proc rlSetBlendMode*(mode: rlBlendMode) = rlSetBlendMode(mode.ord)

proc rlClearColor*(r, g, b, a: uint8) =
  ## Clear color buffer with color (sets the clear color used by
  ## rlClearScreenBuffers).
  S.clearColor = Color(r: r, g: g, b: b, a: a)
proc rlClearColor*(r, g, b, a: int) =
  rlClearColor(uint8(clamp(r, 0, 255)), uint8(clamp(g, 0, 255)),
               uint8(clamp(b, 0, 255)), uint8(clamp(a, 0, 255)))

proc rlClearScreenBuffers*() =
  ## Clear used screen buffers (color and depth) with the color
  ## set by rlClearColor. Queued in drawing order; pending rlgl
  ## batch vertices draw after the clear, as in OpenGL.
  ensureInit()
  pushSegmentForTarget(flushHook = false)
  segments[^1].doClear = true
  segments[^1].clearDepth = true
  segments[^1].clearColor = S.clearColor

proc rlCheckErrors*() =
  ## Check and log OpenGL error codes. Logs (and clears) the last
  ## SDL error, if any.
  let err = getError()
  if err != nil and err[0] != '\0':
    logMsg("rlgl: SDL error: " & $err)
    discard clearError()

proc rlGetPixelFormatName*(format: int): string =
  ## Get name string for pixel format.
  case format
  of RL_PIXELFORMAT_UNCOMPRESSED_GRAYSCALE.ord:
    "PIXELFORMAT_UNCOMPRESSED_GRAYSCALE"
  of RL_PIXELFORMAT_UNCOMPRESSED_GRAY_ALPHA.ord:
    "PIXELFORMAT_UNCOMPRESSED_GRAY_ALPHA"
  of RL_PIXELFORMAT_UNCOMPRESSED_R5G6B5.ord:
    "PIXELFORMAT_UNCOMPRESSED_R5G6B5"
  of RL_PIXELFORMAT_UNCOMPRESSED_R8G8B8.ord:
    "PIXELFORMAT_UNCOMPRESSED_R8G8B8"
  of RL_PIXELFORMAT_UNCOMPRESSED_R5G5B5A1.ord:
    "PIXELFORMAT_UNCOMPRESSED_R5G5B5A1"
  of RL_PIXELFORMAT_UNCOMPRESSED_R4G4B4A4.ord:
    "PIXELFORMAT_UNCOMPRESSED_R4G4B4A4"
  of RL_PIXELFORMAT_UNCOMPRESSED_R8G8B8A8.ord:
    "PIXELFORMAT_UNCOMPRESSED_R8G8B8A8"
  of RL_PIXELFORMAT_UNCOMPRESSED_R32.ord:
    "PIXELFORMAT_UNCOMPRESSED_R32"
  of RL_PIXELFORMAT_UNCOMPRESSED_R32G32B32.ord:
    "PIXELFORMAT_UNCOMPRESSED_R32G32B32"
  of RL_PIXELFORMAT_UNCOMPRESSED_R32G32B32A32.ord:
    "PIXELFORMAT_UNCOMPRESSED_R32G32B32A32"
  of RL_PIXELFORMAT_UNCOMPRESSED_R16.ord:
    "PIXELFORMAT_UNCOMPRESSED_R16"
  of RL_PIXELFORMAT_UNCOMPRESSED_R16G16B16.ord:
    "PIXELFORMAT_UNCOMPRESSED_R16G16B16"
  of RL_PIXELFORMAT_UNCOMPRESSED_R16G16B16A16.ord:
    "PIXELFORMAT_UNCOMPRESSED_R16G16B16A16"
  of RL_PIXELFORMAT_COMPRESSED_DXT1_RGB.ord:
    "PIXELFORMAT_COMPRESSED_DXT1_RGB"
  of RL_PIXELFORMAT_COMPRESSED_DXT1_RGBA.ord:
    "PIXELFORMAT_COMPRESSED_DXT1_RGBA"
  of RL_PIXELFORMAT_COMPRESSED_DXT3_RGBA.ord:
    "PIXELFORMAT_COMPRESSED_DXT3_RGBA"
  of RL_PIXELFORMAT_COMPRESSED_DXT5_RGBA.ord:
    "PIXELFORMAT_COMPRESSED_DXT5_RGBA"
  of RL_PIXELFORMAT_COMPRESSED_ETC1_RGB.ord:
    "PIXELFORMAT_COMPRESSED_ETC1_RGB"
  of RL_PIXELFORMAT_COMPRESSED_ETC2_RGB.ord:
    "PIXELFORMAT_COMPRESSED_ETC2_RGB"
  of RL_PIXELFORMAT_COMPRESSED_ETC2_EAC_RGBA.ord:
    "PIXELFORMAT_COMPRESSED_ETC2_EAC_RGBA"
  of RL_PIXELFORMAT_COMPRESSED_PVRT_RGB.ord:
    "PIXELFORMAT_COMPRESSED_PVRT_RGB"
  of RL_PIXELFORMAT_COMPRESSED_PVRT_RGBA.ord:
    "PIXELFORMAT_COMPRESSED_PVRT_RGBA"
  of RL_PIXELFORMAT_COMPRESSED_ASTC_4x4_RGBA.ord:
    "PIXELFORMAT_COMPRESSED_ASTC_4x4_RGBA"
  of RL_PIXELFORMAT_COMPRESSED_ASTC_8x8_RGBA.ord:
    "PIXELFORMAT_COMPRESSED_ASTC_8x8_RGBA"
  else: "PIXELFORMAT_UNKNOWN"
proc rlGetPixelFormatName*(format: uint32): string =
  rlGetPixelFormatName(format.int)

# --------------------------------------------------------------- textures
# Own sampler cache: rlgl needs separate wrap S/T and min/mag
# filters, which backend.samplerFor (single wrap/filter) cannot
# express. The bindings type GPUSampler as an object; declare the
# pointer versions, as backend.nim does.
when defined(emscripten):
  proc createSamplerPtr(device: GPUDevice,
                      info: ptr GPUSamplerCreateInfo): pointer
    {.importc: "SDL_CreateGPUSampler", cdecl.}
else:
  proc createSamplerPtr(device: GPUDevice,
                      info: ptr GPUSamplerCreateInfo): pointer
    {.importc: "SDL_CreateGPUSampler", cdecl, dynlib: LibName.}
var anisoProbed = false
var anisoSupported = false

proc samplerForTexFull(t: TexEntry): pointer =
  let key = $t.minFilter & "|" & $t.magFilter & "|" & $t.wrapS &
            "|" & $t.wrapT & "|" & $t.aniso & "|" & $t.mipBias
  if key in samplerCache: return samplerCache[key]
  proc addrMode(wrap: int): GPUSamplerAddressMode =
    case wrap
    of TEXTURE_WRAP_CLAMP.ord: GPU_SAMPLERADDRESSMODE_CLAMP_TO_EDGE
    of TEXTURE_WRAP_MIRROR_REPEAT.ord, TEXTURE_WRAP_MIRROR_CLAMP.ord:
      GPU_SAMPLERADDRESSMODE_MIRRORED_REPEAT
    else: GPU_SAMPLERADDRESSMODE_REPEAT
  let minLin = t.minFilter in [RL_TEXTURE_FILTER_LINEAR,
    RL_TEXTURE_FILTER_LINEAR_MIP_NEAREST, RL_TEXTURE_FILTER_MIP_LINEAR]
  let magLin = t.magFilter == RL_TEXTURE_FILTER_LINEAR
  let mipLin = t.minFilter in [RL_TEXTURE_FILTER_NEAREST_MIP_LINEAR,
                               RL_TEXTURE_FILTER_MIP_LINEAR]
  if t.aniso > 1 and not anisoProbed and ready:
    anisoProbed = true
    let props = getGPUDeviceProperties(device)
    anisoSupported = getBooleanProperty(props,
      "SDL.gpu.device.feature.anisotropy", false)
    if not anisoSupported:
      logMsg("rlgl: anisotropic filtering feature disabled, " &
             "using trilinear")
  var info = GPUSamplerCreateInfo(
    minFilter: if minLin: GPU_FILTER_LINEAR else: GPU_FILTER_NEAREST,
    magFilter: if magLin: GPU_FILTER_LINEAR else: GPU_FILTER_NEAREST,
    mipmapMode: if mipLin: GPU_SAMPLERMIPMAPMODE_LINEAR
                else: GPU_SAMPLERMIPMAPMODE_NEAREST,
    addressModeU: addrMode(t.wrapS), addressModeV: addrMode(t.wrapT),
    addressModeW: addrMode(t.wrapS),
    mipLodBias: t.mipBias,
    # maxLod 32 for mipmapped min filters / anisotropy, 0 for
    # plain nearest/linear: SDL_GPU's default maxLod 0 clamps
    # sampling to the base level (mipmaps would be dead weight).
    minLod: 0,
    maxLod: if t.minFilter in [RL_TEXTURE_FILTER_MIP_NEAREST,
        RL_TEXTURE_FILTER_NEAREST_MIP_LINEAR,
        RL_TEXTURE_FILTER_LINEAR_MIP_NEAREST,
        RL_TEXTURE_FILTER_MIP_LINEAR] or t.aniso > 1: 32.0'f32
      else: 0.0'f32,
    maxAnisotropy: if anisoSupported: t.aniso.float32 else: 1.0'f32,
    enableAnisotropy: anisoSupported and t.aniso > 1)
  result = createSamplerPtr(device, addr info)
  if result == nil and info.enableAnisotropy:
    info.enableAnisotropy = false
    info.maxAnisotropy = 1
    result = createSamplerPtr(device, addr info)
  samplerCache[key] = result

proc gpuFormatFor(format: int): GPUTextureFormat =
  case format
  of RL_PIXELFORMAT_UNCOMPRESSED_R32.ord: GPU_TEXTUREFORMAT_R32_FLOAT
  of RL_PIXELFORMAT_UNCOMPRESSED_R32G32B32.ord,
     RL_PIXELFORMAT_UNCOMPRESSED_R32G32B32A32.ord:
    GPU_TEXTUREFORMAT_R32G32B32A32_FLOAT
  of RL_PIXELFORMAT_UNCOMPRESSED_R16.ord: GPU_TEXTUREFORMAT_R16_FLOAT
  of RL_PIXELFORMAT_UNCOMPRESSED_R16G16B16.ord,
     RL_PIXELFORMAT_UNCOMPRESSED_R16G16B16A16.ord:
    GPU_TEXTUREFORMAT_R16G16B16A16_FLOAT
  of RL_PIXELFORMAT_COMPRESSED_DXT1_RGB.ord,
     RL_PIXELFORMAT_COMPRESSED_DXT1_RGBA.ord:
    GPU_TEXTUREFORMAT_BC1_RGBA_UNORM
  of RL_PIXELFORMAT_COMPRESSED_DXT3_RGBA.ord:
    GPU_TEXTUREFORMAT_BC2_RGBA_UNORM
  of RL_PIXELFORMAT_COMPRESSED_DXT5_RGBA.ord:
    GPU_TEXTUREFORMAT_BC3_RGBA_UNORM
  of RL_PIXELFORMAT_COMPRESSED_ASTC_4x4_RGBA.ord:
    GPU_TEXTUREFORMAT_ASTC_4x4_UNORM
  of RL_PIXELFORMAT_COMPRESSED_ASTC_8x8_RGBA.ord:
    GPU_TEXTUREFORMAT_ASTC_8x8_UNORM
  of RL_PIXELFORMAT_COMPRESSED_ETC1_RGB.ord,
     RL_PIXELFORMAT_COMPRESSED_ETC2_RGB.ord,
     RL_PIXELFORMAT_COMPRESSED_ETC2_EAC_RGBA.ord,
     RL_PIXELFORMAT_COMPRESSED_PVRT_RGB.ord,
     RL_PIXELFORMAT_COMPRESSED_PVRT_RGBA.ord:
    GPU_TEXTUREFORMAT_INVALID # no SDL_GPU equivalent
  else: GPU_TEXTUREFORMAT_R8G8B8A8_UNORM

proc gpuBytesPerPixel(fmt: GPUTextureFormat): int =
  let size = calculateGPUTextureFormatSize(fmt, 4, 4, 1).int
  max(size div 16, 1)

proc convertForUpload(data: pointer, w, h, format: int,
                      gpuFormat: GPUTextureFormat): seq[uint8] =
  ## Source pixels -> bytes in the GPU format actually stored.
  let srcSize = GetPixelDataSize(w, h, format)
  if data == nil or srcSize <= 0:
    return newSeq[uint8](w * h * gpuBytesPerPixel(gpuFormat))
  var src = newSeq[uint8](srcSize)
  copyMem(addr src[0], data, srcSize)
  if isCompressedFormat(format):
    return src
  if gpuFormat == GPU_TEXTUREFORMAT_R8G8B8A8_UNORM:
    return convertPixels(src, w, h, format)
  if format == RL_PIXELFORMAT_UNCOMPRESSED_R32G32B32.ord:
    result = newSeq[uint8](w * h * 16)
    for i in 0 ..< w * h:
      copyMem(addr result[i * 16], addr src[i * 12], 12)
      var one = 1.0'f32
      copyMem(addr result[i * 16 + 12], addr one, 4)
    return
  if format == RL_PIXELFORMAT_UNCOMPRESSED_R16G16B16.ord:
    result = newSeq[uint8](w * h * 8)
    for i in 0 ..< w * h:
      copyMem(addr result[i * 8], addr src[i * 6], 6)
      result[i * 8 + 6] = 0x00
      result[i * 8 + 7] = 0x3C # half 1.0
    return
  src

proc uploadTexRegion(tex: pointer, data: seq[uint8], x, y, w, h,
                     layer, level: int) =
  ## Queued in drawing order inside a frame, immediate outside.
  if tex == nil or data.len == 0 or w <= 0 or h <= 0: return
  let bytes = data
  proc doUpload(cmdBuf: GPUCommandBuffer) =
    var tbInfo = GPUTransferBufferCreateInfo(
      usage: GPU_TRANSFERBUFFERUSAGE_UPLOAD, size: bytes.len.uint32)
    let tb = createGPUTransferBuffer(device, addr tbInfo)
    if tb == nil: return
    let mapped = mapGPUTransferBuffer(device, tb, false)
    copyMem(mapped, unsafeAddr bytes[0], bytes.len)
    unmapGPUTransferBuffer(device, tb)
    let copy = beginGPUCopyPass(cmdBuf)
    var src = GPUTextureTransferInfo(
      transferBuffer: cast[ptr GPUTransferBuffer](tb),
      pixelsPerRow: w.uint32, rowsPerLayer: h.uint32)
    var dst = GPUTextureRegion(texture: cast[ptr GPUTexture](tex),
      mipLevel: level.uint32, layer: layer.uint32,
      x: x.uint32, y: y.uint32, w: w.uint32, h: h.uint32, d: 1)
    uploadToGPUTexture(copy, addr src, addr dst, false)
    endGPUCopyPass(copy)
    # Transfer buffer must outlive the submit; SDL_GPU transfer
    # buffers are reference counted by command buffers, and
    # releasing right after recording is the documented pattern
    # used by backend.uploadPixels.
    releaseGPUTransferBuffer(device, tb)
  if inFrame:
    queueGpuAction(doUpload)
  else:
    let c = acquireGPUCommandBuffer(device)
    doUpload(c)
    discard submitGPUCommandBuffer(c)

proc downloadTexRegion(tex: pointer, w, h, layer, level,
                       bpp: int): seq[uint8] =
  ## Synchronous download (last completed GPU contents).
  if tex == nil or not ready: return @[]
  let size = (w * h * bpp).uint32
  var tbInfo = GPUTransferBufferCreateInfo(
    usage: GPU_TRANSFERBUFFERUSAGE_DOWNLOAD, size: size)
  let tb = createGPUTransferBuffer(device, addr tbInfo)
  if tb == nil: return @[]
  let c = acquireGPUCommandBuffer(device)
  let copy = beginGPUCopyPass(c)
  var src = GPUTextureRegion(texture: cast[ptr GPUTexture](tex),
    mipLevel: level.uint32, layer: layer.uint32,
    w: w.uint32, h: h.uint32, d: 1)
  var dst = GPUTextureTransferInfo(
    transferBuffer: cast[ptr GPUTransferBuffer](tb),
    pixelsPerRow: w.uint32, rowsPerLayer: h.uint32)
  downloadFromGPUTexture(copy, addr src, addr dst)
  endGPUCopyPass(copy)
  let fence = submitGPUCommandBufferAndAcquireFence(c)
  var fences = [fence]
  discard waitForGPUFences(device, true, fences)
  releaseGPUFence(device, fence)
  let mapped = mapGPUTransferBuffer(device, tb, false)
  result = newSeq[uint8](size.int)
  if mapped != nil: copyMem(addr result[0], mapped, size.int)
  unmapGPUTransferBuffer(device, tb)
  releaseGPUTransferBuffer(device, tb)

proc fullMipLevels(w, h: int): int =
  result = 1
  var m = max(w, h)
  while m > 1:
    m = m div 2
    inc result

proc createRlTexture(w, h, format, mipmapCount: int,
                     isCube: bool): TexEntry =
  let gpuFormat = gpuFormatFor(format)
  if gpuFormat == GPU_TEXTUREFORMAT_INVALID:
    logMsg("rlgl: pixel format " & rlGetPixelFormatName(format) &
           " has no SDL_GPU equivalent (ETC/PVRT)")
    return nil
  let texType = if isCube: GPU_TEXTURETYPE_CUBE
                else: GPU_TEXTURETYPE_2D
  var usage = GPU_TEXTUREUSAGE_SAMPLER.uint32
  let withTarget = usage or GPU_TEXTUREUSAGE_COLOR_TARGET.uint32
  # SDL forbids STORAGE_READ combined with SAMPLER; readonly
  # image binds use a temporary copy (see dispatch).
  let withStorage = withTarget or
    GPU_TEXTUREUSAGE_COMPUTE_STORAGE_WRITE.uint32
  if gpuTextureSupportsFormat(device, gpuFormat, texType, withStorage):
    usage = withStorage
  elif gpuTextureSupportsFormat(device, gpuFormat, texType, withTarget):
    usage = withTarget
  elif not gpuTextureSupportsFormat(device, gpuFormat, texType, usage):
    logMsg("rlgl: GPU does not support format " &
           rlGetPixelFormatName(format))
    return nil
  var levels = max(mipmapCount, 1)
  if (usage and GPU_TEXTUREUSAGE_COLOR_TARGET.uint32) != 0 and
     not isCompressedFormat(format):
    # Allocate the full chain so rlGenTextureMipmaps works later.
    levels = max(levels, fullMipLevels(w, h))
  var info = GPUTextureCreateInfo(type: texType, format: gpuFormat,
    usage: usage, width: w.uint32, height: h.uint32,
    layerCountOrDepth: if isCube: 6'u32 else: 1'u32,
    numLevels: levels.uint32, sampleCount: GPU_SAMPLECOUNT_1)
  let tex = createGPUTexture(device, addr info)
  if tex == nil:
    logMsg("rlgl: SDL_CreateGPUTexture failed: " & $getError())
    return nil
  result = TexEntry(id: newRlId(), tex: cast[pointer](tex), w: w, h: h,
    format: format, gpuFormat: gpuFormat, levels: levels,
    isCube: isCube, usage: usage, own: true,
    filter: TEXTURE_FILTER_POINT.ord,
    wrapS: TEXTURE_WRAP_REPEAT.ord, wrapT: TEXTURE_WRAP_REPEAT.ord,
    minFilter: RL_TEXTURE_FILTER_NEAREST,
    magFilter: RL_TEXTURE_FILTER_NEAREST, aniso: 1)
  textures[result.id] = result
  # Reachable by id from the raylib-level API too (a Texture2D
  # assembled from this id, BeginTextureMode, DrawTextureRec).
  registerTextureId(result.id, result.tex, nil, w, h, gpuFormat,
                    isCube = isCube)

proc maybeGenMips(entry: TexEntry, providedLevels: int) =
  if entry.levels > providedLevels and
     (entry.usage and GPU_TEXTUREUSAGE_COLOR_TARGET.uint32) != 0:
    let tex = entry.tex
    proc gen(cmdBuf: GPUCommandBuffer) =
      generateMipmapsForGPUTexture(cmdBuf, cast[GPUTexture](tex))
    if inFrame:
      queueGpuAction(gen)
    else:
      let c = acquireGPUCommandBuffer(device)
      gen(c)
      discard submitGPUCommandBuffer(c)

proc rlLoadTexture*(data: pointer, width, height, format,
                    mipmapCount: int): uint32 =
  ## Load texture data. `data` holds mipmapCount levels back to
  ## back (or nil for an empty texture).
  ensureInit()
  if not ready or width <= 0 or height <= 0: return 0
  let entry = createRlTexture(width, height, format, mipmapCount,
                              isCube = false)
  if entry == nil: return 0
  if data != nil:
    var offset = 0
    for level in 0 ..< max(mipmapCount, 1):
      let lw = max(width shr level, 1)
      let lh = max(height shr level, 1)
      let srcPtr = cast[pointer](cast[uint](data) + offset.uint)
      let bytes = convertForUpload(srcPtr, lw, lh, format,
                                   entry.gpuFormat)
      uploadTexRegion(entry.tex, bytes, 0, 0, lw, lh, 0, level)
      offset += GetPixelDataSize(lw, lh, format)
    maybeGenMips(entry, max(mipmapCount, 1))
  entry.id

proc rlLoadTexture*(data: openArray[uint8], width, height, format,
                    mipmapCount: int): uint32 =
  rlLoadTexture(if data.len > 0: unsafeAddr data[0] else: nil,
                width, height, format, mipmapCount)

proc rlLoadTextureDepth*(width, height: int,
                         useRenderBuffer: bool): uint32 =
  ## Load depth texture/renderbuffer (to be attached to fbo).
  ## SDL_GPU depth textures are both, so useRenderBuffer only
  ## changes whether the result may be sampled (it may either way;
  ## the flag is recorded).
  ensureInit()
  if not ready or width <= 0 or height <= 0: return 0
  let usage = GPU_TEXTUREUSAGE_DEPTH_STENCIL_TARGET.uint32 or
              GPU_TEXTUREUSAGE_SAMPLER.uint32
  var info = GPUTextureCreateInfo(type: GPU_TEXTURETYPE_2D,
    format: depthFormat, usage: usage, width: width.uint32,
    height: height.uint32, layerCountOrDepth: 1, numLevels: 1,
    sampleCount: GPU_SAMPLECOUNT_1)
  let tex = createGPUTexture(device, addr info)
  if tex == nil:
    logMsg("rlgl: depth texture creation failed: " & $getError())
    return 0
  let entry = TexEntry(id: newRlId(), tex: cast[pointer](tex),
    w: width, h: height, format: 0, gpuFormat: depthFormat,
    levels: 1, isDepth: true, isRenderbuffer: useRenderBuffer,
    usage: usage, own: true,
    wrapS: TEXTURE_WRAP_CLAMP.ord, wrapT: TEXTURE_WRAP_CLAMP.ord,
    minFilter: RL_TEXTURE_FILTER_NEAREST,
    magFilter: RL_TEXTURE_FILTER_NEAREST, aniso: 1)
  textures[entry.id] = entry
  registerTextureId(entry.id, entry.tex, nil, width, height,
                    depthFormat, isDepth = true)
  entry.id

proc rlLoadTextureCubemap*(data: pointer, size, format,
                           mipmapCount: int): uint32 =
  ## Load texture cubemap data (6 faces per mip level, in
  ## +X,-X,+Y,-Y,+Z,-Z order, or nil for an empty cubemap).
  ensureInit()
  if not ready or size <= 0: return 0
  let entry = createRlTexture(size, size, format, mipmapCount,
                              isCube = true)
  if entry == nil: return 0
  entry.minFilter = if mipmapCount > 1: RL_TEXTURE_FILTER_MIP_LINEAR
                    else: RL_TEXTURE_FILTER_LINEAR
  entry.magFilter = RL_TEXTURE_FILTER_LINEAR
  entry.filter = TEXTURE_FILTER_BILINEAR.ord
  entry.wrapS = TEXTURE_WRAP_CLAMP.ord
  entry.wrapT = TEXTURE_WRAP_CLAMP.ord
  if data != nil:
    var offset = 0
    for level in 0 ..< max(mipmapCount, 1):
      let ls = max(size shr level, 1)
      for face in 0 ..< 6:
        let srcPtr = cast[pointer](cast[uint](data) + offset.uint)
        let bytes = convertForUpload(srcPtr, ls, ls, format,
                                     entry.gpuFormat)
        uploadTexRegion(entry.tex, bytes, 0, 0, ls, ls, face, level)
        offset += GetPixelDataSize(ls, ls, format)
    maybeGenMips(entry, max(mipmapCount, 1))
  entry.id

proc rlUpdateTexture*(id: uint32, offsetX, offsetY, width, height,
                      format: int, data: pointer) =
  ## Update texture with new data on GPU.
  ensureInit()
  let entry = texEntry(id)
  if entry == nil or data == nil:
    logMsg("rlgl: rlUpdateTexture unknown id " & $id)
    return
  if isCompressedFormat(format):
    logMsg("rlgl: rlUpdateTexture does not support compressed " &
           "formats (as in rlgl)")
    return
  let bytes = convertForUpload(data, width, height, format,
                               entry.gpuFormat)
  uploadTexRegion(entry.tex, bytes, offsetX, offsetY, width, height,
                  0, 0)

proc rlGetGlTextureFormats*(format: int,
                            glInternalFormat, glFormat,
                            glType: ptr uint32) =
  ## Get OpenGL internal formats (GL 3.3 values, as rlgl reports
  ## them; informational — the GPU storage format may differ, see
  ## the module header).
  var internal, fmt, typ: uint32
  case format
  of RL_PIXELFORMAT_UNCOMPRESSED_GRAYSCALE.ord:
    internal = 0x8229; fmt = 0x1903; typ = 0x1401 # R8, RED, UBYTE
  of RL_PIXELFORMAT_UNCOMPRESSED_GRAY_ALPHA.ord:
    internal = 0x822B; fmt = 0x8227; typ = 0x1401 # RG8, RG, UBYTE
  of RL_PIXELFORMAT_UNCOMPRESSED_R5G6B5.ord:
    internal = 0x8D62; fmt = 0x1907; typ = 0x8363 # RGB565, RGB, 565
  of RL_PIXELFORMAT_UNCOMPRESSED_R8G8B8.ord:
    internal = 0x8051; fmt = 0x1907; typ = 0x1401 # RGB8
  of RL_PIXELFORMAT_UNCOMPRESSED_R5G5B5A1.ord:
    internal = 0x8057; fmt = 0x1908; typ = 0x8034 # RGB5_A1, RGBA
  of RL_PIXELFORMAT_UNCOMPRESSED_R4G4B4A4.ord:
    internal = 0x8056; fmt = 0x1908; typ = 0x8033 # RGBA4
  of RL_PIXELFORMAT_UNCOMPRESSED_R8G8B8A8.ord:
    internal = 0x8058; fmt = 0x1908; typ = 0x1401 # RGBA8
  of RL_PIXELFORMAT_UNCOMPRESSED_R32.ord:
    internal = 0x822E; fmt = 0x1903; typ = 0x1406 # R32F
  of RL_PIXELFORMAT_UNCOMPRESSED_R32G32B32.ord:
    internal = 0x8815; fmt = 0x1907; typ = 0x1406 # RGB32F
  of RL_PIXELFORMAT_UNCOMPRESSED_R32G32B32A32.ord:
    internal = 0x8814; fmt = 0x1908; typ = 0x1406 # RGBA32F
  of RL_PIXELFORMAT_UNCOMPRESSED_R16.ord:
    internal = 0x822D; fmt = 0x1903; typ = 0x140B # R16F, HALF
  of RL_PIXELFORMAT_UNCOMPRESSED_R16G16B16.ord:
    internal = 0x881B; fmt = 0x1907; typ = 0x140B # RGB16F
  of RL_PIXELFORMAT_UNCOMPRESSED_R16G16B16A16.ord:
    internal = 0x881A; fmt = 0x1908; typ = 0x140B # RGBA16F
  of RL_PIXELFORMAT_COMPRESSED_DXT1_RGB.ord:
    internal = 0x83F0 # COMPRESSED_RGB_S3TC_DXT1
  of RL_PIXELFORMAT_COMPRESSED_DXT1_RGBA.ord:
    internal = 0x83F1
  of RL_PIXELFORMAT_COMPRESSED_DXT3_RGBA.ord:
    internal = 0x83F2
  of RL_PIXELFORMAT_COMPRESSED_DXT5_RGBA.ord:
    internal = 0x83F3
  of RL_PIXELFORMAT_COMPRESSED_ETC1_RGB.ord:
    internal = 0x8D64
  of RL_PIXELFORMAT_COMPRESSED_ETC2_RGB.ord:
    internal = 0x9274
  of RL_PIXELFORMAT_COMPRESSED_ETC2_EAC_RGBA.ord:
    internal = 0x9278
  of RL_PIXELFORMAT_COMPRESSED_PVRT_RGB.ord:
    internal = 0x8C00
  of RL_PIXELFORMAT_COMPRESSED_PVRT_RGBA.ord:
    internal = 0x8C02
  of RL_PIXELFORMAT_COMPRESSED_ASTC_4x4_RGBA.ord:
    internal = 0x93B0
  of RL_PIXELFORMAT_COMPRESSED_ASTC_8x8_RGBA.ord:
    internal = 0x93B7
  else:
    logMsg("rlgl: rlGetGlTextureFormats unknown format " & $format)
  if glInternalFormat != nil: glInternalFormat[] = internal
  if glFormat != nil: glFormat[] = fmt
  if glType != nil: glType[] = typ

proc rlGetGlTextureFormats*(format: int,
                            glInternalFormat, glFormat,
                            glType: var uint32) =
  rlGetGlTextureFormats(format, addr glInternalFormat, addr glFormat,
                        addr glType)

proc rlUnloadTexture*(id: uint32) =
  ## Unload texture from GPU memory.
  let entry = texEntry(id)
  if entry == nil: return
  textures.del(id)
  for slot in 0 ..< S.texSlots.len:
    if S.texSlots[slot] == id: S.texSlots[slot] = 0
  if entry.own:
    unregisterTextureId(id, entry.tex)
  if entry.own and entry.tex != nil and device != nil:
    releaseGPUTexture(device, cast[GPUTexture](entry.tex))
  if entry.roCopy != nil and device != nil:
    releaseGPUTexture(device, cast[GPUTexture](entry.roCopy))

proc rlGenTextureMipmaps*(id: uint32, width, height, format: int,
                          mipmaps: ptr int) =
  ## Generate mipmap data for selected texture.
  ensureInit()
  let entry = texEntry(id)
  if entry == nil:
    logMsg("rlgl: rlGenTextureMipmaps unknown id " & $id)
    return
  if (entry.usage and GPU_TEXTUREUSAGE_COLOR_TARGET.uint32) == 0:
    logMsg("rlgl: rlGenTextureMipmaps: texture format does not " &
           "support GPU mipmap generation")
    return
  let tex = entry.tex
  proc gen(cmdBuf: GPUCommandBuffer) =
    generateMipmapsForGPUTexture(cmdBuf, cast[GPUTexture](tex))
  if inFrame:
    queueGpuAction(gen)
  else:
    let c = acquireGPUCommandBuffer(device)
    gen(c)
    discard submitGPUCommandBuffer(c)
  if mipmaps != nil:
    mipmaps[] = fullMipLevels(width, height)

proc rlGenTextureMipmaps*(id: uint32, width, height, format: int,
                          mipmaps: var int) =
  rlGenTextureMipmaps(id, width, height, format, addr mipmaps)

proc cCalloc(nmemb, size: csize_t): pointer
  {.importc: "calloc", header: "<stdlib.h>".}

proc rlReadTexturePixels*(id: uint32, width, height,
                          format: int): pointer =
  ## Read texture pixel data. Returns calloc'd memory in the
  ## requested format (free with MemFree), or nil on failure.
  ensureInit()
  let entry = texEntry(id)
  if entry == nil:
    logMsg("rlgl: rlReadTexturePixels unknown id " & $id)
    return nil
  if isCompressedFormat(format):
    logMsg("rlgl: rlReadTexturePixels does not support compressed " &
           "formats (as in rlgl)")
    return nil
  let bpp = gpuBytesPerPixel(entry.gpuFormat)
  let raw = downloadTexRegion(entry.tex, width, height, 0, 0, bpp)
  if raw.len == 0: return nil
  let outSize = GetPixelDataSize(width, height, format)
  result = cCalloc(1, outSize.csize_t)
  if result == nil: return nil
  var outBytes = newSeq[uint8](outSize)
  # Decode the GPU format to normalized floats, re-encode as asked.
  for i in 0 ..< width * height:
    var pix: array[4, float32] = [0'f32, 0, 0, 1]
    case entry.gpuFormat
    of GPU_TEXTUREFORMAT_R8G8B8A8_UNORM:
      pix = readPixelF(raw, i * 4,
                       RL_PIXELFORMAT_UNCOMPRESSED_R8G8B8A8.ord)
    of GPU_TEXTUREFORMAT_R32_FLOAT:
      pix = readPixelF(raw, i * 4, RL_PIXELFORMAT_UNCOMPRESSED_R32.ord)
    of GPU_TEXTUREFORMAT_R32G32B32A32_FLOAT:
      pix = readPixelF(raw, i * 16,
                       RL_PIXELFORMAT_UNCOMPRESSED_R32G32B32A32.ord)
    of GPU_TEXTUREFORMAT_R16_FLOAT:
      pix = readPixelF(raw, i * 2, RL_PIXELFORMAT_UNCOMPRESSED_R16.ord)
    of GPU_TEXTUREFORMAT_R16G16B16A16_FLOAT:
      pix = readPixelF(raw, i * 8,
                       RL_PIXELFORMAT_UNCOMPRESSED_R16G16B16A16.ord)
    of GPU_TEXTUREFORMAT_D32_FLOAT:
      pix = readPixelF(raw, i * 4, RL_PIXELFORMAT_UNCOMPRESSED_R32.ord)
    else:
      pix = readPixelF(raw, i * bpp,
                       RL_PIXELFORMAT_UNCOMPRESSED_R8G8B8A8.ord)
    writePixelF(outBytes, i * bytesPerPixel(format), format, pix)
  copyMem(result, addr outBytes[0], outSize)

proc rlReadScreenPixels*(width, height: int): ptr uint8 =
  ## Read screen pixel data (color buffer), RGBA8, top row first,
  ## alpha forced to 255. Returns calloc'd memory (free with
  ## MemFree). Inside a frame this is the last completed frame.
  ensureInit()
  if width <= 0 or height <= 0: return nil
  let img = captureScreenImage()
  result = cast[ptr uint8](cCalloc(1, (width * height * 4).csize_t))
  if result == nil or img.width <= 0: return result
  let dst = cast[ptr UncheckedArray[uint8]](result)
  for y in 0 ..< height:
    let sy = min(y * img.height div height, img.height - 1)
    for x in 0 ..< width:
      let sx = min(x * img.width div width, img.width - 1)
      let si = (sy * img.width + sx) * 4
      let di = (y * width + x) * 4
      dst[di] = img.data[si]
      dst[di + 1] = img.data[si + 1]
      dst[di + 2] = img.data[si + 2]
      dst[di + 3] = 255

proc applyTextureParam(entry: TexEntry, param, value: int) =
  case param
  of RL_TEXTURE_WRAP_S, RL_TEXTURE_WRAP_T:
    let wrap = case value
      of RL_TEXTURE_WRAP_REPEAT: TEXTURE_WRAP_REPEAT.ord
      of RL_TEXTURE_WRAP_CLAMP: TEXTURE_WRAP_CLAMP.ord
      of RL_TEXTURE_WRAP_MIRROR_REPEAT: TEXTURE_WRAP_MIRROR_REPEAT.ord
      of RL_TEXTURE_WRAP_MIRROR_CLAMP: TEXTURE_WRAP_MIRROR_CLAMP.ord
      else: -1
    if wrap >= 0:
      if param == RL_TEXTURE_WRAP_S: entry.wrapS = wrap
      else: entry.wrapT = wrap
  of RL_TEXTURE_MAG_FILTER:
    entry.magFilter = value
  of RL_TEXTURE_MIN_FILTER:
    entry.minFilter = value
    entry.filter = case value
      of RL_TEXTURE_FILTER_NEAREST: TEXTURE_FILTER_POINT.ord
      of RL_TEXTURE_FILTER_LINEAR: TEXTURE_FILTER_BILINEAR.ord
      else: TEXTURE_FILTER_TRILINEAR.ord
  of RL_TEXTURE_FILTER_ANISOTROPIC:
    entry.aniso = max(value, 1)
  of RL_TEXTURE_MIPMAP_BIAS_RATIO:
    entry.mipBias = value.float32 / 100.0'f32
  else:
    logMsg("rlgl: unknown texture parameter " & $param)

proc rlTextureParameters*(id: uint32, param, value: int) =
  ## Set texture parameters (filter, wrap).
  ensureInit()
  let entry = texEntry(id)
  if entry == nil:
    logMsg("rlgl: rlTextureParameters unknown id " & $id)
    return
  applyTextureParam(entry, param, value)

proc rlCubemapParameters*(id: uint32, param, value: int) =
  ## Set cubemap parameters (filter, wrap).
  rlTextureParameters(id, param, value)

proc rlActiveTextureSlot*(slot: int) =
  ## Select and active a texture slot.
  ensureInit()
  if slot >= 0 and slot < S.texSlots.len:
    S.activeSlot = slot
  else:
    logMsg("rlgl: texture slot out of range: " & $slot)

proc applySamplerUnits(slot: int) # forward (shader section)

proc syncExternalTexSlot(slot: int) =
  ## Mirror the rlgl texture unit into the backend's external
  ## slots, so custom shaders (material shaders, SetShaderValue
  ## with a unit number) see the same bindings at draw time.
  while externalTexSlots.len <= slot:
    externalTexSlots.add ShaderTexBinding(slot: externalTexSlots.len)
  let e = texEntry(S.texSlots[slot])
  if e != nil and e.tex != nil:
    externalTexSlots[slot] = ShaderTexBinding(slot: slot, tex: e.tex,
                                              sampler: samplerForTex(e))
  else:
    externalTexSlots[slot] = ShaderTexBinding(slot: slot)

proc rlEnableTexture*(id: uint32) =
  ## Enable texture (bind to the active slot; slot 0 also becomes
  ## the batch draw texture).
  ensureInit()
  S.texSlots[S.activeSlot] = id
  S.cubeSlots[S.activeSlot] = false
  syncExternalTexSlot(S.activeSlot)
  applySamplerUnits(S.activeSlot)
  if S.activeSlot == 0:
    rlSetTexture(id)

proc rlDisableTexture*() =
  ## Disable texture (unbind the active slot).
  ensureInit()
  S.texSlots[S.activeSlot] = 0
  S.cubeSlots[S.activeSlot] = false
  syncExternalTexSlot(S.activeSlot)
  if S.activeSlot == 0:
    rlSetTexture(0)

proc rlEnableTextureCubemap*(id: uint32) =
  ## Enable texture cubemap (bind to the active slot).
  ensureInit()
  S.texSlots[S.activeSlot] = id
  S.cubeSlots[S.activeSlot] = true
  syncExternalTexSlot(S.activeSlot)
  applySamplerUnits(S.activeSlot)
  if S.activeSlot == 0:
    rlSetTexture(id)

proc rlDisableTextureCubemap*() =
  ## Disable texture cubemap.
  rlDisableTexture()

proc rlRegisterTexture*(texture: Texture2D): uint32 =
  ## rayndl extra: register a raylib Texture so its pixels can be
  ## used through rlgl ids (rlSetTexture, rlBindImageTexture...).
  ## Returns the rlgl id (not texture.id). The texture stays owned
  ## by the caller; rlUnloadTexture only unregisters it.
  ensureInit()
  if texture.internalTex == nil: return 0
  for _, e in textures:
    if e.tex == texture.internalTex and not e.own:
      return e.id
  let entry = TexEntry(id: newRlId(), tex: texture.internalTex,
    w: texture.width, h: texture.height, format: texture.format,
    gpuFormat: GPU_TEXTUREFORMAT_R8G8B8A8_UNORM,
    levels: max(texture.mipmaps, 1), own: false,
    usage: GPU_TEXTUREUSAGE_SAMPLER.uint32 or
           GPU_TEXTUREUSAGE_COLOR_TARGET.uint32,
    filter: texture.internalFilter,
    wrapS: texture.internalWrap, wrapT: texture.internalWrap,
    minFilter: RL_TEXTURE_FILTER_NEAREST,
    magFilter: RL_TEXTURE_FILTER_NEAREST, aniso: 1,
    external: texture)
  textures[entry.id] = entry
  registerTextureId(texture)
  registerTextureId(entry.id, entry.tex, texture.internalSampler,
                    entry.w, entry.h, entry.gpuFormat)
  entry.id

# ------------------------------------------------------------ framebuffers
proc pushFboTarget(fbo: FboEntry) # forward (below)

proc fboEntry(id: uint32): FboEntry =
  ## rlgl framebuffer entry, synthesizing an alias for a raylib
  ## RenderTexture2D id found in the backend registry (so
  ## rlEnableFramebuffer(renderTexture.id) works).
  if id == 0: return nil
  if id in framebuffers: return framebuffers[id]
  let reg = resolveFramebufferId(id)
  if reg.colorTexId == 0: return nil
  let color = texEntry(reg.colorTexId)
  if color == nil: return nil
  result = FboEntry(id: id, drawBuffers: 1, own: false)
  result.color[0] = AttachEntry(texId: reg.colorTexId, tex: color.tex,
    gpuFormat: color.gpuFormat, w: color.w, h: color.h)
  result.hasColor[0] = true
  if reg.depthTexId != 0:
    let depth = texEntry(reg.depthTexId)
    if depth != nil:
      result.depth = AttachEntry(texId: reg.depthTexId,
        tex: depth.tex, gpuFormat: depth.gpuFormat,
        w: depth.w, h: depth.h)
      result.hasDepth = true
  framebuffers[id] = result

proc rlLoadFramebuffer*(): uint32 =
  ## Load an empty framebuffer (no textures attached).
  ensureInit()
  let entry = FboEntry(id: newRlId(), drawBuffers: 1, own: true)
  framebuffers[entry.id] = entry
  entry.id

proc rlFramebufferAttach*(fboId, texId: uint32, attachType,
                          texType, mipLevel: int) =
  ## Attach texture/renderbuffer to a framebuffer.
  ensureInit()
  let fbo = fboEntry(fboId)
  let tex = texEntry(texId)
  if fbo == nil or tex == nil:
    logMsg("rlgl: rlFramebufferAttach unknown fbo/texture id")
    return
  let layer = if texType >= RL_ATTACHMENT_CUBEMAP_POSITIVE_X.ord and
                 texType <= RL_ATTACHMENT_CUBEMAP_NEGATIVE_Z.ord:
                texType
              else: 0
  let att = AttachEntry(texId: texId, tex: tex.tex,
    gpuFormat: tex.gpuFormat,
    w: max(tex.w shr mipLevel, 1), h: max(tex.h shr mipLevel, 1),
    mip: mipLevel, layer: layer)
  if attachType >= RL_ATTACHMENT_COLOR_CHANNEL0.ord and
     attachType <= RL_ATTACHMENT_COLOR_CHANNEL7.ord:
    fbo.color[attachType] = att
    fbo.hasColor[attachType] = true
  elif attachType == RL_ATTACHMENT_DEPTH.ord:
    fbo.depth = att
    fbo.hasDepth = true
  elif attachType == RL_ATTACHMENT_STENCIL.ord:
    fbo.stencil = att
    fbo.hasStencil = true
  else:
    logMsg("rlgl: rlFramebufferAttach unknown attach type " &
           $attachType)
    return
  registerFramebufferId(fboId,
    if fbo.hasColor[0]: fbo.color[0].texId else: 0,
    if fbo.hasDepth: fbo.depth.texId else: 0)
  # Bound while still empty (the hybrid/write-depth idiom:
  # rlEnableFramebuffer, then create + attach textures): now that
  # a color attachment exists, the target goes on the stack.
  if S.activeFbo == fboId and not S.fboTargetPushed and
     fbo.hasColor[0]:
    pushFboTarget(fbo)

proc rlFramebufferComplete*(id: uint32): bool =
  ## Verify framebuffer is complete.
  ensureInit()
  let fbo = fboEntry(id)
  if fbo == nil: return false
  if not fbo.hasColor[0] and not fbo.hasDepth:
    logMsg("rlgl: framebuffer incomplete: missing attachment")
    return false
  if fbo.hasColor[0] and fbo.hasDepth and
     (fbo.color[0].w != fbo.depth.w or fbo.color[0].h != fbo.depth.h):
    logMsg("rlgl: framebuffer incomplete: dimension mismatch")
    return false
  true

proc rlUnloadFramebuffer*(id: uint32) =
  ## Delete framebuffer from GPU (attachments are not deleted).
  let fbo = fboEntry(id)
  if fbo == nil: return
  if S.activeFbo == id:
    # Pop our target if it is still on the stack.
    for i in countdown(S.fboStack.len - 1, 0):
      if S.fboStack[i].id == id:
        if targetStack.len > S.fboStack[i].stackLen:
          targetStack.setLen(S.fboStack[i].stackLen)
          pushSegmentForTarget(flushHook = false)
        S.fboStack.delete(i)
    S.activeFbo = 0
  if S.readFbo == id: S.readFbo = 0
  if fbo.ownDepth != nil and device != nil:
    releaseGPUTexture(device, cast[GPUTexture](fbo.ownDepth))
  if fbo.own:
    unregisterFramebufferId(id)
  framebuffers.del(id)

proc pushFboTarget(fbo: FboEntry) =
  ## Put the framebuffer's color attachment on the target stack
  ## (caller guarantees hasColor[0]).
  let color = fbo.color[0]
  var depthTex: pointer
  if fbo.hasDepth:
    depthTex = fbo.depth.tex
  else:
    if fbo.ownDepth == nil or fbo.ownDepthW != color.w or
       fbo.ownDepthH != color.h:
      if fbo.ownDepth != nil:
        releaseGPUTexture(device, cast[GPUTexture](fbo.ownDepth))
      fbo.ownDepth = cast[pointer](createGpuTexture(color.w, color.h,
        depthFormat, GPU_TEXTUREUSAGE_DEPTH_STENCIL_TARGET.uint32))
      fbo.ownDepthW = color.w
      fbo.ownDepthH = color.h
    depthTex = fbo.ownDepth
  S.fboStack.add (fbo.id, targetStack.len)
  targetStack.add Target(tex: color.tex, depth: depthTex,
    w: color.w, h: color.h, format: color.gpuFormat,
    samples: GPU_SAMPLECOUNT_1, isScreen: false,
    layer: color.layer, mip: color.mip)
  pushSegmentForTarget(flushHook = false)
  S.fboTargetPushed = true
  S.fbWidth = color.w
  S.fbHeight = color.h

proc enableFbo(id: uint32) =
  flushActiveBatch()
  if id == 0:
    # Back to the previous target (screen or render texture).
    if S.fboTargetPushed and S.fboStack.len > 0:
      let entry = S.fboStack[^1]
      S.fboStack.setLen(S.fboStack.len - 1)
      if targetStack.len > entry.stackLen:
        targetStack.setLen(entry.stackLen)
      pushSegmentForTarget(flushHook = false)
    S.activeFbo = 0
    S.fboTargetPushed = false
    return
  let fbo = fboEntry(id)
  if fbo == nil:
    logMsg("rlgl: rlEnableFramebuffer unknown id " & $id)
    return
  S.activeFbo = id
  if fbo.hasColor[0]:
    pushFboTarget(fbo)
  else:
    # Binding an empty framebuffer is legal in OpenGL and is how
    # the hybrid/write-depth examples build their target
    # (rlEnableFramebuffer, create textures, attach, complete,
    # rlDisableFramebuffer). Record the binding; the target is
    # pushed when the color attachment arrives. Drawing into it
    # before that goes to the previous target, as with an
    # incomplete FBO in GL (undefined, but not an error here).
    S.fboTargetPushed = false

proc rlEnableFramebuffer*(id: uint32) =
  ## Enable render texture (fbo).
  ensureInit()
  if S.activeFbo == id and id != 0: return
  if S.activeFbo != 0: enableFbo(0)
  enableFbo(id)

proc rlDisableFramebuffer*() =
  ## Disable render texture (fbo), return to default framebuffer.
  ensureInit()
  if S.activeFbo != 0: enableFbo(0)
  S.fbWidth = max(renderW, screenW)
  S.fbHeight = max(renderH, screenH)

proc rlGetActiveFramebuffer*(): uint32 =
  ## Get the currently active render texture (fbo), 0 for default.
  S.activeFbo

proc rlBindFramebuffer*(target, framebuffer: uint32) =
  ## Bind framebuffer (FBO). target is RL_READ_FRAMEBUFFER,
  ## RL_DRAW_FRAMEBUFFER or RL_FRAMEBUFFER (both).
  ensureInit()
  if target == RL_READ_FRAMEBUFFER.uint32:
    S.readFbo = framebuffer
  elif target == RL_DRAW_FRAMEBUFFER.uint32:
    if framebuffer == 0: rlDisableFramebuffer()
    else: rlEnableFramebuffer(framebuffer)
  elif target == RL_FRAMEBUFFER.uint32:
    S.readFbo = framebuffer
    if framebuffer == 0: rlDisableFramebuffer()
    else: rlEnableFramebuffer(framebuffer)
  else:
    logMsg("rlgl: rlBindFramebuffer unknown target " & $target)

proc rlActiveDrawBuffers*(count: int) =
  ## Activate multiple draw color buffers. Recorded; only color
  ## channel 0 is rendered (see module header on MRT).
  ensureInit()
  if count <= 0:
    logMsg("rlgl: one color buffer active by default")
    return
  if count > 8:
    logMsg("rlgl: max color buffers limited to 8")
    return
  let fbo = fboEntry(S.activeFbo)
  if fbo != nil: fbo.drawBuffers = count
  if count > 1:
    logMsg("rlgl: rlActiveDrawBuffers(" & $count & "): only color " &
           "channel 0 is rendered (no MRT in the backend)")

proc fboColorTex(id: uint32): tuple[tex: pointer, w, h: int,
                                     format: GPUTextureFormat,
                                     layer, mip: int] =
  ## Resolves a framebuffer id (0 = screen) to its color texture.
  if id == 0:
    (screenTexture(), max(renderW, screenW), max(renderH, screenH),
     swapFormat, 0, 0)
  else:
    let fbo = fboEntry(id)
    if fbo != nil and fbo.hasColor[0]:
      (fbo.color[0].tex, fbo.color[0].w, fbo.color[0].h,
       fbo.color[0].gpuFormat, fbo.color[0].layer, fbo.color[0].mip)
    else:
      (nil, 0, 0, GPU_TEXTUREFORMAT_INVALID, 0, 0)

proc rlBlitFramebuffer*(srcX, srcY, srcWidth, srcHeight, dstX, dstY,
                        dstWidth, dstHeight, bufferMask: int) =
  ## Blit active framebuffer to main framebuffer. As in rlgl.h,
  ## the width/height parameters are the second corner coordinates
  ## (they are passed straight to glBlitFramebuffer), in GL
  ## bottom-left-origin coordinates. Source is the read
  ## framebuffer (or the active one), destination the draw
  ## framebuffer (or the screen).
  ensureInit()
  flushActiveBatch()
  let srcId = if S.readFbo != 0: S.readFbo else: S.activeFbo
  let dstId = S.activeFbo
  let src = fboColorTex(srcId)
  let dst = fboColorTex(dstId)
  if src.tex == nil and srcId != 0 or dst.tex == nil and dstId != 0:
    logMsg("rlgl: rlBlitFramebuffer incomplete framebuffer")
    return
  # GL corners -> SDL top-left rects.
  var sx0 = srcX; var sx1 = srcWidth
  var sy0 = src.h - srcHeight; var sy1 = src.h - srcY
  var dx0 = dstX; var dx1 = dstWidth
  var dy0 = dst.h - dstHeight; var dy1 = dst.h - dstY
  var flip = FLIP_NONE
  if sx1 < sx0: swap(sx0, sx1); flip = FLIP_HORIZONTAL
  if dx1 < dx0:
    swap(dx0, dx1)
    flip = if flip == FLIP_HORIZONTAL: FLIP_NONE
           else: FLIP_HORIZONTAL
  if sy1 < sy0:
    swap(sy0, sy1)
    flip = case flip
      of FLIP_NONE: FLIP_VERTICAL
      of FLIP_HORIZONTAL: FLIP_HORIZONTAL_AND_VERTICAL
      else: flip
  if dy1 < dy0:
    swap(dy0, dy1)
    flip = case flip
      of FLIP_NONE: FLIP_VERTICAL
      of FLIP_VERTICAL: FLIP_NONE
      of FLIP_HORIZONTAL: FLIP_HORIZONTAL_AND_VERTICAL
      else: FLIP_HORIZONTAL
  let sw = sx1 - sx0; let sh = sy1 - sy0
  let dw = dx1 - dx0; let dh = dy1 - dy0
  if sw <= 0 or sh <= 0 or dw <= 0 or dh <= 0: return
  let srcTex = src.tex; let dstTex = dst.tex
  let srcLayer = src.layer; let dstLayer = dst.layer
  let srcMip = src.mip; let dstMip = dst.mip
  let doColor = (bufferMask and RL_COLOR_BUFFER_BIT) != 0
  let doDepth = (bufferMask and RL_DEPTH_BUFFER_BIT) != 0
  if (bufferMask and RL_STENCIL_BUFFER_BIT) != 0:
    logMsg("rlgl: stencil blit not supported (no stencil buffer)")
  proc blit(cmdBuf: GPUCommandBuffer) =
    let sTex = if srcTex != nil: srcTex else: screenTexture()
    let dTex = if dstTex != nil: dstTex else: screenTexture()
    if sTex == nil or dTex == nil: return
    if doColor:
      var info: GPUBlitInfo
      info.source = GPUBlitRegion(
        texture: cast[ptr GPUTexture](sTex),
        mipLevel: srcMip.uint32,
        layerOrDepthPlane: srcLayer.uint32,
        x: sx0.uint32, y: sy0.uint32, w: sw.uint32, h: sh.uint32)
      info.destination = GPUBlitRegion(
        texture: cast[ptr GPUTexture](dTex),
        mipLevel: dstMip.uint32,
        layerOrDepthPlane: dstLayer.uint32,
        x: dx0.uint32, y: dy0.uint32, w: dw.uint32, h: dh.uint32)
      info.loadOp = GPU_LOADOP_LOAD
      info.flipMode = flip
      info.filter = GPU_FILTER_NEAREST
      blitGPUTexture(cmdBuf, addr info)
    if doDepth:
      # Depth copy (unscaled only) between the depth attachments.
      let sFbo = fboEntry(srcId); let dFbo = fboEntry(dstId)
      let sDepth = if sFbo != nil and sFbo.hasDepth: sFbo.depth.tex
                   elif srcId == 0: screenDepthTexture()
                   else: nil
      let dDepth = if dFbo != nil and dFbo.hasDepth: dFbo.depth.tex
                   elif dstId == 0: screenDepthTexture()
                   else: nil
      if sDepth != nil and dDepth != nil and sw == dw and sh == dh:
        let copy = beginGPUCopyPass(cmdBuf)
        var sLoc = GPUTextureLocation(
          texture: cast[ptr GPUTexture](sDepth),
          x: sx0.uint32, y: sy0.uint32)
        var dLoc = GPUTextureLocation(
          texture: cast[ptr GPUTexture](dDepth),
          x: dx0.uint32, y: dy0.uint32)
        copyGPUTextureToTexture(copy, addr sLoc, addr dLoc,
                                sw.uint32, sh.uint32, 1, false)
        endGPUCopyPass(copy)
      else:
        logMsg("rlgl: depth blit needs depth attachments and " &
               "unscaled rects")
  if inFrame:
    if srcId == 0 or dstId == 0:
      # Screen blit: divert this frame to the offscreen path so
      # screenTexture() is the real screen content, not a stale
      # texture the direct swapchain path never wrote.
      requestOffscreenFrame()
    queueGpuAction(blit)
  else:
    let c = acquireGPUCommandBuffer(device)
    blit(c)
    discard submitGPUCommandBuffer(c)

proc rlRegisterRenderTexture*(target: RenderTexture2D): uint32 =
  ## rayndl extra: register a RenderTexture2D as an rlgl
  ## framebuffer (color + depth attached) and return its id.
  ensureInit()
  if target.texture.internalTex == nil: return 0
  let texId = rlRegisterTexture(target.texture)
  result = rlLoadFramebuffer()
  rlFramebufferAttach(result, texId, RL_ATTACHMENT_COLOR_CHANNEL0.ord,
                      RL_ATTACHMENT_TEXTURE2D.ord, 0)
  if target.internalDepthTex != nil:
    let depthEntry = TexEntry(id: newRlId(),
      tex: target.internalDepthTex, w: target.texture.width,
      h: target.texture.height, format: 0, gpuFormat: depthFormat,
      levels: 1, isDepth: true, own: false, aniso: 1,
      minFilter: RL_TEXTURE_FILTER_NEAREST,
      magFilter: RL_TEXTURE_FILTER_NEAREST)
    textures[depthEntry.id] = depthEntry
    registerTextureId(depthEntry.id, depthEntry.tex, nil,
                      depthEntry.w, depthEntry.h, depthFormat,
                      isDepth = true)
    rlFramebufferAttach(result, depthEntry.id,
                        RL_ATTACHMENT_DEPTH.ord,
                        RL_ATTACHMENT_TEXTURE2D.ord, 0)

# ---------------------------------------------------------- vertex buffers
proc createGpuBuffer(size: int, usage: uint32): pointer =
  var info = GPUBufferCreateInfo(usage: usage, size: max(size, 4).uint32)
  cast[pointer](createGPUBuffer(device, addr info))

proc uploadBufferRegion(buf: pointer, data: seq[uint8], offset: int) =
  if buf == nil or data.len == 0: return
  let bytes = data
  proc doUpload(cmdBuf: GPUCommandBuffer) =
    var tbInfo = GPUTransferBufferCreateInfo(
      usage: GPU_TRANSFERBUFFERUSAGE_UPLOAD, size: bytes.len.uint32)
    let tb = createGPUTransferBuffer(device, addr tbInfo)
    if tb == nil: return
    let mapped = mapGPUTransferBuffer(device, tb, false)
    copyMem(mapped, unsafeAddr bytes[0], bytes.len)
    unmapGPUTransferBuffer(device, tb)
    let copy = beginGPUCopyPass(cmdBuf)
    var src = GPUTransferBufferLocation(
      transferBuffer: cast[ptr GPUTransferBuffer](tb))
    var dst = GPUBufferRegion(buffer: cast[ptr GPUBuffer](buf),
      offset: offset.uint32, size: bytes.len.uint32)
    uploadToGPUBuffer(copy, addr src, addr dst, false)
    endGPUCopyPass(copy)
    releaseGPUTransferBuffer(device, tb)
  if inFrame:
    queueGpuAction(doUpload)
  else:
    let c = acquireGPUCommandBuffer(device)
    doUpload(c)
    discard submitGPUCommandBuffer(c)

proc downloadBufferRegion(buf: pointer, size, offset: int): seq[uint8] =
  if buf == nil or not ready or size <= 0: return @[]
  var tbInfo = GPUTransferBufferCreateInfo(
    usage: GPU_TRANSFERBUFFERUSAGE_DOWNLOAD, size: size.uint32)
  let tb = createGPUTransferBuffer(device, addr tbInfo)
  if tb == nil: return @[]
  let c = acquireGPUCommandBuffer(device)
  let copy = beginGPUCopyPass(c)
  var src = GPUBufferRegion(buffer: cast[ptr GPUBuffer](buf),
    offset: offset.uint32, size: size.uint32)
  var dst = GPUTransferBufferLocation(
    transferBuffer: cast[ptr GPUTransferBuffer](tb))
  downloadFromGPUBuffer(copy, addr src, addr dst)
  endGPUCopyPass(copy)
  let fence = submitGPUCommandBufferAndAcquireFence(c)
  var fences = [fence]
  discard waitForGPUFences(device, true, fences)
  releaseGPUFence(device, fence)
  let mapped = mapGPUTransferBuffer(device, tb, false)
  result = newSeq[uint8](size)
  if mapped != nil: copyMem(addr result[0], mapped, size)
  unmapGPUTransferBuffer(device, tb)
  releaseGPUTransferBuffer(device, tb)

proc loadBuffer(data: pointer, size: int, dynamic, isElement: bool):
    uint32 =
  ensureInit()
  if not ready or size <= 0: return 0
  let usage = (if isElement: GPU_BUFFERUSAGE_INDEX.uint32
               else: GPU_BUFFERUSAGE_VERTEX.uint32) or
    GPU_BUFFERUSAGE_COMPUTE_STORAGE_READ.uint32 or
    GPU_BUFFERUSAGE_COMPUTE_STORAGE_WRITE.uint32 or
    GPU_BUFFERUSAGE_GRAPHICS_STORAGE_READ.uint32
  let entry = BufEntry(id: newRlId(), size: size,
    isElement: isElement, dynamic: dynamic,
    data: newSeq[uint8](size))
  entry.gpu = createGpuBuffer(size, usage)
  if entry.gpu == nil:
    logMsg("rlgl: SDL_CreateGPUBuffer failed: " & $getError())
    return 0
  if data != nil:
    copyMem(addr entry.data[0], data, size)
    uploadBufferRegion(entry.gpu, entry.data, 0)
  buffers[entry.id] = entry
  # rlLoadVertexBuffer binds the buffer in rlgl (glBindBuffer), so
  # a following rlSetVertexAttribute captures it — the lightmap
  # example relies on this for its texcoords2 buffer.
  if isElement:
    S.currentElementVbo = entry.id
  else:
    S.currentVbo = entry.id
  entry.id

proc rlLoadVertexBuffer*(buffer: pointer, size: int,
                         dynamic: bool): uint32 =
  ## Load a vertex buffer object.
  loadBuffer(buffer, size, dynamic, isElement = false)
proc rlLoadVertexBuffer*(buffer: openArray[uint8],
                         dynamic: bool): uint32 =
  rlLoadVertexBuffer(if buffer.len > 0: unsafeAddr buffer[0]
                     else: nil, buffer.len, dynamic)

proc rlLoadVertexBufferElement*(buffer: pointer, size: int,
                                dynamic: bool): uint32 =
  ## Load vertex buffer elements object (unsigned short indices).
  loadBuffer(buffer, size, dynamic, isElement = true)
proc rlLoadVertexBufferElement*(buffer: openArray[uint16],
                                dynamic: bool): uint32 =
  rlLoadVertexBufferElement(
    if buffer.len > 0: unsafeAddr buffer[0] else: nil,
    buffer.len * 2, dynamic)

proc bufferEntry(id: uint32): BufEntry =
  if id in buffers: buffers[id]
  elif id in ssbos: ssbos[id]
  else: nil

proc updateBuffer(id: uint32, data: pointer, dataSize, offset: int) =
  ensureInit()
  let entry = bufferEntry(id)
  if entry == nil or data == nil:
    logMsg("rlgl: update unknown buffer id " & $id)
    return
  let n = min(dataSize, entry.size - offset)
  if n <= 0: return
  if entry.data.len < entry.size:
    entry.data.setLen(entry.size)
  copyMem(addr entry.data[offset], data, n)
  var bytes = newSeq[uint8](n)
  copyMem(addr bytes[0], data, n)
  uploadBufferRegion(entry.gpu, bytes, offset)

proc rlUpdateVertexBuffer*(bufferId: uint32, data: pointer,
                           dataSize, offset: int) =
  ## Update vertex buffer object data on GPU buffer.
  updateBuffer(bufferId, data, dataSize, offset)
proc rlUpdateVertexBufferElements*(id: uint32, data: pointer,
                                   dataSize, offset: int) =
  ## Update vertex buffer elements data on GPU buffer.
  updateBuffer(id, data, dataSize, offset)

proc rlUnloadVertexBuffer*(vboId: uint32) =
  ## Unload vertex buffer object.
  if vboId in buffers:
    let entry = buffers[vboId]
    buffers.del(vboId)
    if entry.gpu != nil and device != nil:
      releaseGPUBuffer(device, cast[GPUBuffer](entry.gpu))
  if S.currentVbo == vboId: S.currentVbo = 0
  if S.currentElementVbo == vboId: S.currentElementVbo = 0

proc rlLoadVertexArray*(): uint32 =
  ## Load vertex array (vao) if supported (always supported here).
  ensureInit()
  let entry = VaoEntry(id: newRlId(),
                       attribs: initTable[int, AttribEntry]())
  vaos[entry.id] = entry
  entry.id

proc rlUnloadVertexArray*(vaoId: uint32) =
  ## Unload vertex array (vao).
  vaos.del(vaoId)
  if S.currentVao == vaoId: S.currentVao = 0

proc currentVaoEntry(): VaoEntry =
  ## The bound VAO, or the implicit default VAO (id 0).
  if S.currentVao != 0 and S.currentVao in vaos:
    return vaos[S.currentVao]
  if 0'u32 notin vaos:
    vaos[0] = VaoEntry(id: 0, attribs: initTable[int, AttribEntry]())
  vaos[0]

proc rlEnableVertexArray*(vaoId: uint32): bool =
  ## Enable vertex array (VAO, if supported). Mesh VAOs from
  ## UploadMesh/GenMesh*/LoadModel are accepted too (registered
  ## in the backend id registry): in raylib mesh.vaoId is a real
  ## GL vertex array, and the lightmap example binds it to add a
  ## texcoords2 attribute buffer.
  ensureInit()
  if vaoId != 0 and vaoId notin vaos:
    if isRegisteredVaoId(vaoId):
      vaos[vaoId] = VaoEntry(id: vaoId,
                             attribs: initTable[int, AttribEntry]())
    else:
      logMsg("rlgl: rlEnableVertexArray unknown id " & $vaoId)
      return false
  S.currentVao = vaoId
  if vaoId != 0:
    S.currentElementVbo = vaos[vaoId].elementBufferId
  true

proc rlDisableVertexArray*() =
  ## Disable vertex array (VAO, if supported).
  S.currentVao = 0

proc rlEnableVertexBuffer*(id: uint32) =
  ## Enable vertex buffer (VBO).
  ensureInit()
  S.currentVbo = id
proc rlDisableVertexBuffer*() =
  ## Disable vertex buffer (VBO).
  S.currentVbo = 0
proc rlEnableVertexBufferElement*(id: uint32) =
  ## Enable vertex buffer element (VBO element).
  ensureInit()
  S.currentElementVbo = id
  currentVaoEntry().elementBufferId = id
proc rlDisableVertexBufferElement*() =
  ## Disable vertex buffer element (VBO element).
  S.currentElementVbo = 0
  currentVaoEntry().elementBufferId = 0

proc rlEnableVertexAttribute*(index: uint32) =
  ## Enable vertex attribute index.
  ensureInit()
  let vao = currentVaoEntry()
  if index.int in vao.attribs:
    vao.attribs[index.int].enabled = true
  else:
    vao.attribs[index.int] = AttribEntry(enabled: true)
  if index.int < S.enabledAttribs.len:
    S.enabledAttribs[index.int] = true

proc rlDisableVertexAttribute*(index: uint32) =
  ## Disable vertex attribute index.
  let vao = currentVaoEntry()
  if index.int in vao.attribs:
    vao.attribs[index.int].enabled = false
  if index.int < S.enabledAttribs.len:
    S.enabledAttribs[index.int] = false

proc rlSetVertexAttribute*(index: uint32, compSize, typ: int,
                           normalized: bool, stride, offset: int) =
  ## Set vertex attribute data configuration. Captures the
  ## currently enabled vertex buffer, as in OpenGL.
  ensureInit()
  let vao = currentVaoEntry()
  var att = vao.attribs.getOrDefault(index.int)
  att.bufferId = S.currentVbo
  att.compSize = compSize
  att.typ = typ
  att.normalized = normalized
  att.stride = stride
  att.offset = offset
  vao.attribs[index.int] = att

proc rlSetVertexAttributeDivisor*(index: uint32, divisor: int) =
  ## Set vertex attribute data divisor (instancing).
  ensureInit()
  let vao = currentVaoEntry()
  var att = vao.attribs.getOrDefault(index.int)
  att.divisor = divisor
  vao.attribs[index.int] = att

proc rlSetVertexAttributeDefault*(locIndex: int, value: pointer,
                                  attribType, count: int) =
  ## Set vertex attribute default value, when attribute not
  ## provided.
  ensureInit()
  if value == nil: return
  var v: array[4, float32] = [0'f32, 0, 0, 1]
  let n = min(count, attribType + 1)
  for i in 0 ..< min(n, 4):
    copyMem(addr v[i],
            cast[pointer](cast[uint](value) + (i * 4).uint), 4)
  S.attribDefaults[locIndex] = v

proc rlEnableStatePointer*(vertexAttribType: int, buffer: pointer) =
  ## Enable attribute state pointer (RL_VERTEX_ARRAY,
  ## RL_TEXTURE_COORD_ARRAY, RL_NORMAL_ARRAY, RL_COLOR_ARRAY;
  ## shader location indices 0..3 are also accepted).
  ensureInit()
  if buffer != nil:
    S.statePointers[vertexAttribType] = buffer

proc rlDisableStatePointer*(vertexAttribType: int) =
  ## Disable attribute state pointer.
  S.statePointers.del(vertexAttribType)

proc statePointerFor(loc: int): pointer =
  let glType = case loc
    of 0: RL_VERTEX_ARRAY
    of 1: RL_TEXTURE_COORD_ARRAY
    of 2: RL_NORMAL_ARRAY
    of 3: RL_COLOR_ARRAY
    else: -1
  if glType in S.statePointers: S.statePointers[glType]
  elif loc in S.statePointers: S.statePointers[loc]
  else: nil

proc attribTypeSize(typ: int): int =
  case typ
  of RL_FLOAT, RL_UNSIGNED_INT: 4
  of RL_UNSIGNED_SHORT: 2
  else: 1 # RL_UNSIGNED_BYTE and friends

proc readAttrib(att: AttribEntry, index: int): array[4, float32] =
  result = [0'f32, 0, 0, 1]
  let entry = bufferEntry(att.bufferId)
  if entry == nil or entry.data.len == 0: return
  let comp = if att.compSize > 0: att.compSize else: 4
  let typeSize = attribTypeSize(att.typ)
  let stride = if att.stride > 0: att.stride else: comp * typeSize
  let base = att.offset + index * stride
  for c in 0 ..< min(comp, 4):
    let off = base + c * typeSize
    if off + typeSize > entry.data.len: break
    case att.typ
    of RL_FLOAT:
      copyMem(addr result[c], unsafeAddr entry.data[off], 4)
    of RL_UNSIGNED_INT:
      var v: uint32
      copyMem(addr v, unsafeAddr entry.data[off], 4)
      result[c] = if att.normalized: v.float32 / 4294967295.0'f32
                  else: v.float32
    of RL_UNSIGNED_SHORT:
      var v: uint16
      copyMem(addr v, unsafeAddr entry.data[off], 2)
      result[c] = if att.normalized: v.float32 / 65535.0'f32
                  else: v.float32
    else: # unsigned byte
      let v = entry.data[off]
      result[c] = if att.normalized: v.float32 / 255.0'f32
                  else: v.float32

proc drawVertexStream(indices: seq[int], instances: int) =
  ## Shared rlDrawVertexArray* implementation: interprets the
  ## bound attributes on the CPU and emits triangles.
  ensureInit()
  flushActiveBatch()
  let vao = currentVaoEntry()
  proc attribFor(loc, vertexIndex, instance: int): array[4, float32] =
    if loc in vao.attribs and vao.attribs[loc].enabled and
       vao.attribs[loc].bufferId != 0:
      let att = vao.attribs[loc]
      let idx = if att.divisor > 0: instance div att.divisor
                else: vertexIndex
      return readAttrib(att, idx)
    let sp = statePointerFor(loc)
    if sp != nil:
      var v: array[4, float32] = [0'f32, 0, 0, 1]
      case loc
      of 0, 2: # float3
        copyMem(addr v[0],
                cast[pointer](cast[uint](sp) +
                              (vertexIndex * 12).uint), 12)
      of 1: # float2
        copyMem(addr v[0],
                cast[pointer](cast[uint](sp) +
                              (vertexIndex * 8).uint), 8)
      of 3: # ubyte4
        let p = cast[ptr UncheckedArray[uint8]](sp)
        for c in 0 ..< 4:
          v[c] = p[vertexIndex * 4 + c].float32 / 255
      else: discard
      return v
    if loc in S.attribDefaults:
      return S.attribDefaults[loc]
    [0'f32, 0, 0, 1]
  let texId = S.texSlots[0]
  for instance in 0 ..< max(instances, 1):
    var vs: seq[EmitVert]
    for vi in indices:
      let pos = attribFor(0, vi, instance)
      let uv = attribFor(1, vi, instance)
      let nor = attribFor(2, vi, instance)
      var col = attribFor(3, vi, instance)
      # Color attribute: normalized ubyte/float in [0,1]; a
      # non-normalized ubyte attribute reads as 0..255 in GL only
      # for integer attributes, which the default shader does not
      # use — raylib always uploads normalized colors.
      if col[0] > 1 or col[1] > 1 or col[2] > 1 or col[3] > 1:
        for c in 0 ..< 4: col[c] /= 255
      vs.add EmitVert(pos: [pos[0], pos[1], pos[2]],
                      uv: [uv[0], uv[1]], col: col,
                      nor: [nor[0], nor[1], nor[2]])
    emitVertices(texId, RL_TRIANGLES, vs)

proc rlDrawVertexArray*(offset, count: int) =
  ## Draw vertex array (currently active vao).
  var indices: seq[int]
  for i in 0 ..< count: indices.add offset + i
  drawVertexStream(indices, 1)

proc rlDrawVertexArrayInstanced*(offset, count, instances: int) =
  ## Draw vertex array (currently active vao) with instancing.
  var indices: seq[int]
  for i in 0 ..< count: indices.add offset + i
  drawVertexStream(indices, instances)

proc elementIndices(offset, count: int, buffer: pointer): seq[int] =
  ## Unsigned-short indices from a CPU pointer or the bound
  ## element buffer; offset is in elements.
  if buffer != nil:
    let p = cast[ptr UncheckedArray[uint16]](buffer)
    for i in 0 ..< count:
      result.add p[offset + i].int
  else:
    let entry = bufferEntry(S.currentElementVbo)
    if entry == nil:
      logMsg("rlgl: rlDrawVertexArrayElements with no element buffer")
      return
    for i in 0 ..< count:
      let off = (offset + i) * 2
      if off + 2 > entry.data.len: break
      var v: uint16
      copyMem(addr v, unsafeAddr entry.data[off], 2)
      result.add v.int

proc rlDrawVertexArrayElements*(offset, count: int, buffer: pointer) =
  ## Draw vertex array elements (unsigned short indices; buffer
  ## nil uses the bound element buffer).
  drawVertexStream(elementIndices(offset, count, buffer), 1)

proc rlDrawVertexArrayElementsInstanced*(offset, count: int,
                                         buffer: pointer,
                                         instances: int) =
  ## Draw vertex array elements with instancing.
  drawVertexStream(elementIndices(offset, count, buffer), instances)

proc emitClipVertices(texId: uint32, mode: int, vs: seq[EmitVert]) =
  ## Positions already in clip space (rlLoadDrawQuad/Cube).
  let group = case mode
    of RL_LINES: 2
    of RL_QUADS: 4
    else: 3
  var i = 0
  while i + group <= vs.len:
    let prim = vs[i ..< i + group]
    emitPrimitive(texId, mode, prim, identityMatrix())
    i += group

proc rlLoadDrawQuad*() =
  ## Load and draw a quad (fullscreen, clip-space positions with
  ## texcoords; matrices are not applied, as the deferred-shading
  ## use expects). Texcoord v is flipped versus rlgl.h because
  ## rayndl textures use v=0 at the top row (uploaded images and
  ## framebuffers alike), so the texture shows upright.
  ensureInit()
  flushActiveBatch()
  let vs = @[
    EmitVert(pos: [-1'f32, 1, 0], uv: [0'f32, 0],
             col: [1'f32, 1, 1, 1]),
    EmitVert(pos: [-1'f32, -1, 0], uv: [0'f32, 1],
             col: [1'f32, 1, 1, 1]),
    EmitVert(pos: [1'f32, 1, 0], uv: [1'f32, 0],
             col: [1'f32, 1, 1, 1]),
    EmitVert(pos: [1'f32, -1, 0], uv: [1'f32, 1],
             col: [1'f32, 1, 1, 1])]
  # Triangle strip (-1,1),(-1,-1),(1,1),(1,-1) as two triangles.
  emitClipVertices(S.texSlots[0], RL_TRIANGLES,
                   @[vs[0], vs[1], vs[2], vs[2], vs[1], vs[3]])

proc rlLoadDrawCube*() =
  ## Load and draw a cube (unit cube in clip space, normals and
  ## texcoords as in rlgl; matrices are not applied — see
  ## rlLoadDrawQuad).
  ensureInit()
  flushActiveBatch()
  # Positions/normals/texcoords from rlgl.h (36 vertices).
  const cube: array[36, array[8, float32]] = [
    [-1'f32,-1,-1, 0,0,-1, 0,0], [1'f32,1,-1, 0,0,-1, 1,1],
    [1'f32,-1,-1, 0,0,-1, 1,0], [1'f32,1,-1, 0,0,-1, 1,1],
    [-1'f32,-1,-1, 0,0,-1, 0,0], [-1'f32,1,-1, 0,0,-1, 0,1],
    [-1'f32,-1,1, 0,0,1, 0,0], [1'f32,-1,1, 0,0,1, 1,0],
    [1'f32,1,1, 0,0,1, 1,1], [1'f32,1,1, 0,0,1, 1,1],
    [-1'f32,1,1, 0,0,1, 0,1], [-1'f32,-1,1, 0,0,1, 0,0],
    [-1'f32,1,1, -1,0,0, 1,0], [-1'f32,1,-1, -1,0,0, 1,1],
    [-1'f32,-1,-1, -1,0,0, 0,1], [-1'f32,-1,-1, -1,0,0, 0,1],
    [-1'f32,-1,1, -1,0,0, 0,0], [-1'f32,1,1, -1,0,0, 1,0],
    [1'f32,1,1, 1,0,0, 1,0], [1'f32,-1,-1, 1,0,0, 0,1],
    [1'f32,1,-1, 1,0,0, 1,1], [1'f32,-1,-1, 1,0,0, 0,1],
    [1'f32,1,1, 1,0,0, 1,0], [1'f32,-1,1, 1,0,0, 0,0],
    [-1'f32,-1,-1, 0,-1,0, 0,1], [1'f32,-1,-1, 0,-1,0, 1,1],
    [1'f32,-1,1, 0,-1,0, 1,0], [1'f32,-1,1, 0,-1,0, 1,0],
    [-1'f32,-1,1, 0,-1,0, 0,0], [-1'f32,-1,-1, 0,-1,0, 0,1],
    [-1'f32,1,-1, 0,1,0, 0,1], [1'f32,1,1, 0,1,0, 1,0],
    [1'f32,1,-1, 0,1,0, 1,1], [1'f32,1,1, 0,1,0, 1,0],
    [-1'f32,1,-1, 0,1,0, 0,1], [-1'f32,1,1, 0,1,0, 0,0]]
  var vs: seq[EmitVert]
  for v in cube:
    S.curNormal = [v[3], v[4], v[5]]
    # v flipped for rayndl's top-row texcoord convention.
    vs.add EmitVert(pos: [v[0], v[1], v[2]], uv: [v[6], 1 - v[7]],
                    col: [1'f32, 1, 1, 1], nor: [v[3], v[4], v[5]])
  emitClipVertices(S.texSlots[0], RL_TRIANGLES, vs)

# -------------------------------------------------------- graphics shaders
proc registerProgram(shader: Shader): uint32 =
  let entry = ProgEntry(id: newRlId(), isCompute: false,
                        shader: shader, locs: shader.locs,
                        samplerTexIds: initTable[int, uint32]())
  programs[entry.id] = entry
  entry.id

proc rlLoadShaderCode*(vsCode, fsCode: string): uint32 =
  ## Load shader from code strings ("" = default stage). Accepts
  ## everything LoadShaderFromMemory accepts (GLSL raylib-style,
  ## SPIR-V, MSL, DXIL). On failure returns the default shader id,
  ## as rlgl does.
  if not ready:
    logMsg("rlgl: rlLoadShaderCode before InitWindow")
    return 0
  # Avoid recursion through ensureInit's default shader creation:
  # ensureInit sets initialized before calling this.
  let shader = LoadShaderFromMemory(vsCode, fsCode)
  if shader.id == 0:
    if S.defaultShaderId != 0:
      logMsg("rlgl: failed to load custom shader code, using default")
      return S.defaultShaderId
    return 0
  registerProgram(shader)

proc rlCompileShader*(shaderCode: string, typ: int): uint32 =
  ## Compile custom shader and return shader id (type:
  ## RL_VERTEX_SHADER, RL_FRAGMENT_SHADER, RL_COMPUTE_SHADER).
  ## Compilation happens when the program is loaded
  ## (rlLoadShaderProgram / rlLoadComputeShaderProgram), which is
  ## where SDL_GPU needs the linked stages together.
  ensureInit()
  if shaderCode.len == 0: return 0
  if typ notin [RL_VERTEX_SHADER, RL_FRAGMENT_SHADER,
                RL_COMPUTE_SHADER]:
    logMsg("rlgl: rlCompileShader unknown type " & $typ)
    return 0
  let entry = StageEntry(id: newRlId(), typ: typ, code: shaderCode)
  shaderStages[entry.id] = entry
  entry.id

proc rlLoadShaderProgram*(vShaderId, fShaderId: uint32): uint32 =
  ## Load custom shader program from compiled stages (0 = default
  ## stage).
  ensureInit()
  var vsCode, fsCode = ""
  if vShaderId != 0:
    if vShaderId notin shaderStages:
      logMsg("rlgl: rlLoadShaderProgram unknown vertex stage")
      return 0
    vsCode = shaderStages[vShaderId].code
  if fShaderId != 0:
    if fShaderId notin shaderStages:
      logMsg("rlgl: rlLoadShaderProgram unknown fragment stage")
      return 0
    fsCode = shaderStages[fShaderId].code
  rlLoadShaderCode(vsCode, fsCode)

proc rlUnloadShaderProgram*(id: uint32) =
  ## Unload shader program.
  if id in programs:
    let entry = programs[id]
    programs.del(id)
    if S.currentShaderId == id:
      if S.shaderPushedByRl:
        EndShaderMode()
        S.shaderPushedByRl = false
      S.currentShaderId = S.defaultShaderId
    if S.computeProgramId == id:
      S.computeProgramId = 0
    if entry.isCompute:
      if entry.pipeline != nil and device != nil:
        releaseGPUComputePipeline(device,
          cast[GPUComputePipeline](entry.pipeline))
    elif entry.shader.id != 0:
      UnloadShader(entry.shader)
  elif id in shaderStages:
    shaderStages.del(id)

proc shaderForId(id: uint32): Shader =
  ## rlgl program id -> Shader; a raylib Shader.id passes through.
  if id in programs and not programs[id].isCompute:
    return programs[id].shader
  var locs = newSeq[int](RL_MAX_SHADER_LOCATIONS)
  for i in 0 ..< locs.len: locs[i] = -1
  let candidate = Shader(id: id, locs: locs)
  if IsShaderValid(candidate):
    return candidate
  Shader()

proc rlGetLocationUniform*(shaderId: uint32,
                           uniformName: string): int =
  ## Get shader location uniform (-1 if absent). For compute
  ## programs, locations index the uniform block members.
  ensureInit()
  if shaderId in programs and programs[shaderId].isCompute:
    for i, u in programs[shaderId].uniforms:
      if u.name == uniformName: return i
    return -1
  let shader = shaderForId(shaderId)
  if shader.id == 0: return -1
  GetShaderLocation(shader, uniformName)

proc rlGetLocationAttrib*(shaderId: uint32,
                          attribName: string): int =
  ## Get shader location attribute.
  ensureInit()
  let shader = shaderForId(shaderId)
  if shader.id == 0: return -1
  GetShaderLocationAttrib(shader, attribName)

proc rlEnableShader*(id: uint32) =
  ## Enable shader program (rlgl program id, raylib Shader.id, or
  ## a compute program id for rlComputeShaderDispatch).
  ensureInit()
  flushActiveBatch()
  if id in programs and programs[id].isCompute:
    S.computeProgramId = id
    S.currentShaderId = id
    return
  let shader = shaderForId(id)
  if shader.id == 0 and id != 0:
    logMsg("rlgl: rlEnableShader unknown id " & $id)
    return
  if S.shaderPushedByRl:
    EndShaderMode()
    S.shaderPushedByRl = false
  if id != 0 and id != S.defaultShaderId:
    BeginShaderMode(shader)
    S.shaderPushedByRl = true
  S.currentShaderId = id
  S.currentShader = shader
  if id in programs:
    S.currentLocs = programs[id].locs
  elif shader.locs.len > 0:
    S.currentLocs = shader.locs

proc rlDisableShader*() =
  ## Disable shader program (back to the default shader).
  ensureInit()
  flushActiveBatch()
  if S.shaderPushedByRl:
    EndShaderMode()
    S.shaderPushedByRl = false
  S.computeProgramId = 0
  S.currentShaderId = S.defaultShaderId
  if S.defaultShaderId in programs:
    S.currentShader = programs[S.defaultShaderId].shader
    S.currentLocs = programs[S.defaultShaderId].locs

proc rlSetShader*(id: uint32, locs: ptr int) =
  ## Set shader currently active (id and locations). locs points
  ## to RL_MAX_SHADER_LOCATIONS ints (or nil for the program's).
  ensureInit()
  if S.currentShaderId == id and locs == nil:
    return
  flushActiveBatch()
  rlEnableShader(id)
  if locs != nil:
    S.currentLocs = newSeq[int](RL_MAX_SHADER_LOCATIONS)
    copyMem(addr S.currentLocs[0], locs,
            RL_MAX_SHADER_LOCATIONS * sizeof(int))
    if S.currentShader.id != 0:
      S.currentShader.locs = S.currentLocs

proc rlSetShader*(id: uint32, locs: openArray[int]) =
  if locs.len > 0:
    rlSetShader(id, unsafeAddr locs[0])
  else:
    rlSetShader(id, nil)

proc uniformTypeBytes(uniformType: int): int =
  case uniformType
  of RL_SHADER_UNIFORM_FLOAT.ord, RL_SHADER_UNIFORM_INT.ord,
     RL_SHADER_UNIFORM_UINT.ord, RL_SHADER_UNIFORM_SAMPLER2D.ord: 4
  of RL_SHADER_UNIFORM_VEC2.ord, RL_SHADER_UNIFORM_IVEC2.ord,
     RL_SHADER_UNIFORM_UIVEC2.ord: 8
  of RL_SHADER_UNIFORM_VEC3.ord, RL_SHADER_UNIFORM_IVEC3.ord,
     RL_SHADER_UNIFORM_UIVEC3.ord: 12
  of RL_SHADER_UNIFORM_VEC4.ord, RL_SHADER_UNIFORM_IVEC4.ord,
     RL_SHADER_UNIFORM_UIVEC4.ord: 16
  else: 0

proc rlSetUniform*(locIndex: int, value: pointer, uniformType,
                   count: int) =
  ## Set shader value uniform on the active program (graphics or
  ## compute).
  ensureInit()
  if value == nil or count <= 0: return
  if S.computeProgramId != 0 and S.computeProgramId in programs:
    let prog = programs[S.computeProgramId]
    if locIndex >= 0 and locIndex < prog.uniforms.len:
      let u = prog.uniforms[locIndex]
      let size = uniformTypeBytes(uniformType)
      if size > 0 and prog.uniformData.len > 0:
        for i in 0 ..< count:
          let dstOff = u.offset + i * max(u.size, 16)
          let n = min(size, prog.uniformData.len - dstOff)
          if n > 0:
            copyMem(addr prog.uniformData[dstOff],
                    cast[pointer](cast[uint](value) +
                                  (i * size).uint), n)
      return
  if S.currentShader.id == 0: return
  # Map rlgl uniform types to customshaders' (uint variants share
  # the int byte layout).
  let mapped = case uniformType
    of RL_SHADER_UNIFORM_UINT.ord: SHADER_UNIFORM_INT.ord
    of RL_SHADER_UNIFORM_UIVEC2.ord: SHADER_UNIFORM_IVEC2.ord
    of RL_SHADER_UNIFORM_UIVEC3.ord: SHADER_UNIFORM_IVEC3.ord
    of RL_SHADER_UNIFORM_UIVEC4.ord: SHADER_UNIFORM_IVEC4.ord
    of RL_SHADER_UNIFORM_SAMPLER2D.ord:
      # Value is a texture unit; bind that unit's texture.
      var unit: int32
      copyMem(addr unit, value, 4)
      if unit >= 0 and unit.int < S.texSlots.len:
        let tex = texEntry(S.texSlots[unit.int])
        if tex != nil:
          SetShaderValueTexture(S.currentShader, locIndex,
            Texture2D(id: tex.id, width: tex.w, height: tex.h,
                      internalTex: tex.tex,
                      internalSampler: samplerForTex(tex)))
      return
    else: uniformType
  if count == 1:
    SetShaderValue(S.currentShader, locIndex, value, mapped)
  else:
    SetShaderValueV(S.currentShader, locIndex, value, mapped, count)

proc rlSetUniformMatrix*(locIndex: int, mat: Matrix) =
  ## Set shader value matrix.
  ensureInit()
  if S.computeProgramId != 0 and S.computeProgramId in programs:
    let prog = programs[S.computeProgramId]
    if locIndex >= 0 and locIndex < prog.uniforms.len:
      let u = prog.uniforms[locIndex]
      var m = mat
      let n = min(64, prog.uniformData.len - u.offset)
      if n > 0:
        copyMem(addr prog.uniformData[u.offset], addr m, n)
    return
  if S.currentShader.id != 0:
    SetShaderValueMatrix(S.currentShader, locIndex, mat)

proc rlSetUniformMatrices*(locIndex: int, matrices: ptr Matrix,
                           count: int) =
  ## Set shader value matrices (mat4 array uniform).
  ensureInit()
  if matrices == nil or count <= 0: return
  if count == 1:
    rlSetUniformMatrix(locIndex, matrices[])
    return
  if S.computeProgramId != 0 and S.computeProgramId in programs:
    let prog = programs[S.computeProgramId]
    if locIndex >= 0 and locIndex < prog.uniforms.len:
      let u = prog.uniforms[locIndex]
      for i in 0 ..< count:
        let dstOff = u.offset + i * 64
        let n = min(64, prog.uniformData.len - dstOff)
        if n > 0:
          copyMem(addr prog.uniformData[dstOff],
                  cast[pointer](cast[uint](matrices) +
                                (i * 64).uint), n)
    return
  # Array of mat4: write each matrix at the std140 array stride
  # through the vec4-array path when the uniform is an array;
  # SetShaderValueV uses the reflected array stride.
  if S.currentShader.id != 0:
    SetShaderValueV(S.currentShader, locIndex,
                    cast[pointer](matrices),
                    SHADER_UNIFORM_VEC4.ord, count * 4)

proc rlSetUniformMatrices*(locIndex: int, matrices: openArray[Matrix]) =
  if matrices.len > 0:
    rlSetUniformMatrices(locIndex, unsafeAddr matrices[0],
                         matrices.len)

proc applySamplerUnits(slot: int) =
  ## Bind sampler uniforms registered for a texture unit to the
  ## texture currently enabled in that unit (rlSetUniformSampler
  ## with a unit value; see its doc).
  if S.samplerUnits.len == 0: return
  let tex = texEntry(S.texSlots[slot])
  if tex == nil: return
  for binding in S.samplerUnits:
    if binding.unit == slot:
      SetShaderValueTexture(binding.shader, binding.loc,
        Texture2D(id: tex.id, width: tex.w, height: tex.h,
                  internalTex: tex.tex,
                  internalSampler: samplerForTex(tex)))

proc rlSetUniformSampler*(locIndex: int, textureId: uint32) =
  ## Set shader value sampler.
  ##
  ## raylib's signature says textureId, and a real texture id
  ## (rlgl id, or a registered raylib Texture.id) binds that
  ## texture to the sampler. But raylib's own examples pass a
  ## texture *unit* instead — deferred_render passes 0/1/2 for
  ## gPosition/gNormal/gAlbedoSpec, vertex_displacement passes 1
  ## after rlActiveTextureSlot(1) + rlEnableTexture(perlin.id) —
  ## relying on the unit being bound at draw time. Values below
  ## 16 (the number of texture units) are therefore treated as
  ## units: the sampler follows whatever texture is enabled in
  ## that unit, now and on every later rebind. This also matches
  ## the observable raylib behavior for those examples, where
  ## the sampler uniform ends up pointing at the unit the example
  ## binds its texture to each frame.
  ensureInit()
  if textureId < 16:
    let unit = textureId.int
    if S.currentShader.id != 0:
      S.samplerUnits.keepItIf(not (it.shader.id == S.currentShader.id and
                                   it.loc == locIndex))
      S.samplerUnits.add (shader: S.currentShader, loc: locIndex,
                          unit: unit)
      applySamplerUnits(unit)
    return
  # Real texture id: register it in a free texture unit (as rlgl
  # does) and bind it to the sampler.
  var unit = -1
  for i in 0 ..< RL_DEFAULT_BATCH_MAX_TEXTURE_UNITS:
    if S.texSlots[i + 1] == textureId:
      unit = i + 1
      break
  if unit < 0:
    for i in 0 ..< RL_DEFAULT_BATCH_MAX_TEXTURE_UNITS:
      if S.texSlots[i + 1] == 0:
        unit = i + 1
        S.texSlots[unit] = textureId
        break
  if unit < 0:
    logMsg("rlgl: no free texture unit for rlSetUniformSampler")
    return
  let tex = texEntry(textureId)
  if tex == nil:
    logMsg("rlgl: rlSetUniformSampler unknown texture id " &
           $textureId)
    return
  if S.computeProgramId != 0 and S.computeProgramId in programs:
    programs[S.computeProgramId].samplerTexIds[locIndex] = textureId
    return
  if S.currentShader.id != 0:
    SetShaderValueTexture(S.currentShader, locIndex,
      Texture2D(id: tex.id, width: tex.w, height: tex.h,
                internalTex: tex.tex,
                internalSampler: samplerForTex(tex)))

# ------------------------------------------------------------- compute
# Categories: 0 sampled texture, 1 readonly storage texture,
# 2 readonly storage buffer, 3 readwrite storage texture,
# 4 readwrite storage buffer. SDL_GPU descriptor sets: set 0 =
# sampled, then readonly textures, then readonly buffers; set 1 =
# readwrite textures, then readwrite buffers; set 2 = uniforms.
const
  CatSampled = 0
  CatRoTex = 1
  CatRoBuf = 2
  CatRwTex = 3
  CatRwBuf = 4
  FmtSpirv = 1'u32 shl 1
  FmtDxil = 1'u32 shl 3
  FmtMsl = 1'u32 shl 4
  FmtWgsl = 1'u32 shl 6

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

proc compileGlslCompute(glsl450: string): string =
  let compiler = findGlslc()
  if compiler.len == 0:
    logMsg("rlgl: GLSL compute shader needs glslc/glslangValidator " &
           "(set RAYNDL_GLSLC) or precompiled SPIR-V")
    return ""
  let tmp = getTempDir() / ("rayndl_compute_" & $getCurrentProcessId())
  let srcPath = tmp & ".comp"
  let outPath = tmp & ".spv"
  writeFile(srcPath, glsl450)
  let cmd = if compiler.endsWith("glslangValidator"):
              quoteShell(compiler) & " -V -S comp " &
              quoteShell(srcPath) & " -o " & quoteShell(outPath)
            else:
              quoteShell(compiler) & " -fshader-stage=comp " &
              quoteShell(srcPath) & " -o " & quoteShell(outPath)
  let (output, exitCode) = runCompiler(cmd)
  if exitCode != 0 or not fileExists(outPath):
    logMsg("rlgl: GLSL compute compilation failed:\n" & output &
           "\n--- generated GLSL 450 ---\n" & glsl450)
    return ""
  result = readFile(outPath)
  removeFile(srcPath)
  removeFile(outPath)

type GlslResource = object
  category: int
  glBinding: int
  name: string
  layoutStart, layoutEnd: int ## span of "(...)" contents to replace
  layoutInner: string

proc parseBinding(inner: string): int =
  result = -1
  let i = inner.find("binding")
  if i < 0: return
  var j = inner.find('=', i)
  if j < 0: return
  inc j
  while j < inner.len and inner[j] in Whitespace: inc j
  var num = ""
  while j < inner.len and inner[j].isDigit:
    num.add inner[j]; inc j
  if num.len > 0:
    try: result = parseInt(num)
    except ValueError: discard

proc identAt(src: string, start: int): tuple[name: string, next: int] =
  var i = start
  while i < src.len and src[i] in Whitespace: inc i
  let s = i
  while i < src.len and (src[i].isAlphaNumeric or src[i] == '_'):
    inc i
  (src[s ..< i], i)

proc transformGlslCompute(code: string, prog: ProgEntry,
                          threadcount: var array[3, int]): string =
  ## raylib GLSL compute -> GLSL 450 with SDL_GPU descriptor sets.
  ## Fills prog.bindings/uniforms. Returns "" on unsupported input.
  threadcount = [1, 1, 1]
  var src = code
  # local_size
  let ls = src.find("local_size_x")
  if ls >= 0:
    for axis, key in ["local_size_x", "local_size_y", "local_size_z"]:
      let i = src.find(key)
      if i >= 0:
        var j = src.find('=', i)
        if j >= 0:
          inc j
          while j < src.len and src[j] in Whitespace: inc j
          var num = ""
          while j < src.len and src[j].isDigit:
            num.add src[j]; inc j
          if num.len > 0:
            try: threadcount[axis] = max(parseInt(num), 1)
            except ValueError: discard
  # Collect layout(...) resource declarations.
  var resources: seq[GlslResource]
  var searchFrom = 0
  while true:
    let li = src.find("layout", searchFrom)
    if li < 0: break
    var i = li + 6
    while i < src.len and src[i] in Whitespace: inc i
    if i >= src.len or src[i] != '(':
      searchFrom = li + 6
      continue
    let innerStart = i + 1
    var depth = 1
    inc i
    while i < src.len and depth > 0:
      if src[i] == '(': inc depth
      elif src[i] == ')': dec depth
      inc i
    let innerEnd = i - 1
    let inner = src[innerStart ..< innerEnd]
    if inner.contains("local_size"):
      searchFrom = i
      continue
    # Qualifiers and declaration kind after the layout.
    var rest = src[i ..< min(src.len, i + 200)]
    var readonly = false
    var kind = ""
    var name = ""
    var pos = 0
    while true:
      let (word, next) = identAt(rest, pos)
      if word.len == 0: break
      pos = next
      case word
      of "readonly": readonly = true
      of "writeonly", "restrict", "coherent", "volatile": discard
      of "buffer":
        kind = "buffer"
        let (n, _) = identAt(rest, pos)
        name = n
        break
      of "uniform":
        let (typ, afterTyp) = identAt(rest, pos)
        if typ.startsWith("image") or typ.startsWith("iimage") or
           typ.startsWith("uimage"):
          kind = "image"
          let (n, _) = identAt(rest, afterTyp)
          name = n
        elif typ.startsWith("sampler"):
          kind = "sampler"
          let (n, _) = identAt(rest, afterTyp)
          name = n
        break
      else:
        break
    if kind.len > 0:
      let category = case kind
        of "buffer": (if readonly: CatRoBuf else: CatRwBuf)
        of "image": (if readonly: CatRoTex else: CatRwTex)
        else: CatSampled
      resources.add GlslResource(category: category,
        glBinding: parseBinding(inner), name: name,
        layoutStart: innerStart, layoutEnd: innerEnd,
        layoutInner: inner)
    searchFrom = i
  # Assign slots within categories, ordered by GLSL binding.
  var counts: array[5, int]
  for r in resources: inc counts[r.category]
  var slotOf: seq[int]
  for idx, r in resources:
    var rank = 0
    for j, other in resources:
      if other.category == r.category and
         (other.glBinding < r.glBinding or
          (other.glBinding == r.glBinding and j < idx)):
        inc rank
    slotOf.add rank
    prog.bindings.add ComputeBinding(glBinding: r.glBinding,
      category: r.category, slot: rank)
    if r.category == CatSampled and r.name.len > 0:
      prog.uniforms.add ComputeUniform(name: r.name, offset: -1,
                                       size: 0)
  prog.numSamplers = counts[CatSampled]
  prog.numRoTex = counts[CatRoTex]
  prog.numRoBuf = counts[CatRoBuf]
  prog.numRwTex = counts[CatRwTex]
  prog.numRwBuf = counts[CatRwBuf]
  # Rewrite layout contents (descending order keeps offsets valid).
  for idx in countdown(resources.len - 1, 0):
    let r = resources[idx]
    let setNum = if r.category in [CatRwTex, CatRwBuf]: 1 else: 0
    var base = 0
    if setNum == 0:
      for c in CatSampled ..< r.category: base += counts[c]
    elif r.category == CatRwBuf:
      base = counts[CatRwTex]
    let binding = base + slotOf[idx]
    var parts: seq[string]
    for part in r.layoutInner.split(','):
      let p = part.strip()
      if p.len == 0 or p.startsWith("binding") or
         p.startsWith("set"):
        continue
      parts.add p
    parts.add "set = " & $setNum
    parts.add "binding = " & $binding
    src = src[0 ..< r.layoutStart] & parts.join(", ") &
          src[r.layoutEnd .. ^1]
  # Loose uniforms -> one std140 block in set 2.
  const uniformTypes = ["float", "vec2", "vec3", "vec4", "int",
    "ivec2", "ivec3", "ivec4", "uint", "uvec2", "uvec3", "uvec4",
    "bool", "bvec2", "bvec3", "bvec4", "mat2", "mat3", "mat4"]
  var uniformDecls: seq[string]
  var lines = src.splitLines()
  var braceDepth = 0
  for li in 0 ..< lines.len:
    let line = lines[li]
    let trimmed = line.strip()
    if braceDepth == 0 and trimmed.startsWith("uniform ") and
       trimmed.endsWith(";"):
      let body = trimmed[8 ..< trimmed.len - 1].strip()
      let (typ, afterTyp) = identAt(body, 0)
      if typ in uniformTypes:
        var rest = body[afterTyp .. ^1].strip()
        var arrayLen = 1
        var isArray = false
        let bracket = rest.find('[')
        if bracket >= 0:
          isArray = true
          let close = rest.find(']', bracket)
          let numStr = rest[bracket + 1 ..< close].strip()
          try: arrayLen = max(parseInt(numStr), 1)
          except ValueError: arrayLen = 1
          rest = rest[0 ..< bracket].strip()
        let name = rest.split('=')[0].strip()
        if name.len > 0 and name.allCharsInSet(
            Letters + Digits + {'_'}):
          # std140 layout
          let comps = case typ
            of "float", "int", "uint", "bool": 1
            of "vec2", "ivec2", "uvec2", "bvec2": 2
            of "vec3", "ivec3", "uvec3", "bvec3": 3
            of "vec4", "ivec4", "uvec4", "bvec4": 4
            of "mat2": 8
            of "mat3": 12
            else: 16
          let elemSize = comps * 4
          let align = if isArray or comps >= 3: 16
                      elif comps == 2: 8
                      else: 4
          var offset = prog.uniformData.len
          # uniformData length tracks the running block size here.
          offset = (offset + align - 1) div align * align
          let stride = if isArray: max((elemSize + 15) div 16 * 16, 16)
                       else: elemSize
          prog.uniforms.add ComputeUniform(name: name,
            offset: offset, size: elemSize)
          prog.uniformData.setLen(offset + stride * arrayLen -
                                  (if isArray: stride - elemSize
                                   else: 0))
          uniformDecls.add "    " & typ & " " & name &
            (if isArray: "[" & $arrayLen & "]" else: "") & ";"
          lines[li] = ""
          continue
    for ch in line:
      if ch == '{': inc braceDepth
      elif ch == '}': dec braceDepth
  src = lines.join("\n")
  if prog.uniformData.len > 0:
    prog.uniformData.setLen((prog.uniformData.len + 15) div 16 * 16)
  # Replace #version and insert the uniform block.
  var outLines: seq[string]
  var inserted = false
  for line in src.splitLines():
    if line.strip().startsWith("#version"):
      outLines.add "#version 450"
      continue
    outLines.add line
    if not inserted and uniformDecls.len > 0 and
       line.contains("local_size") and line.strip().endsWith(";"):
      outLines.add "layout(std140, set = 2, binding = 0) " &
                   "uniform RayndlUniforms {"
      outLines.add uniformDecls
      outLines.add "};"
      inserted = true
  if uniformDecls.len > 0 and not inserted:
    # No local_size line found: insert after the version line.
    var idx = 0
    for i, line in outLines:
      if line.startsWith("#version"): idx = i + 1; break
    var blockLines = @["layout(std140, set = 2, binding = 0) " &
                  "uniform RayndlUniforms {"] & uniformDecls & @["};"]
    outLines = outLines[0 ..< idx] & blockLines & outLines[idx .. ^1]
  if outLines.len == 0 or not outLines[0].startsWith("#version"):
    outLines.insert("#version 450", 0)
  outLines.join("\n")

proc reflectSpirvCompute(code: string, prog: ProgEntry,
                         threadcount: var array[3, int],
                         entrypoint: var string) =
  threadcount = [1, 1, 1]
  entrypoint = "main"
  if code.len < 20: return
  var words = newSeq[uint32](code.len div 4)
  copyMem(addr words[0], unsafeAddr code[0], words.len * 4)
  if words[0] != 0x07230203'u32: return
  var names = initTable[uint32, string]()
  var memberNames = initTable[(uint32, uint32), string]()
  var bindings = initTable[uint32, int]()
  var sets = initTable[uint32, int]()
  var memberOffsets = initTable[(uint32, uint32), int]()
  var nonWritable = initTable[uint32, bool]()
  var typeKinds = initTable[uint32, string]()
  var typeSizes = initTable[uint32, int]()
  var imageSampled = initTable[uint32, int]()
  var structMembers = initTable[uint32, seq[uint32]]()
  var pointerBase = initTable[uint32, uint32]()
  var variables: seq[tuple[typeId, id, storage: uint32]]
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
    of 15: # OpEntryPoint
      if ops.len >= 3:
        entrypoint = wordString(i + 3)
    of 16: # OpExecutionMode
      if ops.len >= 5 and ops[1] == 17: # LocalSize
        threadcount = [max(ops[2].int, 1), max(ops[3].int, 1),
                       max(ops[4].int, 1)]
    of 5:
      if ops.len >= 2: names[ops[0]] = wordString(i + 2)
    of 6:
      if ops.len >= 3: memberNames[(ops[0], ops[1])] =
        wordString(i + 3)
    of 71: # OpDecorate
      if ops.len >= 3:
        if ops[1] == 33: bindings[ops[0]] = ops[2].int
        elif ops[1] == 34: sets[ops[0]] = ops[2].int
        elif ops[1] == 24: nonWritable[ops[0]] = true
    of 72: # OpMemberDecorate
      if ops.len >= 4:
        if ops[2] == 35:
          memberOffsets[(ops[0], ops[1])] = ops[3].int
        elif ops[2] == 24:
          nonWritable[ops[0]] = true
    of 20, 21, 22:
      typeSizes[ops[0]] = 4
    of 23:
      if ops.len >= 3:
        typeSizes[ops[0]] = typeSizes.getOrDefault(ops[1], 4) *
                            ops[2].int
    of 24:
      if ops.len >= 3: typeSizes[ops[0]] = 16 * ops[2].int
    of 25: # OpTypeImage
      typeKinds[ops[0]] = "image"
      if ops.len >= 8: imageSampled[ops[0]] = ops[7].int
    of 26: typeKinds[ops[0]] = "sampler"
    of 27: typeKinds[ops[0]] = "sampledImage"
    of 30:
      if ops.len >= 1:
        structMembers[ops[0]] = ops[1 .. ^1]
        typeKinds[ops[0]] = "struct"
    of 32:
      if ops.len >= 3: pointerBase[ops[0]] = ops[2]
    of 59:
      if ops.len >= 3: variables.add (ops[0], ops[1], ops[2])
    else: discard
    i += wordCount
  type VarInfo = object
    category, binding, setNum: int
    name: string
  var vars: seq[VarInfo]
  var counts: array[5, int]
  for (typeId, id, storage) in variables:
    let base = pointerBase.getOrDefault(typeId, typeId)
    let kind = typeKinds.getOrDefault(base, "")
    let binding = bindings.getOrDefault(id, -1)
    let setNum = sets.getOrDefault(id, -1)
    if storage == 12: # StorageBuffer
      let cat = if nonWritable.getOrDefault(id) or
                   nonWritable.getOrDefault(base): CatRoBuf
                else: CatRwBuf
      vars.add VarInfo(category: cat, binding: binding,
                       setNum: setNum, name: names.getOrDefault(id))
      inc counts[cat]
    elif storage == 0: # UniformConstant
      if kind == "image" and imageSampled.getOrDefault(base) == 2:
        let cat = if nonWritable.getOrDefault(id): CatRoTex
                  else: CatRwTex
        vars.add VarInfo(category: cat, binding: binding,
                         setNum: setNum,
                         name: names.getOrDefault(id))
        inc counts[cat]
      elif kind in ["sampledImage", "sampler", "image"]:
        vars.add VarInfo(category: CatSampled, binding: binding,
                         setNum: setNum,
                         name: names.getOrDefault(id))
        inc counts[CatSampled]
        if names.getOrDefault(id).len > 0:
          prog.uniforms.add ComputeUniform(
            name: names.getOrDefault(id), offset: -1, size: 0)
    elif storage == 2 and kind == "struct": # Uniform block
      var blockSize = 0
      for m, memberType in structMembers.getOrDefault(base):
        let offset = memberOffsets.getOrDefault((base, m.uint32), 0)
        let size = typeSizes.getOrDefault(memberType, 16)
        prog.uniforms.add ComputeUniform(
          name: memberNames.getOrDefault((base, m.uint32),
                                         "uniform" & $m),
          offset: offset, size: size)
        blockSize = max(blockSize, offset + size)
      prog.uniformData.setLen((blockSize + 15) div 16 * 16)
  prog.numSamplers = counts[CatSampled]
  prog.numRoTex = counts[CatRoTex]
  prog.numRoBuf = counts[CatRoBuf]
  prog.numRwTex = counts[CatRwTex]
  prog.numRwBuf = counts[CatRwBuf]
  # Slots: SDL set layout first, rank fallback.
  for idx, v in vars:
    var base = 0
    if v.setNum == 0:
      for c in CatSampled ..< v.category: base += counts[c]
    elif v.setNum == 1 and v.category == CatRwBuf:
      base = counts[CatRwTex]
    var slot = v.binding - base
    if slot < 0 or slot >= counts[v.category]:
      slot = 0
      for j, other in vars:
        if other.category == v.category and
           (other.binding < v.binding or
            (other.binding == v.binding and j < idx)):
          inc slot
    prog.bindings.add ComputeBinding(glBinding: v.binding,
      category: v.category, slot: slot)

proc rlLoadComputeShaderProgram*(shaderId: uint32): uint32 =
  ## Load compute shader program from a compiled compute stage.
  ensureInit()
  if not ready: return 0
  if shaderId notin shaderStages:
    logMsg("rlgl: rlLoadComputeShaderProgram unknown stage id")
    return 0
  let stage = shaderStages[shaderId]
  if stage.typ != RL_COMPUTE_SHADER:
    logMsg("rlgl: rlLoadComputeShaderProgram needs a compute stage")
    return 0
  let prog = ProgEntry(id: newRlId(), isCompute: true,
                       samplerTexIds: initTable[int, uint32]())
  var code = stage.code
  var format: uint32
  var entrypoint = "main"
  var threadcount: array[3, int] = [1, 1, 1]
  let formats = supportedShaderFormats()
  let isSpirv = code.len >= 4 and
    code[0] == '\x03' and code[1] == '\x02' and
    code[2] == '\x23' and code[3] == '\x07'
  let isDxil = code.len >= 4 and code[0 .. 3] == "DXBC"
  if isSpirv:
    format = FmtSpirv
    reflectSpirvCompute(code, prog, threadcount, entrypoint)
  elif isDxil:
    format = FmtDxil
    logMsg("rlgl: DXIL compute has no reflection; resource " &
           "counts are unknown and dispatch may fail")
  elif code.contains("kernel ") or code.contains("[[buffer(") or
       code.contains("metal_stdlib"):
    format = FmtMsl
    entrypoint = if code.contains("main0"): "main0" else: "main"
    # Thread count from a `// threadcount: x y z` comment.
    let tc = code.find("threadcount:")
    if tc >= 0:
      let nums = code[tc + 12 ..< min(code.len, tc + 40)]
        .splitWhitespace()
      for axis in 0 ..< min(nums.len, 3):
        try: threadcount[axis] = max(parseInt(nums[axis]), 1)
        except ValueError: discard
    # Resource counts from attribute occurrences (best effort;
    # MSL compute binding layout is SDL's, see module header).
    prog.numRwBuf = code.count("[[buffer(")
    prog.numRwTex = code.count("[[texture(")
    for slot in 0 ..< prog.numRwBuf:
      prog.bindings.add ComputeBinding(glBinding: slot,
        category: CatRwBuf, slot: slot)
    for slot in 0 ..< prog.numRwTex:
      prog.bindings.add ComputeBinding(glBinding: slot,
        category: CatRwTex, slot: slot)
  elif code.contains("@compute") or code.contains("@workgroup_size"):
    # WGSL compute source (WebGPU). Thread count from
    # @workgroup_size(x, y, z); storage counts from declarations.
    format = FmtWgsl
    let ws = code.find("@workgroup_size")
    if ws >= 0:
      let open = code.find('(', ws)
      let close = code.find(')', ws)
      if open >= 0 and close > open:
        let nums = code[open + 1 ..< close].split(',')
        for axis in 0 ..< min(nums.len, 3):
          try: threadcount[axis] = max(parseInt(nums[axis].strip()), 1)
          except ValueError: discard
    prog.numRwBuf = code.count("var<storage, read_write>")
    prog.numRoBuf = code.count("var<storage, read>")
    prog.numRwTex = code.count("texture_storage_2d")
    for slot in 0 ..< prog.numRwBuf:
      prog.bindings.add ComputeBinding(glBinding: slot,
        category: CatRwBuf, slot: slot)
    for slot in 0 ..< prog.numRoBuf:
      prog.bindings.add ComputeBinding(glBinding: slot,
        category: CatRoBuf, slot: slot)
    for slot in 0 ..< prog.numRwTex:
      prog.bindings.add ComputeBinding(glBinding: slot,
        category: CatRwTex, slot: slot)
  else:
    # GLSL compute source.
    if (formats and FmtSpirv) == 0:
      logMsg("rlgl: GLSL compute needs a SPIR-V device; on Metal " &
             "ship MSL compute code, on WebGPU ship WGSL compute")
      return 0
    let glsl450 = transformGlslCompute(code, prog, threadcount)
    if glsl450.len == 0: return 0
    code = compileGlslCompute(glsl450)
    if code.len == 0: return 0
    format = FmtSpirv
  if (formats and format) == 0:
    logMsg("rlgl: compute shader format not supported by device")
    return 0
  var info: GPUComputePipelineCreateInfo
  info.codeSize = code.len.csize_t
  info.code = cast[ptr UncheckedArray[uint8]](unsafeAddr code[0])
  info.entrypoint = entrypoint.cstring
  info.format = format
  info.numSamplers = prog.numSamplers.uint32
  info.numReadonlyStorageTextures = prog.numRoTex.uint32
  info.numReadonlyStorageBuffers = prog.numRoBuf.uint32
  info.numReadwriteStorageTextures = prog.numRwTex.uint32
  info.numReadwriteStorageBuffers = prog.numRwBuf.uint32
  info.numUniformBuffers = if prog.uniformData.len > 0: 1'u32
                           else: 0'u32
  info.threadcountX = threadcount[0].uint32
  info.threadcountY = threadcount[1].uint32
  info.threadcountZ = threadcount[2].uint32
  let pipeline = createGPUComputePipeline(device, addr info)
  if pipeline == nil:
    logMsg("rlgl: SDL_CreateGPUComputePipeline failed: " &
           $getError())
    return 0
  prog.pipeline = cast[pointer](pipeline)
  programs[prog.id] = prog
  prog.id

var dummySsbo: pointer
var dummyStorageTex: pointer

proc ensureDummies() =
  if dummySsbo == nil:
    dummySsbo = createGpuBuffer(256,
      GPU_BUFFERUSAGE_COMPUTE_STORAGE_READ.uint32 or
      GPU_BUFFERUSAGE_COMPUTE_STORAGE_WRITE.uint32)
  if dummyStorageTex == nil:
    dummyStorageTex = cast[pointer](createGpuTexture(1, 1,
      GPU_TEXTUREFORMAT_R8G8B8A8_UNORM,
      GPU_TEXTUREUSAGE_COMPUTE_STORAGE_READ.uint32 or
      GPU_TEXTUREUSAGE_COMPUTE_STORAGE_WRITE.uint32))

proc rlComputeShaderDispatch*(groupX, groupY, groupZ: int) =
  ## Dispatch compute shader (equivalent to *draw* for graphics
  ## pipeline). Uses the active compute program and the buffers /
  ## image textures bound with rlBindShaderBuffer /
  ## rlBindImageTexture. Queued in drawing order inside a frame.
  ensureInit()
  if S.computeProgramId == 0 or S.computeProgramId notin programs:
    logMsg("rlgl: rlComputeShaderDispatch with no compute program " &
           "enabled (rlEnableShader first)")
    return
  flushActiveBatch()
  ensureDummies()
  let prog = programs[S.computeProgramId]
  # Resolve bindings now (ids -> GPU handles), so later rebinding
  # does not affect this dispatch.
  var sampled = newSeq[pointer](prog.numSamplers)
  var roTex = newSeq[pointer](prog.numRoTex)
  var roBuf = newSeq[pointer](prog.numRoBuf)
  var rwTex = newSeq[pointer](prog.numRwTex)
  var rwBuf = newSeq[pointer](prog.numRwBuf)
  for i in 0 ..< sampled.len:
    let e = texEntry(S.defaultTexId)
    sampled[i] = if e != nil: e.tex else: dummyStorageTex
  for i in 0 ..< roTex.len: roTex[i] = dummyStorageTex
  for i in 0 ..< rwTex.len: rwTex[i] = dummyStorageTex
  for i in 0 ..< roBuf.len: roBuf[i] = dummySsbo
  for i in 0 ..< rwBuf.len: rwBuf[i] = dummySsbo
  proc findBinding(category, index: int): int =
    ## Slot for a user binding index, or -1.
    for b in prog.bindings:
      if b.category == category and b.glBinding == index:
        return b.slot
    # Fallback: index-th resource of the category.
    var rank = 0
    for b in prog.bindings:
      if b.category == category:
        if rank == index: return b.slot
        inc rank
    -1
  for index, ssboId in S.ssboBindings:
    let entry = bufferEntry(ssboId)
    if entry == nil or entry.gpu == nil: continue
    var slot = findBinding(CatRwBuf, index)
    if slot >= 0 and slot < rwBuf.len:
      rwBuf[slot] = entry.gpu
      continue
    slot = findBinding(CatRoBuf, index)
    if slot >= 0 and slot < roBuf.len:
      roBuf[slot] = entry.gpu
  var preCopies: seq[tuple[src, dst: pointer, w, h: int]]
  for index, img in S.imageBindings:
    let entry = texEntry(img.texId)
    if entry == nil or entry.tex == nil: continue
    var slot = findBinding(CatRwTex, index)
    if slot >= 0 and slot < rwTex.len:
      rwTex[slot] = entry.tex
      continue
    slot = findBinding(CatRoTex, index)
    if slot >= 0 and slot < roTex.len:
      if (entry.usage and
          GPU_TEXTUREUSAGE_COMPUTE_STORAGE_READ.uint32) != 0:
        roTex[slot] = entry.tex
      else:
        # SDL forbids STORAGE_READ+SAMPLER on one texture: bind a
        # temporary copy refreshed before this dispatch.
        if entry.roCopy == nil:
          entry.roCopy = cast[pointer](createGpuTexture(
            entry.w, entry.h, entry.gpuFormat,
            GPU_TEXTUREUSAGE_COLOR_TARGET.uint32 or
            GPU_TEXTUREUSAGE_COMPUTE_STORAGE_READ.uint32))
        if entry.roCopy != nil:
          roTex[slot] = entry.roCopy
          preCopies.add (entry.tex, entry.roCopy, entry.w, entry.h)
  for loc, texId in prog.samplerTexIds:
    if loc >= 0 and loc < prog.uniforms.len:
      let name = prog.uniforms[loc].name
      var slot = -1
      var rank = 0
      for b in prog.bindings:
        if b.category == CatSampled:
          # Bindings were recorded in declaration order; the
          # sampler uniform order matches it for GLSL/SPIR-V.
          if rank == loc: slot = b.slot
          inc rank
      let entry = texEntry(texId)
      if slot >= 0 and slot < sampled.len and entry != nil:
        sampled[slot] = entry.tex
  let pipeline = prog.pipeline
  let uniformData = prog.uniformData
  let gx = max(groupX, 0).uint32
  let gy = max(groupY, 0).uint32
  let gz = max(groupZ, 0).uint32
  if gx == 0 or gy == 0 or gz == 0: return
  proc dispatch(cmdBuf: GPUCommandBuffer) =
    for c in preCopies:
      var info: GPUBlitInfo
      info.source = GPUBlitRegion(
        texture: cast[ptr GPUTexture](c.src),
        x: 0, y: 0, w: c.w.uint32, h: c.h.uint32)
      info.destination = GPUBlitRegion(
        texture: cast[ptr GPUTexture](c.dst),
        x: 0, y: 0, w: c.w.uint32, h: c.h.uint32)
      info.loadOp = GPU_LOADOP_DONT_CARE
      info.filter = GPU_FILTER_NEAREST
      blitGPUTexture(cmdBuf, addr info)
    var rwTexBindings: seq[GPUStorageTextureReadWriteBinding]
    for tex in rwTex:
      rwTexBindings.add GPUStorageTextureReadWriteBinding(
        texture: cast[ptr GPUTexture](tex))
    var rwBufBindings: seq[GPUStorageBufferReadWriteBinding]
    for buf in rwBuf:
      rwBufBindings.add GPUStorageBufferReadWriteBinding(
        buffer: cast[ptr GPUBuffer](buf))
    let pass = BeginGPUComputePass(cmdBuf,
      if rwTexBindings.len > 0: addr rwTexBindings[0] else: nil,
      rwTexBindings.len.uint32,
      if rwBufBindings.len > 0: addr rwBufBindings[0] else: nil,
      rwBufBindings.len.uint32)
    if pass == nil:
      logMsg("rlgl: SDL_BeginGPUComputePass failed: " & $getError())
      return
    BindGPUComputePipeline(pass, cast[GPUComputePipeline](pipeline))
    if sampled.len > 0:
      var bindings: seq[GPUTextureSamplerBinding]
      for tex in sampled:
        bindings.add GPUTextureSamplerBinding(
          texture: cast[ptr GPUTexture](tex),
          sampler: cast[ptr GPUSampler](
            samplerFor(TEXTURE_FILTER_POINT.ord,
                       TEXTURE_WRAP_CLAMP.ord)))
      BindGPUComputeSamplers(pass, 0, addr bindings[0],
                             bindings.len.uint32)
    if roTex.len > 0:
      var texs: seq[GPUTexture]
      for tex in roTex: texs.add cast[GPUTexture](tex)
      BindGPUComputeStorageTextures(pass, 0, addr texs[0],
                                    texs.len.uint32)
    if roBuf.len > 0:
      var bufs: seq[GPUBuffer]
      for buf in roBuf: bufs.add cast[GPUBuffer](buf)
      BindGPUComputeStorageBuffers(pass, 0, addr bufs[0],
                                   bufs.len.uint32)
    if uniformData.len > 0:
      pushGPUComputeUniformData(cmdBuf, 0,
        unsafeAddr uniformData[0], uniformData.len.uint32)
    DispatchGPUCompute(pass, gx, gy, gz)
    EndGPUComputePass(pass)
  if inFrame:
    queueGpuAction(dispatch)
  else:
    let c = acquireGPUCommandBuffer(device)
    dispatch(c)
    discard submitGPUCommandBuffer(c)

# ------------------------------------------------------------ SSBO / image
proc rlLoadShaderBuffer*(size: int, data: pointer,
                         usageHint: int): uint32 =
  ## Load shader storage buffer object (SSBO). data nil zeroes it.
  ensureInit()
  if not ready or size <= 0: return 0
  let usage = GPU_BUFFERUSAGE_COMPUTE_STORAGE_READ.uint32 or
    GPU_BUFFERUSAGE_COMPUTE_STORAGE_WRITE.uint32 or
    GPU_BUFFERUSAGE_GRAPHICS_STORAGE_READ.uint32 or
    GPU_BUFFERUSAGE_VERTEX.uint32 or GPU_BUFFERUSAGE_INDEX.uint32
  let entry = BufEntry(id: newRlId(), size: size,
                       data: newSeq[uint8](size))
  entry.gpu = createGpuBuffer(size, usage)
  if entry.gpu == nil:
    logMsg("rlgl: SSBO creation failed: " & $getError())
    return 0
  if data != nil:
    copyMem(addr entry.data[0], data, size)
  uploadBufferRegion(entry.gpu, entry.data, 0)
  ssbos[entry.id] = entry
  entry.id

proc rlUnloadShaderBuffer*(ssboId: uint32) =
  ## Unload shader storage buffer object (SSBO).
  if ssboId in ssbos:
    let entry = ssbos[ssboId]
    ssbos.del(ssboId)
    if entry.gpu != nil and device != nil:
      releaseGPUBuffer(device, cast[GPUBuffer](entry.gpu))

proc rlUpdateShaderBuffer*(id: uint32, data: pointer,
                           dataSize, offset: int) =
  ## Update SSBO buffer data.
  updateBuffer(id, data, dataSize, offset)

proc rlBindShaderBuffer*(id: uint32, index: int) =
  ## Bind SSBO buffer to a binding index (GLSL layout(binding)).
  ## The buffer is bound for real in graphics shaders too: a
  ## fragment/vertex shader declaring
  ## `layout(std430, binding = index) buffer ...` reads it (the
  ## Game-of-Life render pass). Readonly on the Metal/D3D12
  ## backends, where graphics SSBOs are not supported yet.
  ensureInit()
  if id == 0:
    S.ssboBindings.del(index)
    boundStorageBuffers.del(index)
  else:
    S.ssboBindings[index] = id
    let entry = bufferEntry(id)
    if entry != nil and entry.gpu != nil:
      boundStorageBuffers[index] = entry.gpu
    else:
      boundStorageBuffers.del(index)

proc rlReadShaderBuffer*(id: uint32, dest: pointer,
                         count, offset: int) =
  ## Read SSBO buffer data (GPU->CPU), synchronously.
  ensureInit()
  let entry = bufferEntry(id)
  if entry == nil or dest == nil:
    logMsg("rlgl: rlReadShaderBuffer unknown id " & $id)
    return
  let n = min(count, entry.size - offset)
  if n <= 0: return
  let bytes = downloadBufferRegion(entry.gpu, n, offset)
  if bytes.len == n:
    copyMem(dest, unsafeAddr bytes[0], n)
    if entry.data.len >= offset + n:
      copyMem(addr entry.data[offset], unsafeAddr bytes[0], n)

proc rlCopyShaderBuffer*(destId, srcId: uint32, destOffset,
                         srcOffset, count: int) =
  ## Copy SSBO data between buffers (GPU copy, queued in order
  ## inside a frame).
  ensureInit()
  let dest = bufferEntry(destId)
  let src = bufferEntry(srcId)
  if dest == nil or src == nil:
    logMsg("rlgl: rlCopyShaderBuffer unknown id")
    return
  let n = min(count, min(dest.size - destOffset,
                         src.size - srcOffset))
  if n <= 0: return
  let destGpu = dest.gpu; let srcGpu = src.gpu
  proc copy(cmdBuf: GPUCommandBuffer) =
    let pass = beginGPUCopyPass(cmdBuf)
    var sLoc = GPUBufferLocation(buffer: cast[ptr GPUBuffer](srcGpu),
                                 offset: srcOffset.uint32)
    var dLoc = GPUBufferLocation(buffer: cast[ptr GPUBuffer](destGpu),
                                 offset: destOffset.uint32)
    copyGPUBufferToBuffer(pass, addr sLoc, addr dLoc, n.uint32, false)
    endGPUCopyPass(pass)
  if inFrame:
    queueGpuAction(copy)
  else:
    let c = acquireGPUCommandBuffer(device)
    copy(c)
    discard submitGPUCommandBuffer(c)

proc rlGetShaderBufferSize*(id: uint32): uint32 =
  ## Get SSBO buffer size.
  let entry = bufferEntry(id)
  if entry == nil: 0'u32 else: entry.size.uint32

proc rlBindImageTexture*(id: uint32, index, format: int,
                         readonly: bool) =
  ## Bind image texture for compute shaders (GLSL
  ## layout(binding) index).
  ensureInit()
  if id == 0:
    S.imageBindings.del(index)
    return
  let entry = texEntry(id)
  if entry == nil:
    logMsg("rlgl: rlBindImageTexture unknown texture id " & $id &
           " (register raylib textures with rlRegisterTexture)")
    return
  let needed = if readonly:
                 GPU_TEXTUREUSAGE_COMPUTE_STORAGE_READ.uint32
               else:
                 GPU_TEXTUREUSAGE_COMPUTE_STORAGE_WRITE.uint32
  if (entry.usage and needed) == 0:
    logMsg("rlgl: texture " & $id & " was not created with " &
           "compute storage usage; image binding may fail")
  S.imageBindings[index] = (id, format, readonly)
