#[/*******************************************************************************************
*
*   raylib [textures] example - Background scrolling
*
*   Example originally created with raylib 2.0, last time updated with raylib 2.5
*
*   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
*   BSD-like license that allows static linking with closed source software
*
*   Copyright (c) 2019-2024 Ramon Santamaria (@raysan5)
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

  InitWindow(screenWidth, screenHeight, "raylib [textures] example - background scrolling")

  # NOTE: Be careful, background width must be equal or bigger than screen width
  # if not, texture should be draw more than two times for scrolling effect
  var background = LoadTexture("resources/cyberpunk_street_background.png")
  var midground = LoadTexture("resources/cyberpunk_street_midground.png")
  var foreground = LoadTexture("resources/cyberpunk_street_foreground.png")

  var scrollingBack = 0.0'f32
  var scrollingMid = 0.0'f32
  var scrollingFore = 0.0'f32

  SetTargetFPS(60)               # Set our game to run at 60 frames-per-second
  #--------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():    # Detect window close button or ESC key
    # Update
    #----------------------------------------------------------------------------------
    scrollingBack -= 0.1'f32
    scrollingMid -= 0.5'f32
    scrollingFore -= 1.0'f32

    # NOTE: Texture is scaled twice its size, so it sould be considered on scrolling
    if scrollingBack <= float32(-background.width * 2): scrollingBack = 0
    if scrollingMid <= float32(-midground.width * 2): scrollingMid = 0
    if scrollingFore <= float32(-foreground.width * 2): scrollingFore = 0
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(GetColor(0x052c46ff'u32))

    # Draw background image twice
    # NOTE: Texture is scaled twice its size
    DrawTextureEx(background, vec2(scrollingBack, 20), 0.0'f32, 2.0'f32, WHITE)
    DrawTextureEx(background, vec2(float32(background.width * 2) + scrollingBack, 20), 0.0'f32, 2.0'f32, WHITE)

    # Draw midground image twice
    DrawTextureEx(midground, vec2(scrollingMid, 20), 0.0'f32, 2.0'f32, WHITE)
    DrawTextureEx(midground, vec2(float32(midground.width * 2) + scrollingMid, 20), 0.0'f32, 2.0'f32, WHITE)

    # Draw foreground image twice
    DrawTextureEx(foreground, vec2(scrollingFore, 70), 0.0'f32, 2.0'f32, WHITE)
    DrawTextureEx(foreground, vec2(float32(foreground.width * 2) + scrollingFore, 70), 0.0'f32, 2.0'f32, WHITE)

    DrawText("BACKGROUND SCROLLING & PARALLAX", 10, 10, 20, RED)
    DrawText("(c) Cyberpunk Street Environment by Luis Zuno (@ansimuz)", screenWidth - 330, screenHeight - 20, 10, RAYWHITE)

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  UnloadTexture(background)  # Unload background texture
  UnloadTexture(midground)   # Unload midground texture
  UnloadTexture(foreground)  # Unload foreground texture

  CloseWindow()              # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
