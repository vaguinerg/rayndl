#[/*******************************************************************************************
*
*   raylib [textures] example - Image loading and texture creation
*
*   NOTE: Images are loaded in CPU memory (RAM); textures are loaded in GPU memory (VRAM)
*
*   Example originally created with raylib 1.3, last time updated with raylib 1.3
*
*   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
*   BSD-like license that allows static linking with closed source software
*
*   Copyright (c) 2015-2024 Ramon Santamaria (@raysan5)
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

  InitWindow(screenWidth, screenHeight, "raylib [textures] example - image loading")

  # NOTE: Textures MUST be loaded after Window initialization (OpenGL context is required)

  var image = LoadImage("resources/raylib_logo.png")     # Loaded in CPU memory (RAM)
  var texture = LoadTextureFromImage(image)          # Image converted to texture, GPU memory (VRAM)
  UnloadImage(image)   # Once image has been converted to texture and uploaded to VRAM, it can be unloaded from RAM

  SetTargetFPS(60)     # Set our game to run at 60 frames-per-second
  #---------------------------------------------------------------------------------------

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

    DrawTexture(texture, screenWidth div 2 - texture.width div 2, screenHeight div 2 - texture.height div 2, WHITE)

    DrawText("this IS a texture loaded from an image!", 300, 370, 10, GRAY)

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  UnloadTexture(texture)       # Texture unloading

  CloseWindow()                # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
