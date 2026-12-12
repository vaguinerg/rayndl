## shapes_rectangle_advanced — translated to Nim/rayndl from the original
## raylib C example (which carries no license header of its own; raylib
## examples are licensed under an unmodified zlib/libpng license,
## Copyright (c) 2013-2024 Ramon Santamaria (@raysan5)).
##
## NOTE: The original C code has two drawing paths: RL_QUADS (when
## SUPPORT_QUADS_DRAW_MODE is defined, referencing an undefined `texShapes`
## variable) and RL_TRIANGLES. This translation follows the RL_TRIANGLES
## path, which is the one that compiles in stock raylib 5.5.

import rayndl
import std/math

# Draw rectangle with rounded edges and horizontal gradient, with options to choose side of roundness
# Adapted from both `DrawRectangleRounded` and `DrawRectangleGradientH`
proc DrawRectangleRoundedGradientH(rec: Rectangle, roundnessLeft, roundnessRight: float32,
                                   segments: int, left, right: Color) =
  var roundnessLeft = roundnessLeft
  var roundnessRight = roundnessRight

  # Neither side is rounded
  if (roundnessLeft <= 0.0'f32 and roundnessRight <= 0.0'f32) or (rec.width < 1) or (rec.height < 1):
    DrawRectangleGradientEx(rec, left, left, right, right)
    return

  if roundnessLeft >= 1.0'f32: roundnessLeft = 1.0'f32
  if roundnessRight >= 1.0'f32: roundnessRight = 1.0'f32

  # Calculate corner radius both from right and left
  var recSize = if rec.width > rec.height: rec.height else: rec.width
  var radiusLeft = (recSize * roundnessLeft) / 2
  var radiusRight = (recSize * roundnessRight) / 2

  if radiusLeft <= 0.0'f32: radiusLeft = 0.0'f32
  if radiusRight <= 0.0'f32: radiusRight = 0.0'f32

  if radiusRight <= 0.0'f32 and radiusLeft <= 0.0'f32: return

  var stepLength = 90.0'f32 / segments.float32

  #[
  Diagram Copied here for reference, original at `DrawRectangleRounded` source code

        P0____________________P1
        /|                    |\
       /1|          2         |3\
   P7 /__|____________________|__\ P2
     |   |P8                P9|   |
     | 8 |          9         | 4 |
     | __|____________________|__ |
   P6 \  |P11              P10|  / P3
       \7|          6         |5/
        \|____________________|/
        P5                    P4
  ]#

  # Coordinates of the 12 points also apdated from `DrawRectangleRounded`
  let point: array[12, Vector2] = [
    # PO, P1, P2
    vec2(rec.x + radiusLeft, rec.y), vec2((rec.x + rec.width) - radiusRight, rec.y), vec2(rec.x + rec.width, rec.y + radiusRight),
    # P3, P4
    vec2(rec.x + rec.width, (rec.y + rec.height) - radiusRight), vec2((rec.x + rec.width) - radiusRight, rec.y + rec.height),
    # P5, P6, P7
    vec2(rec.x + radiusLeft, rec.y + rec.height), vec2(rec.x, (rec.y + rec.height) - radiusLeft), vec2(rec.x, rec.y + radiusLeft),
    # P8, P9
    vec2(rec.x + radiusLeft, rec.y + radiusLeft), vec2((rec.x + rec.width) - radiusRight, rec.y + radiusRight),
    # P10, P11
    vec2((rec.x + rec.width) - radiusRight, (rec.y + rec.height) - radiusRight), vec2(rec.x + radiusLeft, (rec.y + rec.height) - radiusLeft)]

  let centers: array[4, Vector2] = [point[8], point[9], point[10], point[11]]
  let angles: array[4, float32] = [180.0'f32, 270.0'f32, 0.0'f32, 90.0'f32]

  #
  # Here we use the `Diagram` to guide ourselves to which point receives what color.
  #
  # By choosing the color correctly associated with a pointe the gradient effect
  # will naturally come from OpenGL interpolation.
  # But this time instead of Quad, we think in triangles.
  #

  rlBegin(RL_TRIANGLES)

  # Draw all of the 4 corners: [1] Upper Left Corner, [3] Upper Right Corner, [5] Lower Right Corner, [7] Lower Left Corner
  for k in 0 ..< 4:
    var color: Color
    var radius: float32
    if k == 0: color = left; radius = radiusLeft      # [1] Upper Left Corner
    if k == 1: color = right; radius = radiusRight    # [3] Upper Right Corner
    if k == 2: color = right; radius = radiusRight    # [5] Lower Right Corner
    if k == 3: color = left; radius = radiusLeft      # [7] Lower Left Corner
    var angle = angles[k]
    let center = centers[k]
    for i in 0 ..< segments:
      rlColor4ub(color.r, color.g, color.b, color.a)
      rlVertex2f(center.x, center.y)
      rlVertex2f(center.x + cos(DEG2RAD * (angle + stepLength)) * radius, center.y + sin(DEG2RAD * (angle + stepLength)) * radius)
      rlVertex2f(center.x + cos(DEG2RAD * angle) * radius, center.y + sin(DEG2RAD * angle) * radius)
      angle += stepLength

  # [2] Upper Rectangle
  rlColor4ub(left.r, left.g, left.b, left.a)
  rlVertex2f(point[0].x, point[0].y)
  rlVertex2f(point[8].x, point[8].y)
  rlColor4ub(right.r, right.g, right.b, right.a)
  rlVertex2f(point[9].x, point[9].y)
  rlVertex2f(point[1].x, point[1].y)
  rlColor4ub(left.r, left.g, left.b, left.a)
  rlVertex2f(point[0].x, point[0].y)
  rlColor4ub(right.r, right.g, right.b, right.a)
  rlVertex2f(point[9].x, point[9].y)

  # [4] Right Rectangle
  rlColor4ub(right.r, right.g, right.b, right.a)
  rlVertex2f(point[9].x, point[9].y)
  rlVertex2f(point[10].x, point[10].y)
  rlVertex2f(point[3].x, point[3].y)
  rlVertex2f(point[2].x, point[2].y)
  rlVertex2f(point[9].x, point[9].y)
  rlVertex2f(point[3].x, point[3].y)

  # [6] Bottom Rectangle
  rlColor4ub(left.r, left.g, left.b, left.a)
  rlVertex2f(point[11].x, point[11].y)
  rlVertex2f(point[5].x, point[5].y)
  rlColor4ub(right.r, right.g, right.b, right.a)
  rlVertex2f(point[4].x, point[4].y)
  rlVertex2f(point[10].x, point[10].y)
  rlColor4ub(left.r, left.g, left.b, left.a)
  rlVertex2f(point[11].x, point[11].y)
  rlColor4ub(right.r, right.g, right.b, right.a)
  rlVertex2f(point[4].x, point[4].y)

  # [8] Left Rectangle
  rlColor4ub(left.r, left.g, left.b, left.a)
  rlVertex2f(point[7].x, point[7].y)
  rlVertex2f(point[6].x, point[6].y)
  rlVertex2f(point[11].x, point[11].y)
  rlVertex2f(point[8].x, point[8].y)
  rlVertex2f(point[7].x, point[7].y)
  rlVertex2f(point[11].x, point[11].y)

  # [9] Middle Rectangle
  rlColor4ub(left.r, left.g, left.b, left.a)
  rlVertex2f(point[8].x, point[8].y)
  rlVertex2f(point[11].x, point[11].y)
  rlColor4ub(right.r, right.g, right.b, right.a)
  rlVertex2f(point[10].x, point[10].y)
  rlVertex2f(point[9].x, point[9].y)
  rlColor4ub(left.r, left.g, left.b, left.a)
  rlVertex2f(point[8].x, point[8].y)
  rlColor4ub(right.r, right.g, right.b, right.a)
  rlVertex2f(point[10].x, point[10].y)

  rlEnd()

