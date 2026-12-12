#[*******************************************************************************************
*
*   raylib [shapes] example - easings rectangle array
*
*   NOTE: This example requires 'easings.h' library, provided on raylib/src. Just copy
*   the library to same directory as example or make sure it's available on include path.
*
*   Example originally created with raylib 2.0, last time updated with raylib 2.5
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

const RECS_WIDTH = 50
const RECS_HEIGHT = 50

const MAX_RECS_X = 800 div RECS_WIDTH
const MAX_RECS_Y = 450 div RECS_HEIGHT

const PLAY_TIME_IN_FRAMES = 240                 # At 60 fps = 4 seconds

#------------------------------------------------------------------------------------
# Program main entry point
#------------------------------------------------------------------------------------
proc run() =
  # Initialization
  #--------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  InitWindow(screenWidth, screenHeight, "raylib [shapes] example - easings rectangle array")

  var recs: array[MAX_RECS_X * MAX_RECS_Y, Rectangle]

  for y in 0 ..< MAX_RECS_Y:
    for x in 0 ..< MAX_RECS_X:
      recs[y * MAX_RECS_X + x].x = RECS_WIDTH.float32 / 2.0'f32 + RECS_WIDTH.float32 * x.float32
      recs[y * MAX_RECS_X + x].y = RECS_HEIGHT.float32 / 2.0'f32 + RECS_HEIGHT.float32 * y.float32
      recs[y * MAX_RECS_X + x].width = RECS_WIDTH.float32
      recs[y * MAX_RECS_X + x].height = RECS_HEIGHT.float32

  var rotation = 0.0'f32
  var framesCounter = 0
  var state = 0                  # Rectangles animation state: 0-Playing, 1-Finished

  SetTargetFPS(60)               # Set our game to run at 60 frames-per-second
  #--------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():    # Detect window close button or ESC key
    # Update
    #----------------------------------------------------------------------------------
    if state == 0:
      framesCounter += 1

      for i in 0 ..< MAX_RECS_X * MAX_RECS_Y:
        recs[i].height = EaseCircOut(framesCounter.float32, RECS_HEIGHT.float32, -RECS_HEIGHT.float32, PLAY_TIME_IN_FRAMES.float32)
        recs[i].width = EaseCircOut(framesCounter.float32, RECS_WIDTH.float32, -RECS_WIDTH.float32, PLAY_TIME_IN_FRAMES.float32)

        if recs[i].height < 0: recs[i].height = 0
        if recs[i].width < 0: recs[i].width = 0

        if (recs[i].height == 0) and (recs[i].width == 0): state = 1   # Finish playing

        rotation = EaseLinearIn(framesCounter.float32, 0.0'f32, 360.0'f32, PLAY_TIME_IN_FRAMES.float32)
    elif (state == 1) and IsKeyPressed(KEY_SPACE):
      # When animation has finished, press space to restart
      framesCounter = 0

      for i in 0 ..< MAX_RECS_X * MAX_RECS_Y:
        recs[i].height = RECS_HEIGHT.float32
        recs[i].width = RECS_WIDTH.float32

      state = 0
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    if state == 0:
      for i in 0 ..< MAX_RECS_X * MAX_RECS_Y:
        DrawRectanglePro(recs[i], vec2(recs[i].width / 2, recs[i].height / 2), rotation, RED)
    elif state == 1:
      DrawText("PRESS [SPACE] TO PLAY AGAIN!", 240, 200, 20, GRAY)

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  CloseWindow()        # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
