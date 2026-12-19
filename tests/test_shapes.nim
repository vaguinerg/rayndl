## test_shapes — splines, polygon/circle-line collisions and the
## shapes texture: math asserts against hand-computed values (always)
## + GPU pixel checks (when a Vulkan/Metal driver is available;
## without a GPU it prints SKIP).
## Run: nim c -r tests/test_shapes.nim

import std/[math, strformat]
import rayndl

var failures = 0
var checks = 0
proc check(cond: bool, name: string) =
  inc checks
  if cond:
    echo "  ok: ", name
  else:
    inc failures
    echo "  FAILED: ", name

proc near(p: Vector2, x, y: float32, eps: float32 = 0.001): bool =
  abs(p.x - x) <= eps and abs(p.y - y) <= eps

echo "== spline point evaluation (no GPU) =="
# Linear: plain interpolation.
check(near(GetSplinePointLinear(vec2(0, 0), vec2(10, 20), 0), 0, 0),
      "GetSplinePointLinear t=0")
check(near(GetSplinePointLinear(vec2(0, 0), vec2(10, 20), 0.25), 2.5, 5),
      "GetSplinePointLinear t=0.25")
check(near(GetSplinePointLinear(vec2(0, 0), vec2(10, 20), 1), 10, 20),
      "GetSplinePointLinear t=1")

# Basis (uniform cubic B-spline) on (0,0) (0,10) (10,10) (10,0):
# t=0 -> (p1+4p2+p3)/6 = (10/6, 50/6); t=1 -> (p2+4p3+p4)/6 =
# (50/6, 50/6); t=0.5 weights (1,23,23,1)/48 -> (240/48, 460/48).
let b1 = vec2(0, 0); let b2 = vec2(0, 10)
let b3 = vec2(10, 10); let b4 = vec2(10, 0)
check(near(GetSplinePointBasis(b1, b2, b3, b4, 0), 10.0 / 6, 50.0 / 6),
      "GetSplinePointBasis t=0")
check(near(GetSplinePointBasis(b1, b2, b3, b4, 0.5), 5, 460.0 / 48),
      "GetSplinePointBasis t=0.5")
check(near(GetSplinePointBasis(b1, b2, b3, b4, 1), 50.0 / 6, 50.0 / 6),
      "GetSplinePointBasis t=1")

# Catmull-Rom on the same points passes through p2/p3; at t=0.5 the
# q weights are (-0.125, 1.125, 1.125, -0.125), halved -> (5, 11.25).
check(near(GetSplinePointCatmullRom(b1, b2, b3, b4, 0), 0, 10),
      "GetSplinePointCatmullRom t=0 is p2")
check(near(GetSplinePointCatmullRom(b1, b2, b3, b4, 0.5), 5, 11.25),
      "GetSplinePointCatmullRom t=0.5")
check(near(GetSplinePointCatmullRom(b1, b2, b3, b4, 1), 10, 10),
      "GetSplinePointCatmullRom t=1 is p3")

# Quadratic Bezier (0,0) c(10,20) (20,0): t=0.5 -> (10,10);
# t=0.25 weights (0.5625, 0.375, 0.0625) -> (5, 7.5).
check(near(GetSplinePointBezierQuad(vec2(0, 0), vec2(10, 20),
                                    vec2(20, 0), 0.5), 10, 10),
      "GetSplinePointBezierQuad t=0.5")
check(near(GetSplinePointBezierQuad(vec2(0, 0), vec2(10, 20),
                                    vec2(20, 0), 0.25), 5, 7.5),
      "GetSplinePointBezierQuad t=0.25")
check(near(GetSplinePointBezierQuad(vec2(0, 0), vec2(10, 20),
                                    vec2(20, 0), 1), 20, 0),
      "GetSplinePointBezierQuad t=1")

# Cubic Bezier (0,0) c(0,10) c(10,10) (10,0): t=0.5 weights
# (1,3,3,1)/8 -> (5, 7.5).
check(near(GetSplinePointBezierCubic(b1, b2, b3, b4, 0), 0, 0),
      "GetSplinePointBezierCubic t=0")
check(near(GetSplinePointBezierCubic(b1, b2, b3, b4, 0.5), 5, 7.5),
      "GetSplinePointBezierCubic t=0.5")
check(near(GetSplinePointBezierCubic(b1, b2, b3, b4, 1), 10, 0),
      "GetSplinePointBezierCubic t=1")

echo "== collisions (no GPU) =="
let square = [vec2(0, 0), vec2(10, 0), vec2(10, 10), vec2(0, 10)]
check(CheckCollisionPointPoly(vec2(5, 5), square),
      "CheckCollisionPointPoly inside square")
check(not CheckCollisionPointPoly(vec2(15, 5), square),
      "CheckCollisionPointPoly outside square")
check(not CheckCollisionPointPoly(vec2(-1, 5), square),
      "CheckCollisionPointPoly left of square")
# Concave polygon with a notch at (5,5): (5,8) is in the notch.
let concave = [vec2(0, 0), vec2(10, 0), vec2(10, 10), vec2(5, 5),
               vec2(0, 10)]
