## basic_3d — cube + grid + orbital camera (equivalent to raylib's
## models_geometric_shapes / core_3d_camera examples).
## On Android: touch drags the camera (orbit) — see android/main.nim.
import rayndl

proc run() =
  InitWindow(800, 450, "rayndl [core] example - 3d camera")
  var camera = Camera3D(position: vec3(0, 10, 10), target: vec3(0, 0, 0),
                        up: vec3(0, 1, 0), fovy: 45,
                        projection: CAMERA_PERSPECTIVE.ord)
  SetTargetFPS(60)
  while not WindowShouldClose():
    UpdateCamera(camera, CAMERA_ORBITAL.ord)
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
    DrawText("Automatic orbital camera (UpdateCamera)", 10, 10, 20,
             DARKGRAY)
    DrawFPS(10, 420)
    EndDrawing()
  CloseWindow()

rayndlMain: run()
