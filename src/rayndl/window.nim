## window.nim — window, timing, core drawing (Begin/End, modes, scissor,
## blend), monitors, clipboard and screenshot. Same API as raylib.
##
## EndDrawing() is SwapScreenBuffer() + frame timing +
## PollInputEvents(), as in raylib; the two steps are also public
## for custom frame control. EnableEventWaiting() /
## DisableEventWaiting() live in input.nim (they change how the
## poll behaves). Automation playback for WINDOW_*/ACTION_* events
## is registered here; input.nim handles the INPUT_* events.

import std/[math, strformat, times]
import ./types
import sdl3 except Color, GamepadButton, GamepadAxis, Texture, BlendMode, PixelFormat
import ./backend
import ./culling
import ./input
import ./coreutils
import ./images

var
  borderlessState: bool
  fpsFrames: int
  fpsTimerNS: uint64
  screenshotCounter: int

proc InitWindow*(width, height: int, title: string) =
  if not initBackend(width, height, title):
    shouldClose = true
    return
  # Seed the random generator with the current time, as raylib
  # does; call SetRandomSeed() after InitWindow for deterministic
  # sequences.
  SetRandomSeed(int(epochTime()))
  pollEventsInternal(false) # never block here, even if the app
                            # enabled event waiting beforehand
  fpsTimerNS = getTicksNS()

proc CloseWindow*() = shutdownBackend()
proc WindowShouldClose*(): bool = shouldClose or not ready
proc IsWindowReady*(): bool = ready

proc windowFlags(): WindowFlags =
  if sdlWindow == nil: 0 else: getWindowFlags(sdlWindow)

proc IsWindowFullscreen*(): bool =
  (windowFlags() and WINDOW_FULLSCREEN) != 0
proc IsWindowHidden*(): bool = (windowFlags() and WINDOW_HIDDEN) != 0
proc IsWindowMinimized*(): bool = (windowFlags() and WINDOW_MINIMIZED) != 0
proc IsWindowMaximized*(): bool = (windowFlags() and WINDOW_MAXIMIZED) != 0
proc IsWindowFocused*(): bool = (windowFlags() and WINDOW_INPUT_FOCUS) != 0
proc IsWindowResized*(): bool = resizedFlag

proc flagToSdl(flag: uint32): WindowFlags =
  case flag
  of FLAG_FULLSCREEN_MODE.ord.uint32,
     FLAG_BORDERLESS_WINDOWED_MODE.ord.uint32: WINDOW_FULLSCREEN
  of FLAG_WINDOW_RESIZABLE.ord.uint32: WINDOW_RESIZABLE
  of FLAG_WINDOW_UNDECORATED.ord.uint32: WINDOW_BORDERLESS
  of FLAG_WINDOW_HIDDEN.ord.uint32: WINDOW_HIDDEN
  of FLAG_WINDOW_MINIMIZED.ord.uint32: WINDOW_MINIMIZED
  of FLAG_WINDOW_MAXIMIZED.ord.uint32: WINDOW_MAXIMIZED
  of FLAG_WINDOW_TOPMOST.ord.uint32: WINDOW_ALWAYS_ON_TOP
  of FLAG_WINDOW_TRANSPARENT.ord.uint32: WINDOW_TRANSPARENT
  of FLAG_WINDOW_HIGHDPI.ord.uint32: WINDOW_HIGH_PIXEL_DENSITY
  else: 0

proc IsWindowState*(flag: uint32): bool =
  if flag == FLAG_BORDERLESS_WINDOWED_MODE.ord.uint32:
    return borderlessState
  let sdlFlag = flagToSdl(flag)
  if sdlFlag != 0:
    (windowFlags() and sdlFlag) != 0
  else:
    (configFlags and flag) != 0
proc IsWindowState*(flag: ConfigFlags): bool = IsWindowState(flag.ord.uint32)

