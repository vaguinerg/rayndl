#[*******************************************************************************************
*
*   raylib [shapes] example - bouncing ball
*
*   Example originally created with raylib 2.5, last time updated with raylib 2.5
*
*   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
*   BSD-like license that allows static linking with closed source software
*
*   Copyright (c) 2013-2024 Ramon Santamaria (@raysan5)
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
  #---------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  SetConfigFlags(FLAG_MSAA_4X_HINT)
  InitWindow(screenWidth, screenHeight, "raylib [shapes] example - bouncing ball")

  var ballPosition = vec2(GetScreenWidth().float32 / 2.0'f32, GetScreenHeight().float32 / 2.0'f32)
  var ballSpeed = vec2(5.0'f32, 4.0'f32)
  var ballRadius = 20

  var pause = false
  var framesCounter = 0

  SetTargetFPS(60)               # Set our game to run at 60 frames-per-second
  #----------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():    # Detect window close button or ESC key
    # Update
    #-----------------------------------------------------
    if IsKeyPressed(KEY_SPACE): pause = not pause

    if not pause:
      ballPosition.x += ballSpeed.x
      ballPosition.y += ballSpeed.y

      # Check walls collision for bouncing
      if (ballPosition.x >= (GetScreenWidth() - ballRadius).float32) or (ballPosition.x <= ballRadius.float32): ballSpeed.x *= -1.0'f32
      if (ballPosition.y >= (GetScreenHeight() - ballRadius).float32) or (ballPosition.y <= ballRadius.float32): ballSpeed.y *= -1.0'f32
    else:
      framesCounter += 1
    #-----------------------------------------------------

    # Draw
    #-----------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    DrawCircleV(ballPosition, ballRadius.float32, MAROON)
    DrawText("PRESS SPACE to PAUSE BALL MOVEMENT", 10, GetScreenHeight() - 25, 20, LIGHTGRAY)

    # On pause, we draw a blinking message
    if pause and ((framesCounter div 30) mod 2) != 0: DrawText("PAUSED", 350, 200, 30, GRAY)

    DrawFPS(10, 10)

    EndDrawing()
    #-----------------------------------------------------

  # De-Initialization
  #---------------------------------------------------------
  CloseWindow()        # Close window and OpenGL context
  #----------------------------------------------------------

rayndlMain: run()
