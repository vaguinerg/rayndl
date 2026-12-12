## raymath.nim — complete raymath API (raylib 5.5, raymath.h):
## scalar utils and Vector2/Vector3/Vector4/Matrix/Quaternion math.
##
## Every function below is a statement-by-statement port of the
## reference implementation in raymath.h, so semantics (including
## edge cases such as division by zero producing inf/NaN, and the
## exact formulas used) match raylib exactly. Angles are in radians.
##
## Adaptations from the C API:
## - `float` -> `float32`, `double` -> `float64` (MatrixFrustum,
##   MatrixPerspective, MatrixOrtho keep double precision inputs).
## - The `*Equals` functions and FloatEquals return `bool`
##   (C returns int 0/1).
## - Out-pointer parameters become `var` parameters:
##   Vector3OrthoNormalize, QuaternionToAxisAngle, MatrixDecompose.
## - float3/float16 become Float3/Float16; the MatrixToFloat and
##   Vector3ToFloat macros become procs returning the float array.
## - Parameters named `end`/`from` keep their raylib names via
##   backticks, as elsewhere in rayndl.
##
## Matrix layout is raylib's: fields are named m0..m15 in
## column-major semantic order (m12/m13/m14 are the translation),
## exactly as in types.nim.

import std/math
import ./types

const EPSILON* = 0.000001'f32
  ## raymath epsilon, used by the *Equals functions.

type
  Float3* = object
    ## Helper type for Vector3ToFloatV (C: float3).
    v*: array[3, float32]
  Float16* = object
    ## Helper type for MatrixToFloatV (C: float16).
    v*: array[16, float32]
  float3* = Float3   ## C name (raymath.h float3), alias of Float3.
  float16* = Float16 ## C name (raymath.h float16), alias of Float16.

# C fminf/fmaxf semantics: if one operand is NaN, the other is
# returned (Nim's min/max do not guarantee this for both orders).
proc fminf(a, b: float32): float32 {.inline.} =
  if a != a: b elif b != b: a else: min(a, b)
proc fmaxf(a, b: float32): float32 {.inline.} =
  if a != a: b elif b != b: a else: max(a, b)

# --------------------------------------------------------------------------
# Module Functions Definition - Utils math
# --------------------------------------------------------------------------

proc Clamp*(value: float32, min: float32, max: float32): float32 {.inline.} =
  ## Clamp float value
  result = (if (value < min): min else: value)
  if result > max:
    result = max

proc Lerp*(start: float32, `end`: float32, amount: float32): float32 {.inline.} =
  ## Calculate linear interpolation between two floats
  result = start + amount * (`end` - start)

proc Normalize*(value: float32, start: float32, `end`: float32): float32 {.inline.} =
  ## Normalize input value within input range
  result = (value - start) / (`end` - start)

proc Remap*(value: float32, inputStart: float32, inputEnd: float32, outputStart: float32,
            outputEnd: float32): float32 {.inline.} =
  ## Remap input value within input range to output range
  result = (value - inputStart) / (inputEnd - inputStart) * (outputEnd - outputStart) +
      outputStart

proc Wrap*(value: float32, min: float32, max: float32): float32 {.inline.} =
  ## Wrap input value from min to max
  result = value - (max - min) * floor((value - min) / (max - min))

