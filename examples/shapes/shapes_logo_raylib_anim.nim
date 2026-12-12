#[*******************************************************************************************
*
*   raylib [shapes] example - raylib logo animation
*
*   Example originally created with raylib 2.5, last time updated with raylib 4.0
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

#------------------------------------------------------------------------------------
# Program main entry point
#------------------------------------------------------------------------------------
proc run() =
  # Initialization
  #--------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  InitWindow(screenWidth, screenHeight, "raylib [shapes] example - raylib logo animation")

  var logoPositionX = screenWidth div 2 - 128
  var logoPositionY = screenHeight div 2 - 128

  var framesCounter = 0
  var lettersCount = 0

  var topSideRecWidth = 16
  var leftSideRecHeight = 16

  var bottomSideRecWidth = 16
  var rightSideRecHeight = 16

  var state = 0                  # Tracking animation states (State Machine)
  var alpha = 1.0'f32             # Useful for fading

  SetTargetFPS(60)               # Set our game to run at 60 frames-per-second
  #--------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():    # Detect window close button or ESC key
    # Update
    #----------------------------------------------------------------------------------
    if state == 0:                 # State 0: Small box blinking
      framesCounter += 1

      if framesCounter == 120:
        state = 1
        framesCounter = 0      # Reset counter... will be used later...
    elif state == 1:            # State 1: Top and left bars growing
      topSideRecWidth += 4
      leftSideRecHeight += 4

      if topSideRecWidth == 256: state = 2
    elif state == 2:            # State 2: Bottom and right bars growing
      bottomSideRecWidth += 4
      rightSideRecHeight += 4

      if bottomSideRecWidth == 256: state = 3
    elif state == 3:            # State 3: Letters appearing (one by one)
      framesCounter += 1

      if (framesCounter div 12) != 0:       # Every 12 frames, one more letter!
        lettersCount += 1
        framesCounter = 0

      if lettersCount >= 10:     # When all letters have appeared, just fade out everything
        alpha -= 0.02'f32

        if alpha <= 0.0'f32:
          alpha = 0.0'f32
          state = 4
    elif state == 4:            # State 4: Reset and Replay
      if IsKeyPressed(KEY_R):
        framesCounter = 0
        lettersCount = 0

        topSideRecWidth = 16
        leftSideRecHeight = 16

        bottomSideRecWidth = 16
        rightSideRecHeight = 16

        alpha = 1.0'f32
        state = 0          # Return to State 0
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    if state == 0:
      if ((framesCounter div 15) mod 2) != 0: DrawRectangle(logoPositionX, logoPositionY, 16, 16, BLACK)
    elif state == 1:
      DrawRectangle(logoPositionX, logoPositionY, topSideRecWidth, 16, BLACK)
      DrawRectangle(logoPositionX, logoPositionY, 16, leftSideRecHeight, BLACK)
    elif state == 2:
      DrawRectangle(logoPositionX, logoPositionY, topSideRecWidth, 16, BLACK)
      DrawRectangle(logoPositionX, logoPositionY, 16, leftSideRecHeight, BLACK)

      DrawRectangle(logoPositionX + 240, logoPositionY, 16, rightSideRecHeight, BLACK)
      DrawRectangle(logoPositionX, logoPositionY + 240, bottomSideRecWidth, 16, BLACK)
    elif state == 3:
      DrawRectangle(logoPositionX, logoPositionY, topSideRecWidth, 16, Fade(BLACK, alpha))
      DrawRectangle(logoPositionX, logoPositionY + 16, 16, leftSideRecHeight - 32, Fade(BLACK, alpha))

      DrawRectangle(logoPositionX + 240, logoPositionY + 16, 16, rightSideRecHeight - 32, Fade(BLACK, alpha))
      DrawRectangle(logoPositionX, logoPositionY + 240, bottomSideRecWidth, 16, Fade(BLACK, alpha))

      DrawRectangle(GetScreenWidth() div 2 - 112, GetScreenHeight() div 2 - 112, 224, 224, Fade(RAYWHITE, alpha))

      DrawText(TextSubtext("raylib", 0, lettersCount), GetScreenWidth() div 2 - 44, GetScreenHeight() div 2 + 48, 50, Fade(BLACK, alpha))
    elif state == 4:
      DrawText("[R] REPLAY", 340, 200, 20, GRAY)

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  CloseWindow()        # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
