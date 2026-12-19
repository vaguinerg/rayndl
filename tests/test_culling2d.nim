## test_culling2d — automatic 2D culling: pure intersection
## math, exact counters, pixel-identical equivalence with
## culling on/off (camera rotation/zoom, scissor, render
## texture, rotated text/NPatch, NaN bounds), exclusions
## (custom shader, VR) and a 10k off-screen sprite bench.
## Run headless like the other GPU suites (SwiftShader/Xvfb).

import std/[math, strformat]
import rayndl

var failures = 0
var checks = 0
proc check(cond: bool, name: string) =
  inc checks
  if cond:
    echo "  ok: ", name
  else:
    inc failures
    echo "  FAILED: ", name

let nan32 = 0.0'f32 / 0.0'f32
let inf32 = 1.0'f32 / 0.0'f32

echo "== pure intersection math (no GPU) =="
check(rlIs2DCullingEnabled(), "2D culling enabled by default")
check(rlGet2DCullingMargin() == 2, "margin defaults to 2 px")
rlSet2DCullingMargin(nan32)
check(rlGet2DCullingMargin() == 0, "NaN margin stored as 0")
rlSet2DCullingMargin(-5)
check(rlGet2DCullingMargin() == 0, "negative margin stored as 0")
rlSet2DCullingMargin(2)

proc vis(b: Rectangle, margin: float32 = 2,
         scissor: array[4, int] = [0, 0, 0, 0],
         hasScissor: bool = false): bool =
  rectVisibleInTarget(b, 640, 360, scissor, hasScissor, margin)

check(vis(rect(10, 10, 50, 50)), "inside target visible")
check(not vis(rect(-100, 10, 50, 50)), "outside left culled")
check(not vis(rect(700, 10, 50, 50)), "outside right culled")
check(not vis(rect(10, -100, 50, 50)), "outside top culled")
check(not vis(rect(10, 400, 50, 50)), "outside bottom culled")
check(vis(rect(-50, 10, 50, 50), margin = 0),
      "touching left edge visible")
check(vis(rect(640, 10, 50, 50), margin = 0),
      "touching right edge visible")
check(vis(rect(-51, 10, 50, 50), margin = 2),
      "1 px out saved by 2 px margin")
check(not vis(rect(-51, 10, 50, 50), margin = 0),
      "1 px out culled with 0 margin")
check(vis(rect(-10, 10, 50, 50)), "partially visible drawn")
check(vis(rect(60, 10, -50, 50)), "negative width normalized")
check(not vis(rect(-10, 10, -50, 50), margin = 0),
      "negative width outside culled")
check(vis(rect(nan32, 10, 50, 50)), "NaN bounds visible")
check(vis(rect(10, 10, inf32, 50)), "infinite bounds visible")
check(vis(rect(10, 10, 50, 50), margin = nan32),
      "NaN margin visible")
check(not vis(rect(500, 10, 50, 50), scissor = [0, 0, 200, 200],
              hasScissor = true),
      "inside target but outside scissor culled")
check(vis(rect(150, 10, 50, 50), scissor = [0, 0, 200, 200],
          hasScissor = true),
      "crossing scissor edge drawn")
check(not vis(rect(10, 10, 50, 50), scissor = [0, 0, 0, 200],
              hasScissor = true),
      "empty scissor culls finite bounds")
check(vis(rect(10, 10, 50, 50), scissor = [0, 0, 0, 200],
          hasScissor = false),
      "disabled scissor ignored")
check(rectVisibleInTarget(rect(-100, 0, 10, 10), 0, 0,
                          [0, 0, 0, 0], false, 2),
      "unknown target never culls")

echo "== GPU =="
InitWindow(640, 360, "rayndl 2D culling test")
if not IsWindowReady():
  echo "  SKIP: no GPU/Vulkan driver on this machine"
  echo fmt"result: {checks - failures}/{checks} checks (math only)"
  quit(if failures == 0: 0 else: 1)
echo "  driver SDL_GPU: ", GetGPUDriverName()

var texImg = GenImageColor(32, 32, RED)
let tex = LoadTextureFromImage(texImg)
UnloadImage(texImg)
let rt = LoadRenderTexture(200, 150)