check(CheckCollisionPointPoly(vec2(2, 2), concave),
      "CheckCollisionPointPoly inside concave")
check(CheckCollisionPointPoly(vec2(2, 7), concave),
      "CheckCollisionPointPoly inside concave arm")
check(not CheckCollisionPointPoly(vec2(5, 8), concave),
      "CheckCollisionPointPoly in concave notch")
check(not CheckCollisionPointPoly(vec2(5, 5), [vec2(0, 0), vec2(10, 10)]),
      "CheckCollisionPointPoly fewer than 3 points")

check(CheckCollisionCircleLine(vec2(5, 3), 3, vec2(0, 0), vec2(10, 0)),
      "CheckCollisionCircleLine tangent")
check(not CheckCollisionCircleLine(vec2(5, 3), 2.9, vec2(0, 0),
                                   vec2(10, 0)),
      "CheckCollisionCircleLine just short")
check(CheckCollisionCircleLine(vec2(13, 0), 3, vec2(0, 0), vec2(10, 0)),
      "CheckCollisionCircleLine beyond endpoint, clamped")
check(not CheckCollisionCircleLine(vec2(13, 0), 2, vec2(0, 0),
                                   vec2(10, 0)),
      "CheckCollisionCircleLine beyond endpoint, too far")
check(CheckCollisionCircleLine(vec2(5, 2), 2, vec2(5, 0), vec2(5, 0)),
      "CheckCollisionCircleLine degenerate segment")

echo "== shapes texture state (no GPU) =="
let defTex = GetShapesTexture()
let defRec = GetShapesTextureRectangle()
check(defTex.id == 1 and defTex.width == 1 and defTex.height == 1 and
      defRec.x == 0 and defRec.y == 0 and defRec.width == 1 and
      defRec.height == 1, "default shapes texture is the white pixel")
SetShapesTexture(Texture2D(id: 42, width: 64, height: 64, mipmaps: 1,
                           format: 7), rect(8, 16, 4, 2))
check(GetShapesTexture().id == 42 and
      GetShapesTextureRectangle() == rect(8, 16, 4, 2),
      "SetShapesTexture stores texture and rectangle")
SetShapesTexture(Texture2D(id: 0), rect(0, 0, 4, 4))
check(GetShapesTexture().id == 1 and
      GetShapesTextureRectangle() == rect(0, 0, 1, 1),
      "SetShapesTexture id 0 resets to default")
SetShapesTexture(Texture2D(id: 42, width: 64, height: 64), rect(0, 0, 0, 4))
check(GetShapesTexture().id == 1,
      "SetShapesTexture empty source resets to default")

echo "== GPU =="
InitWindow(400, 300, "rayndl shapes test")
if not IsWindowReady():
  echo "  SKIP: no GPU/Vulkan driver on this machine; ",
       "visual verification not run."
  echo fmt"result: {checks - failures}/{checks} checks (math only)"
  quit(if failures == 0: 0 else: 1)
echo "  driver SDL_GPU: ", GetGPUDriverName()

proc pixelAt(img: Image, x, y: int): Color =
  let sx = x * img.width div 400
  let sy = y * img.height div 300
  let i = (sy * img.width + sx) * 4
  Color(r: img.data[i], g: img.data[i + 1], b: img.data[i + 2],
        a: img.data[i + 3])
proc nearColor(c, expected: Color, tol: int): bool =
  abs(c.r.int - expected.r.int) <= tol and
  abs(c.g.int - expected.g.int) <= tol and
  abs(c.b.int - expected.b.int) <= tol

# Frame 1: one spline of each kind, sampled at a known center point.
for frame in 0 ..< 3:
  BeginDrawing()
  ClearBackground(RAYWHITE)
  # Linear along y=20.
  DrawSplineLinear([vec2(20, 20), vec2(200, 20), vec2(380, 20)], 8, BLUE)
  # Catmull-Rom through (20,120)-(380,120); midpoint (200,125).
  DrawSplineCatmullRom([vec2(20, 80), vec2(20, 120), vec2(380, 120),
                        vec2(380, 80)], 10, PURPLE)
  # Cubic Bezier; midpoint (200,190).
  DrawSplineBezierCubic([vec2(50, 190), vec2(150, 90), vec2(250, 290),
                         vec2(350, 190)], 10, RED)
  # Basis on a straight line y=250, drawn x in [150,250].
  DrawSplineBasis([vec2(50, 250), vec2(150, 250), vec2(250, 250),
                   vec2(350, 250)], 8, GREEN)
  # Quadratic Bezier; midpoint (200,275) -- below the Basis line.
  DrawSplineBezierQuadratic([vec2(50, 285), vec2(200, 265),
                             vec2(350, 285)], 6, ORANGE)
  # Segment variants + degenerate inputs must not crash or poison
  # the frame with NaN vertices.
  DrawSplineSegmentLinear(vec2(20, 40), vec2(80, 40), 4, BLACK)
  DrawSplineSegmentBasis(vec2(100, 60), vec2(140, 40), vec2(180, 60),
                         vec2(220, 40), 4, BLACK)
  DrawSplineSegmentCatmullRom(vec2(240, 60), vec2(280, 40), vec2(320, 60),
                              vec2(360, 40), 4, BLACK)
  DrawSplineSegmentBezierQuadratic(vec2(20, 160), vec2(60, 130),
                                   vec2(100, 160), 4, BLACK)
  DrawSplineSegmentBezierCubic(vec2(300, 160), vec2(320, 130),
                               vec2(340, 190), vec2(380, 160), 4, BLACK)
  DrawSplineLinear([vec2(10, 10)], 4, BLACK)
  DrawSplineBasis([vec2(10, 10), vec2(20, 10), vec2(30, 10)], 4, BLACK)
  DrawSplineCatmullRom([vec2(10, 10), vec2(10, 10), vec2(10, 10),
                        vec2(10, 10)], 4, BLACK)
  DrawSplineBezierQuadratic([vec2(10, 10), vec2(10, 10)], 4, BLACK)
  DrawSplineBezierCubic([vec2(10, 10), vec2(10, 10), vec2(10, 10)], 4,
                        BLACK)
  discard LoadImageFromScreen()
  EndDrawing()
