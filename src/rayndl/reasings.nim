## reasings.nim — complete reasings API (raylib 5.5, reasings.h):
## Robert Penner easing functions for value animation.
##
## Every function below is a statement-by-statement port of the
## reference implementation in reasings.h (raylib examples), so the
## formulas and edge-case semantics match the original exactly
## (C `float` -> `float32`; std/math float32 sin/cos/sqrt/pow are
## the C sinf/cosf/sqrtf/powf the header uses). The C header's
## REASINGS_STATIC_INLINE / EASEDEF machinery has no Nim
## equivalent needed: plain procs (deliberately not `{.inline.}`,
## so they can be stored as proc pointers, as easings_testbed
## does with its easing table).
##
## Usage: `import rayndl/reasings` (also re-exported by `rayndl`).
##
## The original header banner, credits and licenses follow,
## preserved as required; this is an altered (translated) version,
## not the original software.
##
#[*******************************************************************************************
*
*   reasings - raylib easings library, based on Robert Penner library
*
*   Useful easing functions for values animation
*
*   How to use:
*   The four inputs t,b,c,d are defined as follows:
*   t = current time (in any unit measure, but same unit as duration)
*   b = starting value to interpolate
*   c = the total change in value of b that needs to occur
*   d = total time it should take to complete (duration)
*
*   Example:
*
*   var currentTime = 0
*   var duration = 100
*   var startPositionX = 0.0'f32
*   var finalPositionX = 30.0'f32
*   var currentPositionX = startPositionX
*
*   while currentPositionX < finalPositionX:
*     currentPositionX = EaseSineIn(currentTime.float32, startPositionX,
*                                   finalPositionX - startPositionX,
*                                   duration.float32)
*     currentTime += 1
*
*   A port of Robert Penner's easing equations to C (http://robertpenner.com/easing/)
*
*   Robert Penner License
*   ---------------------------------------------------------------------------------
*   Open source under the BSD License.
*
*   Copyright (c) 2001 Robert Penner. All rights reserved.
*
*   Redistribution and use in source and binary forms, with or without modification,
*   are permitted provided that the following conditions are met:
*
*       - Redistributions of source code must retain the above copyright notice,
*         this list of conditions and the following disclaimer.
*       - Redistributions in binary form must reproduce the above copyright notice,
*         this list of conditions and the following disclaimer in the documentation
*         and/or other materials provided with the distribution.
*       - Neither the name of the author nor the names of contributors may be used
*         to endorse or promote products derived from this software without specific
*         prior written permission.
*
*   THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS" AND
*   ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED
*   WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE DISCLAIMED.
*   IN NO EVENT SHALL THE COPYRIGHT OWNER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT,
*   INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING,
*   BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE,
*   DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF
*   LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE
*   OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED
*   OF THE POSSIBILITY OF SUCH DAMAGE.
*   ---------------------------------------------------------------------------------
*
*   Copyright (c) 2015-2024 Ramon Santamaria (@raysan5)
*
*   This software is provided "as-is", without any express or implied warranty. In no event
*   will the authors be held liable for any damages arising from the use of this software.
*
*   Permission is granted to anyone to use this software for any purpose, including commercial
*   applications, and to alter it and redistribute it freely, subject to the following restrictions:
*
*     1. The origin of this software must not be misrepresented; you must not claim that you
*     wrote the original software. If you use this software in a product, an acknowledgment
*     in the product documentation would be appreciated but is not required.
*
*     2. Altered source versions must be plainly marked as such, and must not be misrepresented
*     as being the original software.
*
*     3. This notice may not be removed or altered from any source distribution.
*
*   Translated to Nim from the original reasings.h (raylib 5.5 examples)
*   for rayndl; this altered version is not the original software.
*
**********************************************************************************************]#

import std/math

const PI = 3.14159265358979323846'f32
  ## Same PI value as reasings.h (kept module-private; rayndl's
  ## public float32 constant is PI_F in types.nim).

# --------------------------------------------------------------------------
# Linear Easing functions
# --------------------------------------------------------------------------

proc EaseLinearNone*(t, b, c, d: float32): float32 =
  ## Ease: Linear
  c * t / d + b

