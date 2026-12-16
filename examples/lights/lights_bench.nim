## rayndl lights benchmark - deterministic heavy lit scene.
## No FPS cap, orbiting sun with shadows, 32 orbiting point
## lights plus 64 far point lights outside the frustum
## (CPU light culling must keep them out of the SSBO: watch
## active vs culled in the HUD), 144 cubes + 36 spheres +
## ground, all inside DrawWithLights. FPS and frame ms on
## screen.

import std/math
import rayndl

proc run() =
  InitWindow(1280, 720, "rayndl lights bench")
  SetTargetFPS(0)

  InitLights()
  SetAmbientLight(WHITE, 0.15)
  SetShadowArea(22)

  let sun = AddLight(SunLight(vec3(-0.45, -1, -0.3),
                      Color(r: 255, g: 244, b: 214, a: 255), 1.1))
  var lamps: array[32, int]
  for i in 0 ..< 32:
    lamps[i] = AddLight(PointLight(vec3(0, 3, 0), WHITE, 1.0, 14))
  # 64 far lights the camera never sees: with Tier-1 CPU
  # culling they never reach the SSBO (culled count in HUD).
  for i in 0 ..< 64:
    discard AddLight(PointLight(
      vec3(200.0'f32 + (i mod 8).float32 * 10, 3,
           200.0'f32 + (i div 8).float32 * 10),
      ORANGE, 1.0, 12))

  let camera = Camera3D(position: vec3(0, 17, 27),
                        target: vec3(0, 1, 0), up: vec3(0, 1, 0),
                        fovy: 50, projection: CAMERA_PERSPECTIVE.ord)

  var frameCount = 0
  var timeAccum = 0.0'f32
  var avgMs = 0.0'f32
  var avgFps = 0.0'f32

  while not WindowShouldClose():
    let t = GetTime().float32

    let sunAngle = t * 0.25'f32
    let sunDir = normalize(vec3(sin(sunAngle) * 0.8'f32, -0.85,
                                cos(sunAngle) * 0.5'f32))
    SetLight(sun, SunLight(sunDir,
             Color(r: 255, g: 244, b: 214, a: 255), 1.1))

    for i in 0 ..< 32:
      let a = t * 0.7'f32 + i.float32 * (TAU.float32 / 32.0'f32)
      let r = 6.0'f32 + (i mod 4).float32 * 4.0'f32
      let pos = vec3(cos(a) * r, 2.5'f32 + (i mod 3).float32 * 1.5'f32,
                     sin(a) * r)
      let col = Color(r: uint8(128 + (i * 37) mod 128),
                      g: uint8(128 + (i * 91) mod 128),
                      b: uint8(128 + (i * 53) mod 128), a: 255)
      SetLight(lamps[i], PointLight(pos, col, 0.9, 14))

    BeginDrawing()
    ClearBackground(Color(r: 80, g: 120, b: 175, a: 255))

    DrawWithLights(camera):
      DrawPlane(vec3(0, 0, 0), vec2(48, 48), LIGHTGRAY)
      for gx in -5 .. 6:
        for gz in -5 .. 6:
          let h = 1.0'f32 + ((gx * 7 + gz * 13) mod 5).float32 * 0.8'f32
          let col = Color(r: uint8(90 + ((gx + 5) * 13) mod 150),
                          g: uint8(90 + ((gz + 5) * 17) mod 150),
                          b: 200, a: 255)
          DrawCube(vec3(gx.float32 * 3.4'f32, h * 0.5'f32,
                        gz.float32 * 3.4'f32), 2.2, h, 2.2, col)
      for i in 0 ..< 36:
        let a = i.float32 * (TAU.float32 / 36.0'f32)
        DrawSphere(vec3(cos(a) * 19, 2.2, sin(a) * 19), 1.4, GOLD)

    inc frameCount
    timeAccum += GetFrameTime()
    if timeAccum >= 0.5'f32:
      avgMs = timeAccum * 1000.0'f32 / frameCount.float32
      avgFps = frameCount.float32 / timeAccum
      frameCount = 0
      timeAccum = 0

    DrawRectangle(10, 10, 760, 110, Color(r: 0, g: 0, b: 0, a: 170))
    DrawText(TextFormat("FPS: %i  avg: %.1f", GetFPS(), avgFps),
             24, 20, 44, WHITE)
    DrawText(TextFormat(
      "frame: %.2f ms  lights %i active / %i culled",
      avgMs, GetActiveLightCount(), GetCulledLightCount()),
      24, 72, 32, YELLOW)
    EndDrawing()

  CloseLights()
  CloseWindow()

rayndlMain: run()
