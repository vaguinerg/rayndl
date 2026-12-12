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

# ------------------------------------------------------------------------------------
# reasings - raylib easings library, based on Robert Penner library
# (translated from raylib 5.5 examples/others/reasings.h, included by
# the C example; rayndl has no easings module, so the functions live
# here, as they would in a reasings.nim)
#
# Useful easing functions for values animation
#
# The four inputs t,b,c,d are defined as follows:
# t = current time (in any unit measure, but same unit as duration)
# b = starting value to interpolate
# c = the total change in value of b that needs to occur
# d = total time it should take to complete (duration)
#
# A port of Robert Penner's easing equations to C (http://robertpenner.com/easing/)
#
# Robert Penner License
# ---------------------------------------------------------------------------------
# Open source under the BSD License.
#
# Copyright (c) 2001 Robert Penner. All rights reserved.
#
# Redistribution and use in source and binary forms, with or without modification,
# are permitted provided that the following conditions are met:
#
#     * Redistributions of source code must retain the above copyright notice,
#       this list of conditions and the following disclaimer.
#     * Redistributions in binary form must reproduce the above copyright notice,
#       this list of conditions and the following disclaimer in the documentation
#       and/or other materials provided with the distribution.
#     * Neither the name of the author nor the names of contributors may be used
#       to endorse or promote products derived from this software without specific
#       prior written permission.
#
# THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS" AND
# ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED
# WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE DISCLAIMED.
# IN NO EVENT SHALL THE COPYRIGHT OWNER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT,
# INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING,
# BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE,
# DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF
# LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE
# OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED
# OF THE POSSIBILITY OF SUCH DAMAGE.
# ---------------------------------------------------------------------------------
#
# Copyright (c) 2015-2024 Ramon Santamaria (@raysan5)
#
# This software is provided "as-is", without any express or implied warranty. In no event
# will the authors be held liable for any damages arising from the use of this software.
#
# Permission is granted to anyone to use this software for any purpose, including commercial
# applications, and to alter it and redistribute it freely, subject to the following restrictions:
#
#     1. The origin of this software must not be misrepresented; you must not claim that you
#     wrote the original software. If you use this software in a product, an acknowledgment
#     in the product documentation would be appreciated but is not required.
#
#     2. Altered source versions must be plainly marked as such, and must not be misrepresented
#     as being the original software.
#
#     3. This notice may not be removed or altered from any source distribution.
# ------------------------------------------------------------------------------------

proc sinf(x: float32): float32 {.importc: "sinf", header: "<math.h>".}
proc cosf(x: float32): float32 {.importc: "cosf", header: "<math.h>".}
proc sqrtf(x: float32): float32 {.importc: "sqrtf", header: "<math.h>".}
proc powf(x, y: float32): float32 {.importc: "powf", header: "<math.h>".}

# Linear Easing functions
proc EaseLinearNone(t, b, c, d: float32): float32 = c * t / d + b                     # Ease: Linear
proc EaseLinearIn(t, b, c, d: float32): float32 = c * t / d + b                       # Ease: Linear In
proc EaseLinearOut(t, b, c, d: float32): float32 = c * t / d + b                      # Ease: Linear Out
proc EaseLinearInOut(t, b, c, d: float32): float32 = c * t / d + b                    # Ease: Linear In Out