const sheetJson = """{"frames":{"f 0.png":{"frame":{"x":0,"y":0,
"w":16,"h":16},"rotated":false,"trimmed":false,
"spriteSourceSize":{"x":0,"y":0,"w":16,"h":16},
"sourceSize":{"w":16,"h":16},"duration":100}},
"meta":{"app":"test","version":"1","image":"sheet.png",
"format":"RGBA8888","size":{"w":16,"h":16},"scale":"1",
"frameTags":[{"name":"idle","from":0,"to":0,
"direction":"forward"}]}}"""
var sheetImg = GenImageColor(16, 16, GREEN)
let sprite = LoadAsepriteFromMemory(sheetJson, sheetImg)
UnloadImage(sheetImg)
check(IsAsepriteValid(sprite), "synthetic aseprite sprite loads")

proc drawScene() =
  ClearBackground(Color(r: 24, g: 26, b: 32, a: 255))
  # Partially visible on every edge + fully outside shapes.
  DrawRectangle(-20, 20, 60, 40, RED)
  DrawRectangle(620, 20, 60, 40, GREEN)
  DrawRectangle(100, -20, 60, 40, BLUE)
  DrawRectangle(100, 340, 60, 40, YELLOW)
  DrawRectangle(-500, -500, 60, 40, PURPLE)
  DrawRectangle(2000, 2000, 60, 40, PURPLE)
  DrawCircle(320, 90, 40, ORANGE)
  DrawCircle(-100, 90, 40, ORANGE)
  DrawEllipse(420, 90, 50, 25, PINK)
  DrawRing(vec2(520, 90), 15, 35, 0, 360, 0, SKYBLUE)
  DrawRectangleRounded(rect(40, 120, 120, 60), 0.4, 8, LIME)
  DrawRectangleGradientEx(rect(200, 120, 100, 60),
                          RED, BLUE, GREEN, YELLOW)
  DrawLineEx(vec2(-50, 220), vec2(200, 220), 6, WHITE)
  DrawLineBezier(vec2(220, 260), vec2(420, 260), 5, MAGENTA)
  DrawTriangleFan([vec2(480, 200), vec2(560, 200), vec2(520, 280)],
                  BROWN)
  DrawTriangleStrip([vec2(40, 300), vec2(90, 260), vec2(140, 300),
                     vec2(190, 260)], GRAY)
  DrawSplineCatmullRom([vec2(220, 320), vec2(300, 290),
                        vec2(380, 320), vec2(460, 290)], 4, GOLD)
  DrawPoly(vec2(580, 300), 6, 30, 15, VIOLET)
  DrawTexture(tex, 240, 30, WHITE)
  DrawTexture(tex, -200, 30, WHITE)
  DrawTexturePro(tex, rect(0, 0, 32, 32), rect(300, 30, 64, 64),
                 vec2(32, 32), 30, WHITE)
  DrawTextureNPatch(tex,
    NPatchInfo(source: rect(0, 0, 32, 32), left: 8, top: 8,
               right: 8, bottom: 8, layout: NPATCH_NINE_PATCH.ord),
    rect(500, 130, 110, 70), vec2(55, 35), 20, WHITE)
  DrawText("visible text", 40, 200, 20, RAYWHITE)
  DrawText("offscreen text", -500, 200, 20, RAYWHITE)
  DrawText("partially off the right edge here", 560, 230, 20,
           RAYWHITE)
  DrawTextPro(GetFontDefault(), "rotated", vec2(420, 200),
              vec2(0, 0), 35, 20, 1, RAYWHITE)
  DrawTextCodepoints(GetFontDefault(), [65, 66, 67],
                     vec2(40, 240), 20, 1, RAYWHITE)
  DrawAseprite(sprite, 0, vec2(160, 200))
  DrawAseprite(sprite, 0, vec2(-500, 200))
  # Rotated/zoomed camera.
  BeginMode2D(Camera2D(offset: vec2(320, 180), target: vec2(0, 0),
                       rotation: 30, zoom: 1.5))
  DrawRectangle(-40, -20, 80, 40, Color(r: 200, g: 120, b: 40, a: 200))
  DrawRectangle(2000, 2000, 80, 40, RED)
  DrawCircle(80, 40, 25, SKYBLUE)
  DrawText("camera", -30, 30, 16, WHITE)
  EndMode2D()
  # Scissor.
  BeginScissorMode(0, 0, 320, 360)
  DrawRectangle(400, 300, 80, 40, RED)
  DrawRectangle(240, 300, 80, 40, GREEN)
  EndScissorMode()
  # Render texture content, then blit it.
  BeginTextureMode(rt)
  ClearBackground(Color(r: 10, g: 40, b: 60, a: 255))
  DrawRectangle(20, 20, 60, 40, YELLOW)
  DrawRectangle(500, 20, 60, 40, RED)
  DrawText("rt", 20, 80, 20, WHITE)
  EndTextureMode()
  DrawTextureRec(rt.texture, rect(0, 0, 200, -150),
                 vec2(420, 190), WHITE)

