## backend.nim — rayndl's low-level layer on top of SDL_GPU.
##
## Design decisions (see README):
## - Forced driver: "vulkan" (Linux/Android/Windows), "metal" (macOS),
##   falling back to SDL's default if the forced one fails.
## - Optional Vulkan features disabled (the Galaxy A17's Mali-G68 does
##   not support shaderClipDistance, which SDL requires by default).
## - Custom batching: vertices accumulated on the CPU during the
##   frame and uploaded at once in EndDrawing; 2D/3D projection on
##   the CPU, a real depth buffer in 3D mode. Each vertex also
##   carries the raylib vertex attributes (model-space position,
##   normal, tangent, second UV set, bone ids/weights and the
##   instance transform) so custom vertex shaders see real data;
##   pipelines only declare the attributes the active vertex
##   shader actually inputs (CustomShader.attribMask).
## - The screen is rendered to an offscreen texture and then blitted
##   to the swapchain: one blit per frame, in exchange for reliable
##   TakeScreenshot/LoadImageFromScreen on any driver.
## - MSAA 4x when FLAG_MSAA_4X_HINT is set and the format supports it
##   (resolving into the offscreen texture); MAILBOX present when
##   supported, otherwise VSYNC.
## - Text input is started at InitWindow (GetCharPressed consumes
##   SDL_EVENT_TEXT_INPUT), but with SDL_HINT_ENABLE_SCREEN_KEYBOARD
##   set to "0" first, so the on-screen keyboard never pops up by
##   itself on mobile; ShowMobileKeyboard() (mobile.nim) flips the
##   hint and re-starts text input when the app actually wants it.

import std/[math, os, sequtils, strformat, tables]
import sdl3 except Color, GamepadButton, GamepadAxis, Texture, BlendMode, PixelFormat
import ./types
import ./shaders


type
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
    extraTextures*: seq[ShaderTexBinding]
    valid*: bool
  DrawCmd* = object
    first*, count*: int
    prim*: PrimKind
    texKind*: TexKind
    tex*: pointer
    sampler*: pointer
    depthTest*, depthWrite*: bool
    blend*: int
    blendFactors*: array[6, int] ## GL srcRGB,dstRGB,srcA,dstA,eqRGB,eqA
    scissorOn*: bool
    scissor*: array[4, int]
    # rlgl state (see rlgl.nim); defaults are the zero values below
    # except colorMask, which batchBegin/batchBeginEx always set.
    cullMode*: int               ## 0 = none, 1 = front, 2 = back
    colorMask*: uint8            ## RGBA write mask bits (0xF = all)
    viewportOn*: bool
    viewport*: array[4, int]     ## SDL coords (origin top-left)
    shader*: CustomShader        ## nil = default shaders
    vertUniforms*, fragUniforms*: seq[uint8] ## snapshot at draw time
    staticBuf*: pointer ## persistent GPU vertex buffer (static mesh);
                        ## nil = CPU batch buffer, first/count index it
    staticUniforms*: seq[uint8] ## mvp/matModel/colDiffuse for static VS
    extraTex*: seq[ShaderTexBinding]
    vertStorage*, fragStorage*: seq[pointer] ## SSBOs bound at draw time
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
  Mat4* = array[16, float32] ## column-major
  RegisteredTexture* = object
    ## A GPU texture reachable by its public id (see the registry
    ## comment at textureIdRegistry below).
    tex*: pointer      ## SDL_GPUTexture*
    sampler*: pointer  ## SDL_GPUSampler* (may be nil)
    w*, h*: int
    gpuFormat*: GPUTextureFormat
    isDepth*: bool
    isCube*: bool
  RegisteredFramebuffer* = object
    colorTexId*: uint32
    depthTexId*: uint32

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
  depthClearedTargets: seq[pointer]
  directFrame: bool ## screen segments target the swapchain directly

  verts*: seq[Vert]
  segments*: seq[Segment]
  targetStack*: seq[Target]
  cam2dStack*: seq[Camera2D]
  scissorStack*: seq[array[4, int]] ## w<0 = disabled
  blendMode*: int
  # Custom blend factors in OpenGL constants (rlgl rlSetBlendFactors*).
  customBlendSingle*: array[3, int] = [0x0302, 0x0303, 0x8006]
  customBlendSeparate*: array[6, int] =
    [0x0302, 0x0303, 0x0302, 0x0303, 0x8006, 0x8006]
  activeShader*: CustomShader
  shaderStack*: seq[CustomShader]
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
  pipelines: Table[string, GPUGraphicsPipeline]
  samplers: Table[string, pointer]
  shaderVert, shaderColor, shaderTex, shaderAlpha: GPUShader
  shaderStaticVert: GPUShader ## static-mesh VS (MVP on GPU)
  staticBuffers: Table[uint32, tuple[buf: pointer, count: int]]
  pendingStaticRelease: seq[pointer] ## freed after frame submit
    ## (draws are deferred; UnloadMesh may run before EndDrawing)
    ## UploadMesh GPU buffers by mesh vaoId (copies of a Mesh share
    ## the id, so the buffer lives here, not in the Mesh object)
  frameVertexUploadBytes*: int ## CPU-batch bytes uploaded last frame
  staticUploadBytesTotal*: int ## cumulative static-mesh upload bytes
  dummyTex: GPUTexture ## 1x1 white, fills unbound custom-shader samplers
  dummyCubeTex: GPUTexture ## 1x1 white cube, for unbound samplerCube
  dummyStorageBuf: GPUBuffer ## zeroed SSBO for unbound storage blocks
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

