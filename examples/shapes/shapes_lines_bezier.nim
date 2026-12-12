#[*******************************************************************************************
*
*   raylib [shapes] example - Cubic-bezier lines
*
*   Example originally created with raylib 1.7, last time updated with raylib 1.7
*
*   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
*   BSD-like license that allows static linking with closed source software
*
*   Copyright (c) 2017-2024 Ramon Santamaria (@raysan5)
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

  SetConfigFlags(FLAG_MSAA_4X_HINT)
  InitWindow(screenWidth, screenHeight, "raylib [shapes] example - cubic-bezier lines")

  var startPoint = vec2(30, 30)
  var endPoint = vec2(screenWidth.float32 - 30, screenHeight.float32 - 30)
  var moveStartPoint = false
  var moveEndPoint = false

  SetTargetFPS(60)               # Set our game to run at 60 frames-per-second
  #--------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():    # Detect window close button or ESC key
    # Update
    #----------------------------------------------------------------------------------
    var mouse = GetMousePosition()

    if CheckCollisionPointCircle(mouse, startPoint, 10.0'f32) and IsMouseButtonDown(MOUSE_BUTTON_LEFT): moveStartPoint = true
    elif CheckCollisionPointCircle(mouse, endPoint, 10.0'f32) and IsMouseButtonDown(MOUSE_BUTTON_LEFT): moveEndPoint = true

    if moveStartPoint:
      startPoint = mouse
      if IsMouseButtonReleased(MOUSE_BUTTON_LEFT): moveStartPoint = false

    if moveEndPoint:
      endPoint = mouse
      if IsMouseButtonReleased(MOUSE_BUTTON_LEFT): moveEndPoint = false
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    DrawText("MOVE START-END POINTS WITH MOUSE", 15, 20, 20, GRAY)

    # Draw line Cubic Bezier, in-out interpolation (easing), no control points
    DrawLineBezier(startPoint, endPoint, 4.0'f32, BLUE)

    # Draw start-end spline circles with some details
    DrawCircleV(startPoint, if CheckCollisionPointCircle(mouse, startPoint, 10.0'f32): 14.0'f32 else: 8.0'f32, if moveStartPoint: RED else: BLUE)
    DrawCircleV(endPoint, if CheckCollisionPointCircle(mouse, endPoint, 10.0'f32): 14.0'f32 else: 8.0'f32, if moveEndPoint: RED else: BLUE)

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  CloseWindow()        # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
