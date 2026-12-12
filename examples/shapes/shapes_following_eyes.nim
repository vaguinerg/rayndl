#[*******************************************************************************************
*
*   raylib [shapes] example - following eyes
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

import std/math       # Required for: arctan2()

#------------------------------------------------------------------------------------
# Program main entry point
#------------------------------------------------------------------------------------
proc run() =
  # Initialization
  #--------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  InitWindow(screenWidth, screenHeight, "raylib [shapes] example - following eyes")

  var scleraLeftPosition = vec2(GetScreenWidth().float32 / 2.0'f32 - 100.0'f32, GetScreenHeight().float32 / 2.0'f32)
  var scleraRightPosition = vec2(GetScreenWidth().float32 / 2.0'f32 + 100.0'f32, GetScreenHeight().float32 / 2.0'f32)
  var scleraRadius = 80.0'f32

  var irisLeftPosition = vec2(GetScreenWidth().float32 / 2.0'f32 - 100.0'f32, GetScreenHeight().float32 / 2.0'f32)
  var irisRightPosition = vec2(GetScreenWidth().float32 / 2.0'f32 + 100.0'f32, GetScreenHeight().float32 / 2.0'f32)
  var irisRadius = 24.0'f32

  var angle = 0.0'f32
  var dx = 0.0'f32
  var dy = 0.0'f32
  var dxx = 0.0'f32
  var dyy = 0.0'f32

  SetTargetFPS(60)               # Set our game to run at 60 frames-per-second
  #--------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():    # Detect window close button or ESC key
    # Update
    #----------------------------------------------------------------------------------
    irisLeftPosition = GetMousePosition()
    irisRightPosition = GetMousePosition()

    # Check not inside the left eye sclera
    if not CheckCollisionPointCircle(irisLeftPosition, scleraLeftPosition, scleraRadius - irisRadius):
      dx = irisLeftPosition.x - scleraLeftPosition.x
      dy = irisLeftPosition.y - scleraLeftPosition.y

      angle = arctan2(dy, dx)

      dxx = (scleraRadius - irisRadius) * cos(angle)
      dyy = (scleraRadius - irisRadius) * sin(angle)

      irisLeftPosition.x = scleraLeftPosition.x + dxx
      irisLeftPosition.y = scleraLeftPosition.y + dyy

    # Check not inside the right eye sclera
    if not CheckCollisionPointCircle(irisRightPosition, scleraRightPosition, scleraRadius - irisRadius):
      dx = irisRightPosition.x - scleraRightPosition.x
      dy = irisRightPosition.y - scleraRightPosition.y

      angle = arctan2(dy, dx)

      dxx = (scleraRadius - irisRadius) * cos(angle)
      dyy = (scleraRadius - irisRadius) * sin(angle)

      irisRightPosition.x = scleraRightPosition.x + dxx
      irisRightPosition.y = scleraRightPosition.y + dyy
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    DrawCircleV(scleraLeftPosition, scleraRadius, LIGHTGRAY)
    DrawCircleV(irisLeftPosition, irisRadius, BROWN)
    DrawCircleV(irisLeftPosition, 10, BLACK)

    DrawCircleV(scleraRightPosition, scleraRadius, LIGHTGRAY)
    DrawCircleV(irisRightPosition, irisRadius, DARKGREEN)
    DrawCircleV(irisRightPosition, 10, BLACK)

    DrawFPS(10, 10)

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  CloseWindow()        # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
