## models_basic — 3D models from generated meshes (equivalent to
## raylib's models_loading / models_geometric_shapes examples).
## Pass a model file as argument (OBJ, glTF/GLB, IQM, VOX or M3D)
## to load it with LoadModel instead of the generated cube/sphere.
import std/os
import rayndl

proc run() =
  InitWindow(800, 450, "rayndl [models] example - basic models")
  var camera = Camera3D(position: vec3(6, 5, 8), target: vec3(0, 1, 0),
                        up: vec3(0, 1, 0), fovy: 45,
                        projection: CAMERA_PERSPECTIVE.ord)

  var cube = LoadModelFromMesh(GenMeshCube(2, 2, 2))
  var sphere = LoadModelFromMesh(GenMeshSphere(1.2, 24, 24))
  var loaded: Model
  var loadedName = ""
  if paramCount() >= 1 and FileExists(paramStr(1)):
    loaded = LoadModel(paramStr(1))
    if IsModelValid(loaded):
      loadedName = paramStr(1)

  SetTargetFPS(60)
  while not WindowShouldClose():
    UpdateCamera(camera, CAMERA_ORBITAL.ord)
    BeginDrawing()
    ClearBackground(RAYWHITE)
    BeginMode3D(camera)
    if loadedName.len > 0:
      DrawModel(loaded, vec3(0, 0, 0), 1.0, WHITE)
    else:
      DrawModel(cube, vec3(-2.2, 1, 0), 1.0, RED)
      DrawModelWires(cube, vec3(-2.2, 1, 0), 1.0, MAROON)
      DrawModel(sphere, vec3(2.2, 1.2, 0), 1.0, SKYBLUE)
      DrawModelWires(sphere, vec3(2.2, 1.2, 0), 1.0, DARKBLUE)
    DrawGrid(10, 1.0)
    EndMode3D()
    DrawText(if loadedName.len > 0: "LoadModel: " & loadedName
             else: "GenMeshCube + GenMeshSphere, orbital camera",
             10, 10, 20, DARKGRAY)
    DrawFPS(10, 420)
    EndDrawing()

  if loadedName.len > 0: UnloadModel(loaded)
  UnloadModel(sphere)
  UnloadModel(cube)
  CloseWindow()

rayndlMain: run()
