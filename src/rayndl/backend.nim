## backend.nim — rayndl's low-level layer on top of SDL_GPU.
##
## Design decisions (see README):
## - Forced driver: "vulkan" (Linux/Android/Windows), "metal" (macOS),
##   "webgpu" (web/Emscripten, SDL_GPU WebGPU backend; never WebGL),
##   falling back to SDL's default if the forced one fails (web has
##   no fallback: WebGPU is the only SDL_GPU backend in a browser).
## - Optional Vulkan features disabled (the Galaxy A17's Mali-G57 MC2 does
##   not support shaderClipDistance, which SDL requires by default).
## - Static meshes (UploadMesh) draw indexed from persistent GPU
##   buffers in two slim layouts: basic 32-byte StaticVert
##   (position/normal/uv/color; default material and custom
##   shaders needing only those) and full 48-byte StaticVertFull
##   (plus tangent/uv2/bone ids/weights, uploaded lazily on the
##   first custom-shader draw that needs it). Custom shaders get
##   static vertex-shader variants (see customshaders.nim) whose
##   gl_Position preset is mvp * model position instead of the
##   CPU clip position at attribute location 0. Four variants
##   exist per shader (SV_* below): static, instanced (real GPU
##   instancing: one indexed draw, per-instance mat4 attributes
##   at locations 9..12 from an instance-rate buffer uploaded
##   per frame, 80 bytes per instance), skinned (GPU skinning
##   from the full layout + a boneMatrices uniform array pushed
##   per draw, MaxGpuBones bones max) and instanced+skinned.
##   The default material and fragment-only shaders use the
##   embedded variant family (shaders/rayndl_static.vert);
##   anything without a variant for the requested combination
##   keeps the CPU batch path.
## - Custom batching: vertices accumulated on the CPU during the
##   frame and uploaded at once in EndDrawing; 2D/3D projection on
##   the CPU, a real depth buffer in 3D mode. Each vertex also
##   carries the raylib vertex attributes (model-space position,
##   normal, tangent, second UV set, bone ids/weights and the
##   instance transform) so custom vertex shaders see real data;
##   pipelines only declare the attributes the active vertex
##   shader actually inputs (CustomShader.attribMask).
## - Default-shader 2D (shapes, sprites, text, raygui/HUD) uses a
##   slim indexed batch instead: 20-byte SlimVert (clip xy, uv,
##   unorm8x4 color; z=0/w=1 implied by its vertex shader) plus
##   uint32 indices, quads as 4 vertices + 6 indices. The full
##   192-byte Vert batch remains for custom shaders, rlgl, 3D
##   immediate geometry and VR. DrawCmd.slim selects the stream;
##   merging only happens within one format/state, so drawing
##   order (transparency, HUD layering) is preserved exactly.
## - The screen renders directly into the swapchain (mandatory,
##   no offscreen + fullscreen blit). MSAA, in-frame screenshots
##   and in-frame screen blits divert to a lazily allocated
##   offscreen texture; FLAG_OFFSCREEN_HINT opts out entirely
##   for outside-frame pixel readback.
## - MSAA 4x when FLAG_MSAA_4X_HINT is set and the format supports it
##   (resolving into the offscreen texture); MAILBOX present when
##   supported, otherwise VSYNC.
## - Text input is started at InitWindow (GetCharPressed consumes
##   SDL_EVENT_TEXT_INPUT), but with SDL_HINT_ENABLE_SCREEN_KEYBOARD
##   set to "0" first, so the on-screen keyboard never pops up by
##   itself on mobile; ShowMobileKeyboard() (mobile.nim) flips the
##   hint and re-starts text input when the app actually wants it.

import std/[hashes, math, os, sequtils, strformat, tables]
import sdl3 except Color, GamepadButton, GamepadAxis, Texture, BlendMode, PixelFormat
import ./types
import ./shaders
import ./coreutils
import ./culling

const GPU_SHADERFORMAT_WGSL* = 1'u32 shl 6
  ## SDL 3.6 WGSL shader format (WebGPU). Declared locally because
  ## the nim-lang/sdl3 bindings predate it; value from SDL_gpu.h.
const PropShadersWgsl = "SDL.gpu.device.create.shaders.wgsl"


const
  SV_STATIC* = 0
  SV_INSTANCED* = 1
  SV_SKINNED* = 2
  SV_INSTANCED_SKINNED* = 3
  MaxGpuBones* = 128 ## boneMatrices uniform array capacity of the
                     ## embedded skinned variants (128 * 64 = 8 KB
                     ## pushed per skinned draw); animated meshes
                     ## with more bones keep CPU skinning

type
  Mat4* = array[16, float32] ## column-major
  InstanceData* = object
    ## One GPU instance: model transform + tint. The tint is an
    ## instance-rate attribute (location 13) for the embedded
    ## default and lights instanced shaders, which is what lets
    ## adjacent DrawModel/primitive calls with different colors
    ## merge into one instanced draw. Custom vertex shaders keep
    ## their colDiffuse uniform semantics and only merge when it
    ## is identical (the attribute is simply not declared then).
    mat*: Mat4
    color*: array[4, float32]
  Vert* = object
    ## One batched vertex. Attribute locations: 0 clip position,
    ## 1 color, 2 uv, 3 uv2 (xy) + padding, 4 model position,
    ## 5 normal, 6 tangent, 7 bone ids, 8 bone weights,
    ## 9..12 instance transform columns.
    x*, y*, z*, w*: cfloat   ## position in clip space
    r*, g*, b*, a*: cfloat
    u*, v*, u2*, v2*: cfloat
    mx*, my*, mz*, mw*: cfloat ## model-space position (vertexPosition)
    nx*, ny*, nz*, nw*: cfloat ## normal (vertexNormal)
    tx*, ty*, tz*, tw*: cfloat ## tangent (vertexTangent)
    bix*, biy*, biz*, biw*: cfloat ## bone ids (vertexBoneIds)
    bwx*, bwy*, bwz*, bww*: cfloat ## bone weights (vertexBoneWeights)
    i0x*, i0y*, i0z*, i0w*: cfloat ## instanceTransform column 0
    i1x*, i1y*, i1z*, i1w*: cfloat
    i2x*, i2y*, i2z*, i2w*: cfloat
    i3x*, i3y*, i3z*, i3w*: cfloat
  StaticVert* = object
    ## One vertex of a persistent static-mesh GPU buffer
    ## (UploadMesh, default shader only): 32 bytes, indexed, vs the
    ## 192-byte triangle-expanded Vert this path used before.
    ## Layout: position float3 @0, normal snorm8x4 @12 (xyz packed,
    ## w = 0; normalized on the CPU, so ~1/127 direction steps),
    ## uv float2 @16, color unorm8x4 @24, 4 bytes padding @28 so
    ## every attribute and the pitch stay 4-byte aligned.
    ## Attribute locations match the static vertex shader:
    ## 1 color, 2 uv, 4 model position, 5 normal.
    x*, y*, z*: cfloat
    nx*, ny*, nz*, nw*: int8
    u*, v*: cfloat
    r*, g*, b*, a*: uint8
    pad*: array[4, uint8]
static:
  doAssert sizeof(StaticVert) == 32

type StaticVertFull* = object
  ## Full static-mesh vertex for custom shaders that input more
  ## than position/normal/uv/color: 48 bytes, indexed, vs the
  ## 192-byte CPU Vert. Same head as StaticVert (position float3
  ## @0, normal snorm8x4 @12, uv float2 @16, color unorm8x4 @24),
  ## then tangent snorm8x4 @28 (xyz normalized, w = handedness
  ## sign), uv2 float2 @32, bone ids unorm8x4 @40 (the static
  ## shader variant multiplies by 255, so vertexBoneIds reads
  ## back as the exact integer ids), bone weights unorm8x4 @44
  ## (1/255 steps). Attribute locations: 1 color, 2 uv, 3 uv2,
  ## 4 model position, 5 normal, 6 tangent, 7 bone ids,
  ## 8 bone weights.
  x*, y*, z*: cfloat
  nx*, ny*, nz*, nw*: int8
  u*, v*: cfloat
  r*, g*, b*, a*: uint8
  tx*, ty*, tz*, tw*: int8
  u2*, v2*: cfloat
  bix*, biy*, biz*, biw*: uint8
  bwx*, bwy*, bwz*, bww*: uint8
static:
  doAssert sizeof(StaticVertFull) == 48

type SlimVert* = object
  ## One vertex of the slim indexed 2D batch (default shader
  ## only): 20 bytes vs the 192-byte Vert. Layout: clip position
  ## float2 @0 (2D clip z is always 0 and w always 1, restored by
  ## the slim vertex shader), uv float2 @8, color unorm8x4 @12,
  ## 4 bytes padding @16 so the pitch stays 4-byte aligned.
  ## Attribute locations: 0 position, 1 color, 2 uv — the same
  ## locations the full batch uses, so the color/tex/alpha
  ## fragment shaders are shared. Colors arrive as exact
  ## uint8/255 values, identical to the full batch's float
  ## conversion of a Color.
  x*, y*: cfloat
  u*, v*: cfloat
  r*, g*, b*, a*: uint8
static:
  doAssert sizeof(SlimVert) == 20

type QuadInst* = object
  ## One instanced 2D quad (64 bytes vs 104 for 4 SlimVerts +
  ## 6 indices): clip dest rect, uv rect, color, SDF params
  ## (kind, a, b, aspect). Axis-aligned quads only (rects,
  ## glyphs, sprites, SDF circle/ring/rounded); rotated quads
  ## keep the slim path. Kind: 0 color, 1 texture, 2 alpha
  ## texture, 3 circle/ellipse, 4 ring, 5 rounded rect.
  dest*: array[4, cfloat] ## clip x, y(top), w, -h
  uv*: array[4, cfloat]   ## u, v, uw, vh
  r*, g*, b*, a*: uint8
  pad*: array[12, uint8]
  params*: array[4, cfloat]
static:
  doAssert sizeof(QuadInst) == 64

type
  StaticMeshBuffer* = object
    ## Persistent GPU buffers of one static mesh (by vaoId).
    buf*: pointer       ## vertex buffer (StaticVert)
    indexBuf*: pointer  ## index buffer (uint16 or uint32)
    indexCount*: int    ## indices to draw (triangleCount * 3)
    index32*: bool      ## index element size: 32-bit if true
    vertexCount*: int
    bytes*: int         ## vertex + index buffer bytes on the GPU
    fullBuf*: pointer   ## full-layout (StaticVertFull) buffers,
    fullIndexBuf*: pointer ## uploaded lazily (custom shaders)
    fullIndexCount*: int
    fullIndex32*: bool
    fullVertexCount*: int
    fullBytes*: int
  UniformSnapshot* = ref seq[uint8]
    ## Immutable per-draw copy of a shader uniform block. A ref so
    ## consecutive draws with unchanged uniforms (see
    ## CustomShader.uniformVersion) share one snapshot instead of
    ## copying the block per draw; never mutated after creation.
  PrimKind* = enum pkTri, pkLine
  TexKind* = enum tkNone, tkColor, tkAlpha
  ShaderTexBinding* = object
    ## Extra sampler binding of a custom shader (slot >= 1; slot 0 is
    ## the texture being drawn, as in raylib's texture0).
    slot*: int
    vertex*: bool ## vertex-stage sampler (texture fetch in the VS)
    tex*, sampler*: pointer
  AutoUniform* = object
    ## A uniform raylib itself feeds on every draw (mvp, matModel,
    ## matNormal, matView, matProjection, colDiffuse). The backend
    ## patches the per-draw snapshot at `offset`; `manual` records
    ## that the user set it explicitly, so generic (non-mesh) draws
    ## do not overwrite their value — mesh draws always do, exactly
    ## like raylib's DrawMesh.
    kind*: int   ## 0 mvp, 1 matModel, 2 matNormal, 3 matView,
                 ## 4 matProjection, 5 colDiffuse, 6 boneMatrices
    stage*: int  ## 0 vertex, 1 fragment
    offset*: int ## byte offset in that stage's uniform block
    count*: int  ## array length (boneMatrices); 1 otherwise
    manual*: bool
  CustomShader* = ref object
    ## A user shader program (see customshaders.nim). The backend only
    ## needs the SDL_GPUShader handles, the sampler count and a snapshot
    ## of the uniform blocks, taken per DrawCmd so SetShaderValue
    ## between two draws in the same frame affects only the second.
    id*: uint32
    vertShader*, fragShader*: pointer ## SDL_GPUShader* (nil = default)
    fragSamplers*: int
    vertSamplers*: int
    fragCubeMask*: uint32 ## bit per frag sampler slot: samplerCube
    vertCubeMask*: uint32
    attribMask*: uint32   ## vertex attribute locations the VS inputs
    autoUniforms*: seq[AutoUniform]
    mapSlots*: array[12, int] ## MATERIAL_MAP_* -> frag sampler slot
                              ## (-1 = shader has no sampler for it)
    fragSamplerSlots*: seq[int] ## every frag sampler slot in use
    vertStorageGlBindings*: seq[int] ## slot -> GLSL layout(binding)
    fragStorageGlBindings*: seq[int]
    vertUniformSize*, fragUniformSize*: int ## bytes, 0 = no block
    vertUniformData*, fragUniformData*: seq[uint8]
    uniformVersion*: int ## bumped by every writer of the uniform
                         ## data above (SetShaderValue*, defaults,
                         ## VR distortion); lets batchBeginEx reuse
                         ## the last snapshot when nothing changed
    extraTextures*: seq[ShaderTexBinding]
    valid*: bool
    variants*: array[4, StaticVariant] ## static-mesh VS variants
                        ## by SV_* index (see StaticVariant)
    ensureVariant*: proc(sh: CustomShader, idx: int): bool
                        {.closure.}
                        ## lazy variant builder (customshaders)
  StaticVariant* = object
    ## One static-mesh vertex-shader variant of a custom shader.
    ## Index: SV_STATIC, SV_INSTANCED, SV_SKINNED or
    ## SV_INSTANCED_SKINNED. A variant with boneCount > 0 skins
    ## internally: the backend pushes the mesh bone matrices into
    ## its uniform block at boneOffset (capacity boneCount,
    ## zero-padded) on every draw. boneCount == 0 means the
    ## shader skins itself from a declared boneMatrices uniform
    ## fed through the normal uniform snapshot, or does not skin.
    shader*: pointer    ## SDL_GPUShader* (nil = no variant;
                        ## fragment-only shaders use the embedded
                        ## default variant family instead)
    attribMask*: uint32 ## locations the variant inputs (subset
                        ## of 1..12; never 0; 9..12 only instanced)
    state*: int         ## 0 unknown, 1 ready, 2 unavailable
                        ## (CPU batch fallback)
    owns*: bool         ## release shader on unload (false when
                        ## it aliases vertShader or another variant)
    boneOffset*: int    ## byte offset of boneMatrices in the
                        ## variant's vertex uniform block
    boneCount*: int     ## internal-skinning bone capacity
  DrawCmd* = object
    first*, count*: int32 ## full batch: vertex range in `verts`;
                        ## slim batch: index range in `slimIndices`
                        ## (indices are absolute into `slimVerts`)
    slim*: bool         ## draw from the slim indexed 2D batch
    quadInst*: bool     ## instanced 2D quads: first/count index
                        ## frameQuadInsts (count = instances)
    prim*: PrimKind
    texKind*: TexKind
    tex*: pointer
    sampler*: pointer
    depthTest*, depthWrite*: bool
    noBlend*: bool ## pipeline with blending disabled (proven-opaque
                   ## mesh draw, FLAG_OPAQUE_NO_BLEND_HINT)
    blend*: int32
    blendFactors*: array[6, int32] ## GL srcRGB,dstRGB,srcA,dstA,eqRGB,eqA
    scissorOn*: bool
    scissor*: array[4, int32]
    # rlgl state (see rlgl.nim); defaults are the zero values below
    # except colorMask, which batchBegin/batchBeginEx always set.
    cullMode*: int32              ## 0 = none, 1 = front, 2 = back
    colorMask*: uint8            ## RGBA write mask bits (0xF = all)
    viewportOn*: bool
    viewport*: array[4, int32]     ## SDL coords (origin top-left)
    shader*: CustomShader        ## nil = default shaders
    vertUniforms*, fragUniforms*: UniformSnapshot ## at draw time
    staticBuf*: pointer ## persistent GPU vertex buffer (static mesh);
                        ## nil = CPU batch buffer, first/count index it
    staticIndexBuf*: pointer ## its index buffer (nil = non-indexed)
    staticIndex32*: bool
    staticUniformIndex*: int32 ## into frameStaticUniforms (-1 =
                        ## none); pooling the 160-byte block out of
                        ## DrawCmd keeps the command itself small
    staticFull*: bool   ## static buffer is StaticVertFull layout
    variant*: int32      ## SV_* variant this static draw uses
    instanceFirst*: int32 ## first instance matrix in the frame
                        ## instance buffer (instanced draws)
    instanceCount*: int32 ## instances to draw; 0 = not instanced
    skinBoneIndex*: int32 ## into frameCmdSkinBones (-1 = none):
                        ## bone matrices for internal GPU skinning,
                        ## pushed into the variant uniform block at
                        ## skinBoneOffset, zero-padded to capacity
    skinBoneOffset*: int32
    skinBoneCapacity*: int32
    extraTexIndex*: int32 ## into frameCmdExtras (-1 = none)
    vertStorageIndex*: int32 ## into frameCmdStorage (-1 = none)
    fragStorageIndex*: int32 ## SSBOs bound at draw time
    instanceColor*: bool ## shader inputs location 13 (instance tint)
    mergeKey*: uint64 ## hash of merge-relevant state; exact
                        ## comparison still runs on a key hit
  GpuAction* = proc(cmdBuf: GPUCommandBuffer) {.closure.}
    ## A raw GPU operation queued between draw segments (rlgl blits,
    ## compute dispatches, buffer/texture updates). It runs inside
    ## the frame command buffer, in segment order, at EndDrawing.
  Segment* = object
    targetTex*: pointer
    targetDepth*: pointer
    targetW*, targetH*: int
    targetFormat*: GPUTextureFormat
    targetSamples*: GPUSampleCount
    targetLayer*: int            ## cubemap face / array layer
    targetMip*: int              ## mip level being rendered into
    clearColor*: Color
    doClear*: bool
    clearDepth*: bool ## explicit depth clear (see requestClear)
    depthDontCare*: bool ## depth never sampled after this segment
                         ## (lights shadow target): STORE_DONT_CARE
    isScreen*: bool
    cmds*: seq[DrawCmd]
    action*: GpuAction           ## non-nil: run instead of drawing
  Target* = object
    tex*: pointer
    depth*: pointer
    w*, h*: int
    format*: GPUTextureFormat
    samples*: GPUSampleCount
    isScreen*: bool
    layer*: int
    mip*: int
  RegisteredTexture* = object
    ## A GPU texture reachable by its public id (see the registry
    ## comment at textureIdRegistry below).
    tex*: pointer      ## SDL_GPUTexture*
    sampler*: pointer  ## SDL_GPUSampler* (may be nil)
    w*, h*: int
    gpuFormat*: GPUTextureFormat
    isDepth*: bool
    isCube*: bool
    opaque*: bool ## alpha proven 1 (see Texture2D.internalOpaque)
  RegisteredFramebuffer* = object
    colorTexId*: uint32
    depthTexId*: uint32

type PipelineKey = tuple
  ## Packed pipeline cache key: `packed` holds prim/texKind/depth/
  ## cull/colorMask/target format+samples/static in single bits;
  ## blend factors keep full int32 each (user GL constants from
  ## rlSetBlendFactors must not collide through masking).
  packed: uint64
  shaderId: uint32
  attribMask: uint32
  blend: array[6, int32]

