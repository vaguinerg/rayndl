## Exemplo Android do rayndl: cena 3D (cubo/esfera/cilindro/grid) com
## camera orbital automatica; arrastar o dedo orbita manualmente.
## Log de erro em tela/arquivo vem do backend (nunca fecha silencioso).
import std/math
import rayndl

proc run() =
  SetConfigFlags(FLAG_FULLSCREEN_MODE.ord.uint32 or
                 FLAG_MSAA_4X_HINT.ord.uint32)
  InitWindow(1280, 720, "rayndl example")
  var camera = Camera3D(position: vec3(0, 10, 10), target: vec3(0, 0, 0),
                        up: vec3(0, 1, 0), fovy: 45,
                        projection: CAMERA_PERSPECTIVE.ord)
  var angle = 0.0'f32
  var lastTouch = vec2(0, 0)
  var touching = false
  SetTargetFPS(60)
  while not WindowShouldClose():
    if GetTouchPointCount() > 0:
      let pos = GetTouchPosition(0)
      if touching:
        angle += (pos.x - lastTouch.x) * 0.005'f32
      lastTouch = pos
      touching = true
    else:
      touching = false
      angle += GetFrameTime() * 0.3'f32
    camera.position = vec3(sin(angle) * 14, 10, cos(angle) * 14)
    BeginDrawing()
    ClearBackground(RAYWHITE)
    BeginMode3D(camera)
    DrawCube(vec3(-4, 0, 2), 2, 5, 2, RED)
    DrawCubeWires(vec3(-4, 0, 2), 2, 5, 2, GOLD)
    DrawCube(vec3(-4, 0, -4), 3, 6, 2, BLUE)
    DrawCubeWires(vec3(-4, 0, -4), 3, 6, 2, DARKBLUE)
    DrawSphere(vec3(1, 0, -2), 1, YELLOW)
    DrawSphereWires(vec3(1, 0, -2), 1, 16, 16, GOLD)
    DrawCylinder(vec3(4, 0, -2), 1, 2, 3, 4, SKYBLUE)
    DrawCylinderWires(vec3(4, 0, -2), 1, 2, 3, 4, DARKBLUE)
    DrawGrid(10, 1.0)
    EndMode3D()
    DrawText("rayndl - SDL_GPU: " & GetGPUDriverName(), 24, 24, 36,
             DARKGRAY)
    DrawText("Arraste para orbitar", 24, 72, 28, GRAY)
    DrawFPS(24, GetScreenHeight() - 48)
    EndDrawing()
  CloseWindow()

rayndlMain: run()
