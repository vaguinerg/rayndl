## *******************************************************************************************
## *
## *   raylib [models] example - Load models vox (MagicaVoxel)
## *
## *   Example originally created with raylib 4.0, last time updated with raylib 4.0
## *
## *   Example contributed by Johann Nadalutti (@procfxgen) and reviewed by Ramon Santamaria (@raysan5)
## *
## *   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
## *   BSD-like license that allows static linking with closed source software
## *
## *   Copyright (c) 2021-2024 Johann Nadalutti (@procfxgen) and Ramon Santamaria (@raysan5)
## *
## ********************************************************************************************
import rayndl
# NOTE: raymath is included in rayndl (required for: MatrixTranslate())

const MAX_VOX_FILES = 4
const MAX_LIGHTS = 4  # Lights used by this scene (RLG supports 8)

# NOTE (rayndl adaptation): the C original includes raylib's simple
# examples/models/rlights.h helper (CreateLight/UpdateLightValues
# feeding a hand-written voxel lighting shader). This translation
# uses rayndl's complete rlights module instead (the Bigfoot71
# RLG_* API exported by `import rayndl`): the context owns the
# lights and RLG_DrawModel shades the voxel models (their vertex
# colors become the albedo), so there is no lighting shader file
# to load and no per-frame uniform updates.

