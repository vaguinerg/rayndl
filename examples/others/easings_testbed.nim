## *******************************************************************************************
## *
## *   raylib [easings] example - Easings Testbed
## *
## *   Example originally created with raylib 2.5, last time updated with raylib 2.5
## *
## *   Example contributed by Juan Miguel López (@flashback-fx) and reviewed by Ramon Santamaria (@raysan5)
## *
## *   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
## *   BSD-like license that allows static linking with closed source software
## *
## *   Copyright (c) 2019-2024 Juan Miguel López (@flashback-fx ) and Ramon Santamaria (@raysan5)
## *
## *   Translated to Nim/rayndl from raylib 5.5 examples/others/easings_testbed.c
## *
## ********************************************************************************************

import rayndl

import rayndl/reasings            # Required for easing functions
# (the C example includes reasings.h here; in rayndl the complete
# reasings module lives in src/rayndl/reasings.nim, with the
# original Robert Penner / Ramon Santamaria credits and licenses)

# ------------------------------------------------------------------------------------
# Easings Testbed
# ------------------------------------------------------------------------------------

const FONT_SIZE = 20

const D_STEP = 20.0'f32
const D_STEP_FINE = 2.0'f32
const D_MIN = 1.0'f32
const D_MAX = 10000.0'f32

# Easing types
# NOTE (Nim): the C enum values (EASE_LINEAR_NONE, EASE_LINEAR_IN,
# ..., EASE_ELASTIC_IN_OUT, NUM_EASING_TYPES, EASING_NONE =
# NUM_EASING_TYPES) are only used as indices into the Easings table
# below, in that order; they cannot be declared here because Nim
# identifiers are style-insensitive and e.g. EASE_LINEAR_IN would
# collide with the EaseLinearIn proc. Only the count is needed:
const NUM_EASING_TYPES = 28
const EASING_NONE = NUM_EASING_TYPES

# NoEase function declaration/definition (defined here, before the
# table, as Nim needs the body for the proc type), used when "no
# easing" is selected for any axis. It just ignores all parameters besides b.
# (original comment:) NoEase function, used when "no easing" is selected for any axis. It just ignores all parameters besides b.
proc NoEase(t, b, c, d: float32): float32 =
  var d = d
  let burn = t + b + c + d  # Hack to avoid compiler warning (about unused variables)
  d += burn

  b


# Easing functions reference data
type EasingFunc = proc(t, b, c, d: float32): float32 {.nimcall.}
let Easings: array[EASING_NONE + 1, tuple[name: string, function: EasingFunc]] = [
  (name: "EaseLinearNone", function: EaseLinearNone),
  (name: "EaseLinearIn", function: EaseLinearIn),
  (name: "EaseLinearOut", function: EaseLinearOut),
  (name: "EaseLinearInOut", function: EaseLinearInOut),
  (name: "EaseSineIn", function: EaseSineIn),
  (name: "EaseSineOut", function: EaseSineOut),
  (name: "EaseSineInOut", function: EaseSineInOut),
  (name: "EaseCircIn", function: EaseCircIn),
  (name: "EaseCircOut", function: EaseCircOut),
  (name: "EaseCircInOut", function: EaseCircInOut),
  (name: "EaseCubicIn", function: EaseCubicIn),
  (name: "EaseCubicOut", function: EaseCubicOut),
  (name: "EaseCubicInOut", function: EaseCubicInOut),
  (name: "EaseQuadIn", function: EaseQuadIn),
  (name: "EaseQuadOut", function: EaseQuadOut),
  (name: "EaseQuadInOut", function: EaseQuadInOut),
  (name: "EaseExpoIn", function: EaseExpoIn),
  (name: "EaseExpoOut", function: EaseExpoOut),
  (name: "EaseExpoInOut", function: EaseExpoInOut),
  (name: "EaseBackIn", function: EaseBackIn),
  (name: "EaseBackOut", function: EaseBackOut),
  (name: "EaseBackInOut", function: EaseBackInOut),
  (name: "EaseBounceOut", function: EaseBounceOut),
  (name: "EaseBounceIn", function: EaseBounceIn),
  (name: "EaseBounceInOut", function: EaseBounceInOut),
  (name: "EaseElasticIn", function: EaseElasticIn),
  (name: "EaseElasticOut", function: EaseElasticOut),
  (name: "EaseElasticInOut", function: EaseElasticInOut),
  (name: "None", function: NoEase),  # EASING_NONE
]