proc run() =
  # Initialization
  #--------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450
  InitWindow(screenWidth, screenHeight, "raylib [shapes] example - rectangle avanced")
  SetTargetFPS(60)
  #--------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():     # Detect window close button or ESC key
    # Update rectangle bounds
    #----------------------------------------------------------------------------------
    var width = GetScreenWidth().float32 / 2.0'f32
    var height = GetScreenHeight().float32 / 6.0'f32
    var rec = rect(
        GetScreenWidth().float32 / 2.0'f32 - width / 2,
        GetScreenHeight().float32 / 2.0'f32 - (5.0'f32) * (height / 2),
        width, height)
    #--------------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    BeginDrawing()
    ClearBackground(RAYWHITE)

    # Draw All Rectangles with different roundess  for each side and different gradients
    DrawRectangleRoundedGradientH(rec, 0.8'f32, 0.8'f32, 36, BLUE, RED)

    rec.y += rec.height + 1
    DrawRectangleRoundedGradientH(rec, 0.5'f32, 1.0'f32, 36, RED, PINK)

    rec.y += rec.height + 1
    DrawRectangleRoundedGradientH(rec, 1.0'f32, 0.5'f32, 36, RED, BLUE)

    rec.y += rec.height + 1
    DrawRectangleRoundedGradientH(rec, 0.0'f32, 1.0'f32, 36, BLUE, BLACK)

    rec.y += rec.height + 1
    DrawRectangleRoundedGradientH(rec, 1.0'f32, 0.0'f32, 36, BLUE, PINK)

    EndDrawing()
    #--------------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  CloseWindow()        # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