proc unregisterTextureId*(id: uint32, tex: pointer = nil) =
  ## Drop the registration; with `tex` given, only when it still
  ## points at that GPU texture (a recreated texture may have
  ## re-registered the same id already).
  if id in textureIdRegistry and
     (tex == nil or textureIdRegistry[id].tex == tex):
    textureIdRegistry.del(id)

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
  ## kind: 0=vert 1=color 2=tex 3=alpha 4=static vert.
  ## Format chosen by device support.
  let formats = getGPUShaderFormats(device)
  var info: GPUShaderCreateInfo
  info.stage = stage
  info.numSamplers = samplers
  info.numUniformBuffers = uniforms
  if (formats and GPU_SHADERFORMAT_SPIRV.uint32) != 0:
    let (data, len) = case kind
      of 0: (unsafeAddr vertSpirv[0], vertSpirv.len)
      of 1: (unsafeAddr colorSpirv[0], colorSpirv.len)
      of 2: (unsafeAddr texSpirv[0], texSpirv.len)
      of 4: (unsafeAddr staticVertSpirv[0], staticVertSpirv.len)
      else: (unsafeAddr alphaSpirv[0], alphaSpirv.len)
    info.codeSize = len.csize_t
    info.code = cast[ptr UncheckedArray[uint8]](data)
    info.entrypoint = "main"
    info.format = GPU_SHADERFORMAT_SPIRV.uint32
  elif (formats and GPU_SHADERFORMAT_MSL.uint32) != 0:
    let src = [vertMsl, colorMsl, texMsl, alphaMsl, staticVertMsl][kind]
    info.codeSize = src.len.csize_t
    info.code = cast[ptr UncheckedArray[uint8]](unsafeAddr src[0])
    info.entrypoint = "main0"
    info.format = GPU_SHADERFORMAT_MSL.uint32
  elif (formats and GPU_SHADERFORMAT_DXIL.uint32) != 0 and vertDxil.len > 1:
    let (data, len) = case kind
      of 0: (unsafeAddr vertDxil[0], vertDxil.len)
      of 1: (unsafeAddr colorDxil[0], colorDxil.len)
      of 2: (unsafeAddr texDxil[0], texDxil.len)
      of 4: (unsafeAddr staticVertDxil[0], staticVertDxil.len)
      else: (unsafeAddr alphaDxil[0], alphaDxil.len)
    info.codeSize = len.csize_t
    info.code = cast[ptr UncheckedArray[uint8]](data)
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
  let suffix = "|sh" & $shaderId
  var dead: seq[string]
  for key in pipelines.keys:
    if key.len >= suffix.len and
       key[key.len - suffix.len .. ^1] == suffix:
      dead.add key
  for key in dead:
    releaseGPUGraphicsPipeline(device, pipelines[key])
    pipelines.del(key)

proc blendFactorsForMode*(mode: int): array[6, int] =
  ## Resolves a raylib BlendMode to GL factors
  ## [srcRGB, dstRGB, srcAlpha, dstAlpha, eqRGB, eqAlpha], exactly as
  ## rlgl's rlSetBlendMode does (glBlendFunc applies to both channels).
  const
    ONE = 1
    SRC_ALPHA = 0x0302
    ONE_MINUS_SRC_ALPHA = 0x0303
    DST_COLOR = 0x0306
    ADD = 0x8006
    SUBTRACT = 0x800A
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

proc glBlendFactor(f: int): GPUBlendFactor =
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

proc glBlendOp(eq: int): GPUBlendOp =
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
  customBlendSingle = [srcFactor, dstFactor, equation]

proc setCustomBlendFactorsSeparate*(srcRGB, dstRGB, srcAlpha, dstAlpha,
                                    eqRGB, eqAlpha: int) =
  ## Backend hook for rlSetBlendFactorsSeparate (BLEND_CUSTOM_SEPARATE).
  customBlendSeparate = [srcRGB, dstRGB, srcAlpha, dstAlpha, eqRGB, eqAlpha]

