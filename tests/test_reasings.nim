## test_reasings — reasings (raylib 5.5, reasings.h) easing asserts,
## no GPU needed. Run: nim c -r tests/test_reasings.nim
##
## Covers all 28 Ease* functions: endpoints (t=0 -> b, t=d -> b+c,
## also with a negative change), known midpoint/quarter values
## computed from the Penner formulas, InOut midpoint symmetry,
## monotonicity of the monotonic families (Linear, Sine, Circ,
## Cubic, Quad, Expo), and the characteristic overshoot/undershoot
## of the Back, Bounce and Elastic families.

import std/[strformat, strutils]
import rayndl/reasings

var failures = 0
var checks = 0
proc check(cond: bool, name: string) =
  inc checks
  if cond:
    echo "  ok: ", name
  else:
    inc failures
    echo "  FAILED: ", name

proc approx(a, b: float32, eps: float32 = 1e-3'f32): bool =
  abs(a - b) <= eps

type EaseFunc = proc(t, b, c, d: float32): float32 {.nimcall.}

# All 28 functions, in reasings.h order, with the known value at
# the midpoint t = d/2 for b = 10, c = 100, d = 2 (so b+c/2 = 60).
let easings: array[28, tuple[name: string, f: EaseFunc, mid: float32]] = [
  ("EaseLinearNone", EaseLinearNone, 60.0'f32),
  ("EaseLinearIn", EaseLinearIn, 60.0'f32),
  ("EaseLinearOut", EaseLinearOut, 60.0'f32),
  ("EaseLinearInOut", EaseLinearInOut, 60.0'f32),
  ("EaseSineIn", EaseSineIn, 39.289322'f32),
  ("EaseSineOut", EaseSineOut, 80.710678'f32),
  ("EaseSineInOut", EaseSineInOut, 60.0'f32),
  ("EaseCircIn", EaseCircIn, 23.397460'f32),
  ("EaseCircOut", EaseCircOut, 96.602540'f32),
  ("EaseCircInOut", EaseCircInOut, 60.0'f32),
  ("EaseCubicIn", EaseCubicIn, 22.5'f32),
  ("EaseCubicOut", EaseCubicOut, 97.5'f32),
  ("EaseCubicInOut", EaseCubicInOut, 60.0'f32),
  ("EaseQuadIn", EaseQuadIn, 35.0'f32),
  ("EaseQuadOut", EaseQuadOut, 85.0'f32),
  ("EaseQuadInOut", EaseQuadInOut, 60.0'f32),
  ("EaseExpoIn", EaseExpoIn, 13.125'f32),
  ("EaseExpoOut", EaseExpoOut, 106.875'f32),
  ("EaseExpoInOut", EaseExpoInOut, 60.0'f32),
  ("EaseBackIn", EaseBackIn, 1.230250'f32),
  ("EaseBackOut", EaseBackOut, 118.769750'f32),
  ("EaseBackInOut", EaseBackInOut, 60.0'f32),
  ("EaseBounceOut", EaseBounceOut, 86.5625'f32),
  ("EaseBounceIn", EaseBounceIn, 33.4375'f32),
  ("EaseBounceInOut", EaseBounceInOut, 60.0'f32),
  ("EaseElasticIn", EaseElasticIn, 8.4375'f32),
  ("EaseElasticOut", EaseElasticOut, 111.5625'f32),
  ("EaseElasticInOut", EaseElasticInOut, 60.0'f32),
]

const b = 10.0'f32
const c = 100.0'f32
const d = 2.0'f32

echo "== endpoints: t=0 -> b, t=d -> b+c (all 28) =="
for e in easings:
  check(approx(e.f(0, b, c, d), b), e.name & "(0) == b: " & $e.f(0, b, c, d))
  check(approx(e.f(d, b, c, d), b + c),
        e.name & "(d) == b+c: " & $e.f(d, b, c, d))
  # Negative change (animating downwards) keeps the same endpoints.
  check(approx(e.f(0, b, -c, d), b) and approx(e.f(d, b, -c, d), b - c),
        e.name & " endpoints with c < 0")

echo "== known midpoint values (t = d/2, b=10, c=100, d=2) =="
for e in easings:
  check(approx(e.f(d / 2, b, c, d), e.mid),
        e.name & "(d/2) == " & $e.mid & ": " & $e.f(d / 2, b, c, d))

echo "== known quarter values (t = d/4) =="
check(approx(EaseQuadIn(d / 4, b, c, d), 16.25'f32), "EaseQuadIn(d/4)")
check(approx(EaseCubicIn(d / 4, b, c, d), 11.5625'f32), "EaseCubicIn(d/4)")
check(approx(EaseSineOut(d / 4, b, c, d), 48.268343'f32), "EaseSineOut(d/4)")
check(approx(EaseExpoOut(d / 4, b, c, d), 92.322330'f32), "EaseExpoOut(d/4)")
check(approx(EaseBounceOut(d / 4, b, c, d), 57.265625'f32),
      "EaseBounceOut(d/4)")
check(approx(EaseBackOut(d / 4, b, c, d), 91.740969'f32), "EaseBackOut(d/4)")
check(approx(EaseLinearNone(d / 4, b, c, d), 35.0'f32), "EaseLinearNone(d/4)")

echo "== InOut midpoint symmetry: f(d/2) == b + c/2 =="
for e in easings:
  if e.name.endsWith("InOut"):
    check(approx(e.f(d / 2, b, c, d), b + c / 2), e.name & " symmetric mid")

echo "== monotonicity (Linear/Sine/Circ/Cubic/Quad/Expo families) =="
# Indices 0..18 in the table above are the monotonic families.
for i in 0 .. 18:
  let e = easings[i]
  var monotonic = true
  var prev = e.f(0, b, c, d)
  for step in 1 .. 100:
    let v = e.f(d * step.float32 / 100.0'f32, b, c, d)
    if v < prev - 1e-4'f32: monotonic = false
    prev = v
  check(monotonic, e.name & " non-decreasing over [0, d]")

echo "== Back/Bounce/Elastic character =="
# BackIn pulls back below the start; BackOut overshoots the end.
check(EaseBackIn(d / 2, b, c, d) < b, "EaseBackIn undershoots b mid-way")
check(EaseBackOut(d / 2, b, c, d) > b + c, "EaseBackOut overshoots b+c")
# ElasticOut overshoots and oscillates around b+c before settling.
check(EaseElasticOut(d / 2, b, c, d) > b + c, "EaseElasticOut overshoots b+c")
check(EaseElasticIn(d / 2, b, c, d) < b, "EaseElasticIn undershoots b")
# BounceOut first touches the final value at t = d/2.75, then falls back.
check(approx(EaseBounceOut(d / 2.75'f32, b, c, d), b + c, 1e-2'f32),
      "EaseBounceOut touches b+c at first bounce")
check(EaseBounceOut(d / 2, b, c, d) < b + c,
      "EaseBounceOut falls back after first bounce")
# BounceIn is the time-reversed BounceOut.
check(approx(EaseBounceIn(d / 4, b, c, d),
             c - EaseBounceOut(d - d / 4, 0, c, d) + b),
      "EaseBounceIn mirrors EaseBounceOut")

echo fmt"result: {checks - failures}/{checks} checks passed"
quit(if failures == 0: 0 else: 1)
