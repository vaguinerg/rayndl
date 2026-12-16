## test_lights_tier1 — Tier-1 lights optimization checks:
## CPU light culling with a compacted SSBO (culled lights are
## not uploaded), caster frustum culling in shadow passes,
## adaptive shadow atlas and the opt-in shadow cache.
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

InitWindow(800, 450, "lights tier1 test")
if not IsWindowReady():
  echo "  SKIP: no GPU/Vulkan driver"
  quit(0)
InitLights()
SetAmbientLight(WHITE, 0.2)
SetShadowArea(16)

let camera = Camera3D(position: vec3(0, 4, 12),
                      target: vec3(0, 1, 0), up: vec3(0, 1, 0),
                      fovy: 50,
                      projection: CAMERA_PERSPECTIVE.ord)

# 1 shadow sun + 1 near point + 20 far points + 1 spot
# behind the camera pointing away + 1 off light.
discard AddLight(SunLight(vec3(-0.4, -1, -0.3), WHITE, 1.0))
discard AddLight(PointLight(vec3(0, 3, 0), ORANGE, 1.5, 12))
for i in 0 ..< 20:
  discard AddLight(PointLight(
    vec3(300.0'f32 + i.float32 * 10, 3, 300), ORANGE, 1.0, 12))
discard AddLight(SpotLight(vec3(0, 3, 40), vec3(0, 0, 1),
                           WHITE, 2.0, 20, 15, 25))
discard AddLight(PointLight(vec3(0, 3, 0), RED, 1.0, 0))
check(GetLightCount() == 24, "24 lights registered")

proc drawScene() =
  BeginDrawing()
  ClearBackground(Color(r: 20, g: 24, b: 40, a: 255))
  DrawWithLights(camera):
    DrawPlane(vec3(0, 0, 0), vec2(40, 40), LIGHTGRAY)
    DrawCube(vec3(0, 1, 0), 2, 2, 2, RED)
    DrawCube(vec3(200, 1, 200), 2, 2, 2, BLUE) # far caster
  discard LoadImageFromScreen()
  EndDrawing()

for frame in 0 ..< 3:
  drawScene()

check(GetActiveLightCount() == 2,
      "only sun + near point uploaded (active=" &
      $GetActiveLightCount() & ")")
check(GetCulledLightCount() == 21,
      "20 far points + away spot culled (culled=" &
      $GetCulledLightCount() & ")")

var img = GetScreenshotImage()
check(img.width > 0, "screenshot captured")
if img.width > 0:
  let i = ((img.height div 2) * img.width +
           img.width div 2) * 4
  let lit = img.data[i].int + img.data[i + 1].int +
            img.data[i + 2].int
  check(lit > 60, "scene center is lit, not black (" &
        $lit & ")")

# Shadow cache: static sun, cache on -> second frame reuses
# the atlas; the image must stay lit and counts stable.
SetShadowCacheEnabled(true)
InvalidateShadowCache()
drawScene()
drawScene()
check(GetActiveLightCount() == 2,
      "shadow cache keeps active count stable")
SetShadowCacheEnabled(false)

# Flashlight-style single short spot shadow: adaptive atlas
# path (single cell, 512) must still render lit.
ClearLights()
discard AddLight(SpotLight(vec3(0, 4, 10), vec3(0, -0.3, -1),
                           WHITE, 2.5, 30, 18, 28,
                           shadows = true))
for i in 0 ..< 10:
  discard AddLight(PointLight(
    vec3(-300.0'f32 - i.float32 * 10, 3, -300),
    ORANGE, 1.0, 10))
for frame in 0 ..< 3:
  drawScene()
check(GetActiveLightCount() == 1,
      "flashlight only active (active=" &
      $GetActiveLightCount() & ")")
check(GetCulledLightCount() == 10, "10 far torches culled")
img = GetScreenshotImage()
if img.width > 0:
  let i = ((img.height div 2) * img.width +
           img.width div 2) * 4
  let lit = img.data[i].int + img.data[i + 1].int +
            img.data[i + 2].int
  check(lit > 60, "flashlight scene lit (" & $lit & ")")

CloseLights()
CloseWindow()
echo "result: ", checks - failures, "/", checks, " checks"
quit(if failures == 0: 0 else: 1)
