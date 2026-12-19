## hud_showcase — dense HUD/text/2D scene exercising the aggressive
## 2D optimizations: instanced quads (rects, glyphs, sprites),
## SDF circle/ring/rounded shapes, adaptive tessellation, cached
## text layout and tile-grid drawing. Touch/click/SPACE toggles
## density; the stats line shows draws/upload from frameStats().
## Desktop bench: hud_showcase --bench 120 --shot out.png

import std/[math, os, strformat, strutils]
import rayndl

proc run() =
  var benchFrames = 0
  var shotPath = ""
  when not defined(android):
    let args = commandLineParams()
    var i = 0
    while i < args.len:
      if args[i] == "--bench" and i + 1 < args.len:
        benchFrames = parseInt(args[i + 1]); i += 2
      elif args[i] == "--shot" and i + 1 < args.len:
        shotPath = args[i + 1]; i += 2
      else: inc i

  InitWindow(1280, 720, "rayndl HUD showcase")
  SetTargetFPS(if benchFrames > 0: 0 else: 60)

  # Checker sprite texture (generated, no assets).
  var img = GenImageColor(64, 64, WHITE)
  for y in 0 ..< 64:
    for x in 0 ..< 64:
      if ((x div 8) + (y div 8)) mod 2 == 0:
        ImageDrawPixel(img, x, y, Color(r: 40, g: 160, b: 220, a: 255))
      else:
        ImageDrawPixel(img, x, y, Color(r: 240, g: 180, b: 60, a: 255))
  let sprite = LoadTextureFromImage(img)
  UnloadImage(img)

  var dense = true
  var frame = 0
  var sumDraws, sumUpload, sumBinds, sumPipe = 0
  var sumCpu = 0.0'f32

  while not WindowShouldClose():
    if IsKeyPressed(KEY_SPACE) or
       (IsMouseButtonPressed(MOUSE_BUTTON_LEFT) and benchFrames == 0):
      dense = not dense
    let t = if benchFrames > 0: 1.25'f32 else: GetTime().float32
    let W = GetScreenWidth().float32
    let H = GetScreenHeight().float32
    let sx = W / 1280.0'f32
    let sy = H / 720.0'f32
    BeginDrawing()
    ClearBackground(Color(r: 16, g: 18, b: 28, a: 255))

    # Tile grid of sprites (tilemap-style repeated texture quads).
    let cols = if dense: 40 else: 20
    let rows = if dense: 8 else: 4
    for gy in 0 ..< rows:
      for gx in 0 ..< cols:
        let px = (gx * 32).float32 * sx
        let py = (gy * 32).float32 * sy
        DrawTextureRec(sprite, rect(0, 0, 64, 64),
                       vec2(px, py), Color(r: 255, g: 255, b: 255, a: 90))

    # Rect panels + bars (instanced color quads).
    for p in 0 ..< (if dense: 24 else: 8):
      let px = (20 + (p mod 6) * 210).float32 * sx
      let py = (470 + (p div 6) * 58).float32 * sy
      DrawRectangleRounded(rect(px, py, 190 * sx, 58 * sy), 0.25, 6,
                           Color(r: 30, g: 38, b: 58, a: 235))
      let fill = 0.25'f32 + 0.7'f32 *
        abs(sin(t * 1.7'f32 + p.float32 * 0.6'f32))
      DrawRectangle(int(px + 10 * sx), int(py + 34 * sy),
                    int(170 * sx * fill), max(4, int(12 * sy)),
                    Color(r: 80, g: 220, b: 140, a: 255))
      DrawText(fmt"PANEL {p} HP {int(fill * 100)}%",
               int(px + 10 * sx), int(py + 8 * sy),
               max(10, int(18 * sy)), RAYWHITE)

    # SDF circles / rings / ellipses.
    for c in 0 ..< (if dense: 160 else: 40):
      let cx = (40 + (c mod 20) * 64).float32 * sx
      let cy = (410 + (c div 20) * 26).float32 * sy +
               sin(t * 2 + c.float32) * 4 * sy
      let col = Color(r: uint8(120 + (c * 37) mod 120),
                      g: uint8(160 + (c * 53) mod 90),
                      b: 230, a: 220)
      if c mod 3 == 0:
        DrawRing(vec2(cx, cy), 7 * sx, 13 * sx, 0, 360, 0, col)
      elif c mod 3 == 1:
        DrawCircleV(vec2(cx, cy), 12 * sx, col)
      else:
        DrawEllipse(int(cx), int(cy), 16 * sx, 9 * sy, col)

    # Dense repeated text (layout cache + glyph quads).
    for line in 0 ..< (if dense: 18 else: 6):
      DrawText("The quick brown fox jumps over 0123456789 lazy dogs!",
               int(24 * sx), int(268 * sy) + line * max(10, int(13 * sy)),
               max(9, int(15 * sy)),
               Color(r: 200, g: 215, b: 255, a: 200))

    DrawText("rayndl HUD showcase - tap/SPACE density",
             int(24 * sx), int(14 * sy), max(14, int(30 * sy)), GOLD)
    let st = frameStats()
    DrawText(fmt"draws {st.drawCalls} upload {st.vertexUploadBytes}B " &
             fmt"binds {st.textureBinds} pipes {st.pipelineSwitches} " &
             fmt"cpu {st.cpuRecordMs:.2f}ms fps {GetFPS()}",
             int(24 * sx), int(52 * sy), max(11, int(20 * sy)), LIME)
    if shotPath.len > 0 and frame == 5:
      discard LoadImageFromScreen()
      TakeScreenshot(shotPath)
    EndDrawing()
    inc frame
    if benchFrames > 0 and frame > 10:
      let s2 = frameStats()
      sumDraws += s2.drawCalls
      sumUpload += s2.vertexUploadBytes
      sumBinds += s2.textureBinds
      sumPipe += s2.pipelineSwitches
      sumCpu += s2.cpuRecordMs
      if frame >= benchFrames + 10:
        let n = benchFrames
        echo fmt"BENCH frames={n} draws={sumDraws div n} " &
             fmt"upload={sumUpload div n} binds={sumBinds div n} " &
             fmt"pipes={sumPipe div n} cpuMs={sumCpu / n.float32:.3f}"
        break

  UnloadTexture(sprite)
  CloseWindow()

rayndlMain: run()
