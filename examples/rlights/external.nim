## *******************************************************************************************
## *
## *   rlights example - external shader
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

proc LoadShaderCode(lightCount: int): tuple[lightVS, lightFS: string] =
  # NOTE (rayndl adaptation): the C original loads
  # "../shaders/glsl330/model.vs" / ".fs" relative to the rlights
  # examples/ directory. Here examples/shaders/ is already the raylib
  # shaders category, so the rlights shader files are fetched into
  # examples/rlights/shaders/ instead and the path is adjusted to
  # "shaders/glsl330/..." (run this example from examples/rlights/).
  let tempVS = LoadFileText("shaders/glsl330/model.vs")
  let tempFS = LoadFileText("shaders/glsl330/model.fs")

  # The shader sources contain a single "%i" placeholder: the light count
  # (the C original does this with sprintf into malloc'd buffers; Nim
  # strings need no manual allocation/free).
  result.lightVS = TextFormat(tempVS, lightCount)
  result.lightFS = TextFormat(tempFS, lightCount)

# ------------------------------------------------------------------------------------
# Program main entry point
# ------------------------------------------------------------------------------------
proc run() =
  InitWindow(800, 600, "external shader")

  var camera = Camera3D(
    position: vec3(2.0, 2.0, 2.0),
    target: vec3(0.0, 0.0, 0.0),
    up: vec3(0.0, 1.0, 0.0),
    fovy: 45.0,
    projection: CAMERA_PERSPECTIVE.ord)

  const lightCount = 1

  let (lightVS, lightFS) = LoadShaderCode(lightCount)
  RLG_SetCustomShaderCode(RLG_SHADER_MODEL, lightVS, lightFS)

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