var
  sdlWindow*: Window
  device*: GPUDevice
  ready*: bool
  configFlags*: uint32
  reqW*, reqH*: int
  screenW*, screenH*: int       ## logical window size
  renderW*, renderH*: int       ## swapchain pixels
  driverName* = ""
  presentName* = ""
  sampleCount*: GPUSampleCount = GPU_SAMPLECOUNT_1
  depthFormat*: GPUTextureFormat = GPU_TEXTUREFORMAT_D32_FLOAT
  swapFormat*: GPUTextureFormat
  shouldClose*: bool
  exitKey*: int = KEY_ESCAPE.ord
  resizedFlag*: bool
  foreground*: bool = true
  targetFps*: int
  frameTime*: float32
  fps*: int
  startNS*: uint64
  lastFrameNS*: uint64
  inFrame*: bool
  frameSkipped*: bool

  cmdBuf: GPUCommandBuffer
  swapTex: GPUTexture
  swapW, swapH: uint32
  offscreenTex: GPUTexture
  offscreenW, offscreenH: int
  msaaTex: GPUTexture
  depthTex: GPUTexture
  nilDepthLogged: bool ## one log line, not one per frame
  depthClearedTargets: seq[pointer]
  directFrame: bool ## screen segments target the swapchain directly
  forceOffscreenFrame: bool ## screenshot/blit diverted this frame
  # Render scale (opt-in extension, window.nim SetRenderScale /
  # SetDynamicRenderScale): BeginMode3D on the screen target
  # redirects the 3D scene into a reduced-size target; EndMode3D
  # composites it back upscaled (linear, premultiplied alpha) so
  # HUD/2D drawn outside the block stays at full resolution.
  renderScaleCur* = 1.0'f32 ## effective scale, 0.5..1.0
  dynamicTargetFps*: int    ## 0 = governor off
  dynamicMinScale* = 0.5'f32
  govEma: float32           ## frame-time EMA for the governor
  govFrames: int            ## frames since last governor step
  sceneTex: GPUTexture      ## reduced scene color (MSAA if enabled)
  sceneResolveTex: GPUTexture ## MSAA resolve / sampled composite src
  sceneDepthTex: GPUTexture
  sceneW, sceneH: int
  sceneSamples: GPUSampleCount
  sceneActive*: bool        ## inside a scaled BeginMode3D block
  sceneScissorDepth: int
  lastSceneW*, lastSceneH*: int ## reduced target size last used
  frameRenderScaleComposites*: int ## composites recorded this frame

  verts*: seq[Vert]
  slimVerts*: seq[SlimVert]   ## slim 2D batch vertices (this frame)
  frameQuadInsts*: seq[QuadInst] ## instanced 2D quads (this frame)
  slimIndices*: seq[uint32]   ## slim 2D batch indices (uint32, so
                              ## no 64k-vertex flush boundary; the
                              ## buffers simply grow and cycle)
  segments*: seq[Segment]
  targetStack*: seq[Target]
  cam2dStack*: seq[Camera2D]
  scissorStack*: seq[array[4, int]] ## w<0 = disabled
  blendMode*: int
  # Custom blend factors in OpenGL constants (rlgl rlSetBlendFactors*).
  customBlendSingle*: array[3, int32] = [0x0302, 0x0303, 0x8006]
  customBlendSeparate*: array[6, int32] =
    [0x0302, 0x0303, 0x0302, 0x0303, 0x8006, 0x8006]
  activeShader*: CustomShader
  shaderStack*: seq[CustomShader]
  lightsOpaquePass*: bool ## inside lights shadow/lit pass: proven-
                          ## opaque draws may cull + skip blending
  backfaceCullingEnabled* = true ## raylib default: opaque 3D draws
                          ## (DrawModel/DrawMesh/primitives) cull back
                          ## faces; rlDisableBackfaceCulling turns it
                          ## off (rlgl keeps this in sync)
  cullFaceMode* = 2       ## 1 = front, 2 = back (rlSetCullFace)
  viewportOverrideOn*: bool ## internal (lights shadow atlas):
                            ## force this viewport on every draw
  viewportOverride*: array[4, int] ## x, y, w, h in target pixels
  # Every live user shader by its public id, so Material.shaderId
  # (models.nim) can activate the material's shader on DrawMesh /
  # DrawModel like raylib's material.shader. customshaders.nim
  # registers/unregisters entries.
  shaderById*: Table[uint32, CustomShader]
  # Texture units bound through rlgl (rlActiveTextureSlot +
  # rlEnableTexture), as fragment sampler bindings by unit index.
  # Merged into every custom-shader draw below explicit
  # SetShaderValueTexture / material-map bindings, so a texture
  # bound the rlgl way is visible to DrawModel too, not only to
  # rlgl's own emit path.
  externalTexSlots*: seq[ShaderTexBinding]
  # SSBOs bound through rlBindShaderBuffer, by GLSL layout(binding)
  # index. Graphics shaders with a storage block get the buffer
  # whose binding matches (see customshaders.nim).
  boundStorageBuffers*: Table[int, pointer]
  # VR stereo (see vr.nim): while active, vert2d/vert3d duplicate each
  # primitive into the left/right halves of the current target.
  vrActive*: bool
  vrProj*: array[2, Mat4]       ## per-eye projection (Vulkan clip z)
  vrViewOffset*: array[2, Mat4] ## per-eye view offset
  inMode3d*: bool
  # rlgl hooks (see rlgl.nim): flush the pending rlgl render batch
  # before a regular draw / target switch / at EndDrawing, so rlgl
  # vertices keep their place in the drawing order. Nil when rlgl
  # is not in use; the guard prevents recursion from rlgl's own emit.
  beforeBatchHook*: proc() {.closure.}
  hookBusy*: bool
  cam3d*: Camera3D
  viewProj*: Mat4
  cam3dNear* = 0.01'f32
  cam3dFar* = 1000.0'f32

  vertBuffer: GPUBuffer
  vertTransfer: GPUTransferBuffer
  vertCapacity: int
  slimVertBuffer, slimIndexBuffer: GPUBuffer
  quadInstBuffer: GPUBuffer
  quadInstTransfer: GPUTransferBuffer
  quadInstCapacity: int
  unitQuadBuffer, unitQuadIndexBuffer: GPUBuffer
  slimVertTransfer, slimIndexTransfer: GPUTransferBuffer
  slimVertCapacity, slimIndexCapacity: int
  # Pipeline/sampler caches keyed by packed integers (no string
  # built per draw), each with a 1-entry front cache: consecutive
  # draws almost always share the state.
  pipelines: Table[PipelineKey, GPUGraphicsPipeline]
  lastPipelineKey: PipelineKey
  lastPipeline: GPUGraphicsPipeline
  lastPipelineValid: bool
  samplers: Table[int64, pointer]
  lastSamplerKey: int64
  lastSampler: pointer
  lastSamplerValid: bool
  shaderVert, shaderColor, shaderTex, shaderAlpha: GPUShader
  shaderSlimVert: GPUShader ## slim 2D batch VS (z=0, w=1)
  shaderQuadVert, shaderQuadFrag: GPUShader ## instanced quad + SDF
  shaderStaticVert: array[4, GPUShader] ## embedded static-mesh VS
                        ## family by SV_* index (MVP on GPU;
                        ## params.x selects lighting/passthrough)
  pushScratch: seq[uint8] ## reused uniform-push buffer (skinning)
  frameInstances: seq[InstanceData] ## this frame's instances
                        ## (80 bytes each, uploaded in endFrame)
  frameStaticUniforms: seq[array[160, uint8]]
  frameCmdExtras: seq[seq[ShaderTexBinding]]
  frameCmdStorage: seq[seq[pointer]]
  frameCmdSkinBones: seq[seq[Mat4]]
  instanceBuffer: GPUBuffer
  instanceTransfer: GPUTransferBuffer
  instanceCapacity: int
  staticBuffers: Table[uint32, StaticMeshBuffer]
  pendingStaticRelease: seq[pointer] ## freed after frame submit
    ## (draws are deferred; UnloadMesh may run before EndDrawing)
    ## UploadMesh GPU buffers by mesh vaoId (copies of a Mesh share
    ## the id, so the buffer lives here, not in the Mesh object)
  frameVertexUploadBytes*: int ## bytes uploaded last frame:
    ## full Vert bytes + slim vertex/index bytes + instance
    ## matrix bytes (64 per instance)
  frameBoneUploadBytes*: int ## bone-matrix uniform bytes pushed
    ## last frame (capacity * 64 per internally-skinned draw)
  frameDrawCalls*: int ## GPU draw calls issued last frame
  frameTriangles*: int ## triangles submitted last frame
    ## (instances multiplied in; lines not counted)
  frameVertices*: int ## vertices/indices submitted last frame
  frameInstancesDrawn*: int ## instances drawn last frame
  framePipelineSwitches*: int ## pipeline binds that changed
    ## the bound pipeline last frame
  frameTextureBinds*: int ## draws whose texture differed from
    ## the previous draw last frame
  frameRenderPasses*: int ## render passes begun last frame
  frameSegments*: int ## draw segments (target switches) last frame
  frameUniformBytes*: int ## uniform bytes pushed last frame
    ## (static-mesh block + custom snapshots + bones)
  frameBlit*: bool ## fullscreen offscreen->swapchain blit ran
  frameDirectSwapchain*: bool ## screen drew direct to swapchain
  frameCpuRecordMs*: float32 ## CPU ms from BeginDrawing to
    ## EndDrawing's submit (update + draw recording)
  frameSubmitMs*: float32 ## CPU ms inside endFrame (upload +
    ## record + submit; includes any vsync wait in acquire)
  frameCounter*: int ## frames begun since InitWindow
  frameOpaqueNoBlendDraws*: int ## of those, proven-opaque mesh
    ## draws issued with blending disabled last frame
    ## (FLAG_OPAQUE_NO_BLEND_HINT); 0 while the flag is off
  staticUploadBytesTotal*: int ## cumulative static-mesh upload bytes
  dummyTex: GPUTexture ## 1x1 white, fills unbound custom-shader samplers
  dummyCubeTex: GPUTexture ## 1x1 white cube, for unbound samplerCube
  dummyStorageBuf: GPUBuffer ## zeroed SSBO for unbound storage blocks
  dummyStorageWarned: bool ## dummy fallback is logged once, never silent
  nextTexId*: uint32 = 1
  screenshotPath*: string
  # Id registries bridging the raylib-level API and rlgl: in raylib
  # a Texture.id / RenderTexture.id / Mesh.vaoId IS the GL object,
  # so code freely mixes them with rlgl calls (rlSetTexture(
  # font.texture.id), a RenderTexture2D assembled from
  # rlLoadFramebuffer/rlLoadTexture passed to BeginTextureMode and
  # DrawTextureRec, rlEnableVertexArray(mesh.vaoId)). rayndl keeps
  # the GPU pointer in Texture2D.internalTex, which such code never
  # fills, so every texture/framebuffer/VAO created anywhere in the
  # library registers its id here and consumers resolve by id when
  # the pointer is missing.
  textureIdRegistry: Table[uint32, RegisteredTexture]
  framebufferIdRegistry: Table[uint32, RegisteredFramebuffer]
  vaoIdRegistry: Table[uint32, bool]
  screenshotImage*: Image
  screenshotToImage*: bool
  logFile: File
  appTitle = "rayndl"

proc currentCullMode*(): int {.inline.} =
  ## Pipeline cull mode for an opaque 3D draw right now:
  ## 0 = none (disabled), 1 = front, 2 = back.
  if backfaceCullingEnabled: cullFaceMode else: 0

# ---------------------------------------------------------- id registry
proc samplerFor*(filter, wrap: int): pointer # forward (below)

proc registerTextureId*(id: uint32, tex, sampler: pointer, w, h: int,
                        gpuFormat: GPUTextureFormat =
                          GPU_TEXTUREFORMAT_R8G8B8A8_UNORM,
                        isDepth: bool = false, isCube: bool = false) =
  if id == 0 or tex == nil: return
  textureIdRegistry[id] = RegisteredTexture(tex: tex, sampler: sampler,
    w: w, h: h, gpuFormat: gpuFormat, isDepth: isDepth, isCube: isCube)

proc registerTextureId*(texture: Texture2D) =
  # Preserve format/depth/cube of an existing registration (this
  # overload is used to refresh the sampler after filter changes).
  let old = if texture.id in textureIdRegistry:
              textureIdRegistry[texture.id]
            else: RegisteredTexture(
              gpuFormat: GPU_TEXTUREFORMAT_R8G8B8A8_UNORM)
  registerTextureId(texture.id, texture.internalTex,
                    texture.internalSampler, texture.width,
                    texture.height, old.gpuFormat, old.isDepth,
                    old.isCube)
  if texture.id in textureIdRegistry:
    textureIdRegistry[texture.id].opaque =
      old.opaque or texture.internalOpaque

proc unregisterTextureId*(id: uint32, tex: pointer = nil) =
  ## Drop the registration; with `tex` given, only when it still
  ## points at that GPU texture (a recreated texture may have
  ## re-registered the same id already).
  if id in textureIdRegistry and
     (tex == nil or textureIdRegistry[id].tex == tex):
    textureIdRegistry.del(id)

proc setTextureOpaque*(id: uint32, opaque: bool) =
  ## Record/clear the proven-opaque flag for a texture id, so every
  ## copy of the Texture2D (and id-only reconstructions) resolves
  ## the same answer. UpdateTexture* clears it; only
  ## LoadTextureFromImage sets it, after scanning the pixels.
  if id in textureIdRegistry:
    textureIdRegistry[id].opaque = opaque

proc resolveTextureId*(id: uint32): RegisteredTexture =
  if id != 0 and id in textureIdRegistry:
    textureIdRegistry[id]
  else:
    RegisteredTexture()

proc resolveTexture*(texture: Texture2D): Texture2D =
  ## Fill internalTex/internalSampler (and missing dimensions) from
  ## the id registry. This is what makes a Texture2D assembled by
  ## hand from an rlgl texture id — the raylib idiom — drawable.
  result = texture
  if result.id != 0:
    # The registry is authoritative for opacity: UpdateTexture*
    # (which receives the texture by value) clears it there.
    result.internalOpaque = resolveTextureId(result.id).opaque
  if result.internalTex == nil and result.id != 0:
    let reg = resolveTextureId(result.id)
    if reg.tex != nil:
      result.internalTex = reg.tex
      if result.internalSampler == nil:
        result.internalSampler = reg.sampler
      if result.internalSampler == nil and ready:
        result.internalSampler = samplerFor(result.internalFilter,
                                            result.internalWrap)
      if result.width <= 0: result.width = reg.w
      if result.height <= 0: result.height = reg.h

proc registerFramebufferId*(id, colorTexId, depthTexId: uint32) =
  if id == 0: return
  framebufferIdRegistry[id] = RegisteredFramebuffer(
    colorTexId: colorTexId, depthTexId: depthTexId)

proc unregisterFramebufferId*(id: uint32) =
  framebufferIdRegistry.del(id)

proc resolveFramebufferId*(id: uint32): RegisteredFramebuffer =
  if id != 0 and id in framebufferIdRegistry:
    framebufferIdRegistry[id]
  else:
    RegisteredFramebuffer()

proc registerVaoId*(id: uint32) =
  if id != 0: vaoIdRegistry[id] = true

proc unregisterVaoId*(id: uint32) =
  vaoIdRegistry.del(id)

proc isRegisteredVaoId*(id: uint32): bool =
  id != 0 and id in vaoIdRegistry

proc clearIdRegistries*() =
  textureIdRegistry.clear()
  framebufferIdRegistry.clear()
  vaoIdRegistry.clear()

# ------------------------------------------------------------- diagnostics
proc logMsg*(msg: string) =
  sdl3.log("%s", ("rayndl: " & msg).cstring)
  if logFile != nil:
    logFile.writeLine(msg); logFile.flushFile()

proc fatal*(step: string): bool =
  let msg = step & " failed:\n\n" & $getError()
  logMsg("FATAL: " & msg)
  discard showSimpleMessageBox(MESSAGEBOX_ERROR,
    (appTitle & " - error").cstring, msg.cstring, nil)
  false

proc openLog() =
  traceLogFileHook = proc(msg: string) = logMsg(msg)
  when defined(android):
    let ext = getAndroidExternalStoragePath()
    if ext != nil:
      try: logFile = open($ext & "/log.txt", fmWrite)
      except IOError: discard
  if logFile == nil:
    let pref = getPrefPath("rayndl", appTitle.cstring)
    if pref != nil:
      try: logFile = open($pref & "log.txt", fmWrite)
      except IOError: discard
      sdlFree(pref)

# ----------------------------------------------------------------- shaders
proc loadShader(kind: int, stage: GPUShaderStage,
                samplers: uint32, uniforms: uint32 = 0): GPUShader =
  ## kind: 0=vert 1=color 2=tex 3=alpha 4..7=static variants
  ## (SV_* + 4) 8=slim 2D vert 9=quad vert 10=quad/SDF frag.
  ## SPIR-V/DXIL blobs are escaped strings (see shaders.nim).
  let formats = getGPUShaderFormats(device)
  var info: GPUShaderCreateInfo
  info.stage = stage
  info.numSamplers = samplers
  info.numUniformBuffers = uniforms
  if (formats and GPU_SHADERFORMAT_WGSL) != 0:
    let src = [vertWgsl, colorWgsl, texWgsl, alphaWgsl,
               staticVertWgsl, staticInstancedVertWgsl,
               staticSkinnedVertWgsl,
               staticInstancedSkinnedVertWgsl, slimVertWgsl,
               quadVertWgsl, quadFragWgsl][kind]
    info.codeSize = src.len.csize_t
    info.code = cast[ptr UncheckedArray[uint8]](unsafeAddr src[0])
    info.entrypoint = "main"
    info.format = GPU_SHADERFORMAT_WGSL
  elif (formats and GPU_SHADERFORMAT_SPIRV.uint32) != 0:
    let data = [vertSpirv, colorSpirv, texSpirv, alphaSpirv,
                staticVertSpirv, staticInstancedVertSpirv,
                staticSkinnedVertSpirv,
                staticInstancedSkinnedVertSpirv, slimVertSpirv,
                quadVertSpirv, quadFragSpirv][kind]
    info.codeSize = data.len.csize_t
    info.code = cast[ptr UncheckedArray[uint8]](unsafeAddr data[0])
    info.entrypoint = "main"
    info.format = GPU_SHADERFORMAT_SPIRV.uint32
  elif (formats and GPU_SHADERFORMAT_MSL.uint32) != 0:
    let src = [vertMsl, colorMsl, texMsl, alphaMsl, staticVertMsl,
               staticInstancedVertMsl, staticSkinnedVertMsl,
               staticInstancedSkinnedVertMsl, slimVertMsl,
               quadVertMsl, quadFragMsl][kind]
    info.codeSize = src.len.csize_t
    info.code = cast[ptr UncheckedArray[uint8]](unsafeAddr src[0])
    info.entrypoint = "main0"
    info.format = GPU_SHADERFORMAT_MSL.uint32
  elif (formats and GPU_SHADERFORMAT_DXIL.uint32) != 0 and
       vertDxil.len > 0:
    let data = [vertDxil, colorDxil, texDxil, alphaDxil,
                staticVertDxil, staticInstancedVertDxil,
                staticSkinnedVertDxil,
                staticInstancedSkinnedVertDxil, slimVertDxil,
                quadVertDxil, quadFragDxil][kind]
    info.codeSize = data.len.csize_t
    info.code = cast[ptr UncheckedArray[uint8]](unsafeAddr data[0])
    info.entrypoint = "main"
    info.format = GPU_SHADERFORMAT_DXIL.uint32
  else:
    logMsg("no supported shader format (formats=" & $formats & ")")
    return nil
  createGPUShader(device, addr info)

proc supportedShaderFormats*(): uint32 =
  ## SDL_GPUShaderFormat bitmask of the device (0 before InitWindow).
  if device == nil: 0'u32 else: getGPUShaderFormats(device)

proc createGpuShader*(code: openArray[uint8], format: uint32,
                      fragment: bool, numSamplers,
                      numUniformBuffers: int,
                      entrypoint = "main",
                      numStorageBuffers: int = 0): pointer =
  ## Creates one SDL_GPUShader from raw code (SPIR-V/DXIL binary or
  ## MSL source). Returns nil on failure (error logged, not fatal:
  ## a bad user shader must not kill the app). numStorageBuffers
  ## must match the storage blocks the shader declares: SDL_GPU
  ## builds the descriptor layout from these counts, and a shader
  ## declaring an SSBO the counts do not mention crashes some
  ## drivers at pipeline creation instead of failing cleanly.
  if device == nil or code.len == 0: return nil
  var info: GPUShaderCreateInfo
  info.codeSize = code.len.csize_t
  info.code = cast[ptr UncheckedArray[uint8]](unsafeAddr code[0])
  info.entrypoint = entrypoint.cstring
  info.format = format
  info.stage = if fragment: GPU_SHADERSTAGE_FRAGMENT
               else: GPU_SHADERSTAGE_VERTEX
  info.numSamplers = numSamplers.uint32
  info.numStorageBuffers = numStorageBuffers.uint32
  info.numUniformBuffers = numUniformBuffers.uint32
  result = cast[pointer](createGPUShader(device, addr info))
  if result == nil:
    logMsg("SDL_CreateGPUShader failed: " & $getError())

proc releaseGpuShader*(shader: pointer) =
  if shader != nil and device != nil:
    releaseGPUShader(device, cast[GPUShader](shader))

proc releaseShaderPipelines*(shaderId: uint32) =
  ## Drops cached pipelines built with a custom shader; must run
  ## before its SDL_GPUShader handles are released.
  if device == nil: return
  if lastPipelineValid and lastPipelineKey.shaderId == shaderId:
    lastPipelineValid = false
    lastPipeline = nil
  var dead: seq[PipelineKey]
  for key in pipelines.keys:
    if key.shaderId == shaderId:
      dead.add key
  for key in dead:
    releaseGPUGraphicsPipeline(device, pipelines[key])
    pipelines.del(key)

proc blendFactorsForMode*(mode: int): array[6, int32] =
  ## Resolves a raylib BlendMode to GL factors
  ## [srcRGB, dstRGB, srcAlpha, dstAlpha, eqRGB, eqAlpha], exactly as
  ## rlgl's rlSetBlendMode does (glBlendFunc applies to both channels).
  const
    ONE = 1'i32
    SRC_ALPHA = 0x0302'i32
    ONE_MINUS_SRC_ALPHA = 0x0303'i32
    DST_COLOR = 0x0306'i32
    ADD = 0x8006'i32
    SUBTRACT = 0x800A'i32
  case mode
  of BLEND_ADDITIVE.ord:
    [SRC_ALPHA, ONE, SRC_ALPHA, ONE, ADD, ADD]
  of BLEND_MULTIPLIED.ord:
    [DST_COLOR, ONE_MINUS_SRC_ALPHA, DST_COLOR, ONE_MINUS_SRC_ALPHA,
     ADD, ADD]
  of BLEND_ADD_COLORS.ord:
    [ONE, ONE, ONE, ONE, ADD, ADD]
  of BLEND_SUBTRACT_COLORS.ord:
    [ONE, ONE, ONE, ONE, SUBTRACT, SUBTRACT]
  of BLEND_ALPHA_PREMULTIPLY.ord:
    [ONE, ONE_MINUS_SRC_ALPHA, ONE, ONE_MINUS_SRC_ALPHA, ADD, ADD]
  of BLEND_CUSTOM.ord:
    [customBlendSingle[0], customBlendSingle[1], customBlendSingle[0],
     customBlendSingle[1], customBlendSingle[2], customBlendSingle[2]]
  of BLEND_CUSTOM_SEPARATE.ord:
    customBlendSeparate
  else: # BLEND_ALPHA
    [SRC_ALPHA, ONE_MINUS_SRC_ALPHA, SRC_ALPHA, ONE_MINUS_SRC_ALPHA,
     ADD, ADD]

proc glBlendFactor(f: int32): GPUBlendFactor =
  case f
  of 0: GPU_BLENDFACTOR_ZERO
  of 1: GPU_BLENDFACTOR_ONE
  of 0x0300: GPU_BLENDFACTOR_SRC_COLOR
  of 0x0301: GPU_BLENDFACTOR_ONE_MINUS_SRC_COLOR
  of 0x0302: GPU_BLENDFACTOR_SRC_ALPHA
  of 0x0303: GPU_BLENDFACTOR_ONE_MINUS_SRC_ALPHA
  of 0x0304: GPU_BLENDFACTOR_DST_ALPHA
  of 0x0305: GPU_BLENDFACTOR_ONE_MINUS_DST_ALPHA
  of 0x0306: GPU_BLENDFACTOR_DST_COLOR
  of 0x0307: GPU_BLENDFACTOR_ONE_MINUS_DST_COLOR
  of 0x0308: GPU_BLENDFACTOR_SRC_ALPHA_SATURATE
  of 0x8001, 0x8003: GPU_BLENDFACTOR_CONSTANT_COLOR
  of 0x8002, 0x8004: GPU_BLENDFACTOR_ONE_MINUS_CONSTANT_COLOR
  else:
    logMsg("unknown GL blend factor " & $f & "; using ONE")
    GPU_BLENDFACTOR_ONE

proc glBlendOp(eq: int32): GPUBlendOp =
  case eq
  of 0x8006: GPU_BLENDOP_ADD
  of 0x8007: GPU_BLENDOP_MIN
  of 0x8008: GPU_BLENDOP_MAX
  of 0x800A: GPU_BLENDOP_SUBTRACT
  of 0x800B: GPU_BLENDOP_REVERSE_SUBTRACT
  else:
    logMsg("unknown GL blend equation " & $eq & "; using ADD")
    GPU_BLENDOP_ADD

proc setCustomBlendFactors*(srcFactor, dstFactor, equation: int) =
  ## Backend hook for rlSetBlendFactors (BLEND_CUSTOM).
  customBlendSingle = [srcFactor.int32, dstFactor.int32, equation.int32]

proc setCustomBlendFactorsSeparate*(srcRGB, dstRGB, srcAlpha, dstAlpha,
                                    eqRGB, eqAlpha: int) =
  ## Backend hook for rlSetBlendFactorsSeparate (BLEND_CUSTOM_SEPARATE).
  customBlendSeparate = [srcRGB.int32, dstRGB.int32, srcAlpha.int32, dstAlpha.int32, eqRGB.int32, eqAlpha.int32]

