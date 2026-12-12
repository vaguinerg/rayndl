#[/*******************************************************************************************
*
*   raylib [textures] example - Texture loading and drawing
*
*   Example originally created with raylib 1.0, last time updated with raylib 1.0
*
*   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
*   BSD-like license that allows static linking with closed source software
*
*   Copyright (c) 2014-2024 Ramon Santamaria (@raysan5)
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

  InitWindow(screenWidth, screenHeight, "raylib [textures] example - texture loading and drawing")

  # NOTE: Textures MUST be loaded after Window initialization (OpenGL context is required)
  var texture = LoadTexture("resources/raylib_logo.png")        # Texture loading

  SetTargetFPS(60)               # Set our game to run at 60 frames-per-second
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

    DrawText("this IS a texture!", 360, 370, 10, GRAY)

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  UnloadTexture(texture)       # Texture unloading

  CloseWindow()                # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