# ------------------------------------------------------------------------------------
# Program main entry point
# ------------------------------------------------------------------------------------
proc run() =
  # Initialization
  # --------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  InitWindow(screenWidth, screenHeight,
             "raylib [easings] example - easings testbed")

  var ballPosition = vec2(100.0'f32, 100.0'f32)

  var t = 0.0'f32             # Current time (in any unit measure, but same unit as duration)
  var d = 300.0'f32           # Total time it should take to complete (duration)
  var paused = true
  var boundedT = true         # If true, t will stop when d >= td, otherwise t will keep adding td to its value every loop

  var easingX = EASING_NONE  # Easing selected for x axis
  var easingY = EASING_NONE  # Easing selected for y axis

  SetTargetFPS(60)
  # --------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():    # Detect window close button or ESC key
    # Update
    # ----------------------------------------------------------------------------------
    if IsKeyPressed(KEY_T): boundedT = not boundedT

    # Choose easing for the X axis
    if IsKeyPressed(KEY_RIGHT):
      inc easingX

      if easingX > EASING_NONE: easingX = 0
    elif IsKeyPressed(KEY_LEFT):
      if easingX == 0: easingX = EASING_NONE
      else: dec easingX

    # Choose easing for the Y axis
    if IsKeyPressed(KEY_DOWN):
      inc easingY

      if easingY > EASING_NONE: easingY = 0
    elif IsKeyPressed(KEY_UP):
      if easingY == 0: easingY = EASING_NONE
      else: dec easingY

    # Change d (duration) value
    if IsKeyPressed(KEY_W) and d < D_MAX - D_STEP: d += D_STEP
    elif IsKeyPressed(KEY_Q) and d > D_MIN + D_STEP: d -= D_STEP

    if IsKeyDown(KEY_S) and d < D_MAX - D_STEP_FINE: d += D_STEP_FINE
    elif IsKeyDown(KEY_A) and d > D_MIN + D_STEP_FINE: d -= D_STEP_FINE

    # Play, pause and restart controls
    if IsKeyPressed(KEY_SPACE) or IsKeyPressed(KEY_T) or
        IsKeyPressed(KEY_RIGHT) or IsKeyPressed(KEY_LEFT) or
        IsKeyPressed(KEY_DOWN) or IsKeyPressed(KEY_UP) or
        IsKeyPressed(KEY_W) or IsKeyPressed(KEY_Q) or
        IsKeyDown(KEY_S) or IsKeyDown(KEY_A) or
        (IsKeyPressed(KEY_ENTER) and boundedT and (t >= d)):
      t = 0.0'f32
      ballPosition.x = 100.0'f32
      ballPosition.y = 100.0'f32
      paused = true

    if IsKeyPressed(KEY_ENTER): paused = not paused

    # Movement computation
    if not paused and ((boundedT and t < d) or not boundedT):
      ballPosition.x = Easings[easingX].function(t, 100.0'f32, 700.0'f32 - 170.0'f32, d)
      ballPosition.y = Easings[easingY].function(t, 100.0'f32, 400.0'f32 - 170.0'f32, d)
      t += 1.0'f32
    # ----------------------------------------------------------------------------------

    # Draw
    # ----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    # Draw information text
    DrawText(TextFormat("Easing x: %s", Easings[easingX].name), 20, FONT_SIZE,
             FONT_SIZE, LIGHTGRAY)
    DrawText(TextFormat("Easing y: %s", Easings[easingY].name), 20,
             FONT_SIZE * 2, FONT_SIZE, LIGHTGRAY)
    DrawText(TextFormat("t (%c) = %.2f d = %.2f",
                        if boundedT: 'b' else: 'u', t, d),
             20, FONT_SIZE * 3, FONT_SIZE, LIGHTGRAY)

    # Draw instructions text
    DrawText("Use ENTER to play or pause movement, use SPACE to restart", 20,
             GetScreenHeight() - FONT_SIZE * 2, FONT_SIZE, LIGHTGRAY)
    DrawText("Use Q and W or A and S keys to change duration", 20,
             GetScreenHeight() - FONT_SIZE * 3, FONT_SIZE, LIGHTGRAY)
    DrawText("Use LEFT or RIGHT keys to choose easing for the x axis", 20,
             GetScreenHeight() - FONT_SIZE * 4, FONT_SIZE, LIGHTGRAY)
    DrawText("Use UP or DOWN keys to choose easing for the y axis", 20,
             GetScreenHeight() - FONT_SIZE * 5, FONT_SIZE, LIGHTGRAY)

    # Draw ball
    DrawCircleV(ballPosition, 16.0'f32, MAROON)

    EndDrawing()
    # ----------------------------------------------------------------------------------

  # De-Initialization
  # --------------------------------------------------------------------------------------
  CloseWindow()
  # --------------------------------------------------------------------------------------

rayndlMain: run()