proc EaseLinearIn*(t, b, c, d: float32): float32 =
  ## Ease: Linear In
  c * t / d + b

proc EaseLinearOut*(t, b, c, d: float32): float32 =
  ## Ease: Linear Out
  c * t / d + b

proc EaseLinearInOut*(t, b, c, d: float32): float32 =
  ## Ease: Linear In Out
  c * t / d + b

# --------------------------------------------------------------------------
# Sine Easing functions
# --------------------------------------------------------------------------

proc EaseSineIn*(t, b, c, d: float32): float32 =
  ## Ease: Sine In
  -c * cos(t / d * (PI / 2.0'f32)) + c + b

proc EaseSineOut*(t, b, c, d: float32): float32 =
  ## Ease: Sine Out
  c * sin(t / d * (PI / 2.0'f32)) + b

proc EaseSineInOut*(t, b, c, d: float32): float32 =
  ## Ease: Sine In Out
  -c / 2.0'f32 * (cos(PI * t / d) - 1.0'f32) + b

# --------------------------------------------------------------------------
# Circular Easing functions
# --------------------------------------------------------------------------

proc EaseCircIn*(t, b, c, d: float32): float32 =
  ## Ease: Circular In
  let t = t / d
  -c * (sqrt(1.0'f32 - t * t) - 1.0'f32) + b

proc EaseCircOut*(t, b, c, d: float32): float32 =
  ## Ease: Circular Out
  let t = t / d - 1.0'f32
  c * sqrt(1.0'f32 - t * t) + b

proc EaseCircInOut*(t, b, c, d: float32): float32 =
  ## Ease: Circular In Out
  var t = t / (d / 2.0'f32)
  if t < 1.0'f32:
    return -c / 2.0'f32 * (sqrt(1.0'f32 - t * t) - 1.0'f32) + b
  t -= 2.0'f32
  c / 2.0'f32 * (sqrt(1.0'f32 - t * t) + 1.0'f32) + b

# --------------------------------------------------------------------------
# Cubic Easing functions
# --------------------------------------------------------------------------

proc EaseCubicIn*(t, b, c, d: float32): float32 =
  ## Ease: Cubic In
  let t = t / d
  c * t * t * t + b

proc EaseCubicOut*(t, b, c, d: float32): float32 =
  ## Ease: Cubic Out
  let t = t / d - 1.0'f32
  c * (t * t * t + 1.0'f32) + b

proc EaseCubicInOut*(t, b, c, d: float32): float32 =
  ## Ease: Cubic In Out
  var t = t / (d / 2.0'f32)
  if t < 1.0'f32:
    return c / 2.0'f32 * t * t * t + b
  t -= 2.0'f32
  c / 2.0'f32 * (t * t * t + 2.0'f32) + b

# --------------------------------------------------------------------------
# Quadratic Easing functions
# --------------------------------------------------------------------------

proc EaseQuadIn*(t, b, c, d: float32): float32 =
  ## Ease: Quadratic In
  let t = t / d
  c * t * t + b

proc EaseQuadOut*(t, b, c, d: float32): float32 =
  ## Ease: Quadratic Out
  let t = t / d
  -c * t * (t - 2.0'f32) + b

proc EaseQuadInOut*(t, b, c, d: float32): float32 =
  ## Ease: Quadratic In Out
  let t = t / (d / 2.0'f32)
  if t < 1.0'f32:
    return (c / 2.0'f32) * (t * t) + b
  -c / 2.0'f32 * (((t - 1.0'f32) * (t - 3.0'f32)) - 1.0'f32) + b

# --------------------------------------------------------------------------
# Exponential Easing functions
# --------------------------------------------------------------------------

proc EaseExpoIn*(t, b, c, d: float32): float32 =
  ## Ease: Exponential In
  if t == 0.0'f32: b
  else: c * pow(2.0'f32, 10.0'f32 * (t / d - 1.0'f32)) + b

proc EaseExpoOut*(t, b, c, d: float32): float32 =
  ## Ease: Exponential Out
  if t == d: b + c
  else: c * (-pow(2.0'f32, -10.0'f32 * t / d) + 1.0'f32) + b

proc EaseExpoInOut*(t, b, c, d: float32): float32 =
  ## Ease: Exponential In Out
  if t == 0.0'f32: return b
  if t == d: return b + c
  var t = t / (d / 2.0'f32)
  if t < 1.0'f32:
    return c / 2.0'f32 * pow(2.0'f32, 10.0'f32 * (t - 1.0'f32)) + b
  c / 2.0'f32 * (-pow(2.0'f32, -10.0'f32 * (t - 1.0'f32)) + 2.0'f32) + b

# --------------------------------------------------------------------------
# Back Easing functions
# --------------------------------------------------------------------------

proc EaseBackIn*(t, b, c, d: float32): float32 =
  ## Ease: Back In
  let s = 1.70158'f32
  let t = t / d
  let postFix = t
  c * postFix * t * ((s + 1.0'f32) * t - s) + b

proc EaseBackOut*(t, b, c, d: float32): float32 =
  ## Ease: Back Out
  let s = 1.70158'f32
  let t = t / d - 1.0'f32
  c * (t * t * ((s + 1.0'f32) * t + s) + 1.0'f32) + b

proc EaseBackInOut*(t, b, c, d: float32): float32 =
  ## Ease: Back In Out
  var s = 1.70158'f32
  var t = t / (d / 2.0'f32)
  if t < 1.0'f32:
    s *= 1.525'f32
    return c / 2.0'f32 * (t * t * ((s + 1.0'f32) * t - s)) + b
  let postFix = t - 2.0'f32
  t -= 2.0'f32
  s *= 1.525'f32
  c / 2.0'f32 * (postFix * t * ((s + 1.0'f32) * t + s) + 2.0'f32) + b

# --------------------------------------------------------------------------
# Bounce Easing functions
# --------------------------------------------------------------------------

proc EaseBounceOut*(t, b, c, d: float32): float32 =
  ## Ease: Bounce Out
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

proc EaseBounceIn*(t, b, c, d: float32): float32 =
  ## Ease: Bounce In
  c - EaseBounceOut(d - t, 0.0'f32, c, d) + b

proc EaseBounceInOut*(t, b, c, d: float32): float32 =
  ## Ease: Bounce In Out
  if t < d / 2.0'f32:
    EaseBounceIn(t * 2.0'f32, 0.0'f32, c, d) * 0.5'f32 + b
  else:
    EaseBounceOut(t * 2.0'f32 - d, 0.0'f32, c, d) * 0.5'f32 +
      c * 0.5'f32 + b

# --------------------------------------------------------------------------
# Elastic Easing functions
# --------------------------------------------------------------------------

proc EaseElasticIn*(t, b, c, d: float32): float32 =
  ## Ease: Elastic In
  if t == 0.0'f32: return b
  var t = t / d
  if t == 1.0'f32: return b + c
  let p = d * 0.3'f32
  let a = c
  let s = p / 4.0'f32
  t -= 1.0'f32
  let postFix = a * pow(2.0'f32, 10.0'f32 * t)
  -(postFix * sin((t * d - s) * (2.0'f32 * PI) / p)) + b

proc EaseElasticOut*(t, b, c, d: float32): float32 =
  ## Ease: Elastic Out
  if t == 0.0'f32: return b
  let t = t / d
  if t == 1.0'f32: return b + c
  let p = d * 0.3'f32
  let a = c
  let s = p / 4.0'f32
  a * pow(2.0'f32, -10.0'f32 * t) *
    sin((t * d - s) * (2.0'f32 * PI) / p) + c + b

proc EaseElasticInOut*(t, b, c, d: float32): float32 =
  ## Ease: Elastic In Out
  if t == 0.0'f32: return b
  var t = t / (d / 2.0'f32)
  if t == 2.0'f32: return b + c
  let p = d * (0.3'f32 * 1.5'f32)
  let a = c
  let s = p / 4.0'f32
  if t < 1.0'f32:
    t -= 1.0'f32
    let postFix = a * pow(2.0'f32, 10.0'f32 * t)
    return -0.5'f32 * (postFix * sin((t * d - s) * (2.0'f32 * PI) / p)) + b
  t -= 1.0'f32
  let postFix = a * pow(2.0'f32, -10.0'f32 * t)
  postFix * sin((t * d - s) * (2.0'f32 * PI) / p) * 0.5'f32 + c + b
