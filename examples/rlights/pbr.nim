## *******************************************************************************************
## *
## *   rlights example - PBR preview
## *
## *   Adapted from the C example of rlights (https://github.com/Bigfoot71/rlights)
## *   to Nim/rayndl. NOTE: the lean rlights module has no PBR
## *   shader; albedo/normal/occlusion maps are sampled and the
## *   metalness/roughness *values* modulate the Blinn specular
## *   (their textures are loaded/toggled but not sampled).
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
  InitWindow(800, 600, "PBR preview")

  var camera = Camera3D(
    position: vec3(0.0, 0.0, 4.0),
    target: vec3(0.0, 0.0, 0.0),
    up: vec3(0.0, 1.0, 0.0),
    fovy: 45.0,
    projection: CAMERA_PERSPECTIVE.ord)

  let rlgCtx = RLG_CreateContext()
  RLG_SetContext(rlgCtx)

  RLG_UseMap(MATERIAL_MAP_NORMAL, true)
  RLG_UseMap(MATERIAL_MAP_METALNESS, true)
  RLG_UseMap(MATERIAL_MAP_ROUGHNESS, true)
  RLG_UseMap(MATERIAL_MAP_OCCLUSION, true)

  RLG_UseLight(0, true)
  RLG_SetLightType(0, RLG_OMNILIGHT)
  RLG_SetLightXYZ(0, RLG_LIGHT_POSITION, 0, 0, 4)

  var sphere = LoadModelFromMesh(GenMeshSphere(1.0, 32, 64))
  GenMeshTangents(sphere.meshes[0])

  sphere.materials[0].maps[MATERIAL_MAP_METALNESS.ord].value = 1.0
  sphere.materials[0].maps[MATERIAL_MAP_ROUGHNESS.ord].value = 1.0

  sphere.materials[0].maps[MATERIAL_MAP_ALBEDO.ord].texture =
    LoadTexture("resources/pbr/albedo.png")
  SetTextureFilter(sphere.materials[0].maps[MATERIAL_MAP_ALBEDO.ord].texture,
                   TEXTURE_FILTER_BILINEAR)
  GenTextureMipmaps(sphere.materials[0].maps[MATERIAL_MAP_ALBEDO.ord].texture)

  sphere.materials[0].maps[MATERIAL_MAP_NORMAL.ord].texture =
    LoadTexture("resources/pbr/normal.png")
  SetTextureFilter(sphere.materials[0].maps[MATERIAL_MAP_NORMAL.ord].texture,
                   TEXTURE_FILTER_BILINEAR)
  GenTextureMipmaps(sphere.materials[0].maps[MATERIAL_MAP_NORMAL.ord].texture)

  sphere.materials[0].maps[MATERIAL_MAP_METALNESS.ord].texture =
    LoadTexture("resources/pbr/metallic.png")
  SetTextureFilter(sphere.materials[0].maps[MATERIAL_MAP_METALNESS.ord].texture,
                   TEXTURE_FILTER_BILINEAR)
  GenTextureMipmaps(sphere.materials[0].maps[MATERIAL_MAP_METALNESS.ord].texture)

  sphere.materials[0].maps[MATERIAL_MAP_ROUGHNESS.ord].texture =
    LoadTexture("resources/pbr/roughness.png")
  SetTextureFilter(sphere.materials[0].maps[MATERIAL_MAP_ROUGHNESS.ord].texture,
                   TEXTURE_FILTER_BILINEAR)
  GenTextureMipmaps(sphere.materials[0].maps[MATERIAL_MAP_ROUGHNESS.ord].texture)

  sphere.materials[0].maps[MATERIAL_MAP_OCCLUSION.ord].texture =
    LoadTexture("resources/pbr/ao.png")
  SetTextureFilter(sphere.materials[0].maps[MATERIAL_MAP_OCCLUSION.ord].texture,
                   TEXTURE_FILTER_BILINEAR)
  GenTextureMipmaps(sphere.materials[0].maps[MATERIAL_MAP_OCCLUSION.ord].texture)

  var preview = LoadTexture("resources/pbr/preview.png")

  var modelScale: float32 = 1.0

  SetTargetFPS(60)

  while not WindowShouldClose():
    RLG_SetViewPositionV(camera.position)
    RLG_SetLightVec3(0, RLG_LIGHT_POSITION, camera.position)
    RLG_SetLightTargetV(0, camera.target)

    modelScale = Clamp(modelScale + GetMouseWheelMove() * 0.1, 0.25, 2.5)

    if IsMouseButtonDown(MOUSE_BUTTON_LEFT):
      # Create rotation matrices for the X and Y axes
      let rotationX = MatrixRotateX((GetMouseDelta().y * 0.0025) / modelScale)
      let rotationY = MatrixRotateY((GetMouseDelta().x * 0.0025) / modelScale)

      # Apply the rotations to the accumulated transform matrix
      sphere.transform = MatrixMultiply(sphere.transform, rotationX)
      sphere.transform = MatrixMultiply(sphere.transform, rotationY)

    if IsKeyPressed(KEY_KP_0):
      RLG_UseMap(MATERIAL_MAP_ALBEDO, not RLG_IsMapUsed(MATERIAL_MAP_ALBEDO))
    if IsKeyPressed(KEY_KP_1):
      RLG_UseMap(MATERIAL_MAP_NORMAL, not RLG_IsMapUsed(MATERIAL_MAP_NORMAL))
    if IsKeyPressed(KEY_KP_2):
      RLG_UseMap(MATERIAL_MAP_METALNESS,
                 not RLG_IsMapUsed(MATERIAL_MAP_METALNESS))
    if IsKeyPressed(KEY_KP_3):
      RLG_UseMap(MATERIAL_MAP_ROUGHNESS,
                 not RLG_IsMapUsed(MATERIAL_MAP_ROUGHNESS))
    if IsKeyPressed(KEY_KP_4):
      RLG_UseMap(MATERIAL_MAP_OCCLUSION,
                 not RLG_IsMapUsed(MATERIAL_MAP_OCCLUSION))

    BeginDrawing()

    ClearBackground(DARKGRAY)

    BeginMode3D(camera)
    RLG_DrawModel(sphere, Vector3Zero(), modelScale, WHITE)
    EndMode3D()

    DrawTextureEx(preview,
                  vec2(800 - preview.width.float32 * 0.125, 0),
                  0, 0.125, WHITE)

    DrawText(TextFormat("[KP_0] - ALBEDO: %s",
                        if RLG_IsMapUsed(MATERIAL_MAP_ALBEDO): "ON"
                        else: "OFF"),
             10, 10, 20, LIME)
    DrawText(TextFormat("[KP_1] - NORMAL: %s",
                        if RLG_IsMapUsed(MATERIAL_MAP_NORMAL): "ON"
                        else: "OFF"),
             10, 40, 20, LIME)
    DrawText(TextFormat("[KP_2] - METALNESS: %s",
                        if RLG_IsMapUsed(MATERIAL_MAP_METALNESS): "ON"
                        else: "OFF"),
             10, 70, 20, LIME)
    DrawText(TextFormat("[KP_3] - ROUGHNESS: %s",
                        if RLG_IsMapUsed(MATERIAL_MAP_ROUGHNESS): "ON"
                        else: "OFF"),
             10, 100, 20, LIME)
    DrawText(TextFormat("[KP_4] - OCCLUSION: %s",
                        if RLG_IsMapUsed(MATERIAL_MAP_OCCLUSION): "ON"
                        else: "OFF"),
             10, 130, 20, LIME)

    EndDrawing()

  UnloadTexture(preview)

  UnloadTexture(sphere.materials[0].maps[MATERIAL_MAP_ALBEDO.ord].texture)
  UnloadTexture(sphere.materials[0].maps[MATERIAL_MAP_NORMAL.ord].texture)
  UnloadTexture(sphere.materials[0].maps[MATERIAL_MAP_METALNESS.ord].texture)
  UnloadTexture(sphere.materials[0].maps[MATERIAL_MAP_ROUGHNESS.ord].texture)
  UnloadTexture(sphere.materials[0].maps[MATERIAL_MAP_OCCLUSION.ord].texture)

  UnloadModel(sphere)

  RLG_DestroyContext(rlgCtx)
  CloseWindow()

rayndlMain: run()