proc applyWindowFlag(flag: uint32, on: bool) =
  if on: configFlags = configFlags or flag
  else: configFlags = configFlags and not flag
  if sdlWindow == nil: return
  case flag
  of FLAG_FULLSCREEN_MODE.ord.uint32:
    discard setWindowFullscreen(sdlWindow, on)
  of FLAG_BORDERLESS_WINDOWED_MODE.ord.uint32:
    borderlessState = on
    discard setWindowBordered(sdlWindow, not on)
    discard setWindowFullscreen(sdlWindow, on)
  of FLAG_WINDOW_RESIZABLE.ord.uint32:
    discard setWindowResizable(sdlWindow, on)
  of FLAG_WINDOW_UNDECORATED.ord.uint32:
    discard setWindowBordered(sdlWindow, not on)
  of FLAG_WINDOW_HIDDEN.ord.uint32:
    if on: discard hideWindow(sdlWindow) else: discard showWindow(sdlWindow)
  of FLAG_WINDOW_MINIMIZED.ord.uint32:
    if on: discard minimizeWindow(sdlWindow) else: discard restoreWindow(sdlWindow)
  of FLAG_WINDOW_MAXIMIZED.ord.uint32:
    if on: discard maximizeWindow(sdlWindow) else: discard restoreWindow(sdlWindow)
  of FLAG_WINDOW_TOPMOST.ord.uint32:
    discard setWindowAlwaysOnTop(sdlWindow, on)
  else:
    discard # creation flags (MSAA, HIGHDPI...) apply on the next InitWindow

proc SetWindowState*(flags: uint32) =
  for i in 0 ..< 32:
    let f = 1'u32 shl i
    if (flags and f) != 0: applyWindowFlag(f, true)
proc SetWindowState*(flags: ConfigFlags) = SetWindowState(flags.ord.uint32)
proc ClearWindowState*(flags: uint32) =
  for i in 0 ..< 32:
    let f = 1'u32 shl i
    if (flags and f) != 0: applyWindowFlag(f, false)
proc ClearWindowState*(flags: ConfigFlags) =
  ClearWindowState(flags.ord.uint32)

proc ToggleFullscreen*() =
  applyWindowFlag(FLAG_FULLSCREEN_MODE.ord.uint32, not IsWindowFullscreen())
proc ToggleBorderlessWindowed*() =
  applyWindowFlag(FLAG_BORDERLESS_WINDOWED_MODE.ord.uint32,
                  not borderlessState)
proc MaximizeWindow*() = discard maximizeWindow(sdlWindow)
proc MinimizeWindow*() = discard minimizeWindow(sdlWindow)
proc RestoreWindow*() = discard restoreWindow(sdlWindow)

var retainedIconSurfaces: seq[ptr Surface]
  ## Icon surfaces are kept alive until the next SetWindowIcon(s)
  ## call, so the pixel data outlives any reference SDL keeps.

proc retainIconSurfaces(surfaces: seq[ptr Surface]) =
  for surface in retainedIconSurfaces:
    destroySurface(surface)
  retainedIconSurfaces = surfaces

proc surfaceFromImage(image: Image): ptr Surface =
  ## Owned RGBA8 SDL surface with a copy of the image pixels.
  let pixels = imageToRgba8(image)
  if pixels.len == 0:
    return nil
  result = createSurface(image.width.cint, image.height.cint,
                         sdl3.PIXELFORMAT_RGBA32)
  if result == nil:
    return nil
  let pitch = result.pitch.int
  for y in 0 ..< image.height:
    copyMem(addr result.pixels[y * pitch],
            unsafeAddr pixels[y * image.width * 4],
            image.width * 4)

proc SetWindowIcon*(image: Image) =
  ## Set icon for window (single image). Any uncompressed
  ## PixelFormat is converted to RGBA8. No-op without a window or
  ## with an invalid/compressed image.
  if sdlWindow == nil or not IsImageValid(image):
    return
  let surface = surfaceFromImage(image)
  if surface == nil:
    logMsg("SetWindowIcon: SDL_CreateSurface failed: " & $getError())
    return
  if not setWindowIcon(sdlWindow, surface):
    logMsg("SetWindowIcon failed: " & $getError())
  retainIconSurfaces(@[surface])

