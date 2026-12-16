## rayndl example - unified lights: two suns with shadows
## Direct swapchain, two directional lights orbiting a block
## yard in opposite phases (warm and cool), each casting its
## own shadow, plus one point light. Shows the unified Light
## API: AddLight(SunLight(...)) twice, shadows = true on both.

import std/math
import rayndl

proc run() =
  SetConfigFlags(FLAG_DIRECT_SWAPCHAIN_HINT)
  InitWindow(1280, 720, "rayndl [lights] two suns")
  # No FPS cap: the HUD shows what the device can do.

  InitLights()
  SetAmbientLight(WHITE, 0.12)
  SetShadowArea(16)
  let sunA = AddLight(SunLight(vec3(-0.5, -1, -0.3),
                      Color(r: 255, g: 214, b: 160, a: 255), 1.05))
  let sunB = AddLight(SunLight(vec3(0.5, -1, 0.3),
                      Color(r: 150, g: 190, b: 255, a: 255), 0.85))
  discard AddLight(PointLight(vec3(0, 3, 0), ORANGE, 1.0, 14))

  let camera = Camera3D(position: vec3(15, 11, 17),
                        target: vec3(0, 1, 0), up: vec3(0, 1, 0),
                        fovy: 45, projection: CAMERA_PERSPECTIVE.ord)

  while not WindowShouldClose():
    let t = GetTime().float32

    # Two suns orbiting in opposite phases.
    let aA = t * 0.35'f32
    let dirA = normalize(vec3(sin(aA) * 0.85'f32, -0.85,
                              cos(aA) * 0.5'f32))
    SetLight(sunA, SunLight(dirA,
             Color(r: 255, g: 214, b: 160, a: 255), 1.05))
    let aB = aA + PI.float32
    let dirB = normalize(vec3(sin(aB) * 0.85'f32, -0.85,
                              cos(aB) * 0.5'f32))
    SetLight(sunB, SunLight(dirB,
             Color(r: 150, g: 190, b: 255, a: 255), 0.85))

    BeginDrawing()
    ClearBackground(Color(r: 70, g: 95, b: 140, a: 255))

    DrawWithLights(camera):
      DrawPlane(vec3(0, 0, 0), vec2(34, 34), LIGHTGRAY)
      DrawCube(vec3(-3.5, 1.5, 2), 3, 3, 3, RED)
      DrawCube(vec3(3.8, 3, -1.5), 2.2, 6, 2.2, GOLD)
      DrawCube(vec3(0.8, 1.25, 4.6), 2.5, 2.5, 2.5, GREEN)
      DrawCube(vec3(-5.6, 2.6, -4.2), 1.6, 5.2, 1.6, VIOLET)
      DrawCube(vec3(6.2, 1.5, 5), 3, 3, 3, BLUE)
      DrawCube(vec3(-1.5, 4.5, -5.5), 2, 9, 2, ORANGE)
      DrawSphere(vec3(5.5, 1.6, -5.8), 1.6, PINK)
      DrawCylinder(vec3(-7, 0, 5.5), 1.2, 1.2, 4.5, 16, SKYBLUE)

    # Unlit orbs + direction lines for both suns.
    BeginMode3D(camera)
    let posA = dirA * -26
    let posB = dirB * -26
    DrawLine3D(posA, posA + dirA * (posA.y / -dirA.y),
               Color(r: 255, g: 214, b: 160, a: 255))
    DrawLine3D(posB, posB + dirB * (posB.y / -dirB.y),
               Color(r: 150, g: 190, b: 255, a: 255))
    DrawSphere(posA, 1.3, Color(r: 255, g: 214, b: 160, a: 255))
    DrawSphere(posB, 1.3, Color(r: 150, g: 190, b: 255, a: 255))
    DrawSphere(vec3(0, 3, 0), 0.3, ORANGE)
    EndMode3D()

    DrawText("rayndl unified lights: two suns, two shadows",
             16, 14, 28, WHITE)
    DrawFPS(16, 52)
    EndDrawing()

  CloseLights()
  CloseWindow()

rayndlMain: run()
