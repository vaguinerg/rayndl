## test_rayndl — math asserts (always) + GPU pixel test (when a
## Vulkan/Metal driver is available; without a GPU it prints SKIP).
## Run: nim c -r tests/test_rayndl.nim   (see README for SDL3 on Linux)

import std/[math, os, strformat]
import rayndl
import rayndl/backend as backend

var failures = 0
var checks = 0
proc check(cond: bool, name: string) =
  inc checks
  if cond:
    echo "  ok: ", name
  else:
    inc failures
    echo "  FAILED: ", name

proc approx(a, b, eps: float32): bool = abs(a - b) <= eps

echo "== math / collisions (no GPU) =="
check(CheckCollisionRecs(rect(0, 0, 10, 10), rect(5, 5, 10, 10)),
      "CheckCollisionRecs overlapping")
check(not CheckCollisionRecs(rect(0, 0, 10, 10), rect(20, 20, 5, 5)),
      "CheckCollisionRecs separated")
check(CheckCollisionCircles(vec2(0, 0), 10, vec2(15, 0), 10),
      "CheckCollisionCircles")
check(CheckCollisionCircleRec(vec2(12, 5), 5, rect(0, 0, 10, 10)),
      "CheckCollisionCircleRec")
check(CheckCollisionPointRec(vec2(5, 5), rect(0, 0, 10, 10)),
      "CheckCollisionPointRec")
check(CheckCollisionPointCircle(vec2(3, 4), vec2(0, 0), 5),
      "CheckCollisionPointCircle")
check(CheckCollisionPointTriangle(vec2(5, 5), vec2(0, 0), vec2(10, 0),
                                  vec2(0, 10)),
      "CheckCollisionPointTriangle inside")
check(not CheckCollisionPointTriangle(vec2(9, 9), vec2(0, 0), vec2(10, 0),
                                      vec2(0, 10)),
      "CheckCollisionPointTriangle outside")
check(CheckCollisionPointLine(vec2(5, 1), vec2(0, 0), vec2(10, 0), 2),
      "CheckCollisionPointLine")
var hit = vec2(0, 0)
check(CheckCollisionLines(vec2(0, 0), vec2(10, 10), vec2(0, 10),
                          vec2(10, 0), hit) and approx(hit.x, 5, 0.01) and
      approx(hit.y, 5, 0.01), "CheckCollisionLines crossing at (5,5)")
let inter = GetCollisionRec(rect(0, 0, 10, 10), rect(5, 5, 10, 10))
check(inter.x == 5 and inter.y == 5 and inter.width == 5 and
      inter.height == 5, "GetCollisionRec")

let cam2d = Camera2D(offset: vec2(400, 225), target: vec2(0, 0),
                     rotation: 0, zoom: 2)
let sp = GetWorldToScreen2D(vec2(10, 5), cam2d)
check(approx(sp.x, 420, 0.01) and approx(sp.y, 235, 0.01),
      "GetWorldToScreen2D with zoom")
let wp = GetScreenToWorld2D(sp, cam2d)
check(approx(wp.x, 10, 0.01) and approx(wp.y, 5, 0.01),
      "GetScreenToWorld2D inverse")

let cam3d = Camera3D(position: vec3(0, 0, 10), target: vec3(0, 0, 0),
                     up: vec3(0, 1, 0), fovy: 45,
                     projection: CAMERA_PERSPECTIVE.ord)
let center = GetWorldToScreenEx(vec3(0, 0, 0), cam3d, 800, 450)
check(approx(center.x, 400, 1) and approx(center.y, 225, 1),
      "GetWorldToScreenEx center")
let above = GetWorldToScreenEx(vec3(0, 1, 0), cam3d, 800, 450)
check(above.y < center.y, "GetWorldToScreenEx +Y is up on screen")
let ray = GetScreenToWorldRayEx(vec2(400, 225), cam3d, 800, 450)
check(approx(ray.direction.z, -1, 0.01) and approx(ray.direction.x, 0,
      0.01), "GetScreenToWorldRayEx center points to -Z")

