#[*******************************************************************************************
*
*   raylib [text] example - raylib fonts loading
*
*   NOTE: raylib is distributed with some free to use fonts (even for commercial pourposes!)
*         To view details and credits for those fonts, check raylib license file
*
*   Example originally created with raylib 1.7, last time updated with raylib 3.7
*
*   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
*   BSD-like license that allows static linking with closed source software
*
*   Copyright (c) 2017-2024 Ramon Santamaria (@raysan5)
*
*   Translated to Nim/rayndl from the original raylib C example.
*
********************************************************************************************]#

import rayndl

const MAX_FONTS = 8

#------------------------------------------------------------------------------------
# Program main entry point
#------------------------------------------------------------------------------------
proc run() =
  # Initialization
  #--------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  InitWindow(screenWidth, screenHeight, "raylib [text] example - raylib fonts")

  # NOTE: Textures MUST be loaded after Window initialization (OpenGL context is required)
  var fonts: array[MAX_FONTS, Font]

  fonts[0] = LoadFont("resources/fonts/alagard.png")
  fonts[1] = LoadFont("resources/fonts/pixelplay.png")
  fonts[2] = LoadFont("resources/fonts/mecha.png")
  fonts[3] = LoadFont("resources/fonts/setback.png")
  fonts[4] = LoadFont("resources/fonts/romulus.png")
  fonts[5] = LoadFont("resources/fonts/pixantiqua.png")
  fonts[6] = LoadFont("resources/fonts/alpha_beta.png")
  fonts[7] = LoadFont("resources/fonts/jupiter_crash.png")

  const messages: array[MAX_FONTS, string] = ["ALAGARD FONT designed by Hewett Tsoi",
                              "PIXELPLAY FONT designed by Aleksander Shevchuk",
                              "MECHA FONT designed by Captain Falcon",
                              "SETBACK FONT designed by Brian Kent (AEnigma)",
                              "ROMULUS FONT designed by Hewett Tsoi",
                              "PIXANTIQUA FONT designed by Gerhard Grossmann",
                              "ALPHA_BETA FONT designed by Brian Kent (AEnigma)",
                              "JUPITER_CRASH FONT designed by Brian Kent (AEnigma)"]

  const spacings: array[MAX_FONTS, int] = [2, 4, 8, 4, 3, 4, 4, 1]

  var positions: array[MAX_FONTS, Vector2]

  for i in 0 ..< MAX_FONTS:
    positions[i].x = screenWidth.float32 / 2.0'f32 - MeasureTextEx(fonts[i], messages[i], fonts[i].baseSize.float32 * 2.0'f32, spacings[i].float32).x / 2.0'f32
    positions[i].y = 60.0'f32 + fonts[i].baseSize.float32 + 45.0'f32 * i.float32

  # Small Y position corrections
  positions[3].y += 8
  positions[4].y += 2
  positions[7].y -= 8

  var colors: array[MAX_FONTS, Color] = [MAROON, ORANGE, DARKGREEN, DARKBLUE, DARKPURPLE, LIME, GOLD, RED]

  SetTargetFPS(60)               # Set our game to run at 60 frames-per-second
  #--------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():    # Detect window close button or ESC key
    # Update
    #----------------------------------------------------------------------------------
    # TODO: Update your variables here
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    DrawText("free fonts included with raylib", 250, 20, 20, DARKGRAY)
    DrawLine(220, 50, 590, 50, DARKGRAY)

    for i in 0 ..< MAX_FONTS:
      DrawTextEx(fonts[i], messages[i], positions[i], fonts[i].baseSize.float32 * 2.0'f32, spacings[i].float32, colors[i])

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------

  # Fonts unloading
  for i in 0 ..< MAX_FONTS: UnloadFont(fonts[i])

  CloseWindow()                 # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
