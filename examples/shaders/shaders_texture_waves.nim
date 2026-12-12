## raylib [shaders] example - Texture Waves
##
## NOTE: This example requires raylib OpenGL 3.3 or ES2 versions for shaders support,
##         OpenGL 1.1 does not support shaders, recompile raylib to OpenGL 3.3 version.
##
## NOTE: Shaders used in this example are #version 330 (OpenGL 3.3), to test this example
##         on OpenGL ES 2.0 platforms (Android, Raspberry Pi, HTML5), use #version 100 shaders
##         raylib comes with shaders ready for both versions, check raylib/shaders install folder
##
## Example originally created with raylib 2.5, last time updated with raylib 3.7
##
## Example contributed by Anata (@anatagawa) and reviewed by Ramon Santamaria (@raysan5)
##
## Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
## BSD-like license that allows static linking with closed source software
##
## Copyright (c) 2019-2024 Anata (@anatagawa) and Ramon Santamaria (@raysan5)
import rayndl

const GLSL_VERSION = 330  # PLATFORM_DESKTOP (100 on Android/Web in the C original)

proc run() =
  # Initialization
  #--------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  InitWindow(screenWidth, screenHeight, "raylib [shaders] example - texture waves")

  # Load texture texture to apply shaders
  var texture = LoadTexture("resources/space.png")

  # Load shader and setup location points and values
  var shader = LoadShader("", TextFormat("resources/shaders/glsl%i/wave.fs", GLSL_VERSION))

  let secondsLoc = GetShaderLocation(shader, "seconds")
  let freqXLoc = GetShaderLocation(shader, "freqX")
  let freqYLoc = GetShaderLocation(shader, "freqY")
  let ampXLoc = GetShaderLocation(shader, "ampX")
  let ampYLoc = GetShaderLocation(shader, "ampY")
  let speedXLoc = GetShaderLocation(shader, "speedX")
  let speedYLoc = GetShaderLocation(shader, "speedY")

  # Shader uniform values that can be updated at any time
  let freqX = 25.0'f32
  let freqY = 25.0'f32
  let ampX = 5.0'f32
  let ampY = 5.0'f32
  let speedX = 8.0'f32
  let speedY = 8.0'f32

  let screenSize = vec2(GetScreenWidth().float32, GetScreenHeight().float32)
  SetShaderValue(shader, GetShaderLocation(shader, "size"), screenSize)
  SetShaderValue(shader, freqXLoc, freqX)
  SetShaderValue(shader, freqYLoc, freqY)
  SetShaderValue(shader, ampXLoc, ampX)
  SetShaderValue(shader, ampYLoc, ampY)
  SetShaderValue(shader, speedXLoc, speedX)
  SetShaderValue(shader, speedYLoc, speedY)

  var seconds = 0.0'f32

  SetTargetFPS(60)               # Set our game to run at 60 frames-per-second
  # -------------------------------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose(): # Detect window close button or ESC key
    # Update
    #----------------------------------------------------------------------------------
    seconds += GetFrameTime()

    SetShaderValue(shader, secondsLoc, seconds)
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    BeginShaderMode(shader)

    DrawTexture(texture, 0, 0, WHITE)
    DrawTexture(texture, texture.width, 0, WHITE)

    EndShaderMode()

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  UnloadShader(shader)         # Unload shader
  UnloadTexture(texture)       # Unload texture

  CloseWindow()              # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