var img = GetScreenshotImage()
check(img.width > 0, "LoadImageFromScreen")
if img.width > 0:
  check(nearColor(pixelAt(img, 200, 20), BLUE, 12),
        "DrawSplineLinear pixel")
  check(nearColor(pixelAt(img, 200, 125), PURPLE, 16),
        "DrawSplineCatmullRom midpoint pixel")
  check(nearColor(pixelAt(img, 200, 190), RED, 12),
        "DrawSplineBezierCubic midpoint pixel")
  check(nearColor(pixelAt(img, 200, 250), GREEN, 12),
        "DrawSplineBasis pixel")
  check(nearColor(pixelAt(img, 200, 275), ORANGE, 16),
        "DrawSplineBezierQuadratic midpoint pixel")
  check(nearColor(pixelAt(img, 200, 60), RAYWHITE, 12),
        "background untouched between splines")

# Frame 2: shapes texture tints shapes (white rect * green texel),
# and resetting restores plain color drawing.
var greenTex = LoadTextureFromImage(GenImageColor(4, 4, GREEN))
check(IsTextureReady(greenTex), "shapes texture source loaded")
for frame in 0 ..< 3:
  BeginDrawing()
  ClearBackground(RAYWHITE)
  SetShapesTexture(greenTex, rect(0, 0, 4, 4))
  DrawRectangle(50, 100, 100, 100, WHITE)
  DrawCircle(100, 250, 30, WHITE)
  SetShapesTexture(Texture2D(id: 0), rect(0, 0, 0, 0))
  DrawRectangle(250, 100, 100, 100, WHITE)
  discard LoadImageFromScreen()
  EndDrawing()
img = GetScreenshotImage()
if img.width > 0:
  check(nearColor(pixelAt(img, 100, 150), GREEN, 12),
        "rectangle tinted by shapes texture")
  check(nearColor(pixelAt(img, 100, 250), GREEN, 12),
        "circle tinted by shapes texture")
  check(nearColor(pixelAt(img, 300, 150), WHITE, 4),
        "rectangle plain white after shapes texture reset")
UnloadTexture(greenTex)

# Frame 3: SDF shapes + instanced quads (circle center filled,
# corner empty, ring hole empty, rounded corner cut, text and
# rectangle through the quad stream).
for frame in 0 ..< 3:
  BeginDrawing()
  ClearBackground(RAYWHITE)
  DrawCircle(80, 80, 40, RED)
  DrawRing(vec2(200, 80), 15, 35, 0, 360, 0, BLUE)
  DrawRectangleRounded(rect(280, 40, 90, 70), 0.5, 6, GREEN)
  DrawRectangle(40, 180, 120, 40, PURPLE)
  DrawText("HUD", 200, 180, 30, BLACK)
  discard LoadImageFromScreen()
  EndDrawing()
img = GetScreenshotImage()
if img.width > 0:
  check(nearColor(pixelAt(img, 80, 80), RED, 16), "SDF circle center")
  check(nearColor(pixelAt(img, 45, 45), RAYWHITE, 16),
        "SDF circle corner empty")
  check(nearColor(pixelAt(img, 200, 80), RAYWHITE, 16),
        "SDF ring hole empty")
  check(nearColor(pixelAt(img, 200, 52), BLUE, 16), "SDF ring band")
  check(nearColor(pixelAt(img, 325, 75), GREEN, 16),
        "SDF rounded center")
  check(nearColor(pixelAt(img, 282, 42), RAYWHITE, 16),
        "SDF rounded corner cut")
  check(nearColor(pixelAt(img, 100, 200), PURPLE, 16),
        "instanced quad rectangle")
CloseWindow()
echo fmt"result: {checks - failures}/{checks} checks passed"
quit(if failures == 0: 0 else: 1)
