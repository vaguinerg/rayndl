#[/*******************************************************************************************
*
*   raylib [textures] example - blend modes
*
*   NOTE: Images are loaded in CPU memory (RAM); textures are loaded in GPU memory (VRAM)
*
*   Example originally created with raylib 3.5, last time updated with raylib 3.5
*
*   Example contributed by Karlo Licudine (@accidentalrebel) and reviewed by Ramon Santamaria (@raysan5)
*
*   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
*   BSD-like license that allows static linking with closed source software
*
*   Copyright (c) 2020-2024 Karlo Licudine (@accidentalrebel)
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

  InitWindow(screenWidth, screenHeight, "raylib [textures] example - blend modes")

  # NOTE: Textures MUST be loaded after Window initialization (OpenGL context is required)
  var bgImage = LoadImage("resources/cyberpunk_street_background.png")     # Loaded in CPU memory (RAM)
  var bgTexture = LoadTextureFromImage(bgImage)          # Image converted to texture, GPU memory (VRAM)

  var fgImage = LoadImage("resources/cyberpunk_street_foreground.png")     # Loaded in CPU memory (RAM)
  var fgTexture = LoadTextureFromImage(fgImage)          # Image converted to texture, GPU memory (VRAM)

  # Once image has been converted to texture and uploaded to VRAM, it can be unloaded from RAM
  UnloadImage(bgImage)
  UnloadImage(fgImage)

  const blendCountMax = 4
  var blendMode = BLEND_ALPHA

  SetTargetFPS(60)               # Set our game to run at 60 frames-per-second
  #---------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():    # Detect window close button or ESC key
    # Update
    #----------------------------------------------------------------------------------
    if IsKeyPressed(KEY_SPACE):
      if blendMode.ord >= (blendCountMax - 1): blendMode = BLEND_ALPHA
      else: blendMode = BlendMode(blendMode.ord + 1)
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    DrawTexture(bgTexture, screenWidth div 2 - bgTexture.width div 2, screenHeight div 2 - bgTexture.height div 2, WHITE)

    # Apply the blend mode and then draw the foreground texture
    BeginBlendMode(blendMode)
    DrawTexture(fgTexture, screenWidth div 2 - fgTexture.width div 2, screenHeight div 2 - fgTexture.height div 2, WHITE)
    EndBlendMode()

    # Draw the texts
    DrawText("Press SPACE to change blend modes.", 310, 350, 10, GRAY)

    case blendMode
    of BLEND_ALPHA: DrawText("Current: BLEND_ALPHA", (screenWidth div 2) - 60, 370, 10, GRAY)
    of BLEND_ADDITIVE: DrawText("Current: BLEND_ADDITIVE", (screenWidth div 2) - 60, 370, 10, GRAY)
    of BLEND_MULTIPLIED: DrawText("Current: BLEND_MULTIPLIED", (screenWidth div 2) - 60, 370, 10, GRAY)
    of BLEND_ADD_COLORS: DrawText("Current: BLEND_ADD_COLORS", (screenWidth div 2) - 60, 370, 10, GRAY)
    else: discard

    DrawText("(c) Cyberpunk Street Environment by Luis Zuno (@ansimuz)", screenWidth - 330, screenHeight - 20, 10, GRAY)

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  UnloadTexture(fgTexture) # Unload foreground texture
  UnloadTexture(bgTexture) # Unload background texture

  CloseWindow()            # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
