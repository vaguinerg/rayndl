## test_raymath — raymath (raylib 5.5) math asserts, no GPU needed.
## Run: nim c -r tests/test_raymath.nim
##
## Covers every raymath family, including raylib edge-case semantics:
## division by zero yields inf/NaN (never an exception), normalizing
## a zero vector yields the zero vector, MoveTowards with a negative
## maxDistance moves away from the target, Refract returns zero on
## total internal reflection, QuaternionEquals treats q and -q as
## equal, and Vector*Min/Max follow C fminf/fmaxf NaN rules.

import std/[math, strformat]
import rayndl/types
import rayndl/raymath

var failures = 0
var checks = 0
proc check(cond: bool, name: string) =
  inc checks
  if cond:
    echo "  ok: ", name
  else:
    inc failures
    echo "  FAILED: ", name

proc approx(a, b: float32, eps: float32 = 1e-5'f32): bool =
  abs(a - b) <= eps
proc approx2(a, b: Vector2, eps: float32 = 1e-5'f32): bool =
  approx(a.x, b.x, eps) and approx(a.y, b.y, eps)
proc approx3(a, b: Vector3, eps: float32 = 1e-5'f32): bool =
  approx(a.x, b.x, eps) and approx(a.y, b.y, eps) and approx(a.z, b.z, eps)
proc approx4(a, b: Vector4, eps: float32 = 1e-5'f32): bool =
  approx(a.x, b.x, eps) and approx(a.y, b.y, eps) and
    approx(a.z, b.z, eps) and approx(a.w, b.w, eps)
proc approxM(a, b: Matrix, eps: float32 = 1e-5'f32): bool =
  approx(a.m0, b.m0, eps) and approx(a.m1, b.m1, eps) and
  approx(a.m2, b.m2, eps) and approx(a.m3, b.m3, eps) and
  approx(a.m4, b.m4, eps) and approx(a.m5, b.m5, eps) and
  approx(a.m6, b.m6, eps) and approx(a.m7, b.m7, eps) and
  approx(a.m8, b.m8, eps) and approx(a.m9, b.m9, eps) and
  approx(a.m10, b.m10, eps) and approx(a.m11, b.m11, eps) and
  approx(a.m12, b.m12, eps) and approx(a.m13, b.m13, eps) and
  approx(a.m14, b.m14, eps) and approx(a.m15, b.m15, eps)

let nan32 = 0.0'f32 / 0.0'f32
let inf32 = 1.0'f32 / 0.0'f32

echo "== utils =="
check(Clamp(5, 0, 10) == 5 and Clamp(-1, 0, 10) == 0 and
      Clamp(11, 0, 10) == 10, "Clamp inside/below/above")
check(Lerp(0, 10, 0.25'f32) == 2.5'f32 and Lerp(0, 10, 2) == 20,
      "Lerp (incl. extrapolation)")
check(Normalize(5, 0, 10) == 0.5'f32, "Normalize")
check(Normalize(1, 2, 2) == -inf32 and Normalize(2, 2, 2) !=
      Normalize(2, 2, 2), "Normalize empty range: -inf / NaN (raylib)")
check(Remap(5, 0, 10, 0, 100) == 50 and Remap(0, 0, 1, -1, 1) == -1,
      "Remap")
check(Wrap(11, 0, 10) == 1 and Wrap(-1, 0, 10) == 9 and
      Wrap(10, 0, 10) == 0 and Wrap(0, 0, 10) == 0, "Wrap")
check(Wrap(1, 5, 5) != Wrap(1, 5, 5), "Wrap empty range: NaN (raylib)")
check(FloatEquals(1, 1) and FloatEquals(1, 1 + 5e-7'f32) and
      not FloatEquals(1, 1.001'f32), "FloatEquals")
check(FloatEquals(1e6'f32, 1e6'f32 + 0.5'f32),
      "FloatEquals epsilon scales with magnitude")
check(EPSILON == 0.000001'f32, "EPSILON")

echo "== Vector2 =="
check(Vector2Zero() == vec2(0, 0) and Vector2One() == vec2(1, 1),
      "Vector2Zero/One")
check(Vector2Add(vec2(1, 2), vec2(3, 4)) == vec2(4, 6), "Vector2Add")
check(Vector2AddValue(vec2(1, 2), 10) == vec2(11, 12), "Vector2AddValue")
check(Vector2Subtract(vec2(3, 4), vec2(1, 2)) == vec2(2, 2),
      "Vector2Subtract")
check(Vector2SubtractValue(vec2(3, 4), 1) == vec2(2, 3),
      "Vector2SubtractValue")
check(Vector2Length(vec2(3, 4)) == 5, "Vector2Length")
check(Vector2LengthSqr(vec2(3, 4)) == 25, "Vector2LengthSqr")
check(Vector2DotProduct(vec2(1, 2), vec2(3, 4)) == 11, "Vector2DotProduct")
check(Vector2Distance(vec2(0, 0), vec2(3, 4)) == 5, "Vector2Distance")
check(Vector2DistanceSqr(vec2(0, 0), vec2(3, 4)) == 25,
      "Vector2DistanceSqr")
check(approx(Vector2Angle(vec2(1, 0), vec2(0, 1)), PI_F / 2) and
      approx(Vector2Angle(vec2(0, 1), vec2(1, 0)), -PI_F / 2),
      "Vector2Angle signed")
check(approx(Vector2LineAngle(vec2(0, 0), vec2(1, 1)), -PI_F / 4),
      "Vector2LineAngle (clockwise, raylib)")
check(Vector2Scale(vec2(1, -2), 3) == vec2(3, -6), "Vector2Scale")
check(Vector2Multiply(vec2(2, 3), vec2(4, 5)) == vec2(8, 15),
      "Vector2Multiply")
check(Vector2Negate(vec2(1, -2)) == vec2(-1, 2), "Vector2Negate")
let div2 = Vector2Divide(vec2(1, 0), vec2(0, 0))
check(div2.x == inf32 and div2.y != div2.y,
      "Vector2Divide by zero: inf/NaN (raylib)")
check(approx2(Vector2Normalize(vec2(3, 4)), vec2(0.6'f32, 0.8'f32)),
      "Vector2Normalize")
check(Vector2Normalize(vec2(0, 0)) == vec2(0, 0),
      "Vector2Normalize zero vector stays zero (raylib)")
# NOTE: raylib MatrixMultiply(A, B) applies A first, then B.
let mat2 = MatrixMultiply(MatrixScale(2, 3, 1), MatrixTranslate(10, 20, 0))
check(approx2(Vector2Transform(vec2(1, 1), mat2), vec2(12, 23)),
      "Vector2Transform translate*scale")
check(Vector2Lerp(vec2(0, 0), vec2(10, 20), 0.5'f32) == vec2(5, 10),
      "Vector2Lerp")
check(approx2(Vector2Reflect(vec2(1, -1), vec2(0, 1)), vec2(1, 1)),
      "Vector2Reflect")
check(Vector2Min(vec2(1, 5), vec2(2, 4)) == vec2(1, 4) and
      Vector2Max(vec2(1, 5), vec2(2, 4)) == vec2(2, 5), "Vector2Min/Max")
check(Vector2Min(vec2(nan32, 1), vec2(2, nan32)) == vec2(2, 1) and
      Vector2Max(vec2(nan32, 1), vec2(2, nan32)) == vec2(2, 1),
      "Vector2Min/Max NaN follows C fminf/fmaxf")
check(approx2(Vector2Rotate(vec2(1, 0), PI_F / 2), vec2(0, 1)),
      "Vector2Rotate 90 degrees")
check(Vector2MoveTowards(vec2(0, 0), vec2(3, 4), 10) == vec2(3, 4),
      "Vector2MoveTowards reaches target")
check(approx2(Vector2MoveTowards(vec2(0, 0), vec2(3, 4), 2.5'f32),
              vec2(1.5'f32, 2)), "Vector2MoveTowards partial")
check(approx2(Vector2MoveTowards(vec2(0, 0), vec2(3, 4), -2.5'f32),
              vec2(-1.5'f32, -2)),
      "Vector2MoveTowards negative maxDistance moves away (raylib)")
let inv2 = Vector2Invert(vec2(2, 0))
check(inv2.x == 0.5'f32 and inv2.y == inf32, "Vector2Invert (1/0 = inf)")
check(Vector2Clamp(vec2(-5, 15), vec2(0, 0), vec2(10, 10)) == vec2(0, 10),
      "Vector2Clamp")
check(approx2(Vector2ClampValue(vec2(3, 4), 0, 2.5'f32),
              vec2(1.5'f32, 2)), "Vector2ClampValue above max")
check(approx2(Vector2ClampValue(vec2(3, 4), 10, 20), vec2(6, 8)),
      "Vector2ClampValue below min")
check(Vector2ClampValue(vec2(0, 0), 10, 20) == vec2(0, 0),
      "Vector2ClampValue zero vector unchanged (raylib)")
check(Vector2Equals(vec2(1, 2), vec2(1, 2)) and
      not Vector2Equals(vec2(1, 2), vec2(1, 3)), "Vector2Equals")
check(approx2(Vector2Refract(vec2(0, -1), vec2(0, 1), 0.5'f32),
              vec2(0, -1)), "Vector2Refract normal incidence")
check(Vector2Refract(vec2(1, 0), vec2(0, 1), 2) == vec2(0, 0),
      "Vector2Refract total internal reflection returns zero (raylib)")

echo "== Vector3 =="
check(Vector3Zero() == vec3(0, 0, 0) and Vector3One() == vec3(1, 1, 1),
      "Vector3Zero/One")
check(Vector3Add(vec3(1, 2, 3), vec3(4, 5, 6)) == vec3(5, 7, 9),
      "Vector3Add")
check(Vector3AddValue(vec3(1, 2, 3), 1) == vec3(2, 3, 4),
      "Vector3AddValue")
check(Vector3Subtract(vec3(4, 5, 6), vec3(1, 2, 3)) == vec3(3, 3, 3),
      "Vector3Subtract")
check(Vector3SubtractValue(vec3(4, 5, 6), 1) == vec3(3, 4, 5),
      "Vector3SubtractValue")
check(Vector3Scale(vec3(1, -2, 3), 2) == vec3(2, -4, 6), "Vector3Scale")
check(Vector3Multiply(vec3(2, 3, 4), vec3(5, 6, 7)) == vec3(10, 18, 28),
      "Vector3Multiply")
check(Vector3CrossProduct(vec3(1, 0, 0), vec3(0, 1, 0)) == vec3(0, 0, 1),
      "Vector3CrossProduct X x Y = Z")
let perp = Vector3Perpendicular(vec3(1, 2, 3))
check(approx(Vector3DotProduct(perp, vec3(1, 2, 3)), 0),
      "Vector3Perpendicular is orthogonal")
check(Vector3Length(vec3(2, 3, 6)) == 7, "Vector3Length")
check(Vector3LengthSqr(vec3(2, 3, 6)) == 49, "Vector3LengthSqr")
check(Vector3DotProduct(vec3(1, 2, 3), vec3(4, 5, 6)) == 32,
      "Vector3DotProduct")
check(Vector3Distance(vec3(0, 0, 0), vec3(2, 3, 6)) == 7,
      "Vector3Distance")
check(Vector3DistanceSqr(vec3(0, 0, 0), vec3(2, 3, 6)) == 49,
      "Vector3DistanceSqr")
check(approx(Vector3Angle(vec3(1, 0, 0), vec3(0, 1, 0)), PI_F / 2) and
      approx(Vector3Angle(vec3(1, 0, 0), vec3(-1, 0, 0)), PI_F),
      "Vector3Angle")
check(Vector3Angle(vec3(0, 0, 0), vec3(1, 0, 0)) == 0,
      "Vector3Angle with zero vector: atan2(0, 0) = 0 (raylib)")
check(Vector3Negate(vec3(1, -2, 3)) == vec3(-1, 2, -3), "Vector3Negate")
let div3 = Vector3Divide(vec3(1, 0, 4), vec3(0, 0, 2))
check(div3.x == inf32 and div3.y != div3.y and div3.z == 2,
      "Vector3Divide by zero: inf/NaN (raylib)")
check(approx3(Vector3Normalize(vec3(0, 3, 4)), vec3(0, 0.6'f32, 0.8'f32)),
      "Vector3Normalize")
check(Vector3Normalize(vec3(0, 0, 0)) == vec3(0, 0, 0),
      "Vector3Normalize zero vector stays zero (raylib)")
check(approx3(Vector3Project(vec3(2, 2, 0), vec3(1, 0, 0)), vec3(2, 0, 0)),
      "Vector3Project")
check(approx3(Vector3Reject(vec3(2, 2, 0), vec3(1, 0, 0)), vec3(0, 2, 0)),
      "Vector3Reject")
var on1 = vec3(1, 1, 0)
var on2 = vec3(1, 0, 1)
Vector3OrthoNormalize(on1, on2)
check(approx(Vector3Length(on1), 1) and approx(Vector3Length(on2), 1) and
      approx(Vector3DotProduct(on1, on2), 0),
      "Vector3OrthoNormalize unit + orthogonal: " & $on1 & " " & $on2)
var onz1 = vec3(0, 0, 0)
var onz2 = vec3(1, 0, 0)
Vector3OrthoNormalize(onz1, onz2)
check(onz1 == vec3(0, 0, 0),
      "Vector3OrthoNormalize zero v1 stays zero (raylib)")
check(approx3(Vector3Transform(vec3(1, 1, 1),
              MatrixMultiply(MatrixScale(2, 2, 2),
                             MatrixTranslate(1, 2, 3))), vec3(3, 4, 5)),
      "Vector3Transform")
let qz90 = QuaternionFromAxisAngle(vec3(0, 0, 1), PI_F / 2)
check(approx3(Vector3RotateByQuaternion(vec3(1, 0, 0), qz90),
              vec3(0, 1, 0)), "Vector3RotateByQuaternion")
check(approx3(Vector3RotateByAxisAngle(vec3(1, 0, 0), vec3(0, 0, 5),
              PI_F / 2), vec3(0, 1, 0)),
      "Vector3RotateByAxisAngle (axis normalized inside)")
check(Vector3MoveTowards(vec3(0, 0, 0), vec3(0, 3, 4), 10) ==
      vec3(0, 3, 4), "Vector3MoveTowards reaches target")
check(approx3(Vector3MoveTowards(vec3(0, 0, 0), vec3(0, 3, 4), 2.5'f32),
              vec3(0, 1.5'f32, 2)), "Vector3MoveTowards partial")
check(Vector3Lerp(vec3(0, 0, 0), vec3(2, 4, 6), 0.5'f32) == vec3(1, 2, 3),
      "Vector3Lerp")
check(approx3(Vector3CubicHermite(vec3(0, 0, 0), vec3(1, 0, 0),
              vec3(1, 0, 0), vec3(1, 0, 0), 0.5'f32), vec3(0.5'f32, 0, 0)),
      "Vector3CubicHermite midpoint")
check(approx3(Vector3CubicHermite(vec3(0, 0, 0), vec3(0, 3, 0),
              vec3(1, 0, 0), vec3(0, 3, 0), 0), vec3(0, 0, 0)) and
      approx3(Vector3CubicHermite(vec3(0, 0, 0), vec3(0, 3, 0),
              vec3(1, 0, 0), vec3(0, 3, 0), 1), vec3(1, 0, 0)),
      "Vector3CubicHermite endpoints")
check(approx3(Vector3Reflect(vec3(1, -1, 0), vec3(0, 1, 0)),
              vec3(1, 1, 0)), "Vector3Reflect")
check(Vector3Min(vec3(1, 5, 3), vec3(2, 4, 3)) == vec3(1, 4, 3) and
      Vector3Max(vec3(1, 5, 3), vec3(2, 4, 3)) == vec3(2, 5, 3),
      "Vector3Min/Max")
check(approx3(Vector3Barycenter(vec3(0.25'f32, 0.25'f32, 0),
              vec3(0, 0, 0), vec3(1, 0, 0), vec3(0, 1, 0)),
              vec3(0.5'f32, 0.25'f32, 0.25'f32)), "Vector3Barycenter")
let proj = MatrixPerspective(PI_F / 2, 1, 0.1, 100)
let view = MatrixLookAt(vec3(0, 0, 5), vec3(0, 0, 0), vec3(0, 1, 0))
let world = vec3(0.5'f32, -0.25'f32, 0)
let matVP = MatrixMultiply(view, proj) # as inside Vector3Unproject
let clip = Vector3Transform(world, matVP)
let clipW = matVP.m3 * world.x + matVP.m7 * world.y +
            matVP.m11 * world.z + matVP.m15
let unproj = Vector3Unproject(
  vec3(clip.x / clipW, clip.y / clipW, clip.z / clipW), proj, view)
check(approx3(unproj, world, 1e-4'f32),
      "Vector3Unproject inverts proj*view transform: " & $unproj)
let f3 = Vector3ToFloatV(vec3(1, 2, 3))
check(f3.v == [1.0'f32, 2, 3] and Vector3ToFloat(vec3(4, 5, 6)) ==
      [4.0'f32, 5, 6], "Vector3ToFloatV / Vector3ToFloat")
let inv3 = Vector3Invert(vec3(2, 0, -4))
check(inv3.x == 0.5'f32 and inv3.y == inf32 and inv3.z == -0.25'f32,
      "Vector3Invert (1/0 = inf)")
check(Vector3Clamp(vec3(-5, 15, 5), vec3(0, 0, 0), vec3(10, 10, 10)) ==
      vec3(0, 10, 5), "Vector3Clamp")
check(approx3(Vector3ClampValue(vec3(0, 3, 4), 0, 2.5'f32),
              vec3(0, 1.5'f32, 2)), "Vector3ClampValue")
check(Vector3Equals(vec3(1, 2, 3), vec3(1, 2, 3)) and
      not Vector3Equals(vec3(1, 2, 3), vec3(1, 2, 4)), "Vector3Equals")
check(approx3(Vector3Refract(vec3(0, -1, 0), vec3(0, 1, 0), 0.5'f32),
              vec3(0, -1, 0)), "Vector3Refract normal incidence")
check(Vector3Refract(vec3(1, 0, 0), vec3(0, 1, 0), 2) == vec3(0, 0, 0),
      "Vector3Refract total internal reflection returns zero (raylib)")

echo "== Vector4 =="
check(Vector4Zero() == vec4(0, 0, 0, 0) and
      Vector4One() == vec4(1, 1, 1, 1), "Vector4Zero/One")
check(Vector4Add(vec4(1, 2, 3, 4), vec4(5, 6, 7, 8)) == vec4(6, 8, 10, 12),
      "Vector4Add")
check(Vector4AddValue(vec4(1, 2, 3, 4), 1) == vec4(2, 3, 4, 5),
      "Vector4AddValue")
check(Vector4Subtract(vec4(5, 6, 7, 8), vec4(1, 2, 3, 4)) ==
      vec4(4, 4, 4, 4), "Vector4Subtract")
check(Vector4SubtractValue(vec4(5, 6, 7, 8), 1) == vec4(4, 5, 6, 7),
      "Vector4SubtractValue")
check(Vector4Length(vec4(1, 2, 2, 4)) == 5, "Vector4Length")
check(Vector4LengthSqr(vec4(1, 2, 2, 4)) == 25, "Vector4LengthSqr")
check(Vector4DotProduct(vec4(1, 2, 3, 4), vec4(5, 6, 7, 8)) == 70,
      "Vector4DotProduct")
check(Vector4Distance(vec4(0, 0, 0, 0), vec4(1, 2, 2, 4)) == 5,
      "Vector4Distance")
check(Vector4DistanceSqr(vec4(0, 0, 0, 0), vec4(1, 2, 2, 4)) == 25,
      "Vector4DistanceSqr")
check(Vector4Scale(vec4(1, -2, 3, -4), 2) == vec4(2, -4, 6, -8),
      "Vector4Scale")
check(Vector4Multiply(vec4(1, 2, 3, 4), vec4(5, 6, 7, 8)) ==
      vec4(5, 12, 21, 32), "Vector4Multiply")
check(Vector4Negate(vec4(1, -2, 3, -4)) == vec4(-1, 2, -3, 4),
      "Vector4Negate")
let div4 = Vector4Divide(vec4(1, 0, 4, 9), vec4(0, 0, 2, 3))
check(div4.x == inf32 and div4.y != div4.y and div4.z == 2 and div4.w == 3,
      "Vector4Divide by zero: inf/NaN (raylib)")
check(approx4(Vector4Normalize(vec4(0, 0, 3, 4)),
              vec4(0, 0, 0.6'f32, 0.8'f32)), "Vector4Normalize")
check(Vector4Normalize(vec4(0, 0, 0, 0)) == vec4(0, 0, 0, 0),
      "Vector4Normalize zero vector stays zero (raylib)")
check(Vector4Min(vec4(1, 5, 3, 9), vec4(2, 4, 3, 8)) == vec4(1, 4, 3, 8) and
      Vector4Max(vec4(1, 5, 3, 9), vec4(2, 4, 3, 8)) == vec4(2, 5, 3, 9),
      "Vector4Min/Max")
check(Vector4Lerp(vec4(0, 0, 0, 0), vec4(2, 4, 6, 8), 0.5'f32) ==
      vec4(1, 2, 3, 4), "Vector4Lerp")
check(Vector4MoveTowards(vec4(0, 0, 0, 0), vec4(0, 0, 3, 4), 10) ==
      vec4(0, 0, 3, 4), "Vector4MoveTowards reaches target")
check(approx4(Vector4MoveTowards(vec4(0, 0, 0, 0), vec4(0, 0, 3, 4),
              2.5'f32), vec4(0, 0, 1.5'f32, 2)),
      "Vector4MoveTowards partial")
let inv4 = Vector4Invert(vec4(2, 0, -4, 1))
check(inv4.x == 0.5'f32 and inv4.y == inf32 and inv4.w == 1,
      "Vector4Invert (1/0 = inf)")
check(Vector4Equals(vec4(1, 2, 3, 4), vec4(1, 2, 3, 4)) and
      not Vector4Equals(vec4(1, 2, 3, 4), vec4(1, 2, 3, 5)),
      "Vector4Equals")

echo "== Matrix =="
let ident = MatrixIdentity()
check(approxM(MatrixMultiply(ident, ident), ident), "MatrixIdentity")
check(MatrixDeterminant(ident) == 1 and
      approx(MatrixDeterminant(MatrixScale(2, 3, 4)), 24),
      "MatrixDeterminant")
check(MatrixTrace(ident) == 4 and
      approx(MatrixTrace(MatrixScale(2, 3, 4)), 10), "MatrixTrace")
let tr = MatrixTranslate(1, 2, 3)
check(tr.m12 == 1 and tr.m13 == 2 and tr.m14 == 3,
      "MatrixTranslate puts translation in m12/m13/m14")
let trT = MatrixTranspose(tr)
check(trT.m3 == 1 and trT.m7 == 2 and trT.m11 == 3 and trT.m12 == 0,
      "MatrixTranspose")
check(approxM(MatrixTranspose(trT), tr), "MatrixTranspose twice = original")
let mA = MatrixMultiply(MatrixTranslate(1, -2, 3),
         MatrixMultiply(MatrixRotateY(0.7'f32), MatrixScale(2, 3, 4)))
check(approxM(MatrixMultiply(mA, MatrixInvert(mA)), ident, 1e-4'f32),
      "MatrixInvert: M * inverse(M) = I")
let singInv = MatrixInvert(MatrixScale(1, 1, 0))
check(singInv.m0 != singInv.m0 or singInv.m0 == inf32 or
      singInv.m10 == inf32 or singInv.m10 != singInv.m10,
      "MatrixInvert singular matrix: inf/NaN, no exception (raylib)")
let ident2 = MatrixAdd(ident, ident)
check(ident2.m0 == 2 and ident2.m5 == 2 and ident2.m10 == 2 and
      ident2.m15 == 2 and approxM(MatrixSubtract(ident, ident), Matrix()),
      "MatrixAdd/Subtract")
check(approxM(MatrixMultiply(MatrixTranslate(1, 0, 0),
              MatrixTranslate(0, 2, 0)), MatrixTranslate(1, 2, 0)),
      "MatrixMultiply translations compose")
check(approx3(Vector3Transform(vec3(1, 0, 0), MatrixRotateZ(PI_F / 2)),
              vec3(0, 1, 0)), "MatrixRotateZ 90 degrees")
check(approx3(Vector3Transform(vec3(0, 1, 0), MatrixRotateX(PI_F / 2)),
              vec3(0, 0, 1)), "MatrixRotateX 90 degrees")
check(approx3(Vector3Transform(vec3(0, 0, 1), MatrixRotateY(PI_F / 2)),
              vec3(1, 0, 0)), "MatrixRotateY 90 degrees")
check(approx3(Vector3Transform(vec3(1, 0, 0),
              MatrixRotate(vec3(0, 0, 2), PI_F / 2)), vec3(0, 1, 0)),
      "MatrixRotate around axis (normalized inside)")
let eul = vec3(0.3'f32, -0.5'f32, 0.9'f32)
check(approxM(MatrixRotateXYZ(eul),
              MatrixMultiply(MatrixRotateZ(eul.z),
              MatrixMultiply(MatrixRotateY(eul.y),
                             MatrixRotateX(eul.x))), 1e-5'f32),
      "MatrixRotateXYZ = Multiply(Rz, Multiply(Ry, Rx))")
check(approxM(MatrixRotateZYX(eul),
              MatrixMultiply(MatrixRotateX(eul.x),
              MatrixMultiply(MatrixRotateY(eul.y),
                             MatrixRotateZ(eul.z))), 1e-5'f32),
      "MatrixRotateZYX = Multiply(Rx, Multiply(Ry, Rz))")
let sc = MatrixScale(2, 3, 4)
check(sc.m0 == 2 and sc.m5 == 3 and sc.m10 == 4 and sc.m15 == 1,
      "MatrixScale diagonal")
let fr = MatrixFrustum(-1, 1, -1, 1, 1, 10)
check(approx(fr.m0, 1) and approx(fr.m5, 1) and approx(fr.m11, -1) and
      approx(fr.m10, -11.0'f32 / 9) and approx(fr.m14, -20.0'f32 / 9),
      "MatrixFrustum symmetric")
let pe = MatrixPerspective(PI_F / 2, 2, 1, 11)
check(approx(pe.m5, 1, 1e-4'f32) and approx(pe.m0, 0.5'f32, 1e-4'f32) and
      approx(pe.m11, -1), "MatrixPerspective fovY=90, aspect=2")
let orM = MatrixOrtho(-2, 2, -1, 1, 0.1, 10)
check(approx(orM.m0, 0.5'f32) and approx(orM.m5, 1) and
      approx(orM.m15, 1) and approx(orM.m12, 0), "MatrixOrtho")
let look = MatrixLookAt(vec3(0, 0, 5), vec3(0, 0, 0), vec3(0, 1, 0))
check(approx3(Vector3Transform(vec3(0, 0, 5), look), vec3(0, 0, 0)) and
      approx3(Vector3Transform(vec3(0, 0, 0), look), vec3(0, 0, -5)),
      "MatrixLookAt eye->origin, target->-Z")
let f16 = MatrixToFloatV(tr)
check(f16.v[0] == 1 and f16.v[12] == 1 and f16.v[13] == 2 and
      f16.v[14] == 3 and f16.v[15] == 1,
      "MatrixToFloatV order m0..m15")
check(MatrixToFloat(tr) == f16.v, "MatrixToFloat macro equivalent")

echo "== Quaternion =="
let qi = QuaternionIdentity()
check(qi == vec4(0, 0, 0, 1), "QuaternionIdentity")
check(QuaternionAdd(vec4(1, 2, 3, 4), vec4(5, 6, 7, 8)) ==
      vec4(6, 8, 10, 12), "QuaternionAdd")
check(QuaternionAddValue(vec4(1, 2, 3, 4), 1) == vec4(2, 3, 4, 5),
      "QuaternionAddValue")
check(QuaternionSubtract(vec4(5, 6, 7, 8), vec4(1, 2, 3, 4)) ==
      vec4(4, 4, 4, 4), "QuaternionSubtract")
check(QuaternionSubtractValue(vec4(5, 6, 7, 8), 1) == vec4(4, 5, 6, 7),
      "QuaternionSubtractValue")
check(QuaternionLength(vec4(1, 2, 2, 4)) == 5, "QuaternionLength")
check(approx4(QuaternionNormalize(vec4(0, 0, 3, 4)),
              vec4(0, 0, 0.6'f32, 0.8'f32)), "QuaternionNormalize")
check(QuaternionNormalize(vec4(0, 0, 0, 0)) == vec4(0, 0, 0, 0),
      "QuaternionNormalize zero stays zero (raylib)")
let q1 = QuaternionFromAxisAngle(vec3(0, 0, 1), 0.6'f32)
let qInv = QuaternionInvert(q1)
check(approx4(QuaternionMultiply(q1, qInv), qi, 1e-5'f32),
      "QuaternionInvert: q * inverse(q) = identity")
check(QuaternionInvert(vec4(0, 0, 0, 0)) == vec4(0, 0, 0, 0),
      "QuaternionInvert zero stays zero (raylib)")
check(approx4(QuaternionMultiply(qz90, qz90),
              QuaternionFromAxisAngle(vec3(0, 0, 1), PI_F), 1e-5'f32),
      "QuaternionMultiply composes rotations")
check(QuaternionScale(vec4(1, -2, 3, -4), 2) == vec4(2, -4, 6, -8),
      "QuaternionScale")
let qdiv = QuaternionDivide(vec4(1, 0, 4, 9), vec4(0, 0, 2, 3))
check(qdiv.x == inf32 and qdiv.y != qdiv.y and qdiv.z == 2,
      "QuaternionDivide component-wise, by zero: inf/NaN (raylib)")
check(QuaternionLerp(qi, vec4(0, 0, 1, 1), 0.5'f32) ==
      vec4(0, 0, 0.5'f32, 1), "QuaternionLerp (not normalized)")
let qHalf = QuaternionFromAxisAngle(vec3(0, 0, 1), PI_F / 2)
let nlerpMid = QuaternionNlerp(qi, qHalf, 0.5'f32)
check(approx(QuaternionLength(nlerpMid), 1) and
      approx3(Vector3RotateByQuaternion(vec3(1, 0, 0), nlerpMid),
              vec3(sqrt(0.5'f32), sqrt(0.5'f32), 0), 1e-4'f32),
      "QuaternionNlerp midpoint is unit, rotates 45 degrees")
let slerpMid = QuaternionSlerp(qi, qHalf, 0.5'f32)
check(approx(QuaternionLength(slerpMid), 1) and
      approx3(Vector3RotateByQuaternion(vec3(1, 0, 0), slerpMid),
              vec3(sqrt(0.5'f32), sqrt(0.5'f32), 0), 1e-4'f32),
      "QuaternionSlerp midpoint rotates 45 degrees")
check(approx4(QuaternionSlerp(q1, q1, 0.5'f32), q1, 1e-4'f32),
      "QuaternionSlerp same quaternion")
check(approx4(QuaternionSlerp(qi, vec4(0, 0, 0, -1), 0.5'f32), qi, 1e-4'f32),
      "QuaternionSlerp to negated identity stays identity")
let herm = QuaternionCubicHermiteSpline(qi, vec4(0, 0, 0, 0),
                                        qHalf, vec4(0, 0, 0, 0), 0)
check(approx4(herm, qi), "QuaternionCubicHermiteSpline t=0 endpoint")
let herm1 = QuaternionCubicHermiteSpline(qi, vec4(0, 0, 0, 0),
                                         qHalf, vec4(0, 0, 0, 0), 1)
check(approx4(herm1, qHalf), "QuaternionCubicHermiteSpline t=1 endpoint")
let qFromTo = QuaternionFromVector3ToVector3(vec3(1, 0, 0), vec3(0, 1, 0))
check(approx3(Vector3RotateByQuaternion(vec3(1, 0, 0), qFromTo),
              vec3(0, 1, 0), 1e-4'f32),
      "QuaternionFromVector3ToVector3 X->Y")
let qOpp = QuaternionFromVector3ToVector3(vec3(1, 0, 0), vec3(-1, 0, 0))
check(qOpp == vec4(0, 0, 0, 0),
      "QuaternionFromVector3ToVector3 opposite vectors: zero " &
      "quaternion, a known raylib limitation")
let qSame = QuaternionFromVector3ToVector3(vec3(1, 0, 0), vec3(1, 0, 0))
check(approx4(qSame, qi, 1e-4'f32),
      "QuaternionFromVector3ToVector3 same vector = identity")
for axis in [vec3(1, 0, 0), vec3(0, 1, 0), vec3(0, 0, 1),
             Vector3Normalize(vec3(1, 2, 3))]:
  let q = QuaternionFromAxisAngle(axis, 2.4'f32)
  let qBack = QuaternionFromMatrix(QuaternionToMatrix(q))
  check(QuaternionEquals(q, qBack),
        "QuaternionFromMatrix/ToMatrix round-trip axis " & $axis)
check(approxM(QuaternionToMatrix(qi), ident), "QuaternionToMatrix identity")
check(approxM(QuaternionToMatrix(qz90), MatrixRotateZ(PI_F / 2), 1e-5'f32),
      "QuaternionToMatrix matches MatrixRotateZ")
let qAxis = QuaternionFromAxisAngle(vec3(0, 0, 7), PI_F / 3)
check(approx(qAxis.z, 0.5'f32) and approx(qAxis.w, cos(PI_F / 6)),
      "QuaternionFromAxisAngle normalizes axis")
var outAxis: Vector3
var outAngle: float32
QuaternionToAxisAngle(qAxis, outAxis, outAngle)
check(approx3(outAxis, vec3(0, 0, 1), 1e-4'f32) and
      approx(outAngle, PI_F / 3, 1e-4'f32), "QuaternionToAxisAngle")
QuaternionToAxisAngle(qi, outAxis, outAngle)
check(outAxis == vec3(1, 0, 0) and outAngle == 0,
      "QuaternionToAxisAngle identity: axis (1,0,0), angle 0 (raylib)")
QuaternionToAxisAngle(vec4(0, 0, 0, 2), outAxis, outAngle)
check(outAngle == 0, "QuaternionToAxisAngle normalizes w > 1 (raylib)")
let qEul = QuaternionFromEuler(0.3'f32, -0.5'f32, 0.9'f32)
let eulBack = QuaternionToEuler(qEul)
check(approx3(eulBack, vec3(0.3'f32, -0.5'f32, 0.9'f32), 1e-4'f32),
      "QuaternionFromEuler/ToEuler round-trip (x=pitch, y=yaw, " &
      "z=roll): " & $eulBack)
check(approx4(QuaternionTransform(qi, MatrixTranslate(1, 2, 3)),
              vec4(1, 2, 3, 1)),
      "QuaternionTransform applies matrix to (x,y,z,w)")
check(QuaternionEquals(q1, q1) and
      QuaternionEquals(q1, QuaternionScale(q1, -1)) and
      not QuaternionEquals(q1, qi),
      "QuaternionEquals: q equals -q (raylib)")

echo "== MatrixDecompose =="
# raylib convention: Multiply(R, Multiply(S, T)) is the composition
# MatrixDecompose inverts (rotate, then scale, then translate).
let mComp = MatrixMultiply(MatrixRotateY(0.8'f32),
            MatrixMultiply(MatrixScale(2, 3, 4),
                           MatrixTranslate(5, -6, 7)))
var dTrans, dScale: Vector3
var dRot: Quaternion
MatrixDecompose(mComp, dTrans, dRot, dScale)
check(approx3(dTrans, vec3(5, -6, 7), 1e-4'f32),
      "MatrixDecompose translation: " & $dTrans)
check(approx3(dScale, vec3(2, 3, 4), 1e-4'f32),
      "MatrixDecompose scale: " & $dScale)
check(QuaternionEquals(dRot,
        QuaternionFromAxisAngle(vec3(0, 1, 0), 0.8'f32)),
      "MatrixDecompose rotation: " & $dRot)
var nTrans, nScale: Vector3
var nRot: Quaternion
MatrixDecompose(MatrixScale(-2, 3, 4), nTrans, nRot, nScale)
check(approx3(nScale, vec3(-2, -3, -4)),
      "MatrixDecompose negative determinant negates scale (raylib): " &
      $nScale)
check(QuaternionEquals(nRot, vec4(1, 0, 0, 0)),
      "MatrixDecompose mirrored rotation = 180 deg about X: " & $nRot)
var zTrans, zScale: Vector3
var zRot: Quaternion
MatrixDecompose(MatrixMultiply(MatrixScale(0, 0, 0), ident),
                zTrans, zRot, zScale)
check(zTrans == vec3(0, 0, 0) and zScale == vec3(0, 0, 0) and
      zRot == qi,
      "MatrixDecompose zero matrix: identity rotation (raylib)")
echo fmt"result: {checks - failures}/{checks} checks passed"
quit(if failures == 0: 0 else: 1)
