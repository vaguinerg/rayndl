## *******************************************************************************************
## *
## *   rlights example - skybox example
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
  InitWindow(800, 600, "skybox example")

  var camera = Camera3D(
    position: vec3(0.0, 0.0, 8.0),
    target: vec3(0.0, 0.0, 0.0),
    up: vec3(0.0, 1.0, 0.0),
    fovy: 60.0,
    projection: CAMERA_PERSPECTIVE.ord)

  let rlgCtx = RLG_CreateContext()
  RLG_SetContext(rlgCtx)

  RLG_UseMap(MATERIAL_MAP_METALNESS, true)
  RLG_UseMap(MATERIAL_MAP_ROUGHNESS, true)

  RLG_UseMap(MATERIAL_MAP_CUBEMAP, true)
  RLG_UseMap(MATERIAL_MAP_IRRADIANCE, true)

  RLG_UseLight(0, true)
  RLG_SetLightType(0, RLG_OMNILIGHT)
  RLG_SetLightXYZ(0, RLG_LIGHT_POSITION, 0, 0, 4)

  # NOTE: HDR support only if you compiled raylib with `SUPPORT_FILEFORMAT_HDR`
  #var skybox = RLG_LoadSkyboxHDR("resources/skybox.hdr", 1024,
  #                              PIXELFORMAT_UNCOMPRESSED_R8G8B8A8)
  var skybox = RLG_LoadSkybox("resources/skybox.png")

  var sphere = LoadModelFromMesh(GenMeshSphere(1.0, 32, 64))
  sphere.materials[0].maps[MATERIAL_MAP_CUBEMAP.ord].texture = skybox.cubemap
  sphere.materials[0].maps[MATERIAL_MAP_IRRADIANCE.ord].texture =
    skybox.irradiance

  DisableCursor()

  SetTargetFPS(60)

  while not WindowShouldClose():
    RLG_SetViewPositionV(camera.position)

    RLG_SetLightVec3(0, RLG_LIGHT_POSITION, camera.position)
    RLG_SetLightTargetV(0, camera.target)

    BeginDrawing()

    ClearBackground(BLACK)

    UpdateCamera(camera, CAMERA_FREE.ord)

    BeginMode3D(camera)

    RLG_DrawSkybox(skybox)

    for x in countup(-5, 5, 2):
      for y in countup(-5, 5, 2):
        sphere.materials[0].maps[MATERIAL_MAP_METALNESS.ord].value =
          (5.0 + x.float32) / 10.0
        sphere.materials[0].maps[MATERIAL_MAP_ROUGHNESS.ord].value =
          (5.0 + y.float32) / 10.0
        RLG_DrawModel(sphere, vec3(x.float32, y.float32, 0), 1.0, WHITE)

    EndMode3D()

    EndDrawing()

  UnloadModel(sphere)
  RLG_UnloadSkybox(skybox)
  RLG_DestroyContext(rlgCtx)

  CloseWindow()

rayndlMain: run()
