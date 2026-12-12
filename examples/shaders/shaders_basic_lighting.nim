## raylib [shaders] example - basic lighting
##
## NOTE: This example requires raylib OpenGL 3.3 or ES2 versions for shaders support,
##       OpenGL 1.1 does not support shaders, recompile raylib to OpenGL 3.3 version.
##
## NOTE: Shaders used in this example are #version 330 (OpenGL 3.3).
##
## Example originally created with raylib 3.0, last time updated with raylib 4.2
##
## Example contributed by Chris Camacho (@codifies) and reviewed by Ramon Santamaria (@raysan5)
##
## Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
## BSD-like license that allows static linking with closed source software
##
## Copyright (c) 2019-2024 Chris Camacho (@codifies) and Ramon Santamaria (@raysan5)
import rayndl

# NOTE (rayndl adaptation): the C original includes raylib's simple
# examples/shaders/rlights.h helper (CreateLight/UpdateLightValues
# feeding a hand-written lighting shader). This translation uses
# rayndl's complete rlights module instead (the Bigfoot71 RLG_* API
# exported by `import rayndl`): the context owns the lights and
# RLG_DrawModel shades with its PBR model shader, so there is no
# lighting shader file to load and no per-frame uniform updates.
const MAX_LIGHTS = 4  # Lights used by this scene (RLG supports 8)

proc run() =
  # Initialization
  #--------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  SetConfigFlags(FLAG_MSAA_4X_HINT)  # Enable Multi Sampling Anti Aliasing 4x (if available)
  InitWindow(screenWidth, screenHeight, "raylib [shaders] example - basic lighting")

  # Define the camera to look into our 3d world
  var camera = Camera3D(position: vec3(2.0, 4.0, 6.0),   # Camera position
                        target: vec3(0.0, 0.5, 0.0),     # Camera looking at point
                        up: vec3(0.0, 1.0, 0.0),         # Camera up vector (rotation towards target)
                        fovy: 45.0,                      # Camera field-of-view Y
                        projection: CAMERA_PERSPECTIVE.ord)  # Camera projection type

  # Init light system (ambient defaults to 0.1, as in the original)
  let rlgCtx = RLG_CreateContext()
  RLG_SetContext(rlgCtx)

  # Create lights (point lights in the original, omni lights here)
  let lightPositions = [vec3(-2, 1, -2), vec3(2, 1, 2),
                        vec3(-2, 1, 2), vec3(2, 1, -2)]
  let lightColors = [YELLOW, RED, GREEN, BLUE]
  for i in 0 ..< MAX_LIGHTS:
    RLG_UseLight(i, true)
    RLG_SetLightType(i, RLG_OMNILIGHT)
    RLG_SetLightVec3(i, RLG_LIGHT_POSITION, lightPositions[i])
    RLG_SetLightColor(i, lightColors[i])

  # Generate meshes/models (the original draws a plane and a cube
  # inside BeginShaderMode; RLG_DrawModel needs models)
  var plane = LoadModelFromMesh(GenMeshPlane(10.0, 10.0, 1, 1))
  var cube = LoadModelFromMesh(GenMeshCube(2.0, 4.0, 2.0))

  SetTargetFPS(60)                   # Set our game to run at 60 frames-per-second
  #--------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():     # Detect window close button or ESC key
    # Update
    #----------------------------------------------------------------------------------
    UpdateCamera(camera, CAMERA_ORBITAL.ord)

    # Update the light system with the camera view position
    RLG_SetViewPositionV(camera.position)

    # Check key inputs to enable/disable lights
    if IsKeyPressed(KEY_Y): RLG_ToggleLight(0)
    if IsKeyPressed(KEY_R): RLG_ToggleLight(1)
    if IsKeyPressed(KEY_G): RLG_ToggleLight(2)
    if IsKeyPressed(KEY_B): RLG_ToggleLight(3)
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    BeginMode3D(camera)

    RLG_DrawModel(plane, Vector3Zero(), 1.0, WHITE)
    RLG_DrawModel(cube, Vector3Zero(), 1.0, WHITE)

    # Draw spheres to show where the lights are
    for i in 0 ..< MAX_LIGHTS:
      if RLG_IsLightUsed(i):
        DrawSphereEx(RLG_GetLightVec3(i, RLG_LIGHT_POSITION),
                     0.2, 8, 8, RLG_GetLightColor(i))
      else:
        DrawSphereWires(RLG_GetLightVec3(i, RLG_LIGHT_POSITION),
                        0.2, 8, 8, ColorAlpha(RLG_GetLightColor(i), 0.3))

    DrawGrid(10, 1.0)

    EndMode3D()

    DrawFPS(10, 10)

    DrawText("Use keys [Y][R][G][B] to toggle lights", 10, 40, 20, DARKGRAY)

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  UnloadModel(plane)     # Unload models
  UnloadModel(cube)

  RLG_DestroyContext(rlgCtx)

  CloseWindow()          # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
