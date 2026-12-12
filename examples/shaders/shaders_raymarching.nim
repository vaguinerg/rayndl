## raylib [shaders] example - Raymarching shapes generation
##
## NOTE: This example requires raylib OpenGL 3.3 for shaders support and only #version 330
##         is currently supported. OpenGL ES 2.0 platforms are not supported at the moment.
##
## Example originally created with raylib 2.0, last time updated with raylib 4.2
##
## Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
## BSD-like license that allows static linking with closed source software
##
## Copyright (c) 2018-2024 Ramon Santamaria (@raysan5)
import rayndl

const GLSL_VERSION = 330  # PLATFORM_DESKTOP (100 on Android/Web in the C original, not supported there)

proc run() =
  # Initialization
  #--------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  SetConfigFlags(FLAG_WINDOW_RESIZABLE)
  InitWindow(screenWidth, screenHeight, "raylib [shaders] example - raymarching shapes")

  var camera = Camera3D(position: vec3(2.5, 2.5, 3.0),   # Camera position
                        target: vec3(0.0, 0.0, 0.7),     # Camera looking at point
                        up: vec3(0.0, 1.0, 0.0),         # Camera up vector (rotation towards target)
                        fovy: 65.0,                      # Camera field-of-view Y
                        projection: CAMERA_PERSPECTIVE.ord)  # Camera projection type

  # Load raymarching shader
  # NOTE: Defining "" for vertex shader forces usage of internal default vertex shader
  var shader = LoadShader("", TextFormat("resources/shaders/glsl%i/raymarching.fs", GLSL_VERSION))

  # Get shader locations for required uniforms
  let viewEyeLoc = GetShaderLocation(shader, "viewEye")
  let viewCenterLoc = GetShaderLocation(shader, "viewCenter")
  let runTimeLoc = GetShaderLocation(shader, "runTime")
  let resolutionLoc = GetShaderLocation(shader, "resolution")

  var resolution = vec2(screenWidth.float32, screenHeight.float32)
  SetShaderValue(shader, resolutionLoc, resolution)

  var runTime = 0.0'f32

  DisableCursor()                    # Limit cursor to relative movement inside the window
  SetTargetFPS(60)                   # Set our game to run at 60 frames-per-second
  #--------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():     # Detect window close button or ESC key
    # Update
    #----------------------------------------------------------------------------------
    UpdateCamera(camera, CAMERA_FIRST_PERSON.ord)

    let deltaTime = GetFrameTime()
    runTime += deltaTime

    # Set shader required uniform values
    SetShaderValue(shader, viewEyeLoc, camera.position)
    SetShaderValue(shader, viewCenterLoc, camera.target)
    SetShaderValue(shader, runTimeLoc, runTime)

    # Check if screen is resized
    if IsWindowResized():
      resolution.x = GetScreenWidth().float32
      resolution.y = GetScreenHeight().float32
      SetShaderValue(shader, resolutionLoc, resolution)
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    # We only draw a white full-screen rectangle,
    # frame is generated in shader using raymarching
    BeginShaderMode(shader)
    DrawRectangle(0, 0, GetScreenWidth(), GetScreenHeight(), WHITE)
    EndShaderMode()

    DrawText("(c) Raymarching shader by Iñigo Quilez. MIT License.", GetScreenWidth() - 280, GetScreenHeight() - 20, 10, BLACK)

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  UnloadShader(shader)           # Unload shader

  CloseWindow()                  # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
