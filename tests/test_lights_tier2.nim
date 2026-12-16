## test_lights_tier2 — Tier-2 lights optimization checks:
## split directional/local loops, 4-tap PCF, IGN dither,
## specular/shadow gates and light LOD fade
## (SetLightFadeDistance). Run headless like the other GPU
## suites (SwiftShader/Xvfb).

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

InitWindow(800, 450, "lights tier2 test")
if not IsWindowReady():
  echo "  SKIP: no GPU/Vulkan driver"
  quit(0)
InitLights()
SetAmbientLight(WHITE, 0.15)
SetShadowArea(16)

let camera = Camera3D(position: vec3(0, 4, 12),
                      target: vec3(0, 1, 0), up: vec3(0, 1, 0),
                      fovy: 50,
                      projection: CAMERA_PERSPECTIVE.ord)

proc drawScene() =
  BeginDrawing()
  ClearBackground(Color(r: 20, g: 24, b: 40, a: 255))
  DrawWithLights(camera):
    DrawPlane(vec3(0, 0, 0), vec2(40, 40), LIGHTGRAY)
    DrawCube(vec3(0, 1, 0), 2, 2, 2, RED)
  discard LoadImageFromScreen()
  EndDrawing()

proc centerBrightness(): int =
  let img = GetScreenshotImage()
  if img.width == 0: return -1
  let i = ((img.height div 2) * img.width +
           img.width div 2) * 4
  img.data[i].int + img.data[i + 1].int + img.data[i + 2].int

# Directional (shadow) + plain directional + near point +
# shadow spot: split loops must all contribute.
discard AddLight(SunLight(vec3(-0.4, -1, -0.3), WHITE, 1.0))
discard AddLight(SunLight(vec3(0.5, -1, 0.2), WHITE, 0.4,
                          shadows = false))
discard AddLight(PointLight(vec3(0, 3, 2), ORANGE, 1.5, 12))
discard AddLight(SpotLight(vec3(0, 4, 10), vec3(0, -0.3, -1),
                           WHITE, 2.0, 30, 18, 28,
                           shadows = true))
for frame in 0 ..< 3: drawScene()
check(GetActiveLightCount() == 4,
      "2 directional + point + spot active (active=" &
      $GetActiveLightCount() & ")")
check(centerBrightness() > 60,
      "split-loop scene lit (brightness=" &
      $centerBrightness() & ")")

# LOD fade: torches inside the frustum but beyond the fade
# distance are culled; a near one stays.
ClearLights()
discard AddLight(SunLight(vec3(-0.4, -1, -0.3), WHITE, 1.0))
discard AddLight(PointLight(vec3(0, 3, 0), ORANGE, 1.5, 8))
for i in 0 ..< 10:
  # In front of the camera, 60+ m away: frustum keeps them,
  # the fade distance must not.
  discard AddLight(PointLight(
    vec3(-20.0'f32 + i.float32 * 4, 3, -60), ORANGE, 1.0, 8))
SetLightFadeDistance(25)
for frame in 0 ..< 3: drawScene()
check(GetActiveLightCount() == 2,
      "fade culls far torches (active=" &
      $GetActiveLightCount() & ")")
check(GetCulledLightCount() == 10,
      "10 faded torches culled (culled=" &
      $GetCulledLightCount() & ")")
check(centerBrightness() > 60, "fade scene still lit")

# Fade off again: far torches return (frustum permitting).
SetLightFadeDistance(0)
for frame in 0 ..< 3: drawScene()
check(GetActiveLightCount() > 2,
      "fade off restores far torches (active=" &
      $GetActiveLightCount() & ")")

CloseLights()
CloseWindow()
echo "result: ", checks - failures, "/", checks, " checks"
quit(if failures == 0: 0 else: 1)
