#[/*******************************************************************************************
*
*   raylib [textures] example - Image Rotation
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

const NUM_TEXTURES = 3

#------------------------------------------------------------------------------------
# Program main entry point
#------------------------------------------------------------------------------------
proc run() =
  # Initialization
  #--------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  InitWindow(screenWidth, screenHeight, "raylib [textures] example - texture rotation")

  # NOTE: Textures MUST be loaded after Window initialization (OpenGL context is required)
  var image45 = LoadImage("resources/raylib_logo.png")
  var image90 = LoadImage("resources/raylib_logo.png")
  var imageNeg90 = LoadImage("resources/raylib_logo.png")

  ImageRotate(image45, 45)
  ImageRotate(image90, 90)
  ImageRotate(imageNeg90, -90)

  var textures: array[NUM_TEXTURES, Texture2D]

  textures[0] = LoadTextureFromImage(image45)
  textures[1] = LoadTextureFromImage(image90)
  textures[2] = LoadTextureFromImage(imageNeg90)

  var currentTexture = 0

  SetTargetFPS(60)               # Set our game to run at 60 frames-per-second
  #---------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():    # Detect window close button or ESC key
    # Update
    #----------------------------------------------------------------------------------
    if IsMouseButtonPressed(MOUSE_BUTTON_LEFT) or IsKeyPressed(KEY_RIGHT):
      currentTexture = (currentTexture + 1) mod NUM_TEXTURES # Cycle between the textures
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    DrawTexture(textures[currentTexture], screenWidth div 2 - textures[currentTexture].width div 2, screenHeight div 2 - textures[currentTexture].height div 2, WHITE)

    DrawText("Press LEFT MOUSE BUTTON to rotate the image clockwise", 250, 420, 10, DARKGRAY)

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  for i in 0 ..< NUM_TEXTURES: UnloadTexture(textures[i])

  CloseWindow()                # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
