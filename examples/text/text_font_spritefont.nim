#[*******************************************************************************************
*
*   raylib [text] example - Sprite font loading
*
*   NOTE: Sprite fonts should be generated following this conventions:
*
*     - Characters must be ordered starting with character 32 (Space)
*     - Every character must be contained within the same Rectangle height
*     - Every character and every line must be separated by the same distance (margin/padding)
*     - Rectangles must be defined by a MAGENTA color background
*
*   Following those constraints, a font can be provided just by an image,
*   this is quite handy to avoid additional font descriptor files (like BMFonts use).
*
*   Example originally created with raylib 1.0, last time updated with raylib 1.0
*
*   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
*   BSD-like license that allows static linking with closed source software
*
*   Copyright (c) 2014-2024 Ramon Santamaria (@raysan5)
*
*   Translated to Nim/rayndl from the original raylib C example.
*
********************************************************************************************]#

import rayndl

#------------------------------------------------------------------------------------
# Program main entry point
#------------------------------------------------------------------------------------
proc run() =
  # Initialization
  #--------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  InitWindow(screenWidth, screenHeight, "raylib [text] example - sprite font loading")

  const msg1 = "THIS IS A custom SPRITE FONT..."
  const msg2 = "...and this is ANOTHER CUSTOM font..."
  const msg3 = "...and a THIRD one! GREAT! :D"

  # NOTE: Textures/Fonts MUST be loaded after Window initialization (OpenGL context is required)
  var font1 = LoadFont("resources/custom_mecha.png")          # Font loading
  var font2 = LoadFont("resources/custom_alagard.png")        # Font loading
  var font3 = LoadFont("resources/custom_jupiter_crash.png")  # Font loading

  var fontPosition1 = vec2(screenWidth.float32 / 2.0'f32 - MeasureTextEx(font1, msg1, font1.baseSize.float32, -3).x / 2,
                          screenHeight.float32 / 2.0'f32 - font1.baseSize.float32 / 2.0'f32 - 80.0'f32)

  var fontPosition2 = vec2(screenWidth.float32 / 2.0'f32 - MeasureTextEx(font2, msg2, font2.baseSize.float32, -2.0'f32).x / 2.0'f32,
                          screenHeight.float32 / 2.0'f32 - font2.baseSize.float32 / 2.0'f32 - 10.0'f32)

  var fontPosition3 = vec2(screenWidth.float32 / 2.0'f32 - MeasureTextEx(font3, msg3, font3.baseSize.float32, 2.0'f32).x / 2.0'f32,
                          screenHeight.float32 / 2.0'f32 - font3.baseSize.float32 / 2.0'f32 + 50.0'f32)

  SetTargetFPS(60)               # Set our game to run at 60 frames-per-second
  #--------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():    # Detect window close button or ESC key
    # Update
    #----------------------------------------------------------------------------------
    # TODO: Update variables here...
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    DrawTextEx(font1, msg1, fontPosition1, font1.baseSize.float32, -3, WHITE)
    DrawTextEx(font2, msg2, fontPosition2, font2.baseSize.float32, -2, WHITE)
    DrawTextEx(font3, msg3, fontPosition3, font3.baseSize.float32, 2, WHITE)

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  UnloadFont(font1)      # Font unloading
  UnloadFont(font2)      # Font unloading
  UnloadFont(font3)      # Font unloading

  CloseWindow()          # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
