## backend.nim — rayndl's low-level layer on top of SDL_GPU.
##
## Design decisions (see README):
## - Forced driver: "vulkan" (Linux/Android/Windows), "metal" (macOS),
##   falling back to SDL's default if the forced one fails.
## - Optional Vulkan features disabled (the Galaxy A17's Mali-G68 does
##   not support shaderClipDistance, which SDL requires by default).
## - Custom batching: vertices (clip pos + color + uv) accumulated on
##   the CPU during the frame and uploaded at once in EndDrawing; 2D/3D
##   projection on the CPU, a real depth buffer in 3D mode.
## - The screen is rendered to an offscreen texture and then blitted
##   to the swapchain: one blit per frame, in exchange for reliable
##   TakeScreenshot/LoadImageFromScreen on any driver.
## - MSAA 4x when FLAG_MSAA_4X_HINT is set and the format supports it
##   (resolving into the offscreen texture); MAILBOX present when
##   supported, otherwise VSYNC.

import std/[math, os, strformat, tables]
import sdl3 except Color, GamepadButton, GamepadAxis, Texture, BlendMode, PixelFormat
import ./types
import ./shaders


type
  Vert* = object
    x*, y*, z*, w*: cfloat   ## position in clip space
    r*, g*, b*, a*: cfloat
    u*, v*: cfloat
  PrimKind* = enum pkTri, pkLine
  TexKind* = enum tkNone, tkColor, tkAlpha
  DrawCmd* = object
    first*, count*: int
    prim*: PrimKind
    texKind*: TexKind
    tex*: pointer
    sampler*: pointer
    depthTest*, depthWrite*: bool
    blend*: int
    scissorOn*: bool
    scissor*: array[4, int]
  Segment* = object
    targetTex*: pointer
    targetDepth*: pointer
    targetW*, targetH*: int
    targetFormat*: GPUTextureFormat
    targetSamples*: GPUSampleCount
    clearColor*: Color
    doClear*: bool
    isScreen*: bool
    cmds*: seq[DrawCmd]
  Target* = object
    tex*: pointer
    depth*: pointer
    w*, h*: int
    format*: GPUTextureFormat
    samples*: GPUSampleCount
    isScreen*: bool
  Mat4* = array[16, float32] ## column-major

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

  verts*: seq[Vert]
  segments*: seq[Segment]
  targetStack*: seq[Target]
  cam2dStack*: seq[Camera2D]
  scissorStack*: seq[array[4, int]] ## w<0 = disabled
  blendMode*: int
  inMode3d*: bool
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
  nextTexId*: uint32 = 1
  screenshotPath*: string
  screenshotImage*: Image
  screenshotToImage*: bool
  logFile: File
  appTitle = "rayndl"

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
                samplers: uint32): GPUShader =
  ## kind: 0=vert 1=color 2=tex 3=alpha. Format chosen by device support.
  let formats = getGPUShaderFormats(device)
  var info: GPUShaderCreateInfo
  info.stage = stage
  info.numSamplers = samplers
  if (formats and GPU_SHADERFORMAT_SPIRV.uint32) != 0:
    let (data, len) = case kind
      of 0: (unsafeAddr vertSpirv[0], vertSpirv.len)
      of 1: (unsafeAddr colorSpirv[0], colorSpirv.len)
      of 2: (unsafeAddr texSpirv[0], texSpirv.len)
      else: (unsafeAddr alphaSpirv[0], alphaSpirv.len)
    info.codeSize = len.csize_t
    info.code = cast[ptr UncheckedArray[uint8]](data)
    info.entrypoint = "main"
    info.format = GPU_SHADERFORMAT_SPIRV.uint32
  elif (formats and GPU_SHADERFORMAT_MSL.uint32) != 0:
    let src = [vertMsl, colorMsl, texMsl, alphaMsl][kind]
    info.codeSize = src.len.csize_t
    info.code = cast[ptr UncheckedArray[uint8]](unsafeAddr src[0])
    info.entrypoint = "main0"
    info.format = GPU_SHADERFORMAT_MSL.uint32
  elif (formats and GPU_SHADERFORMAT_DXIL.uint32) != 0 and vertDxil.len > 1:
    let (data, len) = case kind
      of 0: (unsafeAddr vertDxil[0], vertDxil.len)
      of 1: (unsafeAddr colorDxil[0], colorDxil.len)
      of 2: (unsafeAddr texDxil[0], texDxil.len)
      else: (unsafeAddr alphaDxil[0], alphaDxil.len)
    info.codeSize = len.csize_t
    info.code = cast[ptr UncheckedArray[uint8]](data)
    info.entrypoint = "main"
    info.format = GPU_SHADERFORMAT_DXIL.uint32
  else:
    logMsg("no supported shader format (formats=" & $formats & ")")
    return nil
  createGPUShader(device, addr info)

