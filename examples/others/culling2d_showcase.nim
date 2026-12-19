## culling2d_showcase — automatic 2D culling over a huge world:
## 40,000 sprites plus shapes/text scattered over a 12,800x12,800
## field, camera flying over it. Only the visible slice should
## emit vertices; the stats line shows drawn/culled counts,
## upload bytes and FPS. Touch/click/SPACE toggles culling
## on/off so the cost difference is visible on device.
## Desktop bench: culling2d_showcase --bench 120 --shot out.png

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

  InitWindow(1280, 720, "rayndl 2D culling showcase")
  SetTargetFPS(if benchFrames > 0: 0 else: 60)

  var img = GenImageColor(48, 48, WHITE)
  for y in 0 ..< 48:
    for x in 0 ..< 48:
      if ((x div 6) + (y div 6)) mod 2 == 0:
        ImageDrawPixel(img, x, y, Color(r: 50, g: 170, b: 230, a: 255))
      else:
        ImageDrawPixel(img, x, y, Color(r: 245, g: 190, b: 70, a: 255))
  let sprite = LoadTextureFromImage(img)
  UnloadImage(img)

  var frame = 0
  var sumDrawn, sumCulled, sumUpload = 0
  var sumCpu = 0.0'f32

  while not WindowShouldClose():
    if IsKeyPressed(KEY_SPACE) or
       (IsMouseButtonPressed(MOUSE_BUTTON_LEFT) and benchFrames == 0):
      if rlIs2DCullingEnabled(): rlDisable2DCulling()
      else: rlEnable2DCulling()
    let t = if benchFrames > 0: 2.5'f32 else: GetTime().float32
    let W = GetScreenWidth().float32
    let H = GetScreenHeight().float32
    # Camera flies a big circle over the field.
    let cam = Camera2D(
      offset: vec2(W / 2, H / 2),
      target: vec2(6400 + cos(t * 0.11'f32) * 4200,
                   6400 + sin(t * 0.13'f32) * 4200),
      rotation: sin(t * 0.07'f32) * 12, zoom: 1)
    BeginDrawing()
    ClearBackground(Color(r: 14, g: 20, b: 26, a: 255))
    BeginMode2D(cam)
    # 200x200 = 40,000 sprites over the whole field.
    for gy in 0 ..< 200:
      for gx in 0 ..< 200:
        DrawTexture(sprite, gx * 64, gy * 64, WHITE)
    # Shapes and text scattered just as wide.
    for i in 0 ..< 400:
      let x = float32((i * 977) mod 12800)
      let y = float32((i * 613) mod 12800)
      DrawCircleV(vec2(x, y), 26, Color(r: 230, g: 90, b: 90, a: 220))
      DrawRectangleRounded(rect(x + 40, y, 90, 44), 0.3, 6,
                           Color(r: 60, g: 200, b: 140, a: 220))
      DrawText(fmt"entity {i}", int(x), int(y) + 52, 20, RAYWHITE)
    EndMode2D()

    let st = frameStats()
    DrawRectangle(16, 16, 760, 118, Color(r: 0, g: 0, b: 0, a: 190))
    DrawText("rayndl 2D culling - tap/SPACE toggle",
             32, 28, 30, GOLD)
    let cullState = if rlIs2DCullingEnabled(): "ON" else: "OFF"
    DrawText(fmt"culling {cullState} " &
             fmt"drawn {Get2DDrawnCount()} culled {Get2DCulledCount()}",
             32, 68, 24, LIME)
    DrawText(fmt"upload {st.vertexUploadBytes}B draws {st.drawCalls} " &
             fmt"cpu {st.cpuRecordMs:.2f}ms fps {GetFPS()}",
             32, 100, 24, RAYWHITE)
    if shotPath.len > 0 and frame == 5:
      discard LoadImageFromScreen()
      TakeScreenshot(shotPath)
    EndDrawing()
    inc frame
    if benchFrames > 0 and frame > 10:
      sumDrawn += Get2DDrawnCount()
      sumCulled += Get2DCulledCount()
      sumUpload += frameStats().vertexUploadBytes
      sumCpu += frameStats().cpuRecordMs
      if frame >= benchFrames + 10:
        let n = benchFrames
        echo fmt"BENCH frames={n} drawn={sumDrawn div n} " &
             fmt"culled={sumCulled div n} upload={sumUpload div n} " &
             fmt"cpuMs={sumCpu / n.float32:.3f}"
        break

  UnloadTexture(sprite)
  CloseWindow()

rayndlMain: run()
