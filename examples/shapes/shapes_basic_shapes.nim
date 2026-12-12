#[*******************************************************************************************
*
*   raylib [shapes] example - Draw basic shapes 2d (rectangle, circle, line...)
*
*   Example originally created with raylib 1.0, last time updated with raylib 4.2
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

  InitWindow(screenWidth, screenHeight, "raylib [shapes] example - basic shapes drawing")

  var rotation = 0.0'f32

  SetTargetFPS(60)               # Set our game to run at 60 frames-per-second
  #--------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():    # Detect window close button or ESC key
    # Update
    #----------------------------------------------------------------------------------
    rotation += 0.2'f32
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    DrawText("some basic shapes available on raylib", 20, 20, 20, DARKGRAY)

    # Circle shapes and lines
    DrawCircle(screenWidth div 5, 120, 35, DARKBLUE)
    DrawCircleGradient(screenWidth div 5, 220, 60, GREEN, SKYBLUE)
    DrawCircleLines(screenWidth div 5, 340, 80, DARKBLUE)

    # Rectangle shapes and lines
    DrawRectangle(screenWidth div 4 * 2 - 60, 100, 120, 60, RED)
    DrawRectangleGradientH(screenWidth div 4 * 2 - 90, 170, 180, 130, MAROON, GOLD)
    DrawRectangleLines(screenWidth div 4 * 2 - 40, 320, 80, 60, ORANGE)  # NOTE: Uses QUADS internally, not lines

    # Triangle shapes and lines
    DrawTriangle(vec2(screenWidth.float32 / 4.0'f32 * 3.0'f32, 80.0'f32),
                 vec2(screenWidth.float32 / 4.0'f32 * 3.0'f32 - 60.0'f32, 150.0'f32),
                 vec2(screenWidth.float32 / 4.0'f32 * 3.0'f32 + 60.0'f32, 150.0'f32), VIOLET)

    DrawTriangleLines(vec2(screenWidth.float32 / 4.0'f32 * 3.0'f32, 160.0'f32),
                      vec2(screenWidth.float32 / 4.0'f32 * 3.0'f32 - 20.0'f32, 230.0'f32),
                      vec2(screenWidth.float32 / 4.0'f32 * 3.0'f32 + 20.0'f32, 230.0'f32), DARKBLUE)

    # Polygon shapes and lines
    DrawPoly(vec2(screenWidth.float32 / 4.0'f32 * 3, 330), 6, 80, rotation, BROWN)
    DrawPolyLines(vec2(screenWidth.float32 / 4.0'f32 * 3, 330), 6, 90, rotation, BROWN)
    DrawPolyLinesEx(vec2(screenWidth.float32 / 4.0'f32 * 3, 330), 6, 85, rotation, 6, BEIGE)

    # NOTE: We draw all LINES based shapes together to optimize internal drawing,
    # this way, all LINES are rendered in a single draw pass
    DrawLine(18, 42, screenWidth - 18, 42, BLACK)

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  CloseWindow()        # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
