#[*******************************************************************************************
*
*   raylib [shapes] example - easings ball anim
*
*   Example originally created with raylib 2.5, last time updated with raylib 2.5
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

import rayndl/reasings                # Required for easing functions

#------------------------------------------------------------------------------------
# Program main entry point
#------------------------------------------------------------------------------------
proc run() =
  # Initialization
  #--------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  InitWindow(screenWidth, screenHeight, "raylib [shapes] example - easings ball anim")

  # Ball variable value to be animated with easings
  var ballPositionX = -100
  var ballRadius = 20
  var ballAlpha = 0.0'f32

  var state = 0
  var framesCounter = 0

  SetTargetFPS(60)               # Set our game to run at 60 frames-per-second
  #--------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():    # Detect window close button or ESC key
    # Update
    #----------------------------------------------------------------------------------
    if state == 0:             # Move ball position X with easing
      framesCounter += 1
      ballPositionX = EaseElasticOut(framesCounter.float32, -100, screenWidth.float32 / 2.0'f32 + 100, 120).int

      if framesCounter >= 120:
        framesCounter = 0
        state = 1
    elif state == 1:        # Increase ball radius with easing
      framesCounter += 1
      ballRadius = EaseElasticIn(framesCounter.float32, 20, 500, 200).int

      if framesCounter >= 200:
        framesCounter = 0
        state = 2
    elif state == 2:        # Change ball alpha with easing (background color blending)
      framesCounter += 1
      ballAlpha = EaseCubicOut(framesCounter.float32, 0.0'f32, 1.0'f32, 200)

      if framesCounter >= 200:
        framesCounter = 0
        state = 3
    elif state == 3:        # Reset state to play again
      if IsKeyPressed(KEY_ENTER):
        # Reset required variables to play again
        ballPositionX = -100
        ballRadius = 20
        ballAlpha = 0.0'f32
        state = 0

    if IsKeyPressed(KEY_R): framesCounter = 0
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    if state >= 2: DrawRectangle(0, 0, screenWidth, screenHeight, GREEN)
    DrawCircle(ballPositionX, 200, ballRadius.float32, Fade(RED, 1.0'f32 - ballAlpha))

    if state == 3: DrawText("PRESS [ENTER] TO PLAY AGAIN!", 240, 200, 20, BLACK)

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  CloseWindow()        # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