proc capture(enabled: bool): Image =
  if enabled: rlEnable2DCulling()
  else: rlDisable2DCulling()
  for warm in 0 ..< 2:
    BeginDrawing()
    drawScene()
    EndDrawing()
  BeginDrawing()
  drawScene()
  discard LoadImageFromScreen()
  EndDrawing()
  GetScreenshotImage()

var imgOn = capture(true)
var imgOff = capture(false)
check(imgOn.width == imgOff.width and imgOn.height == imgOff.height,
      "capture sizes match")
var diffBytes = 0
if imgOn.data.len == imgOff.data.len:
  for i in 0 ..< imgOn.data.len:
    if imgOn.data[i] != imgOff.data[i]:
      inc diffBytes
else:
  diffBytes = -1
check(diffBytes == 0,
      fmt"pixel-identical culling on/off (diff bytes {diffBytes})")
UnloadImage(imgOn)
UnloadImage(imgOff)
rlEnable2DCulling()

echo "== exact counters =="
proc counterFrame(body: proc()) =
  reset2DCullingStats()
  BeginDrawing()
  ClearBackground(BLACK)
  body()
  EndDrawing()

counterFrame(proc() =
  DrawRectangle(10, 10, 40, 40, RED)
  DrawRectangle(60, 10, 40, 40, RED)
  DrawRectangle(110, 10, 40, 40, RED)
  DrawRectangle(-200, 10, 40, 40, RED)
  DrawRectangle(2000, 10, 40, 40, RED)
  DrawTexture(tex, 160, 10, WHITE)
  DrawTexture(tex, -200, 10, WHITE))
check(Get2DDrawnCount() == 4 and Get2DCulledCount() == 3,
      fmt"rect+texture drawn/culled 4/3 (got " &
      fmt"{Get2DDrawnCount()}/{Get2DCulledCount()})")

rlDisable2DCulling()
counterFrame(proc() =
  DrawRectangle(10, 10, 40, 40, RED)
  DrawRectangle(-200, 10, 40, 40, RED)
  DrawTexture(tex, -200, 10, WHITE))
check(Get2DDrawnCount() == 3 and Get2DCulledCount() == 0,
      "disabled: everything drawn, nothing culled")
rlEnable2DCulling()

counterFrame(proc() =
  DrawText("gone", -500, 10, 20, WHITE)
  DrawAseprite(sprite, 0, vec2(-500, 10))
  DrawAseprite(sprite, 0, vec2(10, 10)))
check(Get2DDrawnCount() == 1 and Get2DCulledCount() == 2,
      fmt"offscreen text+aseprite culled once each (got " &
      fmt"{Get2DDrawnCount()}/{Get2DCulledCount()})")

echo "== margin / scissor / camera / render texture =="
rlSet2DCullingMargin(2)
counterFrame(proc() = DrawRectangle(-10, 10, 8, 40, RED))
check(Get2DCulledCount() == 0, "margin 2 saves rect ending at -2")
rlSet2DCullingMargin(0)
counterFrame(proc() = DrawRectangle(-10, 10, 8, 40, RED))
check(Get2DCulledCount() == 1, "margin 0 culls rect ending at -2")
rlSet2DCullingMargin(2)

counterFrame(proc() =
  BeginScissorMode(0, 0, 200, 360)
  DrawRectangle(300, 10, 40, 40, RED)
  DrawRectangle(100, 10, 40, 40, RED)
  EndScissorMode())
check(Get2DDrawnCount() == 1 and Get2DCulledCount() == 1,
      "scissor gates draws")

counterFrame(proc() =
  BeginMode2D(Camera2D(offset: vec2(640, 360), target: vec2(0, 0),
                       rotation: 0, zoom: -1))
  DrawRectangle(0, 0, 20, 20, RED)     # maps to 620..640, 340..360
  DrawRectangle(700, 400, 20, 20, RED) # maps off-target
  EndMode2D())
check(Get2DDrawnCount() == 1 and Get2DCulledCount() == 1,
      "negative-zoom camera gates correctly")

counterFrame(proc() =
  BeginTextureMode(rt)
  ClearBackground(BLACK)
  DrawRectangle(10, 10, 40, 40, RED)
  DrawRectangle(500, 10, 40, 40, RED)
  EndTextureMode())