proc pipelineFor(cmd: DrawCmd, seg: Segment): GPUGraphicsPipeline =
  let shaderId = if cmd.shader != nil: cmd.shader.id else: 0'u32
  # Declare exactly the attribute locations the vertex shader
  # inputs (the default VS inputs 0, 1, 2). Declaring locations a
  # shader does not consume is legal on Vulkan but not everywhere
  # SDL_GPU runs, and the mask keeps pipelines honest per shader.
  let variantShader = if cmd.staticBuf != nil and cmd.shader != nil:
                        cmd.shader.variants[cmd.variant].shader
                      else: nil
  let attribMask = if cmd.staticBuf != nil and variantShader != nil:
                     cmd.shader.variants[cmd.variant].attribMask
                   elif cmd.staticBuf != nil:
                     # Embedded default VS family (default
                     # material, or fragment-only passthrough):
                     # color, uv, modelPos, normal, plus bone
                     # ids/weights when skinned and the instance
                     # columns when instanced.
                     0b110110'u32 or
                       (if cmd.variant >= SV_SKINNED:
                          0b110000000'u32 else: 0'u32) or
                       (if cmd.instanceCount > 0:
                          0b1111'u32 shl 9 else: 0'u32) or
                       (if cmd.instanceColor:
                          1'u32 shl 13 else: 0'u32)
                   elif cmd.shader != nil and
                      cmd.shader.vertShader != nil and
                      cmd.shader.attribMask != 0:
                     cmd.shader.attribMask
                   else: 0b111'u32
  # Packed integer key (see PipelineKey): no string per draw.
  # cullMode is normalized the way pipeline creation reads it
  # (1 = front, 2 = back, anything else = none).
  let cull = if cmd.cullMode in {1, 2}: cmd.cullMode else: 0
  var packed = cmd.prim.ord.uint64 or
    (cmd.texKind.ord.uint64 shl 2) or
    ((if cmd.depthTest: 1'u64 else: 0) shl 4) or
    ((if cmd.depthWrite: 1'u64 else: 0) shl 5) or
    (cull.uint64 shl 6) or
    (cmd.colorMask.uint64 shl 8) or
    ((seg.targetFormat.ord.uint64 and 0xFF) shl 16) or
    ((seg.targetSamples.ord.uint64 and 0x7) shl 24) or
    ((if cmd.staticBuf != nil: 1'u64 else: 0) shl 27) or
    ((if cmd.staticFull: 1'u64 else: 0) shl 28) or
    ((if cmd.slim: 1'u64 else: 0) shl 29) or
    ((if cmd.instanceCount > 0: 1'u64 else: 0) shl 30) or
    (cmd.variant.uint64 shl 31) or
    ((if cmd.noBlend: 1'u64 else: 0) shl 33) or
    ((if cmd.instanceColor: 1'u64 else: 0) shl 34) or
    ((if cmd.quadInst: 1'u64 else: 0) shl 35)
  var blendKey: array[6, int32]
  for i in 0 ..< 6: blendKey[i] = cmd.blendFactors[i].int32
  let key: PipelineKey = (packed: packed, shaderId: shaderId,
                          attribMask: attribMask, blend: blendKey)
  if lastPipelineValid and key == lastPipelineKey:
    return lastPipeline
  if key in pipelines:
    result = pipelines[key]
    lastPipelineKey = key; lastPipeline = result
    lastPipelineValid = true
    return result
  let isStatic = cmd.staticBuf != nil
  let instanced = isStatic and cmd.instanceCount > 0
  var bufDescs: array[2, GPUVertexBufferDescription]
  bufDescs[0] = GPUVertexBufferDescription(slot: 0,
    pitch: (if cmd.quadInst: 8
            elif cmd.staticFull: sizeof(StaticVertFull)
            elif isStatic: sizeof(StaticVert)
            elif cmd.slim: sizeof(SlimVert)
            else: sizeof(Vert)).uint32,
    inputRate: GPU_VERTEXINPUTRATE_VERTEX)
  bufDescs[1] = GPUVertexBufferDescription(slot: 1,
    pitch: (if cmd.quadInst: sizeof(QuadInst)
            else: sizeof(InstanceData)).uint32,
    inputRate: GPU_VERTEXINPUTRATE_INSTANCE)
  var attrs: seq[GPUVertexAttribute]
  if isStatic:
    # StaticVert/StaticVertFull layouts (see the types): declare
    # exactly the locations the vertex shader inputs. Locations
    # 1/2/4/5 sit at the same offsets in both layouts; 3/6/7/8
    # exist only in the full one.
    const staticAttrs: array[9, tuple[fmt: GPUVertexElementFormat,
                                      off: uint32]] = [
      (GPU_VERTEXELEMENTFORMAT_FLOAT4, 0'u32),      # 0 unused
      (GPU_VERTEXELEMENTFORMAT_UBYTE4_NORM, 24'u32), # 1 color
      (GPU_VERTEXELEMENTFORMAT_FLOAT2, 16'u32),     # 2 uv
      (GPU_VERTEXELEMENTFORMAT_FLOAT2, 32'u32),     # 3 uv2
      (GPU_VERTEXELEMENTFORMAT_FLOAT3, 0'u32),      # 4 modelPos
      (GPU_VERTEXELEMENTFORMAT_BYTE4_NORM, 12'u32), # 5 normal
      (GPU_VERTEXELEMENTFORMAT_BYTE4_NORM, 28'u32), # 6 tangent
      (GPU_VERTEXELEMENTFORMAT_UBYTE4_NORM, 40'u32),# 7 bone ids
      (GPU_VERTEXELEMENTFORMAT_UBYTE4_NORM, 44'u32)]# 8 bone weights
    for loc in 1 .. 8:
      if (attribMask and (1'u32 shl loc)) != 0:
        attrs.add GPUVertexAttribute(location: loc.uint32,
          bufferSlot: 0, format: staticAttrs[loc].fmt,
          offset: staticAttrs[loc].off)
    # Instance transform columns (locations 9..12) live in the
    # instance-rate buffer at slot 1, 80 bytes per instance.
    for loc in 9 .. 13:
      if (attribMask and (1'u32 shl loc)) != 0:
        attrs.add GPUVertexAttribute(location: loc.uint32,
          bufferSlot: 1, format: GPU_VERTEXELEMENTFORMAT_FLOAT4,
          offset: ((loc - 9) * 16).uint32)
  elif cmd.quadInst:
    attrs.add GPUVertexAttribute(location: 0, bufferSlot: 0,
      format: GPU_VERTEXELEMENTFORMAT_FLOAT2, offset: 0)
    attrs.add GPUVertexAttribute(location: 1, bufferSlot: 1,
      format: GPU_VERTEXELEMENTFORMAT_FLOAT4, offset: 0)
    attrs.add GPUVertexAttribute(location: 2, bufferSlot: 1,
      format: GPU_VERTEXELEMENTFORMAT_FLOAT4, offset: 16)
    attrs.add GPUVertexAttribute(location: 3, bufferSlot: 1,
      format: GPU_VERTEXELEMENTFORMAT_UBYTE4_NORM, offset: 32)
    attrs.add GPUVertexAttribute(location: 4, bufferSlot: 1,
      format: GPU_VERTEXELEMENTFORMAT_FLOAT4, offset: 48)
  elif cmd.slim:
    # SlimVert layout: position float2 @0, uv float2 @8,
    # color unorm8x4 @16 (locations 0/1/2, as the slim VS inputs).
    attrs.add GPUVertexAttribute(location: 0, bufferSlot: 0,
      format: GPU_VERTEXELEMENTFORMAT_FLOAT2, offset: 0)
    attrs.add GPUVertexAttribute(location: 1, bufferSlot: 0,
      format: GPU_VERTEXELEMENTFORMAT_UBYTE4_NORM, offset: 16)
    attrs.add GPUVertexAttribute(location: 2, bufferSlot: 0,
      format: GPU_VERTEXELEMENTFORMAT_FLOAT2, offset: 8)
  else:
    const attrOffsets: array[13, int] = [0, 4, 8, 10, 12, 16, 20, 24,
                                         28, 32, 36, 40, 44]
    for loc in 0 .. 12:
      if (attribMask and (1'u32 shl loc)) != 0:
        attrs.add GPUVertexAttribute(location: loc.uint32,
          bufferSlot: 0,
          format: if loc in {2, 3}: GPU_VERTEXELEMENTFORMAT_FLOAT2
                  else: GPU_VERTEXELEMENTFORMAT_FLOAT4,
          offset: (attrOffsets[loc] * sizeof(cfloat)).uint32)
  var colorDesc = GPUColorTargetDescription(format: seg.targetFormat)
  let bf = cmd.blendFactors
  colorDesc.blendState = GPUColorTargetBlendState(
    enableBlend: not cmd.noBlend,
    srcColorBlendfactor: glBlendFactor(bf[0]),
    dstColorBlendfactor: glBlendFactor(bf[1]),
    colorBlendOp: glBlendOp(bf[4]),
    srcAlphaBlendfactor: glBlendFactor(bf[2]),
    dstAlphaBlendfactor: glBlendFactor(bf[3]),
    alphaBlendOp: glBlendOp(bf[5]),
    colorWriteMask: cmd.colorMask,
    enableColorWriteMask: cmd.colorMask != 0xF)
  var info: GPUGraphicsPipelineCreateInfo
  info.vertexShader = cast[ptr GPUShader](
    if variantShader != nil:
      variantShader
    elif cmd.staticBuf != nil:
      # Embedded default VS family; fragment-only custom shaders
      # get the same variant with params.x = 0 (passthrough: raw
      # vertex color/uv, no CPU lighting).
      cast[pointer](shaderStaticVert[cmd.variant])
    elif cmd.quadInst:
      cast[pointer](shaderQuadVert)
    elif cmd.slim:
      cast[pointer](shaderSlimVert)
    elif cmd.shader != nil and cmd.shader.vertShader != nil:
      cmd.shader.vertShader
    else:
      cast[pointer](shaderVert))
  info.fragmentShader = cast[ptr GPUShader](
    if cmd.quadInst:
      cast[pointer](shaderQuadFrag)
    elif cmd.shader != nil and cmd.shader.fragShader != nil:
      cmd.shader.fragShader
    else:
      cast[pointer](case cmd.texKind
        of tkNone: shaderColor
        of tkColor: shaderTex
        of tkAlpha: shaderAlpha))
  info.vertexInputState = GPUVertexInputState(
    vertexBufferDescriptions:
      cast[ptr UncheckedArray[GPUVertexBufferDescription]](
        addr bufDescs[0]),
    numVertexBuffers: if instanced or cmd.quadInst: 2'u32 else: 1'u32,
    vertexAttributes:
      cast[ptr UncheckedArray[GPUVertexAttribute]](addr attrs[0]),
    numVertexAttributes: attrs.len.uint32)
  info.primitiveType = if cmd.prim == pkTri:
      GPU_PRIMITIVETYPE_TRIANGLELIST else: GPU_PRIMITIVETYPE_LINELIST
  # Fill mode stays FILL: wireframe/point mode are emulated with
  # lines/quads by rlgl.nim, because SDL_GPU's GPU_FILLMODE_LINE
  # needs Vulkan's fillModeNonSolid feature, which is not present
  # on every device rayndl targets (pipeline creation would fail).
  # Front face: verified empirically (tests/test_rlgl.nim) that a
  # counter-clockwise triangle in rayndl's +Y-up clip space is
  # also counter-clockwise in SDL_GPU framebuffer coordinates, so
  # OpenGL's default front face applies unchanged.
  info.rasterizerState = GPURasterizerState(fillMode: GPU_FILLMODE_FILL,
    cullMode: (case cmd.cullMode
      of 1: GPU_CULLMODE_FRONT
      of 2: GPU_CULLMODE_BACK
      else: GPU_CULLMODE_NONE),
    frontFace: GPU_FRONTFACE_COUNTER_CLOCKWISE, enableDepthClip: true)
  info.multisampleState.sampleCount = seg.targetSamples
  info.depthStencilState = GPUDepthStencilState(
    compareOp: GPU_COMPAREOP_LESS_OR_EQUAL,
    enableDepthTest: cmd.depthTest, enableDepthWrite: cmd.depthWrite)
  info.targetInfo = GPUGraphicsPipelineTargetInfo(
    colorTargetDescriptions:
      cast[ptr UncheckedArray[GPUColorTargetDescription]](addr colorDesc),
    numColorTargets: 1, depthStencilFormat: depthFormat,
    hasDepthStencilTarget: true)
  result = createGPUGraphicsPipeline(device, addr info)
  if result == nil:
    logMsg("pipeline failed (packed key " & $key.packed &
           ", shader " & $key.shaderId & "): " & $getError())
    discard fatal("SDL_CreateGPUGraphicsPipeline")
  pipelines[key] = result
  lastPipelineKey = key; lastPipeline = result
  lastPipelineValid = true

# The bindings type GPUSampler as an object (it should be a pointer); we
# declare our own pointer versions, as in the 3d-nim-sdl-vulkan-test project.
when defined(emscripten):
  proc createSamplerPtr(device: GPUDevice,
                        info: ptr GPUSamplerCreateInfo): pointer
    {.importc: "SDL_CreateGPUSampler", cdecl.}
  proc releaseSamplerPtr(device: GPUDevice, sampler: pointer)
    {.importc: "SDL_ReleaseGPUSampler", cdecl.}
else:
  proc createSamplerPtr(device: GPUDevice,
                        info: ptr GPUSamplerCreateInfo): pointer
    {.importc: "SDL_CreateGPUSampler", cdecl, dynlib: LibName.}
  proc releaseSamplerPtr(device: GPUDevice, sampler: pointer)
    {.importc: "SDL_ReleaseGPUSampler", cdecl, dynlib: LibName.}

var samplerAnisoProbed, samplerAnisoSupported: bool
proc samplerFor*(filter, wrap: int): pointer =
  ## Cached sampler for a raylib filter/wrap pair (shapes/text/VR
  ## and id-resolved textures; textures.nim has its own cache).
  ## maxLod is 32 for trilinear/anisotropic modes and 0 for
  ## point/bilinear: SDL_GPU defaults maxLod to 0, which clamps
  ## every sample to the base mip level and makes generated or
  ## baked mip chains dead weight. Anisotropic modes degrade to
  ## trilinear while the device was created without the anisotropy
  ## feature (SDL asserts instead of failing on such a device).
  # Packed integer key + 1-entry cache (called per texture draw).
  let key = (filter.int64 shl 32) or (wrap.int64 and 0xFFFFFFFF'i64)
  if lastSamplerValid and key == lastSamplerKey:
    return lastSampler
  if key in samplers:
    result = samplers[key]
    lastSamplerKey = key; lastSampler = result
    lastSamplerValid = true
    return result
  var f = filter
  if f >= TEXTURE_FILTER_ANISOTROPIC_4X.ord:
    if not samplerAnisoProbed and ready:
      samplerAnisoProbed = true
      samplerAnisoSupported = getBooleanProperty(
        getGPUDeviceProperties(device),
        "SDL.gpu.device.feature.anisotropy", false)
    if not samplerAnisoSupported:
      f = TEXTURE_FILTER_TRILINEAR.ord
  let lin = f != TEXTURE_FILTER_POINT.ord
  let addrMode = case wrap
    of TEXTURE_WRAP_CLAMP.ord: GPU_SAMPLERADDRESSMODE_CLAMP_TO_EDGE
    of TEXTURE_WRAP_MIRROR_REPEAT.ord, TEXTURE_WRAP_MIRROR_CLAMP.ord:
      GPU_SAMPLERADDRESSMODE_MIRRORED_REPEAT
    else: GPU_SAMPLERADDRESSMODE_REPEAT
  let aniso = samplerAnisoSupported and
              f >= TEXTURE_FILTER_ANISOTROPIC_4X.ord
  var info = GPUSamplerCreateInfo(
    minFilter: if lin: GPU_FILTER_LINEAR else: GPU_FILTER_NEAREST,
    magFilter: if lin: GPU_FILTER_LINEAR else: GPU_FILTER_NEAREST,
    mipmapMode: if f >= TEXTURE_FILTER_TRILINEAR.ord:
        GPU_SAMPLERMIPMAPMODE_LINEAR else: GPU_SAMPLERMIPMAPMODE_NEAREST,
    addressModeU: addrMode, addressModeV: addrMode,
    addressModeW: addrMode,
    maxAnisotropy: (if aniso:
        case f
        of TEXTURE_FILTER_ANISOTROPIC_4X.ord: 4.0'f32
        of TEXTURE_FILTER_ANISOTROPIC_8X.ord: 8.0'f32
        else: 16.0'f32
      else: 1.0'f32),
    minLod: 0,
    maxLod: if f >= TEXTURE_FILTER_TRILINEAR.ord: 32.0'f32
            else: 0.0'f32,
    enableAnisotropy: aniso)
  # Anisotropy was disabled at device creation (optional feature);
  # requesting it in the sampler may fail on some drivers: retry without.
  var s = createSamplerPtr(device, addr info)
  if s == nil and info.enableAnisotropy:
    info.enableAnisotropy = false
    info.maxAnisotropy = 1
    s = createSamplerPtr(device, addr info)
  result = s
  samplers[key] = result
  lastSamplerKey = key; lastSampler = result
  lastSamplerValid = true

# ------------------------------------------------------------ GPU textures
proc createGpuTexture*(w, h: int, format: GPUTextureFormat,
                       usage: uint32, samples: GPUSampleCount =
                         GPU_SAMPLECOUNT_1,
                       levels: uint32 = 1): GPUTexture =
  var info = GPUTextureCreateInfo(type: GPU_TEXTURETYPE_2D, format: format,
    usage: usage, width: w.uint32, height: h.uint32, layerCountOrDepth: 1,
    numLevels: levels, sampleCount: samples)
  result = createGPUTexture(device, addr info)
  if result == nil:
    logMsg("GPU texture creation failed: " & $w & "x" & $h &
      " format=" & $format.ord & " usage=" & $usage &
      " samples=" & $samples.ord & " levels=" & $levels &
      ": " & $getError())

proc uploadPixels*(tex: GPUTexture, pixels: pointer, w, h, bpp: int) =
  let size = (w * h * bpp).uint32
  var tbInfo = GPUTransferBufferCreateInfo(
    usage: GPU_TRANSFERBUFFERUSAGE_UPLOAD, size: size)
  let tb = createGPUTransferBuffer(device, addr tbInfo)
  let mapped = mapGPUTransferBuffer(device, tb, false)
  copyMem(mapped, pixels, size.int)
  unmapGPUTransferBuffer(device, tb)
  let c = acquireGPUCommandBuffer(device)
  let copy = beginGPUCopyPass(c)
  var src = GPUTextureTransferInfo(
    transferBuffer: cast[ptr GPUTransferBuffer](tb),
    pixelsPerRow: w.uint32, rowsPerLayer: h.uint32)
  var dst = GPUTextureRegion(texture: cast[ptr GPUTexture](tex),
    w: w.uint32, h: h.uint32, d: 1)
  uploadToGPUTexture(copy, addr src, addr dst, false)
  endGPUCopyPass(copy)
  discard submitGPUCommandBuffer(c)
  releaseGPUTransferBuffer(device, tb)

# ------------------------------------------------------- static meshes
proc queueGpuAction*(action: GpuAction) # forward (below)

proc uploadGpuBuffer(data: pointer, size: uint32,
                     usage: uint32): GPUBuffer =
  ## Create a GPU buffer and upload `size` bytes into it, in frame
  ## order when a frame is being recorded (the copy runs inside
  ## the frame command buffer, before the segment that draws from
  ## the buffer), immediately otherwise. Nil on failure.
  var bInfo = GPUBufferCreateInfo(usage: usage, size: size)
  result = createGPUBuffer(device, addr bInfo)
  if result == nil:
    logMsg("GPU buffer failed: " & $getError())
    return nil
  var tInfo = GPUTransferBufferCreateInfo(
    usage: GPU_TRANSFERBUFFERUSAGE_UPLOAD, size: size)
  let tb = createGPUTransferBuffer(device, addr tInfo)
  if tb == nil:
    logMsg("GPU transfer buffer failed: " & $getError())
    releaseGPUBuffer(device, result)
    return nil
  let mapped = mapGPUTransferBuffer(device, tb, false)
  copyMem(mapped, data, size.int)
  unmapGPUTransferBuffer(device, tb)
  if inFrame:
    let tbPtr = cast[pointer](tb)
    let bufPtr = cast[pointer](result)
    queueGpuAction(proc(cmdBuf: GPUCommandBuffer) =
      let copy = beginGPUCopyPass(cmdBuf)
      var src = GPUTransferBufferLocation(
        transferBuffer: cast[ptr GPUTransferBuffer](tbPtr))
      var dst = GPUBufferRegion(
        buffer: cast[ptr GPUBuffer](bufPtr), size: size)
      uploadToGPUBuffer(copy, addr src, addr dst, false)
      endGPUCopyPass(copy)
      releaseGPUTransferBuffer(device,
        cast[GPUTransferBuffer](tbPtr)))
  else:
    let c = acquireGPUCommandBuffer(device)
    let copy = beginGPUCopyPass(c)
    var src = GPUTransferBufferLocation(
      transferBuffer: cast[ptr GPUTransferBuffer](tb))
    var dst = GPUBufferRegion(buffer: cast[ptr GPUBuffer](result),
                              size: size)
    uploadToGPUBuffer(copy, addr src, addr dst, false)
    endGPUCopyPass(copy)
    discard submitGPUCommandBuffer(c)
    releaseGPUTransferBuffer(device, tb)

proc uploadStaticMesh*(vaoId: uint32, verts: seq[StaticVert],
                       indexData: pointer, indexCount: int,
                       index32: bool): bool =
  ## Create (or replace) the persistent GPU buffers for a static
  ## mesh (UploadMesh): slim 32-byte indexed vertices (StaticVert)
  ## plus a uint16/uint32 index buffer. Uploaded once; DrawMesh
  ## then draws indexed straight from them with an MVP uniform,
  ## no per-frame CPU expansion or upload. Returns false when the
  ## device is not up yet (caller retries lazily at first draw)
  ## or the mesh is empty (caller keeps the CPU batch path).
  if not ready or device == nil or vaoId == 0 or verts.len == 0 or
     indexData == nil or indexCount <= 0:
    return false
  let vertBytes = (verts.len * sizeof(StaticVert)).uint32
  let indexBytes = (indexCount * (if index32: 4 else: 2)).uint32
  let buf = uploadGpuBuffer(unsafeAddr verts[0], vertBytes,
                            GPU_BUFFERUSAGE_VERTEX.uint32)
  if buf == nil: return false
  let indexBuf = uploadGpuBuffer(indexData, indexBytes,
                                 GPU_BUFFERUSAGE_INDEX.uint32)
  if indexBuf == nil:
    # The vertex upload may already be queued in this frame; the
    # deferred release keeps that copy pass valid.
    pendingStaticRelease.add cast[pointer](buf)
    return false
  var kept: StaticMeshBuffer
  if vaoId in staticBuffers:
    # Replacing (UpdateMeshBuffer): deferred draws may still
    # reference the old buffers; free them after the frame submits.
    # The full-layout buffers survive a basic replace (the caller
    # repacks them separately when the mesh data changed).
    kept = staticBuffers[vaoId]
    if kept.buf != nil: pendingStaticRelease.add kept.buf
    if kept.indexBuf != nil: pendingStaticRelease.add kept.indexBuf
  staticBuffers[vaoId] = StaticMeshBuffer(
    buf: cast[pointer](buf), indexBuf: cast[pointer](indexBuf),
    indexCount: indexCount, index32: index32,
    vertexCount: verts.len,
    bytes: vertBytes.int + indexBytes.int,
    fullBuf: kept.fullBuf, fullIndexBuf: kept.fullIndexBuf,
    fullIndexCount: kept.fullIndexCount,
    fullIndex32: kept.fullIndex32,
    fullVertexCount: kept.fullVertexCount,
    fullBytes: kept.fullBytes)
  staticUploadBytesTotal += vertBytes.int + indexBytes.int
  true

proc uploadStaticMeshFull*(vaoId: uint32, verts: seq[StaticVertFull],
                           indexData: pointer, indexCount: int,
                           index32: bool): bool =
  ## Create (or replace) the full-layout persistent buffers of a
  ## static mesh (48-byte StaticVertFull), uploaded lazily on the
  ## first custom-shader draw whose attributes need them and
  ## repacked by UpdateMeshBuffer. The basic buffers are kept.
  if not ready or device == nil or vaoId == 0 or verts.len == 0 or
     indexData == nil or indexCount <= 0:
    return false
  let vertBytes = (verts.len * sizeof(StaticVertFull)).uint32
  let indexBytes = (indexCount * (if index32: 4 else: 2)).uint32
  let buf = uploadGpuBuffer(unsafeAddr verts[0], vertBytes,
                            GPU_BUFFERUSAGE_VERTEX.uint32)
  if buf == nil: return false
  let indexBuf = uploadGpuBuffer(indexData, indexBytes,
                                 GPU_BUFFERUSAGE_INDEX.uint32)
  if indexBuf == nil:
    pendingStaticRelease.add cast[pointer](buf)
    return false
  var sb = if vaoId in staticBuffers: staticBuffers[vaoId]
           else: StaticMeshBuffer()
  if sb.fullBuf != nil: pendingStaticRelease.add sb.fullBuf
  if sb.fullIndexBuf != nil:
    pendingStaticRelease.add sb.fullIndexBuf
  sb.fullBuf = cast[pointer](buf)
  sb.fullIndexBuf = cast[pointer](indexBuf)
  sb.fullIndexCount = indexCount
  sb.fullIndex32 = index32
  sb.fullVertexCount = verts.len
  sb.fullBytes = vertBytes.int + indexBytes.int
  staticBuffers[vaoId] = sb
  staticUploadBytesTotal += vertBytes.int + indexBytes.int
  true

proc staticMeshBuffer*(vaoId: uint32): StaticMeshBuffer =
  ## Persistent buffers for a mesh vaoId, or a zero value (buf nil).
  if vaoId in staticBuffers: staticBuffers[vaoId]
  else: StaticMeshBuffer()

proc releaseStaticMesh*(vaoId: uint32) =
  if vaoId in staticBuffers:
    let sb = staticBuffers[vaoId]
    if sb.buf != nil: pendingStaticRelease.add sb.buf
    if sb.indexBuf != nil: pendingStaticRelease.add sb.indexBuf
    if sb.fullBuf != nil: pendingStaticRelease.add sb.fullBuf
    if sb.fullIndexBuf != nil:
      pendingStaticRelease.add sb.fullIndexBuf
    staticBuffers.del(vaoId)

proc flushPendingStaticRelease() =
  if device != nil:
    for buf in pendingStaticRelease:
      releaseGPUBuffer(device, cast[GPUBuffer](buf))
  pendingStaticRelease.setLen(0)

proc downloadPixels*(tex: GPUTexture, w, h: int): seq[uint8] =
  ## Synchronous download (outside the frame, or after submit+fence).
  let size = (w * h * 4).uint32
  var tbInfo = GPUTransferBufferCreateInfo(
    usage: GPU_TRANSFERBUFFERUSAGE_DOWNLOAD, size: size)
  let tb = createGPUTransferBuffer(device, addr tbInfo)
  let c = acquireGPUCommandBuffer(device)
  let copy = beginGPUCopyPass(c)
  var src = GPUTextureRegion(texture: cast[ptr GPUTexture](tex),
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
  copyMem(addr result[0], mapped, size.int)
  unmapGPUTransferBuffer(device, tb)
  releaseGPUTransferBuffer(device, tb)

# -------------------------------------------------------------------- init
proc createDevice(forced: string): GPUDevice =
  let props = createProperties()
  for (name, value) in [
      (PROP_GPU_DEVICE_CREATE_SHADERS_SPIRV_BOOLEAN, true),
      (PROP_GPU_DEVICE_CREATE_SHADERS_DXIL_BOOLEAN, true),
      (PROP_GPU_DEVICE_CREATE_SHADERS_MSL_BOOLEAN, true),
      (PropShadersWgsl, true),
      # SDL's properties API defaults debug mode to true; on the
      # WebGPU backend that turns every uncaptured validation
      # error into an SDL_assert_release abort in the browser.
      # Release library: debug/validation off unless a future
      # opt-in flag says otherwise.
      (PROP_GPU_DEVICE_CREATE_DEBUGMODE_BOOLEAN, false),
      (PROP_GPU_DEVICE_CREATE_VERBOSE_BOOLEAN, true),
      (PROP_GPU_DEVICE_CREATE_FEATURE_CLIP_DISTANCE_BOOLEAN, false),
      (PROP_GPU_DEVICE_CREATE_FEATURE_DEPTH_CLAMPING_BOOLEAN, false),
      (PROP_GPU_DEVICE_CREATE_FEATURE_ANISOTROPY_BOOLEAN, false),
      (PROP_GPU_DEVICE_CREATE_FEATURE_INDIRECT_DRAW_FIRST_INSTANCE_BOOLEAN,
       false)]:
    discard setBooleanProperty(props, name, value)
  if forced.len > 0:
    discard setStringProperty(props, PROP_GPU_DEVICE_CREATE_NAME_STRING,
                              forced.cstring)
  result = createGPUDeviceWithProperties(props)
  destroyProperties(props)

proc initBackend*(width, height: int, title: string): bool =
  appTitle = title
  reqW = width; reqH = height
  screenW = width; screenH = height
  discard setHint(HINT_TOUCH_MOUSE_EVENTS, "0")
  discard setHint(HINT_MOUSE_TOUCH_EVENTS, "0")
  # Never auto-show the on-screen keyboard: SDL's default ("auto")
  # shows it from SDL_StartTextInput whenever no physical keyboard
  # is attached, which popped the virtual keyboard open as soon as
  # the Android app started. Normal priority, so an explicit
  # SDL_ENABLE_SCREEN_KEYBOARD environment variable still wins.
  # ShowMobileKeyboard() (mobile.nim) overrides this on demand.
  discard setHint(HINT_ENABLE_SCREEN_KEYBOARD, "0")
  if not sdl3.init(INIT_VIDEO or INIT_GAMEPAD):
    return fatal("SDL_Init")
  openLog()
  logMsg("InitWindow " & $width & "x" & $height & " \"" & title & "\"")
  var flags: WindowFlags = 0
  if (configFlags and FLAG_FULLSCREEN_MODE.ord.uint32) != 0 or
     (configFlags and FLAG_BORDERLESS_WINDOWED_MODE.ord.uint32) != 0:
    flags = flags or WINDOW_FULLSCREEN
  if (configFlags and FLAG_WINDOW_RESIZABLE.ord.uint32) != 0:
    flags = flags or WINDOW_RESIZABLE
  if (configFlags and FLAG_WINDOW_UNDECORATED.ord.uint32) != 0:
    flags = flags or WINDOW_BORDERLESS
  if (configFlags and FLAG_WINDOW_HIDDEN.ord.uint32) != 0:
    flags = flags or WINDOW_HIDDEN
  if (configFlags and FLAG_WINDOW_MINIMIZED.ord.uint32) != 0:
    flags = flags or WINDOW_MINIMIZED
  if (configFlags and FLAG_WINDOW_MAXIMIZED.ord.uint32) != 0:
    flags = flags or WINDOW_MAXIMIZED
  if (configFlags and FLAG_WINDOW_UNFOCUSED.ord.uint32) != 0:
    flags = flags or WINDOW_NOT_FOCUSABLE
  if (configFlags and FLAG_WINDOW_TOPMOST.ord.uint32) != 0:
    flags = flags or WINDOW_ALWAYS_ON_TOP
  if (configFlags and FLAG_WINDOW_TRANSPARENT.ord.uint32) != 0:
    flags = flags or WINDOW_TRANSPARENT
  if (configFlags and FLAG_WINDOW_HIGHDPI.ord.uint32) != 0:
    flags = flags or WINDOW_HIGH_PIXEL_DENSITY
  when defined(macosx):
    flags = flags or WINDOW_METAL
  elif defined(emscripten):
    discard # WebGPU canvas: no Vulkan/Metal window flag, never WebGL
  elif not defined(android):
    flags = flags or WINDOW_VULKAN
  # Window BEFORE the device (lesson from earlier Android projects).
  sdlWindow = createWindow(title.cstring, width.cint, height.cint, flags)
  if sdlWindow == nil: return fatal("SDL_CreateWindow")
  let forced = when defined(macosx): "metal"
               elif defined(emscripten): "webgpu"
               else: "vulkan"
  device = createDevice(forced)
  if device == nil and not defined(emscripten):
    logMsg("forced driver \"" & forced & "\" failed (" & $getError() &
           "); trying SDL default")
    device = createDevice("")
  if device == nil: return fatal("SDL_CreateGPUDevice")
  driverName = $getGPUDeviceDriver(device)
  logMsg("SDL_GPU driver: " & driverName &
         " (video: " & $getCurrentVideoDriver() & ")")
  if not claimWindowForGPUDevice(device, sdlWindow):
    return fatal("SDL_ClaimWindowForGPUDevice")
  if windowSupportsGPUPresentMode(device, sdlWindow, GPU_PRESENTMODE_MAILBOX):
    discard setGPUSwapchainParameters(device, sdlWindow,
      GPU_SWAPCHAINCOMPOSITION_SDR, GPU_PRESENTMODE_MAILBOX)
    presentName = "MAILBOX"
  else:
    presentName = "VSYNC"
  logMsg("present mode: " & presentName)
  swapFormat = getGPUSwapchainTextureFormat(device, sdlWindow)
  depthFormat = GPU_TEXTUREFORMAT_D32_FLOAT
  if not gpuTextureSupportsFormat(device, depthFormat, GPU_TEXTURETYPE_2D,
      GPU_TEXTUREUSAGE_DEPTH_STENCIL_TARGET.uint32):
    depthFormat = GPU_TEXTUREFORMAT_D24_UNORM
  if (configFlags and FLAG_MSAA_4X_HINT.ord.uint32) != 0 and
     gpuTextureSupportsSampleCount(device, swapFormat, GPU_SAMPLECOUNT_4) and
     gpuTextureSupportsSampleCount(device, depthFormat, GPU_SAMPLECOUNT_4):
    sampleCount = GPU_SAMPLECOUNT_4
  logMsg("MSAA: " & (if sampleCount == GPU_SAMPLECOUNT_4: "4x" else: "off") &
         ", swapchain format: " & $swapFormat)
  shaderVert = loadShader(0, GPU_SHADERSTAGE_VERTEX, 0)
  for v in 0 .. 3:
    shaderStaticVert[v] = loadShader(4 + v, GPU_SHADERSTAGE_VERTEX,
                                     0, 1)
  shaderSlimVert = loadShader(8, GPU_SHADERSTAGE_VERTEX, 0)
  shaderQuadVert = loadShader(9, GPU_SHADERSTAGE_VERTEX, 0)
  shaderQuadFrag = loadShader(10, GPU_SHADERSTAGE_FRAGMENT, 1)
  shaderColor = loadShader(1, GPU_SHADERSTAGE_FRAGMENT, 0)
  shaderTex = loadShader(2, GPU_SHADERSTAGE_FRAGMENT, 1)
  shaderAlpha = loadShader(3, GPU_SHADERSTAGE_FRAGMENT, 1)
  if shaderVert == nil or shaderSlimVert == nil or
     shaderQuadVert == nil or shaderQuadFrag == nil or
     shaderColor == nil or shaderTex == nil or shaderAlpha == nil or
     shaderStaticVert[0] == nil or shaderStaticVert[1] == nil or
     shaderStaticVert[2] == nil or shaderStaticVert[3] == nil:
    return fatal("SDL_CreateGPUShader")
  dummyTex = createGpuTexture(1, 1, GPU_TEXTUREFORMAT_R8G8B8A8_UNORM,
                              GPU_TEXTUREUSAGE_SAMPLER.uint32)
  if dummyTex != nil:
    var white = [255'u8, 255, 255, 255]
    uploadPixels(dummyTex, addr white[0], 1, 1, 4)
  # A 2D dummy bound to a samplerCube (or no buffer bound to an
  # SSBO the shader declares) is a descriptor mismatch: some
  # drivers crash instead of returning a clean error, so unbound
  # cube samplers / storage blocks get real dummy resources.
  var cubeInfo = GPUTextureCreateInfo(type: GPU_TEXTURETYPE_CUBE,
    format: GPU_TEXTUREFORMAT_R8G8B8A8_UNORM,
    usage: GPU_TEXTUREUSAGE_SAMPLER.uint32, width: 1, height: 1,
    layerCountOrDepth: 6, numLevels: 1,
    sampleCount: GPU_SAMPLECOUNT_1)
  dummyCubeTex = createGPUTexture(device, addr cubeInfo)
  # Persistent unit quad for instanced 2D quads: 4 corners +
  # 6 uint16 indices, uploaded once.
  block:
    var corners = [0'f32, 0, 1, 0, 1, 1, 0, 1]
    var indices = [0'u16, 1, 2, 0, 2, 3]
    unitQuadBuffer = uploadGpuBuffer(addr corners[0],
      sizeof(corners).uint32, GPU_BUFFERUSAGE_VERTEX.uint32)
    unitQuadIndexBuffer = uploadGpuBuffer(addr indices[0],
      sizeof(indices).uint32, GPU_BUFFERUSAGE_INDEX.uint32)
  var bufInfo = GPUBufferCreateInfo(
    usage: GPU_BUFFERUSAGE_GRAPHICS_STORAGE_READ.uint32 or
           GPU_BUFFERUSAGE_COMPUTE_STORAGE_READ.uint32 or
           GPU_BUFFERUSAGE_COMPUTE_STORAGE_WRITE.uint32,
    size: 65536)
  dummyStorageBuf = createGPUBuffer(device, addr bufInfo)
  # Start text input so GetCharPressed() receives
  # SDL_EVENT_TEXT_INPUT on every platform (desktop physical
  # keyboard, mobile hardware keyboard, and the virtual keyboard
  # once shown). With the hint above at "0" this does NOT show the
  # on-screen keyboard; mobile.nim's ShowMobileKeyboard() is the
  # only path that does.
  discard startTextInput(sdlWindow)
  var w, h: cint
  discard getWindowSize(sdlWindow, w, h)
  if w > 0: screenW = w.int; screenH = h.int
  renderW = screenW; renderH = screenH
  startNS = getTicksNS()
  lastFrameNS = startNS
  ready = true
  shouldClose = false
  logMsg("init complete")
  true

proc shutdownBackend*() =
  if not ready: return
  discard waitForGPUIdle(device)
  for _, p in pipelines: releaseGPUGraphicsPipeline(device, p)
  pipelines.clear()
  lastPipelineValid = false; lastPipeline = nil
  for _, s in samplers:
    releaseSamplerPtr(device, s)
  samplers.clear()
  lastSamplerValid = false; lastSampler = nil
  if vertBuffer != nil: releaseGPUBuffer(device, vertBuffer)
  if vertTransfer != nil: releaseGPUTransferBuffer(device, vertTransfer)
  if slimVertBuffer != nil: releaseGPUBuffer(device, slimVertBuffer)
  if slimIndexBuffer != nil: releaseGPUBuffer(device, slimIndexBuffer)
  if slimVertTransfer != nil:
    releaseGPUTransferBuffer(device, slimVertTransfer)
  if slimIndexTransfer != nil:
    releaseGPUTransferBuffer(device, slimIndexTransfer)
  slimVertBuffer = nil; slimIndexBuffer = nil
  slimVertTransfer = nil; slimIndexTransfer = nil
  slimVertCapacity = 0; slimIndexCapacity = 0
  if quadInstBuffer != nil: releaseGPUBuffer(device, quadInstBuffer)
  if quadInstTransfer != nil:
    releaseGPUTransferBuffer(device, quadInstTransfer)
  if unitQuadBuffer != nil: releaseGPUBuffer(device, unitQuadBuffer)
  if unitQuadIndexBuffer != nil:
    releaseGPUBuffer(device, unitQuadIndexBuffer)
  quadInstBuffer = nil; quadInstTransfer = nil; quadInstCapacity = 0
  unitQuadBuffer = nil; unitQuadIndexBuffer = nil
  frameQuadInsts.setLen(0)
  if instanceBuffer != nil: releaseGPUBuffer(device, instanceBuffer)
  if instanceTransfer != nil:
    releaseGPUTransferBuffer(device, instanceTransfer)
  instanceBuffer = nil; instanceTransfer = nil
  instanceCapacity = 0
  frameInstances.setLen(0)
  vertBuffer = nil; vertTransfer = nil; vertCapacity = 0
  if sceneTex != nil: releaseGPUTexture(device, sceneTex); sceneTex = nil
  if sceneResolveTex != nil:
    releaseGPUTexture(device, sceneResolveTex); sceneResolveTex = nil
  if sceneDepthTex != nil:
    releaseGPUTexture(device, sceneDepthTex); sceneDepthTex = nil
  sceneW = 0; sceneH = 0; sceneActive = false
  if offscreenTex != nil: releaseGPUTexture(device, offscreenTex)
  if msaaTex != nil: releaseGPUTexture(device, msaaTex)
  if depthTex != nil: releaseGPUTexture(device, depthTex)
  if dummyTex != nil: releaseGPUTexture(device, dummyTex); dummyTex = nil
  if dummyCubeTex != nil:
    releaseGPUTexture(device, dummyCubeTex); dummyCubeTex = nil
  if dummyStorageBuf != nil:
    releaseGPUBuffer(device, dummyStorageBuf); dummyStorageBuf = nil
  shaderById.clear()
  externalTexSlots.setLen(0)
  boundStorageBuffers.clear()
  for _, sb in staticBuffers:
    if sb.buf != nil: releaseGPUBuffer(device, cast[GPUBuffer](sb.buf))
    if sb.indexBuf != nil:
      releaseGPUBuffer(device, cast[GPUBuffer](sb.indexBuf))
    if sb.fullBuf != nil:
      releaseGPUBuffer(device, cast[GPUBuffer](sb.fullBuf))
    if sb.fullIndexBuf != nil:
      releaseGPUBuffer(device, cast[GPUBuffer](sb.fullIndexBuf))
  staticBuffers.clear()
  flushPendingStaticRelease()
  releaseGPUShader(device, shaderVert)
  releaseGPUShader(device, shaderSlimVert)
  releaseGPUShader(device, shaderQuadVert)
  releaseGPUShader(device, shaderQuadFrag)
  for v in 0 .. 3:
    releaseGPUShader(device, shaderStaticVert[v])
  releaseGPUShader(device, shaderColor)
  releaseGPUShader(device, shaderTex)
  releaseGPUShader(device, shaderAlpha)
  activeShader = nil
  shaderStack.setLen(0)
  vrActive = false
  # SDL_StopTextInput only hides the virtual keyboard when the
  # screen-keyboard hint allows auto-showing, so flip it on first.
  discard setHintWithPriority(HINT_ENABLE_SCREEN_KEYBOARD, "1",
                              HINT_OVERRIDE)
  discard stopTextInput(sdlWindow)
  releaseWindowFromGPUDevice(device, sdlWindow)
  destroyWindow(sdlWindow)
  destroyGPUDevice(device)
  clearIdRegistries()
  sdl3.quit()
  ready = false
  logMsg("CloseWindow")

# --------------------------------------------------------------- transform
proc curTarget*(): Target =
  if targetStack.len > 0: targetStack[^1]
  else: Target(w: max(renderW, 1), h: max(renderH, 1),
               format: swapFormat, samples: sampleCount, isScreen: true)

proc toScreen*(p: Vector2): Vector2 =
  ## Applies the active Camera2D (if any): offset + zoom*R(rotation)*(p-target)
  if cam2dStack.len == 0: return p
  let c = cam2dStack[^1]
  let a = c.rotation * DEG2RAD
  let dx = p.x - c.target.x
  let dy = p.y - c.target.y
  let rx = cos(a) * dx - sin(a) * dy
  let ry = sin(a) * dx + cos(a) * dy
  vec2(c.offset.x + rx * c.zoom, c.offset.y + ry * c.zoom)

proc screenScale*(): float32 =
  ## 2D zoom scale factor (for thicknesses/radii in pixels).
  if cam2dStack.len == 0: 1.0'f32 else: abs(cam2dStack[^1].zoom)

proc clip2d*(screen: Vector2): array[4, float32] =
  let t = curTarget()
  [2.0'f32 * screen.x / t.w.float32 - 1.0'f32,
   1.0'f32 - 2.0'f32 * screen.y / t.h.float32, 0.0'f32, 1.0'f32]

# ------------------------------------------------------ 2D culling gate
# Draw paths call visible2d* BEFORE batchBegin with conservative
# bounds in 2D world coordinates. The gate transforms the bounds
# by the active Camera2D (toScreen: offset/rotation/zoom,
# including negative zoom) and tests the resulting AABB against
# the current target (screen or render texture) intersected
# with the active scissor — exactly the area the draw could
# paint. Only a provably-outside draw returns false; disabled
# culling, a custom shader (vertex displacement), VR, the
# render-scale scene, the lights shadow viewport and any
# non-finite input all draw. rlgl never calls the gate.
var culling2dSuppressDepth: int
  ## > 0 while a composite draw (aseprite frame/slice, SDF
  ## shape) already gated its whole bounds: inner gates pass
  ## without recounting, so one public draw counts once.

proc culling2dExcluded(): bool {.inline.} =
  not ready or activeShader != nil or vrActive or sceneActive or
    viewportOverrideOn or lightsOpaquePass

proc gate2dScreenAabb(loX, loY, hiX, hiY: float32,
                       extraMarginPx: float32,
                       countDrawn: bool): bool =
  ## Shared tail: test a target-pixel AABB and record counters.
  ## `countDrawn=false` is the composite precheck: a culled
  ## composite counts once, a visible one counts its parts.
  if culling2dSuppressDepth > 0:
    return true
  if culling2dExcluded() or not rlIs2DCullingEnabled():
    if countDrawn and ready: record2DCulling(true)
    return true
  let t = curTarget()
  let hasScissor = scissorStack.len > 0 and scissorStack[^1][2] >= 0
  let scissor = if hasScissor: scissorStack[^1]
                else: [0, 0, 0, 0]
  result = rectVisibleInTarget(
    rect(loX, loY, hiX - loX, hiY - loY), t.w, t.h, scissor,
    hasScissor, rlGet2DCullingMargin() + max(extraMarginPx, 0.0'f32))
  if not result or countDrawn:
    record2DCulling(result)

proc visible2d*(bounds: Rectangle,
                extraMarginPx: float32 = 0): bool =
  ## Gate one 2D draw by its world-space bounds rectangle.
  ## False only when provably outside target+scissor.
  if culling2dSuppressDepth > 0:
    return true
  # Transform all four corners: rotation/negative zoom make
  # the screen AABB differ from the world rect. Non-finite
  # corners flow into rectVisibleInTarget, which draws.
  let c0 = toScreen(vec2(bounds.x, bounds.y))
  let c1 = toScreen(vec2(bounds.x + bounds.width, bounds.y))
  let c2 = toScreen(vec2(bounds.x + bounds.width,
                         bounds.y + bounds.height))
  let c3 = toScreen(vec2(bounds.x, bounds.y + bounds.height))
  # min/max would silently drop a NaN corner; check first.
  if not (c0.x == c0.x and c0.y == c0.y and c1.x == c1.x and
          c1.y == c1.y and c2.x == c2.x and c2.y == c2.y and
          c3.x == c3.x and c3.y == c3.y):
    if ready: record2DCulling(true)
    return true
  gate2dScreenAabb(min(min(c0.x, c1.x), min(c2.x, c3.x)),
                   min(min(c0.y, c1.y), min(c2.y, c3.y)),
                   max(max(c0.x, c1.x), max(c2.x, c3.x)),
                   max(max(c0.y, c1.y), max(c2.y, c3.y)),
                   extraMarginPx, countDrawn = true)

proc visible2dPrecheck*(bounds: Rectangle,
                        extraMarginPx: float32 = 0): bool =
  ## Composite-draw precheck (whole circle/spline/text/string):
  ## false counts one culled draw and skips all part work;
  ## true counts nothing — the parts gate and count themselves,
  ## so a partially visible composite still culls its parts.
  if culling2dSuppressDepth > 0:
    return true
  let c0 = toScreen(vec2(bounds.x, bounds.y))
  let c1 = toScreen(vec2(bounds.x + bounds.width, bounds.y))
  let c2 = toScreen(vec2(bounds.x + bounds.width,
                         bounds.y + bounds.height))
  let c3 = toScreen(vec2(bounds.x, bounds.y + bounds.height))
  if not (c0.x == c0.x and c0.y == c0.y and c1.x == c1.x and
          c1.y == c1.y and c2.x == c2.x and c2.y == c2.y and
          c3.x == c3.x and c3.y == c3.y):
    return true
  gate2dScreenAabb(min(min(c0.x, c1.x), min(c2.x, c3.x)),
                   min(min(c0.y, c1.y), min(c2.y, c3.y)),
                   max(max(c0.x, c1.x), max(c2.x, c3.x)),
                   max(max(c0.y, c1.y), max(c2.y, c3.y)),
                   extraMarginPx, countDrawn = false)

proc visible2dPoints*(points: openArray[Vector2],
                      expandWorld: float32 = 0): bool =
  ## Gate one 2D draw by the AABB of its world-space points,
  ## expanded by `expandWorld` world units on every side
  ## (thick lines/splines pass thick/2). Empty or non-finite
  ## input draws.
  if culling2dSuppressDepth > 0 or points.len == 0:
    if points.len > 0 and culling2dSuppressDepth == 0 and ready:
      record2DCulling(true)
    return true
  var lo = points[0]
  var hi = points[0]
  for p in points:
    if not (p.x == p.x and p.y == p.y):
      if ready: record2DCulling(true)
      return true
    lo = vec2(min(lo.x, p.x), min(lo.y, p.y))
    hi = vec2(max(hi.x, p.x), max(hi.y, p.y))
  let e = if expandWorld == expandWorld:
            max(expandWorld, 0.0'f32) else: 0.0'f32
  visible2d(rect(lo.x - e, lo.y - e,
                 (hi.x - lo.x) + 2 * e, (hi.y - lo.y) + 2 * e))

proc visible2dPointsPrecheck*(points: openArray[Vector2],
                              expandWorld: float32 = 0): bool =
  ## Composite precheck over a point set (strip/fan/spline
  ## hull): see visible2dPrecheck for the counting rule.
  if culling2dSuppressDepth > 0 or points.len == 0:
    return true
  var lo = points[0]
  var hi = points[0]
  for p in points:
    if not (p.x == p.x and p.y == p.y):
      return true
    lo = vec2(min(lo.x, p.x), min(lo.y, p.y))
    hi = vec2(max(hi.x, p.x), max(hi.y, p.y))
  let e = if expandWorld == expandWorld:
            max(expandWorld, 0.0'f32) else: 0.0'f32
  visible2dPrecheck(rect(lo.x - e, lo.y - e,
                         (hi.x - lo.x) + 2 * e,
                         (hi.y - lo.y) + 2 * e))

proc begin2DCullingGate*(bounds: Rectangle): bool =
  ## Gate a composite draw as ONE counted draw (aseprite
  ## frame/slice, SDF shape): on true, inner gates are
  ## suppressed until end2DCullingGate; pair with `defer`.
  result = visible2d(bounds)
  if result:
    inc culling2dSuppressDepth

proc begin2DCullingGateCorners*(corners: array[4, Vector2]): bool =
  ## begin2DCullingGate for a rotated destination quad.
  result = visible2dPoints(corners)
  if result:
    inc culling2dSuppressDepth

proc end2DCullingGate*() =
  ## Close a begin2DCullingGate* section.
  if culling2dSuppressDepth > 0:
    dec culling2dSuppressDepth

proc identityMat*(): Mat4 =
  result[0] = 1; result[5] = 1; result[10] = 1; result[15] = 1

proc mulMat*(a, b: Mat4): Mat4 =
  for col in 0 ..< 4:
    for row in 0 ..< 4:
      var s = 0.0'f32
      for k in 0 ..< 4: s += a[k * 4 + row] * b[col * 4 + k]
      result[col * 4 + row] = s

proc transformPoint*(m: Mat4, p: Vector3): array[4, float32] =
  for row in 0 ..< 4:
    result[row] = m[row] * p.x + m[4 + row] * p.y + m[8 + row] * p.z +
                  m[12 + row]

proc viewMatrix*(cam: Camera3D): Mat4 =
  ## Right-handed LookAt (raylib convention): forward = -Z in view space.
  let f = normalize(cam.target - cam.position)
  var r = cross(f, cam.up)
  if r.length < 1e-6: r = vec3(1, 0, 0) else: r = normalize(r)
  let u = cross(r, f)
  result = identityMat()
  result[0] = r.x; result[4] = r.y; result[8] = r.z
  result[1] = u.x; result[5] = u.y; result[9] = u.z
  result[2] = -f.x; result[6] = -f.y; result[10] = -f.z
  result[12] = -dot(r, cam.position)
  result[13] = -dot(u, cam.position)
  result[14] = dot(f, cam.position)

proc projMatrix*(cam: Camera3D, aspect: float32): Mat4 =
  let near = cam3dNear
  let far = cam3dFar
  if cam.projection == CAMERA_ORTHOGRAPHIC.ord:
    let top = cam.fovy / 2
    let right = top * aspect
    result = identityMat()
    result[0] = 1.0'f32 / right
    result[5] = 1.0'f32 / top
    result[10] = -1.0'f32 / (far - near)
    result[14] = -near / (far - near)
  else:
    let f = 1.0'f32 / tan(cam.fovy * DEG2RAD / 2)
    result[0] = f / aspect
    result[5] = f
    result[10] = far / (near - far)
    result[11] = -1
    result[14] = near * far / (near - far)

# View/projection cache: BeginMode3D already computes viewProj
# once, but mesh draws also need the separate view and projection
# matrices for custom-shader auto uniforms (matView/matProjection)
# and used to rebuild both per mesh. The cache is keyed by the
# full camera + aspect + near/far, so any change (including
# direct cam3d field writes or a target switch) recomputes.
var
  vpCacheValid: bool
  vpCacheCam: Camera3D
  vpCacheAspect, vpCacheNear, vpCacheFar: float32
  vpCacheView, vpCacheProj: Mat4

proc viewProjMatrices*(): tuple[view, proj: Mat4] =
  ## Cached view + projection for the current camera and target.
  let t = curTarget()
  let aspect = t.w.float32 / max(t.h, 1).float32
  if not vpCacheValid or vpCacheCam != cam3d or
     vpCacheAspect != aspect or vpCacheNear != cam3dNear or
     vpCacheFar != cam3dFar:
    vpCacheView = viewMatrix(cam3d)
    vpCacheProj = projMatrix(cam3d, aspect)
    vpCacheCam = cam3d
    vpCacheAspect = aspect
    vpCacheNear = cam3dNear
    vpCacheFar = cam3dFar
    vpCacheValid = true
  (vpCacheView, vpCacheProj)

proc updateViewProj*() =
  let (view, proj) = viewProjMatrices()
  viewProj = mulMat(proj, view)

# ------------------------------------------------------------------ batch
proc runBeforeBatchHook*() =
  ## Flush pending rlgl vertices (see beforeBatchHook). Called by
  ## batchBegin, pushSegmentForTarget, requestClear and endFrame.
  if beforeBatchHook != nil and not hookBusy:
    hookBusy = true
    beforeBatchHook()
    hookBusy = false

proc segmentForTarget(t: Target, doClear: bool): Segment =
  Segment(targetTex: t.tex, targetDepth: t.depth,
    targetW: t.w, targetH: t.h, targetFormat: t.format,
    targetSamples: t.samples, targetLayer: t.layer, targetMip: t.mip,
    clearColor: BLACK, doClear: doClear, isScreen: t.isScreen)

proc curSegment*(): var Segment =
  if segments.len == 0 or segments[^1].action != nil:
    segments.add segmentForTarget(curTarget(), segments.len == 0)
  segments[^1]

proc pushSegmentForTarget*(flushHook: bool = true) =
  ## Starts a fresh segment for the current target. The rlgl hook
  ## flushes pending rlgl vertices into the *previous* segment
  ## first (target switches must not capture them); beginFrame
  ## passes flushHook=false for its own screen segment.
  if flushHook: runBeforeBatchHook()
  segments.add segmentForTarget(curTarget(), false)

proc queueGpuAction*(action: GpuAction) =
  ## Queues a raw GPU operation in drawing order (rlgl blits,
  ## compute dispatches, uploads). Runs at EndDrawing inside the
  ## frame command buffer. Outside a frame the caller should run
  ## the operation itself instead.
  runBeforeBatchHook()
  segments.add Segment(action: action, isScreen: curTarget().isScreen)

proc markCurSegmentDepthDontCare*() =
  ## The current segment's depth is never sampled afterwards
  ## (lights shadow map: only its color is read), so endFrame
  ## stores it with DONT_CARE instead of writing it to memory.
  if segments.len > 0 and segments[^1].action == nil:
    segments[^1].depthDontCare = true

proc screenTexture*(): pointer =
  ## The offscreen screen texture (nil until a frame needs it:
  ## MSAA, FLAG_OFFSCREEN_HINT, or an in-frame screenshot/blit).
  ## Queued rlgl actions that target the screen resolve it at
  ## execution time through this hook.
  cast[pointer](offscreenTex)

proc requestOffscreenFrame*() =
  ## Divert the current frame to the offscreen path (in-frame
  ## screenshot or rlBlitFramebuffer involving the screen): the
  ## frame renders offscreen and blits, exactly like MSAA.
  forceOffscreenFrame = true

proc screenDepthTexture*(): pointer = cast[pointer](depthTex)

proc flushVrPending*() # forward (defined with the vertex helpers)

type BatchState* = object
  ## Full draw state for batchBeginEx (rlgl, models). Zero values
  ## are the defaults except colorMask (0 means "all", normalized
  ## to 0xF) and scissor (w < 0 means disabled).
  prim*: PrimKind
  texKind*: TexKind
  tex*: pointer
  sampler*: pointer
  depthTest*: bool
  depthWrite*: bool
  noBlend*: bool ## proven-opaque draw: pipeline without blending
                 ## (FLAG_OPAQUE_NO_BLEND_HINT, models.nim decides)
  blendFactors*: array[6, int32] ## all zero = current blend mode
  scissor*: array[4, int]
  cullMode*: int
  colorMask*: uint8
  viewportOn*: bool
  viewport*: array[4, int]
  extraTex*: seq[ShaderTexBinding] ## empty = shader's own bindings
  useExtraTex*: bool
  shader*: CustomShader ## material shader (models); only used when
                        ## useShaderOverride and no BeginShaderMode
                        ## shader is active (BeginShaderMode wins,
                        ## as the translated examples rely on)
  useShaderOverride*: bool
  hasAuto*: bool        ## auto* matrices are explicit (mesh draw):
                        ## patch mvp/matModel/matNormal/matView/
                        ## matProjection unconditionally, like
                        ## raylib's DrawMesh
  autoMats*: ref array[5, Mat4] ## mvp/model/normal/view/proj,
                        ## allocated only for custom-shader mesh
                        ## draws that declare auto uniforms (the
                        ## five inline matrices used to dominate
                        ## BatchState's size and copy cost)
  colDiffuse*: array[4, float32]
  hasColDiffuse*: bool
  boneMatrices*: seq[Mat4] ## mesh bone matrices (GPU skinning);
                           ## patched into the boneMatrices uniform
  staticBuf*: pointer ## persistent GPU vertex buffer (static mesh)
  staticIndexBuf*: pointer ## its index buffer
  staticIndex32*: bool
  staticCount*: int ## index count to draw from the static buffers
  staticUniforms*: ptr array[160, uint8] ## mvp/matModel/
                        ## colDiffuse/params; borrowed for the
                        ## batchBeginEx call, copied into the frame
                        ## pool there (nil = zero block)
  staticFull*: bool ## static buffer is StaticVertFull layout
  variant*: int ## SV_* variant (static draws)
  instances*: seq[InstanceData] ## per-instance data (instanced
                        ## static draws; copied into the frame
                        ## instance buffer by batchBeginEx)
  skinBones*: seq[Mat4] ## internal-skinning bone matrices
  skinBoneOffset*: int  ## their offset in the variant uniform block
  skinBoneCapacity*: int
  instanceColor*: bool ## instanced shader inputs the tint
                        ## attribute (embedded default / lights)
  quad2d*: bool ## caller emits axis-aligned quads / SDF shapes:
                ## use the instanced quad stream when eligible
  slim2d*: bool ## caller emits 2D clip vertices (vert2d/quad2dUv)
                ## and wants the slim indexed batch when eligible:
                ## default shader, no depth test/write, no cull,
                ## no VR duplication. Otherwise the full batch.

proc autoMatsFor(sh: CustomShader, st: var BatchState): array[5, Mat4] =
  ## The matrices patchAutoUniforms feeds (mvp, matModel,
  ## matNormal, matView, matProjection). Mesh draws pass explicit
  ## matrices; generic draws get viewProj/identity in 3D mode and
  ## identity in 2D. Computed separately so the snapshot cache in
  ## batchBeginEx can compare them before copying any uniform
  ## block. All-zero when the shader declares no auto uniforms.
  if sh == nil or sh.autoUniforms.len == 0: return
  if st.hasAuto and st.autoMats != nil:
    result = st.autoMats[]
  elif inMode3d:
    let (view, proj) = viewProjMatrices()
    result = [viewProj, identityMat(), identityMat(), view, proj]
  else:
    for i in 0 .. 4: result[i] = identityMat()

proc patchAutoUniforms(sh: CustomShader, st: var BatchState,
                       mats: array[5, Mat4],
                       vertU, fragU: var seq[uint8]) =
  ## Feeds the uniforms raylib sets itself (see AutoUniform) into
  ## this draw's snapshot; generic draws never overwrite a value
  ## the user set explicitly (au.manual).
  if sh == nil or sh.autoUniforms.len == 0: return
  for au in sh.autoUniforms:
    let data = if au.stage == 0: addr vertU else: addr fragU
    if au.kind == 5:
      if st.hasColDiffuse and au.offset + 16 <= data[].len:
        copyMem(addr data[][au.offset], unsafeAddr st.colDiffuse[0], 16)
      continue
    if au.kind == 6:
      let n = min(st.boneMatrices.len, max(au.count, 1))
      for i in 0 ..< n:
        let off = au.offset + i * 64
        if off + 64 <= data[].len:
          copyMem(addr data[][off],
                  unsafeAddr st.boneMatrices[i][0], 64)
      continue
    if not st.hasAuto and au.manual: continue
    if au.offset + 64 <= data[].len:
      copyMem(addr data[][au.offset], unsafeAddr mats[au.kind][0], 64)

# 1-entry uniform snapshot cache: consecutive draws with the same
# shader, unchanged uniform data (uniformVersion), same auto
# matrices/colDiffuse/bone matrices share one immutable snapshot
# instead of copying both uniform blocks per draw. Any
# SetShaderValue* bumps the version and forces a fresh snapshot,
# so a value changed between two draws in one frame still
# affects only the second draw, exactly as before.
var
  snapShader: CustomShader
  snapVersion: int
  snapHasAuto, snapHasColDiffuse: bool
  snapMats: array[5, Mat4]
  snapColDiffuse: array[4, float32]
  snapBones: seq[Mat4]
  snapVert, snapFrag: UniformSnapshot

proc uniformSnapshots(sh: CustomShader, st: var BatchState):
    tuple[vert, frag: UniformSnapshot] =
  if sh == nil: return (nil, nil)
  let mats = autoMatsFor(sh, st)
  if snapShader == sh and snapVersion == sh.uniformVersion and
     snapHasAuto == st.hasAuto and snapMats == mats and
     snapHasColDiffuse == st.hasColDiffuse and
     snapColDiffuse == st.colDiffuse and
     snapBones == st.boneMatrices:
    return (snapVert, snapFrag)
  var vertData = sh.vertUniformData
  var fragData = sh.fragUniformData
  patchAutoUniforms(sh, st, mats, vertData, fragData)
  var vertSnap: UniformSnapshot
  var fragSnap: UniformSnapshot
  if vertData.len > 0:
    new vertSnap
    vertSnap[] = vertData
  if fragData.len > 0:
    new fragSnap
    fragSnap[] = fragData
  snapShader = sh
  snapVersion = sh.uniformVersion
  snapHasAuto = st.hasAuto
  snapMats = mats
  snapHasColDiffuse = st.hasColDiffuse
  snapColDiffuse = st.colDiffuse
  snapBones = st.boneMatrices
  snapVert = vertSnap
  snapFrag = fragSnap
  (vertSnap, fragSnap)

proc internExtra(extra: seq[ShaderTexBinding]): int32 =
  if extra.len == 0: return -1
  if frameCmdExtras.len > 0 and frameCmdExtras[^1] == extra:
    return (frameCmdExtras.len - 1).int32
  frameCmdExtras.add extra
  (frameCmdExtras.len - 1).int32

proc internStorage(storage: seq[pointer]): int32 =
  if storage.len == 0: return -1
  if frameCmdStorage.len > 0 and frameCmdStorage[^1] == storage:
    return (frameCmdStorage.len - 1).int32
  frameCmdStorage.add storage
  (frameCmdStorage.len - 1).int32

proc internSkinBones(bones: seq[Mat4]): int32 =
  if bones.len == 0: return -1
  if frameCmdSkinBones.len > 0 and frameCmdSkinBones[^1] == bones:
    return (frameCmdSkinBones.len - 1).int32
  frameCmdSkinBones.add bones
  (frameCmdSkinBones.len - 1).int32

proc cmdExtra*(cmd: DrawCmd): seq[ShaderTexBinding] {.inline.} =
  if cmd.extraTexIndex >= 0: frameCmdExtras[cmd.extraTexIndex.int]
  else: @[]

proc cmdVertStorage*(cmd: DrawCmd): seq[pointer] {.inline.} =
  if cmd.vertStorageIndex >= 0:
    frameCmdStorage[cmd.vertStorageIndex.int]
  else: @[]

proc cmdFragStorage*(cmd: DrawCmd): seq[pointer] {.inline.} =
  if cmd.fragStorageIndex >= 0:
    frameCmdStorage[cmd.fragStorageIndex.int]
  else: @[]

proc cmdSkinBones*(cmd: DrawCmd): seq[Mat4] {.inline.} =
  if cmd.skinBoneIndex >= 0: frameCmdSkinBones[cmd.skinBoneIndex.int]
  else: @[]

proc cmdStaticUniforms*(cmd: DrawCmd): array[160, uint8] {.inline.} =
  if cmd.staticUniformIndex >= 0:
    frameStaticUniforms[cmd.staticUniformIndex.int]
  else:
    result

proc batchBeginEx*(st: sink BatchState) =
  ## batchBegin with explicit state (rlgl, models). Does not run
  ## the rlgl hook: rlgl calls it while flushing its own batch,
  ## and models calls batchBegin (which runs the hook) first.
  ##
  ## Adjacent compatible draws merge here, in recording order:
  ## CPU batch draws extend the previous command, and static
  ## instanced draws (explicit DrawMeshInstanced, auto-instanced
  ## DrawModel/DrawMesh and unit primitives) append their
  ## instances to it. Nothing is ever reordered, so transparency
  ## and layering keep their exact order; a different state, a
  ## segment/target switch or any intervening draw is a barrier.
  flushVrPending()
  var seg = addr curSegment()
  let bf = if st.blendFactors == [0'i32, 0, 0, 0, 0, 0]:
             blendFactorsForMode(blendMode)
           else: st.blendFactors
  let mask = if st.colorMask == 0: 0xF'u8 else: st.colorMask
  let sh = if activeShader != nil: activeShader
           elif st.useShaderOverride: st.shader
           else: nil
  var extra = if st.useExtraTex: st.extraTex
              elif sh != nil: sh.extraTextures
              else: @[]
  if sh != nil:
    # rlgl-bound texture units fill sampler slots nothing else
    # claimed (explicit/material bindings above win).
    for b in externalTexSlots:
      if b.slot == 0 and not b.vertex: continue
      var claimed = false
      for e in extra:
        if e.slot == b.slot and e.vertex == b.vertex:
          claimed = true; break
      if not claimed: extra.add b
  let (vertU, fragU) = uniformSnapshots(sh, st)
  var vertStorage, fragStorage: seq[pointer]
  if sh != nil:
    for glBinding in sh.vertStorageGlBindings:
      vertStorage.add boundStorageBuffers.getOrDefault(glBinding)
    for glBinding in sh.fragStorageGlBindings:
      fragStorage.add boundStorageBuffers.getOrDefault(glBinding)
  # Slim 2D batch eligibility (see SlimVert): only default-shader
  # 2D emission qualifies. A custom shader (BeginShaderMode or a
  # material override), depth state, culling or VR duplication
  # keeps the full 192-byte batch, so switching shader mode in
  # the middle of a HUD simply alternates formats in order.
  let slim = st.slim2d and sh == nil and st.staticBuf == nil and
    not st.depthTest and not st.depthWrite and st.cullMode == 0 and
    not vrActive
  let quadInst = slim and st.quad2d and st.prim == pkTri and
    unitQuadBuffer != nil
  let scissorI = if st.scissor[2] >= 0: st.scissor
                 else: [-1, -1, -1, -1]
  let viewportOn = st.viewportOn or viewportOverrideOn
  let viewportI = if st.viewportOn: st.viewport
                  elif viewportOverrideOn: viewportOverride
                  else: [0, 0, 0, 0]
  var bf32: array[6, int32]
  var scissor: array[4, int32]
  var viewport: array[4, int32]
  for i in 0 ..< 6: bf32[i] = bf[i].int32
  for i in 0 ..< 4:
    scissor[i] = scissorI[i].int32
    viewport[i] = viewportI[i].int32
  # Merge key: FNV-1a over every merge-relevant field. A key
  # mismatch skips the exact comparison entirely (the common
  # case for alternating states); a hit still compares exactly,
  # so collisions can only cost time, never merge wrongly.
  var key = 14695981039346656037'u64
  proc mix(v: uint64) =
    key = (key xor v) * 1099511628211'u64
  mix(st.prim.ord.uint64); mix(st.texKind.ord.uint64)
  mix(cast[uint](st.tex).uint64); mix(cast[uint](st.sampler).uint64)
  mix(if st.depthTest: 1 else: 0); mix(if st.depthWrite: 1 else: 0)
  mix(if st.noBlend: 1 else: 0); mix(mask.uint64)
  mix(st.cullMode.uint64); mix(if slim: 1 else: 0)
  mix(if quadInst: 1 else: 0)
  mix(if viewportOn: 1 else: 0); mix(if st.instanceColor: 1 else: 0)
  for v in bf: mix(v.uint64)
  for v in scissor: mix(v.uint64)
  for v in viewport: mix(v.uint64)
  mix(cast[uint](sh).uint64)
  mix(cast[uint](vertU).uint64); mix(cast[uint](fragU).uint64)
  mix(cast[uint](st.staticBuf).uint64)
  mix(cast[uint](st.staticIndexBuf).uint64)
  mix(if st.staticIndex32: 1 else: 0); mix(st.staticCount.uint64)
  mix(if st.staticFull: 1 else: 0); mix(st.variant.uint64)
  mix(st.skinBoneOffset.uint64); mix(st.skinBoneCapacity.uint64)
  for e in extra:
    mix(e.slot.uint64); mix(if e.vertex: 1 else: 0)
    mix(cast[uint](e.tex).uint64); mix(cast[uint](e.sampler).uint64)
  for b in vertStorage: mix(cast[uint](b).uint64)
  for b in fragStorage: mix(cast[uint](b).uint64)
  for m in st.skinBones:
    for v in m: mix(cast[uint32](v).uint64)
  if seg.cmds.len > 0:
    let last = addr seg.cmds[^1]
    if last.mergeKey == key and
       last.slim == slim and last.quadInst == quadInst and
       last.prim == st.prim and last.texKind == st.texKind and
       last.tex == st.tex and last.sampler == st.sampler and
       last.depthTest == st.depthTest and
       last.depthWrite == st.depthWrite and
       last.noBlend == st.noBlend and
       last.blendFactors == bf32 and last.scissor == scissor and
       last.cullMode == st.cullMode and last.colorMask == mask and
       last.viewportOn == viewportOn and
       last.viewport == viewport and last.shader == sh and
       cmdExtra(last[]) == extra and
       last.vertUniforms == vertU and last.fragUniforms == fragU and
       cmdVertStorage(last[]) == vertStorage and
       cmdFragStorage(last[]) == fragStorage:
      if st.staticBuf == nil and st.instances.len == 0 and
         last.staticBuf == nil and last.instanceCount == 0 and
         last.first + last.count ==
           (if quadInst: frameQuadInsts.len
            elif slim: slimIndices.len else: verts.len):
        return # extend the previous CPU batch command
      if st.staticBuf != nil and st.instances.len > 0 and
         last.staticBuf == st.staticBuf and
         last.staticIndexBuf == st.staticIndexBuf and
         last.staticIndex32 == st.staticIndex32 and
         last.staticFull == st.staticFull and
         last.variant == st.variant and
         last.count == st.staticCount and
         last.instanceColor == st.instanceColor and
         last.instanceCount > 0 and
         last.instanceFirst + last.instanceCount ==
           frameInstances.len and
         last.skinBoneOffset == st.skinBoneOffset and
         last.skinBoneCapacity == st.skinBoneCapacity and
         cmdSkinBones(last[]) == st.skinBones:
        # Static uniforms must match, except the colDiffuse word
        # when the tint rides per instance instead.
        let lastU = cmdStaticUniforms(last[])
        var uniformsMatch = true
        if st.staticUniforms != nil:
          for i in 0 ..< 160:
            if st.instanceColor and i >= 128 and i < 144: continue
            if lastU[i] != st.staticUniforms[i]:
              uniformsMatch = false; break
        elif lastU != default(array[160, uint8]):
          uniformsMatch = false
        if uniformsMatch:
          frameInstances.add st.instances
          last.instanceCount += st.instances.len.int32
          return # append instances to the previous draw
  let instanceFirst = frameInstances.len
  frameInstances.add st.instances
  var staticUniformIndex = -1'i32
  if st.staticBuf != nil:
    frameStaticUniforms.add(
      if st.staticUniforms != nil: st.staticUniforms[]
      else: default(array[160, uint8]))
    staticUniformIndex = (frameStaticUniforms.len - 1).int32
  seg.cmds.add DrawCmd(
    first: (if quadInst: frameQuadInsts.len
            elif slim: slimIndices.len else: verts.len).int32,
    slim: slim, quadInst: quadInst,
    count: (if st.staticBuf != nil: st.staticCount else: 0).int32,
    staticBuf: st.staticBuf, staticIndexBuf: st.staticIndexBuf,
    staticIndex32: st.staticIndex32,
    staticUniformIndex: staticUniformIndex,
    staticFull: st.staticFull,
    variant: st.variant.int32, instanceFirst: instanceFirst.int32,
    instanceCount: st.instances.len.int32,
    skinBoneIndex: internSkinBones(st.skinBones),
    skinBoneOffset: st.skinBoneOffset.int32,
    skinBoneCapacity: st.skinBoneCapacity.int32,
    extraTexIndex: internExtra(extra),
    vertStorageIndex: internStorage(vertStorage),
    fragStorageIndex: internStorage(fragStorage),
    instanceColor: st.instanceColor,
    mergeKey: key,
    prim: st.prim,
    texKind: st.texKind, tex: st.tex, sampler: st.sampler,
    depthTest: st.depthTest, depthWrite: st.depthWrite,
    noBlend: st.noBlend,
    blend: blendMode.int32, blendFactors: bf32,
    scissorOn: scissor[2] >= 0, scissor: scissor,
    cullMode: st.cullMode.int32, colorMask: mask,
    viewportOn: viewportOn, viewport: viewport,
    shader: sh,
    vertUniforms: vertU, fragUniforms: fragU)

proc batchBegin*(prim: PrimKind, texKind: TexKind = tkNone,
                 tex: pointer = nil, sampler: pointer = nil,
                 depth: bool = false, slim: bool = false,
                 quad: bool = false) =
  ## Ensures a compatible DrawCmd at the end of the current segment.
  ## A partial VR primitive group is flushed into the previous cmd
  ## first, so it keeps the state it was started with. Pending
  ## rlgl vertices are flushed first, keeping drawing order.
  runBeforeBatchHook()
  let sc = if scissorStack.len > 0: scissorStack[^1]
           else: [-1, -1, -1, -1]
  batchBeginEx(BatchState(prim: prim, texKind: texKind, tex: tex,
    sampler: sampler, depthTest: depth, depthWrite: depth,
    scissor: sc, slim2d: slim, quad2d: quad))

proc requestClear*(color: Color) =
  ## ClearBackground implementation: clears color AND depth of the
  ## current target, even after drawing. Starts a fresh segment with
  ## a real GPU clear instead of painting a fullscreen quad (which
  ## left the old depth behind). window.nim's ClearBackground should
  ## call this; until it does, endFrame also recognises its quad.
  runBeforeBatchHook()
  flushVrPending()
  var seg = addr curSegment()
  if seg.cmds.len == 0:
    seg.doClear = true
    seg.clearDepth = true
    seg.clearColor = color
  else:
    pushSegmentForTarget(flushHook = false)
    segments[^1].doClear = true
    segments[^1].clearDepth = true
    segments[^1].clearColor = color

type VertAttrs* = object
  ## The raylib vertex attributes beyond clip/color/uv, for custom
  ## vertex shaders. Zero values get sensible defaults in
  ## makeVert: modelPos = clip xyz/w (NDC), normal = +Z (or the
  ## caller's), tangent = +X with w=1, boneWeights = (1,0,0,0),
  ## instance = identity.
  modelPos*: Vector3
  hasModelPos*: bool
  normal*: Vector3
  tangent*: Vector4
  uv2*: Vector2
  boneIds*: array[4, float32]
  boneWeights*: array[4, float32]
  instance*: Mat4
  hasInstance*: bool

proc makeVert(clip: array[4, float32], r, g, b, a: float32,
              uv: Vector2, at: VertAttrs): Vert =
  let w = if abs(clip[3]) < 1e-9: 1.0'f32 else: clip[3]
  let mp = if at.hasModelPos: at.modelPos
           else: vec3(clip[0] / w, clip[1] / w, clip[2] / w)
  let nor = if at.normal.length > 1e-9: at.normal else: vec3(0, 0, 1)
  let tan = if at.tangent.x != 0 or at.tangent.y != 0 or
               at.tangent.z != 0: at.tangent
            else: vec4(1, 0, 0, 1)
  let bw = if at.boneWeights == [0'f32, 0, 0, 0]:
             [1'f32, 0, 0, 0] else: at.boneWeights
  let inst = if at.hasInstance: at.instance else: identityMat()
  Vert(x: clip[0], y: clip[1], z: clip[2], w: clip[3],
    r: r, g: g, b: b, a: a, u: uv.x, v: uv.y,
    u2: at.uv2.x, v2: at.uv2.y,
    mx: mp.x, my: mp.y, mz: mp.z, mw: 1,
    nx: nor.x, ny: nor.y, nz: nor.z, nw: 0,
    tx: tan.x, ty: tan.y, tz: tan.z, tw: tan.w,
    bix: at.boneIds[0], biy: at.boneIds[1],
    biz: at.boneIds[2], biw: at.boneIds[3],
    bwx: bw[0], bwy: bw[1], bwz: bw[2], bww: bw[3],
    i0x: inst[0], i0y: inst[1], i0z: inst[2], i0w: inst[3],
    i1x: inst[4], i1y: inst[5], i1z: inst[6], i1w: inst[7],
    i2x: inst[8], i2y: inst[9], i2z: inst[10], i2w: inst[11],
    i3x: inst[12], i3y: inst[13], i3z: inst[14], i3w: inst[15])

proc splitQuadCmd() =
  ## Vertex emission into an instanced-quad cmd: split into a
  ## slim cmd with identical state, preserving order.
  var seg = addr segments[^1]
  if seg.cmds.len > 0 and seg.cmds[^1].quadInst:
    var cmd = seg.cmds[^1]
    cmd.quadInst = false
    cmd.first = slimIndices.len.int32
    cmd.count = 0
    seg.cmds.add cmd

proc ensureFullCmd() =
  ## Full-batch emission into a slim cmd (should not happen: slim
  ## is only chosen for 2D callers, and VR/custom-shader state is
  ## checked in batchBeginEx). Split defensively instead of
  ## corrupting the slim index stream: the new cmd copies the
  ## state, so order and appearance are unchanged.
  var seg = addr segments[^1]
  if seg.cmds.len > 0 and seg.cmds[^1].slim:
    var cmd = seg.cmds[^1]
    cmd.slim = false
    cmd.quadInst = false
    cmd.first = verts.len.int32
    cmd.count = 0
    seg.cmds.add cmd

proc batchVertEx*(clip: array[4, float32], col: Color, uv: Vector2,
                  at: VertAttrs) =
  ensureFullCmd()
  verts.add makeVert(clip, col.r.float32 / 255, col.g.float32 / 255,
                     col.b.float32 / 255, col.a.float32 / 255, uv, at)
  segments[^1].cmds[^1].count += 1

proc batchVert*(clip: array[4, float32], col: Color,
                uv: Vector2 = vec2(0, 0)) =
  batchVertEx(clip, col, uv, VertAttrs())

proc batchVertFEx*(clip: array[4, float32], r, g, b, a: float32,
                   uv: Vector2, at: VertAttrs) =
  ensureFullCmd()
  verts.add makeVert(clip, r, g, b, a, uv, at)
  segments[^1].cmds[^1].count += 1

proc batchVertF*(clip: array[4, float32], r, g, b, a: float32,
                 uv: Vector2 = vec2(0, 0)) =
  ## batchVert with float color (rlgl rlColor4f / vertex buffers).
  batchVertFEx(clip, r, g, b, a, uv, VertAttrs())

# ---------------------------------------------------------- render scale
proc setRenderScale*(scale: float32) =
  ## Fixed render scale for the 3D scene (clamped 0.5..1.0; NaN
  ## means 1.0). Disables the dynamic governor. Takes effect at
  ## the next BeginMode3D on the screen target.
  dynamicTargetFps = 0
  renderScaleCur = if scale != scale: 1.0'f32
                   else: clamp(scale, 0.5'f32, 1.0'f32)

proc setDynamicRenderScale*(targetFps: int, minScale: float32) =
  ## Governor: adjust the render scale between minScale (clamped
  ## 0.5..1.0) and 1.0 to hold targetFps. targetFps <= 0 disables
  ## the governor and restores scale 1.0.
  if targetFps <= 0:
    dynamicTargetFps = 0
    renderScaleCur = 1.0'f32
  else:
    dynamicTargetFps = targetFps
    dynamicMinScale = if minScale != minScale: 0.5'f32
                      else: clamp(minScale, 0.5'f32, 1.0'f32)
    renderScaleCur = clamp(renderScaleCur, dynamicMinScale, 1.0'f32)
  govEma = 0
  govFrames = 0

proc updateRenderScaleGovernor() =
  ## Once per beginFrame. Simple hysteresis: evaluate the
  ## frame-time EMA every 30 frames; step down 15% when more than
  ## 10% over the frame budget, step up 10% when under 75% of it,
  ## otherwise hold. The dead band plus the 30-frame cooldown keep
  ## it from oscillating. Note frameTime includes vsync/target-FPS
  ## waiting, so the governor can only raise the scale again when
  ## frames actually finish early (uncapped, or target below the
  ## refresh rate).
  if dynamicTargetFps <= 0 or frameTime <= 0:
    return
  govEma = if govEma <= 0: frameTime
           else: govEma * 0.9'f32 + frameTime * 0.1'f32
  inc govFrames
  if govFrames < 30:
    return
  govFrames = 0
  let budget = 1.0'f32 / dynamicTargetFps.float32
  if govEma > budget * 1.10'f32 and
     renderScaleCur > dynamicMinScale:
    renderScaleCur = max(dynamicMinScale, renderScaleCur * 0.85'f32)
  elif govEma < budget * 0.75'f32 and renderScaleCur < 1.0'f32:
    renderScaleCur = min(1.0'f32, renderScaleCur * 1.10'f32)

proc ensureSceneTextures(w, h: int): bool =
  if sceneTex != nil and sceneW == w and sceneH == h and
     sceneSamples == sampleCount:
    return true
  if sceneTex != nil: releaseGPUTexture(device, sceneTex)
  if sceneResolveTex != nil: releaseGPUTexture(device, sceneResolveTex)
  if sceneDepthTex != nil: releaseGPUTexture(device, sceneDepthTex)
  sceneTex = nil; sceneResolveTex = nil; sceneDepthTex = nil
  sceneW = w; sceneH = h; sceneSamples = sampleCount
  # RGBA8 unorm, not swapFormat: the composite samples this and
  # writes to the screen target, so storing the shader output raw
  # keeps exactly one sRGB encode (at the screen target), as in
  # the unscaled path.
  if sampleCount != GPU_SAMPLECOUNT_1:
    sceneTex = createGpuTexture(w, h,
      GPU_TEXTUREFORMAT_R8G8B8A8_UNORM,
      GPU_TEXTUREUSAGE_COLOR_TARGET.uint32, sampleCount)
    sceneResolveTex = createGpuTexture(w, h,
      GPU_TEXTUREFORMAT_R8G8B8A8_UNORM,
      GPU_TEXTUREUSAGE_COLOR_TARGET.uint32 or
      GPU_TEXTUREUSAGE_SAMPLER.uint32)
  else:
    sceneTex = createGpuTexture(w, h,
      GPU_TEXTUREFORMAT_R8G8B8A8_UNORM,
      GPU_TEXTUREUSAGE_COLOR_TARGET.uint32 or
      GPU_TEXTUREUSAGE_SAMPLER.uint32)
  sceneDepthTex = createGpuTexture(w, h, depthFormat,
    GPU_TEXTUREUSAGE_DEPTH_STENCIL_TARGET.uint32, sampleCount)
  result = sceneTex != nil and sceneDepthTex != nil and
    (sampleCount == GPU_SAMPLECOUNT_1 or sceneResolveTex != nil)
  if result:
    logMsg(fmt"render scale scene target {w}x{h} " &
           fmt"(scale {renderScaleCur:.2f})")

proc beginScaledScene*(): bool =
  ## BeginMode3D hook: when render scale < 1 and the current
  ## target is the screen, redirect drawing into the reduced
  ## scene target (cleared transparent + depth). Returns true
  ## when scaled. Render textures (shadow maps), VR and nested
  ## blocks are never scaled. The scene target starts transparent
  ## so the ClearBackground color / 2D backdrop drawn before
  ## BeginMode3D shows through the premultiplied composite;
  ## ClearBackground inside the block clears it opaque instead.
  if not inFrame or not ready or sceneActive or vrActive or
     renderScaleCur >= 0.999'f32 or not curTarget().isScreen:
    return false
  let w = max(1, int(renderW.float32 * renderScaleCur + 0.5'f32))
  let h = max(1, int(renderH.float32 * renderScaleCur + 0.5'f32))
  if not ensureSceneTextures(w, h):
    return false
  targetStack.add Target(tex: cast[pointer](sceneTex),
    depth: cast[pointer](sceneDepthTex), w: w, h: h,
    format: GPU_TEXTUREFORMAT_R8G8B8A8_UNORM,
    samples: sampleCount, isScreen: false)
  pushSegmentForTarget()
  segments[^1].doClear = true
  segments[^1].clearDepth = true
  segments[^1].clearColor = Color(r: 0, g: 0, b: 0, a: 0)
  sceneActive = true
  sceneScissorDepth = scissorStack.len
  lastSceneW = w
  lastSceneH = h
  true

proc endScaledScene*() =
  ## EndMode3D hook: composite the reduced scene onto the screen
  ## target with a linear-filtered fullscreen quad, premultiplied
  ## alpha blending (ONE, ONE_MINUS_SRC_ALPHA), no depth. This is
  ## a fullscreen pass even rendering direct (the
  ## direct path is reintroduced as scene -> swapchain quad), but
  ## it samples the reduced target, and the 3D shading itself ran
  ## at scale^2 pixels. With MSAA the scene resolves first and
  ## the quad rasterizes into the MSAA screen target as usual.
  if not sceneActive:
    return
  runBeforeBatchHook() # rlgl pending still belongs to the scene
  flushVrPending()
  sceneActive = false
  # Pop the scene target (normally the top of the stack).
  for i in countdown(targetStack.len - 1, 0):
    if targetStack[i].tex == cast[pointer](sceneTex):
      targetStack.delete(i)
      break
  pushSegmentForTarget(flushHook = false)
  let t = curTarget()
  var scissor = [-1, -1, -1, -1]
  if scissorStack.len > sceneScissorDepth:
    # Pushed inside the block: entries are scene-target pixels.
    let s = scissorStack[^1]
    scissor = [s[0] * t.w div max(sceneW, 1),
               s[1] * t.h div max(sceneH, 1),
               s[2] * t.w div max(sceneW, 1),
               s[3] * t.h div max(sceneH, 1)]
  elif scissorStack.len > 0:
    scissor = scissorStack[^1] # pushed before: screen pixels
  let srcTex = if sceneResolveTex != nil: sceneResolveTex
               else: sceneTex
  batchBeginEx(BatchState(prim: pkTri, texKind: tkColor,
    tex: cast[pointer](srcTex),
    sampler: samplerFor(TEXTURE_FILTER_BILINEAR.ord,
                        TEXTURE_WRAP_CLAMP.ord),
    blendFactors: [1, 0x0303, 1, 0x0303, 0x8006, 0x8006],
    scissor: scissor))
  # Render-target textures sample flipped (raylib's negative
  # source-height idiom): v=1 at the top.
  batchVert([-1'f32, 1, 0, 1], WHITE, vec2(0, 1))
  batchVert([1'f32, 1, 0, 1], WHITE, vec2(1, 1))
  batchVert([1'f32, -1, 0, 1], WHITE, vec2(1, 0))
  batchVert([-1'f32, 1, 0, 1], WHITE, vec2(0, 1))
  batchVert([1'f32, -1, 0, 1], WHITE, vec2(1, 0))
  batchVert([-1'f32, -1, 0, 1], WHITE, vec2(0, 0))
  inc frameRenderScaleComposites

# VR stereo duplication: primitives are buffered until complete
# (3 verts for triangles, 2 for lines, from the current cmd's prim)
# and then emitted once per eye, mapped into the left/right halves.
type VrPendingVert = object
  clip: array[2, array[4, float32]] ## per eye, before half mapping
  col: Color
  uv: Vector2
  at: VertAttrs
var vrPending: seq[VrPendingVert]

proc flushVrPending*() =
  if vrPending.len == 0: return
  let pending = vrPending
  vrPending.setLen(0)
  for eye in 0 .. 1:
    for v in pending:
      var clip = v.clip[eye]
      # Map NDC x into the eye half: x/w -> x/(2w) -/+ 0.5, done in
      # clip space by scaling x and offsetting by half of w.
      clip[0] = clip[0] * 0.5'f32 +
                (if eye == 0: -0.5'f32 else: 0.5'f32) * clip[3]
      batchVertEx(clip, v.col, v.uv, v.at)

proc vrVert(clipL, clipR: array[4, float32], col: Color, uv: Vector2,
            at: VertAttrs = VertAttrs()) =
  vrPending.add VrPendingVert(clip: [clipL, clipR], col: col, uv: uv,
                              at: at)
  let group = if segments.len > 0 and segments[^1].cmds.len > 0 and
                 segments[^1].cmds[^1].prim == pkLine: 2 else: 3
  if vrPending.len >= group: flushVrPending()

proc curCmdSlim(): bool =
  segments.len > 0 and segments[^1].cmds.len > 0 and
    segments[^1].cmds[^1].slim

proc slimVert(clip: array[4, float32], col: Color,
              uv: Vector2): uint32 =
  ## Append one SlimVert, return its absolute index.
  result = slimVerts.len.uint32
  slimVerts.add SlimVert(x: clip[0], y: clip[1], u: uv.x, v: uv.y,
                         r: col.r, g: col.g, b: col.b, a: col.a)

proc slimIndex(idx: uint32) =
  slimIndices.add idx
  segments[^1].cmds[^1].count += 1

proc vert2d*(p: Vector2, col: Color, uv: Vector2 = vec2(0, 0)) =
  if not vrActive: splitQuadCmd()
  let clip = clip2d(toScreen(p))
  if vrActive: vrVert(clip, clip, col, uv)
  elif curCmdSlim(): slimIndex(slimVert(clip, col, uv))
  else: batchVert(clip, col, uv)

proc vertScreen*(p: Vector2, col: Color, uv: Vector2 = vec2(0, 0)) =
  ## No Camera2D (coordinates already in target pixels). Never
  ## duplicated per eye: fullscreen passes (clear, VR distortion)
  ## use it directly.
  splitQuadCmd()
  let clip = clip2d(p)
  if curCmdSlim(): slimIndex(slimVert(clip, col, uv))
  else: batchVert(clip, col, uv)

proc curCmdQuadInst(): bool =
  segments.len > 0 and segments[^1].cmds.len > 0 and
    segments[^1].cmds[^1].quadInst

proc emitQuadInst(destClip: array[4, float32],
                  uvRect: array[4, float32], col: Color,
                  kind: float32, sdfA: float32 = 0) =
  let aspect = if destClip[3] != 0:
                 abs(destClip[2] / destClip[3]) *
                   (renderW.float32 / max(renderH.float32, 1))
               else: 1.0'f32
  frameQuadInsts.add QuadInst(
    dest: destClip, uv: uvRect,
    r: col.r, g: col.g, b: col.b, a: col.a,
    params: [kind, sdfA, 0, aspect])
  segments[^1].cmds[^1].count += 1

proc quad2dUv*(a, b, c, d: Vector2, col: Color,
               uvs: array[4, Vector2]) =
  ## Quad a-b-c-d (perimeter) with per-corner uvs, after a
  ## batchBegin(pkTri, ..., slim = true). Instanced path (quad
  ## hint + axis-aligned rect + uv rect): one 64-byte instance.
  ## Slim path: 4 vertices + 6 indices (104 bytes). Full path
  ## (custom shader/VR) emits the same two triangles as before,
  ## in the same order.
  if curCmdQuadInst() and not vrActive:
    let sa = toScreen(a); let sb = toScreen(b)
    let sc = toScreen(c); let sd = toScreen(d)
    let axisAligned = abs(sa.y - sb.y) < 0.01 and
      abs(sb.x - sc.x) < 0.01 and abs(sc.y - sd.y) < 0.01 and
      abs(sd.x - sa.x) < 0.01
    let uvRect = abs(uvs[0].y - uvs[1].y) < 1e-6 and
      abs(uvs[1].x - uvs[2].x) < 1e-6 and
      abs(uvs[2].y - uvs[3].y) < 1e-6 and
      abs(uvs[3].x - uvs[0].x) < 1e-6
    if axisAligned and uvRect:
      let ca = clip2d(sa); let cc = clip2d(sc)
      let kind = case segments[^1].cmds[^1].texKind
        of tkNone: 0.0'f32
        of tkColor: 1.0'f32
        of tkAlpha: 2.0'f32
      emitQuadInst([ca[0], ca[1], cc[0] - ca[0], cc[1] - ca[1]],
                   [uvs[0].x, uvs[0].y, uvs[2].x - uvs[0].x,
                    uvs[2].y - uvs[0].y], col, kind)
      return
    splitQuadCmd()
  if curCmdSlim() and not vrActive:
    let i0 = slimVert(clip2d(toScreen(a)), col, uvs[0])
    let i1 = slimVert(clip2d(toScreen(b)), col, uvs[1])
    let i2 = slimVert(clip2d(toScreen(c)), col, uvs[2])
    let i3 = slimVert(clip2d(toScreen(d)), col, uvs[3])
    slimIndex(i0); slimIndex(i1); slimIndex(i2)
    slimIndex(i0); slimIndex(i2); slimIndex(i3)
  else:
    vert2d(a, col, uvs[0]); vert2d(b, col, uvs[1])
    vert2d(c, col, uvs[2])
    vert2d(a, col, uvs[0]); vert2d(c, col, uvs[2])
    vert2d(d, col, uvs[3])

proc sdfQuad2d*(rec: Rectangle, col: Color, kind: float32,
                sdfA: float32 = 0): bool =
  ## SDF shape (circle/ring/rounded) as one instanced quad over
  ## `rec` (2D world coords), after batchBegin(..., quad = true).
  ## False when the current cmd is not instanced or the rect is
  ## rotated on screen: caller falls back to tessellation.
  if not curCmdQuadInst() or vrActive: return false
  let sa = toScreen(vec2(rec.x, rec.y))
  let sb = toScreen(vec2(rec.x + rec.width, rec.y))
  let sc = toScreen(vec2(rec.x + rec.width, rec.y + rec.height))
  if abs(sa.y - sb.y) > 0.01 or abs(sb.x - sc.x) > 0.01:
    return false
  let ca = clip2d(sa); let cc = clip2d(sc)
  emitQuadInst([ca[0], ca[1], cc[0] - ca[0], cc[1] - ca[1]],
               [0'f32, 0, 1, 1], col, kind, sdfA)
  true

proc vert3dEx*(p: Vector3, col: Color, uv: Vector2, at: VertAttrs) =
  ## vert3d with explicit vertex attributes (models). `p` is the
  ## world-space position used for the CPU clip transform;
  ## at.modelPos is what a custom vertex shader sees as
  ## vertexPosition (the mesh-space position for DrawMesh).
  var attrs = at
  if not attrs.hasModelPos:
    attrs.modelPos = p
    attrs.hasModelPos = true
  if vrActive:
    let view = viewProjMatrices().view
    var clips: array[2, array[4, float32]]
    for eye in 0 .. 1:
      let m = mulMat(vrProj[eye], mulMat(vrViewOffset[eye], view))
      clips[eye] = transformPoint(m, p)
    vrVert(clips[0], clips[1], col, uv, attrs)
  else:
    batchVertEx(transformPoint(viewProj, p), col, uv, attrs)

proc vert3d*(p: Vector3, col: Color, uv: Vector2 = vec2(0, 0),
             normal: Vector3 = vec3(0, 1, 0)) =
  vert3dEx(p, col, uv, VertAttrs(normal: normal))

proc tri2d*(a, b, c: Vector2, col: Color) =
  batchBegin(pkTri, slim = true)
  vert2d(a, col); vert2d(b, col); vert2d(c, col)

proc tri2dC*(a, b, c: Vector2, ca, cb, cc: Color) =
  batchBegin(pkTri, slim = true)
  vert2d(a, ca); vert2d(b, cb); vert2d(c, cc)

proc quad2d*(a, b, c, d: Vector2, col: Color) =
  ## a-b-c-d in order (perimeter): one quad (instanced when
  ## axis-aligned, else 4 slim vertices + 6 indices).
  batchBegin(pkTri, slim = true, quad = true)
  quad2dUv(a, b, c, d, col,
           [vec2(0, 0), vec2(0, 0), vec2(0, 0), vec2(0, 0)])

proc line2d*(a, b: Vector2, col: Color) =
  batchBegin(pkLine, slim = true)
  vert2d(a, col); vert2d(b, col)

proc thickLine2d*(a, b: Vector2, thick: float32, col: Color) =
  ## Thick line as a quad, thickness in 2D world units.
  let d = b - a
  let len = d.length
  if len < 1e-6: return
  let n = vec2(-d.y / len, d.x / len) * (thick / 2)
  quad2d(a + n, b + n, b - n, a - n, col)

# ------------------------------------------------------------------- frame
proc ensureOffscreen() =
  ## The offscreen screen texture, allocated lazily: only MSAA,
  ## FLAG_OFFSCREEN_HINT and diverted screenshot/blit frames
  ## need it. Direct frames never pay its VRAM or traffic.
  if offscreenTex != nil: return
  # Storage usage lets rlgl blit/compute touch the screen texture;
  # some swapchain formats (sRGB) do not support it, so probe first.
  var offUsage = GPU_TEXTUREUSAGE_COLOR_TARGET.uint32 or
    GPU_TEXTUREUSAGE_SAMPLER.uint32
  # SDL forbids STORAGE_READ combined with SAMPLER, so the screen
  # texture is compute-writable only (readonly image binds in
  # rlgl go through a temporary copy).
  let storageUsage = offUsage or
    GPU_TEXTUREUSAGE_COMPUTE_STORAGE_WRITE.uint32
  if gpuTextureSupportsFormat(device, swapFormat, GPU_TEXTURETYPE_2D,
                              storageUsage):
    offUsage = storageUsage
  offscreenTex = createGpuTexture(offscreenW, offscreenH, swapFormat,
                                  offUsage)

proc ensureScreenTextures() =
  if depthTex != nil and offscreenW == swapW.int and
     offscreenH == swapH.int:
    return
  if offscreenTex != nil:
    releaseGPUTexture(device, offscreenTex); offscreenTex = nil
  if msaaTex != nil: releaseGPUTexture(device, msaaTex); msaaTex = nil
  if depthTex != nil: releaseGPUTexture(device, depthTex)
  offscreenW = swapW.int; offscreenH = swapH.int
  if sampleCount != GPU_SAMPLECOUNT_1:
    msaaTex = createGpuTexture(offscreenW, offscreenH, swapFormat,
      GPU_TEXTUREUSAGE_COLOR_TARGET.uint32, sampleCount)
    ensureOffscreen() # MSAA resolves into it
  depthTex = createGpuTexture(offscreenW, offscreenH, depthFormat,
    GPU_TEXTUREUSAGE_DEPTH_STENCIL_TARGET.uint32, sampleCount)
  logMsg(fmt"swapchain {swapW}x{swapH}")

proc beginFrame*() =
  inc frameCounter
  updateRenderScaleGovernor()
  frameRenderScaleComposites = 0
  # Does not clear verts/segments: the raylib pattern draws into a render
  # texture BEFORE BeginDrawing, and that must survive into the frame.
  # Clearing happens at the end of endFrame.
  frameSkipped = false
  inFrame = true
  cmdBuf = acquireGPUCommandBuffer(device)
  if cmdBuf == nil:
    frameSkipped = true
    return
  if not waitAndAcquireGPUSwapchainTexture(cmdBuf, sdlWindow, swapTex,
                                           swapW, swapH) or swapTex == nil:
    frameSkipped = true
    return
  renderW = swapW.int; renderH = swapH.int
  var w, h: cint
  discard getWindowSize(sdlWindow, w, h)
  if w > 0: screenW = w.int; screenH = h.int
  ensureScreenTextures()
  # Direct-to-swapchain is the mandatory default: the offscreen
  # + fullscreen blit path costs a full-frame read+write in GPU
  # memory every frame (very visible on tile-based mobile
  # GPUs). MSAA (decided at InitWindow, never alternating)
  # resolves into the offscreen instead; in-frame screenshots
  # and screen blits divert that one frame in endFrame.
  # FLAG_OFFSCREEN_HINT opts out for outside-frame readback.
  forceOffscreenFrame = false
  directFrame = msaaTex == nil and
    (configFlags and FLAG_OFFSCREEN_HINT.ord.uint32) == 0
  if not directFrame: ensureOffscreen()
  frameDirectSwapchain = directFrame
  let screenTarget = Target(tex: cast[pointer](
      if msaaTex != nil: msaaTex
      elif directFrame: swapTex
      else: offscreenTex),
    depth: cast[pointer](depthTex), w: offscreenW, h: offscreenH,
    format: swapFormat, samples: sampleCount, isScreen: true)
  # Refresh screen segments created before the frame (pointers may have
  # changed on resize) and drop empty segments.
  var kept: seq[Segment]
  for seg in segments:
    if seg.cmds.len == 0 and not seg.doClear and seg.action == nil:
      continue
    var sg = seg
    if sg.isScreen and sg.action == nil:
      sg.targetTex = screenTarget.tex
      sg.targetDepth = screenTarget.depth
      sg.targetW = screenTarget.w
      sg.targetH = screenTarget.h
      sg.targetFormat = screenTarget.format
      sg.targetSamples = screenTarget.samples
    kept.add sg
  segments = kept
  if targetStack.len == 0 or targetStack[^1].isScreen:
    targetStack.setLen(0)
    targetStack.add screenTarget
    pushSegmentForTarget(flushHook = false)
    segments[^1].doClear = true
    segments[^1].clearColor = BLACK

proc savePng*(path: string, pixels: seq[uint8], w, h: int,
              swapRB: bool): bool

proc applyClearQuads() =
  ## window.nim's ClearBackground (which this module cannot edit yet)
  ## paints an opaque fullscreen quad when something was already
  ## drawn, leaving the depth buffer untouched. Recognise that exact
  ## quad here and turn it into a real clear (color + depth),
  ## dropping everything drawn before it in the segment. A user
  ## drawing the identical 6 vertices gets the same treatment, which
  ## matches ClearBackground's intent. requestClear() is the direct
  ## path and does not rely on this.
  const corners: array[6, array[2, float32]] = [
    [-1'f32, 1], [1'f32, 1], [1'f32, -1],
    [-1'f32, 1], [1'f32, -1], [-1'f32, -1]]
  for seg in segments.mitems:
    var i = 0
    while i < seg.cmds.len:
      let cmd = seg.cmds[i]
      var found = -1
      if cmd.prim == pkTri and not cmd.slim and cmd.texKind == tkNone and
         cmd.shader == nil and not cmd.depthTest and not cmd.scissorOn and
         cmd.cullMode == 0 and cmd.colorMask == 0xF and
         not cmd.viewportOn and
         cmd.blendFactors == blendFactorsForMode(BLEND_ALPHA.ord):
        var k = 0
        while k + 6 <= cmd.count:
          let v0 = verts[cmd.first + k]
          var ok = v0.a == 1.0'f32
          for j in 0 ..< 6:
            let v = verts[cmd.first + k + j]
            if v.x != corners[j][0] or v.y != corners[j][1] or
               v.r != v0.r or v.g != v0.g or v.b != v0.b or v.a != 1.0'f32:
              ok = false; break
          if ok: found = k; break
          k += 3
      if found < 0:
        inc i
        continue
      let v0 = verts[cmd.first + found]
      seg.doClear = true
      seg.clearDepth = true
      seg.clearColor = Color(
        r: uint8(v0.r * 255 + 0.5), g: uint8(v0.g * 255 + 0.5),
        b: uint8(v0.b * 255 + 0.5), a: 255)
      # Drop cmds before this one and the quad itself; keep the rest
      # of this cmd (drawn after the clear) as a new first cmd.
      var rest = cmd
      rest.first = cmd.first + found.int32 + 6
      rest.count = cmd.count - found.int32 - 6
      seg.cmds = seg.cmds[i + 1 .. ^1]
      if rest.count > 0: seg.cmds.insert(rest, 0)
      i = 0 # a later clear in the same segment wins over this one

proc endFrame*() =
  let submitStartNS = getTicksNS()
  defer: frameSubmitMs =
    (getTicksNS() - submitStartNS).float32 / 1.0e6'f32
  inFrame = false
  if cmdBuf == nil:
    finish2DCullingFrame()
    return
  runBeforeBatchHook() # flush pending rlgl vertices into the frame
  flushVrPending()
  applyClearQuads()
  # Prune/merge segments: an empty segment still costs a full
  # render pass (load+store of color and depth on tile GPUs),
  # and a clear-only segment can fold its clear into the next
  # segment on the same target (nothing touched that target in
  # between, by construction). Consecutive segments on the same
  # target merge into one pass. This is what turned a lit frame
  # from 4 passes (clear, shadow, empty, lit) into 2.
  block:
    # Move semantics throughout: segments (and their cmd seqs)
    # are transferred, never copied, between the prune stages.
    var kept: seq[Segment]
    for i in 0 ..< segments.len:
      var seg = move(segments[i])
      if seg.action != nil:
        kept.add move(seg)
        continue
      var hasDraws = false
      for cmd in seg.cmds:
        if cmd.count > 0: hasDraws = true; break
      if not hasDraws and not seg.doClear:
        continue # empty segment: no pass at all
      kept.add move(seg)
    # Transfer clear-only segments into the next same-target
    # segment with draws, then drop the clear-only segment.
    var merged: seq[Segment]
    for i in 0 ..< kept.len:
      var hasDraws = false
      for cmd in kept[i].cmds:
        if cmd.count > 0: hasDraws = true; break
      if kept[i].action == nil and not hasDraws and kept[i].doClear:
        var targetIdx = -1
        for j in i + 1 ..< kept.len:
          if kept[j].action == nil and
             kept[j].targetTex == kept[i].targetTex:
            targetIdx = j
            break
        if targetIdx >= 0:
          if not kept[targetIdx].doClear:
            kept[targetIdx].doClear = true
            kept[targetIdx].clearColor = kept[i].clearColor
            kept[targetIdx].clearDepth =
              kept[targetIdx].clearDepth or kept[i].clearDepth
          continue # clear folded into the later pass
      merged.add move(kept[i])
    # Merge consecutive same-target segments into one pass.
    var final: seq[Segment]
    for i in 0 ..< merged.len:
      var seg = move(merged[i])
      if final.len > 0 and seg.action == nil and
         final[^1].action == nil and
         final[^1].targetTex == seg.targetTex and
         final[^1].targetDepth == seg.targetDepth and
         final[^1].targetFormat == seg.targetFormat and
         final[^1].targetSamples == seg.targetSamples and
         final[^1].targetLayer == seg.targetLayer and
         final[^1].targetMip == seg.targetMip and
         final[^1].isScreen == seg.isScreen:
        if seg.doClear:
          # Clear after earlier draws: earlier draws are erased.
          final[^1].cmds = move(seg.cmds)
          final[^1].doClear = true
          final[^1].clearColor = seg.clearColor
          final[^1].clearDepth = seg.clearDepth
        else:
          final[^1].cmds.add move(seg.cmds)
        final[^1].depthDontCare =
          final[^1].depthDontCare and seg.depthDontCare
      else:
        final.add move(seg)
    segments = move(final)
  if directFrame and (screenshotPath.len > 0 or screenshotToImage or
                      forceOffscreenFrame):
    # Screenshot download / screen blit cannot touch the
    # swapchain texture; execution is deferred, so retarget
    # screen segments to the offscreen and blit for this frame
    # only.
    ensureOffscreen()
    directFrame = false
    for seg in segments.mitems:
      if seg.isScreen and seg.action == nil:
        seg.targetTex = cast[pointer](offscreenTex)
  if frameSkipped:
    discard cancelGPUCommandBuffer(cmdBuf)
    cmdBuf = nil
    finish2DCullingFrame()
    return
  # Upload all of the frame's vertices at once (full batch, then
  # the slim 2D batch's vertices + indices). Buffers only grow;
  # mapping/uploading cycles them, so a frame never waits on the
  # previous frame's draws. Overflow is therefore just growth:
  # uint32 indices have no 64k boundary to flush at.
  frameVertexUploadBytes = verts.len * sizeof(Vert) +
    slimVerts.len * sizeof(SlimVert) +
    slimIndices.len * sizeof(uint32) +
    frameQuadInsts.len * sizeof(QuadInst) +
    frameInstances.len * sizeof(InstanceData)
  frameBoneUploadBytes = 0
  frameDrawCalls = 0
  frameTriangles = 0
  frameVertices = 0
  frameInstancesDrawn = 0
  framePipelineSwitches = 0
  frameTextureBinds = 0
  frameRenderPasses = 0
  frameSegments = 0
  frameUniformBytes = 0
  frameBlit = not directFrame
  frameOpaqueNoBlendDraws = 0
  for seg in segments:
    for cmd in seg.cmds:
      if cmd.noBlend and cmd.count > 0:
        inc frameOpaqueNoBlendDraws
  # One copy pass for every frame upload (full verts, slim
  # verts + indices, instances): capacities and transfer-buffer
  # fills first, then a single pass enqueues all copies.
  var uploads: seq[tuple[transfer, buffer: pointer, size: uint32]]
  proc stageUpload(transfer, buffer: pointer, data: pointer,
                   size: uint32) =
    let mapped = mapGPUTransferBuffer(device,
      cast[GPUTransferBuffer](transfer), true)
    copyMem(mapped, data, size.int)
    unmapGPUTransferBuffer(device, cast[GPUTransferBuffer](transfer))
    uploads.add (transfer, buffer, size)
  if verts.len > 0:
    if verts.len > vertCapacity:
      discard waitForGPUIdle(device)
      if vertBuffer != nil: releaseGPUBuffer(device, vertBuffer)
      if vertTransfer != nil: releaseGPUTransferBuffer(device, vertTransfer)
      vertCapacity = max(verts.len, 8192)
      var bInfo = GPUBufferCreateInfo(
        usage: GPU_BUFFERUSAGE_VERTEX.uint32,
        size: (vertCapacity * sizeof(Vert)).uint32)
      vertBuffer = createGPUBuffer(device, addr bInfo)
      var tInfo = GPUTransferBufferCreateInfo(
        usage: GPU_TRANSFERBUFFERUSAGE_UPLOAD,
        size: (vertCapacity * sizeof(Vert)).uint32)
      vertTransfer = createGPUTransferBuffer(device, addr tInfo)
    stageUpload(cast[pointer](vertTransfer), cast[pointer](vertBuffer),
                addr verts[0], (verts.len * sizeof(Vert)).uint32)
  if slimVerts.len > 0:
    if slimVerts.len > slimVertCapacity:
      discard waitForGPUIdle(device)
      if slimVertBuffer != nil: releaseGPUBuffer(device, slimVertBuffer)
      if slimVertTransfer != nil:
        releaseGPUTransferBuffer(device, slimVertTransfer)
      slimVertCapacity = max(slimVerts.len, 8192)
      var bInfo = GPUBufferCreateInfo(
        usage: GPU_BUFFERUSAGE_VERTEX.uint32,
        size: (slimVertCapacity * sizeof(SlimVert)).uint32)
      slimVertBuffer = createGPUBuffer(device, addr bInfo)
      var tInfo = GPUTransferBufferCreateInfo(
        usage: GPU_TRANSFERBUFFERUSAGE_UPLOAD,
        size: (slimVertCapacity * sizeof(SlimVert)).uint32)
      slimVertTransfer = createGPUTransferBuffer(device, addr tInfo)
    if slimIndices.len > slimIndexCapacity:
      discard waitForGPUIdle(device)
      if slimIndexBuffer != nil:
        releaseGPUBuffer(device, slimIndexBuffer)
      if slimIndexTransfer != nil:
        releaseGPUTransferBuffer(device, slimIndexTransfer)
      slimIndexCapacity = max(slimIndices.len, 12288)
      var bInfo = GPUBufferCreateInfo(
        usage: GPU_BUFFERUSAGE_INDEX.uint32,
        size: (slimIndexCapacity * sizeof(uint32)).uint32)
      slimIndexBuffer = createGPUBuffer(device, addr bInfo)
      var tInfo = GPUTransferBufferCreateInfo(
        usage: GPU_TRANSFERBUFFERUSAGE_UPLOAD,
        size: (slimIndexCapacity * sizeof(uint32)).uint32)
      slimIndexTransfer = createGPUTransferBuffer(device, addr tInfo)
    stageUpload(cast[pointer](slimVertTransfer),
                cast[pointer](slimVertBuffer), addr slimVerts[0],
                (slimVerts.len * sizeof(SlimVert)).uint32)
    stageUpload(cast[pointer](slimIndexTransfer),
                cast[pointer](slimIndexBuffer), addr slimIndices[0],
                (slimIndices.len * sizeof(uint32)).uint32)
  if frameQuadInsts.len > 0:
    if frameQuadInsts.len > quadInstCapacity:
      discard waitForGPUIdle(device)
      if quadInstBuffer != nil:
        releaseGPUBuffer(device, quadInstBuffer)
      if quadInstTransfer != nil:
        releaseGPUTransferBuffer(device, quadInstTransfer)
      quadInstCapacity = max(frameQuadInsts.len, 4096)
      var bInfo = GPUBufferCreateInfo(
        usage: GPU_BUFFERUSAGE_VERTEX.uint32,
        size: (quadInstCapacity * sizeof(QuadInst)).uint32)
      quadInstBuffer = createGPUBuffer(device, addr bInfo)
      var tInfo = GPUTransferBufferCreateInfo(
        usage: GPU_TRANSFERBUFFERUSAGE_UPLOAD,
        size: (quadInstCapacity * sizeof(QuadInst)).uint32)
      quadInstTransfer = createGPUTransferBuffer(device, addr tInfo)
    stageUpload(cast[pointer](quadInstTransfer),
                cast[pointer](quadInstBuffer),
                addr frameQuadInsts[0],
                (frameQuadInsts.len * sizeof(QuadInst)).uint32)
  if frameInstances.len > 0:
    # Instance data for GPU instancing: 80 bytes per instance
    # (transform + tint), uploaded once per frame (buffer only
    # grows and cycles, like the slim batch buffers).
    if frameInstances.len > instanceCapacity:
      discard waitForGPUIdle(device)
      if instanceBuffer != nil:
        releaseGPUBuffer(device, instanceBuffer)
      if instanceTransfer != nil:
        releaseGPUTransferBuffer(device, instanceTransfer)
      instanceCapacity = max(frameInstances.len, 1024)
      var bInfo = GPUBufferCreateInfo(
        usage: GPU_BUFFERUSAGE_VERTEX.uint32,
        size: (instanceCapacity * sizeof(InstanceData)).uint32)
      instanceBuffer = createGPUBuffer(device, addr bInfo)
      var tInfo = GPUTransferBufferCreateInfo(
        usage: GPU_TRANSFERBUFFERUSAGE_UPLOAD,
        size: (instanceCapacity * sizeof(InstanceData)).uint32)
      instanceTransfer = createGPUTransferBuffer(device, addr tInfo)
    stageUpload(cast[pointer](instanceTransfer),
                cast[pointer](instanceBuffer), addr frameInstances[0],
                (frameInstances.len * sizeof(InstanceData)).uint32)
  if uploads.len > 0:
    let copy = beginGPUCopyPass(cmdBuf)
    for up in uploads:
      var src = GPUTransferBufferLocation(
        transferBuffer: cast[ptr GPUTransferBuffer](up.transfer))
      var dst = GPUBufferRegion(
        buffer: cast[ptr GPUBuffer](up.buffer), size: up.size)
      uploadToGPUBuffer(copy, addr src, addr dst, true)
    endGPUCopyPass(copy)
  # Segments (screen / render textures) in the order they were drawn.
  # Depth store decision needs "does a later segment reuse this
  # depth target": precompute suffix flags in one reverse pass
  # instead of slicing/copying the segment seq per segment.
  var laterScreen = newSeq[bool](segments.len)
  var laterSameDepth = newSeq[bool](segments.len)
  block:
    var seenScreen = false
    var seenDepths: seq[pointer]
    for i in countdown(segments.len - 1, 0):
      laterScreen[i] = seenScreen
      laterSameDepth[i] = segments[i].targetDepth in seenDepths
      if segments[i].action == nil:
        if segments[i].isScreen: seenScreen = true
        if segments[i].targetDepth != nil and
           segments[i].targetDepth notin seenDepths:
          seenDepths.add segments[i].targetDepth
  # Safe atlas/sorting pass: stable-sort runs of adjacent
  # proven-opaque instanced-quad cmds (color/SDF kinds, alpha
  # 255, identical blend/scissor/viewport) by texture, so
  # interleaved opaque HUD layers bind each texture once.
  # Transparent or textured-alpha cmds are barriers and never
  # move; relative order of equal textures is preserved.
  for seg in segments.mitems:
    var i = 0
    while i < seg.cmds.len:
      proc opaqueQuad(cmd: DrawCmd): bool =
        if not cmd.quadInst or cmd.count <= 0: return false
        for k in 0 ..< cmd.count:
          let q = frameQuadInsts[cmd.first + k]
          if q.a != 255 or q.params[0] > 0.5 and
             q.params[0] < 2.5: return false
        true
      if not opaqueQuad(seg.cmds[i]):
        inc i; continue
      var j = i + 1
      while j < seg.cmds.len and opaqueQuad(seg.cmds[j]) and
          seg.cmds[j].blendFactors == seg.cmds[i].blendFactors and
          seg.cmds[j].scissor == seg.cmds[i].scissor and
          seg.cmds[j].viewport == seg.cmds[i].viewport and
          seg.cmds[j].viewportOn == seg.cmds[i].viewportOn and
          seg.cmds[j].noBlend == seg.cmds[i].noBlend:
        inc j
      if j - i > 2:
        # insertion sort (stable, runs are short)
        for a in i + 1 ..< j:
          var b = a
          while b > i and cast[uint](seg.cmds[b].tex) <
                          cast[uint](seg.cmds[b - 1].tex):
            swap(seg.cmds[b], seg.cmds[b - 1])
            dec b
      i = j
  var lastPipeline: pointer
  var lastTex: pointer
  for segIdx, seg in segments:
    inc frameSegments
    if seg.action != nil:
      seg.action(cmdBuf) # queued rlgl GPU operation, in order
      continue
    if seg.targetTex == nil: continue
    if seg.targetDepth == nil:
      # SDL dereferences the depth texture without a null check
      # (SIGSEGV at texture+8, seen on the A17 showcase): a
      # failed depth-texture creation must degrade to a skipped
      # pass with a log line, never crash the app. Screen depth
      # is retried next frame by ensureScreenTextures.
      if not nilDepthLogged:
        nilDepthLogged = true
        logMsg("render pass skipped: depth texture is nil " &
          "(creation failed earlier; see texture log above)")
      continue
    let isMsaaScreen = msaaTex != nil and
      seg.targetTex == cast[pointer](msaaTex)
    let isMsaaScene = sceneResolveTex != nil and
      seg.targetTex == cast[pointer](sceneTex)
    let resolveTex = if isMsaaScreen: offscreenTex
                     elif isMsaaScene: sceneResolveTex
                     else: nil
    var color = GPUColorTargetInfo(
      texture: cast[ptr GPUTexture](seg.targetTex),
      mipLevel: seg.targetMip.uint32,
      layerOrDepthPlane: seg.targetLayer.uint32,
      clearColor: FColor(r: seg.clearColor.r.float32 / 255,
        g: seg.clearColor.g.float32 / 255,
        b: seg.clearColor.b.float32 / 255,
        a: seg.clearColor.a.float32 / 255),
      loadOp: if seg.doClear: GPU_LOADOP_CLEAR else: GPU_LOADOP_LOAD,
      storeOp: if resolveTex != nil: GPU_STOREOP_RESOLVE_AND_STORE
               else: GPU_STOREOP_STORE,
      resolveTexture: cast[ptr GPUTexture](resolveTex),
      # Cycling is only legal with LOADOP_CLEAR (SDL asserts
      # otherwise); LOAD segments (VR distortion composite,
      # returning from a render texture) must not cycle.
      cycle: seg.doClear and not (directFrame and seg.isScreen))
    let firstForTarget = seg.targetDepth notin depthClearedTargets
    if firstForTarget: depthClearedTargets.add seg.targetDepth
    var depth = GPUDepthStencilTargetInfo(
      texture: cast[ptr GPUTexture](seg.targetDepth), clearDepth: 1,
      # A color clear also clears depth (raylib's ClearBackground is
      # glClear(COLOR|DEPTH)); first use of a target clears too.
      loadOp: if firstForTarget or seg.doClear or seg.clearDepth:
                GPU_LOADOP_CLEAR
              else: GPU_LOADOP_LOAD,
      # Screen depth is never sampled after the frame; storing it
      # writes the full depth buffer to memory on tile GPUs.
      storeOp: if seg.depthDontCare or
                   (seg.isScreen and not laterScreen[segIdx]) or
                   (sceneDepthTex != nil and
                    seg.targetDepth == cast[pointer](sceneDepthTex) and
                    not laterSameDepth[segIdx]):
                 GPU_STOREOP_DONT_CARE
               else: GPU_STOREOP_STORE,
      stencilLoadOp: GPU_LOADOP_DONT_CARE,
      stencilStoreOp: GPU_STOREOP_DONT_CARE,
      cycle: firstForTarget or seg.doClear or seg.clearDepth)
    inc frameRenderPasses
    lastPipeline = nil
    lastTex = nil
    # Submit state dedupe, reset every render pass (state does
    # not carry across passes, actions or target switches):
    # pipeline, viewport, scissor, vertex/index bindings,
    # sampler/storage bindings and uniform pushes are only
    # re-issued when they actually change.
    var boundViewport: array[4, int]
    var boundViewportValid = false
    var boundScissor: array[4, int]
    var boundScissorValid = false
    var boundVertBuf: array[2, pointer]
    var boundVertOff: array[2, uint32]
    var boundVertCount = 0
    var boundIndexBuf: pointer
    var boundIndexOff: uint32
    var boundIndex32 = false
    var boundIndexValid = false
    var boundFragTex, boundFragSampler: pointer
    var boundFragValid = false
    var boundCustomFrag: tuple[shader, tex, sampler: pointer,
                               extra: int32]
    var boundCustomFragValid = false
    var boundCustomVert: tuple[shader: pointer, extra: int32]
    var boundCustomVertValid = false
    var boundVertStorage, boundFragStorage: int32 = -2
    var pushedVertUniforms, pushedFragUniforms: pointer
    var pushedStaticUniforms: array[160, uint8]
    var pushedStaticValid = false
    let pass = beginGPURenderPass(cmdBuf, addr color, 1, addr depth)
    if pass == nil:
      logMsg("beginGPURenderPass failed: " & $getError())
      continue
    var binding = GPUBufferBinding(
      buffer: cast[ptr GPUBuffer](vertBuffer))
    for cmd in seg.cmds:
      if cmd.count == 0: continue
      inc frameDrawCalls
      let inst = max(cmd.instanceCount, 1)
      frameInstancesDrawn += inst
      if cmd.quadInst:
        frameVertices += cmd.count * 4
        frameTriangles += cmd.count * 2
      else:
        frameVertices += cmd.count * inst
        if cmd.prim == pkTri:
          frameTriangles += (cmd.count div 3) * inst
      lastTex = cmd.tex
      let pipe = pipelineFor(cmd, seg)
      if cast[pointer](pipe) != lastPipeline:
        inc framePipelineSwitches
        lastPipeline = cast[pointer](pipe)
        bindGPUGraphicsPipeline(pass, pipe)
        # SDL's WebGPU backend clears sampler/storage-texture
        # bindings on every pipeline bind and derives the
        # pipeline layout from the binds current at first draw.
        # Our dedupe must not skip re-binding after a switch, or
        # the pipeline is created with an empty/mismatched
        # bind-group layout (validation error in the browser).
        boundFragValid = false
        boundCustomFragValid = false
        boundCustomVertValid = false
        boundVertStorage = -2
        boundFragStorage = -2
      if driverName == "webgpu" and dummyStorageBuf != nil:
        # SDL 3.5.2's WebGPU backend does NOT clear storage
        # buffer bindings on pipeline bind (its
        # ClearRenderPassBindings clears textures/samplers and
        # storage textures, but not storage buffers; the compute
        # version clears them). A storage buffer bound once
        # (e.g. the lights SSBO in the lit pass) therefore leaks
        # into every later draw of the frame: SDL infers a bind
        # group layout with an extra storage entry for pipelines
        # created without one, swaps the layout under the frozen
        # WGPU pipeline, and the whole command buffer becomes
        # invalid (canvas freezes on the previous frame). There
        # is no SDL_GPU unbind, so make the leak uniform instead:
        # every draw without real storage buffers binds the dummy
        # in both stages, so every pipeline is born with the
        # storage entry in its layout and the inferred layout
        # never changes shape. Draws with real storage bind it
        # below (same entry type, same layout shape).
        if cmdVertStorage(cmd).len == 0 and
           boundVertStorage != -3:
          boundVertStorage = -3
          var dummy = dummyStorageBuf
          bindGPUVertexStorageBuffers(pass, 0, addr dummy, 1)
        if cmdFragStorage(cmd).len == 0 and
           boundFragStorage != -3:
          boundFragStorage = -3
          var dummy = dummyStorageBuf
          bindGPUFragmentStorageBuffers(pass, 0, addr dummy, 1)
      # Clamp to the target: SDL asserts on oversized viewports
      # (e.g. a screen-sized rlViewport while rendering to a
      # smaller framebuffer).
      let vpRect = if cmd.viewportOn:
          let vx = clamp(cmd.viewport[0].int, 0, seg.targetW)
          let vy = clamp(cmd.viewport[1].int, 0, seg.targetH)
          [vx, vy, clamp(cmd.viewport[2].int, 0, seg.targetW - vx),
           clamp(cmd.viewport[3].int, 0, seg.targetH - vy)]
        else:
          [0, 0, seg.targetW, seg.targetH]
      if not boundViewportValid or boundViewport != vpRect:
        boundViewport = vpRect
        boundViewportValid = true
        var vp = GPUViewport(x: vpRect[0].cfloat, y: vpRect[1].cfloat,
          w: vpRect[2].cfloat, h: vpRect[3].cfloat,
          minDepth: 0, maxDepth: 1)
        setGPUViewport(pass, addr vp)
      let scRect = if cmd.scissorOn:
          let sx = clamp(cmd.scissor[0].int, 0, seg.targetW)
          let sy = clamp(cmd.scissor[1].int, 0, seg.targetH)
          [sx, sy, clamp(cmd.scissor[2].int, 0, seg.targetW - sx),
           clamp(cmd.scissor[3].int, 0, seg.targetH - sy)]
        else:
          [0, 0, seg.targetW, seg.targetH]
      if not boundScissorValid or boundScissor != scRect:
        boundScissor = scRect
        boundScissorValid = true
        var r = Rect(x: scRect[0].cint, y: scRect[1].cint,
          w: scRect[2].cint, h: scRect[3].cint)
        setGPUScissor(pass, addr r)
      # Internal GPU skinning: the bone matrices are appended to
      # the variant's vertex uniform block (zero-padded to its
      # capacity, so out-of-range bone ids contribute nothing,
      # like the CPU path). Pushed below instead of the plain
      # vertex uniform snapshot / static uniforms.
      let skinBones = cmdSkinBones(cmd)
      let skinPush = cmd.staticBuf != nil and skinBones.len > 0 and
                     cmd.skinBoneCapacity > 0
      if cmd.shader != nil:
        if not skinPush and cmd.vertUniforms != nil and
           cmd.vertUniforms[].len > 0 and
           pushedVertUniforms != cast[pointer](cmd.vertUniforms):
          pushedVertUniforms = cast[pointer](cmd.vertUniforms)
          pushedStaticValid = false
          frameUniformBytes += cmd.vertUniforms[].len
          pushGPUVertexUniformData(cmdBuf, 0,
            unsafeAddr cmd.vertUniforms[][0],
            cmd.vertUniforms[].len.uint32)
        if cmd.fragUniforms != nil and cmd.fragUniforms[].len > 0 and
           pushedFragUniforms != cast[pointer](cmd.fragUniforms):
          pushedFragUniforms = cast[pointer](cmd.fragUniforms)
          frameUniformBytes += cmd.fragUniforms[].len
          pushGPUFragmentUniformData(cmdBuf, 0,
            unsafeAddr cmd.fragUniforms[][0],
            cmd.fragUniforms[].len.uint32)
        # Bind every sampler the shader declared, per stage:
        # fragment slot 0 is the drawn texture, extra slots come
        # from SetShaderValueTexture / material maps / rlgl units,
        # gaps get a 1x1 white dummy (a cube dummy for samplerCube)
        # so the pipeline never sees an unbound sampler or a
        # descriptor type mismatch. Identical signatures skip the
        # rebuild + bind (the common case inside the lights
        # passes and repeated material draws).
        let dummySampler = samplerFor(TEXTURE_FILTER_POINT.ord,
                                      TEXTURE_WRAP_CLAMP.ord)
        for vertexStage in [false, true]:
          let nSamplers = if vertexStage: cmd.shader.vertSamplers
                          else: cmd.shader.fragSamplers
          if nSamplers <= 0: continue
          if vertexStage:
            let sig = (cast[pointer](cmd.shader), cmd.extraTexIndex)
            if boundCustomVertValid and boundCustomVert == sig:
              continue
            boundCustomVert = sig
            boundCustomVertValid = true
          else:
            let sig = (cast[pointer](cmd.shader), cmd.tex,
                       cmd.sampler, cmd.extraTexIndex)
            if boundCustomFragValid and boundCustomFrag == sig:
              continue
            boundCustomFrag = sig
            boundCustomFragValid = true
            boundFragValid = false
            inc frameTextureBinds
          let cubeMask = if vertexStage: cmd.shader.vertCubeMask
                         else: cmd.shader.fragCubeMask
          var bindings = newSeq[GPUTextureSamplerBinding](nSamplers)
          for slot in 0 ..< nSamplers:
            let isCube = slot < 32 and
              (cubeMask and (1'u32 shl slot)) != 0
            bindings[slot] = GPUTextureSamplerBinding(
              texture: cast[ptr GPUTexture](
                if isCube and dummyCubeTex != nil: dummyCubeTex
                else: dummyTex),
              sampler: cast[ptr GPUSampler](dummySampler))
          if not vertexStage and cmd.tex != nil:
            bindings[0] = GPUTextureSamplerBinding(
              texture: cast[ptr GPUTexture](cmd.tex),
              sampler: cast[ptr GPUSampler](
                if cmd.sampler != nil: cmd.sampler
                else: dummySampler))
          for extra in cmdExtra(cmd):
            if extra.vertex == vertexStage and extra.slot >= 0 and
               extra.slot < nSamplers and extra.tex != nil:
              bindings[extra.slot] = GPUTextureSamplerBinding(
                texture: cast[ptr GPUTexture](extra.tex),
                sampler: cast[ptr GPUSampler](
                  if extra.sampler != nil: extra.sampler
                  else: dummySampler))
          if vertexStage:
            bindGPUVertexSamplers(pass, 0, addr bindings[0],
                                  nSamplers.uint32)
          else:
            bindGPUFragmentSamplers(pass, 0, addr bindings[0],
                                    nSamplers.uint32)
        # Storage buffers (SSBO blocks in graphics shaders): the
        # buffers rlBindShaderBuffer bound, by GLSL binding index;
        # unbound blocks get a zeroed dummy instead of a missing
        # descriptor.
        let vertStorage = cmdVertStorage(cmd)
        if vertStorage.len > 0 and
           boundVertStorage != cmd.vertStorageIndex:
          boundVertStorage = cmd.vertStorageIndex
          var bufs = newSeq[GPUBuffer](vertStorage.len)
          for i, b in vertStorage:
            if b == nil and not dummyStorageWarned:
              dummyStorageWarned = true
              logMsg("WARNING: vertex shader storage block has no " &
                "buffer bound (rlBindShaderBuffer); binding zeroed " &
                "dummy, the block will read as zeros")
            bufs[i] = cast[GPUBuffer](
              if b != nil: b else: cast[pointer](dummyStorageBuf))
          bindGPUVertexStorageBuffers(pass, 0, addr bufs[0],
                                      bufs.len.uint32)
        let fragStorage = cmdFragStorage(cmd)
        if fragStorage.len > 0 and
           boundFragStorage != cmd.fragStorageIndex:
          boundFragStorage = cmd.fragStorageIndex
          var bufs = newSeq[GPUBuffer](fragStorage.len)
          for i, b in fragStorage:
            if b == nil and not dummyStorageWarned:
              dummyStorageWarned = true
              logMsg("WARNING: fragment shader storage block has " &
                "no buffer bound (rlBindShaderBuffer); binding " &
                "zeroed dummy, the block will read as zeros")
            bufs[i] = cast[GPUBuffer](
              if b != nil: b else: cast[pointer](dummyStorageBuf))
          bindGPUFragmentStorageBuffers(pass, 0, addr bufs[0],
                                        bufs.len.uint32)
      elif cmd.quadInst:
        # Unified quad fragment always samples: bind the drawn
        # texture or the white dummy (color/SDF kinds ignore it,
        # which is what lets shapes share the pipeline/atlas).
        # Color/SDF quads ignore the sample: any sampler already
        # bound this pass satisfies the descriptor, so only the
        # first such quad binds the dummy.
        let qTex = if cmd.tex != nil: cmd.tex
                   elif boundFragValid: boundFragTex
                   else: cast[pointer](dummyTex)
        let qSampler = if cmd.sampler != nil: cmd.sampler
                       elif cmd.tex == nil and boundFragValid:
                         boundFragSampler
                       else: samplerFor(TEXTURE_FILTER_POINT.ord,
                                        TEXTURE_WRAP_CLAMP.ord)
        if not boundFragValid or boundFragTex != qTex or
           boundFragSampler != qSampler:
          boundFragTex = qTex
          boundFragSampler = qSampler
          boundFragValid = true
          boundCustomFragValid = false
          inc frameTextureBinds
          var sb = GPUTextureSamplerBinding(
            texture: cast[ptr GPUTexture](qTex),
            sampler: cast[ptr GPUSampler](qSampler))
          bindGPUFragmentSamplers(pass, 0, addr sb, 1)
      elif cmd.texKind != tkNone and cmd.tex != nil:
        if not boundFragValid or boundFragTex != cmd.tex or
           boundFragSampler != cmd.sampler:
          boundFragTex = cmd.tex
          boundFragSampler = cmd.sampler
          boundFragValid = true
          boundCustomFragValid = false
          inc frameTextureBinds
          var sb = GPUTextureSamplerBinding(
            texture: cast[ptr GPUTexture](cmd.tex),
            sampler: cast[ptr GPUSampler](cmd.sampler))
          bindGPUFragmentSamplers(pass, 0, addr sb, 1)
      # Vertex/index binding dedupe helpers (closures over the
      # per-pass bound state declared above).
      proc bindVerts(buf0: pointer, off0: uint32,
                     buf1: pointer = nil, off1: uint32 = 0) =
        let count = if buf1 != nil: 2 else: 1
        if boundVertCount == count and boundVertBuf[0] == buf0 and
           boundVertOff[0] == off0 and
           (count == 1 or (boundVertBuf[1] == buf1 and
                           boundVertOff[1] == off1)):
          return
        boundVertCount = count
        boundVertBuf = [buf0, buf1]
        boundVertOff = [off0, off1]
        var bindings: array[2, GPUBufferBinding]
        bindings[0] = GPUBufferBinding(
          buffer: cast[ptr GPUBuffer](buf0), offset: off0)
        bindings[1] = GPUBufferBinding(
          buffer: cast[ptr GPUBuffer](buf1), offset: off1)
        bindGPUVertexBuffers(pass, 0, addr bindings[0], count.uint32)
      proc bindIndex(buf: pointer, off: uint32, is32: bool) =
        if boundIndexValid and boundIndexBuf == buf and
           boundIndexOff == off and boundIndex32 == is32:
          return
        boundIndexValid = true
        boundIndexBuf = buf
        boundIndexOff = off
        boundIndex32 = is32
        var indexBinding = GPUBufferBinding(
          buffer: cast[ptr GPUBuffer](buf), offset: off)
        bindGPUIndexBuffer(pass, addr indexBinding,
          if is32: GPU_INDEXELEMENTSIZE_32BIT
          else: GPU_INDEXELEMENTSIZE_16BIT)
      if cmd.staticBuf != nil:
        let variantShader = if cmd.shader != nil:
              cmd.shader.variants[cmd.variant].shader
            else: nil
        let staticUniforms = cmdStaticUniforms(cmd)
        if skinPush:
          # Uniform block prefix (the shader snapshot for a custom
          # variant, the embedded static uniforms otherwise) plus
          # the bone matrices at skinBoneOffset.
          let prefixLen = if variantShader != nil and
                               cmd.vertUniforms != nil:
                            cmd.vertUniforms[].len
                          else: 160
          let total = cmd.skinBoneOffset + cmd.skinBoneCapacity * 64
          pushScratch.setLen(total)
          for i in 0 ..< total: pushScratch[i] = 0
          if variantShader != nil and cmd.vertUniforms != nil and
             prefixLen > 0:
            copyMem(addr pushScratch[0],
                    unsafeAddr cmd.vertUniforms[][0],
                    min(prefixLen, total))
          else:
            copyMem(addr pushScratch[0],
                    unsafeAddr staticUniforms[0],
                    min(prefixLen, total))
          let nBones = min(skinBones.len, cmd.skinBoneCapacity)
          copyMem(addr pushScratch[cmd.skinBoneOffset],
                  unsafeAddr skinBones[0], nBones * 64)
          frameBoneUploadBytes += cmd.skinBoneCapacity * 64
          frameUniformBytes += total
          pushedVertUniforms = nil
          pushedStaticValid = false
          pushGPUVertexUniformData(cmdBuf, 0,
            unsafeAddr pushScratch[0], total.uint32)
        elif variantShader == nil:
          # Embedded default VS family (default material, or
          # fragment-only passthrough via params.x): the
          # mvp/matModel/colDiffuse/params block. A custom variant
          # instead reads the shader's own uniform snapshot,
          # already pushed above (pushing this too would clobber
          # vertex uniform slot 0). Identical blocks (the merged
          # auto-instanced case) push once.
          if not pushedStaticValid or
             pushedStaticUniforms != staticUniforms:
            pushedStaticUniforms = staticUniforms
            pushedStaticValid = true
            pushedVertUniforms = nil
            frameUniformBytes += 160
            pushGPUVertexUniformData(cmdBuf, 0,
              unsafeAddr staticUniforms[0], 160)
        let numInstances = max(cmd.instanceCount, 1).uint32
        if cmd.instanceCount > 0:
          bindVerts(cmd.staticBuf, 0, cast[pointer](instanceBuffer),
                    (cmd.instanceFirst * sizeof(InstanceData)).uint32)
        else:
          bindVerts(cmd.staticBuf, 0)
        if cmd.staticIndexBuf != nil:
          bindIndex(cmd.staticIndexBuf, 0, cmd.staticIndex32)
          drawGPUIndexedPrimitives(pass, cmd.count.uint32,
                                   numInstances, 0, 0, 0)
        else:
          drawGPUPrimitives(pass, cmd.count.uint32, numInstances,
                            0, 0)
      elif cmd.quadInst:
        bindVerts(cast[pointer](unitQuadBuffer), 0,
                  cast[pointer](quadInstBuffer),
                  (cmd.first * sizeof(QuadInst)).uint32)
        bindIndex(cast[pointer](unitQuadIndexBuffer), 0, false)
        drawGPUIndexedPrimitives(pass, 6, cmd.count.uint32,
                                 0, 0, 0)
      elif cmd.slim:
        bindVerts(cast[pointer](slimVertBuffer), 0)
        # Index offset stays 0 and firstIndex carries cmd.first:
        # SDL's WebGPU backend calls SetIndexBuffer(offset,
        # buffer.size), so any nonzero offset makes
        # offset+size exceed the buffer (validation error).
        bindIndex(cast[pointer](slimIndexBuffer), 0, true)
        drawGPUIndexedPrimitives(pass, cmd.count.uint32, 1,
                                 cmd.first.uint32, 0, 0)
      else:
        bindVerts(cast[pointer](vertBuffer),
                  (cmd.first * sizeof(Vert)).uint32)
        drawGPUPrimitives(pass, cmd.count.uint32, 1, 0, 0)
    endGPURenderPass(pass)
  # Blit offscreen -> swapchain (skipped when rendering direct).
  if not directFrame:
    var blit: GPUBlitInfo
    blit.source = GPUBlitRegion(texture: cast[ptr GPUTexture](offscreenTex),
      w: swapW, h: swapH)
    blit.destination = GPUBlitRegion(
      texture: cast[ptr GPUTexture](swapTex), w: swapW, h: swapH)
    blit.loadOp = GPU_LOADOP_DONT_CARE
    blit.filter = GPU_FILTER_NEAREST
    blitGPUTexture(cmdBuf, addr blit)
  # Screenshot: download the offscreen texture in the same command buffer.
  var shotTb: GPUTransferBuffer
  if screenshotPath.len > 0 or screenshotToImage:
    let size = (offscreenW * offscreenH * 4).uint32
    var tbInfo = GPUTransferBufferCreateInfo(
      usage: GPU_TRANSFERBUFFERUSAGE_DOWNLOAD, size: size)
    shotTb = createGPUTransferBuffer(device, addr tbInfo)
    let copy = beginGPUCopyPass(cmdBuf)
    var src = GPUTextureRegion(
      texture: cast[ptr GPUTexture](offscreenTex),
      w: offscreenW.uint32, h: offscreenH.uint32, d: 1)
    var dst = GPUTextureTransferInfo(
      transferBuffer: cast[ptr GPUTransferBuffer](shotTb),
      pixelsPerRow: offscreenW.uint32, rowsPerLayer: offscreenH.uint32)
    downloadFromGPUTexture(copy, addr src, addr dst)
    endGPUCopyPass(copy)
  if shotTb != nil:
    let fence = submitGPUCommandBufferAndAcquireFence(cmdBuf)
    var fences = [fence]
    discard waitForGPUFences(device, true, fences)
    releaseGPUFence(device, fence)
    let size = offscreenW * offscreenH * 4
    let mapped = mapGPUTransferBuffer(device, shotTb, false)
    var pixels = newSeq[uint8](size)
    copyMem(addr pixels[0], mapped, size)
    unmapGPUTransferBuffer(device, shotTb)
    releaseGPUTransferBuffer(device, shotTb)
    # swapFormat may be BGRA: detect it from the format name.
    let swapRB = swapFormat == GPU_TEXTUREFORMAT_B8G8R8A8_UNORM or
                 swapFormat == GPU_TEXTUREFORMAT_B8G8R8A8_UNORM_SRGB
    if screenshotToImage:
      if swapRB:
        for i in countup(0, size - 4, 4): swap(pixels[i], pixels[i + 2])
      screenshotImage = Image(data: pixels, width: offscreenW,
        height: offscreenH, mipmaps: 1,
        format: PIXELFORMAT_UNCOMPRESSED_R8G8B8A8.ord)
      screenshotToImage = false
    if screenshotPath.len > 0:
      if savePng(screenshotPath, pixels, offscreenW, offscreenH, swapRB):
        logMsg("screenshot saved: " & screenshotPath)
      screenshotPath = ""
  else:
    discard submitGPUCommandBuffer(cmdBuf)
  cmdBuf = nil
  swapTex = nil
  flushPendingStaticRelease()
  verts.setLen(0)
  slimVerts.setLen(0)
  slimIndices.setLen(0)
  frameQuadInsts.setLen(0)
  frameInstances.setLen(0)
  frameStaticUniforms.setLen(0)
  frameCmdExtras.setLen(0)
  frameCmdStorage.setLen(0)
  frameCmdSkinBones.setLen(0)
  segments.setLen(0)
  depthClearedTargets.setLen(0)
  finish2DCullingFrame()

proc captureScreenImage*(): Image =
  ## Outside the frame: downloads the last presented frame's
  ## offscreen. With direct-to-swapchain rendering (the default)
  ## there is no offscreen copy of a normal frame, so this
  ## returns an empty image unless FLAG_OFFSCREEN_HINT or MSAA
  ## kept the offscreen path; capture inside the frame instead
  ## (LoadImageFromScreen + GetScreenshotImage).
  if offscreenTex == nil: return Image()
  var pixels = downloadPixels(offscreenTex, offscreenW, offscreenH)
  if swapFormat == GPU_TEXTUREFORMAT_B8G8R8A8_UNORM or
     swapFormat == GPU_TEXTUREFORMAT_B8G8R8A8_UNORM_SRGB:
    for i in countup(0, pixels.len - 4, 4): swap(pixels[i], pixels[i + 2])
  Image(data: pixels, width: offscreenW, height: offscreenH, mipmaps: 1,
        format: PIXELFORMAT_UNCOMPRESSED_R8G8B8A8.ord)

# stb_image / stb_image_write (vendor) to load/save images. The
# implementations live here (backend is imported by text, images and
# textures alike) so every module can declare the stb_image entry
# points it needs without import cycles or duplicate symbols.
{.compile: "vendor/stb_image_impl.c".}
{.compile: "vendor/stb_image_write_impl.c".}
proc stbiWritePng(filename: cstring, w, h, comp: cint, data: pointer,
                  stride: cint): cint
  {.importc: "stbi_write_png", cdecl.}

proc savePng*(path: string, pixels: seq[uint8], w, h: int,
              swapRB: bool): bool =
  var px = pixels
  if swapRB:
    for i in countup(0, px.len - 4, 4): swap(px[i], px[i + 2])
  stbiWritePng(path.cstring, w.cint, h.cint, 4, addr px[0],
               (w * 4).cint) != 0

# ------------------------------------------------- debug overlay stats
type FrameStats* = object
  ## Snapshot for the debug overlay (debugoverlay.nim). All values
  ## are measured, never estimated, except textureBytes (w*h*bpp
  ## of registered textures, no mip chain accounting).
  drawCalls*, triangles*, vertices*, instances*: int
  pipelineSwitches*, textureBinds*, renderPasses*, segments*: int
  vertexUploadBytes*, boneUploadBytes*, uniformBytes*: int
  opaqueNoBlendDraws*: int
  culling2dDrawn*, culling2dCulled*: int ## gated 2D draws
    ## drawn/culled in the last completed frame
  blit*, directSwapchain*: bool
  cpuRecordMs*, submitMs*: float32
  staticBufferCount*, staticBufferBytes*: int
  textureCount*, textureBytes*: int
  pipelineCount*, samplerCount*: int
  batchBufferBytes*: int ## frame batch buffer capacities

proc frameStats*(): FrameStats =
  result = FrameStats(
    drawCalls: frameDrawCalls, triangles: frameTriangles,
    vertices: frameVertices, instances: frameInstancesDrawn,
    pipelineSwitches: framePipelineSwitches,
    textureBinds: frameTextureBinds,
    renderPasses: frameRenderPasses, segments: frameSegments,
    vertexUploadBytes: frameVertexUploadBytes,
    boneUploadBytes: frameBoneUploadBytes,
    uniformBytes: frameUniformBytes,
    opaqueNoBlendDraws: frameOpaqueNoBlendDraws,
    culling2dDrawn: Get2DDrawnCount(),
    culling2dCulled: Get2DCulledCount(),
    blit: frameBlit, directSwapchain: frameDirectSwapchain,
    cpuRecordMs: frameCpuRecordMs, submitMs: frameSubmitMs,
    pipelineCount: pipelines.len, samplerCount: samplers.len,
    batchBufferBytes: vertCapacity * sizeof(Vert) +
      slimVertCapacity * sizeof(SlimVert) +
      slimIndexCapacity * sizeof(uint32) +
      quadInstCapacity * sizeof(QuadInst) +
      instanceCapacity * sizeof(InstanceData))
  for _, buf in staticBuffers:
    inc result.staticBufferCount
    result.staticBufferBytes += buf.bytes + buf.fullBytes
  for _, tex in textureIdRegistry:
    inc result.textureCount
    let bpp = case tex.gpuFormat
      of GPU_TEXTUREFORMAT_R8_UNORM: 1
      of GPU_TEXTUREFORMAT_R8G8_UNORM,
         GPU_TEXTUREFORMAT_D16_UNORM: 2
      of GPU_TEXTUREFORMAT_R16G16B16A16_FLOAT,
         GPU_TEXTUREFORMAT_R32G32B32A32_FLOAT: 8
      else: 4
    result.textureBytes += tex.w * tex.h * bpp
