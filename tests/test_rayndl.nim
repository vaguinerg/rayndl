## test_rayndl — math asserts (always) + GPU pixel test (when a
## Vulkan/Metal driver is available; without a GPU it prints SKIP).
## Run: nim c -r tests/test_rayndl.nim   (see README for SDL3 on Linux)

import std/[math, os, strformat]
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
  EndDrawing()
var img = LoadImageFromScreen()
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
TakeScreenshot("build/test_screenshot.png")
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
  EndDrawing()
img = LoadImageFromScreen()
if img.width > 0:
  let c = pixelAt(img, 400, 225)
  check(c.r.int > 120 and c.b.int < 120,
        "red 3D cube in the center (depth ok): " & $c)

UnloadRenderTexture(target)
UnloadTexture(texture)
CloseWindow()
echo fmt"result: {checks - failures}/{checks} checks passed"
quit(if failures == 0: 0 else: 1)