proc SetWindowIcons*(images: openArray[Image]) =
  ## Set icon for window (multiple images, e.g. 16x16, 32x32,
  ## 64x64). The smallest valid image is the 100%-scale icon and
  ## the others become SDL alternate representations used for
  ## high-DPI display scales.
  if sdlWindow == nil or images.len == 0:
    return
  var baseIndex = -1
  for i, image in images:
    if IsImageValid(image) and
        (baseIndex < 0 or
         image.width * image.height <
           images[baseIndex].width * images[baseIndex].height):
      baseIndex = i
  if baseIndex < 0:
    return
  var surfaces: seq[ptr Surface]
  var base: ptr Surface
  for i, image in images:
    if not IsImageValid(image):
      continue
    let surface = surfaceFromImage(image)
    if surface == nil:
      continue
    surfaces.add surface
    if i == baseIndex:
      base = surface
  if base == nil:
    for surface in surfaces:
      destroySurface(surface)
    return
  for surface in surfaces:
    if surface != base:
      discard addSurfaceAlternateImage(base, surface)
  if not setWindowIcon(sdlWindow, base):
    logMsg("SetWindowIcons failed: " & $getError())
  retainIconSurfaces(surfaces)
proc SetWindowTitle*(title: string) = discard setWindowTitle(sdlWindow,
                                                            title.cstring)
proc SetWindowPosition*(x, y: int) =
  discard setWindowPosition(sdlWindow, x.cint, y.cint)
proc SetWindowMonitor*(monitor: int) =
  var count: cint
  let displays = getDisplays(count)
  if displays != nil and monitor >= 0 and monitor < count:
    var bounds: Rect
    if getDisplayBounds(displays[monitor], bounds):
      discard setWindowPosition(sdlWindow, bounds.x, bounds.y)
  if displays != nil: sdlFree(displays)
proc SetWindowMinSize*(width, height: int) =
  discard setWindowMinimumSize(sdlWindow, width.cint, height.cint)
proc SetWindowMaxSize*(width, height: int) =
  discard setWindowMaximumSize(sdlWindow, width.cint, height.cint)
proc SetWindowSize*(width, height: int) =
  discard setWindowSize(sdlWindow, width.cint, height.cint)
  screenW = width; screenH = height
proc SetWindowOpacity*(opacity: float32) =
  discard setWindowOpacity(sdlWindow, opacity)
proc SetWindowFocused*() = discard raiseWindow(sdlWindow)
proc GetWindowHandle*(): pointer = cast[pointer](sdlWindow)

proc GetScreenWidth*(): int = screenW
proc GetScreenHeight*(): int = screenH
proc GetRenderWidth*(): int = renderW
proc GetRenderHeight*(): int = renderH

proc displayAt(monitor: int): DisplayID =
  var count: cint
  let displays = getDisplays(count)
  result = 0
  if displays != nil and monitor >= 0 and monitor < count:
    result = displays[monitor]
  if displays != nil: sdlFree(displays)

proc GetMonitorCount*(): int =
  var count: cint
  let displays = getDisplays(count)
  if displays != nil: sdlFree(displays)
  count.int
proc GetCurrentMonitor*(): int =
  if sdlWindow == nil: return 0
  let cur = getDisplayForWindow(sdlWindow)
  var count: cint
  let displays = getDisplays(count)
  result = 0
  if displays != nil:
    for i in 0 ..< count:
      if displays[i] == cur: result = i.int
    sdlFree(displays)
proc GetMonitorPosition*(monitor: int): Vector2 =
  var bounds: Rect
  if getDisplayBounds(displayAt(monitor), bounds):
    vec2(bounds.x.float32, bounds.y.float32)
  else:
    vec2(0, 0)
proc GetMonitorWidth*(monitor: int): int =
  let mode = getDesktopDisplayMode(displayAt(monitor))
  if mode == nil: 0 else: mode.w.int
proc GetMonitorHeight*(monitor: int): int =
  let mode = getDesktopDisplayMode(displayAt(monitor))
  if mode == nil: 0 else: mode.h.int
