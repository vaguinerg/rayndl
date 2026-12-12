#[*******************************************************************************************
*
*   raylib [shapes] example - easings box anim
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

import rayndl/reasings            # Required for easing functions

#------------------------------------------------------------------------------------
# Program main entry point
#------------------------------------------------------------------------------------
proc run() =
  # Initialization
  #--------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  InitWindow(screenWidth, screenHeight, "raylib [shapes] example - easings box anim")

  # Box variables to be animated with easings
  var rec = rect(GetScreenWidth().float32 / 2.0'f32, -100, 100, 100)
  var rotation = 0.0'f32
  var alpha = 1.0'f32

  var state = 0
  var framesCounter = 0

  SetTargetFPS(60)               # Set our game to run at 60 frames-per-second
  #--------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():    # Detect window close button or ESC key
    # Update
    #----------------------------------------------------------------------------------
    case state
    of 0:     # Move box down to center of screen
      framesCounter += 1

      # NOTE: Remember that 3rd parameter of easing function refers to
      # desired value variation, do not confuse it with expected final value!
      rec.y = EaseElasticOut(framesCounter.float32, -100, GetScreenHeight().float32 / 2.0'f32 + 100, 120)

      if framesCounter >= 120:
        framesCounter = 0
        state = 1
    of 1:     # Scale box to an horizontal bar
      framesCounter += 1
      rec.height = EaseBounceOut(framesCounter.float32, 100, -90, 120)
      rec.width = EaseBounceOut(framesCounter.float32, 100, GetScreenWidth().float32, 120)

      if framesCounter >= 120:
        framesCounter = 0
        state = 2
    of 2:     # Rotate horizontal bar rectangle
      framesCounter += 1
      rotation = EaseQuadOut(framesCounter.float32, 0.0'f32, 270.0'f32, 240)

      if framesCounter >= 240:
        framesCounter = 0
        state = 3
    of 3:     # Increase bar size to fill all screen
      framesCounter += 1
      rec.height = EaseCircOut(framesCounter.float32, 10, GetScreenWidth().float32, 120)

      if framesCounter >= 120:
        framesCounter = 0
        state = 4
    of 4:     # Fade out animation
      framesCounter += 1
      alpha = EaseSineOut(framesCounter.float32, 1.0'f32, -1.0'f32, 160)

      if framesCounter >= 160:
        framesCounter = 0
        state = 5
    else:
      discard

    # Reset animation at any moment
    if IsKeyPressed(KEY_SPACE):
      rec = rect(GetScreenWidth().float32 / 2.0'f32, -100, 100, 100)
      rotation = 0.0'f32
      alpha = 1.0'f32
      state = 0
      framesCounter = 0
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    DrawRectanglePro(rec, vec2(rec.width / 2, rec.height / 2), rotation, Fade(BLACK, alpha))

    DrawText("PRESS [SPACE] TO RESET BOX ANIMATION!", 10, GetScreenHeight() - 25, 20, LIGHTGRAY)

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  CloseWindow()        # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
