## test_rayndl — asserts matematicos (sempre) + teste de pixels na GPU
## (quando ha driver Vulkan/Metal; sem GPU, imprime SKIP e nao finge).
## Rodar: nim c -r tests/test_rayndl.nim   (ver README p/ SDL3 no Linux)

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
    echo "  FALHOU: ", name

proc approx(a, b, eps: float32): bool = abs(a - b) <= eps

echo "== matematica / colisoes (sem GPU) =="
check(CheckCollisionRecs(rect(0, 0, 10, 10), rect(5, 5, 10, 10)),
      "CheckCollisionRecs sobrepostos")
check(not CheckCollisionRecs(rect(0, 0, 10, 10), rect(20, 20, 5, 5)),
      "CheckCollisionRecs separados")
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
      "CheckCollisionPointTriangle dentro")
check(not CheckCollisionPointTriangle(vec2(9, 9), vec2(0, 0), vec2(10, 0),
                                      vec2(0, 10)),
      "CheckCollisionPointTriangle fora")
check(CheckCollisionPointLine(vec2(5, 1), vec2(0, 0), vec2(10, 0), 2),
      "CheckCollisionPointLine")
var hit = vec2(0, 0)
check(CheckCollisionLines(vec2(0, 0), vec2(10, 10), vec2(0, 10),
                          vec2(10, 0), hit) and approx(hit.x, 5, 0.01) and
      approx(hit.y, 5, 0.01), "CheckCollisionLines cruzamento em (5,5)")
let inter = GetCollisionRec(rect(0, 0, 10, 10), rect(5, 5, 10, 10))
check(inter.x == 5 and inter.y == 5 and inter.width == 5 and
      inter.height == 5, "GetCollisionRec")

let cam2d = Camera2D(offset: vec2(400, 225), target: vec2(0, 0),
                     rotation: 0, zoom: 2)
let sp = GetWorldToScreen2D(vec2(10, 5), cam2d)
check(approx(sp.x, 420, 0.01) and approx(sp.y, 235, 0.01),
      "GetWorldToScreen2D com zoom")
let wp = GetScreenToWorld2D(sp, cam2d)
check(approx(wp.x, 10, 0.01) and approx(wp.y, 5, 0.01),
      "GetScreenToWorld2D inverso")

let cam3d = Camera3D(position: vec3(0, 0, 10), target: vec3(0, 0, 0),
                     up: vec3(0, 1, 0), fovy: 45,
                     projection: CAMERA_PERSPECTIVE.ord)
let center = GetWorldToScreenEx(vec3(0, 0, 0), cam3d, 800, 450)
check(approx(center.x, 400, 1) and approx(center.y, 225, 1),
      "GetWorldToScreenEx centro")
let above = GetWorldToScreenEx(vec3(0, 1, 0), cam3d, 800, 450)
check(above.y < center.y, "GetWorldToScreenEx Y para cima na tela")
let ray = GetScreenToWorldRayEx(vec2(400, 225), cam3d, 800, 450)
check(approx(ray.direction.z, -1, 0.01) and approx(ray.direction.x, 0,
      0.01), "GetScreenToWorldRayEx centro aponta -Z")

check(ColorToInt(RED) == 0xE62937FF, "ColorToInt(RED)")
check(GetColor(0xE62937FF'u32) == RED, "GetColor")
check(Fade(RED, 0.5).a == 127, "Fade")

echo "== GPU =="
SetConfigFlags(FLAG_MSAA_4X_HINT)
InitWindow(800, 450, "rayndl test")
if not IsWindowReady():
  echo "  SKIP: sem GPU/driver Vulkan nesta maquina; ",
       "verificacao visual nao executada."
  echo fmt"resultado: {checks - failures}/{checks} checks (so matematica)"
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

# Frame 2D: circulo vermelho, retangulo azul, textura, texto, scissor.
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
        "centro do circulo e vermelho")
  check(nearColor(pixelAt(img, 450, 140), BLUE, 12),
        "retangulo azul")
  check(nearColor(pixelAt(img, 20, 20), RAYWHITE, 12),
        "fundo RAYWHITE")
  check(nearColor(pixelAt(img, 50, 400), MAROON, 12),
        "scissor desenha dentro")
  check(nearColor(pixelAt(img, 300, 400), RAYWHITE, 12),
        "scissor nao desenha fora")
  check(nearColor(pixelAt(img, 650, 95), DARKBLUE, 16),
        "render texture com circulo")
TakeScreenshot("build/test_screenshot.png")
check(fileExists("build/test_screenshot.png"), "TakeScreenshot arquivo")

# Frame 3D: cubo vermelho no centro, grid; depth buffer separa faces.
var camera = Camera3D(position: vec3(0, 2, 8), target: vec3(0, 0, 0),
                      up: vec3(0, 1, 0), fovy: 45,
                      projection: CAMERA_PERSPECTIVE.ord)
for frame in 0 ..< 3:
  BeginDrawing()
  ClearBackground(RAYWHITE)
  BeginMode3D(camera)
  DrawCube(vec3(0, 0, 0), 2, 2, 2, RED)
  DrawCube(vec3(0, 0, -4), 4, 4, 1, BLUE) # atras do vermelho
  DrawGrid(10, 1.0)
  EndMode3D()
  EndDrawing()
img = LoadImageFromScreen()
if img.width > 0:
  let c = pixelAt(img, 400, 225)
  check(c.r.int > 120 and c.b.int < 120,
        "cubo 3D vermelho no centro (depth ok): " & $c)

UnloadRenderTexture(target)
UnloadTexture(texture)
CloseWindow()
echo fmt"resultado: {checks - failures}/{checks} checks passaram"
quit(if failures == 0: 0 else: 1)
