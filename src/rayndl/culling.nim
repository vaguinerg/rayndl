## culling.nim — frustum culling, 2D culling + opaque no-blend
## switches (rayndl extensions, not raylib).
##
## Pure math + a small amount of global state. This module imports
## only `types` and `std/math`: no SDL, no backend, no GPU. It can be
## unit-tested headless (tests/test_culling.nim) and used from any
## module without creating an import cycle.
##
## Extension commands (re-exported by the top-level `rayndl.nim`):
##
##   rlEnableFrustumCulling()        ## turn culling on (default)
##   rlDisableFrustumCulling()       ## opt out of culling
##   rlDisableOpaqueNoBlend()        ## opt out of no-blend opaque
##   rlEnableOpaqueNoBlend()         ## turn it back on (default)
##   rlIsFrustumCullingEnabled()     ## query the switch
##   rlSetFrustumCullingMargin(m)    ## extra world-space slack, >= 0
##   rlGetFrustumCullingMargin()
##   rlEnable2DCulling()             ## 2D culling on (default)
##   rlDisable2DCulling()            ## opt out of 2D culling
##   rlIs2DCullingEnabled()          ## query the switch
##   rlSet2DCullingMargin(px)        ## target-pixel slack, default 2
##   rlGet2DCullingMargin()
##   Get2DDrawnCount()               ## gated 2D draws drawn, last frame
##   Get2DCulledCount()              ## gated 2D draws culled, last frame
##
## 2D culling is also ON by default and follows the same rule:
## a shapes/texture/text/aseprite draw is skipped only when its
## conservative bounds, transformed by the active Camera2D, are
## provably outside the current target (and scissor). Custom
## shaders, VR, rlgl draws and the render-scale scene are never
## 2D-culled; non-finite bounds always draw. The backend owns
## the transform/target test (`visible2d`); this module owns
## the switch, margin and counters.
##
## Culling is ON by default: it must never change what is drawn,
## only skip draws whose bounding sphere is provably outside the
## current frustum. rlDisableFrustumCulling() opts out (vertex-
## displacing custom shaders are already excluded by the draw
## paths; animated meshes, VR and billboards are never culled).
## Every
## degenerate input (invalid frustum, unknown/NaN sphere, NaN margin)
## resolves to "visible", never to "culled".
##
## Clip-space convention: rayndl's backend projection (backend.nim
## `projMatrix`) is Vulkan-style,
## clip z in [0, w]. That is the default here (`clipVulkan`). The
## OpenGL convention (clip z in [-w, w], e.g. raymath's
## MatrixPerspective/MatrixOrtho or rlgl's glProjFromVk output) is
## available as `clipOpenGL`; only the near plane differs. Passing a
## GL matrix with the Vulkan convention (or vice versa) misplaces the
## near plane, so pick the convention that matches the matrix.
##
## Integration (done by the draw paths, not by user code):
## BeginMode3D stores the frustum (nested Begin/EndMode3D saves and
## restores it, so a shadow cast tests against the light
## frustum), and DrawMesh/DrawModel gate on the mesh's cached
## bounding sphere. Instanced draws are gated per instance;
## VR, billboards and rlgl draws are never culled; animated
## meshes are not culled either (bind-pose bounds may not
## contain the pose). Solid primitives gate on their sphere.
##
## Fog culling (lights module): while the lit pass runs, the
## same bounding spheres also gate on camera distance — a
## draw whose nearest point is past the fog cutoff is fully
## fog-colored, so skipping it changes no pixel. The lights
## module arms/disarms this state around its lit pass only;
## shadow passes never fog-cull (a far caster can still
## shadow into view).
##
##   # once per BeginMode3D, after backend.updateViewProj():
##   updateCurrentFrustum(viewProj)          # backend Mat4 == array
##   # per mesh draw, before any vertex work:
##   if not sphereVisibleNow(transformBoundingSphere(meshSphere,
##                                                  transform)):
##     return                                # culled
##
## `sphereVisibleNow` returns true immediately while culling is
## disabled, so the opt-out path costs one boolean check.
##
## Opaque no-blend is also ON by default: a draw whose fragment
## alpha is proven 1 everywhere (opaque tint/material/vertex
## colors/texture, alpha blending, default or lights shader)
## uses a pipeline with blending disabled — pixel-identical at
## alpha 1, and it keeps the Mali forward pixel kill working.
## FLAG_OPAQUE_NO_BLEND_HINT remains accepted as a no-op for
## compatibility; rlDisableOpaqueNoBlend() opts out.