check(ColorToInt(RED) == 0xE62937FF, "ColorToInt(RED)")
check(GetColor(0xE62937FF'u32) == RED, "GetColor")
check(Fade(RED, 0.5).a == 127, "Fade")

echo "== GPU =="
SetConfigFlags(FLAG_MSAA_4X_HINT)
InitWindow(800, 450, "rayndl test")
if not IsWindowReady():
  echo "  SKIP: no GPU/Vulkan driver on this machine; ",
       "visual verification not run."
  echo fmt"result: {checks - failures}/{checks} checks (math only)"
  quit(if failures == 0: 0 else: 1)
echo "  driver SDL_GPU: ", GetGPUDriverName()
check(GetGPUDriverName().len > 0, "GetGPUDriverName")
check(MeasureText("rayndl", 20) > 0, "MeasureText > 0")

var image = GenImageChecked(64, 64, 4, 4, GREEN, DARKGREEN)
var texture = LoadTextureFromImage(image)
UnloadImage(image)
check(IsTextureReady(texture), "LoadTextureFromImage")
var target = LoadRenderTexture(200, 150)
check(IsRenderTextureReady(target), "LoadRenderTexture")

proc pixelAt(img: Image, x, y: int): Color =
  let sx = x * img.width div 800
  let sy = y * img.height div 450
  let i = (sy * img.width + sx) * 4
  Color(r: img.data[i], g: img.data[i + 1], b: img.data[i + 2],
        a: img.data[i + 3])
proc nearColor(c, expected: Color, tol: int): bool =
  abs(c.r.int - expected.r.int) <= tol and
  abs(c.g.int - expected.g.int) <= tol and
  abs(c.b.int - expected.b.int) <= tol

# 2D frame: red circle, blue rectangle, texture, text, scissor.
for frame in 0 ..< 3:
  BeginTextureMode(target)
  ClearBackground(SKYBLUE)
  DrawCircle(100, 75, 40, DARKBLUE)
  EndTextureMode()
  BeginDrawing()
  ClearBackground(RAYWHITE)
  DrawCircle(200, 200, 50, RED)
  DrawRectangle(400, 100, 100, 80, BLUE)
  DrawTexture(texture, 600, 300, WHITE)
  DrawText("rayndl", 50, 50, 40, BLACK)
  BeginScissorMode(0, 350, 100, 100)
  DrawRectangle(0, 350, 800, 100, MAROON)
  EndScissorMode()
  DrawTextureRec(target.texture, rect(0, 0, 200, 150), vec2(550, 20),
                 WHITE)
  discard LoadImageFromScreen()
  EndDrawing()
var img = GetScreenshotImage()
check(img.width > 0, "LoadImageFromScreen")
if img.width > 0:
  check(nearColor(pixelAt(img, 200, 200), RED, 12),
        "circle center is red")
  check(nearColor(pixelAt(img, 450, 140), BLUE, 12),
        "blue rectangle")
  check(nearColor(pixelAt(img, 20, 20), RAYWHITE, 12),
        "RAYWHITE background")
  check(nearColor(pixelAt(img, 50, 400), MAROON, 12),
        "scissor draws inside")
  check(nearColor(pixelAt(img, 300, 400), RAYWHITE, 12),
        "scissor does not draw outside")
  check(nearColor(pixelAt(img, 650, 95), DARKBLUE, 16),
        "render texture with circle")
check(fileExists("build/test_screenshot.png"), "TakeScreenshot file")

# 3D frame: red cube in the center, grid; depth buffer separates faces.
var camera = Camera3D(position: vec3(0, 2, 8), target: vec3(0, 0, 0),
                      up: vec3(0, 1, 0), fovy: 45,
                      projection: CAMERA_PERSPECTIVE.ord)
for frame in 0 ..< 3:
  BeginDrawing()
  ClearBackground(RAYWHITE)
  BeginMode3D(camera)
  DrawCube(vec3(0, 0, 0), 2, 2, 2, RED)
  DrawCube(vec3(0, 0, -4), 4, 4, 1, BLUE) # behind the red one
  DrawGrid(10, 1.0)
  EndMode3D()
  discard LoadImageFromScreen()
  EndDrawing()
img = GetScreenshotImage()
if img.width > 0:
  let c = pixelAt(img, 400, 225)
  check(c.r.int > 120 and c.b.int < 120,
        "red 3D cube in the center (depth ok): " & $c)


# Slim indexed 2D batch: default-shader shapes/sprites/text/
# raygui draw as 20-byte indexed vertices (quads 4 verts + 6
# uint32 indices = 64 bytes, vs 6 x 192 = 1152 before), in the
# exact same order; custom shaders keep the full batch.
echo "== slim 2D batch =="
check(sizeof(backend.SlimVert) == 20, "SlimVert is 20 bytes")
check(MeasureText("A\u00e7\u00e3\u00f6", 20) ==
      MeasureText("A???", 20),
      "UTF-8 outside the font measures as '?' fallback")
check(MeasureText("\xff\xfe", 20) == MeasureText("??", 20),
      "invalid UTF-8 measures as '?' fallback")
proc brightPixels(img: Image, x0, y0, x1, y1: int): int =
  for y in y0 ..< y1:
    for x in x0 ..< x1:
      let c = pixelAt(img, x, y)
      if c.r.int + c.g.int + c.b.int > 300: inc result
for frame in 0 ..< 3:
  BeginDrawing()
  ClearBackground(BLACK)
  DrawRectangle(50, 50, 200, 200, RED)
  DrawRectangle(100, 100, 200, 200, Color(r: 0, g: 0, b: 255, a: 200))
  DrawCircle(600, 120, 60, GREEN)
  DrawLineEx(vec2(350, 60), vec2(500, 60), 6, ORANGE)
  DrawTexture(texture, 600, 250, WHITE)
  DrawText("Hello", 50, 320, 40, WHITE)
  DrawText("A\u00e7\u00e3\u00f6", 300, 320, 40, WHITE)
  discard GuiButton(rect(560, 360, 160, 40), "OK")
  BeginScissorMode(0, 420, 100, 30)
  DrawRectangle(0, 420, 800, 30, YELLOW)
  EndScissorMode()
  discard LoadImageFromScreen()
  EndDrawing()
img = GetScreenshotImage()
if img.width > 0:
  check(nearColor(pixelAt(img, 75, 75), RED, 12),
        "slim rectangle")
  let overlap = pixelAt(img, 150, 150)
  check(overlap.b.int > 170 and overlap.r.int < 90,
        "slim transparency order (blue over red): " & $overlap)
  check(nearColor(pixelAt(img, 600, 120), GREEN, 12),
        "slim circle")
  check(nearColor(pixelAt(img, 425, 60), ORANGE, 16),
        "slim thick line")
  let sprite = pixelAt(img, 632, 282)
  check(sprite.g.int > sprite.r.int + 50,
        "slim sprite quad: " & $sprite)
  check(brightPixels(img, 50, 320, 220, 365) > 100,
        "slim ASCII text glyphs")
  check(brightPixels(img, 300, 320, 430, 365) > 100,
        "slim UTF-8 text glyphs (fallback)")
  check(brightPixels(img, 560, 360, 720, 400) > 1000,
        "slim raygui button")
  check(nearColor(pixelAt(img, 50, 435), YELLOW, 16),
        "slim scissor inside")
  check(nearColor(pixelAt(img, 400, 435), BLACK, 12),
        "slim scissor outside")

# One slim quad uploads exactly 4*20 + 6*4 = 64 bytes.
BeginDrawing()
ClearBackground(BLACK)
DrawRectangle(10, 10, 50, 50, RED)
EndDrawing()
check(backend.frameVertexUploadBytes == 64,
      "one slim quad uploads 64 bytes (was 1152): " &
      $backend.frameVertexUploadBytes)

# HUD scenario: 100-char text + 10 rectangles.
var hudText = ""
for i in 0 ..< 100: hudText.add 'A'
BeginDrawing()
ClearBackground(BLACK)
DrawText(hudText, 10, 10, 20, WHITE)
for i in 0 ..< 10:
  DrawRectangle(10 + i * 30, 60, 20, 20, BLUE)
EndDrawing()
let hudBytes = backend.frameVertexUploadBytes
echo "  HUD upload: ", hudBytes, " bytes (full batch would be ",
     (100 + 10) * 6 * 192, ")"
check(hudBytes == Get2DDrawnCount() * 64 and
      Get2DCulledCount() > 0,
      "HUD slim upload is drawn quads x 64 bytes " &
      "(off-screen glyphs 2D-culled)")

# Custom shader in the middle: slim -> full -> slim, order kept.
let greenFs = """
#version 330
in vec2 fragTexCoord;
in vec4 fragColor;
uniform sampler2D texture0;
out vec4 finalColor;
void main() {
    finalColor = fragColor * vec4(0.0, 1.0, 0.0, 1.0);
}
"""
var greenShader = LoadShaderFromMemory("", greenFs)
if IsShaderValid(greenShader):
  for frame in 0 ..< 3:
    BeginDrawing()
    ClearBackground(BLACK)
    DrawRectangle(50, 100, 200, 200, RED)
    BeginShaderMode(greenShader)
    DrawRectangle(200, 100, 200, 200, WHITE)
    EndShaderMode()
    DrawRectangle(350, 100, 200, 200, BLUE)
    discard LoadImageFromScreen()
    EndDrawing()
  img = GetScreenshotImage()
  if img.width > 0:
    check(nearColor(pixelAt(img, 100, 200), RED, 12),
          "slim rect before custom shader")
    check(nearColor(pixelAt(img, 300, 200),
                    Color(r: 0, g: 255, b: 0, a: 255), 16),
          "full-batch rect under custom shader")
    check(nearColor(pixelAt(img, 500, 200), BLUE, 12),
          "slim rect after custom shader (order kept)")
  UnloadShader(greenShader)
else:
  echo "  SKIP: custom-shader switch (no glslc on this machine)"

# Overflow: 30000 quads = 120k slim vertices (past any uint16
# boundary) and 180k indices; buffers grow, nothing flushes.
BeginDrawing()
ClearBackground(BLACK)
for i in 0 ..< 30000:
  DrawRectangle((i mod 200) * 4, (i div 200) * 3, 3, 2,
                if i == 29999: MAGENTA else: DARKGRAY)
discard LoadImageFromScreen()
EndDrawing()
check(backend.frameVertexUploadBytes == 30000 * 64,
      "30000 slim quads upload " & $backend.frameVertexUploadBytes &
      " bytes")
img = GetScreenshotImage()
if img.width > 0:
  check(nearColor(pixelAt(img, 797, 448), MAGENTA, 24),
        "last of 30000 slim quads drawn")

UnloadRenderTexture(target)
UnloadTexture(texture)
CloseWindow()
echo fmt"result: {checks - failures}/{checks} checks passed"
quit(if failures == 0: 0 else: 1)