# ------------------------------------------------------------------------------------
# Program main entry point
# ------------------------------------------------------------------------------------
proc run() =
  # Initialization
  # --------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  let voxFileNames = [
    "resources/models/vox/chr_knight.vox",
    "resources/models/vox/chr_sword.vox",
    "resources/models/vox/monu9.vox",
    "resources/models/vox/fez.vox"
  ]

  InitWindow(screenWidth, screenHeight, "raylib [models] example - magicavoxel loading")

  # Define the camera to look into our 3d world
  var camera = Camera3D()
  camera.position = vec3(10.0, 10.0, 10.0) # Camera position
  camera.target = vec3(0.0, 0.0, 0.0)      # Camera looking at point
  camera.up = vec3(0.0, 1.0, 0.0)          # Camera up vector (rotation towards target)
  camera.fovy = 45.0                       # Camera field-of-view Y
  camera.projection = CAMERA_PERSPECTIVE.ord # Camera projection type

  # --------------------------------------------------------------------------------------
  # Load MagicaVoxel files
  var models: array[MAX_VOX_FILES, Model]

  for i in 0 ..< MAX_VOX_FILES:
    # Load VOX file and measure time
    let t0 = GetTime() * 1000.0
    models[i] = LoadModel(voxFileNames[i])
    let t1 = GetTime() * 1000.0

    TraceLog(LOG_WARNING, TextFormat("[%s] File loaded in %.3f ms", voxFileNames[i], t1 - t0))

    # Compute model translation matrix to center model on draw position (0, 0 , 0)
    let bb = GetModelBoundingBox(models[i])
    var center = Vector3()
    center.x = bb.min.x + (((bb.max.x - bb.min.x) / 2))
    center.z = bb.min.z + (((bb.max.z - bb.min.z) / 2))

    let matTranslate = MatrixTranslate(-center.x, 0, -center.z)
    models[i].transform = matTranslate

  var currentModel = 0

  # --------------------------------------------------------------------------------------
  # Init light system (ambient defaults to 0.1, as in the original)
  let rlgCtx = RLG_CreateContext()
  RLG_SetContext(rlgCtx)

  # Create lights (point lights in the original, omni lights here).
  # They sit 20 units out on each axis and the original shader had
  # no distance attenuation, so give them a long reach.
  let lightPositions = [vec3(-20, 20, -20), vec3(20, -20, 20),
                        vec3(-20, 20, 20), vec3(20, -20, -20)]
  for i in 0 ..< MAX_LIGHTS:
    RLG_UseLight(i, true)
    RLG_SetLightType(i, RLG_OMNILIGHT)
    RLG_SetLightVec3(i, RLG_LIGHT_POSITION, lightPositions[i])
    RLG_SetLightColor(i, GRAY)
    RLG_SetLightValue(i, RLG_LIGHT_DISTANCE, 100.0)
    # The simple shader gamma-corrected its output; RLG's PBR
    # lighting needs more energy for a similar brightness.
    RLG_SetLightValue(i, RLG_LIGHT_ENERGY, 3.0)

  SetTargetFPS(60)               # Set our game to run at 60 frames-per-second

  # --------------------------------------------------------------------------------------
  var modelpos = Vector3()
  var camerarot = Vector3()

  # Main game loop
  while not WindowShouldClose():    # Detect window close button or ESC key
    # Update
    # ----------------------------------------------------------------------------------
    if IsMouseButtonDown(MOUSE_BUTTON_MIDDLE):
      let mouseDelta = GetMouseDelta()
      camerarot.x = mouseDelta.x * 0.05
      camerarot.y = mouseDelta.y * 0.05
    else:
      camerarot.x = 0
      camerarot.y = 0

    UpdateCameraPro(camera,
      vec3(
        (IsKeyDown(KEY_W) or IsKeyDown(KEY_UP)).float32 * 0.1 -      # Move forward-backward
          (IsKeyDown(KEY_S) or IsKeyDown(KEY_DOWN)).float32 * 0.1,
          (IsKeyDown(KEY_D) or IsKeyDown(KEY_RIGHT)).float32 * 0.1 -   # Move right-left
          (IsKeyDown(KEY_A) or IsKeyDown(KEY_LEFT)).float32 * 0.1,
          0.0                                                # Move up-down
      ),
      camerarot,
      GetMouseWheelMove() * -2.0)                              # Move to target (zoom)

    # Cycle between models on mouse click
    if IsMouseButtonPressed(MOUSE_BUTTON_LEFT): currentModel = (currentModel + 1) mod MAX_VOX_FILES

    # Update the light system with the camera view position
    RLG_SetViewPositionV(camera.position)

    # ----------------------------------------------------------------------------------
    # Draw
    # ----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    # Draw 3D model
    BeginMode3D(camera)

    RLG_DrawModel(models[currentModel], modelpos, 1.0, WHITE)
    DrawGrid(10, 1.0)

    # Draw spheres to show where the lights are
    for i in 0 ..< MAX_LIGHTS:
      if RLG_IsLightUsed(i):
        DrawSphereEx(RLG_GetLightVec3(i, RLG_LIGHT_POSITION),
                     0.2, 8, 8, RLG_GetLightColor(i))
      else:
        DrawSphereWires(RLG_GetLightVec3(i, RLG_LIGHT_POSITION),
                        0.2, 8, 8, ColorAlpha(RLG_GetLightColor(i), 0.3))

    EndMode3D()

    # Display info
    DrawRectangle(10, 400, 340, 60, Fade(SKYBLUE, 0.5))
    DrawRectangleLines(10, 400, 340, 60, Fade(DARKBLUE, 0.5))
    DrawText("MOUSE LEFT BUTTON to CYCLE VOX MODELS", 40, 410, 10, BLUE)
    DrawText("MOUSE MIDDLE BUTTON to ZOOM OR ROTATE CAMERA", 40, 420, 10, BLUE)
    DrawText("UP-DOWN-LEFT-RIGHT KEYS to MOVE CAMERA", 40, 430, 10, BLUE)
    DrawText(TextFormat("File: %s", GetFileName(voxFileNames[currentModel])), 10, 10, 20, GRAY)

    EndDrawing()
    # ----------------------------------------------------------------------------------

  # De-Initialization
  # ----------------------------------------------------------------------------------
  # Unload models data (GPU VRAM)
  for i in 0 ..< MAX_VOX_FILES: UnloadModel(models[i])

  RLG_DestroyContext(rlgCtx)

  CloseWindow()          # Close window and OpenGL context
  # ----------------------------------------------------------------------------------

rayndlMain: run()
