## raylib [shaders] example - Model shader
##
## NOTE: This example requires raylib OpenGL 3.3 or ES2 versions for shaders support,
##         OpenGL 1.1 does not support shaders, recompile raylib to OpenGL 3.3 version.
##
## NOTE: Shaders used in this example are #version 330 (OpenGL 3.3), to test this example
##         on OpenGL ES 2.0 platforms (Android, Raspberry Pi, HTML5), use #version 100 shaders
##         raylib comes with shaders ready for both versions, check raylib/shaders install folder
##
## Example originally created with raylib 1.3, last time updated with raylib 3.7
##
## Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
## BSD-like license that allows static linking with closed source software
##
## Copyright (c) 2014-2024 Ramon Santamaria (@raysan5)
import rayndl

const GLSL_VERSION = 330  # PLATFORM_DESKTOP (100 on Android/Web in the C original)

proc run() =
  # Initialization
  #--------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  SetConfigFlags(FLAG_MSAA_4X_HINT)      # Enable Multi Sampling Anti Aliasing 4x (if available)

  InitWindow(screenWidth, screenHeight, "raylib [shaders] example - model shader")

  # Define the camera to look into our 3d world
  var camera = Camera3D(position: vec3(4.0, 4.0, 4.0),   # Camera position
                        target: vec3(0.0, 1.0, -1.0),    # Camera looking at point
                        up: vec3(0.0, 1.0, 0.0),         # Camera up vector (rotation towards target)
                        fovy: 45.0,                      # Camera field-of-view Y
                        projection: CAMERA_PERSPECTIVE.ord)  # Camera projection type

  var model = LoadModel("resources/models/watermill.obj")                   # Load OBJ model
  var texture = LoadTexture("resources/models/watermill_diffuse.png")       # Load model texture

  # Load shader for model
  # NOTE: Defining "" for vertex shader forces usage of internal default vertex shader
  var shader = LoadShader("", TextFormat("resources/shaders/glsl%i/grayscale.fs", GLSL_VERSION))

  model.materials[0].shaderId = shader.id.int   # Set shader effect to 3d model (rayndl: shaderId)
  model.materials[0].maps[MATERIAL_MAP_DIFFUSE.ord].texture = texture  # Bind texture to model

  let position = vec3(0.0, 0.0, 0.0)    # Set model position

  DisableCursor()                    # Limit cursor to relative movement inside the window
  SetTargetFPS(60)                   # Set our game to run at 60 frames-per-second
  #--------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():     # Detect window close button or ESC key
    # Update
    #----------------------------------------------------------------------------------
    UpdateCamera(camera, CAMERA_FREE.ord)
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    BeginMode3D(camera)

    DrawModel(model, position, 0.2, WHITE)   # Draw 3d model with texture

    DrawGrid(10, 1.0)     # Draw a grid

    EndMode3D()

    DrawText("(c) Watermill 3D model by Alberto Cano", screenWidth - 210, screenHeight - 20, 10, GRAY)

    DrawFPS(10, 10)

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  UnloadShader(shader)       # Unload shader
  UnloadTexture(texture)     # Unload texture
  UnloadModel(model)         # Unload model

  CloseWindow()              # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