import std/math
import ./types

type
  FrustumClip* = enum
    clipVulkan ## clip z in [0, w] (rayndl backend)
    clipOpenGL ## clip z in [-w, w] (raymath / rlgl GL matrices)

  FrustumPlaneIndex* = enum
    fpLeft, fpRight, fpBottom, fpTop, fpNear, fpFar

  FrustumPlane* = object
    ## Half-space `dot(normal, p) + d >= 0` is inside the frustum.
    ## `normal` is unit length for planes built by this module.
    normal*: Vector3
    d*: float32

  Frustum* = object
    planes*: array[6, FrustumPlane] ## indexed by FrustumPlaneIndex
    valid*: bool
      ## false when built from a degenerate/non-finite matrix.
      ## An invalid frustum culls nothing (everything is visible).

  BoundingSphere* = object
    center*: Vector3
    radius*: float32 = -1
      ## radius < 0 means "unknown bounds": never culled (the
      ## default). Builders return that for empty/non-finite input.

  FrustumVisibility* = enum
    fvOutside      ## provably outside: safe to skip the draw
    fvIntersecting ## crosses a plane (or unknown): must draw
    fvInside       ## fully inside every plane

# ------------------------------------------------------------ helpers

proc isFinite32(x: float32): bool {.inline.} =
  x == x and x != Inf.float32 and x != NegInf.float32

proc isValidSphere*(s: BoundingSphere): bool {.inline.} =
  ## True when the sphere has usable bounds (finite, radius >= 0).
  s.radius >= 0 and isFinite32(s.radius) and
    isFinite32(s.center.x) and isFinite32(s.center.y) and
    isFinite32(s.center.z)

proc planeDistance*(plane: FrustumPlane, p: Vector3): float32 {.inline.} =
  ## Signed distance from `p` to the plane; >= 0 is inside.
  dot(plane.normal, p) + plane.d

# ------------------------------------------------------- frustum build

proc makePlane(a, b, c, d: float32): tuple[plane: FrustumPlane, ok: bool] =
  let len = sqrt(a * a + b * b + c * c)
  if not isFinite32(len) or len < 1e-12'f32 or not isFinite32(d):
    return (FrustumPlane(), false)
  let inv = 1.0'f32 / len
  (FrustumPlane(normal: vec3(a * inv, b * inv, c * inv), d: d * inv), true)