# Sine Easing functions
proc EaseSineIn(t, b, c, d: float32): float32 = -c * cosf(t / d * (PI_F / 2.0'f32)) + c + b   # Ease: Sine In
proc EaseSineOut(t, b, c, d: float32): float32 = c * sinf(t / d * (PI_F / 2.0'f32)) + b       # Ease: Sine Out
proc EaseSineInOut(t, b, c, d: float32): float32 = -c / 2.0'f32 * (cosf(PI_F * t / d) - 1.0'f32) + b  # Ease: Sine In Out

# Circular Easing functions
proc EaseCircIn(t, b, c, d: float32): float32 =                                      # Ease: Circular In
  let t = t / d
  -c * (sqrtf(1.0'f32 - t * t) - 1.0'f32) + b
proc EaseCircOut(t, b, c, d: float32): float32 =                                     # Ease: Circular Out
  let t = t / d - 1.0'f32
  c * sqrtf(1.0'f32 - t * t) + b
proc EaseCircInOut(t, b, c, d: float32): float32 =                                   # Ease: Circular In Out
  var t = t / (d / 2.0'f32)
  if t < 1.0'f32: return -c / 2.0'f32 * (sqrtf(1.0'f32 - t * t) - 1.0'f32) + b
  t -= 2.0'f32
  c / 2.0'f32 * (sqrtf(1.0'f32 - t * t) + 1.0'f32) + b

# Cubic Easing functions
proc EaseCubicIn(t, b, c, d: float32): float32 =                                     # Ease: Cubic In
  let t = t / d
  c * t * t * t + b
proc EaseCubicOut(t, b, c, d: float32): float32 =                                    # Ease: Cubic Out
  let t = t / d - 1.0'f32
  c * (t * t * t + 1.0'f32) + b
proc EaseCubicInOut(t, b, c, d: float32): float32 =                                  # Ease: Cubic In Out
  var t = t / (d / 2.0'f32)
  if t < 1.0'f32: return c / 2.0'f32 * t * t * t + b
  t -= 2.0'f32
  c / 2.0'f32 * (t * t * t + 2.0'f32) + b

# Quadratic Easing functions
proc EaseQuadIn(t, b, c, d: float32): float32 =                                      # Ease: Quadratic In
  let t = t / d
  c * t * t + b
proc EaseQuadOut(t, b, c, d: float32): float32 =                                     # Ease: Quadratic Out
  let t = t / d
  -c * t * (t - 2.0'f32) + b
proc EaseQuadInOut(t, b, c, d: float32): float32 =                                   # Ease: Quadratic In Out
  let t = t / (d / 2)
  if t < 1: return (c / 2) * (t * t) + b
  -c / 2.0'f32 * ((t - 1.0'f32) * (t - 3.0'f32) - 1.0'f32) + b

# Exponential Easing functions
proc EaseExpoIn(t, b, c, d: float32): float32 =                                      # Ease: Exponential In
  if t == 0.0'f32: b else: c * powf(2.0'f32, 10.0'f32 * (t / d - 1.0'f32)) + b
proc EaseExpoOut(t, b, c, d: float32): float32 =                                     # Ease: Exponential Out
  if t == d: b + c else: c * (-powf(2.0'f32, -10.0'f32 * t / d) + 1.0'f32) + b
proc EaseExpoInOut(t, b, c, d: float32): float32 =                                   # Ease: Exponential In Out
  if t == 0.0'f32: return b
  if t == d: return b + c
  var t = t / (d / 2.0'f32)
  if t < 1.0'f32: return c / 2.0'f32 * powf(2.0'f32, 10.0'f32 * (t - 1.0'f32)) + b
  c / 2.0'f32 * (-powf(2.0'f32, -10.0'f32 * (t - 1.0'f32)) + 2.0'f32) + b

# Back Easing functions
proc EaseBackIn(t, b, c, d: float32): float32 =                                      # Ease: Back In
  let s = 1.70158'f32
  let t = t / d
  let postFix = t
  c * postFix * t * ((s + 1.0'f32) * t - s) + b
proc EaseBackOut(t, b, c, d: float32): float32 =                                     # Ease: Back Out
  let s = 1.70158'f32
  let t = t / d - 1.0'f32
  c * (t * t * ((s + 1.0'f32) * t + s) + 1.0'f32) + b
proc EaseBackInOut(t, b, c, d: float32): float32 =                                   # Ease: Back In Out
  var s = 1.70158'f32
  var t = t / (d / 2.0'f32)
  if t < 1.0'f32:
    s *= 1.525'f32
    return c / 2.0'f32 * (t * t * ((s + 1.0'f32) * t - s)) + b
  t -= 2.0'f32
  let postFix = t
  s *= 1.525'f32
  c / 2.0'f32 * (postFix * t * ((s + 1.0'f32) * t + s) + 2.0'f32) + b

# Bounce Easing functions
proc EaseBounceOut(t, b, c, d: float32): float32 =                                   # Ease: Bounce Out
  var t = t / d
  if t < 1.0'f32 / 2.75'f32:
    c * (7.5625'f32 * t * t) + b
  elif t < 2.0'f32 / 2.75'f32:
    t -= 1.5'f32 / 2.75'f32
    let postFix = t
    c * (7.5625'f32 * postFix * t + 0.75'f32) + b
  elif t < 2.5'f32 / 2.75'f32:
    t -= 2.25'f32 / 2.75'f32
    let postFix = t
    c * (7.5625'f32 * postFix * t + 0.9375'f32) + b
  else:
    t -= 2.625'f32 / 2.75'f32
    let postFix = t
    c * (7.5625'f32 * postFix * t + 0.984375'f32) + b
proc EaseBounceIn(t, b, c, d: float32): float32 =                                    # Ease: Bounce In
  c - EaseBounceOut(d - t, 0.0'f32, c, d) + b
proc EaseBounceInOut(t, b, c, d: float32): float32 =                                 # Ease: Bounce In Out
  if t < d / 2.0'f32: EaseBounceIn(t * 2.0'f32, 0.0'f32, c, d) * 0.5'f32 + b
  else: EaseBounceOut(t * 2.0'f32 - d, 0.0'f32, c, d) * 0.5'f32 + c * 0.5'f32 + b

# Elastic Easing functions
proc EaseElasticIn(t, b, c, d: float32): float32 =                                   # Ease: Elastic In
  if t == 0.0'f32: return b
  var t = t / d
  if t == 1.0'f32: return b + c
  let p = d * 0.3'f32
  let a = c
  let s = p / 4.0'f32
  t -= 1.0'f32
  let postFix = a * powf(2.0'f32, 10.0'f32 * t)
  -(postFix * sinf((t * d - s) * (2.0'f32 * PI_F) / p)) + b
proc EaseElasticOut(t, b, c, d: float32): float32 =                                  # Ease: Elastic Out
  if t == 0.0'f32: return b
  let t = t / d
  if t == 1.0'f32: return b + c
  let p = d * 0.3'f32
  let a = c
  let s = p / 4.0'f32
  a * powf(2.0'f32, -10.0'f32 * t) * sinf((t * d - s) * (2.0'f32 * PI_F) / p) + c + b
proc EaseElasticInOut(t, b, c, d: float32): float32 =                                # Ease: Elastic In Out
  if t == 0.0'f32: return b
  var t = t / (d / 2.0'f32)
  if t == 2.0'f32: return b + c
  let p = d * (0.3'f32 * 1.5'f32)
  let a = c
  let s = p / 4.0'f32
  if t < 1.0'f32:
    t -= 1.0'f32
    let postFix = a * powf(2.0'f32, 10.0'f32 * t)
    return -0.5'f32 * (postFix * sinf((t * d - s) * (2.0'f32 * PI_F) / p)) + b
  t -= 1.0'f32
  let postFix = a * powf(2.0'f32, -10.0'f32 * t)
  postFix * sinf((t * d - s) * (2.0'f32 * PI_F) / p) * 0.5'f32 + c + b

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
