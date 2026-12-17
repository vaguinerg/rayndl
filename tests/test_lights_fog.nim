## test_lights_fog — fog in the lit pass: exponential and
## linear modes mix distant pixels toward the fog color,
## ClearFog restores the unfogged pixel, and fog culling
## (automatic, opt-out) skips fully fogged draws in the lit
## pass only.
## Run headless like the other GPU suites (SwiftShader/Xvfb).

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

InitWindow(800, 450, "lights fog test")
if not IsWindowReady():
  echo "  SKIP: no GPU/Vulkan driver"
  quit(0)
InitLights()
SetAmbientLight(WHITE, 0.3)
discard AddLight(SunLight(vec3(-0.4, -1, -0.3), WHITE, 1.0,
                          shadows = false))

let camera = Camera3D(position: vec3(0, 2, 8),
                      target: vec3(0, 2, -40), up: vec3(0, 1, 0),
                      fovy: 50,
                      projection: CAMERA_PERSPECTIVE.ord)
let fogColor = Color(r: 150, g: 180, b: 210, a: 255)

proc centerPixel(): Color =
  ## Big red wall 40 m away fills the screen center.
  ## Draw a few frames: the first capture can be blank
  ## while the swapchain warms up.
  for warm in 0 ..< 3:
    BeginDrawing()
    ClearBackground(fogColor)
    DrawWithLights(camera):
      DrawCube(vec3(0, 2, -40), 30, 20, 2, RED)
    EndDrawing()
  BeginDrawing()
  ClearBackground(fogColor)
  DrawWithLights(camera):
    DrawCube(vec3(0, 2, -40), 30, 20, 2, RED)
  discard LoadImageFromScreen() # captured at EndDrawing
  EndDrawing()
  var img = GetScreenshotImage()
  result = GetImageColor(img, 400, 225)
  UnloadImage(img)

proc distToFog(c: Color): int =
  abs(c.r.int - fogColor.r.int) + abs(c.g.int - fogColor.g.int) +
    abs(c.b.int - fogColor.b.int)

check(not IsFogEnabled(), "fog off by default")
let plain = centerPixel()
let plainDist = distToFog(plain)
check(plain.r > 90 and plain.b < 60,
      "unfogged wall is red (" & $plain & ")")

SetFog(fogColor, 0.05)
check(IsFogEnabled(), "exponential fog enabled")
let expFog = centerPixel()
check(distToFog(expFog) < plainDist div 3,
      "exponential fog pulls pixel to fog color (" &
      $expFog & ")")

SetFog(fogColor, 10, 45)
let linFog = centerPixel()
check(distToFog(linFog) < plainDist div 2,
      "linear fog pulls pixel to fog color (" & $linFog & ")")

SetFog(fogColor, 100, 200) # wall nearer than fog start
let nearFog = centerPixel()
check(abs(nearFog.r.int - plain.r.int) < 12,
      "linear fog before start leaves pixel alone")

ClearFog()
check(not IsFogEnabled(), "ClearFog disables")
let cleared = centerPixel()
check(abs(cleared.r.int - plain.r.int) < 12,
      "cleared fog restores the red wall")

# --- fog culling: counters over one lit pass
proc cullingScene() =
  ## Near cube (drawn), far cube + far plane (past linear
  ## end 70), one mesh and two instances (one near, one far).
  let mesh = GenMeshCube(2, 2, 2)
  let mat = LoadMaterialDefault()
  BeginDrawing()
  ClearBackground(fogColor)
  DrawWithLights(camera):
    DrawCube(vec3(0, 2, -10), 2, 2, 2, RED)
    DrawCube(vec3(0, 2, -120), 2, 2, 2, RED)
    DrawMesh(mesh, mat, Matrix(m0: 1, m5: 1, m10: 1, m15: 1,
                               m12: 4, m13: 2, m14: -120))
    DrawMeshInstanced(mesh, mat, [
      Matrix(m0: 1, m5: 1, m10: 1, m15: 1,
             m12: -4, m13: 2, m14: -10),
      Matrix(m0: 1, m5: 1, m10: 1, m15: 1,
             m12: -4, m13: 2, m14: -120)])
  EndDrawing()

check(IsFogCullingEnabled(), "fog culling on by default")
SetFog(fogColor, 15, 70)
cullingScene()
check(GetFogCulledCount() == 3 and GetFogDrawnCount() == 2,
      "linear fog culls far cube/mesh/instance (" &
      $GetFogDrawnCount() & " drawn, " &
      $GetFogCulledCount() & " culled)")
SetFogCullingEnabled(false)
cullingScene()
check(GetFogCulledCount() == 0 and GetFogDrawnCount() == 5,
      "opt-out draws everything")
SetFogCullingEnabled(true)
SetFog(fogColor, 0.05) # 99.5% cutoff ~106 m
cullingScene()
check(GetFogCulledCount() == 3,
      "exponential fog culls past 99.5% distance")
ClearFog()
cullingScene()
check(GetFogCulledCount() == 0 and GetFogDrawnCount() == 5,
      "fog off culls nothing")

CloseLights()
CloseWindow()
echo "lights fog: ", checks - failures, "/", checks, " checks"
if failures > 0: quit(1)