proc pipelineFor(cmd: DrawCmd, seg: Segment): GPUGraphicsPipeline =
  let shaderId = if cmd.shader != nil: cmd.shader.id else: 0'u32
  let key = $cmd.prim & "|" & $cmd.texKind & "|" & $cmd.depthTest & "|" &
            $cmd.depthWrite & "|" & $cmd.blendFactors & "|" &
            $cmd.cullMode & "|" & $cmd.colorMask & "|" &
            $seg.targetFormat & "|" & $seg.targetSamples & "|sh" & $shaderId &
            (if cmd.staticBuf != nil: "|static" else: "")
  if key in pipelines: return pipelines[key]
  var bufDesc = GPUVertexBufferDescription(slot: 0,
    pitch: sizeof(Vert).uint32, inputRate: GPU_VERTEXINPUTRATE_VERTEX)
  # Declare exactly the attribute locations the vertex shader
  # inputs (the default VS inputs 0, 1, 2). Declaring locations a
  # shader does not consume is legal on Vulkan but not everywhere
  # SDL_GPU runs, and the mask keeps pipelines honest per shader.
  let attribMask = if cmd.staticBuf != nil:
                     0b110110'u32 # color, uv, modelPos, normal
                   elif cmd.shader != nil and
                      cmd.shader.vertShader != nil and
                      cmd.shader.attribMask != 0:
                     cmd.shader.attribMask
                   else: 0b111'u32
  const attrOffsets: array[13, int] = [0, 4, 8, 10, 12, 16, 20, 24, 28,
                                       32, 36, 40, 44]
  var attrs: seq[GPUVertexAttribute]
  for loc in 0 .. 12:
    if (attribMask and (1'u32 shl loc)) != 0:
      attrs.add GPUVertexAttribute(location: loc.uint32, bufferSlot: 0,
        format: if loc in {2, 3}: GPU_VERTEXELEMENTFORMAT_FLOAT2
                else: GPU_VERTEXELEMENTFORMAT_FLOAT4,
        offset: (attrOffsets[loc] * sizeof(cfloat)).uint32)
  var colorDesc = GPUColorTargetDescription(format: seg.targetFormat)
  let bf = cmd.blendFactors
  colorDesc.blendState = GPUColorTargetBlendState(enableBlend: true,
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
    if cmd.staticBuf != nil:
      cast[pointer](shaderStaticVert)
    elif cmd.shader != nil and cmd.shader.vertShader != nil:
      cmd.shader.vertShader
    else:
      cast[pointer](shaderVert))
  info.fragmentShader = cast[ptr GPUShader](
    if cmd.shader != nil and cmd.shader.fragShader != nil:
      cmd.shader.fragShader
    else:
      cast[pointer](case cmd.texKind
        of tkNone: shaderColor
        of tkColor: shaderTex
        of tkAlpha: shaderAlpha))
  info.vertexInputState = GPUVertexInputState(
    vertexBufferDescriptions:
      cast[ptr UncheckedArray[GPUVertexBufferDescription]](addr bufDesc),
    numVertexBuffers: 1,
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
    logMsg("pipeline failed (" & key & "): " & $getError())
    discard fatal("SDL_CreateGPUGraphicsPipeline")
  pipelines[key] = result

# The bindings type GPUSampler as an object (it should be a pointer); we
# declare our own pointer versions, as in the 3d-nim-sdl-vulkan-test project.
proc createSamplerPtr(device: GPUDevice,
                      info: ptr GPUSamplerCreateInfo): pointer
  {.importc: "SDL_CreateGPUSampler", cdecl, dynlib: LibName.}
proc releaseSamplerPtr(device: GPUDevice, sampler: pointer)
  {.importc: "SDL_ReleaseGPUSampler", cdecl, dynlib: LibName.}

proc samplerFor*(filter, wrap: int): pointer =
  let key = $filter & "|" & $wrap
  if key in samplers: return samplers[key]
  let lin = filter != TEXTURE_FILTER_POINT.ord
  let addrMode = case wrap
    of TEXTURE_WRAP_CLAMP.ord: GPU_SAMPLERADDRESSMODE_CLAMP_TO_EDGE
    of TEXTURE_WRAP_MIRROR_REPEAT.ord, TEXTURE_WRAP_MIRROR_CLAMP.ord:
      GPU_SAMPLERADDRESSMODE_MIRRORED_REPEAT
    else: GPU_SAMPLERADDRESSMODE_REPEAT
  var info = GPUSamplerCreateInfo(
    minFilter: if lin: GPU_FILTER_LINEAR else: GPU_FILTER_NEAREST,
    magFilter: if lin: GPU_FILTER_LINEAR else: GPU_FILTER_NEAREST,
    mipmapMode: if filter >= TEXTURE_FILTER_TRILINEAR.ord:
        GPU_SAMPLERMIPMAPMODE_LINEAR else: GPU_SAMPLERMIPMAPMODE_NEAREST,
    addressModeU: addrMode, addressModeV: addrMode,
    addressModeW: addrMode,
    maxAnisotropy: (case filter
      of TEXTURE_FILTER_ANISOTROPIC_4X.ord: 4.0'f32
      of TEXTURE_FILTER_ANISOTROPIC_8X.ord: 8.0'f32
      of TEXTURE_FILTER_ANISOTROPIC_16X.ord: 16.0'f32
      else: 1.0'f32),
    enableAnisotropy: filter >= TEXTURE_FILTER_ANISOTROPIC_4X.ord)
  # Anisotropy was disabled at device creation (optional feature);
  # requesting it in the sampler may fail on some drivers: retry without.
  var s = createSamplerPtr(device, addr info)
  if s == nil and info.enableAnisotropy:
    info.enableAnisotropy = false
    info.maxAnisotropy = 1
    s = createSamplerPtr(device, addr info)
  result = s
  samplers[key] = result

# ------------------------------------------------------------ GPU textures
proc createGpuTexture*(w, h: int, format: GPUTextureFormat,
                       usage: uint32, samples: GPUSampleCount =
                         GPU_SAMPLECOUNT_1,
                       levels: uint32 = 1): GPUTexture =
  var info = GPUTextureCreateInfo(type: GPU_TEXTURETYPE_2D, format: format,
    usage: usage, width: w.uint32, height: h.uint32, layerCountOrDepth: 1,
    numLevels: levels, sampleCount: samples)
  createGPUTexture(device, addr info)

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

proc uploadStaticMesh*(vaoId: uint32, verts: seq[Vert]): bool =
  ## Create (or replace) the persistent GPU vertex buffer for a
  ## static mesh (UploadMesh). Uploaded once; DrawMesh then draws
  ## straight from it with an MVP uniform, no per-frame CPU
  ## expansion or upload. Returns false when the device is not up
  ## yet (caller retries lazily at first draw).
  if not ready or device == nil or vaoId == 0 or verts.len == 0:
    return false
  let size = (verts.len * sizeof(Vert)).uint32
  var bInfo = GPUBufferCreateInfo(
    usage: GPU_BUFFERUSAGE_VERTEX.uint32, size: size)
  let buf = createGPUBuffer(device, addr bInfo)
  if buf == nil:
    logMsg("static mesh buffer failed: " & $getError())
    return false
  var tInfo = GPUTransferBufferCreateInfo(
    usage: GPU_TRANSFERBUFFERUSAGE_UPLOAD, size: size)
  let tb = createGPUTransferBuffer(device, addr tInfo)
  let mapped = mapGPUTransferBuffer(device, tb, false)
  copyMem(mapped, unsafeAddr verts[0], size.int)
  unmapGPUTransferBuffer(device, tb)
  if inFrame:
    # Upload inside the frame command buffer, in drawing order,
    # before the segment that draws from the buffer.
    let tbPtr = cast[pointer](tb)
    let bufPtr = cast[pointer](buf)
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
    var dst = GPUBufferRegion(buffer: cast[ptr GPUBuffer](buf),
                              size: size)
    uploadToGPUBuffer(copy, addr src, addr dst, false)
    endGPUCopyPass(copy)
    discard submitGPUCommandBuffer(c)
    releaseGPUTransferBuffer(device, tb)
  if vaoId in staticBuffers and staticBuffers[vaoId].buf != nil:
    # Replacing (UpdateMeshBuffer): deferred draws may still
    # reference the old buffer; free it after the frame submits.
    pendingStaticRelease.add staticBuffers[vaoId].buf
  staticBuffers[vaoId] = (buf: cast[pointer](buf), count: verts.len)
  staticUploadBytesTotal += size.int
  true

proc staticMeshBuffer*(vaoId: uint32): tuple[buf: pointer, count: int] =
  ## Persistent buffer for a mesh vaoId, or (nil, 0).
  if vaoId in staticBuffers: staticBuffers[vaoId] else: (nil, 0)

proc releaseStaticMesh*(vaoId: uint32) =
  if vaoId in staticBuffers:
    if staticBuffers[vaoId].buf != nil:
      pendingStaticRelease.add staticBuffers[vaoId].buf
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
  elif not defined(android):
    flags = flags or WINDOW_VULKAN
  # Window BEFORE the device (lesson from earlier Android projects).
  sdlWindow = createWindow(title.cstring, width.cint, height.cint, flags)
  if sdlWindow == nil: return fatal("SDL_CreateWindow")
  let forced = when defined(macosx): "metal" else: "vulkan"
  device = createDevice(forced)
  if device == nil:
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
  shaderStaticVert = loadShader(4, GPU_SHADERSTAGE_VERTEX, 0, 1)
  shaderColor = loadShader(1, GPU_SHADERSTAGE_FRAGMENT, 0)
  shaderTex = loadShader(2, GPU_SHADERSTAGE_FRAGMENT, 1)
  shaderAlpha = loadShader(3, GPU_SHADERSTAGE_FRAGMENT, 1)
  if shaderVert == nil or shaderStaticVert == nil or
     shaderColor == nil or shaderTex == nil or shaderAlpha == nil:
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
  for _, s in samplers:
    releaseSamplerPtr(device, s)
  samplers.clear()
  if vertBuffer != nil: releaseGPUBuffer(device, vertBuffer)
  if vertTransfer != nil: releaseGPUTransferBuffer(device, vertTransfer)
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
  staticBuffers.clear()
  flushPendingStaticRelease()
  releaseGPUShader(device, shaderVert)
  releaseGPUShader(device, shaderStaticVert)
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

proc updateViewProj*() =
  let t = curTarget()
  let aspect = t.w.float32 / max(t.h, 1).float32
  viewProj = mulMat(projMatrix(cam3d, aspect), viewMatrix(cam3d))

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

proc screenTexture*(): pointer =
  ## The offscreen screen texture (nil before the first frame).
  ## Queued rlgl actions that target the screen resolve it at
  ## execution time through this hook.
  cast[pointer](offscreenTex)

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
  blendFactors*: array[6, int] ## all zero = current blend mode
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
  autoMvp*, autoModel*, autoNormal*, autoView*, autoProj*: Mat4
  colDiffuse*: array[4, float32]
  hasColDiffuse*: bool
  boneMatrices*: seq[Mat4] ## mesh bone matrices (GPU skinning);
                           ## patched into the boneMatrices uniform
  staticBuf*: pointer ## persistent GPU vertex buffer (static mesh)
  staticCount*: int ## vertex count in staticBuf
  staticUniforms*: seq[uint8] ## mvp/matModel/colDiffuse snapshot

proc patchAutoUniforms(sh: CustomShader, st: BatchState,
                       vertU, fragU: var seq[uint8]) =
  ## Feeds the uniforms raylib sets itself (see AutoUniform) into
  ## this draw's snapshot. Mesh draws pass explicit matrices;
  ## generic draws get viewProj/identity in 3D mode and identity
  ## in 2D (vertexPosition is then world/NDC respectively), and
  ## never overwrite a value the user set explicitly.
  if sh == nil or sh.autoUniforms.len == 0: return
  var mats: array[5, Mat4]
  if st.hasAuto:
    mats = [st.autoMvp, st.autoModel, st.autoNormal, st.autoView,
            st.autoProj]
  elif inMode3d:
    let t = curTarget()
    let aspect = t.w.float32 / max(t.h, 1).float32
    mats = [viewProj, identityMat(), identityMat(),
            viewMatrix(cam3d), projMatrix(cam3d, aspect)]
  else:
    for i in 0 .. 4: mats[i] = identityMat()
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

proc batchBeginEx*(st: BatchState) =
  ## batchBegin with explicit state (rlgl, models). Does not run
  ## the rlgl hook: rlgl calls it while flushing its own batch,
  ## and models calls batchBegin (which runs the hook) first.
  flushVrPending()
  var seg = addr curSegment()
  let bf = if st.blendFactors == [0, 0, 0, 0, 0, 0]:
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
  var vertU = if sh != nil: sh.vertUniformData else: @[]
  var fragU = if sh != nil: sh.fragUniformData else: @[]
  patchAutoUniforms(sh, st, vertU, fragU)
  var vertStorage, fragStorage: seq[pointer]
  if sh != nil:
    for glBinding in sh.vertStorageGlBindings:
      vertStorage.add boundStorageBuffers.getOrDefault(glBinding)
    for glBinding in sh.fragStorageGlBindings:
      fragStorage.add boundStorageBuffers.getOrDefault(glBinding)
  if seg.cmds.len > 0 and st.staticBuf == nil:
    let last = seg.cmds[^1]
    if last.prim == st.prim and last.texKind == st.texKind and
       last.tex == st.tex and last.sampler == st.sampler and
       last.depthTest == st.depthTest and
       last.depthWrite == st.depthWrite and
       last.blendFactors == bf and last.scissor == st.scissor and
       last.cullMode == st.cullMode and last.colorMask == mask and
       last.viewportOn == st.viewportOn and
       last.viewport == st.viewport and last.shader == sh and
       last.extraTex == extra and
       last.vertUniforms == vertU and last.fragUniforms == fragU and
       last.vertStorage == vertStorage and
       last.fragStorage == fragStorage and
       last.first + last.count == verts.len:
      return
  seg.cmds.add DrawCmd(first: verts.len,
    count: if st.staticBuf != nil: st.staticCount else: 0,
    staticBuf: st.staticBuf, staticUniforms: st.staticUniforms,
    prim: st.prim,
    texKind: st.texKind, tex: st.tex, sampler: st.sampler,
    depthTest: st.depthTest, depthWrite: st.depthWrite,
    blend: blendMode, blendFactors: bf,
    scissorOn: st.scissor[2] >= 0, scissor: st.scissor,
    cullMode: st.cullMode, colorMask: mask,
    viewportOn: st.viewportOn, viewport: st.viewport, shader: sh,
    vertUniforms: vertU, fragUniforms: fragU, extraTex: extra,
    vertStorage: vertStorage, fragStorage: fragStorage)

proc batchBegin*(prim: PrimKind, texKind: TexKind = tkNone,
                 tex: pointer = nil, sampler: pointer = nil,
                 depth: bool = false) =
  ## Ensures a compatible DrawCmd at the end of the current segment.
  ## A partial VR primitive group is flushed into the previous cmd
  ## first, so it keeps the state it was started with. Pending
  ## rlgl vertices are flushed first, keeping drawing order.
  runBeforeBatchHook()
  let sc = if scissorStack.len > 0: scissorStack[^1]
           else: [-1, -1, -1, -1]
  batchBeginEx(BatchState(prim: prim, texKind: texKind, tex: tex,
    sampler: sampler, depthTest: depth, depthWrite: depth,
    scissor: sc))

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

proc batchVertEx*(clip: array[4, float32], col: Color, uv: Vector2,
                  at: VertAttrs) =
  verts.add makeVert(clip, col.r.float32 / 255, col.g.float32 / 255,
                     col.b.float32 / 255, col.a.float32 / 255, uv, at)
  segments[^1].cmds[^1].count += 1

proc batchVert*(clip: array[4, float32], col: Color,
                uv: Vector2 = vec2(0, 0)) =
  batchVertEx(clip, col, uv, VertAttrs())

proc batchVertFEx*(clip: array[4, float32], r, g, b, a: float32,
                   uv: Vector2, at: VertAttrs) =
  verts.add makeVert(clip, r, g, b, a, uv, at)
  segments[^1].cmds[^1].count += 1

proc batchVertF*(clip: array[4, float32], r, g, b, a: float32,
                 uv: Vector2 = vec2(0, 0)) =
  ## batchVert with float color (rlgl rlColor4f / vertex buffers).
  batchVertFEx(clip, r, g, b, a, uv, VertAttrs())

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

proc vert2d*(p: Vector2, col: Color, uv: Vector2 = vec2(0, 0)) =
  let clip = clip2d(toScreen(p))
  if vrActive: vrVert(clip, clip, col, uv)
  else: batchVert(clip, col, uv)

proc vertScreen*(p: Vector2, col: Color, uv: Vector2 = vec2(0, 0)) =
  ## No Camera2D (coordinates already in target pixels). Never
  ## duplicated per eye: fullscreen passes (clear, VR distortion)
  ## use it directly.
  batchVert(clip2d(p), col, uv)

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
    let view = viewMatrix(cam3d)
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
  batchBegin(pkTri)
  vert2d(a, col); vert2d(b, col); vert2d(c, col)

proc tri2dC*(a, b, c: Vector2, ca, cb, cc: Color) =
  batchBegin(pkTri)
  vert2d(a, ca); vert2d(b, cb); vert2d(c, cc)

proc quad2d*(a, b, c, d: Vector2, col: Color) =
  ## a-b-c-d in order (perimeter).
  tri2d(a, b, c, col); tri2d(a, c, d, col)

proc line2d*(a, b: Vector2, col: Color) =
  batchBegin(pkLine)
  vert2d(a, col); vert2d(b, col)

proc thickLine2d*(a, b: Vector2, thick: float32, col: Color) =
  ## Thick line as a quad, thickness in 2D world units.
  let d = b - a
  let len = d.length
  if len < 1e-6: return
  let n = vec2(-d.y / len, d.x / len) * (thick / 2)
  quad2d(a + n, b + n, b - n, a - n, col)

# ------------------------------------------------------------------- frame
proc ensureScreenTextures() =
  if offscreenTex != nil and offscreenW == swapW.int and
     offscreenH == swapH.int:
    return
  if offscreenTex != nil: releaseGPUTexture(device, offscreenTex)
  if msaaTex != nil: releaseGPUTexture(device, msaaTex); msaaTex = nil
  if depthTex != nil: releaseGPUTexture(device, depthTex)
  offscreenW = swapW.int; offscreenH = swapH.int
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
  if sampleCount != GPU_SAMPLECOUNT_1:
    msaaTex = createGpuTexture(offscreenW, offscreenH, swapFormat,
      GPU_TEXTUREUSAGE_COLOR_TARGET.uint32, sampleCount)
  depthTex = createGpuTexture(offscreenW, offscreenH, depthFormat,
    GPU_TEXTUREUSAGE_DEPTH_STENCIL_TARGET.uint32, sampleCount)
  logMsg(fmt"swapchain {swapW}x{swapH}")

proc beginFrame*() =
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
  # Direct-to-swapchain when possible: the offscreen + fullscreen
  # blit path costs a full-frame read+write in GPU memory every
  # frame (very visible on tile-based mobile GPUs). MSAA still
  # resolves into the offscreen; screenshots download from the
  # swapchain texture in endFrame.
  directFrame = msaaTex == nil and
    (configFlags and FLAG_DIRECT_SWAPCHAIN_HINT.ord.uint32) != 0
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
      if cmd.prim == pkTri and cmd.texKind == tkNone and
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
      rest.first = cmd.first + found + 6
      rest.count = cmd.count - found - 6
      seg.cmds = seg.cmds[i + 1 .. ^1]
      if rest.count > 0: seg.cmds.insert(rest, 0)
      i = 0 # a later clear in the same segment wins over this one

proc endFrame*() =
  inFrame = false
  if cmdBuf == nil: return
  runBeforeBatchHook() # flush pending rlgl vertices into the frame
  flushVrPending()
  applyClearQuads()
  if directFrame and (screenshotPath.len > 0 or screenshotToImage):
    # Screenshot download cannot read the swapchain texture;
    # execution is deferred, so retarget screen segments to the
    # offscreen and blit as before for this frame only.
    directFrame = false
    for seg in segments.mitems:
      if seg.isScreen and seg.action == nil:
        seg.targetTex = cast[pointer](offscreenTex)
  if frameSkipped:
    discard cancelGPUCommandBuffer(cmdBuf)
    cmdBuf = nil
    return
  # Upload all of the frame's vertices at once.
  frameVertexUploadBytes = verts.len * sizeof(Vert)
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
    let size = (verts.len * sizeof(Vert)).uint32
    let mapped = mapGPUTransferBuffer(device, vertTransfer, true)
    copyMem(mapped, addr verts[0], size.int)
    unmapGPUTransferBuffer(device, vertTransfer)
    let copy = beginGPUCopyPass(cmdBuf)
    var src = GPUTransferBufferLocation(
      transferBuffer: cast[ptr GPUTransferBuffer](vertTransfer))
    var dst = GPUBufferRegion(buffer: cast[ptr GPUBuffer](vertBuffer),
                              size: size)
    uploadToGPUBuffer(copy, addr src, addr dst, true)
    endGPUCopyPass(copy)
  # Segments (screen / render textures) in the order they were drawn.
  for segIdx, seg in segments:
    if seg.action != nil:
      seg.action(cmdBuf) # queued rlgl GPU operation, in order
      continue
    if seg.targetTex == nil: continue
    let isMsaaScreen = msaaTex != nil and
      seg.targetTex == cast[pointer](msaaTex)
    var color = GPUColorTargetInfo(
      texture: cast[ptr GPUTexture](seg.targetTex),
      mipLevel: seg.targetMip.uint32,
      layerOrDepthPlane: seg.targetLayer.uint32,
      clearColor: FColor(r: seg.clearColor.r.float32 / 255,
        g: seg.clearColor.g.float32 / 255,
        b: seg.clearColor.b.float32 / 255,
        a: seg.clearColor.a.float32 / 255),
      loadOp: if seg.doClear: GPU_LOADOP_CLEAR else: GPU_LOADOP_LOAD,
      storeOp: if isMsaaScreen: GPU_STOREOP_RESOLVE_AND_STORE
               else: GPU_STOREOP_STORE,
      resolveTexture: cast[ptr GPUTexture](
        if isMsaaScreen: offscreenTex else: nil),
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
      storeOp: if seg.isScreen and
                  not segments[segIdx + 1 .. ^1].anyIt(
                    it.isScreen and it.action == nil):
                 GPU_STOREOP_DONT_CARE
               else: GPU_STOREOP_STORE,
      stencilLoadOp: GPU_LOADOP_DONT_CARE,
      stencilStoreOp: GPU_STOREOP_DONT_CARE,
      cycle: firstForTarget or seg.doClear or seg.clearDepth)
    let pass = beginGPURenderPass(cmdBuf, addr color, 1, addr depth)
    if pass == nil:
      logMsg("beginGPURenderPass failed: " & $getError())
      continue
    var binding = GPUBufferBinding(
      buffer: cast[ptr GPUBuffer](vertBuffer))
    for cmd in seg.cmds:
      if cmd.count == 0: continue
      bindGPUGraphicsPipeline(pass, pipelineFor(cmd, seg))
      if cmd.viewportOn:
        # Clamp to the target: SDL asserts on oversized viewports
        # (e.g. a screen-sized rlViewport while rendering to a
        # smaller framebuffer).
        let vx = clamp(cmd.viewport[0], 0, seg.targetW)
        let vy = clamp(cmd.viewport[1], 0, seg.targetH)
        var vp = GPUViewport(x: vx.cfloat, y: vy.cfloat,
          w: clamp(cmd.viewport[2], 0, seg.targetW - vx).cfloat,
          h: clamp(cmd.viewport[3], 0, seg.targetH - vy).cfloat,
          minDepth: 0, maxDepth: 1)
        setGPUViewport(pass, addr vp)
      else:
        var vp = GPUViewport(x: 0, y: 0, w: seg.targetW.cfloat,
          h: seg.targetH.cfloat, minDepth: 0, maxDepth: 1)
        setGPUViewport(pass, addr vp)
      if cmd.scissorOn:
        let sx = clamp(cmd.scissor[0], 0, seg.targetW)
        let sy = clamp(cmd.scissor[1], 0, seg.targetH)
        var r = Rect(x: sx.cint, y: sy.cint,
          w: clamp(cmd.scissor[2], 0, seg.targetW - sx).cint,
          h: clamp(cmd.scissor[3], 0, seg.targetH - sy).cint)
        setGPUScissor(pass, addr r)
      else:
        var r = Rect(x: 0, y: 0, w: seg.targetW.cint, h: seg.targetH.cint)
        setGPUScissor(pass, addr r)
      if cmd.shader != nil:
        if cmd.vertUniforms.len > 0:
          pushGPUVertexUniformData(cmdBuf, 0,
            unsafeAddr cmd.vertUniforms[0], cmd.vertUniforms.len.uint32)
        if cmd.fragUniforms.len > 0:
          pushGPUFragmentUniformData(cmdBuf, 0,
            unsafeAddr cmd.fragUniforms[0], cmd.fragUniforms.len.uint32)
        # Bind every sampler the shader declared, per stage:
        # fragment slot 0 is the drawn texture, extra slots come
        # from SetShaderValueTexture / material maps / rlgl units,
        # gaps get a 1x1 white dummy (a cube dummy for samplerCube)
        # so the pipeline never sees an unbound sampler or a
        # descriptor type mismatch.
        let dummySampler = samplerFor(TEXTURE_FILTER_POINT.ord,
                                      TEXTURE_WRAP_CLAMP.ord)
        for vertexStage in [false, true]:
          let nSamplers = if vertexStage: cmd.shader.vertSamplers
                          else: cmd.shader.fragSamplers
          if nSamplers <= 0: continue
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
          for extra in cmd.extraTex:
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
        if cmd.vertStorage.len > 0:
          var bufs = newSeq[GPUBuffer](cmd.vertStorage.len)
          for i, b in cmd.vertStorage:
            bufs[i] = cast[GPUBuffer](
              if b != nil: b else: cast[pointer](dummyStorageBuf))
          bindGPUVertexStorageBuffers(pass, 0, addr bufs[0],
                                      bufs.len.uint32)
        if cmd.fragStorage.len > 0:
          var bufs = newSeq[GPUBuffer](cmd.fragStorage.len)
          for i, b in cmd.fragStorage:
            bufs[i] = cast[GPUBuffer](
              if b != nil: b else: cast[pointer](dummyStorageBuf))
          bindGPUFragmentStorageBuffers(pass, 0, addr bufs[0],
                                        bufs.len.uint32)
      elif cmd.texKind != tkNone and cmd.tex != nil:
        var sb = GPUTextureSamplerBinding(
          texture: cast[ptr GPUTexture](cmd.tex),
          sampler: cast[ptr GPUSampler](cmd.sampler))
        bindGPUFragmentSamplers(pass, 0, addr sb, 1)
      if cmd.staticBuf != nil:
        if cmd.staticUniforms.len > 0:
          pushGPUVertexUniformData(cmdBuf, 0,
            unsafeAddr cmd.staticUniforms[0],
            cmd.staticUniforms.len.uint32)
        binding.buffer = cast[ptr GPUBuffer](cmd.staticBuf)
        binding.offset = 0
      else:
        binding.buffer = cast[ptr GPUBuffer](vertBuffer)
        binding.offset = (cmd.first * sizeof(Vert)).uint32
      bindGPUVertexBuffers(pass, 0, addr binding, 1)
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
  segments.setLen(0)
  depthClearedTargets.setLen(0)

proc captureScreenImage*(): Image =
  ## Outside the frame: downloads the last presented frame's offscreen.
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
