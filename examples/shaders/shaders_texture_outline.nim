## raylib [shaders] example - Apply an shdrOutline to a texture
##
## NOTE: This example requires raylib OpenGL 3.3 or ES2 versions for shaders support,
##         OpenGL 1.1 does not support shaders, recompile raylib to OpenGL 3.3 version.
##
## Example originally created with raylib 4.0, last time updated with raylib 4.0
##
## Example contributed by Samuel Skiff (@GoldenThumbs) and reviewed by Ramon Santamaria (@raysan5)
##
## Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
## BSD-like license that allows static linking with closed source software
##
## Copyright (c) 2021-2024 Samuel SKiff (@GoldenThumbs) and Ramon Santamaria (@raysan5)
import rayndl

const GLSL_VERSION = 330  # PLATFORM_DESKTOP (100 on Android/Web in the C original)

proc run() =
  # Initialization
  #--------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  InitWindow(screenWidth, screenHeight, "raylib [shaders] example - Apply an outline to a texture")

  var texture = LoadTexture("resources/fudesumi.png")

  var shdrOutline = LoadShader("", TextFormat("resources/shaders/glsl%i/outline.fs", GLSL_VERSION))

  var outlineSize = 2.0'f32
  let outlineColor = vec4(1.0, 0.0, 0.0, 1.0)     # Normalized RED color
  let textureSize = vec2(texture.width.float32, texture.height.float32)

  # Get shader locations
  let outlineSizeLoc = GetShaderLocation(shdrOutline, "outlineSize")
  let outlineColorLoc = GetShaderLocation(shdrOutline, "outlineColor")
  let textureSizeLoc = GetShaderLocation(shdrOutline, "textureSize")

  # Set shader values (they can be changed later)
  SetShaderValue(shdrOutline, outlineSizeLoc, outlineSize)
  SetShaderValue(shdrOutline, outlineColorLoc, outlineColor)
  SetShaderValue(shdrOutline, textureSizeLoc, textureSize)

  SetTargetFPS(60)               # Set our game to run at 60 frames-per-second
  #--------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose(): # Detect window close button or ESC key
    # Update
    #----------------------------------------------------------------------------------
    outlineSize += GetMouseWheelMove()
    if outlineSize < 1.0'f32: outlineSize = 1.0'f32

    SetShaderValue(shdrOutline, outlineSizeLoc, outlineSize)
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    BeginShaderMode(shdrOutline)

    DrawTexture(texture, GetScreenWidth() div 2 - texture.width div 2, -30, WHITE)

    EndShaderMode()

    DrawText("Shader-based\ntexture\noutline", 10, 10, 20, GRAY)
    DrawText("Scroll mouse wheel to\nchange outline size", 10, 72, 20, GRAY)
    DrawText(TextFormat("Outline size: %i px", int(outlineSize)), 10, 120, 20, MAROON)

    DrawFPS(710, 10)

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  UnloadTexture(texture)
  UnloadShader(shdrOutline)

  CloseWindow()        # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
