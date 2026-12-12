## *******************************************************************************************
## *
## *   rlights example - basic lighting
## *
## *   Translated from the C example of rlights (https://github.com/Bigfoot71/rlights)
## *   to Nim/rayndl, keeping the same logic and comments.
## *
## *   Example licensed under the MIT license (see the rlights LICENSE file)
## *
## *   Copyright (c) 2024 Le Juez Victor (Bigfoot71)
## *
## ********************************************************************************************
import rayndl

# ------------------------------------------------------------------------------------
# Program main entry point
# ------------------------------------------------------------------------------------
proc run() =
  InitWindow(800, 600, "basic lighting")

  var camera = Camera3D(
    position: vec3(2.0, 2.0, 2.0),
    target: vec3(0.0, 0.0, 0.0),
    up: vec3(0.0, 1.0, 0.0),
    fovy: 45.0,
    projection: CAMERA_PERSPECTIVE.ord)

  let rlgCtx = RLG_CreateContext()
  RLG_SetContext(rlgCtx)

  RLG_UseLight(0, true)
  RLG_SetLightType(0, RLG_OMNILIGHT)
  RLG_SetLightXYZ(0, RLG_LIGHT_POSITION, 2, 2, 2)
  RLG_SetLightXYZ(0, RLG_LIGHT_COLOR, 0.5, 0.0, 1.0)

  var cube = LoadModelFromMesh(GenMeshCube(1, 1, 1))

  SetTargetFPS(60)

  while not WindowShouldClose():
    UpdateCamera(camera, CAMERA_ORBITAL.ord)
    RLG_SetViewPositionV(camera.position)

    BeginDrawing()

    ClearBackground(BLACK)

    BeginMode3D(camera)
    RLG_DrawModel(cube, Vector3Zero(), 1, WHITE)
    EndMode3D()

    EndDrawing()

  UnloadModel(cube)

  RLG_DestroyContext(rlgCtx)
  CloseWindow()

rayndlMain: run()
