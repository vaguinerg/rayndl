## debugoverlay.nim — rayndl extension: one-call performance
## debug panel. Not in raylib.
##
## ```nim
## while not WindowShouldClose():
##   BeginDrawing()
##   # ... scene ...
##   DrawDebugOverlay()
##   EndDrawing()
## ```
##
## The panel shows measured numbers only: frame time (average,
## worst recent, and a 120-frame bar history with a 16.7 ms
## line), CPU record/submit time, draw calls, triangles,
## vertices, instances, pipeline switches, texture binds,
## render passes, per-frame upload bytes, live GPU buffers /
## textures / pipelines, process RAM, and the rendering setup
## (driver, present mode, resolution, render scale, MSAA,
## direct swapchain vs fullscreen blit).
##
## Honest limit: SDL_GPU exposes no portable GPU timestamp
## query, so there is no true GPU time here. Frame time is
## wall clock between BeginDrawing calls (CPU + present wait);
## "cpu" is update + draw recording, "submit" is the CPU time
## inside EndDrawing (upload + record + submit). If frame time
## is high while cpu+submit is low, the GPU (or vsync) is the
## bottleneck; if cpu is high, it is game/recording code; if
## submit is high, look at uploads and draw-call count.
##
## Cost when not drawn: a few integer increments per draw call
## in the backend counters. Draw it last, outside BeginMode3D.

import std/[math, strformat, strutils]
import ./types
import ./backend
import ./shapes
import ./text
import sdl3 except Color, GamepadButton, GamepadAxis, Texture,
  BlendMode, PixelFormat

export backend.FrameStats, backend.frameStats

var
  shown = true
  history: array[120, float32] ## frame ms, ring buffer
  historyPos: int
  historyCount: int
  lastSeenFrame = -1

proc ToggleDebugOverlay*() =
  ## rayndl extension: show/hide the debug overlay. The overlay
  ## starts shown; DrawDebugOverlay draws nothing while hidden,
  ## so call it unconditionally and toggle from a key/tap.
  shown = not shown

proc IsDebugOverlayShown*(): bool =
  ## rayndl extension: whether DrawDebugOverlay currently draws.
  shown

proc SetDebugOverlayShown*(visible: bool) =
  ## rayndl extension: set debug overlay visibility.
  shown = visible

proc fmtBytes(n: int): string =
  if n >= 1024 * 1024:
    fmt"{n.float32 / 1048576:.2f} MB"
  elif n >= 1024:
    fmt"{n.float32 / 1024:.1f} KB"
  else:
    $n & " B"

proc processRamBytes(): int =
  ## Resident set size from /proc (Linux/Android); 0 elsewhere.
  when defined(linux) or defined(android):
    try:
      for line in lines("/proc/self/status"):
        if line.startsWith("VmRSS:"):
          return parseInt(line.splitWhitespace()[1]) * 1024
    except CatchableError:
      discard
  0