proc FloatEquals*(x: float32, y: float32): bool {.inline.} =
  ## Check whether two given floats are almost equal
  result = (abs(x - y)) <= (EPSILON * fmaxf(1.0'f32, fmaxf(abs(x), abs(y))))
# --------------------------------------------------------------------------
# Module Functions Definition - Vector2 math
# --------------------------------------------------------------------------

proc Vector2Zero*(): Vector2 {.inline.} =
  ## Vector with components value 0.0f
  result = Vector2(x: 0.0'f32, y: 0.0'f32)

proc Vector2One*(): Vector2 {.inline.} =
  ## Vector with components value 1.0f
  result = Vector2(x: 1.0'f32, y: 1.0'f32)

proc Vector2Add*(v1: Vector2, v2: Vector2): Vector2 {.inline.} =
  ## Add two vectors (v1 + v2)
  result = Vector2(x: v1.x + v2.x, y: v1.y + v2.y)

proc Vector2AddValue*(v: Vector2, add: float32): Vector2 {.inline.} =
  ## Add vector and float value
  result = Vector2(x: v.x + add, y: v.y + add)

proc Vector2Subtract*(v1: Vector2, v2: Vector2): Vector2 {.inline.} =
  ## Subtract two vectors (v1 - v2)
  result = Vector2(x: v1.x - v2.x, y: v1.y - v2.y)

proc Vector2SubtractValue*(v: Vector2, sub: float32): Vector2 {.inline.} =
  ## Subtract vector by float value
  result = Vector2(x: v.x - sub, y: v.y - sub)

proc Vector2Length*(v: Vector2): float32 {.inline.} =
  ## Calculate vector length
  result = sqrt((v.x * v.x) + (v.y * v.y))

proc Vector2LengthSqr*(v: Vector2): float32 {.inline.} =
  ## Calculate vector square length
  result = (v.x * v.x) + (v.y * v.y)

proc Vector2DotProduct*(v1: Vector2, v2: Vector2): float32 {.inline.} =
  ## Calculate two vectors dot product
  result = (v1.x * v2.x + v1.y * v2.y)

proc Vector2Distance*(v1: Vector2, v2: Vector2): float32 {.inline.} =
  ## Calculate distance between two vectors
  result = sqrt((v1.x - v2.x) * (v1.x - v2.x) + (v1.y - v2.y) * (v1.y - v2.y))

proc Vector2DistanceSqr*(v1: Vector2, v2: Vector2): float32 {.inline.} =
  ## Calculate square distance between two vectors
  result = ((v1.x - v2.x) * (v1.x - v2.x) + (v1.y - v2.y) * (v1.y - v2.y))

proc Vector2Angle*(v1: Vector2, v2: Vector2): float32 {.inline.} =
  ## Calculate angle between two vectors
  ## NOTE: Angle is calculated from origin point (0, 0)
  result = 0.0'f32
  var dot: float32 = v1.x * v2.x + v1.y * v2.y
  var det: float32 = v1.x * v2.y - v1.y * v2.x
  result = arctan2(det, dot)

proc Vector2LineAngle*(start: Vector2, `end`: Vector2): float32 {.inline.} =
  ## Calculate angle defined by a two vectors line
  ## NOTE: Parameters need to be normalized
  ## Current implementation should be aligned with glm::angle
  result = 0.0'f32
  # TODO(10/9/2023): Currently angles move clockwise, determine if this is wanted behavior
  result = -arctan2(`end`.y - start.y, `end`.x - start.x)

proc Vector2Scale*(v: Vector2, scale: float32): Vector2 {.inline.} =
  ## Scale vector (multiply by value)
  result = Vector2(x: v.x * scale, y: v.y * scale)

proc Vector2Multiply*(v1: Vector2, v2: Vector2): Vector2 {.inline.} =
  ## Multiply vector by vector
  result = Vector2(x: v1.x * v2.x, y: v1.y * v2.y)

proc Vector2Negate*(v: Vector2): Vector2 {.inline.} =
  ## Negate vector
  result = Vector2(x: -v.x, y: -v.y)

proc Vector2Divide*(v1: Vector2, v2: Vector2): Vector2 {.inline.} =
  ## Divide vector by vector
  result = Vector2(x: v1.x / v2.x, y: v1.y / v2.y)

proc Vector2Normalize*(v: Vector2): Vector2 {.inline.} =
  ## Normalize provided vector
  result = Vector2()
  var length: float32 = sqrt((v.x * v.x) + (v.y * v.y))
  if length > 0:
    var ilength: float32 = 1.0'f32 / length
    result.x = v.x * ilength
    result.y = v.y * ilength

proc Vector2Transform*(v: Vector2, mat: Matrix): Vector2 {.inline.} =
  ## Transforms a Vector2 by a given Matrix
  result = Vector2()
  var x: float32 = v.x
  var y: float32 = v.y
  var z: float32 = 0
  result.x = mat.m0 * x + mat.m4 * y + mat.m8 * z + mat.m12
  result.y = mat.m1 * x + mat.m5 * y + mat.m9 * z + mat.m13

proc Vector2Lerp*(v1: Vector2, v2: Vector2, amount: float32): Vector2 {.inline.} =
  ## Calculate linear interpolation between two vectors
  result = Vector2()
  result.x = v1.x + amount * (v2.x - v1.x)
  result.y = v1.y + amount * (v2.y - v1.y)

proc Vector2Reflect*(v: Vector2, normal: Vector2): Vector2 {.inline.} =
  ## Calculate reflected vector to normal
  result = Vector2()
  var dotProduct: float32 = (v.x * normal.x + v.y * normal.y)  # Dot product
  result.x = v.x - (2.0'f32 * normal.x) * dotProduct
  result.y = v.y - (2.0'f32 * normal.y) * dotProduct

proc Vector2Min*(v1: Vector2, v2: Vector2): Vector2 {.inline.} =
  ## Get min value for each pair of components
  result = Vector2()
  result.x = fminf(v1.x, v2.x)
  result.y = fminf(v1.y, v2.y)

proc Vector2Max*(v1: Vector2, v2: Vector2): Vector2 {.inline.} =
  ## Get max value for each pair of components
  result = Vector2()
  result.x = fmaxf(v1.x, v2.x)
  result.y = fmaxf(v1.y, v2.y)

proc Vector2Rotate*(v: Vector2, angle: float32): Vector2 {.inline.} =
  ## Rotate vector by angle
  result = Vector2()
  var cosres: float32 = cos(angle)
  var sinres: float32 = sin(angle)
  result.x = v.x * cosres - v.y * sinres
  result.y = v.x * sinres + v.y * cosres

proc Vector2MoveTowards*(v: Vector2, target: Vector2,
    maxDistance: float32): Vector2 {.inline.} =
  ## Move Vector towards target
  result = Vector2()
  var dx: float32 = target.x - v.x
  var dy: float32 = target.y - v.y
  var value: float32 = (dx * dx) + (dy * dy)
  if (value == 0) or ((maxDistance >= 0) and (value <= maxDistance * maxDistance)):
    return target
  var dist: float32 = sqrt(value)
  result.x = v.x + dx / dist * maxDistance
  result.y = v.y + dy / dist * maxDistance

proc Vector2Invert*(v: Vector2): Vector2 {.inline.} =
  ## Invert the given vector
  result = Vector2(x: 1.0'f32 / v.x, y: 1.0'f32 / v.y)

proc Vector2Clamp*(v: Vector2, min: Vector2, max: Vector2): Vector2 {.inline.} =
  ## Clamp the components of the vector between
  ## min and max values specified by the given vectors
  result = Vector2()
  result.x = fminf(max.x, fmaxf(min.x, v.x))
  result.y = fminf(max.y, fmaxf(min.y, v.y))

proc Vector2ClampValue*(v: Vector2, min: float32, max: float32): Vector2 {.inline.} =
  ## Clamp the magnitude of the vector between two min and max values
  result = v
  var length: float32 = (v.x * v.x) + (v.y * v.y)
  if length > 0.0'f32:
    length = sqrt(length)
    var scale: float32 = 1  # By default, 1 as the neutral element.
    if length < min:
      scale = min / length
    elif length > max:
      scale = max / length
    result.x = v.x * scale
    result.y = v.y * scale

proc Vector2Equals*(p: Vector2, q: Vector2): bool {.inline.} =
  ## Check whether two given vectors are almost equal
  result = ((abs(p.x - q.x)) <= (EPSILON * fmaxf(1.0'f32, fmaxf(abs(p.x), abs(q.x))))) and
      ((abs(p.y - q.y)) <= (EPSILON * fmaxf(1.0'f32, fmaxf(abs(p.y), abs(q.y)))))

proc Vector2Refract*(v: Vector2, n: Vector2, r: float32): Vector2 {.inline.} =
  ## Compute the direction of a refracted ray
  ## v: normalized direction of the incoming ray
  ## n: normalized normal vector of the interface of two optical media
  ## r: ratio of the refractive index of the medium from where the ray comes
  ## to the refractive index of the medium on the other side of the surface
  var v = v
  result = Vector2()
  var dot: float32 = v.x * n.x + v.y * n.y
  var d: float32 = 1.0'f32 - r * r * (1.0'f32 - dot * dot)
  if d >= 0.0'f32:
    d = sqrt(d)
    v.x = r * v.x - (r * dot + d) * n.x
    v.y = r * v.y - (r * dot + d) * n.y
    result = v
# --------------------------------------------------------------------------
# Module Functions Definition - Vector3 math
# --------------------------------------------------------------------------

proc Vector3Zero*(): Vector3 {.inline.} =
  ## Vector with components value 0.0f
  result = Vector3(x: 0.0'f32, y: 0.0'f32, z: 0.0'f32)

proc Vector3One*(): Vector3 {.inline.} =
  ## Vector with components value 1.0f
  result = Vector3(x: 1.0'f32, y: 1.0'f32, z: 1.0'f32)

proc Vector3Add*(v1: Vector3, v2: Vector3): Vector3 {.inline.} =
  ## Add two vectors
  result = Vector3(x: v1.x + v2.x, y: v1.y + v2.y, z: v1.z + v2.z)

proc Vector3AddValue*(v: Vector3, add: float32): Vector3 {.inline.} =
  ## Add vector and float value
  result = Vector3(x: v.x + add, y: v.y + add, z: v.z + add)

proc Vector3Subtract*(v1: Vector3, v2: Vector3): Vector3 {.inline.} =
  ## Subtract two vectors
  result = Vector3(x: v1.x - v2.x, y: v1.y - v2.y, z: v1.z - v2.z)

proc Vector3SubtractValue*(v: Vector3, sub: float32): Vector3 {.inline.} =
  ## Subtract vector by float value
  result = Vector3(x: v.x - sub, y: v.y - sub, z: v.z - sub)

proc Vector3Scale*(v: Vector3, scalar: float32): Vector3 {.inline.} =
  ## Multiply vector by scalar
  result = Vector3(x: v.x * scalar, y: v.y * scalar, z: v.z * scalar)

proc Vector3Multiply*(v1: Vector3, v2: Vector3): Vector3 {.inline.} =
  ## Multiply vector by vector
  result = Vector3(x: v1.x * v2.x, y: v1.y * v2.y, z: v1.z * v2.z)

proc Vector3CrossProduct*(v1: Vector3, v2: Vector3): Vector3 {.inline.} =
  ## Calculate two vectors cross product
  result = Vector3(x: v1.y * v2.z - v1.z * v2.y, y: v1.z * v2.x - v1.x * v2.z, z: v1.x * v2.y -
      v1.y * v2.x)

proc Vector3Perpendicular*(v: Vector3): Vector3 {.inline.} =
  ## Calculate one vector perpendicular vector
  result = Vector3()
  var min: float32 = abs(v.x)
  var cardinalAxis: Vector3 = Vector3(x: 1.0'f32, y: 0.0'f32, z: 0.0'f32)
  if abs(v.y) < min:
    min = abs(v.y)
    var tmp: Vector3 = Vector3(x: 0.0'f32, y: 1.0'f32, z: 0.0'f32)
    cardinalAxis = tmp
  if abs(v.z) < min:
    var tmp: Vector3 = Vector3(x: 0.0'f32, y: 0.0'f32, z: 1.0'f32)
    cardinalAxis = tmp
  result.x = v.y * cardinalAxis.z - v.z * cardinalAxis.y
  result.y = v.z * cardinalAxis.x - v.x * cardinalAxis.z
  result.z = v.x * cardinalAxis.y - v.y * cardinalAxis.x

proc Vector3Length*(v: Vector3): float32 {.inline.} =
  ## Calculate vector length
  result = sqrt(v.x * v.x + v.y * v.y + v.z * v.z)

proc Vector3LengthSqr*(v: Vector3): float32 {.inline.} =
  ## Calculate vector square length
  result = v.x * v.x + v.y * v.y + v.z * v.z

proc Vector3DotProduct*(v1: Vector3, v2: Vector3): float32 {.inline.} =
  ## Calculate two vectors dot product
  result = (v1.x * v2.x + v1.y * v2.y + v1.z * v2.z)

proc Vector3Distance*(v1: Vector3, v2: Vector3): float32 {.inline.} =
  ## Calculate distance between two vectors
  result = 0.0'f32
  var dx: float32 = v2.x - v1.x
  var dy: float32 = v2.y - v1.y
  var dz: float32 = v2.z - v1.z
  result = sqrt(dx * dx + dy * dy + dz * dz)

proc Vector3DistanceSqr*(v1: Vector3, v2: Vector3): float32 {.inline.} =
  ## Calculate square distance between two vectors
  result = 0.0'f32
  var dx: float32 = v2.x - v1.x
  var dy: float32 = v2.y - v1.y
  var dz: float32 = v2.z - v1.z
  result = dx * dx + dy * dy + dz * dz

proc Vector3Angle*(v1: Vector3, v2: Vector3): float32 {.inline.} =
  ## Calculate angle between two vectors
  result = 0.0'f32
  var cross: Vector3 = Vector3(x: v1.y * v2.z - v1.z * v2.y, y: v1.z * v2.x - v1.x * v2.z,
      z: v1.x * v2.y - v1.y * v2.x)
  var len: float32 = sqrt(cross.x * cross.x + cross.y * cross.y + cross.z * cross.z)
  var dot: float32 = (v1.x * v2.x + v1.y * v2.y + v1.z * v2.z)
  result = arctan2(len, dot)

proc Vector3Negate*(v: Vector3): Vector3 {.inline.} =
  ## Negate provided vector (invert direction)
  result = Vector3(x: -v.x, y: -v.y, z: -v.z)

proc Vector3Divide*(v1: Vector3, v2: Vector3): Vector3 {.inline.} =
  ## Divide vector by vector
  result = Vector3(x: v1.x / v2.x, y: v1.y / v2.y, z: v1.z / v2.z)

proc Vector3Normalize*(v: Vector3): Vector3 {.inline.} =
  ## Normalize provided vector
  result = v
  var length: float32 = sqrt(v.x * v.x + v.y * v.y + v.z * v.z)
  if length != 0.0'f32:
    var ilength: float32 = 1.0'f32 / length
    result.x *= ilength
    result.y *= ilength
    result.z *= ilength

proc Vector3Project*(v1: Vector3, v2: Vector3): Vector3 {.inline.} =
  ## Calculate the projection of the vector v1 on to v2
  result = Vector3()
  var v1dv2: float32 = (v1.x * v2.x + v1.y * v2.y + v1.z * v2.z)
  var v2dv2: float32 = (v2.x * v2.x + v2.y * v2.y + v2.z * v2.z)
  var mag: float32 = v1dv2 / v2dv2
  result.x = v2.x * mag
  result.y = v2.y * mag
  result.z = v2.z * mag

proc Vector3Reject*(v1: Vector3, v2: Vector3): Vector3 {.inline.} =
  ## Calculate the rejection of the vector v1 on to v2
  result = Vector3()
  var v1dv2: float32 = (v1.x * v2.x + v1.y * v2.y + v1.z * v2.z)
  var v2dv2: float32 = (v2.x * v2.x + v2.y * v2.y + v2.z * v2.z)
  var mag: float32 = v1dv2 / v2dv2
  result.x = v1.x - (v2.x * mag)
  result.y = v1.y - (v2.y * mag)
  result.z = v1.z - (v2.z * mag)

proc Vector3OrthoNormalize*(v1: var Vector3, v2: var Vector3) {.inline.} =
  ## Orthonormalize provided vectors
  ## Makes vectors normalized and orthogonal to each other
  ## Gram-Schmidt function implementation
  var length: float32 = 0.0'f32
  var ilength: float32 = 0.0'f32
  # Vector3Normalize(*v1);
  var v: Vector3 = v1
  length = sqrt(v.x * v.x + v.y * v.y + v.z * v.z)
  if length == 0.0'f32:
    length = 1.0'f32
  ilength = 1.0'f32 / length
  v1.x *= ilength
  v1.y *= ilength
  v1.z *= ilength
  # Vector3CrossProduct(*v1, *v2)
  var vn1: Vector3 = Vector3(x: v1.y * v2.z - v1.z * v2.y, y: v1.z * v2.x - v1.x * v2.z,
      z: v1.x * v2.y - v1.y * v2.x)
  # Vector3Normalize(vn1);
  v = vn1
  length = sqrt(v.x * v.x + v.y * v.y + v.z * v.z)
  if length == 0.0'f32:
    length = 1.0'f32
  ilength = 1.0'f32 / length
  vn1.x *= ilength
  vn1.y *= ilength
  vn1.z *= ilength
  # Vector3CrossProduct(vn1, *v1)
  var vn2: Vector3 = Vector3(x: vn1.y * v1.z - vn1.z * v1.y, y: vn1.z * v1.x - vn1.x * v1.z,
      z: vn1.x * v1.y - vn1.y * v1.x)
  v2 = vn2

proc Vector3Transform*(v: Vector3, mat: Matrix): Vector3 {.inline.} =
  ## Transforms a Vector3 by a given Matrix
  result = Vector3()
  var x: float32 = v.x
  var y: float32 = v.y
  var z: float32 = v.z
  result.x = mat.m0 * x + mat.m4 * y + mat.m8 * z + mat.m12
  result.y = mat.m1 * x + mat.m5 * y + mat.m9 * z + mat.m13
  result.z = mat.m2 * x + mat.m6 * y + mat.m10 * z + mat.m14

proc Vector3RotateByQuaternion*(v: Vector3, q: Quaternion): Vector3 {.inline.} =
  ## Transform a vector by quaternion rotation
  result = Vector3()
  result.x = v.x * (q.x * q.x + q.w * q.w - q.y * q.y - q.z * q.z) + v.y * (2 * q.x * q.y - 2 *
      q.w * q.z) + v.z * (2 * q.x * q.z + 2 * q.w * q.y)
  result.y = v.x * (2 * q.w * q.z + 2 * q.x * q.y) + v.y * (q.w * q.w - q.x * q.x + q.y * q.y -
      q.z * q.z) + v.z * (-2 * q.w * q.x + 2 * q.y * q.z)
  result.z = v.x * (-2 * q.w * q.y + 2 * q.x * q.z) + v.y * (2 * q.w * q.x + 2 * q.y * q.z) +
      v.z * (q.w * q.w - q.x * q.x - q.y * q.y + q.z * q.z)

proc Vector3RotateByAxisAngle*(v: Vector3, axis: Vector3, angle: float32): Vector3 {.inline.} =
  ## Rotates a vector around an axis
  var axis = axis
  var angle = angle
  # Using Euler-Rodrigues Formula
  # Ref.: https://en.wikipedia.org/w/index.php?title=Euler%E2%80%93Rodrigues_formula
  result = v
  # Vector3Normalize(axis);
  var length: float32 = sqrt(axis.x * axis.x + axis.y * axis.y + axis.z * axis.z)
  if length == 0.0'f32:
    length = 1.0'f32
  var ilength: float32 = 1.0'f32 / length
  axis.x *= ilength
  axis.y *= ilength
  axis.z *= ilength
  angle /= 2.0'f32
  var a: float32 = sin(angle)
  var b: float32 = axis.x * a
  var c: float32 = axis.y * a
  var d: float32 = axis.z * a
  a = cos(angle)
  var w: Vector3 = Vector3(x: b, y: c, z: d)
  # Vector3CrossProduct(w, v)
  var wv: Vector3 = Vector3(x: w.y * v.z - w.z * v.y, y: w.z * v.x - w.x * v.z, z: w.x * v.y -
      w.y * v.x)
  # Vector3CrossProduct(w, wv)
  var wwv: Vector3 = Vector3(x: w.y * wv.z - w.z * wv.y, y: w.z * wv.x - w.x * wv.z, z: w.x *
      wv.y - w.y * wv.x)
  # Vector3Scale(wv, 2*a)
  a *= 2
  wv.x *= a
  wv.y *= a
  wv.z *= a
  # Vector3Scale(wwv, 2)
  wwv.x *= 2
  wwv.y *= 2
  wwv.z *= 2
  result.x += wv.x
  result.y += wv.y
  result.z += wv.z
  result.x += wwv.x
  result.y += wwv.y
  result.z += wwv.z

proc Vector3MoveTowards*(v: Vector3, target: Vector3,
    maxDistance: float32): Vector3 {.inline.} =
  ## Move Vector towards target
  result = Vector3()
  var dx: float32 = target.x - v.x
  var dy: float32 = target.y - v.y
  var dz: float32 = target.z - v.z
  var value: float32 = (dx * dx) + (dy * dy) + (dz * dz)
  if (value == 0) or ((maxDistance >= 0) and (value <= maxDistance * maxDistance)):
    return target
  var dist: float32 = sqrt(value)
  result.x = v.x + dx / dist * maxDistance
  result.y = v.y + dy / dist * maxDistance
  result.z = v.z + dz / dist * maxDistance

proc Vector3Lerp*(v1: Vector3, v2: Vector3, amount: float32): Vector3 {.inline.} =
  ## Calculate linear interpolation between two vectors
  result = Vector3()
  result.x = v1.x + amount * (v2.x - v1.x)
  result.y = v1.y + amount * (v2.y - v1.y)
  result.z = v1.z + amount * (v2.z - v1.z)

proc Vector3CubicHermite*(v1: Vector3, tangent1: Vector3, v2: Vector3, tangent2: Vector3,
                          amount: float32): Vector3 {.inline.} =
  ## Calculate cubic hermite interpolation between two vectors and their tangents
  ## as described in the GLTF 2.0 specification: https://registry.khronos.org/glTF/specs/2.0/glTF-2.0.html#interpolation-cubic
  result = Vector3()
  var amountPow2: float32 = amount * amount
  var amountPow3: float32 = amount * amount * amount
  result.x = (2 * amountPow3 - 3 * amountPow2 + 1) * v1.x + (amountPow3 - 2 * amountPow2 +
      amount) * tangent1.x + (-2 * amountPow3 + 3 * amountPow2) * v2.x + (amountPow3 -
      amountPow2) * tangent2.x
  result.y = (2 * amountPow3 - 3 * amountPow2 + 1) * v1.y + (amountPow3 - 2 * amountPow2 +
      amount) * tangent1.y + (-2 * amountPow3 + 3 * amountPow2) * v2.y + (amountPow3 -
      amountPow2) * tangent2.y
  result.z = (2 * amountPow3 - 3 * amountPow2 + 1) * v1.z + (amountPow3 - 2 * amountPow2 +
      amount) * tangent1.z + (-2 * amountPow3 + 3 * amountPow2) * v2.z + (amountPow3 -
      amountPow2) * tangent2.z

proc Vector3Reflect*(v: Vector3, normal: Vector3): Vector3 {.inline.} =
  ## Calculate reflected vector to normal
  result = Vector3()
  # I is the original vector
  # N is the normal of the incident plane
  # R = I - (2*N*(DotProduct[I, N]))
  var dotProduct: float32 = (v.x * normal.x + v.y * normal.y + v.z * normal.z)
  result.x = v.x - (2.0'f32 * normal.x) * dotProduct
  result.y = v.y - (2.0'f32 * normal.y) * dotProduct
  result.z = v.z - (2.0'f32 * normal.z) * dotProduct

proc Vector3Min*(v1: Vector3, v2: Vector3): Vector3 {.inline.} =
  ## Get min value for each pair of components
  result = Vector3()
  result.x = fminf(v1.x, v2.x)
  result.y = fminf(v1.y, v2.y)
  result.z = fminf(v1.z, v2.z)

proc Vector3Max*(v1: Vector3, v2: Vector3): Vector3 {.inline.} =
  ## Get max value for each pair of components
  result = Vector3()
  result.x = fmaxf(v1.x, v2.x)
  result.y = fmaxf(v1.y, v2.y)
  result.z = fmaxf(v1.z, v2.z)

proc Vector3Barycenter*(p: Vector3, a: Vector3, b: Vector3, c: Vector3): Vector3 {.inline.} =
  ## Compute barycenter coordinates (u, v, w) for point p with respect to triangle (a, b, c)
  ## NOTE: Assumes P is on the plane of the triangle
  result = Vector3()
  var v0: Vector3 = Vector3(x: b.x - a.x, y: b.y - a.y, z: b.z - a.z)  # Vector3Subtract(b, a)
  var v1: Vector3 = Vector3(x: c.x - a.x, y: c.y - a.y, z: c.z - a.z)  # Vector3Subtract(c, a)
  var v2: Vector3 = Vector3(x: p.x - a.x, y: p.y - a.y, z: p.z - a.z)  # Vector3Subtract(p, a)
  var d00: float32 = (v0.x * v0.x + v0.y * v0.y + v0.z * v0.z)  # Vector3DotProduct(v0, v0)
  var d01: float32 = (v0.x * v1.x + v0.y * v1.y + v0.z * v1.z)  # Vector3DotProduct(v0, v1)
  var d11: float32 = (v1.x * v1.x + v1.y * v1.y + v1.z * v1.z)  # Vector3DotProduct(v1, v1)
  var d20: float32 = (v2.x * v0.x + v2.y * v0.y + v2.z * v0.z)  # Vector3DotProduct(v2, v0)
  var d21: float32 = (v2.x * v1.x + v2.y * v1.y + v2.z * v1.z)  # Vector3DotProduct(v2, v1)
  var denom: float32 = d00 * d11 - d01 * d01
  result.y = (d11 * d20 - d01 * d21) / denom
  result.z = (d00 * d21 - d01 * d20) / denom
  result.x = 1.0'f32 - (result.z + result.y)

proc Vector3Unproject*(source: Vector3, projection: Matrix, view: Matrix): Vector3 {.inline.} =
  ## Projects a Vector3 from screen space into object space
  ## NOTE: We are avoiding calling other raymath functions despite available
  result = Vector3()
  # Calculate unprojected matrix (multiply view matrix by projection matrix) and invert it
  var matViewProj: Matrix = Matrix(m0: view.m0 * projection.m0 + view.m1 * projection.m4 +
      view.m2 * projection.m8 + view.m3 * projection.m12, m4: view.m0 * projection.m1 +
      view.m1 * projection.m5 + view.m2 * projection.m9 + view.m3 *
      projection.m13, m8: view.m0 * projection.m2 + view.m1 * projection.m6 + view.m2 *
      projection.m10 + view.m3 * projection.m14, m12: view.m0 * projection.m3 + view.m1 *
      projection.m7 + view.m2 * projection.m11 + view.m3 *
      projection.m15,
              m1: view.m4 * projection.m0 + view.m5 * projection.m4 +
      view.m6 * projection.m8 + view.m7 * projection.m12, m5: view.m4 * projection.m1 +
      view.m5 * projection.m5 + view.m6 * projection.m9 + view.m7 *
      projection.m13, m9: view.m4 * projection.m2 + view.m5 * projection.m6 + view.m6 *
      projection.m10 + view.m7 * projection.m14, m13: view.m4 * projection.m3 + view.m5 *
      projection.m7 + view.m6 * projection.m11 + view.m7 *
      projection.m15,
              m2: view.m8 * projection.m0 + view.m9 * projection.m4 +
      view.m10 * projection.m8 + view.m11 * projection.m12, m6: view.m8 * projection.m1 +
      view.m9 * projection.m5 + view.m10 * projection.m9 + view.m11 *
      projection.m13, m10: view.m8 * projection.m2 + view.m9 * projection.m6 + view.m10 *
      projection.m10 + view.m11 * projection.m14, m14: view.m8 * projection.m3 + view.m9 *
      projection.m7 + view.m10 * projection.m11 + view.m11 *
      projection.m15,
              m3: view.m12 * projection.m0 + view.m13 * projection.m4 +
      view.m14 * projection.m8 + view.m15 * projection.m12, m7: view.m12 * projection.m1 +
      view.m13 * projection.m5 + view.m14 * projection.m9 + view.m15 *
      projection.m13, m11: view.m12 * projection.m2 + view.m13 * projection.m6 + view.m14 *
      projection.m10 + view.m15 * projection.m14, m15: view.m12 * projection.m3 + view.m13 *
      projection.m7 + view.m14 * projection.m11 + view.m15 * projection.m15)
  # Calculate inverted matrix -> MatrixInvert(matViewProj);
  # Cache the matrix values (speed optimization)
  var a00: float32 = matViewProj.m0
  var a01: float32 = matViewProj.m1
  var a02: float32 = matViewProj.m2
  var a03: float32 = matViewProj.m3
  var a10: float32 = matViewProj.m4
  var a11: float32 = matViewProj.m5
  var a12: float32 = matViewProj.m6
  var a13: float32 = matViewProj.m7
  var a20: float32 = matViewProj.m8
  var a21: float32 = matViewProj.m9
  var a22: float32 = matViewProj.m10
  var a23: float32 = matViewProj.m11
  var a30: float32 = matViewProj.m12
  var a31: float32 = matViewProj.m13
  var a32: float32 = matViewProj.m14
  var a33: float32 = matViewProj.m15
  var b00: float32 = a00 * a11 - a01 * a10
  var b01: float32 = a00 * a12 - a02 * a10
  var b02: float32 = a00 * a13 - a03 * a10
  var b03: float32 = a01 * a12 - a02 * a11
  var b04: float32 = a01 * a13 - a03 * a11
  var b05: float32 = a02 * a13 - a03 * a12
  var b06: float32 = a20 * a31 - a21 * a30
  var b07: float32 = a20 * a32 - a22 * a30
  var b08: float32 = a20 * a33 - a23 * a30
  var b09: float32 = a21 * a32 - a22 * a31
  var b10: float32 = a21 * a33 - a23 * a31
  var b11: float32 = a22 * a33 - a23 * a32
  # Calculate the invert determinant (inlined to avoid double-caching)
  var invDet: float32 = 1.0'f32 / (b00 * b11 - b01 * b10 + b02 * b09 + b03 * b08 - b04 * b07 +
      b05 * b06)
  var matViewProjInv: Matrix = Matrix(m0: (a11 * b11 - a12 * b10 + a13 * b09) * invDet,
      m4: (-a01 * b11 + a02 * b10 - a03 * b09) * invDet, m8: (a31 * b05 - a32 * b04 + a33 *
      b03) * invDet, m12: (-a21 * b05 + a22 * b04 - a23 * b03) *
      invDet,
              m1: (-a10 * b11 + a12 * b08 - a13 * b07) * invDet, m5: (a00 * b11 -
      a02 * b08 + a03 * b07) * invDet, m9: (-a30 * b05 + a32 * b02 - a33 * b01) *
      invDet, m13: (a20 * b05 - a22 * b02 + a23 * b01) * invDet,
              m2: (a10 * b10 -
      a11 * b08 + a13 * b06) * invDet, m6: (-a00 * b10 + a01 * b08 - a03 * b06) *
      invDet, m10: (a30 * b04 - a31 * b02 + a33 * b00) * invDet, m14: (-a20 * b04 + a21 * b02 -
      a23 * b00) * invDet,
              m3: (-a10 * b09 + a11 * b07 - a12 * b06) *
      invDet, m7: (a00 * b09 - a01 * b07 + a02 * b06) * invDet, m11: (-a30 * b03 + a31 * b01 -
      a32 * b00) * invDet, m15: (a20 * b03 - a21 * b01 + a22 * b00) * invDet)
  # Create quaternion from source point
  var quat: Quaternion = Quaternion(x: source.x, y: source.y, z: source.z, w: 1.0'f32)
  # Multiply quat point by unprojecte matrix
  var qtransformed: Quaternion = Quaternion(x: matViewProjInv.m0 * quat.x + matViewProjInv.m4 *
      quat.y + matViewProjInv.m8 * quat.z + matViewProjInv.m12 * quat.w, y: matViewProjInv.m1 *
      quat.x + matViewProjInv.m5 * quat.y + matViewProjInv.m9 * quat.z + matViewProjInv.m13 *
      quat.w, z: matViewProjInv.m2 * quat.x + matViewProjInv.m6 * quat.y + matViewProjInv.m10 *
      quat.z + matViewProjInv.m14 * quat.w, w: matViewProjInv.m3 * quat.x + matViewProjInv.m7 *
      quat.y + matViewProjInv.m11 * quat.z + matViewProjInv.m15 * quat.w)
  # Normalized world points in vectors
  result.x = qtransformed.x / qtransformed.w
  result.y = qtransformed.y / qtransformed.w
  result.z = qtransformed.z / qtransformed.w

proc Vector3ToFloatV*(v: Vector3): Float3 {.inline.} =
  ## Get Vector3 as float array
  var buffer: Float3 = Float3()
  buffer.v[0] = v.x
  buffer.v[1] = v.y
  buffer.v[2] = v.z
  return buffer

proc Vector3Invert*(v: Vector3): Vector3 {.inline.} =
  ## Invert the given vector
  result = Vector3(x: 1.0'f32 / v.x, y: 1.0'f32 / v.y, z: 1.0'f32 / v.z)

proc Vector3Clamp*(v: Vector3, min: Vector3, max: Vector3): Vector3 {.inline.} =
  ## Clamp the components of the vector between
  ## min and max values specified by the given vectors
  result = Vector3()
  result.x = fminf(max.x, fmaxf(min.x, v.x))
  result.y = fminf(max.y, fmaxf(min.y, v.y))
  result.z = fminf(max.z, fmaxf(min.z, v.z))

proc Vector3ClampValue*(v: Vector3, min: float32, max: float32): Vector3 {.inline.} =
  ## Clamp the magnitude of the vector between two values
  result = v
  var length: float32 = (v.x * v.x) + (v.y * v.y) + (v.z * v.z)
  if length > 0.0'f32:
    length = sqrt(length)
    var scale: float32 = 1  # By default, 1 as the neutral element.
    if length < min:
      scale = min / length
    elif length > max:
      scale = max / length
    result.x = v.x * scale
    result.y = v.y * scale
    result.z = v.z * scale

proc Vector3Equals*(p: Vector3, q: Vector3): bool {.inline.} =
  ## Check whether two given vectors are almost equal
  result = ((abs(p.x - q.x)) <= (EPSILON * fmaxf(1.0'f32, fmaxf(abs(p.x), abs(q.x))))) and
      ((abs(p.y - q.y)) <= (EPSILON * fmaxf(1.0'f32, fmaxf(abs(p.y), abs(q.y))))) and
      ((abs(p.z - q.z)) <= (EPSILON * fmaxf(1.0'f32, fmaxf(abs(p.z), abs(q.z)))))

proc Vector3Refract*(v: Vector3, n: Vector3, r: float32): Vector3 {.inline.} =
  ## Compute the direction of a refracted ray
  ## v: normalized direction of the incoming ray
  ## n: normalized normal vector of the interface of two optical media
  ## r: ratio of the refractive index of the medium from where the ray comes
  ## to the refractive index of the medium on the other side of the surface
  var v = v
  result = Vector3()
  var dot: float32 = v.x * n.x + v.y * n.y + v.z * n.z
  var d: float32 = 1.0'f32 - r * r * (1.0'f32 - dot * dot)
  if d >= 0.0'f32:
    d = sqrt(d)
    v.x = r * v.x - (r * dot + d) * n.x
    v.y = r * v.y - (r * dot + d) * n.y
    v.z = r * v.z - (r * dot + d) * n.z
    result = v
# --------------------------------------------------------------------------
# Module Functions Definition - Vector4 math
# --------------------------------------------------------------------------

proc Vector4Zero*(): Vector4 {.inline.} =
  result = Vector4(x: 0.0'f32, y: 0.0'f32, z: 0.0'f32, w: 0.0'f32)

proc Vector4One*(): Vector4 {.inline.} =
  result = Vector4(x: 1.0'f32, y: 1.0'f32, z: 1.0'f32, w: 1.0'f32)

proc Vector4Add*(v1: Vector4, v2: Vector4): Vector4 {.inline.} =
  result = Vector4(x: v1.x + v2.x, y: v1.y + v2.y, z: v1.z + v2.z, w: v1.w + v2.w)

proc Vector4AddValue*(v: Vector4, add: float32): Vector4 {.inline.} =
  result = Vector4(x: v.x + add, y: v.y + add, z: v.z + add, w: v.w + add)

proc Vector4Subtract*(v1: Vector4, v2: Vector4): Vector4 {.inline.} =
  result = Vector4(x: v1.x - v2.x, y: v1.y - v2.y, z: v1.z - v2.z, w: v1.w - v2.w)

proc Vector4SubtractValue*(v: Vector4, add: float32): Vector4 {.inline.} =
  result = Vector4(x: v.x - add, y: v.y - add, z: v.z - add, w: v.w - add)

proc Vector4Length*(v: Vector4): float32 {.inline.} =
  result = sqrt((v.x * v.x) + (v.y * v.y) + (v.z * v.z) + (v.w * v.w))

proc Vector4LengthSqr*(v: Vector4): float32 {.inline.} =
  result = (v.x * v.x) + (v.y * v.y) + (v.z * v.z) + (v.w * v.w)

proc Vector4DotProduct*(v1: Vector4, v2: Vector4): float32 {.inline.} =
  result = (v1.x * v2.x + v1.y * v2.y + v1.z * v2.z + v1.w * v2.w)

proc Vector4Distance*(v1: Vector4, v2: Vector4): float32 {.inline.} =
  ## Calculate distance between two vectors
  result = sqrt((v1.x - v2.x) * (v1.x - v2.x) + (v1.y - v2.y) * (v1.y - v2.y) + (v1.z - v2.z) *
      (v1.z - v2.z) + (v1.w - v2.w) * (v1.w - v2.w))

proc Vector4DistanceSqr*(v1: Vector4, v2: Vector4): float32 {.inline.} =
  ## Calculate square distance between two vectors
  result = (v1.x - v2.x) * (v1.x - v2.x) + (v1.y - v2.y) * (v1.y - v2.y) + (v1.z - v2.z) *
      (v1.z - v2.z) + (v1.w - v2.w) * (v1.w - v2.w)

proc Vector4Scale*(v: Vector4, scale: float32): Vector4 {.inline.} =
  result = Vector4(x: v.x * scale, y: v.y * scale, z: v.z * scale, w: v.w * scale)

proc Vector4Multiply*(v1: Vector4, v2: Vector4): Vector4 {.inline.} =
  ## Multiply vector by vector
  result = Vector4(x: v1.x * v2.x, y: v1.y * v2.y, z: v1.z * v2.z, w: v1.w * v2.w)

proc Vector4Negate*(v: Vector4): Vector4 {.inline.} =
  ## Negate vector
  result = Vector4(x: -v.x, y: -v.y, z: -v.z, w: -v.w)

proc Vector4Divide*(v1: Vector4, v2: Vector4): Vector4 {.inline.} =
  ## Divide vector by vector
  result = Vector4(x: v1.x / v2.x, y: v1.y / v2.y, z: v1.z / v2.z, w: v1.w / v2.w)

proc Vector4Normalize*(v: Vector4): Vector4 {.inline.} =
  ## Normalize provided vector
  result = Vector4()
  var length: float32 = sqrt((v.x * v.x) + (v.y * v.y) + (v.z * v.z) + (v.w * v.w))
  if length > 0:
    var ilength: float32 = 1.0'f32 / length
    result.x = v.x * ilength
    result.y = v.y * ilength
    result.z = v.z * ilength
    result.w = v.w * ilength

proc Vector4Min*(v1: Vector4, v2: Vector4): Vector4 {.inline.} =
  ## Get min value for each pair of components
  result = Vector4()
  result.x = fminf(v1.x, v2.x)
  result.y = fminf(v1.y, v2.y)
  result.z = fminf(v1.z, v2.z)
  result.w = fminf(v1.w, v2.w)

proc Vector4Max*(v1: Vector4, v2: Vector4): Vector4 {.inline.} =
  ## Get max value for each pair of components
  result = Vector4()
  result.x = fmaxf(v1.x, v2.x)
  result.y = fmaxf(v1.y, v2.y)
  result.z = fmaxf(v1.z, v2.z)
  result.w = fmaxf(v1.w, v2.w)

proc Vector4Lerp*(v1: Vector4, v2: Vector4, amount: float32): Vector4 {.inline.} =
  ## Calculate linear interpolation between two vectors
  result = Vector4()
  result.x = v1.x + amount * (v2.x - v1.x)
  result.y = v1.y + amount * (v2.y - v1.y)
  result.z = v1.z + amount * (v2.z - v1.z)
  result.w = v1.w + amount * (v2.w - v1.w)

proc Vector4MoveTowards*(v: Vector4, target: Vector4,
    maxDistance: float32): Vector4 {.inline.} =
  ## Move Vector towards target
  result = Vector4()
  var dx: float32 = target.x - v.x
  var dy: float32 = target.y - v.y
  var dz: float32 = target.z - v.z
  var dw: float32 = target.w - v.w
  var value: float32 = (dx * dx) + (dy * dy) + (dz * dz) + (dw * dw)
  if (value == 0) or ((maxDistance >= 0) and (value <= maxDistance * maxDistance)):
    return target
  var dist: float32 = sqrt(value)
  result.x = v.x + dx / dist * maxDistance
  result.y = v.y + dy / dist * maxDistance
  result.z = v.z + dz / dist * maxDistance
  result.w = v.w + dw / dist * maxDistance

proc Vector4Invert*(v: Vector4): Vector4 {.inline.} =
  ## Invert the given vector
  result = Vector4(x: 1.0'f32 / v.x, y: 1.0'f32 / v.y, z: 1.0'f32 / v.z, w: 1.0'f32 / v.w)

proc Vector4Equals*(p: Vector4, q: Vector4): bool {.inline.} =
  ## Check whether two given vectors are almost equal
  result = ((abs(p.x - q.x)) <= (EPSILON * fmaxf(1.0'f32, fmaxf(abs(p.x), abs(q.x))))) and
      ((abs(p.y - q.y)) <= (EPSILON * fmaxf(1.0'f32, fmaxf(abs(p.y), abs(q.y))))) and
      ((abs(p.z - q.z)) <= (EPSILON * fmaxf(1.0'f32, fmaxf(abs(p.z), abs(q.z))))) and
      ((abs(p.w - q.w)) <= (EPSILON * fmaxf(1.0'f32, fmaxf(abs(p.w), abs(q.w)))))
# --------------------------------------------------------------------------
# Module Functions Definition - Matrix math
# --------------------------------------------------------------------------

proc MatrixDeterminant*(mat: Matrix): float32 {.inline.} =
  ## Compute matrix determinant
  result = 0.0'f32
  # Cache the matrix values (speed optimization)
  var a00: float32 = mat.m0
  var a01: float32 = mat.m1
  var a02: float32 = mat.m2
  var a03: float32 = mat.m3
  var a10: float32 = mat.m4
  var a11: float32 = mat.m5
  var a12: float32 = mat.m6
  var a13: float32 = mat.m7
  var a20: float32 = mat.m8
  var a21: float32 = mat.m9
  var a22: float32 = mat.m10
  var a23: float32 = mat.m11
  var a30: float32 = mat.m12
  var a31: float32 = mat.m13
  var a32: float32 = mat.m14
  var a33: float32 = mat.m15
  result = a30 * a21 * a12 * a03 - a20 * a31 * a12 * a03 - a30 * a11 * a22 * a03 + a10 * a31 *
      a22 * a03 + a20 * a11 * a32 * a03 - a10 * a21 * a32 * a03 - a30 * a21 * a02 * a13 + a20 *
      a31 * a02 * a13 + a30 * a01 * a22 * a13 - a00 * a31 * a22 * a13 - a20 * a01 * a32 * a13 +
      a00 * a21 * a32 * a13 + a30 * a11 * a02 * a23 - a10 * a31 * a02 * a23 - a30 * a01 * a12 *
      a23 + a00 * a31 * a12 * a23 + a10 * a01 * a32 * a23 - a00 * a11 * a32 * a23 - a20 * a11 *
      a02 * a33 + a10 * a21 * a02 * a33 + a20 * a01 * a12 * a33 - a00 * a21 * a12 * a33 - a10 *
      a01 * a22 * a33 + a00 * a11 * a22 * a33

proc MatrixTrace*(mat: Matrix): float32 {.inline.} =
  ## Get the trace of the matrix (sum of the values along the diagonal)
  result = (mat.m0 + mat.m5 + mat.m10 + mat.m15)

proc MatrixTranspose*(mat: Matrix): Matrix {.inline.} =
  ## Transposes provided matrix
  result = Matrix()
  result.m0 = mat.m0
  result.m1 = mat.m4
  result.m2 = mat.m8
  result.m3 = mat.m12
  result.m4 = mat.m1
  result.m5 = mat.m5
  result.m6 = mat.m9
  result.m7 = mat.m13
  result.m8 = mat.m2
  result.m9 = mat.m6
  result.m10 = mat.m10
  result.m11 = mat.m14
  result.m12 = mat.m3
  result.m13 = mat.m7
  result.m14 = mat.m11
  result.m15 = mat.m15

proc MatrixInvert*(mat: Matrix): Matrix {.inline.} =
  ## Invert provided matrix
  result = Matrix()
  # Cache the matrix values (speed optimization)
  var a00: float32 = mat.m0
  var a01: float32 = mat.m1
  var a02: float32 = mat.m2
  var a03: float32 = mat.m3
  var a10: float32 = mat.m4
  var a11: float32 = mat.m5
  var a12: float32 = mat.m6
  var a13: float32 = mat.m7
  var a20: float32 = mat.m8
  var a21: float32 = mat.m9
  var a22: float32 = mat.m10
  var a23: float32 = mat.m11
  var a30: float32 = mat.m12
  var a31: float32 = mat.m13
  var a32: float32 = mat.m14
  var a33: float32 = mat.m15
  var b00: float32 = a00 * a11 - a01 * a10
  var b01: float32 = a00 * a12 - a02 * a10
  var b02: float32 = a00 * a13 - a03 * a10
  var b03: float32 = a01 * a12 - a02 * a11
  var b04: float32 = a01 * a13 - a03 * a11
  var b05: float32 = a02 * a13 - a03 * a12
  var b06: float32 = a20 * a31 - a21 * a30
  var b07: float32 = a20 * a32 - a22 * a30
  var b08: float32 = a20 * a33 - a23 * a30
  var b09: float32 = a21 * a32 - a22 * a31
  var b10: float32 = a21 * a33 - a23 * a31
  var b11: float32 = a22 * a33 - a23 * a32
  # Calculate the invert determinant (inlined to avoid double-caching)
  var invDet: float32 = 1.0'f32 / (b00 * b11 - b01 * b10 + b02 * b09 + b03 * b08 - b04 * b07 +
      b05 * b06)
  result.m0 = (a11 * b11 - a12 * b10 + a13 * b09) * invDet
  result.m1 = (-a01 * b11 + a02 * b10 - a03 * b09) * invDet
  result.m2 = (a31 * b05 - a32 * b04 + a33 * b03) * invDet
  result.m3 = (-a21 * b05 + a22 * b04 - a23 * b03) * invDet
  result.m4 = (-a10 * b11 + a12 * b08 - a13 * b07) * invDet
  result.m5 = (a00 * b11 - a02 * b08 + a03 * b07) * invDet
  result.m6 = (-a30 * b05 + a32 * b02 - a33 * b01) * invDet
  result.m7 = (a20 * b05 - a22 * b02 + a23 * b01) * invDet
  result.m8 = (a10 * b10 - a11 * b08 + a13 * b06) * invDet
  result.m9 = (-a00 * b10 + a01 * b08 - a03 * b06) * invDet
  result.m10 = (a30 * b04 - a31 * b02 + a33 * b00) * invDet
  result.m11 = (-a20 * b04 + a21 * b02 - a23 * b00) * invDet
  result.m12 = (-a10 * b09 + a11 * b07 - a12 * b06) * invDet
  result.m13 = (a00 * b09 - a01 * b07 + a02 * b06) * invDet
  result.m14 = (-a30 * b03 + a31 * b01 - a32 * b00) * invDet
  result.m15 = (a20 * b03 - a21 * b01 + a22 * b00) * invDet

proc MatrixIdentity*(): Matrix {.inline.} =
  ## Get identity matrix
  result = Matrix(m0: 1.0'f32, m4: 0.0'f32, m8: 0.0'f32, m12: 0.0'f32,
      m1: 0.0'f32, m5: 1.0'f32, m9: 0.0'f32, m13: 0.0'f32,
              m2: 0.0'f32, m6: 0.0'f32, m10: 1.0'f32, m14: 0.0'f32,
              m3: 0.0'f32, m7: 0.0'f32, m11: 0.0'f32, m15: 1.0'f32)

proc MatrixAdd*(left: Matrix, right: Matrix): Matrix {.inline.} =
  ## Add two matrices
  result = Matrix()
  result.m0 = left.m0 + right.m0
  result.m1 = left.m1 + right.m1
  result.m2 = left.m2 + right.m2
  result.m3 = left.m3 + right.m3
  result.m4 = left.m4 + right.m4
  result.m5 = left.m5 + right.m5
  result.m6 = left.m6 + right.m6
  result.m7 = left.m7 + right.m7
  result.m8 = left.m8 + right.m8
  result.m9 = left.m9 + right.m9
  result.m10 = left.m10 + right.m10
  result.m11 = left.m11 + right.m11
  result.m12 = left.m12 + right.m12
  result.m13 = left.m13 + right.m13
  result.m14 = left.m14 + right.m14
  result.m15 = left.m15 + right.m15

proc MatrixSubtract*(left: Matrix, right: Matrix): Matrix {.inline.} =
  ## Subtract two matrices (left - right)
  result = Matrix()
  result.m0 = left.m0 - right.m0
  result.m1 = left.m1 - right.m1
  result.m2 = left.m2 - right.m2
  result.m3 = left.m3 - right.m3
  result.m4 = left.m4 - right.m4
  result.m5 = left.m5 - right.m5
  result.m6 = left.m6 - right.m6
  result.m7 = left.m7 - right.m7
  result.m8 = left.m8 - right.m8
  result.m9 = left.m9 - right.m9
  result.m10 = left.m10 - right.m10
  result.m11 = left.m11 - right.m11
  result.m12 = left.m12 - right.m12
  result.m13 = left.m13 - right.m13
  result.m14 = left.m14 - right.m14
  result.m15 = left.m15 - right.m15

proc MatrixMultiply*(left: Matrix, right: Matrix): Matrix {.inline.} =
  ## Get two matrix multiplication
  ## NOTE: When multiplying matrices... the order matters!
  result = Matrix()
  result.m0 = left.m0 * right.m0 + left.m1 * right.m4 + left.m2 * right.m8 + left.m3 * right.m12
  result.m1 = left.m0 * right.m1 + left.m1 * right.m5 + left.m2 * right.m9 + left.m3 * right.m13
  result.m2 = left.m0 * right.m2 + left.m1 * right.m6 + left.m2 * right.m10 + left.m3 *
      right.m14
  result.m3 = left.m0 * right.m3 + left.m1 * right.m7 + left.m2 * right.m11 + left.m3 *
      right.m15
  result.m4 = left.m4 * right.m0 + left.m5 * right.m4 + left.m6 * right.m8 + left.m7 * right.m12
  result.m5 = left.m4 * right.m1 + left.m5 * right.m5 + left.m6 * right.m9 + left.m7 * right.m13
  result.m6 = left.m4 * right.m2 + left.m5 * right.m6 + left.m6 * right.m10 + left.m7 *
      right.m14
  result.m7 = left.m4 * right.m3 + left.m5 * right.m7 + left.m6 * right.m11 + left.m7 *
      right.m15
  result.m8 = left.m8 * right.m0 + left.m9 * right.m4 + left.m10 * right.m8 + left.m11 *
      right.m12
  result.m9 = left.m8 * right.m1 + left.m9 * right.m5 + left.m10 * right.m9 + left.m11 *
      right.m13
  result.m10 = left.m8 * right.m2 + left.m9 * right.m6 + left.m10 * right.m10 + left.m11 *
      right.m14
  result.m11 = left.m8 * right.m3 + left.m9 * right.m7 + left.m10 * right.m11 + left.m11 *
      right.m15
  result.m12 = left.m12 * right.m0 + left.m13 * right.m4 + left.m14 * right.m8 + left.m15 *
      right.m12
  result.m13 = left.m12 * right.m1 + left.m13 * right.m5 + left.m14 * right.m9 + left.m15 *
      right.m13
  result.m14 = left.m12 * right.m2 + left.m13 * right.m6 + left.m14 * right.m10 + left.m15 *
      right.m14
  result.m15 = left.m12 * right.m3 + left.m13 * right.m7 + left.m14 * right.m11 + left.m15 *
      right.m15

proc MatrixTranslate*(x: float32, y: float32, z: float32): Matrix {.inline.} =
  ## Get translation matrix
  result = Matrix(m0: 1.0'f32, m4: 0.0'f32, m8: 0.0'f32, m12: x,
              m1: 0.0'f32,
      m5: 1.0'f32, m9: 0.0'f32, m13: y,
              m2: 0.0'f32, m6: 0.0'f32, m10: 1.0'f32, m14: z,
              m3: 0.0'f32, m7: 0.0'f32, m11: 0.0'f32, m15: 1.0'f32)

proc MatrixRotate*(axis: Vector3, angle: float32): Matrix {.inline.} =
  ## Create rotation matrix from axis and angle
  ## NOTE: Angle should be provided in radians
  result = Matrix()
  var x: float32 = axis.x
  var y: float32 = axis.y
  var z: float32 = axis.z
  var lengthSquared: float32 = x * x + y * y + z * z
  if (lengthSquared != 1.0'f32) and (lengthSquared != 0.0'f32):
    var ilength: float32 = 1.0'f32 / sqrt(lengthSquared)
    x *= ilength
    y *= ilength
    z *= ilength
  var sinres: float32 = sin(angle)
  var cosres: float32 = cos(angle)
  var t: float32 = 1.0'f32 - cosres
  result.m0 = x * x * t + cosres
  result.m1 = y * x * t + z * sinres
  result.m2 = z * x * t - y * sinres
  result.m3 = 0.0'f32
  result.m4 = x * y * t - z * sinres
  result.m5 = y * y * t + cosres
  result.m6 = z * y * t + x * sinres
  result.m7 = 0.0'f32
  result.m8 = x * z * t + y * sinres
  result.m9 = y * z * t - x * sinres
  result.m10 = z * z * t + cosres
  result.m11 = 0.0'f32
  result.m12 = 0.0'f32
  result.m13 = 0.0'f32
  result.m14 = 0.0'f32
  result.m15 = 1.0'f32

proc MatrixRotateX*(angle: float32): Matrix {.inline.} =
  ## Get x-rotation matrix
  ## NOTE: Angle must be provided in radians
  result = Matrix(m0: 1.0'f32, m4: 0.0'f32, m8: 0.0'f32, m12: 0.0'f32,
      m1: 0.0'f32, m5: 1.0'f32, m9: 0.0'f32, m13: 0.0'f32,
              m2: 0.0'f32, m6: 0.0'f32, m10: 1.0'f32, m14: 0.0'f32,
              m3: 0.0'f32, m7: 0.0'f32, m11: 0.0'f32, m15: 1.0'f32)  # MatrixIdentity()
  var cosres: float32 = cos(angle)
  var sinres: float32 = sin(angle)
  result.m5 = cosres
  result.m6 = sinres
  result.m9 = -sinres
  result.m10 = cosres

proc MatrixRotateY*(angle: float32): Matrix {.inline.} =
  ## Get y-rotation matrix
  ## NOTE: Angle must be provided in radians
  result = Matrix(m0: 1.0'f32, m4: 0.0'f32, m8: 0.0'f32, m12: 0.0'f32,
      m1: 0.0'f32, m5: 1.0'f32, m9: 0.0'f32, m13: 0.0'f32,
              m2: 0.0'f32, m6: 0.0'f32, m10: 1.0'f32, m14: 0.0'f32,
              m3: 0.0'f32, m7: 0.0'f32, m11: 0.0'f32, m15: 1.0'f32)  # MatrixIdentity()
  var cosres: float32 = cos(angle)
  var sinres: float32 = sin(angle)
  result.m0 = cosres
  result.m2 = -sinres
  result.m8 = sinres
  result.m10 = cosres

proc MatrixRotateZ*(angle: float32): Matrix {.inline.} =
  ## Get z-rotation matrix
  ## NOTE: Angle must be provided in radians
  result = Matrix(m0: 1.0'f32, m4: 0.0'f32, m8: 0.0'f32, m12: 0.0'f32,
      m1: 0.0'f32, m5: 1.0'f32, m9: 0.0'f32, m13: 0.0'f32,
              m2: 0.0'f32, m6: 0.0'f32, m10: 1.0'f32, m14: 0.0'f32,
              m3: 0.0'f32, m7: 0.0'f32, m11: 0.0'f32, m15: 1.0'f32)  # MatrixIdentity()
  var cosres: float32 = cos(angle)
  var sinres: float32 = sin(angle)
  result.m0 = cosres
  result.m1 = sinres
  result.m4 = -sinres
  result.m5 = cosres

proc MatrixRotateXYZ*(angle: Vector3): Matrix {.inline.} =
  ## Get xyz-rotation matrix
  ## NOTE: Angle must be provided in radians
  result = Matrix(m0: 1.0'f32, m4: 0.0'f32, m8: 0.0'f32, m12: 0.0'f32,
      m1: 0.0'f32, m5: 1.0'f32, m9: 0.0'f32, m13: 0.0'f32,
              m2: 0.0'f32, m6: 0.0'f32, m10: 1.0'f32, m14: 0.0'f32,
              m3: 0.0'f32, m7: 0.0'f32, m11: 0.0'f32, m15: 1.0'f32)  # MatrixIdentity()
  var cosz: float32 = cos(-angle.z)
  var sinz: float32 = sin(-angle.z)
  var cosy: float32 = cos(-angle.y)
  var siny: float32 = sin(-angle.y)
  var cosx: float32 = cos(-angle.x)
  var sinx: float32 = sin(-angle.x)
  result.m0 = cosz * cosy
  result.m1 = (cosz * siny * sinx) - (sinz * cosx)
  result.m2 = (cosz * siny * cosx) + (sinz * sinx)
  result.m4 = sinz * cosy
  result.m5 = (sinz * siny * sinx) + (cosz * cosx)
  result.m6 = (sinz * siny * cosx) - (cosz * sinx)
  result.m8 = -siny
  result.m9 = cosy * sinx
  result.m10 = cosy * cosx

proc MatrixRotateZYX*(angle: Vector3): Matrix {.inline.} =
  ## Get zyx-rotation matrix
  ## NOTE: Angle must be provided in radians
  result = Matrix()
  var cz: float32 = cos(angle.z)
  var sz: float32 = sin(angle.z)
  var cy: float32 = cos(angle.y)
  var sy: float32 = sin(angle.y)
  var cx: float32 = cos(angle.x)
  var sx: float32 = sin(angle.x)
  result.m0 = cz * cy
  result.m4 = cz * sy * sx - cx * sz
  result.m8 = sz * sx + cz * cx * sy
  result.m12 = 0
  result.m1 = cy * sz
  result.m5 = cz * cx + sz * sy * sx
  result.m9 = cx * sz * sy - cz * sx
  result.m13 = 0
  result.m2 = -sy
  result.m6 = cy * sx
  result.m10 = cy * cx
  result.m14 = 0
  result.m3 = 0
  result.m7 = 0
  result.m11 = 0
  result.m15 = 1

proc MatrixScale*(x: float32, y: float32, z: float32): Matrix {.inline.} =
  ## Get scaling matrix
  result = Matrix(m0: x, m4: 0.0'f32, m8: 0.0'f32, m12: 0.0'f32,
              m1: 0.0'f32,
      m5: y, m9: 0.0'f32, m13: 0.0'f32,
              m2: 0.0'f32, m6: 0.0'f32, m10: z, m14: 0.0'f32,
              m3: 0.0'f32, m7: 0.0'f32, m11: 0.0'f32, m15: 1.0'f32)

proc MatrixFrustum*(left: float64, right: float64, bottom: float64, top: float64,
                    nearPlane: float64, farPlane: float64): Matrix {.inline.} =
  ## Get perspective projection matrix
  result = Matrix()
  var rl: float32 = float32((right - left))
  var tb: float32 = float32((top - bottom))
  var fn: float32 = float32((farPlane - nearPlane))
  result.m0 = (float32(nearPlane) * 2.0'f32) / rl
  result.m1 = 0.0'f32
  result.m2 = 0.0'f32
  result.m3 = 0.0'f32
  result.m4 = 0.0'f32
  result.m5 = (float32(nearPlane) * 2.0'f32) / tb
  result.m6 = 0.0'f32
  result.m7 = 0.0'f32
  result.m8 = (float32(right) + float32(left)) / rl
  result.m9 = (float32(top) + float32(bottom)) / tb
  result.m10 = -(float32(farPlane) + float32(nearPlane)) / fn
  result.m11 = -1.0'f32
  result.m12 = 0.0'f32
  result.m13 = 0.0'f32
  result.m14 = -(float32(farPlane) * float32(nearPlane) * 2.0'f32) / fn
  result.m15 = 0.0'f32

proc MatrixPerspective*(fovY: float64, aspect: float64, nearPlane: float64,
                        farPlane: float64): Matrix {.inline.} =
  ## Get perspective projection matrix
  ## NOTE: Fovy angle must be provided in radians
  result = Matrix()
  var top: float64 = nearPlane * tan(fovY * 0.5)
  var bottom: float64 = -top
  var right: float64 = top * aspect
  var left: float64 = -right
  # MatrixFrustum(-right, right, -top, top, near, far);
  var rl: float32 = float32((right - left))
  var tb: float32 = float32((top - bottom))
  var fn: float32 = float32((farPlane - nearPlane))
  result.m0 = (float32(nearPlane) * 2.0'f32) / rl
  result.m5 = (float32(nearPlane) * 2.0'f32) / tb
  result.m8 = (float32(right) + float32(left)) / rl
  result.m9 = (float32(top) + float32(bottom)) / tb
  result.m10 = -(float32(farPlane) + float32(nearPlane)) / fn
  result.m11 = -1.0'f32
  result.m14 = -(float32(farPlane) * float32(nearPlane) * 2.0'f32) / fn

proc MatrixOrtho*(left: float64, right: float64, bottom: float64, top: float64,
                  nearPlane: float64, farPlane: float64): Matrix {.inline.} =
  ## Get orthographic projection matrix
  result = Matrix()
  var rl: float32 = float32((right - left))
  var tb: float32 = float32((top - bottom))
  var fn: float32 = float32((farPlane - nearPlane))
  result.m0 = 2.0'f32 / rl
  result.m1 = 0.0'f32
  result.m2 = 0.0'f32
  result.m3 = 0.0'f32
  result.m4 = 0.0'f32
  result.m5 = 2.0'f32 / tb
  result.m6 = 0.0'f32
  result.m7 = 0.0'f32
  result.m8 = 0.0'f32
  result.m9 = 0.0'f32
  result.m10 = -2.0'f32 / fn
  result.m11 = 0.0'f32
  result.m12 = -(float32(left) + float32(right)) / rl
  result.m13 = -(float32(top) + float32(bottom)) / tb
  result.m14 = -(float32(farPlane) + float32(nearPlane)) / fn
  result.m15 = 1.0'f32

proc MatrixLookAt*(eye: Vector3, target: Vector3, up: Vector3): Matrix {.inline.} =
  ## Get camera look-at matrix (view matrix)
  result = Matrix()
  var length: float32 = 0.0'f32
  var ilength: float32 = 0.0'f32
  # Vector3Subtract(eye, target)
  var vz: Vector3 = Vector3(x: eye.x - target.x, y: eye.y - target.y, z: eye.z - target.z)
  # Vector3Normalize(vz)
  var v: Vector3 = vz
  length = sqrt(v.x * v.x + v.y * v.y + v.z * v.z)
  if length == 0.0'f32:
    length = 1.0'f32
  ilength = 1.0'f32 / length
  vz.x *= ilength
  vz.y *= ilength
  vz.z *= ilength
  # Vector3CrossProduct(up, vz)
  var vx: Vector3 = Vector3(x: up.y * vz.z - up.z * vz.y, y: up.z * vz.x - up.x * vz.z,
      z: up.x * vz.y - up.y * vz.x)
  # Vector3Normalize(x)
  v = vx
  length = sqrt(v.x * v.x + v.y * v.y + v.z * v.z)
  if length == 0.0'f32:
    length = 1.0'f32
  ilength = 1.0'f32 / length
  vx.x *= ilength
  vx.y *= ilength
  vx.z *= ilength
  # Vector3CrossProduct(vz, vx)
  var vy: Vector3 = Vector3(x: vz.y * vx.z - vz.z * vx.y, y: vz.z * vx.x - vz.x * vx.z,
      z: vz.x * vx.y - vz.y * vx.x)
  result.m0 = vx.x
  result.m1 = vy.x
  result.m2 = vz.x
  result.m3 = 0.0'f32
  result.m4 = vx.y
  result.m5 = vy.y
  result.m6 = vz.y
  result.m7 = 0.0'f32
  result.m8 = vx.z
  result.m9 = vy.z
  result.m10 = vz.z
  result.m11 = 0.0'f32
  result.m12 = -(vx.x * eye.x + vx.y * eye.y + vx.z * eye.z)  # Vector3DotProduct(vx, eye)
  result.m13 = -(vy.x * eye.x + vy.y * eye.y + vy.z * eye.z)  # Vector3DotProduct(vy, eye)
  result.m14 = -(vz.x * eye.x + vz.y * eye.y + vz.z * eye.z)  # Vector3DotProduct(vz, eye)
  result.m15 = 1.0'f32

proc MatrixToFloatV*(mat: Matrix): Float16 {.inline.} =
  ## Get float array of matrix data
  result = Float16()
  result.v[0] = mat.m0
  result.v[1] = mat.m1
  result.v[2] = mat.m2
  result.v[3] = mat.m3
  result.v[4] = mat.m4
  result.v[5] = mat.m5
  result.v[6] = mat.m6
  result.v[7] = mat.m7
  result.v[8] = mat.m8
  result.v[9] = mat.m9
  result.v[10] = mat.m10
  result.v[11] = mat.m11
  result.v[12] = mat.m12
  result.v[13] = mat.m13
  result.v[14] = mat.m14
  result.v[15] = mat.m15
# --------------------------------------------------------------------------
# Module Functions Definition - Quaternion math
# --------------------------------------------------------------------------

proc QuaternionAdd*(q1: Quaternion, q2: Quaternion): Quaternion {.inline.} =
  ## Add two quaternions
  result = Quaternion(x: q1.x + q2.x, y: q1.y + q2.y, z: q1.z + q2.z, w: q1.w + q2.w)

proc QuaternionAddValue*(q: Quaternion, add: float32): Quaternion {.inline.} =
  ## Add quaternion and float value
  result = Quaternion(x: q.x + add, y: q.y + add, z: q.z + add, w: q.w + add)

proc QuaternionSubtract*(q1: Quaternion, q2: Quaternion): Quaternion {.inline.} =
  ## Subtract two quaternions
  result = Quaternion(x: q1.x - q2.x, y: q1.y - q2.y, z: q1.z - q2.z, w: q1.w - q2.w)

proc QuaternionSubtractValue*(q: Quaternion, sub: float32): Quaternion {.inline.} =
  ## Subtract quaternion and float value
  result = Quaternion(x: q.x - sub, y: q.y - sub, z: q.z - sub, w: q.w - sub)

proc QuaternionIdentity*(): Quaternion {.inline.} =
  ## Get identity quaternion
  result = Quaternion(x: 0.0'f32, y: 0.0'f32, z: 0.0'f32, w: 1.0'f32)

proc QuaternionLength*(q: Quaternion): float32 {.inline.} =
  ## Computes the length of a quaternion
  result = sqrt(q.x * q.x + q.y * q.y + q.z * q.z + q.w * q.w)

proc QuaternionNormalize*(q: Quaternion): Quaternion {.inline.} =
  ## Normalize provided quaternion
  result = Quaternion()
  var length: float32 = sqrt(q.x * q.x + q.y * q.y + q.z * q.z + q.w * q.w)
  if length == 0.0'f32:
    length = 1.0'f32
  var ilength: float32 = 1.0'f32 / length
  result.x = q.x * ilength
  result.y = q.y * ilength
  result.z = q.z * ilength
  result.w = q.w * ilength

proc QuaternionInvert*(q: Quaternion): Quaternion {.inline.} =
  ## Invert provided quaternion
  result = q
  var lengthSq: float32 = q.x * q.x + q.y * q.y + q.z * q.z + q.w * q.w
  if lengthSq != 0.0'f32:
    var invLength: float32 = 1.0'f32 / lengthSq
    result.x *= -invLength
    result.y *= -invLength
    result.z *= -invLength
    result.w *= invLength

proc QuaternionMultiply*(q1: Quaternion, q2: Quaternion): Quaternion {.inline.} =
  ## Calculate two quaternion multiplication
  result = Quaternion()
  var qax: float32 = q1.x
  var qay: float32 = q1.y
  var qaz: float32 = q1.z
  var qaw: float32 = q1.w
  var qbx: float32 = q2.x
  var qby: float32 = q2.y
  var qbz: float32 = q2.z
  var qbw: float32 = q2.w
  result.x = qax * qbw + qaw * qbx + qay * qbz - qaz * qby
  result.y = qay * qbw + qaw * qby + qaz * qbx - qax * qbz
  result.z = qaz * qbw + qaw * qbz + qax * qby - qay * qbx
  result.w = qaw * qbw - qax * qbx - qay * qby - qaz * qbz

proc QuaternionScale*(q: Quaternion, mul: float32): Quaternion {.inline.} =
  ## Scale quaternion by float value
  result = Quaternion()
  result.x = q.x * mul
  result.y = q.y * mul
  result.z = q.z * mul
  result.w = q.w * mul

proc QuaternionDivide*(q1: Quaternion, q2: Quaternion): Quaternion {.inline.} =
  ## Divide two quaternions
  result = Quaternion(x: q1.x / q2.x, y: q1.y / q2.y, z: q1.z / q2.z, w: q1.w / q2.w)

proc QuaternionLerp*(q1: Quaternion, q2: Quaternion, amount: float32): Quaternion {.inline.} =
  ## Calculate linear interpolation between two quaternions
  result = Quaternion()
  result.x = q1.x + amount * (q2.x - q1.x)
  result.y = q1.y + amount * (q2.y - q1.y)
  result.z = q1.z + amount * (q2.z - q1.z)
  result.w = q1.w + amount * (q2.w - q1.w)

proc QuaternionNlerp*(q1: Quaternion, q2: Quaternion, amount: float32): Quaternion {.inline.} =
  ## Calculate slerp-optimized interpolation between two quaternions
  result = Quaternion()
  # QuaternionLerp(q1, q2, amount)
  result.x = q1.x + amount * (q2.x - q1.x)
  result.y = q1.y + amount * (q2.y - q1.y)
  result.z = q1.z + amount * (q2.z - q1.z)
  result.w = q1.w + amount * (q2.w - q1.w)
  # QuaternionNormalize(q);
  var q: Quaternion = result
  var length: float32 = sqrt(q.x * q.x + q.y * q.y + q.z * q.z + q.w * q.w)
  if length == 0.0'f32:
    length = 1.0'f32
  var ilength: float32 = 1.0'f32 / length
  result.x = q.x * ilength
  result.y = q.y * ilength
  result.z = q.z * ilength
  result.w = q.w * ilength

proc QuaternionSlerp*(q1: Quaternion, q2: Quaternion, amount: float32): Quaternion {.inline.} =
  ## Calculates spherical linear interpolation between two quaternions
  var q2 = q2
  result = Quaternion()
  var cosHalfTheta: float32 = q1.x * q2.x + q1.y * q2.y + q1.z * q2.z + q1.w * q2.w
  if cosHalfTheta < 0:
    q2.x = -q2.x
    q2.y = -q2.y
    q2.z = -q2.z
    q2.w = -q2.w
    cosHalfTheta = -cosHalfTheta
  if abs(cosHalfTheta) >= 1.0'f32:
    result = q1
  elif cosHalfTheta > 0.95'f32:
    result = QuaternionNlerp(q1, q2, amount)
  else:
    var halfTheta: float32 = arccos(cosHalfTheta)
    var sinHalfTheta: float32 = sqrt(1.0'f32 - cosHalfTheta * cosHalfTheta)
    if abs(sinHalfTheta) < EPSILON:
      result.x = (q1.x * 0.5'f32 + q2.x * 0.5'f32)
      result.y = (q1.y * 0.5'f32 + q2.y * 0.5'f32)
      result.z = (q1.z * 0.5'f32 + q2.z * 0.5'f32)
      result.w = (q1.w * 0.5'f32 + q2.w * 0.5'f32)
    else:
      var ratioA: float32 = sin((1 - amount) * halfTheta) / sinHalfTheta
      var ratioB: float32 = sin(amount * halfTheta) / sinHalfTheta
      result.x = (q1.x * ratioA + q2.x * ratioB)
      result.y = (q1.y * ratioA + q2.y * ratioB)
      result.z = (q1.z * ratioA + q2.z * ratioB)
      result.w = (q1.w * ratioA + q2.w * ratioB)

proc QuaternionCubicHermiteSpline*(q1: Quaternion, outTangent1: Quaternion, q2: Quaternion,
                                   inTangent2: Quaternion, t: float32): Quaternion {.inline.} =
  ## Calculate quaternion cubic spline interpolation using Cubic Hermite Spline algorithm
  ## as described in the GLTF 2.0 specification: https://registry.khronos.org/glTF/specs/2.0/glTF-2.0.html#interpolation-cubic
  var t2: float32 = t * t
  var t3: float32 = t2 * t
  var h00: float32 = 2 * t3 - 3 * t2 + 1
  var h10: float32 = t3 - 2 * t2 + t
  var h01: float32 = -2 * t3 + 3 * t2
  var h11: float32 = t3 - t2
  var p0: Quaternion = QuaternionScale(q1, h00)
  var m0: Quaternion = QuaternionScale(outTangent1, h10)
  var p1: Quaternion = QuaternionScale(q2, h01)
  var m1: Quaternion = QuaternionScale(inTangent2, h11)
  result = Quaternion()
  result = QuaternionAdd(p0, m0)
  result = QuaternionAdd(result, p1)
  result = QuaternionAdd(result, m1)
  result = QuaternionNormalize(result)

proc QuaternionFromVector3ToVector3*(`from`: Vector3, to: Vector3): Quaternion {.inline.} =
  ## Calculate quaternion based on the rotation from one vector to another
  result = Quaternion()
  var cos2Theta: float32 = (`from`.x * to.x + `from`.y * to.y + `from`.z * to.z)  # Vector3DotProduct(from, to)
  var cross: Vector3 = Vector3(x: `from`.y * to.z - `from`.z * to.y, y: `from`.z * to.x -
      `from`.x * to.z, z: `from`.x * to.y - `from`.y * to.x)  # Vector3CrossProduct(from, to)
  result.x = cross.x
  result.y = cross.y
  result.z = cross.z
  result.w = 1.0'f32 + cos2Theta
  # QuaternionNormalize(q);
  # NOTE: Normalize to essentially nlerp the original and identity to 0.5
  var q: Quaternion = result
  var length: float32 = sqrt(q.x * q.x + q.y * q.y + q.z * q.z + q.w * q.w)
  if length == 0.0'f32:
    length = 1.0'f32
  var ilength: float32 = 1.0'f32 / length
  result.x = q.x * ilength
  result.y = q.y * ilength
  result.z = q.z * ilength
  result.w = q.w * ilength

proc QuaternionFromMatrix*(mat: Matrix): Quaternion {.inline.} =
  ## Get a quaternion for a given rotation matrix
  result = Quaternion()
  var fourWSquaredMinus1: float32 = mat.m0 + mat.m5 + mat.m10
  var fourXSquaredMinus1: float32 = mat.m0 - mat.m5 - mat.m10
  var fourYSquaredMinus1: float32 = mat.m5 - mat.m0 - mat.m10
  var fourZSquaredMinus1: float32 = mat.m10 - mat.m0 - mat.m5
  var biggestIndex: int = 0
  var fourBiggestSquaredMinus1: float32 = fourWSquaredMinus1
  if fourXSquaredMinus1 > fourBiggestSquaredMinus1:
    fourBiggestSquaredMinus1 = fourXSquaredMinus1
    biggestIndex = 1
  if fourYSquaredMinus1 > fourBiggestSquaredMinus1:
    fourBiggestSquaredMinus1 = fourYSquaredMinus1
    biggestIndex = 2
  if fourZSquaredMinus1 > fourBiggestSquaredMinus1:
    fourBiggestSquaredMinus1 = fourZSquaredMinus1
    biggestIndex = 3
  var biggestVal: float32 = sqrt(fourBiggestSquaredMinus1 + 1.0'f32) * 0.5'f32
  var mult: float32 = 0.25'f32 / biggestVal
  case biggestIndex:
  of 0:
    result.w = biggestVal
    result.x = (mat.m6 - mat.m9) * mult
    result.y = (mat.m8 - mat.m2) * mult
    result.z = (mat.m1 - mat.m4) * mult
  of 1:
    result.x = biggestVal
    result.w = (mat.m6 - mat.m9) * mult
    result.y = (mat.m1 + mat.m4) * mult
    result.z = (mat.m8 + mat.m2) * mult
  of 2:
    result.y = biggestVal
    result.w = (mat.m8 - mat.m2) * mult
    result.x = (mat.m1 + mat.m4) * mult
    result.z = (mat.m6 + mat.m9) * mult
  of 3:
    result.z = biggestVal
    result.w = (mat.m1 - mat.m4) * mult
    result.x = (mat.m8 + mat.m2) * mult
    result.y = (mat.m6 + mat.m9) * mult
  else:
    discard  # C switch has no default

proc QuaternionToMatrix*(q: Quaternion): Matrix {.inline.} =
  ## Get a matrix for a given quaternion
  result = Matrix(m0: 1.0'f32, m4: 0.0'f32, m8: 0.0'f32, m12: 0.0'f32,
      m1: 0.0'f32, m5: 1.0'f32, m9: 0.0'f32, m13: 0.0'f32,
              m2: 0.0'f32, m6: 0.0'f32, m10: 1.0'f32, m14: 0.0'f32,
              m3: 0.0'f32, m7: 0.0'f32, m11: 0.0'f32, m15: 1.0'f32)  # MatrixIdentity()
  var a2: float32 = q.x * q.x
  var b2: float32 = q.y * q.y
  var c2: float32 = q.z * q.z
  var ac: float32 = q.x * q.z
  var ab: float32 = q.x * q.y
  var bc: float32 = q.y * q.z
  var ad: float32 = q.w * q.x
  var bd: float32 = q.w * q.y
  var cd: float32 = q.w * q.z
  result.m0 = 1 - 2 * (b2 + c2)
  result.m1 = 2 * (ab + cd)
  result.m2 = 2 * (ac - bd)
  result.m4 = 2 * (ab - cd)
  result.m5 = 1 - 2 * (a2 + c2)
  result.m6 = 2 * (bc + ad)
  result.m8 = 2 * (ac + bd)
  result.m9 = 2 * (bc - ad)
  result.m10 = 1 - 2 * (a2 + b2)

proc QuaternionFromAxisAngle*(axis: Vector3, angle: float32): Quaternion {.inline.} =
  ## Get rotation quaternion for an angle and axis
  ## NOTE: Angle must be provided in radians
  var angle = angle
  var axis = axis
  result = Quaternion(x: 0.0'f32, y: 0.0'f32, z: 0.0'f32, w: 1.0'f32)
  var axisLength: float32 = sqrt(axis.x * axis.x + axis.y * axis.y + axis.z * axis.z)
  if axisLength != 0.0'f32:
    angle *= 0.5'f32
    var length: float32 = 0.0'f32
    var ilength: float32 = 0.0'f32
    # Vector3Normalize(axis)
    length = axisLength
    if length == 0.0'f32:
      length = 1.0'f32
    ilength = 1.0'f32 / length
    axis.x *= ilength
    axis.y *= ilength
    axis.z *= ilength
    var sinres: float32 = sin(angle)
    var cosres: float32 = cos(angle)
    result.x = axis.x * sinres
    result.y = axis.y * sinres
    result.z = axis.z * sinres
    result.w = cosres
    # QuaternionNormalize(q);
    var q: Quaternion = result
    length = sqrt(q.x * q.x + q.y * q.y + q.z * q.z + q.w * q.w)
    if length == 0.0'f32:
      length = 1.0'f32
    ilength = 1.0'f32 / length
    result.x = q.x * ilength
    result.y = q.y * ilength
    result.z = q.z * ilength
    result.w = q.w * ilength

proc QuaternionToAxisAngle*(q: Quaternion, outAxis: var Vector3,
    outAngle: var float32) {.inline.} =
  ## Get the rotation angle and axis for a given quaternion
  var q = q
  if abs(q.w) > 1.0'f32:
    # QuaternionNormalize(q);
    var length: float32 = sqrt(q.x * q.x + q.y * q.y + q.z * q.z + q.w * q.w)
    if length == 0.0'f32:
      length = 1.0'f32
    var ilength: float32 = 1.0'f32 / length
    q.x = q.x * ilength
    q.y = q.y * ilength
    q.z = q.z * ilength
    q.w = q.w * ilength
  var resAxis: Vector3 = Vector3(x: 0.0'f32, y: 0.0'f32, z: 0.0'f32)
  var resAngle: float32 = 2.0'f32 * arccos(q.w)
  var den: float32 = sqrt(1.0'f32 - q.w * q.w)
  if den > EPSILON:
    resAxis.x = q.x / den
    resAxis.y = q.y / den
    resAxis.z = q.z / den
  else:
    # This occurs when the angle is zero.
    # Not a problem: just set an arbitrary normalized axis.
    resAxis.x = 1.0'f32
  outAxis = resAxis
  outAngle = resAngle

proc QuaternionFromEuler*(pitch: float32, yaw: float32, roll: float32): Quaternion {.inline.} =
  ## Get the quaternion equivalent to Euler angles
  ## NOTE: Rotation order is ZYX
  result = Quaternion()
  var x0: float32 = cos(pitch * 0.5'f32)
  var x1: float32 = sin(pitch * 0.5'f32)
  var y0: float32 = cos(yaw * 0.5'f32)
  var y1: float32 = sin(yaw * 0.5'f32)
  var z0: float32 = cos(roll * 0.5'f32)
  var z1: float32 = sin(roll * 0.5'f32)
  result.x = x1 * y0 * z0 - x0 * y1 * z1
  result.y = x0 * y1 * z0 + x1 * y0 * z1
  result.z = x0 * y0 * z1 - x1 * y1 * z0
  result.w = x0 * y0 * z0 + x1 * y1 * z1

proc QuaternionToEuler*(q: Quaternion): Vector3 {.inline.} =
  ## Get the Euler angles equivalent to quaternion (roll, pitch, yaw)
  ## NOTE: Angles are returned in a Vector3 struct in radians
  result = Vector3()
  # Roll (x-axis rotation)
  var x0: float32 = 2.0'f32 * (q.w * q.x + q.y * q.z)
  var x1: float32 = 1.0'f32 - 2.0'f32 * (q.x * q.x + q.y * q.y)
  result.x = arctan2(x0, x1)
  # Pitch (y-axis rotation)
  var y0: float32 = 2.0'f32 * (q.w * q.y - q.z * q.x)
  y0 = (if y0 > 1.0'f32: 1.0'f32 else: y0)
  y0 = (if y0 < -1.0'f32: -1.0'f32 else: y0)
  result.y = arcsin(y0)
  # Yaw (z-axis rotation)
  var z0: float32 = 2.0'f32 * (q.w * q.z + q.x * q.y)
  var z1: float32 = 1.0'f32 - 2.0'f32 * (q.y * q.y + q.z * q.z)
  result.z = arctan2(z0, z1)

proc QuaternionTransform*(q: Quaternion, mat: Matrix): Quaternion {.inline.} =
  ## Transform a quaternion given a transformation matrix
  result = Quaternion()
  result.x = mat.m0 * q.x + mat.m4 * q.y + mat.m8 * q.z + mat.m12 * q.w
  result.y = mat.m1 * q.x + mat.m5 * q.y + mat.m9 * q.z + mat.m13 * q.w
  result.z = mat.m2 * q.x + mat.m6 * q.y + mat.m10 * q.z + mat.m14 * q.w
  result.w = mat.m3 * q.x + mat.m7 * q.y + mat.m11 * q.z + mat.m15 * q.w

proc QuaternionEquals*(p: Quaternion, q: Quaternion): bool {.inline.} =
  ## Check whether two given quaternions are almost equal
  result = (((abs(p.x - q.x)) <= (EPSILON * fmaxf(1.0'f32, fmaxf(abs(p.x),
      abs(q.x))))) and ((abs(p.y - q.y)) <= (EPSILON * fmaxf(1.0'f32, fmaxf(abs(p.y),
      abs(q.y))))) and ((abs(p.z - q.z)) <= (EPSILON * fmaxf(1.0'f32, fmaxf(abs(p.z),
      abs(q.z))))) and ((abs(p.w - q.w)) <= (EPSILON * fmaxf(1.0'f32, fmaxf(abs(p.w),
      abs(q.w)))))) or (((abs(p.x + q.x)) <= (EPSILON * fmaxf(1.0'f32, fmaxf(abs(p.x),
      abs(q.x))))) and ((abs(p.y + q.y)) <= (EPSILON * fmaxf(1.0'f32, fmaxf(abs(p.y),
      abs(q.y))))) and ((abs(p.z + q.z)) <= (EPSILON * fmaxf(1.0'f32, fmaxf(abs(p.z),
      abs(q.z))))) and ((abs(p.w + q.w)) <= (EPSILON * fmaxf(1.0'f32, fmaxf(abs(p.w),
      abs(q.w))))))

proc MatrixDecompose*(mat: Matrix, translation: var Vector3, rotation: var Quaternion,
                      scale: var Vector3) {.inline.} =
  ## Decompose a transformation matrix into its rotational, translational and scaling components
  # Extract translation.
  translation.x = mat.m12
  translation.y = mat.m13
  translation.z = mat.m14
  # Extract upper-left for determinant computation
  let a: float32 = mat.m0
  let b: float32 = mat.m4
  let c: float32 = mat.m8
  let d: float32 = mat.m1
  let e: float32 = mat.m5
  let f: float32 = mat.m9
  let g: float32 = mat.m2
  let h: float32 = mat.m6
  let i: float32 = mat.m10
  let A: float32 = e * i - f * h
  let B: float32 = f * g - d * i
  let C: float32 = d * h - e * g
  # Extract scale
  let det: float32 = a * A + b * B + c * C
  var abc: Vector3 = Vector3(x: a, y: b, z: c)
  var defVec: Vector3 = Vector3(x: d, y: e, z: f)
  var ghi: Vector3 = Vector3(x: g, y: h, z: i)
  var scalex: float32 = Vector3Length(abc)
  var scaley: float32 = Vector3Length(defVec)
  var scalez: float32 = Vector3Length(ghi)
  var s: Vector3 = Vector3(x: scalex, y: scaley, z: scalez)
  if det < 0:
    s = Vector3Negate(s)
  scale = s
  # Remove scale from the matrix if it is not close to zero
  var clone: Matrix = mat
  if not FloatEquals(det, 0):
    clone.m0 /= s.x
    clone.m4 /= s.x
    clone.m8 /= s.x
    clone.m1 /= s.y
    clone.m5 /= s.y
    clone.m9 /= s.y
    clone.m2 /= s.z
    clone.m6 /= s.z
    clone.m10 /= s.z
    # Extract rotation
    rotation = QuaternionFromMatrix(clone)
  else:
    # Set to identity if close to zero
    rotation = QuaternionIdentity()

# ---------------------------------------------------------------- macros
# raymath.h defines these as macros returning a pointer into a
# temporary; here they return the float array itself.

proc Vector3ToFloat*(vec: Vector3): array[3, float32] {.inline.} =
  ## Get float array for Vector3 (C macro Vector3ToFloat).
  Vector3ToFloatV(vec).v

proc MatrixToFloat*(mat: Matrix): array[16, float32] {.inline.} =
  ## Get float array for Matrix (C macro MatrixToFloat), in
  ## m0, m1, m2, ... m15 order as in MatrixToFloatV.
  MatrixToFloatV(mat).v

