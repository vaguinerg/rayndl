## rayndl example - lights with immediate DrawCube primitives
## Direct swapchain, one orbiting sun with shadows and one
## orbiting point light, ground and cubes all drawn with
## DrawPlane/DrawCube inside DrawWithLights (no models).

import std/math
import rayndl

proc run() =
  SetConfigFlags(FLAG_DIRECT_SWAPCHAIN_HINT)
  InitWindow(1280, 720, "rayndl [lights] DrawCube test")
  SetTargetFPS(60)

  InitLights()
  SetAmbientLight(WHITE, 0.18)
  SetShadowArea(14)
  let sun = AddLight(SunLight(vec3(-0.45, -1, -0.3),
                      Color(r: 255, g: 244, b: 214, a: 255), 1.05))
  let lamp = AddLight(PointLight(vec3(5, 2.5, 0), ORANGE, 1.2, 12))

  let camera = Camera3D(position: vec3(11, 8, 13),
                        target: vec3(0, 1, 0), up: vec3(0, 1, 0),
                        fovy: 45, projection: CAMERA_PERSPECTIVE.ord)

  while not WindowShouldClose():
    let t = GetTime().float32

    # Sun orbiting: direction it shines, orb drawn opposite.
    let sunAngle = t * 0.4'f32
    let sunDir = normalize(vec3(sin(sunAngle) * 0.85'f32, -0.8,
                                cos(sunAngle) * 0.45'f32))
    SetLight(sun, SunLight(sunDir,
             Color(r: 255, g: 244, b: 214, a: 255), 1.05))

    # One point light orbiting low over the ground.
    let lampPos = vec3(cos(t * 0.9'f32) * 5, 2.5, sin(t * 0.9'f32) * 5)
    SetLight(lamp, PointLight(lampPos, ORANGE, 1.2, 12))

    BeginDrawing()
    ClearBackground(Color(r: 96, g: 140, b: 190, a: 255))

    DrawWithLights(camera):
      DrawPlane(vec3(0, 0, 0), vec2(28, 28), LIGHTGRAY)
      DrawCube(vec3(-2.5, 1, 1.5), 2, 2, 2, RED)
      DrawCube(vec3(2.8, 2.25, -1.2), 1.6, 4.5, 1.6, GOLD)
      DrawCube(vec3(0.6, 1, 3.4), 2, 2, 2, GREEN)
      DrawCube(vec3(-4.2, 2.1, -3.2), 1.1, 4.2, 1.1, VIOLET)
      DrawCube(vec3(4.6, 1, 3.8), 2, 2, 2, BLUE)

    # Unlit orbs showing where the sun and the light are,
    # plus a line from the sun to where it shines on the ground.
    BeginMode3D(camera)
    let sunPos = sunDir * -23
    let sunGround = sunPos + sunDir * (sunPos.y / -sunDir.y)
    DrawLine3D(sunPos, sunGround, YELLOW)
    DrawSphere(sunPos, 1.1, YELLOW)
    DrawSphere(lampPos, 0.3, ORANGE)
    EndMode3D()

    DrawText("rayndl lights: DrawCube + orbiting sun and point light",
             16, 14, 24, WHITE)
    DrawFPS(16, 46)
    EndDrawing()

  CloseLights()
  CloseWindow()

rayndlMain: run()
