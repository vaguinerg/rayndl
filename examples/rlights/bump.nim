## *******************************************************************************************
## *
## *   rlights example - bump mapping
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
  # Initialization
  InitWindow(800, 600, "bump mapping")

  var camera = Camera3D()
  camera.position = vec3(1.2, 0.4, 1.2)
  camera.target = vec3(0.185, 0.4, 0.0)
  camera.up = vec3(0.0, 1.0, 0.0)
  camera.fovy = 45.0
  camera.projection = CAMERA_PERSPECTIVE.ord

  # Generate model
  var imMap = LoadImage("resources/cubicmap.png")
  var cubicmap = LoadTextureFromImage(imMap)
  var mesh = GenMeshCubicmap(imMap, vec3(1.0, 1.0, 1.0))
  var model = LoadModelFromMesh(mesh)
  GenMeshTangents(model.meshes[0])
  UnloadImage(imMap)

  # Init light system
  let rlgCtx = RLG_CreateContext()
  RLG_SetContext(rlgCtx)

  RLG_UseMap(MATERIAL_MAP_NORMAL, true)

  RLG_UseLight(0, true)
  RLG_SetLightType(0, RLG_SPOTLIGHT)
  RLG_SetLightValue(0, RLG_LIGHT_ENERGY, 2.0)
  RLG_SetLightValue(0, RLG_LIGHT_INNER_CUTOFF, 17.5)
  RLG_SetLightValue(0, RLG_LIGHT_OUTER_CUTOFF, 27.5)

  # Load and set textures for the model
  var diffuse = LoadTexture("resources/atlas_albedo.png")
  model.materials[0].maps[MATERIAL_MAP_DIFFUSE.ord].texture = diffuse

  var normal = LoadTexture("resources/atlas_normal.png")
  model.materials[0].maps[MATERIAL_MAP_NORMAL.ord].texture = normal

  DisableCursor()    # Limit cursor to relative movement inside the window
  SetTargetFPS(60)   # Set our game to run at 60 frames-per-second

  # Main game loop
  while not WindowShouldClose():
    # Update
    UpdateCamera(camera, CAMERA_FREE.ord)
    RLG_SetViewPositionV(camera.position)

    RLG_SetLightVec3(0, RLG_LIGHT_POSITION, camera.position)
    RLG_SetLightTargetV(0, camera.target)

    # Draw
    BeginDrawing()

    ClearBackground(RAYWHITE)

    BeginMode3D(camera)
    RLG_DrawModel(model, Vector3Zero(), 1.0, WHITE)
    EndMode3D()

    DrawFPS(10, 10)

    EndDrawing()

  # De-Initialization
  UnloadTexture(cubicmap)
  UnloadTexture(diffuse)
  UnloadTexture(normal)
  UnloadModel(model)

  RLG_DestroyContext(rlgCtx)
  CloseWindow()

rayndlMain: run()
