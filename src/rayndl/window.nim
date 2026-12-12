## window.nim — janela, tempo, desenho core (Begin/End, modos, scissor,
## blend), monitores, clipboard e screenshot. API igual a do raylib.

import std/math
import ./types
import sdl3 except Color, GamepadButton, GamepadAxis, Texture, BlendMode, PixelFormat
import ./backend
import ./input

var
  borderlessState: bool
  fpsFrames: int
  fpsTimerNS: uint64

proc InitWindow*(width, height: int, title: string) =
  if not initBackend(width, height, title):
    shouldClose = true
    return
  pollEvents()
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
    discard # flags de criacao (MSAA, HIGHDPI...) valem no proximo InitWindow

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
proc GetMonitorPhysicalWidth*(monitor: int): int =
  ## SDL3 nao expoe tamanho fisico diretamente; estima pela escala.
  let mode = getDesktopDisplayMode(displayAt(monitor))
  if mode == nil: 0 else: int(mode.w.float32 / 3.78'f32) # ~96dpi
proc GetMonitorPhysicalHeight*(monitor: int): int =
  let mode = getDesktopDisplayMode(displayAt(monitor))
  if mode == nil: 0 else: int(mode.h.float32 / 3.78'f32)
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

proc SetConfigFlags*(flags: uint32) = configFlags = flags
proc SetConfigFlags*(flags: ConfigFlags) = configFlags = flags.ord.uint32

# -------------------------------------------------------------------- tempo
proc SetTargetFPS*(fps: int) = targetFps = max(fps, 0)
proc GetFrameTime*(): float32 = frameTime
proc GetTime*(): float64 =
  (getTicksNS() - startNS).float64 / 1.0e9
proc GetFPS*(): int = fps
proc WaitTime*(seconds: float64) =
  if seconds > 0: delay((seconds * 1000).uint32)

proc TakeScreenshot*(fileName: string) =
  ## Dentro do frame: captura no EndDrawing. Fora: baixa o ultimo frame.
  if inFrame:
    screenshotPath = fileName
  else:
    let img = captureScreenImage()
    if img.width > 0:
      discard savePng(fileName, img.data, img.width, img.height, false)

proc LoadImageFromScreen*(): Image =
  if inFrame:
    screenshotToImage = true
    Image() # preenchida no EndDrawing via GetScreenshotImage (extra)
  else:
    captureScreenImage()

proc GetScreenshotImage*(): Image =
  ## Extra do rayndl: imagem capturada por LoadImageFromScreen no frame.
  screenshotImage

proc GetGPUDriverName*(): string =
  ## Extra do rayndl (fora do raylib): "vulkan", "metal", "direct3d12"...
  driverName

# ------------------------------------------------------------- desenho core
proc ClearBackground*(color: Color) =
  var seg = addr curSegment()
  if seg.cmds.len == 0:
    seg.doClear = true
    seg.clearColor = color
  else:
    # Ja desenhou algo neste segmento: limpa com um quad em tela cheia
    # (o depth nao e limpo neste caso; ver README).
    let t = curTarget()
    batchBegin(pkTri)
    vertScreen(vec2(0, 0), color)
    vertScreen(vec2(t.w.float32, 0), color)
    vertScreen(vec2(t.w.float32, t.h.float32), color)
    vertScreen(vec2(0, 0), color)
    vertScreen(vec2(t.w.float32, t.h.float32), color)
    vertScreen(vec2(0, t.h.float32), color)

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

proc EndDrawing*() =
  endFrame()
  if targetFps > 0:
    let targetNS = (1.0e9 / targetFps.float64).uint64
    let elapsed = getTicksNS() - lastFrameNS
    if elapsed < targetNS:
      delay(((targetNS - elapsed) div 1_000_000).uint32)
  pollEvents()
  if not foreground and
     (configFlags and FLAG_WINDOW_ALWAYS_RUN.ord.uint32) == 0:
    delay(16)

proc BeginMode2D*(camera: Camera2D) = cam2dStack.add camera
proc EndMode2D*() =
  if cam2dStack.len > 0: cam2dStack.setLen(cam2dStack.len - 1)

proc BeginMode3D*(camera: Camera3D) =
  cam3d = camera
  inMode3d = true
  updateViewProj()
proc EndMode3D*() = inMode3d = false

proc BeginTextureMode*(target: RenderTexture2D) =
  targetStack.add Target(tex: target.texture.internalTex,
    depth: target.internalDepthTex, w: target.texture.width,
    h: target.texture.height,
    format: GPU_TEXTUREFORMAT_R8G8B8A8_UNORM,
    samples: GPU_SAMPLECOUNT_1, isScreen: false)
  pushSegmentForTarget()
proc EndTextureMode*() =
  if targetStack.len > 0 and not targetStack[^1].isScreen:
    targetStack.setLen(targetStack.len - 1)
    pushSegmentForTarget()

proc BeginScissorMode*(x, y, width, height: int) =
  ## Coordenadas em pixels da tela (como no raylib), convertidas para
  ## pixels do alvo atual.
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
