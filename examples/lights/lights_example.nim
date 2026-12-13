## rayndl example - lights module: simplified light and shadows
##
## The lights module is a deliberately simplified implementation:
## ambient + one shadowed directional sun + point lights,
## nothing more. The point light capacity is declared at
## compile time: InitLights(12) generates the lit shader with
## room for twelve point lights (glslc runs on the build
## machine, never on device).
## One shadowed sun slowly orbiting (watch the yellow orb and
## the shadows falling away from it), twelve colored point
## lights in a ring, a checkered ground and a few models.
## Everything procedural.
##
## Controls: SPACE / tap / click toggles shadows on/off.
##
## Test hooks (environment, desktop): RAYNDL_LIGHTS_FRAMES (exit
## after N frames), RAYNDL_LIGHTS_SCREENSHOT (PNG path, taken on
## the last frame), RAYNDL_LIGHTS_TIME (fixed scene time, seconds).

import std/[math, os, strutils]
import rayndl

proc run() =
  SetConfigFlags(FLAG_DIRECT_SWAPCHAIN_HINT)
  InitWindow(1280, 720, "rayndl [lights] example - light and shadows")
  SetTargetFPS(60)

  # Twelve point lights: the capacity is declared here, at
  # compile time, and the lit shader is generated for twelve.
  const lampColors = [RED, ORANGE, GOLD, YELLOW, GREEN, LIME,
                      SKYBLUE, BLUE, VIOLET, PURPLE, PINK, MAGENTA]
  InitLights(12)
  var lamps: array[12, int]
  lamps[0] = AddPointLight(vec3(6, 2.2, 0), lampColors[0], 0.85, 11)
  lamps[1] = AddPointLight(vec3(5.2, 2.2, 3), lampColors[1], 0.85, 11)
  lamps[2] = AddPointLight(vec3(3, 2.2, 5.2), lampColors[2], 0.85, 11)
  lamps[3] = AddPointLight(vec3(0, 2.2, 6), lampColors[3], 0.85, 11)
  lamps[4] = AddPointLight(vec3(-3, 2.2, 5.2), lampColors[4], 0.85, 11)
  lamps[5] = AddPointLight(vec3(-5.2, 2.2, 3), lampColors[5], 0.85, 11)
  lamps[6] = AddPointLight(vec3(-6, 2.2, 0), lampColors[6], 0.85, 11)
  lamps[7] = AddPointLight(vec3(-5.2, 2.2, -3), lampColors[7], 0.85, 11)
  lamps[8] = AddPointLight(vec3(-3, 2.2, -5.2), lampColors[8], 0.85, 11)
  lamps[9] = AddPointLight(vec3(0, 2.2, -6), lampColors[9], 0.85, 11)
  lamps[10] = AddPointLight(vec3(3, 2.2, -5.2), lampColors[10], 0.85, 11)
  lamps[11] = AddPointLight(vec3(5.2, 2.2, -3), lampColors[11], 0.85, 11)
  SetAmbientLight(WHITE, 0.18)
  SetShadowArea(14) # shadow box: 14 m to each side of the origin

  # Models (static GPU buffers, no external assets).
  var ground = LoadModelFromMesh(GenMeshPlane(28, 28, 1, 1))
  let checker = LoadTextureFromImage(
    GenImageChecked(256, 256, 8, 8, WHITE, LIGHTGRAY))
  SetMaterialTexture(ground.materials[0], MATERIAL_MAP_ALBEDO, checker)
  let cube = LoadModelFromMesh(GenMeshCube(2, 2, 2))
  let tallCube = LoadModelFromMesh(GenMeshCube(1.6, 4.5, 1.6))
  let sphere = LoadModelFromMesh(GenMeshSphere(1.1, 24, 32))
  let pillar = LoadModelFromMesh(GenMeshCylinder(0.55, 4.2, 20))

  var camera = Camera3D(position: vec3(11, 8, 13),
                        target: vec3(0, 1, 0), up: vec3(0, 1, 0),
                        fovy: 45, projection: CAMERA_PERSPECTIVE.ord)
  var shadows = true
  let framesLimit = parseInt(getEnv("RAYNDL_LIGHTS_FRAMES", "0"))
  let shotPath = getEnv("RAYNDL_LIGHTS_SCREENSHOT", "")
  let fixedTime = parseFloat(getEnv("RAYNDL_LIGHTS_TIME", "-1"))
  var frame = 0

  while not WindowShouldClose():
    inc frame
    let t = if fixedTime >= 0: fixedTime.float32
            else: GetTime().float32

    # Sun slowly orbiting: direction it shines, orb drawn opposite.
    let sunAngle = t * 0.25'f32
    let sunDir = normalize(vec3(sin(sunAngle) * 0.85'f32, -0.8,
                                cos(sunAngle) * 0.45'f32))
    SetSunLight(sunDir, Color(r: 255, g: 244, b: 214, a: 255), 1.05)

    # Twelve point lights orbiting in a ring, low over the ground.
    var lampPos: array[12, Vector3]
    for i in 0 ..< 12:
      let pa = t * 0.7'f32 + i.float32 * PI / 6
      lampPos[i] = vec3(cos(pa) * 6, 2.2, sin(pa) * 6)
      SetPointLight(lamps[i], lampPos[i], lampColors[i], 0.85, 11)

    if IsKeyPressed(KEY_SPACE) or
       IsMouseButtonPressed(MOUSE_BUTTON_LEFT):
      shadows = not shadows
      SetShadowsEnabled(shadows)

    # Slow camera orbit so the scene reads in 3D on its own.
    let ca = 0.65'f32 + t * 0.05'f32
    camera.position = vec3(sin(ca) * 17, 9.5, cos(ca) * 17)

    BeginDrawing()
    ClearBackground(Color(r: 96, g: 140, b: 190, a: 255))

    DrawWithLights(camera):
      DrawModel(ground, vec3(0, 0, 0), 1, WHITE)
      DrawModel(cube, vec3(-2.5, 1, 1.5), 1, RED)
      DrawModel(tallCube, vec3(2.8, 2.25, -1.2), 1, GOLD)
      DrawModel(sphere, vec3(0.6, 1.1, 3.4), 1, GREEN)
      DrawModel(pillar, vec3(-4.2, 0, -3.2), 1, VIOLET)
      DrawModel(cube, vec3(4.6, 1, 3.8), 1, BLUE)

    # Unlit orbs showing where the lights are.
    BeginMode3D(camera)
    DrawSphere(GetSunPosition(23), 1.1, YELLOW)
    DrawLine3D(GetSunPosition(20), vec3(0, 0, 0), YELLOW)
    for i in 0 ..< 12:
      DrawSphere(lampPos[i], 0.28, lampColors[i])
    EndMode3D()

    DrawText("rayndl lights: sun + shadows, 12 point lights (macro)",
             16, 14, 24, WHITE)
    DrawText(if shadows: "shadows ON (SPACE/tap to toggle)"
             else: "shadows OFF (SPACE/tap to toggle)",
             16, 46, 20, WHITE)
    DrawFPS(16, 76)
    if shotPath.len > 0 and framesLimit > 0 and frame >= framesLimit:
      TakeScreenshot(shotPath)
    EndDrawing()
    if framesLimit > 0 and frame >= framesLimit: break

  CloseLights()
  CloseWindow()

rayndlMain: run()
