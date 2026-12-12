#[*******************************************************************************************
*
*   raylib [shapes] example - Colors palette
*
*   Example originally created with raylib 1.0, last time updated with raylib 2.5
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

const MAX_COLORS_COUNT = 21          # Number of colors available

#------------------------------------------------------------------------------------
# Program main entry point
#------------------------------------------------------------------------------------
proc run() =
  # Initialization
  #--------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  InitWindow(screenWidth, screenHeight, "raylib [shapes] example - colors palette")

  var colors: array[MAX_COLORS_COUNT, Color] = [
      DARKGRAY, MAROON, ORANGE, DARKGREEN, DARKBLUE, DARKPURPLE, DARKBROWN,
      GRAY, RED, GOLD, LIME, BLUE, VIOLET, BROWN, LIGHTGRAY, PINK, YELLOW,
      GREEN, SKYBLUE, PURPLE, BEIGE]

  const colorNames: array[MAX_COLORS_COUNT, string] = [
      "DARKGRAY", "MAROON", "ORANGE", "DARKGREEN", "DARKBLUE", "DARKPURPLE",
      "DARKBROWN", "GRAY", "RED", "GOLD", "LIME", "BLUE", "VIOLET", "BROWN",
      "LIGHTGRAY", "PINK", "YELLOW", "GREEN", "SKYBLUE", "PURPLE", "BEIGE"]

  var colorsRecs: array[MAX_COLORS_COUNT, Rectangle]     # Rectangles array

  # Fills colorsRecs data (for every rectangle)
  for i in 0 ..< MAX_COLORS_COUNT:
    colorsRecs[i].x = 20.0'f32 + 100.0'f32 * (i mod 7).float32 + 10.0'f32 * (i mod 7).float32
    colorsRecs[i].y = 80.0'f32 + 100.0'f32 * (i div 7).float32 + 10.0'f32 * (i div 7).float32
    colorsRecs[i].width = 100.0'f32
    colorsRecs[i].height = 100.0'f32

  var colorState: array[MAX_COLORS_COUNT, int]           # Color state: 0-DEFAULT, 1-MOUSE_HOVER

  var mousePoint = vec2(0.0'f32, 0.0'f32)

  SetTargetFPS(60)               # Set our game to run at 60 frames-per-second
  #--------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():    # Detect window close button or ESC key
    # Update
    #----------------------------------------------------------------------------------
    mousePoint = GetMousePosition()

    for i in 0 ..< MAX_COLORS_COUNT:
      if CheckCollisionPointRec(mousePoint, colorsRecs[i]): colorState[i] = 1
      else: colorState[i] = 0
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    DrawText("raylib colors palette", 28, 42, 20, BLACK)
    DrawText("press SPACE to see all colors", GetScreenWidth() - 180, GetScreenHeight() - 40, 10, GRAY)

    for i in 0 ..< MAX_COLORS_COUNT:    # Draw all rectangles
      DrawRectangleRec(colorsRecs[i], Fade(colors[i], if colorState[i] != 0: 0.6'f32 else: 1.0'f32))

      if IsKeyDown(KEY_SPACE) or colorState[i] != 0:
        DrawRectangle(colorsRecs[i].x.int, (colorsRecs[i].y + colorsRecs[i].height - 26).int, colorsRecs[i].width.int, 20, BLACK)
        DrawRectangleLinesEx(colorsRecs[i], 6, Fade(BLACK, 0.3'f32))
        DrawText(colorNames[i], (colorsRecs[i].x + colorsRecs[i].width - MeasureText(colorNames[i], 10).float32 - 12).int,
            (colorsRecs[i].y + colorsRecs[i].height - 20).int, 10, colors[i])

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  CloseWindow()                # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
