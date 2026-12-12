## raylib [shaders] example - Hot reloading
##
## NOTE: This example requires raylib OpenGL 3.3 for shaders support and only #version 330
##         is currently supported. OpenGL ES 2.0 platforms are not supported at the moment.
##
## Example originally created with raylib 3.0, last time updated with raylib 3.5
##
## Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
## BSD-like license that allows static linking with closed source software
##
## Copyright (c) 2020-2024 Ramon Santamaria (@raysan5)
import std/times  # Required for: localtime(), asctime() equivalents
import rayndl

const GLSL_VERSION = 330  # PLATFORM_DESKTOP (100 on Android/Web in the C original)

proc run() =
  # Initialization
  #--------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  InitWindow(screenWidth, screenHeight, "raylib [shaders] example - hot reloading")

  const fragShaderFileName = "resources/shaders/glsl%i/reload.fs"
  var fragShaderFileModTime = GetFileModTime(TextFormat(fragShaderFileName, GLSL_VERSION))

  # Load raymarching shader
  # NOTE: Defining "" for vertex shader forces usage of internal default vertex shader
  var shader = LoadShader("", TextFormat(fragShaderFileName, GLSL_VERSION))

  # Get shader locations for required uniforms
  var resolutionLoc = GetShaderLocation(shader, "resolution")
  var mouseLoc = GetShaderLocation(shader, "mouse")
  var timeLoc = GetShaderLocation(shader, "time")

  let resolution = vec2(screenWidth.float32, screenHeight.float32)
  SetShaderValue(shader, resolutionLoc, resolution)

  var totalTime = 0.0'f32
  var shaderAutoReloading = false

  SetTargetFPS(60)                       # Set our game to run at 60 frames-per-second
  #--------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():         # Detect window close button or ESC key
    # Update
    #----------------------------------------------------------------------------------
    totalTime += GetFrameTime()
    let mouse = GetMousePosition()
    let mousePos = vec2(mouse.x, mouse.y)

    # Set shader required uniform values
    SetShaderValue(shader, timeLoc, totalTime)
    SetShaderValue(shader, mouseLoc, mousePos)

    # Hot shader reloading
    if shaderAutoReloading or IsMouseButtonPressed(MOUSE_BUTTON_LEFT):
      let currentFragShaderModTime = GetFileModTime(TextFormat(fragShaderFileName, GLSL_VERSION))

      # Check if shader file has been modified
      if currentFragShaderModTime != fragShaderFileModTime:
        # Try reloading updated shader
        var updatedShader = LoadShader("", TextFormat(fragShaderFileName, GLSL_VERSION))

        if updatedShader.id != rlGetShaderIdDefault():      # It was correctly loaded
          UnloadShader(shader)
          shader = updatedShader

          # Get shader locations for required uniforms
          resolutionLoc = GetShaderLocation(shader, "resolution")
          mouseLoc = GetShaderLocation(shader, "mouse")
          timeLoc = GetShaderLocation(shader, "time")

          # Reset required uniforms
          SetShaderValue(shader, resolutionLoc, resolution)

        fragShaderFileModTime = currentFragShaderModTime

    if IsKeyPressed(KEY_A): shaderAutoReloading = not shaderAutoReloading
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    # We only draw a white full-screen rectangle, frame is generated in shader
    BeginShaderMode(shader)
    DrawRectangle(0, 0, screenWidth, screenHeight, WHITE)
    EndShaderMode()

    DrawText(TextFormat("PRESS [A] to TOGGLE SHADER AUTOLOADING: %s",
             if shaderAutoReloading: "AUTO" else: "MANUAL"), 10, 10, 10,
             if shaderAutoReloading: RED else: BLACK)
    if not shaderAutoReloading:
      DrawText("MOUSE CLICK to SHADER RE-LOADING", 10, 30, 10, BLACK)

    # asctime(localtime(&fragShaderFileModTime)) in the C original
    let modTimeText = fromUnix(fragShaderFileModTime).local.format("ddd MMM dd HH:mm:ss yyyy") & "\n"
    DrawText(TextFormat("Shader last modification: %s", modTimeText), 10, 430, 10, BLACK)

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  UnloadShader(shader)           # Unload shader

  CloseWindow()                  # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