proc frustumFromViewProj*(vp: Matrix,
                          clip: FrustumClip = clipVulkan): Frustum =
  ## Extract the six frustum planes from a view-projection matrix
  ## (Gribb-Hartmann). `vp` is column-major raylib-style, i.e. it maps
  ## a world point p to clip space as vp * (p, 1). Inside clip space
  ## is -w <= x <= w, -w <= y <= w and z in [0, w] (Vulkan) or
  ## [-w, w] (OpenGL). Planes are normalized, so planeDistance is a
  ## true world-space distance and sphere radii compare directly.
  ##
  ## A degenerate or non-finite matrix yields `valid == false`,
  ## which culls nothing.
  # Rows of the column-major matrix.
  let r0 = [vp.m0, vp.m4, vp.m8, vp.m12]
  let r1 = [vp.m1, vp.m5, vp.m9, vp.m13]
  let r2 = [vp.m2, vp.m6, vp.m10, vp.m14]
  let r3 = [vp.m3, vp.m7, vp.m11, vp.m15]
  var raw: array[6, array[4, float32]]
  for i in 0 ..< 4:
    raw[fpLeft.ord][i] = r3[i] + r0[i]   # x >= -w
    raw[fpRight.ord][i] = r3[i] - r0[i]  # x <=  w
    raw[fpBottom.ord][i] = r3[i] + r1[i] # y >= -w
    raw[fpTop.ord][i] = r3[i] - r1[i]    # y <=  w
    raw[fpFar.ord][i] = r3[i] - r2[i]    # z <=  w
  case clip
  of clipVulkan:
    raw[fpNear.ord] = r2                 # z >= 0
  of clipOpenGL:
    for i in 0 ..< 4:
      raw[fpNear.ord][i] = r3[i] + r2[i] # z >= -w
  result.valid = true
  for i in 0 ..< 6:
    let (plane, ok) = makePlane(raw[i][0], raw[i][1], raw[i][2], raw[i][3])
    if not ok:
      return Frustum(valid: false)
    result.planes[i] = plane

proc frustumFromViewProj*(vp: array[16, float32],
                          clip: FrustumClip = clipVulkan): Frustum =
  ## Same as above for a raw column-major array — this is exactly the
  ## backend's `Mat4` layout, so `frustumFromViewProj(viewProj)` works
  ## in backend/models code without importing this module's types
  ## into the backend or vice versa.
  frustumFromViewProj(Matrix(
    m0: vp[0], m1: vp[1], m2: vp[2], m3: vp[3],
    m4: vp[4], m5: vp[5], m6: vp[6], m7: vp[7],
    m8: vp[8], m9: vp[9], m10: vp[10], m11: vp[11],
    m12: vp[12], m13: vp[13], m14: vp[14], m15: vp[15]), clip)

# ------------------------------------------------------ bounding sphere

proc unknownSphere*(): BoundingSphere {.inline.} =
  ## Bounds unknown: never culled.
  BoundingSphere(center: vec3(0, 0, 0), radius: -1)

proc boxIsFinite(box: BoundingBox): bool {.inline.} =
  ## Checked before any min/max: Nim's min/max would silently drop a
  ## NaN component and turn a NaN box into a finite-looking one.
  isFinite32(box.min.x) and isFinite32(box.min.y) and
    isFinite32(box.min.z) and isFinite32(box.max.x) and
    isFinite32(box.max.y) and isFinite32(box.max.z)