proc pipelineFor(cmd: DrawCmd, seg: Segment): GPUGraphicsPipeline =
  let key = $cmd.prim & "|" & $cmd.texKind & "|" & $cmd.depthTest & "|" &
            $cmd.depthWrite & "|" & $cmd.blend & "|" & $seg.targetFormat &
            "|" & $seg.targetSamples
  if key in pipelines: return pipelines[key]
  var bufDesc = GPUVertexBufferDescription(slot: 0,
    pitch: sizeof(Vert).uint32, inputRate: GPU_VERTEXINPUTRATE_VERTEX)
  var attrs = [
    GPUVertexAttribute(location: 0, bufferSlot: 0,
      format: GPU_VERTEXELEMENTFORMAT_FLOAT4, offset: 0),
    GPUVertexAttribute(location: 1, bufferSlot: 0,
      format: GPU_VERTEXELEMENTFORMAT_FLOAT4,
      offset: 4 * sizeof(cfloat).uint32),
    GPUVertexAttribute(location: 2, bufferSlot: 0,
      format: GPU_VERTEXELEMENTFORMAT_FLOAT2,
      offset: 8 * sizeof(cfloat).uint32)]
  var colorDesc = GPUColorTargetDescription(format: seg.targetFormat)
  var blend = GPUColorTargetBlendState(enableBlend: true,
    srcColorBlendfactor: GPU_BLENDFACTOR_SRC_ALPHA,
    dstColorBlendfactor: GPU_BLENDFACTOR_ONE_MINUS_SRC_ALPHA,
    colorBlendOp: GPU_BLENDOP_ADD,
    srcAlphaBlendfactor: GPU_BLENDFACTOR_ONE,
    dstAlphaBlendfactor: GPU_BLENDFACTOR_ONE_MINUS_SRC_ALPHA,
    alphaBlendOp: GPU_BLENDOP_ADD)
  case cmd.blend
  of BLEND_ADDITIVE.ord, BLEND_ADD_COLORS.ord:
    blend.srcColorBlendfactor = GPU_BLENDFACTOR_SRC_ALPHA
    blend.dstColorBlendfactor = GPU_BLENDFACTOR_ONE
  of BLEND_MULTIPLIED.ord:
    blend.srcColorBlendfactor = GPU_BLENDFACTOR_DST_COLOR
    blend.dstColorBlendfactor = GPU_BLENDFACTOR_ONE_MINUS_SRC_ALPHA
  of BLEND_SUBTRACT_COLORS.ord:
    blend.colorBlendOp = GPU_BLENDOP_REVERSE_SUBTRACT
  of BLEND_ALPHA_PREMULTIPLY.ord:
    blend.srcColorBlendfactor = GPU_BLENDFACTOR_ONE
  else: discard
  colorDesc.blendState = blend
  var info: GPUGraphicsPipelineCreateInfo
  info.vertexShader = cast[ptr GPUShader](shaderVert)
  info.fragmentShader = cast[ptr GPUShader](
    case cmd.texKind
    of tkNone: shaderColor
    of tkColor: shaderTex
    of tkAlpha: shaderAlpha)
  info.vertexInputState = GPUVertexInputState(
    vertexBufferDescriptions:
      cast[ptr UncheckedArray[GPUVertexBufferDescription]](addr bufDesc),
    numVertexBuffers: 1,
    vertexAttributes:
      cast[ptr UncheckedArray[GPUVertexAttribute]](addr attrs[0]),
    numVertexAttributes: 3)
  info.primitiveType = if cmd.prim == pkTri:
      GPU_PRIMITIVETYPE_TRIANGLELIST else: GPU_PRIMITIVETYPE_LINELIST
  info.rasterizerState = GPURasterizerState(fillMode: GPU_FILLMODE_FILL,
    cullMode: GPU_CULLMODE_NONE,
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
  shaderColor = loadShader(1, GPU_SHADERSTAGE_FRAGMENT, 0)
  shaderTex = loadShader(2, GPU_SHADERSTAGE_FRAGMENT, 1)
  shaderAlpha = loadShader(3, GPU_SHADERSTAGE_FRAGMENT, 1)
  if shaderVert == nil or shaderColor == nil or shaderTex == nil or
     shaderAlpha == nil:
    return fatal("SDL_CreateGPUShader")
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
  releaseGPUShader(device, shaderVert)
  releaseGPUShader(device, shaderColor)
  releaseGPUShader(device, shaderTex)
  releaseGPUShader(device, shaderAlpha)
  releaseWindowFromGPUDevice(device, sdlWindow)
  destroyWindow(sdlWindow)
  destroyGPUDevice(device)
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
proc curSegment*(): var Segment =
  if segments.len == 0:
    let t = curTarget()
    segments.add Segment(targetTex: t.tex, targetDepth: t.depth,
      targetW: t.w, targetH: t.h, targetFormat: t.format,
      targetSamples: t.samples, clearColor: BLACK, doClear: true,
      isScreen: t.isScreen)
  segments[^1]

proc pushSegmentForTarget*() =
  let t = curTarget()
  segments.add Segment(targetTex: t.tex, targetDepth: t.depth,
    targetW: t.w, targetH: t.h, targetFormat: t.format,
    targetSamples: t.samples, clearColor: BLACK, doClear: false,
    isScreen: t.isScreen)

proc batchBegin*(prim: PrimKind, texKind: TexKind = tkNone,
                 tex: pointer = nil, sampler: pointer = nil,
                 depth: bool = false) =
  ## Ensures a compatible DrawCmd at the end of the current segment.
  var seg = addr curSegment()
  let sc = if scissorStack.len > 0: scissorStack[^1]
           else: [-1, -1, -1, -1]
  if seg.cmds.len > 0:
    let last = seg.cmds[^1]
    if last.prim == prim and last.texKind == texKind and
       last.tex == tex and last.sampler == sampler and
       last.depthTest == depth and last.blend == blendMode and
       last.scissor == sc and last.first + last.count == verts.len:
      return
  seg.cmds.add DrawCmd(first: verts.len, count: 0, prim: prim,
    texKind: texKind, tex: tex, sampler: sampler, depthTest: depth,
    depthWrite: depth, blend: blendMode, scissorOn: sc[2] >= 0,
    scissor: sc)

proc batchVert*(clip: array[4, float32], col: Color,
                uv: Vector2 = vec2(0, 0)) =
  verts.add Vert(x: clip[0], y: clip[1], z: clip[2], w: clip[3],
    r: col.r.float32 / 255, g: col.g.float32 / 255,
    b: col.b.float32 / 255, a: col.a.float32 / 255, u: uv.x, v: uv.y)
  segments[^1].cmds[^1].count += 1

proc vert2d*(p: Vector2, col: Color, uv: Vector2 = vec2(0, 0)) =
  batchVert(clip2d(toScreen(p)), col, uv)

proc vertScreen*(p: Vector2, col: Color, uv: Vector2 = vec2(0, 0)) =
  ## No Camera2D (coordinates already in target pixels).
  batchVert(clip2d(p), col, uv)

proc vert3d*(p: Vector3, col: Color, uv: Vector2 = vec2(0, 0)) =
  batchVert(transformPoint(viewProj, p), col, uv)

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
  offscreenTex = createGpuTexture(offscreenW, offscreenH, swapFormat,
    GPU_TEXTUREUSAGE_COLOR_TARGET.uint32 or
    GPU_TEXTUREUSAGE_SAMPLER.uint32)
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
  let screenTarget = Target(tex: cast[pointer](
      if msaaTex != nil: msaaTex else: offscreenTex),
    depth: cast[pointer](depthTex), w: offscreenW, h: offscreenH,
    format: swapFormat, samples: sampleCount, isScreen: true)
  # Refresh screen segments created before the frame (pointers may have
  # changed on resize) and drop empty segments.
  var kept: seq[Segment]
  for seg in segments:
    if seg.cmds.len == 0 and not seg.doClear:
      continue
    var sg = seg
    if sg.isScreen:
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
    pushSegmentForTarget()
    segments[^1].doClear = true
    segments[^1].clearColor = BLACK

proc savePng*(path: string, pixels: seq[uint8], w, h: int,
              swapRB: bool): bool

proc endFrame*() =
  inFrame = false
  if cmdBuf == nil: return
  if frameSkipped:
    discard cancelGPUCommandBuffer(cmdBuf)
    cmdBuf = nil
    return
  # Upload all of the frame's vertices at once.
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
  for seg in segments:
    if seg.targetTex == nil: continue
    let isMsaaScreen = msaaTex != nil and
      seg.targetTex == cast[pointer](msaaTex)
    var color = GPUColorTargetInfo(
      texture: cast[ptr GPUTexture](seg.targetTex),
      clearColor: FColor(r: seg.clearColor.r.float32 / 255,
        g: seg.clearColor.g.float32 / 255,
        b: seg.clearColor.b.float32 / 255,
        a: seg.clearColor.a.float32 / 255),
      loadOp: if seg.doClear: GPU_LOADOP_CLEAR else: GPU_LOADOP_LOAD,
      storeOp: if isMsaaScreen: GPU_STOREOP_RESOLVE_AND_STORE
               else: GPU_STOREOP_STORE,
      resolveTexture: cast[ptr GPUTexture](
        if isMsaaScreen: offscreenTex else: nil),
      cycle: true)
    let firstForTarget = seg.targetDepth notin depthClearedTargets
    if firstForTarget: depthClearedTargets.add seg.targetDepth
    var depth = GPUDepthStencilTargetInfo(
      texture: cast[ptr GPUTexture](seg.targetDepth), clearDepth: 1,
      loadOp: if firstForTarget: GPU_LOADOP_CLEAR else: GPU_LOADOP_LOAD,
      storeOp: GPU_STOREOP_STORE,
      stencilLoadOp: GPU_LOADOP_DONT_CARE,
      stencilStoreOp: GPU_STOREOP_DONT_CARE, cycle: true)
    let pass = beginGPURenderPass(cmdBuf, addr color, 1, addr depth)
    if pass == nil:
      logMsg("beginGPURenderPass failed: " & $getError())
      continue
    var binding = GPUBufferBinding(
      buffer: cast[ptr GPUBuffer](vertBuffer))
    for cmd in seg.cmds:
      if cmd.count == 0: continue
      bindGPUGraphicsPipeline(pass, pipelineFor(cmd, seg))
      if cmd.scissorOn:
        var r = Rect(x: cmd.scissor[0].cint, y: cmd.scissor[1].cint,
                     w: cmd.scissor[2].cint, h: cmd.scissor[3].cint)
        setGPUScissor(pass, addr r)
      else:
        var r = Rect(x: 0, y: 0, w: seg.targetW.cint, h: seg.targetH.cint)
        setGPUScissor(pass, addr r)
      if cmd.texKind != tkNone and cmd.tex != nil:
        var sb = GPUTextureSamplerBinding(
          texture: cast[ptr GPUTexture](cmd.tex),
          sampler: cast[ptr GPUSampler](cmd.sampler))
        bindGPUFragmentSamplers(pass, 0, addr sb, 1)
      binding.offset = (cmd.first * sizeof(Vert)).uint32
      bindGPUVertexBuffers(pass, 0, addr binding, 1)
      drawGPUPrimitives(pass, cmd.count.uint32, 1, 0, 0)
    endGPURenderPass(pass)
  # Blit offscreen -> swapchain.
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

# stb_image_write (vendor) to save PNGs.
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
