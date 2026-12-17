## test_lights_wind — vertex wind sway (SetWind): a tall
## white pillar's top must move sideways under strong wind
## while its base (world y = 0, weight pinned) stays put,
## and ClearWind restores the still image. Captures sample
## several phases (real time between frames) because the
## sway is a sine: at least one phase must show a clear top
## shift, and no phase may move the base. Run headless like
## the other GPU suites (SwiftShader/Xvfb).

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

InitWindow(800, 450, "lights wind test")
if not IsWindowReady():
  echo "  SKIP: no GPU/Vulkan driver"
  quit(0)
InitLights()
SetAmbientLight(WHITE, 1.0) # ambient only: pure white pillar
discard AddLight(SunLight(vec3(-0.45, -1, -0.3), WHITE, 0.0,
                          shadows = false))

let camera = Camera3D(position: vec3(0, 5, 20),
                      target: vec3(0, 5, 0), up: vec3(0, 1, 0),
                      fovy: 50,
                      projection: CAMERA_PERSPECTIVE.ord)

proc capture(): Image =
  for warm in 0 ..< 2:
    BeginDrawing()
    ClearBackground(BLACK)
    DrawWithLights(camera):
      DrawCube(vec3(0, 5, 0), 1, 10, 1, WHITE)
    EndDrawing()
  BeginDrawing()
  ClearBackground(BLACK)
  DrawWithLights(camera):
    DrawCube(vec3(0, 5, 0), 1, 10, 1, WHITE)
  discard LoadImageFromScreen() # captured at EndDrawing
  EndDrawing()
  result = GetScreenshotImage()

proc centroidX(img: Image, y0, y1: int): float32 =
  ## Mean x of bright pixels in rows y0..y1; -1 when none.
  var sum, count = 0
  for y in y0 .. y1:
    for x in 0 ..< img.width:
      let c = GetImageColor(img, x, y)
      if c.r.int + c.g.int + c.b.int > 300:
        sum += x
        inc count
  if count == 0: -1.0'f32 else: sum.float32 / count.float32

check(not IsWindEnabled(), "wind off by default")

var still = capture()
let stillTop = centroidX(still, 110, 160)
let stillBase = centroidX(still, 325, 345)
UnloadImage(still)
check(stillTop > 0 and stillBase > 0,
      "pillar visible top and base (" & $stillTop & ", " &
      $stillBase & ")")

SetWind(2.5, 3.0, vec2(1, 0), height = 10)
check(IsWindEnabled(), "IsWindEnabled after SetWind")
var maxTopShift = 0.0'f32
var maxBaseShift = 0.0'f32
for i in 0 ..< 14:
  WaitTime(0.07) # advance the sway phase between captures
  var img = capture()
  let top = centroidX(img, 110, 160)
  let base = centroidX(img, 325, 345)
  UnloadImage(img)
  if top > 0:
    maxTopShift = max(maxTopShift, abs(top - stillTop))
  if base > 0:
    maxBaseShift = max(maxBaseShift, abs(base - stillBase))
check(maxTopShift > 10,
      "pillar top sways under wind (max shift " &
      $maxTopShift & " px)")
check(maxBaseShift < 4,
      "pillar base stays pinned (max shift " &
      $maxBaseShift & " px)")

ClearWind()
check(not IsWindEnabled(), "IsWindEnabled false after ClearWind")
var calm = capture()
let calmTop = centroidX(calm, 110, 160)
UnloadImage(calm)
check(calmTop > 0 and abs(calmTop - stillTop) < 3,
      "ClearWind restores the still pillar (" & $calmTop &
      " vs " & $stillTop & ")")

CloseLights()
CloseWindow()
echo "lights wind: ", checks - failures, "/", checks, " checks"
if failures > 0: quit(1)