proc boundingSphereFromBox*(box: BoundingBox): BoundingSphere =
  ## Sphere around an axis-aligned box (half the space diagonal).
  ## Inverted min/max is tolerated; non-finite input is unknown.
  if not boxIsFinite(box):
    return unknownSphere()
  let
    lo = vec3(min(box.min.x, box.max.x), min(box.min.y, box.max.y),
              min(box.min.z, box.max.z))
    hi = vec3(max(box.min.x, box.max.x), max(box.min.y, box.max.y),
              max(box.min.z, box.max.z))
    half = vec3((hi.x - lo.x) * 0.5'f32, (hi.y - lo.y) * 0.5'f32,
                (hi.z - lo.z) * 0.5'f32)
  result = BoundingSphere(
    center: vec3(lo.x + half.x, lo.y + half.y, lo.z + half.z),
    radius: half.length)
  if not result.isValidSphere:
    result = unknownSphere()

proc boundingSphereFromPoints*(points: openArray[Vector3]): BoundingSphere =
  ## Bounding sphere of a point set: the smallest of three candidate
  ## spheres (AABB center, centroid, Ritter), each expanded so
  ## containment of every point is guaranteed exactly. No single
  ## heuristic is tight for every distribution (Ritter is loose on a
  ## cube, the AABB center on a diagonal cloud); taking the best of
  ## three is still O(n) and only runs at cache-build time.
  ## Empty or non-finite input returns an unknown sphere.
  if points.len == 0:
    return unknownSphere()
  var lo = points[0]
  var hi = points[0]
  var centroid = vec3(0, 0, 0)
  for p in points:
    if not (isFinite32(p.x) and isFinite32(p.y) and isFinite32(p.z)):
      return unknownSphere()
    lo = vec3(min(lo.x, p.x), min(lo.y, p.y), min(lo.z, p.z))
    hi = vec3(max(hi.x, p.x), max(hi.y, p.y), max(hi.z, p.z))
    centroid = centroid + p
  centroid = centroid * (1.0'f32 / points.len.float32)

  proc sphereAround(points: openArray[Vector3],
                    center: Vector3): BoundingSphere =
    var radius = 0.0'f32
    for p in points:
      radius = max(radius, (p - center).length)
    BoundingSphere(center: center, radius: radius)

  result = sphereAround(points, vec3((lo.x + hi.x) * 0.5'f32,
                             (lo.y + hi.y) * 0.5'f32,
                             (lo.z + hi.z) * 0.5'f32))
  let byCentroid = sphereAround(points, centroid)
  if byCentroid.radius < result.radius:
    result = byCentroid

  # Ritter candidate, seeded by the farthest pair among the six
  # axis-extreme points.
  var extremes: array[6, Vector3]
  for i in 0 ..< 6: extremes[i] = points[0]
  for p in points:
    if p.x < extremes[0].x: extremes[0] = p
    if p.x > extremes[1].x: extremes[1] = p
    if p.y < extremes[2].y: extremes[2] = p
    if p.y > extremes[3].y: extremes[3] = p
    if p.z < extremes[4].z: extremes[4] = p
    if p.z > extremes[5].z: extremes[5] = p
  var pMin = extremes[0]
  var pMax = extremes[1]
  var bestDistSq = -1.0'f32
  for i in 0 ..< 6:
    for j in i + 1 ..< 6:
      let d = extremes[j] - extremes[i]
      let distSq = dot(d, d)
      if distSq > bestDistSq:
        bestDistSq = distSq
        pMin = extremes[i]
        pMax = extremes[j]
  var center = vec3((pMin.x + pMax.x) * 0.5'f32,
                    (pMin.y + pMax.y) * 0.5'f32,
                    (pMin.z + pMax.z) * 0.5'f32)
  var radius = (pMax - pMin).length * 0.5'f32
  for p in points:
    let d = (p - center).length
    if d > radius:
      # Grow to include p, shifting the center toward it (Ritter).
      let newRadius = (radius + d) * 0.5'f32
      if d > 0:
        center = center + (p - center) * ((newRadius - radius) / d)
      radius = newRadius
  let byRitter = sphereAround(points, center) # expansion guarantees containment
  if byRitter.radius < result.radius:
    result = byRitter
  if not result.isValidSphere:
    result = unknownSphere()

proc boundingSphereFromVertices*(vertices: openArray[float32]):
    BoundingSphere =
  ## Bounding sphere of flat XYZ vertex data (Mesh.vertices layout).
  ## A trailing partial vertex is ignored. This is the per-mesh cache
  ## builder: run it once at UploadMesh time, not per frame.
  let count = vertices.len div 3
  if count == 0:
    return unknownSphere()
  var points = newSeq[Vector3](count)
  for i in 0 ..< count:
    points[i] = vec3(vertices[i * 3], vertices[i * 3 + 1],
                     vertices[i * 3 + 2])
  boundingSphereFromPoints(points)

proc transformBoundingSphere*(s: BoundingSphere, m: Matrix):
    BoundingSphere =
  ## World-space sphere for a model transform: center transformed as
  ## a point, radius scaled by the transform's largest axis scale.
  ## Exact for translate/rotate/scale (including non-uniform scale).
  ## If the basis columns are not (near-)orthogonal — shear — the
  ## Frobenius norm of the 3x3 part is used instead: a safe upper
  ## bound on the largest singular value, at the cost of a looser
  ## sphere. Unknown/non-finite input stays unknown.
  if not s.isValidSphere:
    return unknownSphere()
  let
    c0 = vec3(m.m0, m.m1, m.m2)
    c1 = vec3(m.m4, m.m5, m.m6)
    c2 = vec3(m.m8, m.m9, m.m10)
    l0 = c0.length
    l1 = c1.length
    l2 = c2.length
  var scale = max(l0, max(l1, l2))
  let orthoTol = 1e-4'f32
  if abs(dot(c0, c1)) > orthoTol * l0 * l1 or
     abs(dot(c0, c2)) > orthoTol * l0 * l2 or
     abs(dot(c1, c2)) > orthoTol * l1 * l2:
    scale = sqrt(l0 * l0 + l1 * l1 + l2 * l2) # Frobenius bound
  result = BoundingSphere(
    center: vec3(m.m0 * s.center.x + m.m4 * s.center.y +
                   m.m8 * s.center.z + m.m12,
                 m.m1 * s.center.x + m.m5 * s.center.y +
                   m.m9 * s.center.z + m.m13,
                 m.m2 * s.center.x + m.m6 * s.center.y +
                   m.m10 * s.center.z + m.m14),
    radius: s.radius * scale)
  if not result.isValidSphere:
    result = unknownSphere()

# ------------------------------------------------------------ visibility

proc classifySphere*(f: Frustum, s: BoundingSphere,
                     margin: float32 = 0): FrustumVisibility =
  ## Classify a sphere against the frustum. `margin` is extra
  ## world-space slack added to the radius (vertex displacement,
  ## skinning, particles): negative margins are clamped to 0 and a
  ## NaN margin makes the sphere intersecting, so a bad margin can
  ## only draw more, never cull something visible.
  if not f.valid or not s.isValidSphere or not isFinite32(margin):
    return fvIntersecting
  let r = s.radius + max(margin, 0.0'f32)
  result = fvInside
  for plane in f.planes:
    let dist = planeDistance(plane, s.center)
    if dist < -r:
      return fvOutside
    if dist < r:
      result = fvIntersecting

proc sphereInFrustum*(f: Frustum, s: BoundingSphere,
                      margin: float32 = 0): bool {.inline.} =
  ## True when the sphere may be visible (inside or intersecting).
  classifySphere(f, s, margin) != fvOutside

proc pointInFrustum*(f: Frustum, p: Vector3,
                     margin: float32 = 0): bool =
  ## True when the point is inside every plane (with slack).
  if not f.valid or not isFinite32(margin):
    return true
  let m = max(margin, 0.0'f32)
  for plane in f.planes:
    if planeDistance(plane, p) < -m:
      return false
  true

proc classifyBox*(f: Frustum, box: BoundingBox,
                  margin: float32 = 0): FrustumVisibility =
  ## Classify an axis-aligned box with the p-vertex/n-vertex test
  ## (tighter than the box's bounding sphere). Same margin rules as
  ## classifySphere; non-finite boxes are intersecting.
  if not f.valid or not isFinite32(margin) or not boxIsFinite(box):
    return fvIntersecting
  let
    lo = vec3(min(box.min.x, box.max.x), min(box.min.y, box.max.y),
              min(box.min.z, box.max.z))
    hi = vec3(max(box.min.x, box.max.x), max(box.min.y, box.max.y),
              max(box.min.z, box.max.z))
  let m = max(margin, 0.0'f32)
  result = fvInside
  for plane in f.planes:
    let n = plane.normal
    # p-vertex: farthest corner along the normal; if even it is
    # outside, the whole box is outside.
    let p = vec3(if n.x >= 0: hi.x else: lo.x,
                 if n.y >= 0: hi.y else: lo.y,
                 if n.z >= 0: hi.z else: lo.z)
    if planeDistance(plane, p) < -m:
      return fvOutside
    # n-vertex: nearest corner; if it is outside, the box crosses
    # this plane.
    let q = vec3(if n.x >= 0: lo.x else: hi.x,
                 if n.y >= 0: lo.y else: hi.y,
                 if n.z >= 0: lo.z else: hi.z)
    if planeDistance(plane, q) < -m:
      result = fvIntersecting

proc boxInFrustum*(f: Frustum, box: BoundingBox,
                   margin: float32 = 0): bool {.inline.} =
  ## True when the box may be visible (inside or intersecting).
  classifyBox(f, box, margin) != fvOutside

# ------------------------------------------------- enable/disable state

var
  cullingEnabled = true         # default on; rlDisable* opts out
  opaqueNoBlendEnabled = true   # default on; rlDisable* opts out
  cullingMargin: float32 = 0
  current: Frustum              # valid=false until first update
  testedCount: int
  culledCount: int

proc rlEnableFrustumCulling*() =
  ## rayndl extension: enable frustum culling in the 3D draw paths
  ## (the default). Draws whose bounding sphere is fully outside
  ## the current frustum are skipped; it must not change the
  ## rendered image (see module doc for the exceptions the
  ## integration guards: VR, billboards, animated meshes and
  ## vertex-displacing custom shaders are excluded).
  cullingEnabled = true

proc rlDisableFrustumCulling*() =
  ## rayndl extension: opt out of frustum culling (on by default).
  cullingEnabled = false

proc rlEnableOpaqueNoBlend*() =
  ## rayndl extension: proven-opaque draws use a no-blend pipeline
  ## (the default; see module doc).
  opaqueNoBlendEnabled = true

proc rlDisableOpaqueNoBlend*() =
  ## rayndl extension: opt out of opaque no-blend pipelines.
  opaqueNoBlendEnabled = false

proc rlIsOpaqueNoBlendEnabled*(): bool {.inline.} =
  ## rayndl extension: true while opaque no-blend is enabled.
  opaqueNoBlendEnabled

proc rlIsFrustumCullingEnabled*(): bool {.inline.} =
  ## rayndl extension: true while frustum culling is enabled.
  cullingEnabled

proc rlSetFrustumCullingMargin*(margin: float32) =
  ## rayndl extension: world-space slack added to every bounding
  ## sphere before testing. Use it for content that can move outside
  ## its bind-pose bounds (wind, skinning, particles). Negative or
  ## NaN values are stored as 0.
  cullingMargin = if isFinite32(margin): max(margin, 0.0'f32) else: 0

proc rlGetFrustumCullingMargin*(): float32 {.inline.} =
  ## rayndl extension: current culling margin (see setter).
  cullingMargin

proc updateCurrentFrustum*(vp: Matrix, clip: FrustumClip = clipVulkan) =
  ## Store the frustum for the draws that follow. Integration calls
  ## this from BeginMode3D right after updateViewProj(), so the
  ## shadow pass (which also goes through BeginMode3D with the light
  ## camera) automatically tests against the light frustum.
  current = frustumFromViewProj(vp, clip)

proc updateCurrentFrustum*(vp: array[16, float32],
                           clip: FrustumClip = clipVulkan) =
  ## array[16] overload for the backend's Mat4 viewProj.
  current = frustumFromViewProj(vp, clip)

proc currentFrustum*(): Frustum {.inline.} =
  ## The frustum stored by updateCurrentFrustum (invalid until the
  ## first update, and an invalid frustum culls nothing). Save and
  ## restore it around a nested BeginMode3D with setCurrentFrustum.
  current

proc setCurrentFrustum*(f: Frustum) {.inline.} =
  ## Restore a frustum saved with currentFrustum.
  current = f

proc sphereVisibleNow*(s: BoundingSphere): bool =
  ## Draw-path gate: false only when culling is enabled AND the
  ## (world-space) sphere is provably outside the current frustum,
  ## using the global margin. Always true while disabled. Updates
  ## the tested/culled counters only while enabled.
  if not cullingEnabled:
    return true
  inc testedCount
  result = sphereInFrustum(current, s, cullingMargin)
  if not result:
    inc culledCount

proc frustumCullingStats*(): tuple[tested, culled: int] {.inline.} =
  ## Draws gated by sphereVisibleNow since the last reset, and how
  ## many of them were culled. For on-device verification/logging.
  (testedCount, culledCount)

proc resetFrustumCullingStats*() =
  ## Zero the tested/culled counters.
  testedCount = 0
  culledCount = 0


# ------------------------------------------------------ fog culling
# Armed by the lights module for its lit pass only. A draw
# whose bounding sphere's nearest point is beyond the fog
# cutoff (linear end, or the 99.5% distance for exponential)
# is 100% fog color: skipping it is pixel-identical. Unknown
# bounds are never culled. Counters describe the last lit
# pass and count every gated draw (fog off / opted out counts
# everything as drawn), for HUDs and tests.

var
  fogPassActive: bool
  fogCutoff: float32 ## <= 0 = no distance culling this pass
  fogCameraPos: Vector3
  fogDrawnCount: int
  fogCulledCount: int

proc beginFogCullPass*(cameraPos: Vector3, cutoff: float32) =
  ## Internal (lights lit pass): arm fog culling and reset
  ## the drawn/culled counters.
  fogPassActive = true
  fogCameraPos = cameraPos
  fogCutoff = if isFinite32(cutoff): cutoff else: 0
  fogDrawnCount = 0
  fogCulledCount = 0

proc endFogCullPass*() =
  ## Internal (lights lit pass): disarm fog culling.
  fogPassActive = false
  fogCutoff = 0

proc sphereFogVisible*(s: BoundingSphere): bool =
  ## Draw-path gate: false only inside the lights lit pass
  ## when the sphere's nearest point is past the fog cutoff.
  if not fogPassActive:
    return true
  if fogCutoff > 0 and s.isValidSphere and
     (s.center - fogCameraPos).length - s.radius > fogCutoff:
    inc fogCulledCount
    return false
  inc fogDrawnCount
  true

proc fogCullingStats*(): tuple[drawn, culled: int] {.inline.} =
  ## Gated draws the last lit pass drew vs fog-culled.
  (fogDrawnCount, fogCulledCount)


# -------------------------------------------------------- 2D culling
# State + pure intersection math. The backend transforms draw
# bounds by the active Camera2D into target pixels and calls
# rectVisibleInTarget; counters snapshot at endFrame so the
# public getters describe the last completed frame (draws made
# into a render texture before BeginDrawing belong to that
# frame and are not wiped by BeginDrawing).

var
  culling2dEnabled = true       # default on; rlDisable* opts out
  culling2dMargin: float32 = 2  # target pixels of slack
  drawn2dCurrent: int
  culled2dCurrent: int
  drawn2dLast: int
  culled2dLast: int
  has2dLastFrame: bool

proc rlEnable2DCulling*() =
  ## rayndl extension: enable automatic 2D culling (the
  ## default). Shapes, texture, text and aseprite draws whose
  ## conservative bounds are provably outside the current
  ## target/scissor are skipped before any vertex emission;
  ## it must not change the rendered image. Custom shaders,
  ## VR, rlgl draws and the render-scale scene are excluded.
  culling2dEnabled = true

proc rlDisable2DCulling*() =
  ## rayndl extension: opt out of automatic 2D culling
  ## (on by default).
  culling2dEnabled = false

proc rlIs2DCullingEnabled*(): bool {.inline.} =
  ## rayndl extension: true while 2D culling is enabled.
  culling2dEnabled

proc rlSet2DCullingMargin*(marginPx: float32) =
  ## rayndl extension: slack in target pixels added around
  ## every 2D draw's bounds before testing (default 2, which
  ## covers SDF antialiasing, thin lines and clip rounding).
  ## Negative or NaN values are stored as 0.
  culling2dMargin =
    if isFinite32(marginPx): max(marginPx, 0.0'f32) else: 0

proc rlGet2DCullingMargin*(): float32 {.inline.} =
  ## rayndl extension: current 2D culling margin in target
  ## pixels (see setter).
  culling2dMargin

proc rectVisibleInTarget*(bounds: Rectangle, targetW, targetH: int,
                          scissor: array[4, int], hasScissor: bool,
                          marginPx: float32): bool =
  ## Pure test: may `bounds` (already in target pixels) paint
  ## anything inside a targetW x targetH target, intersected
  ## with `scissor` when `hasScissor`? Non-finite bounds or a
  ## non-finite margin resolve to visible; an empty scissor
  ## (width or height <= 0) paints nothing, so finite bounds
  ## are culled. Bounds are normalized, so negative width or
  ## height (flipped draws) test correctly. Touching an edge
  ## counts as visible.
  if not (isFinite32(bounds.x) and isFinite32(bounds.y) and
          isFinite32(bounds.width) and isFinite32(bounds.height) and
          isFinite32(marginPx)):
    return true
  if targetW <= 0 or targetH <= 0:
    return true # unknown target: never cull
  let m = max(marginPx, 0.0'f32)
  var loX = min(bounds.x, bounds.x + bounds.width) - m
  var hiX = max(bounds.x, bounds.x + bounds.width) + m
  var loY = min(bounds.y, bounds.y + bounds.height) - m
  var hiY = max(bounds.y, bounds.y + bounds.height) + m
  var clipLoX = 0.0'f32
  var clipLoY = 0.0'f32
  var clipHiX = targetW.float32
  var clipHiY = targetH.float32
  if hasScissor:
    if scissor[2] <= 0 or scissor[3] <= 0:
      return false
    clipLoX = max(clipLoX, scissor[0].float32)
    clipLoY = max(clipLoY, scissor[1].float32)
    clipHiX = min(clipHiX, (scissor[0] + scissor[2]).float32)
    clipHiY = min(clipHiY, (scissor[1] + scissor[3]).float32)
    if clipHiX < clipLoX or clipHiY < clipLoY:
      return false
  hiX >= clipLoX and loX <= clipHiX and
    hiY >= clipLoY and loY <= clipHiY

proc record2DCulling*(visible: bool) {.inline.} =
  ## Internal (backend gate): count one gated 2D draw.
  if visible: inc drawn2dCurrent
  else: inc culled2dCurrent

proc finish2DCullingFrame*() =
  ## Internal (backend endFrame): snapshot the counters as
  ## the last completed frame and start a fresh count.
  drawn2dLast = drawn2dCurrent
  culled2dLast = culled2dCurrent
  drawn2dCurrent = 0
  culled2dCurrent = 0
  has2dLastFrame = true

proc reset2DCullingStats*() =
  ## rayndl extension: zero the 2D culling counters (current
  ## and last frame).
  drawn2dCurrent = 0
  culled2dCurrent = 0
  drawn2dLast = 0
  culled2dLast = 0
  has2dLastFrame = false

proc Get2DDrawnCount*(): int {.inline.} =
  ## rayndl extension: gated 2D draws drawn in the last
  ## completed frame (the current frame's count before the
  ## first frame completes). Composite draws count their
  ## gated parts (glyphs, segments, nine-patch quads).
  if has2dLastFrame: drawn2dLast else: drawn2dCurrent

proc Get2DCulledCount*(): int {.inline.} =
  ## rayndl extension: gated 2D draws culled in the last
  ## completed frame (the current frame's count before the
  ## first frame completes).
  if has2dLastFrame: culled2dLast else: culled2dCurrent

proc culling2dStats*(): tuple[drawn, culled: int] {.inline.} =
  ## Internal: current-frame counters (tests/bench).
  (drawn2dCurrent, culled2dCurrent)
