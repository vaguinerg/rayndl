## test_culling — frustum culling math asserts, no GPU/window needed.
## Run: nim c -r tests/test_culling.nim
##
## The view/projection builders below replicate backend.nim's
## viewMatrix/projMatrix formulas (right-handed look-at, Vulkan clip
## z in [0, w]) so the tests pin the convention the draw paths will
## actually feed updateCurrentFrustum, without importing the backend
## (and SDL) into a pure-math test.

import std/math
import rayndl/types
import rayndl/culling

var failures = 0
var checks = 0
proc check(cond: bool, name: string) =
  inc checks
  if cond:
    echo "  ok: ", name
  else:
    inc failures
    echo "  FAILED: ", name

proc approx(a, b: float32, eps: float32 = 1e-4'f32): bool =
  abs(a - b) <= eps
proc approx3(a, b: Vector3, eps: float32 = 1e-4'f32): bool =
  approx(a.x, b.x, eps) and approx(a.y, b.y, eps) and approx(a.z, b.z, eps)

let nan32 = 0.0'f32 / 0.0'f32

# ------------------------------------------------ matrix builders
# Column-major, same layout/formulas as backend.nim.

proc ident(): Matrix = Matrix(m0: 1, m5: 1, m10: 1, m15: 1)

proc matMul(a, b: Matrix): Matrix =
  let av = [a.m0, a.m1, a.m2, a.m3, a.m4, a.m5, a.m6, a.m7,
            a.m8, a.m9, a.m10, a.m11, a.m12, a.m13, a.m14, a.m15]
  let bv = [b.m0, b.m1, b.m2, b.m3, b.m4, b.m5, b.m6, b.m7,
            b.m8, b.m9, b.m10, b.m11, b.m12, b.m13, b.m14, b.m15]
  var r: array[16, float32]
  for col in 0 ..< 4:
    for row in 0 ..< 4:
      var s = 0.0'f32
      for k in 0 ..< 4: s += av[k * 4 + row] * bv[col * 4 + k]
      r[col * 4 + row] = s
  Matrix(m0: r[0], m1: r[1], m2: r[2], m3: r[3],
         m4: r[4], m5: r[5], m6: r[6], m7: r[7],
         m8: r[8], m9: r[9], m10: r[10], m11: r[11],
         m12: r[12], m13: r[13], m14: r[14], m15: r[15])

proc lookAt(eye, target, up: Vector3): Matrix =
  ## backend.viewMatrix: right-handed, forward = -Z in view space.
  let f = normalize(target - eye)
  var r = cross(f, up)
  if r.length < 1e-6: r = vec3(1, 0, 0) else: r = normalize(r)
  let u = cross(r, f)
  result = ident()
  result.m0 = r.x; result.m4 = r.y; result.m8 = r.z
  result.m1 = u.x; result.m5 = u.y; result.m9 = u.z
  result.m2 = -f.x; result.m6 = -f.y; result.m10 = -f.z
  result.m12 = -dot(r, eye)
  result.m13 = -dot(u, eye)
  result.m14 = dot(f, eye)

proc perspVk(fovyDeg, aspect, near, far: float32): Matrix =
  ## backend.projMatrix perspective branch (Vulkan clip z in [0, w]).
  let f = 1.0'f32 / tan(fovyDeg * DEG2RAD / 2)
  result.m0 = f / aspect
  result.m5 = f
  result.m10 = far / (near - far)
  result.m11 = -1
  result.m14 = near * far / (near - far)

proc orthoVk(fovy, aspect, near, far: float32): Matrix =
  ## backend.projMatrix orthographic branch (fovy = frustum height).
  let top = fovy / 2
  let right = top * aspect
  result = ident()
  result.m0 = 1.0'f32 / right
  result.m5 = 1.0'f32 / top
  result.m10 = -1.0'f32 / (far - near)
  result.m14 = -near / (far - near)

proc perspGl(fovyDeg, aspect, near, far: float32): Matrix =
  ## OpenGL clip z in [-w, w] (raymath MatrixPerspective convention).
  let f = 1.0'f32 / tan(fovyDeg * DEG2RAD / 2)
  result.m0 = f / aspect
  result.m5 = f
  result.m10 = (far + near) / (near - far)
  result.m11 = -1
  result.m14 = 2 * far * near / (near - far)

proc sphere(x, y, z, r: float32): BoundingSphere =
  BoundingSphere(center: vec3(x, y, z), radius: r)

# Perspective camera at the origin looking down -Z, fovy 90, aspect 1:
# at depth d the frustum half-extent is exactly d.
let vpPersp = matMul(perspVk(90, 1, 1, 100),
                     lookAt(vec3(0, 0, 0), vec3(0, 0, -1), vec3(0, 1, 0)))
let frustum = frustumFromViewProj(vpPersp)

echo "== enable/disable state (default on) =="
check(rlIsFrustumCullingEnabled(), "culling enabled by default")
rlDisableFrustumCulling() # unit tests below opt out explicitly
check(rlGetFrustumCullingMargin() == 0, "margin defaults to 0")
check(sphereVisibleNow(sphere(0, 0, 10, 1)),
      "disabled: sphere behind camera still 'visible' (no culling)")
check(frustumCullingStats() == (0, 0),
      "disabled: stats not counted")

echo "== frustum extraction (perspective, -Z) =="
check(frustum.valid, "frustum from viewProj is valid")
var normalsUnit = true
for plane in frustum.planes:
  if not approx(plane.normal.length, 1): normalsUnit = false
check(normalsUnit, "all plane normals are unit length")
check(approx3(frustum.planes[fpNear.ord].normal, vec3(0, 0, -1)),
      "near plane normal is -Z: " & $frustum.planes[fpNear.ord].normal)
check(approx3(frustum.planes[fpLeft.ord].normal,
              vec3(0.70711'f32, 0, -0.70711'f32)),
      "left plane normal points inside: " &
        $frustum.planes[fpLeft.ord].normal)
check(approx(planeDistance(frustum.planes[fpNear.ord], vec3(0, 0, -10)), 9),
      "near plane distance at z=-10 is 9 (near=1)")

# array[16] overload (backend Mat4 layout) must agree with Matrix.
let vpArray = [vpPersp.m0, vpPersp.m1, vpPersp.m2, vpPersp.m3,
               vpPersp.m4, vpPersp.m5, vpPersp.m6, vpPersp.m7,
               vpPersp.m8, vpPersp.m9, vpPersp.m10, vpPersp.m11,
               vpPersp.m12, vpPersp.m13, vpPersp.m14, vpPersp.m15]
let frustumArr = frustumFromViewProj(vpArray)
var planesAgree = frustumArr.valid
for i in 0 ..< 6:
  if not approx3(frustumArr.planes[i].normal, frustum.planes[i].normal) or
     not approx(frustumArr.planes[i].d, frustum.planes[i].d):
    planesAgree = false
check(planesAgree, "array[16] overload matches Matrix overload")

echo "== sphere classification (perspective, -Z) =="
check(classifySphere(frustum, sphere(0, 0, -10, 1)) == fvInside,
      "center sphere fully inside")
check(classifySphere(frustum, sphere(0, 0, 10, 1)) == fvOutside,
      "sphere behind camera outside")
check(classifySphere(frustum, sphere(-100, 0, -10, 1)) == fvOutside,
      "far left outside")
check(classifySphere(frustum, sphere(100, 0, -10, 1)) == fvOutside,
      "far right outside")
check(classifySphere(frustum, sphere(0, 100, -10, 1)) == fvOutside,
      "far top outside")
check(classifySphere(frustum, sphere(0, -100, -10, 1)) == fvOutside,
      "far bottom outside")
check(classifySphere(frustum, sphere(10.5'f32, 0, -10, 1)) ==
        fvIntersecting,
      "sphere crossing right edge intersecting")
check(classifySphere(frustum, sphere(-10.5'f32, 0, -10, 1)) ==
        fvIntersecting,
      "sphere crossing left edge intersecting")
check(classifySphere(frustum, sphere(0, 0, -0.5'f32, 0.1'f32)) ==
        fvOutside,
      "sphere between camera and near plane outside")
check(classifySphere(frustum, sphere(0, 0, -0.5'f32, 1)) ==
        fvIntersecting,
      "sphere crossing near plane intersecting")
check(classifySphere(frustum, sphere(0, 0, -2, 0.5'f32)) == fvInside,
      "sphere just past near plane inside")
check(classifySphere(frustum, sphere(0, 0, -101, 0.5'f32)) == fvOutside,
      "sphere past far plane outside")
check(classifySphere(frustum, sphere(0, 0, -100.4'f32, 0.5'f32)) ==
        fvIntersecting,
      "sphere crossing far plane intersecting")
check(classifySphere(frustum, sphere(0, 0, -99, 0.5'f32)) == fvInside,
      "sphere just before far plane inside")
check(sphereInFrustum(frustum, sphere(0, 0, -10, 1)) and
      not sphereInFrustum(frustum, sphere(0, 0, 10, 1)),
      "sphereInFrustum agrees with classifySphere")

echo "== margin =="
check(classifySphere(frustum, sphere(12, 0, -10, 1)) == fvOutside,
      "sphere 2 past right edge (dist -1.41) outside without margin")
check(sphereInFrustum(frustum, sphere(12, 0, -10, 1), margin = 0.5'f32),
      "margin 0.5 rescues it (effective radius 1.5)")
check(not sphereInFrustum(frustum, sphere(12, 0, -10, 1),
                          margin = -5),
      "negative margin clamped to 0, still culled")
check(sphereInFrustum(frustum, sphere(12, 0, -10, 1), margin = nan32),
      "NaN margin draws (never culls)")
check(sphereInFrustum(frustum, sphere(0, 0, -101, 0.5'f32),
                      margin = 2),
      "margin also applies at the far plane")

echo "== camera looking +Z =="
let vpPlusZ = matMul(perspVk(90, 1, 1, 100),
                     lookAt(vec3(0, 0, 0), vec3(0, 0, 1), vec3(0, 1, 0)))
let frustumPlusZ = frustumFromViewProj(vpPlusZ)
check(classifySphere(frustumPlusZ, sphere(0, 0, 10, 1)) == fvInside,
      "+Z: sphere ahead inside")
check(classifySphere(frustumPlusZ, sphere(0, 0, -10, 1)) == fvOutside,
      "+Z: sphere behind outside")
# Facing +Z with Y up, screen-right is world -X.
check(classifySphere(frustumPlusZ, sphere(-10.5'f32, 0, 10, 1)) ==
        fvIntersecting,
      "+Z: sphere crossing screen-right edge (world -X) intersecting")
check(classifySphere(frustumPlusZ, sphere(-12, 0, 10, 1)) == fvOutside,
      "+Z: sphere past screen-right edge outside")
check(classifySphere(frustumPlusZ, sphere(12, 0, 10, 1)) == fvOutside,
      "+Z: sphere past screen-left edge (world +X) outside")
check(classifySphere(frustumPlusZ, sphere(0, 0, 0.5'f32, 0.1'f32)) ==
        fvOutside,
      "+Z: sphere before near plane outside")

echo "== translated camera =="
let vpMoved = matMul(perspVk(90, 1, 1, 100),
                     lookAt(vec3(5, 2, 3), vec3(5, 2, -7), vec3(0, 1, 0)))
let frustumMoved = frustumFromViewProj(vpMoved)
check(classifySphere(frustumMoved, sphere(5, 2, -7, 1)) == fvInside,
      "sphere on the view axis inside")
check(classifySphere(frustumMoved, sphere(5, 2, 13, 1)) == fvOutside,
      "sphere behind translated camera outside")
check(classifySphere(frustumMoved, sphere(5, 12, -7, 1)) ==
        fvIntersecting,
      "sphere centered on top edge intersecting")
check(classifySphere(frustumMoved, sphere(5, 14, -7, 1)) == fvOutside,
      "sphere above top edge outside")

echo "== orthographic =="
# Height 20, aspect 2: half-width 20, half-height 10, near 1, far 100.
let vpOrtho = matMul(orthoVk(20, 2, 1, 100),
                     lookAt(vec3(0, 0, 0), vec3(0, 0, -1), vec3(0, 1, 0)))
let frustumOrtho = frustumFromViewProj(vpOrtho)
check(classifySphere(frustumOrtho, sphere(19, 9, -50, 0.5'f32)) ==
        fvInside,
      "ortho: near corner inside")
check(classifySphere(frustumOrtho, sphere(21, 0, -50, 0.5'f32)) ==
        fvOutside,
      "ortho: past right edge outside")
check(classifySphere(frustumOrtho, sphere(20.4'f32, 0, -50, 0.5'f32)) ==
        fvIntersecting,
      "ortho: crossing right edge intersecting")
check(classifySphere(frustumOrtho, sphere(0, 11, -50, 0.5'f32)) ==
        fvOutside,
      "ortho: past top edge outside")
check(classifySphere(frustumOrtho, sphere(0, 0, -0.5'f32, 0.1'f32)) ==
        fvOutside,
      "ortho: before near plane outside")
check(classifySphere(frustumOrtho, sphere(0, 0, -150, 1)) == fvOutside,
      "ortho: past far plane outside")
check(classifySphere(frustumOrtho, sphere(19, 0, -2, 0.5'f32)) ==
        fvInside,
      "ortho: no perspective shrink close to camera")
check(classifySphere(frustumOrtho, sphere(0, 0, 10, 1)) == fvOutside,
      "ortho: behind camera outside")
check(sphereInFrustum(frustumOrtho, sphere(21, 0, -50, 0.5'f32),
                      margin = 1),
      "ortho: margin rescues sphere past right edge")

echo "== OpenGL clip convention =="
let vpGl = matMul(perspGl(90, 1, 1, 100),
                  lookAt(vec3(0, 0, 0), vec3(0, 0, -1), vec3(0, 1, 0)))
let frustumGl = frustumFromViewProj(vpGl, clipOpenGL)
check(classifySphere(frustumGl, sphere(0, 0, -10, 1)) == fvInside,
      "GL: center sphere inside")
check(classifySphere(frustumGl, sphere(0, 0, -0.5'f32, 0.1'f32)) ==
        fvOutside,
      "GL: before near plane outside")
check(classifySphere(frustumGl, sphere(0, 0, -1.5'f32, 0.1'f32)) ==
        fvInside,
      "GL: just past near plane inside")
check(classifySphere(frustumGl, sphere(0, 0, -101, 0.5'f32)) ==
        fvOutside,
      "GL: past far plane outside")
# The convention matters: extracting the GL matrix as Vulkan puts
# the near plane in the wrong place and would cull visible geometry.
let frustumGlAsVk = frustumFromViewProj(vpGl, clipVulkan)
check(classifySphere(frustumGlAsVk, sphere(0, 0, -1.5'f32, 0.1'f32)) ==
        fvOutside,
      "GL matrix read as Vulkan misplaces near plane (documented)")

echo "== degenerate inputs never cull =="
let zeroFrustum = frustumFromViewProj(Matrix())
check(not zeroFrustum.valid, "zero matrix gives invalid frustum")
check(sphereInFrustum(zeroFrustum, sphere(0, 0, 10, 1)),
      "invalid frustum culls nothing")
var nanMat = vpPersp
nanMat.m0 = nan32
check(not frustumFromViewProj(nanMat).valid,
      "NaN matrix gives invalid frustum")
check(sphereInFrustum(frustum, unknownSphere()),
      "unknown sphere never culled")
check(sphereInFrustum(frustum, sphere(nan32, 0, -10, 1)),
      "NaN-center sphere never culled")
check(sphereInFrustum(frustum, sphere(0, 0, 10, Inf.float32)),
      "infinite-radius sphere never culled")
check(classifySphere(frustum, unknownSphere()) == fvIntersecting,
      "unknown sphere classifies intersecting, not inside")

echo "== bounding sphere builders =="
let boxSphere = boundingSphereFromBox(
  BoundingBox(min: vec3(-1, -2, -3), max: vec3(3, 2, 1)))
check(approx3(boxSphere.center, vec3(1, 0, -1)),
      "box sphere center: " & $boxSphere.center)
check(approx(boxSphere.radius, sqrt(12.0'f32)),
      "box sphere radius is half diagonal: " & $boxSphere.radius)
let inverted = boundingSphereFromBox(
  BoundingBox(min: vec3(3, 2, 1), max: vec3(-1, -2, -3)))
check(approx3(inverted.center, boxSphere.center) and
      approx(inverted.radius, boxSphere.radius),
      "inverted box gives same sphere")
check(not boundingSphereFromBox(
        BoundingBox(min: vec3(nan32, 0, 0), max: vec3(1, 1, 1)))
        .isValidSphere,
      "NaN box gives unknown sphere")

var cube: seq[Vector3]
for x in [-1.0'f32, 1]:
  for y in [-1.0'f32, 1]:
    for z in [-1.0'f32, 1]:
      cube.add vec3(x, y, z)
let cubeSphere = boundingSphereFromPoints(cube)
check(approx3(cubeSphere.center, vec3(0, 0, 0), 1e-3'f32) and
      approx(cubeSphere.radius, sqrt(3.0'f32), 1e-3'f32),
      "cube corners: center origin, radius sqrt(3): " & $cubeSphere)
let lineSphere = boundingSphereFromPoints([vec3(0, 0, 0), vec3(10, 0, 0)])
check(approx3(lineSphere.center, vec3(5, 0, 0)) and
      approx(lineSphere.radius, 5),
      "two points: midpoint sphere")
let singleSphere = boundingSphereFromPoints([vec3(3, 4, 5)])
check(approx3(singleSphere.center, vec3(3, 4, 5)) and
      singleSphere.radius == 0,
      "single point: zero-radius sphere")
check(not boundingSphereFromPoints(newSeq[Vector3]()).isValidSphere,
      "empty point set: unknown sphere")
check(not boundingSphereFromPoints(
        [vec3(0, 0, 0), vec3(nan32, 1, 1)]).isValidSphere,
      "NaN point: unknown sphere")

# Deterministic pseudo-random cloud: containment must hold exactly.
var cloud: seq[Vector3]
var seed = 123456789'u32
proc rnd(): float32 =
  seed = seed * 1664525'u32 + 1013904223'u32
  float32(seed shr 8) / float32(1 shl 24) * 20 - 10
for i in 0 ..< 500:
  cloud.add vec3(rnd(), rnd(), rnd())
let cloudSphere = boundingSphereFromPoints(cloud)
var contained = cloudSphere.isValidSphere
for p in cloud:
  if (p - cloudSphere.center).length > cloudSphere.radius + 1e-4'f32:
    contained = false
check(contained, "500-point cloud fully contained in its sphere")

var flat: seq[float32]
for p in cube: flat.add [p.x, p.y, p.z]
let flatSphere = boundingSphereFromVertices(flat)
check(approx3(flatSphere.center, cubeSphere.center) and
      approx(flatSphere.radius, cubeSphere.radius),
      "flat XYZ vertices match point version")
flat.add 999.0'f32 # trailing partial vertex
let flatPartial = boundingSphereFromVertices(flat)
check(approx(flatPartial.radius, cubeSphere.radius),
      "trailing partial vertex ignored")
check(not boundingSphereFromVertices(newSeq[float32]()).isValidSphere,
      "empty vertices: unknown sphere")
check(not boundingSphereFromVertices(
        [0.0'f32, 0, 0, nan32, 1, 1]).isValidSphere,
      "NaN vertex: unknown sphere")

echo "== transformBoundingSphere =="
let unit = sphere(1, 0, 0, 2)
let moved = transformBoundingSphere(unit,
  Matrix(m0: 1, m5: 1, m10: 1, m15: 1, m12: 10, m13: 20, m14: 30))
check(approx3(moved.center, vec3(11, 20, 30)) and approx(moved.radius, 2),
      "translation moves center, keeps radius")
let scaled = transformBoundingSphere(unit,
  Matrix(m0: 2, m5: 1, m10: 0.5'f32, m15: 1))
check(approx3(scaled.center, vec3(2, 0, 0)) and approx(scaled.radius, 4),
      "non-uniform scale: radius takes largest axis")
# Rotation about Z by 90 degrees: (x, y) -> (-y, x).
let rotated = transformBoundingSphere(unit,
  Matrix(m0: 0, m1: 1, m4: -1, m5: 0, m10: 1, m15: 1))
check(approx3(rotated.center, vec3(0, 1, 0)) and approx(rotated.radius, 2),
      "rotation moves center, keeps radius")
# Shear x' = x + y: columns not orthogonal, Frobenius bound applies.
let sheared = transformBoundingSphere(sphere(0, 0, 0, 1),
  Matrix(m0: 1, m4: 1, m5: 1, m10: 1, m15: 1))
let shearImage = vec3(sqrt(2.0'f32), 0.70711'f32, 0) # image of a unit point
check(sheared.radius >= shearImage.length,
      "shear: radius bounds the true image: " & $sheared.radius)
check(approx(sheared.radius, 2), "shear: Frobenius bound radius")
check(not transformBoundingSphere(unknownSphere(), ident()).isValidSphere,
      "unknown sphere stays unknown under transform")
var nanTransform = ident()
nanTransform.m12 = nan32
check(not transformBoundingSphere(unit, nanTransform).isValidSphere,
      "NaN transform gives unknown sphere")

echo "== point and box tests =="
check(pointInFrustum(frustum, vec3(0, 0, -10)), "point ahead inside")
check(not pointInFrustum(frustum, vec3(0, 0, 10)), "point behind outside")
check(pointInFrustum(frustum, vec3(10.5'f32, 0, -10), margin = 1),
      "point outside edge rescued by margin")
check(classifyBox(frustum, BoundingBox(min: vec3(-1, -1, -11),
                                       max: vec3(1, 1, -9))) == fvInside,
      "box fully inside")
check(classifyBox(frustum, BoundingBox(min: vec3(12, -1, -11),
                                       max: vec3(14, 1, -9))) == fvOutside,
      "box past right edge outside")
check(classifyBox(frustum, BoundingBox(min: vec3(9, -1, -11),
                                       max: vec3(12, 1, -9))) ==
        fvIntersecting,
      "box crossing right edge intersecting")
check(boxInFrustum(frustum, BoundingBox(min: vec3(-5, -5, -5),
                                        max: vec3(5, 5, 5))),
      "box enclosing the camera visible")
check(not boxInFrustum(frustum, BoundingBox(min: vec3(-1, -1, 5),
                                            max: vec3(1, 1, 9))),
      "box behind camera outside")
check(boxInFrustum(zeroFrustum, BoundingBox(min: vec3(0, 0, 5),
                                            max: vec3(1, 1, 9))),
      "invalid frustum culls no box")
check(classifyBox(frustum, BoundingBox(min: vec3(nan32, 0, 5),
                                       max: vec3(1, 1, 9))) ==
        fvIntersecting,
      "NaN box classifies intersecting, never culled")

echo "== current frustum + draw gate =="
updateCurrentFrustum(vpArray) # backend Mat4 path
rlEnableFrustumCulling()
check(rlIsFrustumCullingEnabled(), "enable flips the switch")
check(sphereVisibleNow(sphere(0, 0, -10, 1)),
      "enabled: visible sphere passes the gate")
check(not sphereVisibleNow(sphere(0, 0, 10, 1)),
      "enabled: sphere behind camera culled")
check(frustumCullingStats() == (2, 1),
      "stats count tested/culled: " & $frustumCullingStats())
rlSetFrustumCullingMargin(5)
check(rlGetFrustumCullingMargin() == 5, "margin stored")
check(sphereVisibleNow(sphere(12, 0, -10, 1)),
      "global margin rescues sphere past the edge")
rlSetFrustumCullingMargin(-3)
check(rlGetFrustumCullingMargin() == 0, "negative margin stored as 0")
rlSetFrustumCullingMargin(nan32)
check(rlGetFrustumCullingMargin() == 0, "NaN margin stored as 0")
# Save/restore around a nested pass (shadow map pattern).
let saved = currentFrustum()
setCurrentFrustum(Frustum()) # invalid: culls nothing
check(sphereVisibleNow(sphere(0, 0, 10, 1)),
      "invalid current frustum culls nothing")
setCurrentFrustum(saved)
check(not sphereVisibleNow(sphere(0, 0, 10, 1)),
      "restored frustum culls again")
rlDisableFrustumCulling()
check(not rlIsFrustumCullingEnabled(), "disable flips the switch back")
check(sphereVisibleNow(sphere(0, 0, 10, 1)),
      "disabled again: nothing culled")
resetFrustumCullingStats()
check(frustumCullingStats() == (0, 0), "stats reset")

echo "result: ", checks - failures, "/", checks, " checks passed"
quit(if failures == 0: 0 else: 1)
