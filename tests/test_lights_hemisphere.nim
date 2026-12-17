## test_lights_hemisphere — hemisphere ambient via the
## SetAmbientLight(sky, ground, intensity) overload: the
## top face of a cube takes the sky color, the bottom face
## the ground color, and the flat two-argument form makes
## both faces equal again. No lights are added, so ambient
## is the only term. Run headless like the other GPU suites
## (SwiftShader/Xvfb).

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

InitWindow(800, 450, "lights hemisphere test")
if not IsWindowReady():
  echo "  SKIP: no GPU/Vulkan driver"
  quit(0)
InitLights()

proc facePixel(fromAbove: bool): Color =
  ## White cube filling the center; camera above sees the
  ## top face (normal +Y), camera below the bottom (-Y).
  let camera = Camera3D(
    position: vec3(0, if fromAbove: 10 else: -10, 0.01),
    target: vec3(0, 0, 0), up: vec3(0, 0, -1), fovy: 50,
    projection: CAMERA_PERSPECTIVE.ord)
  for warm in 0 ..< 3:
    BeginDrawing()
    ClearBackground(BLACK)
    DrawWithLights(camera):
      DrawCube(vec3(0, 0, 0), 6, 6, 6, WHITE)
    EndDrawing()
  BeginDrawing()
  ClearBackground(BLACK)
  DrawWithLights(camera):
    DrawCube(vec3(0, 0, 0), 6, 6, 6, WHITE)
  discard LoadImageFromScreen() # captured at EndDrawing
  EndDrawing()
  var img = GetScreenshotImage()
  result = GetImageColor(img, 400, 225)
  UnloadImage(img)

SetAmbientLight(BLUE, RED, 1.0) # sky blue, ground red
let top = facePixel(true)
let bottom = facePixel(false)
check(top.b > 180 and top.r < 80,
      "top face takes sky color (" & $top & ")")
# (the primitive face factor dims the bottom face, so
# check hue dominance, not absolute brightness)
check(bottom.r > 60 and bottom.r > bottom.b * 3,
      "bottom face takes ground color (" & $bottom & ")")

SetAmbientLight(WHITE, 0.5) # flat form: both faces equal
let flatTop = facePixel(true)
let flatBottom = facePixel(false)
check(abs(flatTop.r.int - flatTop.b.int) < 12 and
      abs(flatBottom.r.int - flatBottom.b.int) < 12,
      "flat ambient is neutral on both faces (" & $flatTop &
      " vs " & $flatBottom & ")")

CloseLights()
CloseWindow()
echo "lights hemisphere: ", checks - failures, "/", checks,
     " checks"
if failures > 0: quit(1)