proc monitorPhysicalSize(monitor: int): tuple[w, h: int] =
  ## SDL3 exposes no physical-size display property (only HDR,
  ## panel orientation and native handles; see
  ## SDL_GetDisplayProperties), so estimate from the display
  ## content scale: SDL derives it from the display DPI settings
  ## with 1.0 == 96 dpi, hence mm = pixels / (96 * scale) * 25.4.
  ## This matches raylib's SDL platform, which divided by the
  ## display DPI the same way. It is exact when the OS knows the
  ## panel size/DPI and a ~96 dpi estimate otherwise.
  let display = displayAt(monitor)
  let mode = getDesktopDisplayMode(display)
  if mode == nil:
    return (0, 0)
  var scale = getDisplayContentScale(display)
  if scale <= 0:
    scale = 1.0
  let mmPerPixel = 25.4'f32 / (96.0'f32 * scale)
  (int(mode.w.float32 * mmPerPixel + 0.5'f32),
   int(mode.h.float32 * mmPerPixel + 0.5'f32))

proc GetMonitorPhysicalWidth*(monitor: int): int =
  ## Get specified monitor physical width in millimetres
  ## (estimated from the display content scale/DPI, see
  ## monitorPhysicalSize).
  monitorPhysicalSize(monitor).w
proc GetMonitorPhysicalHeight*(monitor: int): int =
  ## Get specified monitor physical height in millimetres
  ## (estimated from the display content scale/DPI).
  monitorPhysicalSize(monitor).h
proc GetMonitorRefreshRate*(monitor: int): int =
  let mode = getDesktopDisplayMode(displayAt(monitor))
  if mode == nil: 0 else: int(mode.refreshRate + 0.5)
proc GetWindowPosition*(): Vector2 =
  var x, y: cint
  discard getWindowPosition(sdlWindow, x, y)
  vec2(x.float32, y.float32)
proc GetWindowScaleDPI*(): Vector2 =
  let s = if sdlWindow == nil: 1.0'f32 else: getWindowDisplayScale(sdlWindow)
  vec2(s, s)
proc GetMonitorName*(monitor: int): string =
  let name = getDisplayName(displayAt(monitor))
  if name != nil: result = $name

proc SetClipboardText*(text: string) =
  discard sdl3.setClipboardText(text.cstring)
proc GetClipboardText*(): string =
  let text = sdl3.getClipboardText()
  if text != nil:
    result = $text
    sdlFree(text)

proc GetClipboardImage*(): Image =
  ## Get clipboard image content. Tries the image mime types SDL
  ## can hand over (PNG first, then BMP/JPEG/GIF) and decodes with
  ## LoadImageFromMemory. Returns an empty Image (check with
  ## IsImageValid) when the clipboard holds no image or SDL is not
  ## initialized yet.
  if not ready:
    return Image()
  const mimeTypes = [("image/png", ".png"), ("image/bmp", ".bmp"),
                     ("image/jpeg", ".jpg"), ("image/jpg", ".jpg"),
                     ("image/gif", ".gif")]
  for (mimeType, extension) in mimeTypes:
    if not hasClipboardData(mimeType.cstring):
      continue
    var size: csize_t
    let data = getClipboardData(mimeType.cstring, size)
    if data == nil or size == 0:
      if data != nil: sdlFree(data)
      continue
    var bytes = newSeq[uint8](size.int)
    copyMem(addr bytes[0], data, size.int)
    sdlFree(data)
    result = LoadImageFromMemory(extension, bytes)
    if IsImageValid(result):
      return
  result = Image()

proc SetConfigFlags*(flags: uint32) = configFlags = flags
proc SetConfigFlags*(flags: ConfigFlags) = configFlags = flags.ord.uint32

# ------------------------------------------------------------------- timing
proc SetTargetFPS*(fps: int) =
  ## Set target FPS (maximum); 0 means no limit. Recorded as an
  ## ACTION_SETTARGETFPS automation event while recording.
  targetFps = max(fps, 0)
  recordAutomationEvent(ACTION_SETTARGETFPS, targetFps)
proc GetFrameTime*(): float32 = frameTime
proc GetTime*(): float64 =
  (getTicksNS() - startNS).float64 / 1.0e9
proc GetFPS*(): int = fps
proc WaitTime*(seconds: float64) =
  if seconds > 0: delay((seconds * 1000).uint32)

proc TakeScreenshot*(fileName: string) =
  ## Takes a screenshot of current screen (saved as PNG).
  ## Call inside the frame: captured at EndDrawing (that frame
  ## diverts to the offscreen path automatically). Outside the
  ## frame it only works with FLAG_OFFSCREEN_HINT or MSAA.
  ## Recorded as an ACTION_TAKE_SCREENSHOT automation event while
  ## recording.
  recordAutomationEvent(ACTION_TAKE_SCREENSHOT)
  if inFrame:
    screenshotPath = fileName
  else:
    let img = captureScreenImage()
    if img.width > 0:
      discard savePng(fileName, img.data, img.width, img.height, false)

proc LoadImageFromScreen*(): Image =
  ## Inside the frame: requests capture at EndDrawing, read it
  ## with GetScreenshotImage() after EndDrawing. Outside the
  ## frame: only with FLAG_OFFSCREEN_HINT or MSAA (direct-to-
  ## swapchain rendering keeps no readable copy of the frame).
  if inFrame:
    screenshotToImage = true
    Image() # filled at EndDrawing via GetScreenshotImage (extra)
  else:
    captureScreenImage()

proc GetScreenshotImage*(): Image =
  ## rayndl extra: image captured by LoadImageFromScreen in the frame.
  screenshotImage

proc GetGPUDriverName*(): string =
  ## rayndl extra (not in raylib): "vulkan", "metal", "direct3d12"...
  driverName

# ------------------------------------------------------------- core drawing
proc ClearBackground*(color: Color) =
  requestClear(color)

proc BeginDrawing*() =
  let now = getTicksNS()
  frameTime = min((now - lastFrameNS).float32 / 1.0e9'f32, 0.25'f32)
  lastFrameNS = now
  inc fpsFrames
  if now - fpsTimerNS >= 1_000_000_000'u64:
    fps = fpsFrames
    fpsFrames = 0
    fpsTimerNS = now
  beginFrame()

proc SwapScreenBuffer*() =
  ## Swap back buffer with front buffer (screen drawing): presents
  ## the current frame. EndDrawing() already does this, so calling
  ## it after EndDrawing() is a no-op; with custom frame control,
  ## call it instead of EndDrawing() to present without the frame
  ## timing and event polling EndDrawing() also performs.
  if inFrame:
    frameCpuRecordMs =
      (getTicksNS() - lastFrameNS).float32 / 1.0e6'f32
    endFrame()

proc PollInputEvents*() =
  ## Register all input events: poll SDL events and update the
  ## keyboard/mouse/touch/gamepad/gesture state (blocking first
  ## when EnableEventWaiting() is active). EndDrawing() already
  ## does this; polling again in the same frame resets the
  ## pressed/released state, as in raylib.
  pollEvents()

proc EndDrawing*() =
  ## End canvas drawing and swap buffers (double buffering):
  ## SwapScreenBuffer() + frame timing + PollInputEvents().
  SwapScreenBuffer()
  if targetFps > 0:
    let targetNS = (1.0e9 / targetFps.float64).uint64
    let elapsed = getTicksNS() - lastFrameNS
    if elapsed < targetNS:
      delay(((targetNS - elapsed) div 1_000_000).uint32)
  PollInputEvents()
  if not foreground and
     (configFlags and FLAG_WINDOW_ALWAYS_RUN.ord.uint32) == 0:
    delay(16)

proc BeginMode2D*(camera: Camera2D) = cam2dStack.add camera
proc EndMode2D*() =
  if cam2dStack.len > 0: cam2dStack.setLen(cam2dStack.len - 1)

# Nested BeginMode3D (e.g. a shadow cast inside a scene block)
# saves and restores the outer camera, frustum and scaled
# scene state, so culling always tests against the frustum of the
# block the draw belongs to.
var mode3dStack: seq[tuple[cam: Camera3D, frustum: Frustum,
                           scaled: bool]]

proc BeginMode3D*(camera: Camera3D) =
  ## Begin 3D mode with a camera. Also stores the frustum used by
  ## opt-in frustum culling (rlEnableFrustumCulling) and, when a
  ## render scale < 1 is set and the target is the screen,
  ## redirects the scene into the reduced scene target (see
  ## SetRenderScale). Nested blocks save/restore the outer state.
  if inMode3d:
    mode3dStack.add (cam: cam3d, frustum: currentFrustum(),
                     scaled: sceneActive)
  cam3d = camera
  inMode3d = true
  discard beginScaledScene()
  updateViewProj()
  updateCurrentFrustum(viewProj)
proc EndMode3D*() =
  ## End 3D mode: composite the reduced scene when render scale
  ## is active, then restore any outer BeginMode3D block.
  if not inMode3d:
    return
  # Only the block that started the scaled scene composites it;
  # a nested block (shadow cast into a render texture) leaves it.
  let outerScaled = mode3dStack.len > 0 and mode3dStack[^1].scaled
  if sceneActive and not outerScaled:
    endScaledScene()
  if mode3dStack.len > 0:
    let saved = mode3dStack.pop()
    cam3d = saved.cam
    setCurrentFrustum(saved.frustum)
    updateViewProj()
  else:
    inMode3d = false

# ------------------------------------------------- render scale (extra)
proc SetRenderScale*(scale: float32) =
  ## rayndl extension: render the 3D scene (BeginMode3D blocks on
  ## the screen target) at `scale` (clamped 0.5..1.0) of the
  ## screen resolution and composite it back upscaled with linear
  ## filtering; 2D/HUD drawn outside BeginMode3D stays at full
  ## resolution. Shading cost drops with scale^2 (0.5 = quarter
  ## pixels) at the cost of scene sharpness and one fullscreen
  ## composite pass — the composite quad replaces the direct-to-
  ## swapchain path for the scene. With MSAA the scene renders
  ## MSAA at the
  ## reduced size, resolves, and composites into the MSAA screen
  ## target. Render textures (shadow maps) and VR are not scaled.
  ## Screenshots (TakeScreenshot/LoadImageFromScreen inside the
  ## frame) are the full-resolution composited image, HUD
  ## included.
  ## Translucent 3D content composites premultiplied, which is
  ## exact for a single layer over the backdrop and approximate
  ## for stacked translucency; depth resets between separate
  ## BeginMode3D blocks of the same frame. Setting a fixed scale
  ## disables the dynamic governor.
  setRenderScale(scale)
proc GetRenderScale*(): float32 =
  ## rayndl extension: current effective render scale (0.5..1.0).
  renderScaleCur
proc SetDynamicRenderScale*(targetFps: int,
                            minScale: float32 = 0.5'f32) =
  ## rayndl extension: dynamic render scale governor. Adjusts the
  ## scale between minScale (clamped 0.5..1.0) and 1.0 to hold
  ## targetFps, evaluating the frame-time EMA every 30 frames with
  ## a hysteresis dead band (step down 15% when >10% over budget,
  ## up 10% when <75% of budget). targetFps <= 0 disables the
  ## governor and restores scale 1.0. Frame time includes vsync /
  ## SetTargetFPS waiting, so the scale only rises again when
  ## frames finish early (uncapped or target below refresh).
  setDynamicRenderScale(targetFps, minScale)
proc GetDynamicRenderScaleTargetFPS*(): int =
  ## rayndl extension: governor target FPS, 0 when disabled.
  dynamicTargetFps

proc BeginTextureMode*(target: RenderTexture2D) =
  ## Works both for LoadRenderTexture targets and for the raylib
  ## idiom of assembling a RenderTexture2D from rlgl ids
  ## (rlLoadFramebuffer + rlLoadTexture + rlFramebufferAttach):
  ## the color/depth textures resolve through the backend id
  ## registry when internalTex was never filled.
  var tex = resolveTexture(target.texture)
  var depthTex = target.internalDepthTex
  if depthTex == nil:
    depthTex = resolveTexture(target.depth).internalTex
  var format = GPU_TEXTUREFORMAT_R8G8B8A8_UNORM
  let reg = resolveTextureId(tex.id)
  if reg.tex != nil and reg.tex == tex.internalTex:
    format = reg.gpuFormat
  if tex.internalTex == nil:
    # Maybe only the framebuffer id is known (attachments were
    # registered under it).
    let fbo = resolveFramebufferId(target.id)
    if fbo.colorTexId != 0:
      tex = resolveTexture(Texture2D(id: fbo.colorTexId,
                                     width: tex.width,
                                     height: tex.height))
      let reg2 = resolveTextureId(fbo.colorTexId)
      if reg2.tex != nil: format = reg2.gpuFormat
      if depthTex == nil and fbo.depthTexId != 0:
        depthTex = resolveTextureId(fbo.depthTexId).tex
  targetStack.add Target(tex: tex.internalTex,
    depth: depthTex, w: tex.width,
    h: tex.height,
    format: format,
    samples: GPU_SAMPLECOUNT_1, isScreen: false)
  pushSegmentForTarget()
proc EndTextureMode*() =
  if targetStack.len > 0 and not targetStack[^1].isScreen:
    targetStack.setLen(targetStack.len - 1)
    pushSegmentForTarget()

proc BeginScissorMode*(x, y, width, height: int) =
  ## Coordinates in screen pixels (as in raylib), converted to pixels
  ## of the current target.
  let t = curTarget()
  let sx = t.w.float32 / max(screenW, 1).float32
  let sy = t.h.float32 / max(screenH, 1).float32
  scissorStack.add [int(x.float32 * sx), int(y.float32 * sy),
                    int(width.float32 * sx), int(height.float32 * sy)]
proc EndScissorMode*() =
  if scissorStack.len > 0: scissorStack.setLen(scissorStack.len - 1)

proc BeginBlendMode*(mode: int) = blendMode = mode
proc BeginBlendMode*(mode: BlendMode) = blendMode = mode.ord
proc EndBlendMode*() = blendMode = 0

proc GetWorldToScreen2D*(position: Vector2, camera: Camera2D): Vector2 =
  let a = camera.rotation * DEG2RAD
  let dx = position.x - camera.target.x
  let dy = position.y - camera.target.y
  vec2(camera.offset.x + (cos(a) * dx - sin(a) * dy) * camera.zoom,
       camera.offset.y + (sin(a) * dx + cos(a) * dy) * camera.zoom)
proc GetScreenToWorld2D*(position: Vector2, camera: Camera2D): Vector2 =
  let a = -camera.rotation * DEG2RAD
  let dx = (position.x - camera.offset.x) / camera.zoom
  let dy = (position.y - camera.offset.y) / camera.zoom
  vec2(camera.target.x + cos(a) * dx - sin(a) * dy,
       camera.target.y + sin(a) * dx + cos(a) * dy)

proc mat4ToMatrix(m: Mat4): Matrix =
  ## Backend column-major array -> raylib Matrix (same layout).
  Matrix(m0: m[0], m1: m[1], m2: m[2], m3: m[3],
         m4: m[4], m5: m[5], m6: m[6], m7: m[7],
         m8: m[8], m9: m[9], m10: m[10], m11: m[11],
         m12: m[12], m13: m[13], m14: m[14], m15: m[15])

proc GetCameraMatrix*(camera: Camera3D): Matrix =
  ## Get camera transform matrix (view matrix): the right-handed
  ## look-at matrix from camera.position towards camera.target
  ## with camera.up, as raylib's MatrixLookAt. Transforming the
  ## target gives (0, 0, -distance) in view space.
  mat4ToMatrix(viewMatrix(camera))

proc GetCameraMatrix2D*(camera: Camera2D): Matrix =
  ## Get camera 2d transform matrix: maps world coordinates to
  ## screen coordinates exactly as GetWorldToScreen2D (and
  ## BeginMode2D) does: offset + zoom * R(rotation) *
  ## (position - target), rotation in degrees.
  let a = camera.rotation * DEG2RAD
  let c = cos(a) * camera.zoom
  let s = sin(a) * camera.zoom
  result.m0 = c
  result.m1 = s
  result.m4 = -s
  result.m5 = c
  result.m10 = 1
  result.m12 = camera.offset.x -
    (c * camera.target.x - s * camera.target.y)
  result.m13 = camera.offset.y -
    (s * camera.target.x + c * camera.target.y)
  result.m15 = 1

# ------------------------------------------------- automation playback
proc applyAutomationWindowEvent(event: AutomationEvent) =
  ## Playback handler for WINDOW_*/ACTION_* automation events
  ## (input.nim handles the INPUT_* events).
  case event.`type`
  of WINDOW_CLOSE.ord:
    shouldClose = true
  of WINDOW_MAXIMIZE.ord:
    MaximizeWindow()
  of WINDOW_MINIMIZE.ord:
    MinimizeWindow()
  of WINDOW_RESIZE.ord:
    if event.params[0] > 0 and event.params[1] > 0:
      SetWindowSize(event.params[0], event.params[1])
      resizedFlag = true
  of ACTION_TAKE_SCREENSHOT.ord:
    TakeScreenshot(fmt"screenshot{screenshotCounter:03}.png")
    inc screenshotCounter
  of ACTION_SETTARGETFPS.ord:
    SetTargetFPS(event.params[0])
  else:
    discard

registerAutomationEventHandler(applyAutomationWindowEvent)
