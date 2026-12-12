## *******************************************************************************************
## *
## *   rlights example - shadow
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
import std/math

# NOTE (rayndl adaptation): the C original does
# `#define RLG_MAX_LIGHTS_PER_MATERIAL 2` before including rlights.h.
# rayndl's constant is fixed at 8, so this example simply uses the
# first 2 lights, exactly as the original scene does.
const MaxLights = 2

var cube = Model()
var plane = Model()

# NOTE: named `cast` in the C original; `cast` is a Nim keyword.
proc castModels(shader: Shader) =
  for x in -1 .. 1:
    for z in -1 .. 1:
      RLG_CastModel(shader, cube,
                    vec3(x.float32 * 5, 0.0, z.float32 * 5), 1)

proc draw() =
  RLG_DrawModel(plane, vec3(0, -0.5, 0), 1, WHITE)

  for x in -1 .. 1:
    for z in -1 .. 1:
      RLG_DrawModel(cube, vec3(x.float32 * 5, 0.0, z.float32 * 5), 1, WHITE)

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

  for i in 0 ..< MaxLights:
    RLG_UseLight(i, true)
    RLG_SetLightType(i, RLG_OMNILIGHT)

    RLG_EnableShadow(i, 1024)
    RLG_SetLightXYZ(i, RLG_LIGHT_COLOR, (1 - i).float32, 0.0, i.float32)

    let s = if i == 0: 1 else: -1
    RLG_SetLightXYZ(i, RLG_LIGHT_POSITION, (s * 5).float32, 2.5, (s * 5).float32)
    RLG_SetLightTarget(i, 0, 0, 0)

    RLG_SetLightValue(i, RLG_LIGHT_INNER_CUTOFF, 17.5)
    RLG_SetLightValue(i, RLG_LIGHT_OUTER_CUTOFF, 22.5)

  cube = LoadModelFromMesh(GenMeshCube(1, 1, 1))
  cube.materials[0].maps[MATERIAL_MAP_METALNESS.ord].value = 0.9
  cube.materials[0].maps[MATERIAL_MAP_ROUGHNESS.ord].value = 0.1

  plane = LoadModelFromMesh(GenMeshPlane(1000, 1000, 1, 1))
  cube.materials[0].maps[MATERIAL_MAP_METALNESS.ord].value = 0.5
  cube.materials[0].maps[MATERIAL_MAP_ROUGHNESS.ord].value = 0.5

  SetTargetFPS(60)

  while not WindowShouldClose():
    UpdateCamera(camera, CAMERA_ORBITAL.ord)
    BeginDrawing()

    ClearBackground(BLACK)

    for i in 0 ..< MaxLights:
      let s = if i == 0: 1 else: -1
      RLG_SetLightXYZ(i, RLG_LIGHT_POSITION,
                      s.float32 * 5 * cos(GetTime().float32 *
                                          (i + 1).float32 * 0.5),
                      2.5,
                      s.float32 * 5 * sin(GetTime().float32 *
                                          (i + 1).float32 * 0.5))
      RLG_SetLightTarget(i, 0, 0, 0)

      RLG_UpdateShadowMap(i, castModels)

    BeginMode3D(camera)
    for i in 0 ..< MaxLights:
      DrawSphere(RLG_GetLightVec3(i, RLG_LIGHT_POSITION),
                 0.1, RLG_GetLightColor(i))
    draw()
    EndMode3D()

    EndDrawing()

  UnloadModel(cube)

  RLG_DestroyContext(rlgCtx)
  CloseWindow()

rayndlMain: run()
