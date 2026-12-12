#[/*******************************************************************************************
*
*   raylib [textures] example - Draw a texture along a segmented curve
*
*   Example originally created with raylib 4.5, last time updated with raylib 4.5
*
*   Example contributed by Jeffery Myers and reviewed by Ramon Santamaria (@raysan5)
*
*   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
*   BSD-like license that allows static linking with closed source software
*
*   Copyright (c) 2022-2024 Jeffery Myers and Ramon Santamaria (@raysan5)
*
********************************************************************************************/]#

import rayndl

import std/math           # Required for: pow()

#----------------------------------------------------------------------------------
# Global Variables Definition
#----------------------------------------------------------------------------------
var texRoad: Texture

var showCurve = false

var curveWidth = 50.0'f32
var curveSegments = 24

var curveStartPosition = vec2(0, 0)
var curveStartPositionTangent = vec2(0, 0)

var curveEndPosition = vec2(0, 0)
var curveEndPositionTangent = vec2(0, 0)

var curveSelectedPoint: ptr Vector2 = nil

#----------------------------------------------------------------------------------
# Module Functions Declaration
#----------------------------------------------------------------------------------
proc DrawTexturedCurve()

#------------------------------------------------------------------------------------
# Program main entry point
#------------------------------------------------------------------------------------
proc run() =
  # Initialization
  #--------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  SetConfigFlags(FLAG_VSYNC_HINT.ord.uint32 or FLAG_MSAA_4X_HINT.ord.uint32)
  InitWindow(screenWidth, screenHeight, "raylib [textures] examples - textured curve")

  # Load the road texture
  texRoad = LoadTexture("resources/road.png")
  SetTextureFilter(texRoad, TEXTURE_FILTER_BILINEAR)

  # Setup the curve
  curveStartPosition = vec2(80, 100)
  curveStartPositionTangent = vec2(100, 300)

  curveEndPosition = vec2(700, 350)
  curveEndPositionTangent = vec2(600, 100)

  SetTargetFPS(60)               # Set our game to run at 60 frames-per-second
  #--------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():    # Detect window close button or ESC key
    # Update
    #----------------------------------------------------------------------------------
    # Curve config options
    if IsKeyPressed(KEY_SPACE): showCurve = not showCurve
    if IsKeyPressed(KEY_EQUAL): curveWidth += 2
    if IsKeyPressed(KEY_MINUS): curveWidth -= 2
    if curveWidth < 2: curveWidth = 2

    # Update segments
    if IsKeyPressed(KEY_LEFT): curveSegments -= 2
    if IsKeyPressed(KEY_RIGHT): curveSegments += 2

    if curveSegments < 2: curveSegments = 2

    # Update curve logic
    # If the mouse is not down, we are not editing the curve so clear the selection
    if not IsMouseButtonDown(MOUSE_LEFT_BUTTON): curveSelectedPoint = nil

    # If a point was selected, move it
    if curveSelectedPoint != nil:
      curveSelectedPoint[] = Vector2Add(curveSelectedPoint[], GetMouseDelta())

    # The mouse is down, and nothing was selected, so see if anything was picked
    var mouse = GetMousePosition()
    if CheckCollisionPointCircle(mouse, curveStartPosition, 6): curveSelectedPoint = addr curveStartPosition
    elif CheckCollisionPointCircle(mouse, curveStartPositionTangent, 6): curveSelectedPoint = addr curveStartPositionTangent
    elif CheckCollisionPointCircle(mouse, curveEndPosition, 6): curveSelectedPoint = addr curveEndPosition
    elif CheckCollisionPointCircle(mouse, curveEndPositionTangent, 6): curveSelectedPoint = addr curveEndPositionTangent
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    DrawTexturedCurve()    # Draw a textured Spline Cubic Bezier

    # Draw spline for reference
    if showCurve: DrawSplineSegmentBezierCubic(curveStartPosition, curveEndPosition, curveStartPositionTangent, curveEndPositionTangent, 2, BLUE)

    # Draw the various control points and highlight where the mouse is
    DrawLineV(curveStartPosition, curveStartPositionTangent, SKYBLUE)
    DrawLineV(curveStartPositionTangent, curveEndPositionTangent, Fade(LIGHTGRAY, 0.4'f32))
    DrawLineV(curveEndPosition, curveEndPositionTangent, PURPLE)

    if CheckCollisionPointCircle(mouse, curveStartPosition, 6): DrawCircleV(curveStartPosition, 7, YELLOW)
    DrawCircleV(curveStartPosition, 5, RED)

    if CheckCollisionPointCircle(mouse, curveStartPositionTangent, 6): DrawCircleV(curveStartPositionTangent, 7, YELLOW)
    DrawCircleV(curveStartPositionTangent, 5, MAROON)

    if CheckCollisionPointCircle(mouse, curveEndPosition, 6): DrawCircleV(curveEndPosition, 7, YELLOW)
    DrawCircleV(curveEndPosition, 5, GREEN)

    if CheckCollisionPointCircle(mouse, curveEndPositionTangent, 6): DrawCircleV(curveEndPositionTangent, 7, YELLOW)
    DrawCircleV(curveEndPositionTangent, 5, DARKGREEN)

    # Draw usage info
    DrawText("Drag points to move curve, press SPACE to show/hide base curve", 10, 10, 10, DARKGRAY)
    DrawText(TextFormat("Curve width: %2.0f (Use + and - to adjust)", curveWidth), 10, 30, 10, DARKGRAY)
    DrawText(TextFormat("Curve segments: %d (Use LEFT and RIGHT to adjust)", curveSegments), 10, 50, 10, DARKGRAY)

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  UnloadTexture(texRoad)

  CloseWindow()              # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

#----------------------------------------------------------------------------------
# Module Functions Definition
#----------------------------------------------------------------------------------

# Draw textured curve using Spline Cubic Bezier
proc DrawTexturedCurve() =
  let step = 1.0'f32 / float32(curveSegments)

  var previous = curveStartPosition
  var previousTangent = vec2(0, 0)
  var previousV = 0.0'f32

  # We can't compute a tangent for the first point, so we need to reuse the tangent from the first segment
  var tangentSet = false

  var current = vec2(0, 0)
  var t = 0.0'f32

  for i in 1 .. curveSegments:
    t = step * float32(i)

    let a = pow(1.0'f32 - t, 3.0'f32)
    let b = 3.0'f32 * pow(1.0'f32 - t, 2.0'f32) * t
    let c = 3.0'f32 * (1.0'f32 - t) * pow(t, 2.0'f32)
    let d = pow(t, 3.0'f32)

    # Compute the endpoint for this segment
    current.y = a * curveStartPosition.y + b * curveStartPositionTangent.y + c * curveEndPositionTangent.y + d * curveEndPosition.y
    current.x = a * curveStartPosition.x + b * curveStartPositionTangent.x + c * curveEndPositionTangent.x + d * curveEndPosition.x

    # Vector from previous to current
    var delta = vec2(current.x - previous.x, current.y - previous.y)

    # The right hand normal to the delta vector
    var normal = Vector2Normalize(vec2(-delta.y, delta.x))

    # The v texture coordinate of the segment (add up the length of all the segments so far)
    var v = previousV + Vector2Length(delta)

    # Make sure the start point has a normal
    if not tangentSet:
      previousTangent = normal
      tangentSet = true

    # Extend out the normals from the previous and current points to get the quad for this segment
    var prevPosNormal = Vector2Add(previous, Vector2Scale(previousTangent, curveWidth))
    var prevNegNormal = Vector2Add(previous, Vector2Scale(previousTangent, -curveWidth))

    var currentPosNormal = Vector2Add(current, Vector2Scale(normal, curveWidth))
    var currentNegNormal = Vector2Add(current, Vector2Scale(normal, -curveWidth))

    # Draw the segment as a quad
    rlSetTexture(texRoad.id)
    rlBegin(RL_QUADS)
    rlColor4ub(255, 255, 255, 255)
    rlNormal3f(0.0'f32, 0.0'f32, 1.0'f32)

    rlTexCoord2f(0, previousV)
    rlVertex2f(prevNegNormal.x, prevNegNormal.y)

    rlTexCoord2f(1, previousV)
    rlVertex2f(prevPosNormal.x, prevPosNormal.y)

    rlTexCoord2f(1, v)
    rlVertex2f(currentPosNormal.x, currentPosNormal.y)

    rlTexCoord2f(0, v)
    rlVertex2f(currentNegNormal.x, currentNegNormal.y)
    rlEnd()

    # The current step is the start of the next step
    previous = current
    previousTangent = normal
    previousV = v

rayndlMain: run()