proc DrawDebugOverlay*(x, y: int) =
  ## rayndl extension: draw the performance debug panel with its
  ## top-left corner at (x, y). Call once per frame, last,
  ## outside BeginMode3D. See the module header for what each
  ## number means and what cannot be measured (true GPU time).
  if not shown or not ready:
    return
  # One history sample per frame, however often this is called.
  if frameCounter != lastSeenFrame:
    lastSeenFrame = frameCounter
    history[historyPos] = frameTime * 1000
    historyPos = (historyPos + 1) mod history.len
    historyCount = min(historyCount + 1, history.len)
  var avgMs, worstMs = 0'f32
  if historyCount > 0:
    var sum = 0'f32
    for i in 0 ..< historyCount:
      sum += history[i]
      worstMs = max(worstMs, history[i])
    avgMs = sum / historyCount.float32
  let st = frameStats()
  let scale = clamp(min(screenW, screenH).float32 / 720, 0.8, 2.0)
  let fontSize = int(16 * scale)
  let lineH = int(20 * scale)
  let pad = int(10 * scale)
  let msaa = if sampleCount == GPU_SAMPLECOUNT_4: "4x"
             elif sampleCount == GPU_SAMPLECOUNT_2: "2x"
             else: "off"
  let ram = processRamBytes()
  var lines = @[
    fmt"FPS {fps}  frame {frameTime * 1000:.2f} ms  " &
      fmt"avg {avgMs:.2f}  worst {worstMs:.2f}",
    fmt"cpu {st.cpuRecordMs:.2f} ms  submit {st.submitMs:.2f} ms" &
      (if targetFps > 0: fmt"  target {targetFps}" else: ""),
    fmt"draws {st.drawCalls}  tris {st.triangles}  " &
      fmt"verts {st.vertices}  inst {st.instances}",
    fmt"pipes {st.pipelineSwitches}  texbind {st.textureBinds}  " &
      fmt"passes {st.renderPasses}  segs {st.segments}",
    fmt"2d drawn {st.culling2dDrawn}  culled {st.culling2dCulled}",
    fmt"upload vtx {fmtBytes(st.vertexUploadBytes)}  " &
      fmt"uniform {fmtBytes(st.uniformBytes)}" &
      (if st.boneUploadBytes > 0:
         "  bone " & fmtBytes(st.boneUploadBytes) else: ""),
    fmt"gpu bufs {st.staticBufferCount} " &
      fmt"({fmtBytes(st.staticBufferBytes)})  " &
      fmt"tex {st.textureCount} ({fmtBytes(st.textureBytes)})",
    fmt"pipelines {st.pipelineCount}  samplers {st.samplerCount}  " &
      fmt"batch {fmtBytes(st.batchBufferBytes)}",
    fmt"{driverName}  present {presentName}  " &
      fmt"{renderW}x{renderH} (win {screenW}x{screenH})",
    fmt"scale {renderScaleCur:.2f}  msaa {msaa}  " &
      (if st.directSwapchain: "direct swapchain"
       elif st.blit: "offscreen + blit"
       else: "offscreen") &
      (if st.opaqueNoBlendDraws > 0:
         fmt"  noblend {st.opaqueNoBlendDraws}" else: ""),
  ]
  if ram > 0:
    lines.add fmt"ram {fmtBytes(ram)}  " &
      fmt"sys {getSystemRAM()} MB  cores {getNumLogicalCPUCores()}"
  var textW = 0
  for line in lines:
    textW = max(textW, MeasureText(line, fontSize))
  let graphH = int(48 * scale)
  let panelW = textW + pad * 2
  let panelH = pad * 2 + lines.len * lineH + graphH + pad
  DrawRectangle(x, y, panelW, panelH, Color(r: 0, g: 0, b: 0, a: 190))
  DrawRectangleLines(x, y, panelW, panelH,
                     Color(r: 255, g: 255, b: 255, a: 90))
  for i, line in lines:
    let col = if i == 0:
                if avgMs <= 16.7: Color(r: 120, g: 255, b: 120, a: 255)
                elif avgMs <= 33.3: Color(r: 255, g: 220, b: 90, a: 255)
                else: Color(r: 255, g: 110, b: 110, a: 255)
              else:
                Color(r: 235, g: 235, b: 235, a: 255)
    DrawText(line, x + pad, y + pad + i * lineH, fontSize, col)
  # Frame-time history bars, oldest left; 33.3 ms fills the graph.
  let gx = x + pad
  let gy = y + pad + lines.len * lineH + pad
  let gw = panelW - pad * 2
  DrawRectangle(gx, gy, gw, graphH, Color(r: 255, g: 255, b: 255, a: 28))
  let lineY = gy + graphH - int(graphH.float32 * 16.7 / 33.3)
  DrawRectangle(gx, lineY, gw, 1, Color(r: 255, g: 220, b: 90, a: 160))
  if historyCount > 0:
    let barW = max(1, gw div history.len)
    for i in 0 ..< historyCount:
      let idx = (historyPos - historyCount + i + history.len * 2) mod
        history.len
      let ms = history[idx]
      let h = clamp(int(graphH.float32 * ms / 33.3), 1, graphH)
      let col = if ms <= 16.7: Color(r: 90, g: 220, b: 120, a: 255)
                elif ms <= 33.3: Color(r: 255, g: 200, b: 70, a: 255)
                else: Color(r: 255, g: 90, b: 90, a: 255)
      DrawRectangle(gx + i * barW, gy + graphH - h, barW, h, col)

proc DrawDebugOverlay*() =
  ## rayndl extension: draw the performance debug panel in the
  ## top-left corner. One call in the loop is enough; see
  ## DrawDebugOverlay(x, y) and the module header.
  DrawDebugOverlay(10, 10)
