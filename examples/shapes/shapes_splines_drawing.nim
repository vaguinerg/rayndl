#[*******************************************************************************************
*
*   raylib [shapes] example - splines drawing
*
*   Example originally created with raylib 5.0, last time updated with raylib 5.0
*
*   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
*   BSD-like license that allows static linking with closed source software
*
*   Copyright (c) 2023 Ramon Santamaria (@raysan5)
*
*   Translated to Nim/rayndl from the original raylib C example.
*
********************************************************************************************]#

import rayndl

import raygui     # Required for UI controls

const MAX_SPLINE_POINTS = 32

# Cubic Bezier spline control points
# NOTE: Every segment has two control points
type ControlPoint = object
  start: Vector2
  `end`: Vector2

# Spline types
type SplineType = enum
  SPLINE_LINEAR = 0      # Linear
  SPLINE_BASIS           # B-Spline
  SPLINE_CATMULLROM      # Catmull-Rom
  SPLINE_BEZIER          # Cubic Bezier

#------------------------------------------------------------------------------------
# Program main entry point
#------------------------------------------------------------------------------------
proc run() =
  # Initialization
  #--------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  SetConfigFlags(FLAG_MSAA_4X_HINT)
  InitWindow(screenWidth, screenHeight, "raylib [shapes] example - splines drawing")

  var points: array[MAX_SPLINE_POINTS, Vector2]
  points[0] = vec2(50.0'f32, 400.0'f32)
  points[1] = vec2(160.0'f32, 220.0'f32)
  points[2] = vec2(340.0'f32, 380.0'f32)
  points[3] = vec2(520.0'f32, 60.0'f32)
  points[4] = vec2(710.0'f32, 260.0'f32)

  # Array required for spline bezier-cubic,
  # including control points interleaved with start-end segment points
  var pointsInterleaved: array[3 * (MAX_SPLINE_POINTS - 1) + 1, Vector2]

  var pointCount = 5
  var selectedPoint = -1
  var focusedPoint = -1
  var selectedControlPoint: ptr Vector2 = nil
  var focusedControlPoint: ptr Vector2 = nil

  # Cubic Bezier control points initialization
  var control: array[MAX_SPLINE_POINTS - 1, ControlPoint]
  for i in 0 ..< pointCount - 1:
    control[i].start = vec2(points[i].x + 50, points[i].y)
    control[i].`end` = vec2(points[i + 1].x - 50, points[i + 1].y)

  # Spline config variables
  var splineThickness = 8.0'f32
  var splineTypeActive = SPLINE_LINEAR.ord # 0-Linear, 1-BSpline, 2-CatmullRom, 3-Bezier
  var splineTypeEditMode = false
  var splineHelpersActive = true

  SetTargetFPS(60)               # Set our game to run at 60 frames-per-second
  #--------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():    # Detect window close button or ESC key
    # Update
    #----------------------------------------------------------------------------------
    # Spline points creation logic (at the end of spline)
    if IsMouseButtonPressed(MOUSE_RIGHT_BUTTON) and (pointCount < MAX_SPLINE_POINTS):
      points[pointCount] = GetMousePosition()
      var i = pointCount - 1
      control[i].start = vec2(points[i].x + 50, points[i].y)
      control[i].`end` = vec2(points[i + 1].x - 50, points[i + 1].y)
      pointCount += 1

    # Spline point focus and selection logic
    for i in 0 ..< pointCount:
      if CheckCollisionPointCircle(GetMousePosition(), points[i], 8.0'f32):
        focusedPoint = i
        if IsMouseButtonDown(MOUSE_LEFT_BUTTON): selectedPoint = i
        break
      else:
        focusedPoint = -1

    # Spline point movement logic
    if selectedPoint >= 0:
      points[selectedPoint] = GetMousePosition()
      if IsMouseButtonReleased(MOUSE_LEFT_BUTTON): selectedPoint = -1

    # Cubic Bezier spline control points logic
    if (splineTypeActive == SPLINE_BEZIER.ord) and (focusedPoint == -1):
      # Spline control point focus and selection logic
      for i in 0 ..< pointCount - 1:
        if CheckCollisionPointCircle(GetMousePosition(), control[i].start, 6.0'f32):
          focusedControlPoint = addr control[i].start
          if IsMouseButtonDown(MOUSE_LEFT_BUTTON): selectedControlPoint = addr control[i].start
          break
        elif CheckCollisionPointCircle(GetMousePosition(), control[i].`end`, 6.0'f32):
          focusedControlPoint = addr control[i].`end`
          if IsMouseButtonDown(MOUSE_LEFT_BUTTON): selectedControlPoint = addr control[i].`end`
          break
        else:
          focusedControlPoint = nil

      # Spline control point movement logic
      if selectedControlPoint != nil:
        selectedControlPoint[] = GetMousePosition()
        if IsMouseButtonReleased(MOUSE_LEFT_BUTTON): selectedControlPoint = nil

    # Spline selection logic
    if IsKeyPressed(KEY_ONE): splineTypeActive = 0
    elif IsKeyPressed(KEY_TWO): splineTypeActive = 1
    elif IsKeyPressed(KEY_THREE): splineTypeActive = 2
    elif IsKeyPressed(KEY_FOUR): splineTypeActive = 3
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    if splineTypeActive == SPLINE_LINEAR.ord:
      # Draw spline: linear
      DrawSplineLinear(points.toOpenArray(0, pointCount - 1), splineThickness, RED)
    elif splineTypeActive == SPLINE_BASIS.ord:
      # Draw spline: basis
      DrawSplineBasis(points.toOpenArray(0, pointCount - 1), splineThickness, RED)  # Provide connected points array

      #[
      for i in 0 ..< (pointCount - 3):
        # Drawing individual segments, not considering thickness connection compensation
        DrawSplineSegmentBasis(points[i], points[i + 1], points[i + 2], points[i + 3], splineThickness, MAROON)
      ]#
    elif splineTypeActive == SPLINE_CATMULLROM.ord:
      # Draw spline: catmull-rom
      DrawSplineCatmullRom(points.toOpenArray(0, pointCount - 1), splineThickness, RED) # Provide connected points array

      #[
      for i in 0 ..< (pointCount - 3):
        # Drawing individual segments, not considering thickness connection compensation
        DrawSplineSegmentCatmullRom(points[i], points[i + 1], points[i + 2], points[i + 3], splineThickness, MAROON)
      ]#
    elif splineTypeActive == SPLINE_BEZIER.ord:
      # NOTE: Cubic-bezier spline requires the 2 control points of each segnment to be
      # provided interleaved with the start and end point of every segment
      for i in 0 ..< (pointCount - 1):
        pointsInterleaved[3 * i] = points[i]
        pointsInterleaved[3 * i + 1] = control[i].start
        pointsInterleaved[3 * i + 2] = control[i].`end`

      pointsInterleaved[3 * (pointCount - 1)] = points[pointCount - 1]

      # Draw spline: cubic-bezier (with control points)
      DrawSplineBezierCubic(pointsInterleaved.toOpenArray(0, 3 * (pointCount - 1)), splineThickness, RED)

      #[
      for i in countup(0, 3 * (pointCount - 1) - 1, 3):
        # Drawing individual segments, not considering thickness connection compensation
        DrawSplineSegmentBezierCubic(pointsInterleaved[i], pointsInterleaved[i + 1], pointsInterleaved[i + 2], pointsInterleaved[i + 3], splineThickness, MAROON)
      ]#

      # Draw spline control points
      for i in 0 ..< pointCount - 1:
        # Every cubic bezier point have two control points
        DrawCircleV(control[i].start, 6, GOLD)
        DrawCircleV(control[i].`end`, 6, GOLD)
        if focusedControlPoint == addr control[i].start: DrawCircleV(control[i].start, 8, GREEN)
        elif focusedControlPoint == addr control[i].`end`: DrawCircleV(control[i].`end`, 8, GREEN)
        DrawLineEx(points[i], control[i].start, 1.0'f32, LIGHTGRAY)
        DrawLineEx(points[i + 1], control[i].`end`, 1.0'f32, LIGHTGRAY)

        # Draw spline control lines
        DrawLineV(points[i], control[i].start, GRAY)
        #DrawLineV(control[i].start, control[i].end, LIGHTGRAY)
        DrawLineV(control[i].`end`, points[i + 1], GRAY)

    if splineHelpersActive:
      # Draw spline point helpers
      for i in 0 ..< pointCount:
        DrawCircleLinesV(points[i], if focusedPoint == i: 12.0'f32 else: 8.0'f32, if focusedPoint == i: BLUE else: DARKBLUE)
        if (splineTypeActive != SPLINE_LINEAR.ord) and
           (splineTypeActive != SPLINE_BEZIER.ord) and
           (i < pointCount - 1):
          DrawLineV(points[i], points[i + 1], GRAY)

        DrawText(TextFormat("[%.0f, %.0f]", points[i].x, points[i].y), points[i].x.int, points[i].y.int + 10, 10, BLACK)

    # Check all possible UI states that require controls lock
    if splineTypeEditMode: GuiLock()

    # Draw spline config
    GuiLabel(rect(12, 62, 140, 24), TextFormat("Spline thickness: %i", splineThickness.int))
    GuiSliderBar(rect(12, 60 + 24, 140, 16), "", "", splineThickness, 1.0'f32, 40.0'f32)

    GuiCheckBox(rect(12, 110, 20, 20), "Show point helpers", splineHelpersActive)

    GuiUnlock()

    GuiLabel(rect(12, 10, 140, 24), "Spline type:")
    if GuiDropdownBox(rect(12, 8 + 24, 140, 28), "LINEAR;BSPLINE;CATMULLROM;BEZIER", splineTypeActive, splineTypeEditMode) != 0: splineTypeEditMode = not splineTypeEditMode

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  CloseWindow()        # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
