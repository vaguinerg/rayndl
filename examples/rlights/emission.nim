## *******************************************************************************************
## *
## *   rlights example - emission (shadow + emissive material)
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

var cube = Model()
var plane = Model()

# NOTE: named `cast` in the C original; `cast` is a Nim keyword.
proc castModels(shader: Shader) =
  RLG_CastModel(shader, cube, Vector3Zero(), 1)

# ------------------------------------------------------------------------------------
# Program main entry point
# ------------------------------------------------------------------------------------
proc run() =
  InitWindow(800, 600, "shadow")

  var camera = Camera3D(
    position: vec3(8.0, 8.0, 8.0),
    target: vec3(0.0, 0.0, 0.0),
    up: vec3(0.0, 1.0, 0.0),
    fovy: 45.0,
    projection: CAMERA_PERSPECTIVE.ord)

  let rlgCtx = RLG_CreateContext()
  RLG_SetContext(rlgCtx)

  RLG_SetViewPositionV(camera.position)

  RLG_UseLight(0, true)

  RLG_SetLightType(0, RLG_SPOTLIGHT)
  RLG_EnableShadow(0, 1024)

  RLG_SetLightXYZ(0, RLG_LIGHT_POSITION, -5, 5, -5)
  RLG_SetLightTarget(0, 0, 0, 0)

  RLG_SetLightValue(0, RLG_LIGHT_INNER_CUTOFF, 17.5)
  RLG_SetLightValue(0, RLG_LIGHT_OUTER_CUTOFF, 27.5)

  cube = LoadModelFromMesh(GenMeshCube(1, 1, 1))
  plane = LoadModelFromMesh(GenMeshPlane(10, 10, 1, 1))

  var isEmissive = false

  SetTargetFPS(60)

  while not WindowShouldClose():
    if IsKeyPressed(KEY_SPACE):
      isEmissive = not isEmissive
      cube.materials[0].maps[MATERIAL_MAP_EMISSION.ord].color =
        if isEmissive: RED else: BLACK

    BeginDrawing()

    ClearBackground(BLACK)

    RLG_UpdateShadowMap(0, castModels)

    BeginMode3D(camera)
    RLG_DrawModel(plane, vec3(0, -0.5, 0), 1, WHITE)
    RLG_DrawModel(cube, Vector3Zero(), 1, RED)
    EndMode3D()

    DrawText("Press SPACE to toggle emission", 10, 10, 24, LIME)

    EndDrawing()

  UnloadModel(cube)

  RLG_DestroyContext(rlgCtx)
  CloseWindow()

rayndlMain: run()