check(Get2DDrawnCount() == 1 and Get2DCulledCount() == 1,
      "render texture target gates correctly")

counterFrame(proc() =
  DrawRectangleRec(rect(nan32, 10, 40, 40), RED)
  DrawRectangleRec(rect(10, 10, inf32, 40), RED))
check(Get2DDrawnCount() == 2 and Get2DCulledCount() == 0,
      "NaN/infinite bounds always draw")

echo "== exclusions =="
let fragShader = LoadShaderFromMemory("", """
#version 330
in vec2 fragTexCoord;
in vec4 fragColor;
uniform sampler2D texture0;
uniform vec4 colDiffuse;
out vec4 finalColor;
void main() {
    finalColor = texture(texture0, fragTexCoord) *
                 fragColor * colDiffuse;
}
""")
if IsShaderValid(fragShader):
  counterFrame(proc() =
    BeginShaderMode(fragShader)
    DrawRectangle(-500, 10, 40, 40, RED)
    EndShaderMode())
  check(Get2DCulledCount() == 0 and Get2DDrawnCount() == 1,
        "custom shader never 2D-culled")
  UnloadShader(fragShader)
else:
  echo "  SKIP: fragment shader (no glslc on this machine)"

let vrDevice = VrDeviceInfo(
  hResolution: 2160, vResolution: 1200,
  hScreenSize: 0.133793'f32, vScreenSize: 0.0669'f32,
  eyeToScreenDistance: 0.041'f32, lensSeparationDistance: 0.07'f32,
  interpupillaryDistance: 0.07'f32,
  lensDistortionValues: [1.0'f32, 0.22, 0.24, 0.0],
  chromaAbCorrection: [0.996'f32, -0.004, 1.014, 0.0])
let vrConfig = LoadVrStereoConfig(vrDevice)
counterFrame(proc() =
  BeginVrStereoMode(vrConfig)
  DrawRectangle(-500, 10, 40, 40, RED)
  EndVrStereoMode())
check(Get2DCulledCount() == 0,
      "VR never 2D-culled")
UnloadVrStereoConfig(vrConfig)

echo "== bench: 10k off-screen sprites + visible HUD =="
proc benchSprites(enabled: bool): tuple[ms: float64, upload: int] =
  if enabled: rlEnable2DCulling()
  else: rlDisable2DCulling()
  reset2DCullingStats()
  BeginDrawing()
  ClearBackground(BLACK)
  let t0 = GetTime()
  for i in 0 ..< 10000:
    DrawTexture(tex, -200 - (i mod 100) * 40,
                -200 - (i div 100) * 40, WHITE)
  result.ms = (GetTime() - t0) * 1000
  EndDrawing()
  result.upload = frameStats().vertexUploadBytes

let benchOn = benchSprites(true)
check(Get2DCulledCount() == 10000 and Get2DDrawnCount() == 0,
      fmt"10k off-screen sprites all culled (got " &
      fmt"{Get2DCulledCount()})")
let benchOff = benchSprites(false)
check(Get2DDrawnCount() == 10000 and Get2DCulledCount() == 0,
      "10k off-screen sprites drawn with culling off")
echo fmt"  bench emission: on {benchOn.ms:.2f} ms, " &
     fmt"off {benchOff.ms:.2f} ms; upload on " &
     fmt"{benchOn.upload} B, off {benchOff.upload} B"
check(benchOn.upload < benchOff.upload div 10,
      "culled upload at least 10x smaller")
rlEnable2DCulling()

reset2DCullingStats()
BeginDrawing()
ClearBackground(BLACK)
let hudT0 = GetTime()
for i in 0 ..< 500:
  DrawRectangle(10 + (i mod 20) * 30, 10 + (i div 20) * 12,
                24, 8, GRAY)
for i in 0 ..< 50:
  DrawText("HUD 12345", 10, 10 + i * 7, 12, WHITE)
let hudMs = (GetTime() - hudT0) * 1000
EndDrawing()
echo fmt"  bench visible HUD emission: {hudMs:.2f} ms, " &
     fmt"drawn {Get2DDrawnCount()}, culled {Get2DCulledCount()}"
check(Get2DCulledCount() == 0 and Get2DDrawnCount() > 500,
      "visible HUD fully drawn, nothing culled")

UnloadRenderTexture(rt)
UnloadTexture(tex)
CloseWindow()
echo fmt"result: {checks - failures}/{checks} checks"
quit(if failures == 0: 0 else: 1)
