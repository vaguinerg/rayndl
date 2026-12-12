## *******************************************************************************************
## *
## *   rlights example - multiple lights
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

# NOTE (rayndl adaptation): the C original does
# `#define RLG_MAX_LIGHTS_PER_MATERIAL 4` before including rlights.h.
# rayndl's constant is fixed at 8, so this example simply uses the
# first 4 lights, exactly as the original scene does.
const MaxLights = 4

proc Init_OmniLight(light: int, position: Vector3, color: Color) =
  RLG_UseLight(light, true)
  RLG_SetLightColor(light, color)
  RLG_SetLightType(light, RLG_OMNILIGHT)
  RLG_SetLightVec3(light, RLG_LIGHT_POSITION, position)

# ------------------------------------------------------------------------------------
# Program main entry point
# ------------------------------------------------------------------------------------
proc run() =
  SetConfigFlags(FLAG_MSAA_4X_HINT)  # Enable Multi Sampling Anti Aliasing 4x (if available)
  InitWindow(800, 600, "multiple lights")

  # Define the camera to look into our 3d world
  var camera = Camera3D()
  camera.position = vec3(2.0, 4.0, 6.0)    # Camera position
  camera.target = vec3(0.0, 0.5, 0.0)      # Camera looking at point
  camera.up = vec3(0.0, 1.0, 0.0)          # Camera up vector (rotation towards target)
  camera.fovy = 60.0                       # Camera field-of-view Y
  camera.projection = CAMERA_PERSPECTIVE.ord   # Camera projection type

  # Init light system
  let rlgCtx = RLG_CreateContext()
  RLG_SetContext(rlgCtx)

  RLG_UseDefaultMap(MATERIAL_MAP_METALNESS, true)
  RLG_UseDefaultMap(MATERIAL_MAP_ROUGHNESS, true)

  Init_OmniLight(0, vec3(-2, 1, -2), YELLOW)
  Init_OmniLight(1, vec3(2, 1, 2), RED)
  Init_OmniLight(2, vec3(-2, 1, 2), GREEN)
  Init_OmniLight(3, vec3(2, 1, -2), BLUE)

  # Generate meshes/models
  var cube = LoadModelFromMesh(GenMeshCube(2.0, 4.0, 2.0))
  var plane = LoadModelFromMesh(GenMeshPlane(10.0, 10.0, 1, 1))

  # Main game loop
  SetTargetFPS(60)
  while not WindowShouldClose():
    # Update
    UpdateCamera(camera, CAMERA_ORBITAL.ord)
    RLG_SetViewPositionV(camera.position)

    # Check key inputs to config material values
    let metalness = IsKeyPressed(KEY_RIGHT).int - IsKeyPressed(KEY_LEFT).int
    if metalness != 0:
      var map = RLG_GetDefaultMap(MATERIAL_MAP_METALNESS)
      map.value = Clamp(map.value + metalness.float32 * 0.05, 0.0, 1.0)
      RLG_SetDefaultMap(MATERIAL_MAP_METALNESS, map)

    let roughness = IsKeyPressed(KEY_UP).int - IsKeyPressed(KEY_DOWN).int
    if roughness != 0:
      var map = RLG_GetDefaultMap(MATERIAL_MAP_ROUGHNESS)
      map.value = Clamp(map.value + roughness.float32 * 0.05, 0.0, 1.0)
      RLG_SetDefaultMap(MATERIAL_MAP_ROUGHNESS, map)

    # Check key inputs to enable/disable lights
    if IsKeyPressed(KEY_Y): RLG_ToggleLight(0)
    if IsKeyPressed(KEY_R): RLG_ToggleLight(1)
    if IsKeyPressed(KEY_G): RLG_ToggleLight(2)
    if IsKeyPressed(KEY_B): RLG_ToggleLight(3)

    # Draw
    BeginDrawing()

    ClearBackground(BLACK)

    BeginMode3D(camera)

    RLG_DrawModel(plane, Vector3Zero(), 1.0, WHITE)
    RLG_DrawModel(cube, Vector3Zero(), 1.0, WHITE)

    # Draw spheres to show where the lights are
    for i in 0 ..< MaxLights:
      if RLG_IsLightUsed(i):
        DrawSphereEx(RLG_GetLightVec3(i, RLG_LIGHT_POSITION),
                     0.2, 8, 8, RLG_GetLightColor(i))
      else:
        DrawSphereWires(RLG_GetLightVec3(i, RLG_LIGHT_POSITION),
                        0.2, 8, 8, ColorAlpha(RLG_GetLightColor(i), 0.3))

    DrawGrid(10, 1.0)

    EndMode3D()

    DrawText(TextFormat("[AL/AR] Metalness: %.2f",
                        RLG_GetDefaultMap(MATERIAL_MAP_METALNESS).value),
             10, 10, 20, WHITE)
    DrawText(TextFormat("[AU/AD] Roughness: %.2f",
                        RLG_GetDefaultMap(MATERIAL_MAP_ROUGHNESS).value),
             10, 40, 20, WHITE)
    DrawText("Use keys [Y][R][G][B] to toggle lights", 420, 10, 20, WHITE)
    DrawFPS(10, 570)

    EndDrawing()

  UnloadModel(cube)
  UnloadModel(plane)

  RLG_DestroyContext(rlgCtx)
  CloseWindow()

rayndlMain: run()
