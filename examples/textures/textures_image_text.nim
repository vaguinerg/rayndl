#[/*******************************************************************************************
*
*   raylib [texture] example - Image text drawing using TTF generated font
*
*   Example originally created with raylib 1.8, last time updated with raylib 4.0
*
*   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
*   BSD-like license that allows static linking with closed source software
*
*   Copyright (c) 2017-2024 Ramon Santamaria (@raysan5)
*
********************************************************************************************/]#

import rayndl

#------------------------------------------------------------------------------------
# Program main entry point
#------------------------------------------------------------------------------------
proc run() =
  # Initialization
  #--------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  InitWindow(screenWidth, screenHeight, "raylib [texture] example - image text drawing")

  var parrots = LoadImage("resources/parrots.png") # Load image in CPU memory (RAM)

  # TTF Font loading with custom generation parameters
  var font = LoadFontEx("resources/KAISG.ttf", 64, [])  # C: codepoints NULL, count 0

  # Draw over image using custom font
  ImageDrawTextEx(parrots, font, "[Parrots font drawing]", vec2(20.0'f32, 20.0'f32), float32(font.baseSize), 0.0'f32, RED)

  var texture = LoadTextureFromImage(parrots)  # Image converted to texture, uploaded to GPU memory (VRAM)
  UnloadImage(parrots)   # Once image has been converted to texture and uploaded to VRAM, it can be unloaded from RAM

  var position = vec2(float32(screenWidth div 2 - texture.width div 2), float32(screenHeight div 2 - texture.height div 2 - 20))

  var showFont = false

  SetTargetFPS(60)
  #--------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():    # Detect window close button or ESC key
    # Update
    #----------------------------------------------------------------------------------
    if IsKeyDown(KEY_SPACE): showFont = true
    else: showFont = false
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    if not showFont:
      # Draw texture with text already drawn inside
      DrawTextureV(texture, position, WHITE)

      # Draw text directly using sprite font
      DrawTextEx(font, "[Parrots font drawing]", vec2(position.x + 20,
                 position.y + 20 + 280), float32(font.baseSize), 0.0'f32, WHITE)
    else:
      DrawTexture(font.texture, screenWidth div 2 - font.texture.width div 2, 50, BLACK)

    DrawText("PRESS SPACE to SHOW FONT ATLAS USED", 290, 420, 10, DARKGRAY)

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  UnloadTexture(texture)     # Texture unloading

  UnloadFont(font)           # Unload custom font

  CloseWindow()              # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
