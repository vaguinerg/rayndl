## *******************************************************************************************
## *
## *   raylib [shapes] example - Vector Angle
## *
## *   Example originally created with raylib 1.0, last time updated with raylib 4.6
## *
## *   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
## *   BSD-like license that allows static linking with closed source software
## *
## *   Copyright (c) 2023 Ramon Santamaria (@raysan5)
## *
## *   Translated to Nim/rayndl from raylib 5.5 examples/others/raymath_vector_angle.c
## *
## ********************************************************************************************

import rayndl   # raymath functions (Vector2Angle, Vector2LineAngle, ...) included

# ------------------------------------------------------------------------------------
# Program main entry point
# ------------------------------------------------------------------------------------
proc run() =
  # Initialization
  # --------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  InitWindow(screenWidth, screenHeight, "raylib [math] example - vector angle")

  let v0 = vec2((screenWidth div 2).float32, (screenHeight div 2).float32)
  var v1 = Vector2Add(v0, vec2(100.0'f32, 80.0'f32))
  var v2 = vec2(0, 0)             # Updated with mouse position

  var angle = 0.0'f32             # Angle in degrees
  var angleMode = 0               # 0-Vector2Angle(), 1-Vector2LineAngle()

  SetTargetFPS(60)                # Set our game to run at 60 frames-per-second
  # --------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():    # Detect window close button or ESC key
    # Update
    # ----------------------------------------------------------------------------------
    var startangle = 0.0'f32

    if angleMode == 0: startangle = -Vector2LineAngle(v0, v1) * RAD2DEG
    if angleMode == 1: startangle = 0.0'f32

    v2 = GetMousePosition()

    if IsKeyPressed(KEY_SPACE): angleMode = if angleMode == 0: 1 else: 0

    if angleMode == 0 and IsMouseButtonDown(MOUSE_BUTTON_RIGHT):
      v1 = GetMousePosition()

    if angleMode == 0:
      # Calculate angle between two vectors, considering a common origin (v0)
      let v1Normal = Vector2Normalize(Vector2Subtract(v1, v0))
      let v2Normal = Vector2Normalize(Vector2Subtract(v2, v0))

      angle = Vector2Angle(v1Normal, v2Normal) * RAD2DEG
    elif angleMode == 1:
      # Calculate angle defined by a two vectors line, in reference to horizontal line
      angle = Vector2LineAngle(v0, v2) * RAD2DEG
    # ----------------------------------------------------------------------------------

    # Draw
    # ----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    if angleMode == 0:
      DrawText("MODE 0: Angle between V1 and V2", 10, 10, 20, BLACK)
      DrawText("Right Click to Move V2", 10, 30, 20, DARKGRAY)

      DrawLineEx(v0, v1, 2.0'f32, BLACK)
      DrawLineEx(v0, v2, 2.0'f32, RED)

      DrawCircleSector(v0, 40.0'f32, startangle, startangle + angle, 32,
                       Fade(GREEN, 0.6'f32))
    elif angleMode == 1:
      DrawText("MODE 1: Angle formed by line V1 to V2", 10, 10, 20, BLACK)

      DrawLine(0, screenHeight div 2, screenWidth, screenHeight div 2,
               LIGHTGRAY)
      DrawLineEx(v0, v2, 2.0'f32, RED)

      DrawCircleSector(v0, 40.0'f32, startangle, startangle - angle, 32,
                       Fade(GREEN, 0.6'f32))

    DrawText("v0", int(v0.x), int(v0.y), 10, DARKGRAY)

    # If the line from v0 to v1 would overlap the text, move it's position up 10
    if angleMode == 0 and Vector2Subtract(v0, v1).y > 0.0'f32:
      DrawText("v1", int(v1.x), int(v1.y - 10.0'f32), 10, DARKGRAY)
    if angleMode == 0 and Vector2Subtract(v0, v1).y < 0.0'f32:
      DrawText("v1", int(v1.x), int(v1.y), 10, DARKGRAY)

    # If angle mode 1, use v1 to emphasize the horizontal line
    if angleMode == 1: DrawText("v1", int(v0.x + 40.0'f32), int(v0.y), 10,
                                DARKGRAY)

    # position adjusted by -10 so it isn't hidden by cursor
    DrawText("v2", int(v2.x - 10.0'f32), int(v2.y - 10.0'f32), 10, DARKGRAY)

    DrawText("Press SPACE to change MODE", 460, 10, 20, DARKGRAY)
    DrawText(TextFormat("ANGLE: %2.2f", angle), 10, 70, 20, LIME)

    EndDrawing()
    # ----------------------------------------------------------------------------------

  # De-Initialization
  # --------------------------------------------------------------------------------------
  CloseWindow()        # Close window and OpenGL context
  # --------------------------------------------------------------------------------------

rayndlMain: run()
