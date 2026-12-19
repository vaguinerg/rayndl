## camera3d.nim — 3D primitives and camera, raylib API.
## raylib's right-handed convention (Y up); projection on the CPU,
## a real depth buffer in SDL_GPU. Simple per-face shading on solids
## (as raylib does without lighting: flat color with a slight per-face
## variation to give a sense of volume).

import std/math
import ./types
import ./backend
import ./input
import ./culling

proc primVisible(center: Vector3, radius: float32): bool =
  ## Solid-primitive gate: frustum (only inside BeginMode3D
  ## and only while frustum culling is enabled; the lights
  ## shadow passes force it on, testing casters against the
  ## light frustum), then fog distance (only inside the
  ## lights lit pass while fog culling is armed). Each
  ## disabled gate is one boolean check.
  if not inMode3d or vrActive: return true
  let sphere = BoundingSphere(center: center, radius: radius)
  sphereVisibleNow(sphere) and sphereFogVisible(sphere)

proc shade(color: Color, f: float32): Color =
  Color(r: uint8(min(color.r.float32 * f, 255)),
        g: uint8(min(color.g.float32 * f, 255)),
        b: uint8(min(color.b.float32 * f, 255)), a: color.a)

proc triBegin(color: Color, cullBack = true) =
  ## Opaque primitives (alpha 255, normal alpha blending) cull
  ## back faces by default, like raylib; rlDisableBackfaceCulling
  ## turns that off. Inside the lights shadow/lit passes they
  ## skip blending (opaque no-blend is on by default;
  ## rlDisableOpaqueNoBlend opts out): pixel-identical at
  ## alpha 1, and it keeps the Mali forward pixel kill working.
  ## Open user triangles
  ## pass cullBack = false: their winding is the caller's, so
  ## they stay double-sided.
  if color.a == 255 and blendMode == 0:
    runBeforeBatchHook() # batchBeginEx does not run it (rlgl order)
    batchBeginEx(BatchState(prim: pkTri, depthTest: true,
      depthWrite: true, noBlend: rlIsOpaqueNoBlendEnabled(),
      cullMode: if cullBack: currentCullMode() else: 0,
      scissor: if scissorStack.len > 0: scissorStack[^1]
               else: [-1, -1, -1, -1]))
  else:
    batchBegin(pkTri, depth = true)

proc tri3d(a, b, c: Vector3, color: Color, cullBack = true) =
  triBegin(color, cullBack)
  # Face normal as vertexNormal, so custom lighting shaders
  # (basic_lighting's DrawCube/DrawPlane) shade these primitives.
  let n = normalize(cross(b - a, c - a))
  vert3d(a, color, vec2(0, 0), n); vert3d(b, color, vec2(0, 0), n)
  vert3d(c, color, vec2(0, 0), n)
proc quad3d(a, b, c, d: Vector3, color: Color) =
  tri3d(a, b, c, color); tri3d(a, c, d, color)
proc tri3dN(a, b, c: Vector3, color: Color, n: Vector3) =
  ## tri3d with an explicit normal, for faces whose winding
  ## (chosen for visibility/culling) points the cross-product
  ## normal the wrong way for lighting.
  triBegin(color)
  vert3d(a, color, vec2(0, 0), n); vert3d(b, color, vec2(0, 0), n)
  vert3d(c, color, vec2(0, 0), n)
proc quad3dN(a, b, c, d: Vector3, color: Color, n: Vector3) =
  tri3dN(a, b, c, color, n); tri3dN(a, c, d, color, n)
proc line3d(a, b: Vector3, color: Color) =
  batchBegin(pkLine, depth = true)
  vert3d(a, color); vert3d(b, color)

proc cubeCorners(position, size: Vector3): array[8, Vector3]
proc spherePoint(center: Vector3, radius, theta, phi: float32): Vector3

# ------------------------------------------------- unit primitives
# Solid primitives draw from cached unit geometry in persistent
# GPU buffers, one instance per call (transform + tint, 80
# bytes), instead of expanding every triangle into the 192-byte
# CPU batch each frame. Adjacent calls of the same primitive
# merge into one instanced draw in batchBeginEx. The baked
# per-face shade factors ride the vertex color exactly as the
# CPU path shaded them (params.x = 2 in the static shader);
# the capsule keeps white vertices and shades by world normal
# (params.x = 1), matching its CPU litColor. Fallback to the
# CPU expansion: VR (per-eye duplication), a custom vertex
# shader outside the lights passes (it expects world-space
# vertexPosition from the batch), or a failed buffer upload.
type PrimBuilder = object
  verts: seq[StaticVert]
  indices: seq[uint32]
  normalW: int8 ## marker written to normal w (capsule lit factor)

proc pbTri(b: var PrimBuilder, a, c, d: Vector3, gray: float32,
           normal: Vector3) =
  let g = uint8(clamp(gray, 0.0'f32, 1.0'f32) * 255.0'f32 + 0.5'f32)
  let n = normalize(normal)
  for p in [a, c, d]:
    b.indices.add b.verts.len.uint32
    b.verts.add StaticVert(x: p.x, y: p.y, z: p.z,
      nx: int8(clamp(n.x * 127.0'f32, -127.0'f32, 127.0'f32)),
      ny: int8(clamp(n.y * 127.0'f32, -127.0'f32, 127.0'f32)),
      nz: int8(clamp(n.z * 127.0'f32, -127.0'f32, 127.0'f32)),
      nw: b.normalW,
      r: g, g: g, b: g, a: 255)

proc pbTriN(b: var PrimBuilder, a, c, d: Vector3, gray: float32,
            na, nc, nd: Vector3) =
  ## pbTri with per-vertex normals (capsule smooth shading).
  let g = uint8(clamp(gray, 0.0'f32, 1.0'f32) * 255.0'f32 + 0.5'f32)
  for (p, n0) in [(a, na), (c, nc), (d, nd)]:
    let n = normalize(n0)
    b.indices.add b.verts.len.uint32
    b.verts.add StaticVert(x: p.x, y: p.y, z: p.z,
      nx: int8(clamp(n.x * 127.0'f32, -127.0'f32, 127.0'f32)),
      ny: int8(clamp(n.y * 127.0'f32, -127.0'f32, 127.0'f32)),
      nz: int8(clamp(n.z * 127.0'f32, -127.0'f32, 127.0'f32)),
      nw: b.normalW,
      r: g, g: g, b: g, a: 255)

proc pbQuad(b: var PrimBuilder, a, c, d, e: Vector3, gray: float32) =
  let n = cross(c - a, d - a)
  b.pbTri(a, c, d, gray, n)
  b.pbTri(a, d, e, gray, n)

var primCache: seq[tuple[key: string, id: uint32]]
var nextPrimId = 0xF0000000'u32

proc primUnitId(key: string, build: proc(b: var PrimBuilder)): uint32 =
  for e in primCache:
    if e.key == key:
      if staticMeshBuffer(e.id).buf != nil: return e.id
      break
  var b: PrimBuilder
  build(b)
  if b.verts.len == 0: return 0
  var id = 0'u32
  for e in primCache:
    if e.key == key: id = e.id; break
  if id == 0:
    id = nextPrimId
    inc nextPrimId
    primCache.add (key, id)
  if uploadStaticMesh(id, b.verts, addr b.indices[0],
                      b.indices.len, true):
    id
  else:
    0

proc primUnitOk(): bool {.inline.} =
  not vrActive and
    (activeShader == nil or lightsOpaquePass or
     activeShader.vertShader == nil)

proc primMat(col0, col1, col2, origin: Vector3): Mat4 =
  [col0.x, col0.y, col0.z, 0, col1.x, col1.y, col1.z, 0,
   col2.x, col2.y, col2.z, 0, origin.x, origin.y, origin.z, 1]

proc drawPrimUnit(id: uint32, mat: Mat4, color: Color,
                  baked: bool): bool =
  if id == 0: return false
  let sb = staticMeshBuffer(id)
  if sb.buf == nil: return false
  runBeforeBatchHook() # batchBeginEx does not run it (rlgl order)
  var uniforms: array[160, uint8]
  copyMem(addr uniforms[0], unsafeAddr viewProj[0], 64)
  let identity = identityMat()
  copyMem(addr uniforms[64], unsafeAddr identity[0], 64)
  let white = [1.0'f32, 1, 1, 1]
  copyMem(addr uniforms[128], unsafeAddr white[0], 16)
  let params = [(if baked: 2.0'f32 else: 1.0'f32), 0, 0, 0]
  copyMem(addr uniforms[144], unsafeAddr params[0], 16)
  let opaque = color.a == 255 and blendMode == 0
  batchBeginEx(BatchState(prim: pkTri, depthTest: true,
    depthWrite: true,
    noBlend: opaque and rlIsOpaqueNoBlendEnabled(),
    cullMode: if opaque: currentCullMode() else: 0,
    scissor: if scissorStack.len > 0: scissorStack[^1]
             else: [-1, -1, -1, -1],
    staticBuf: sb.buf, staticIndexBuf: sb.indexBuf,
    staticIndex32: sb.index32, staticCount: sb.indexCount,
    staticUniforms: addr uniforms, variant: SV_INSTANCED,
    instanceColor: true,
    instances: @[InstanceData(mat: mat, color: [
      color.r.float32 / 255, color.g.float32 / 255,
      color.b.float32 / 255, color.a.float32 / 255])]))
  true

proc cubeUnitId(): uint32 =
  primUnitId("cube", proc(b: var PrimBuilder) =
    let c = cubeCorners(vec3(0, 0, 0), vec3(1, 1, 1))
    b.pbQuad(c[4], c[5], c[6], c[7], 0.85) # front +Z
    b.pbQuad(c[1], c[0], c[3], c[2], 0.55) # back -Z
    b.pbQuad(c[5], c[1], c[2], c[6], 0.7)  # right +X
    b.pbQuad(c[0], c[4], c[7], c[3], 0.7)  # left -X
    b.pbQuad(c[7], c[6], c[2], c[3], 1.0)  # top +Y
    b.pbQuad(c[0], c[1], c[5], c[4], 0.4)) # bottom -Y

proc planeUnitId(): uint32 =
  primUnitId("plane", proc(b: var PrimBuilder) =
    # Front-face-up winding, explicit up normal (see DrawPlane).
    b.pbTri(vec3(-0.5, 0, -0.5), vec3(-0.5, 0, 0.5),
            vec3(0.5, 0, 0.5), 1.0, vec3(0, 1, 0))
    b.pbTri(vec3(-0.5, 0, -0.5), vec3(0.5, 0, 0.5),
            vec3(0.5, 0, -0.5), 1.0, vec3(0, 1, 0)))

proc sphereUnitId(rings, slices: int): uint32 =
  primUnitId("sphere:" & $rings & ":" & $slices,
    proc(b: var PrimBuilder) =
      for i in 0 ..< rings:
        let phi0 = PI_F * i.float32 / rings.float32
        let phi1 = PI_F * (i + 1).float32 / rings.float32
        let f = 0.55'f32 + 0.45'f32 * (1 - i.float32 / rings.float32)
        for j in 0 ..< slices:
          let th0 = 2 * PI_F * j.float32 / slices.float32
          let th1 = 2 * PI_F * (j + 1).float32 / slices.float32
          b.pbQuad(spherePoint(vec3(0, 0, 0), 1, th0, phi0),
                   spherePoint(vec3(0, 0, 0), 1, th1, phi0),
                   spherePoint(vec3(0, 0, 0), 1, th1, phi1),
                   spherePoint(vec3(0, 0, 0), 1, th0, phi1), f))

proc cylinderUnitId(sides: int, ratio: float32): uint32 =
  primUnitId("cyl:" & $sides & ":" & $ratio,
    proc(b: var PrimBuilder) =
      # Unit: start ring radius 1 at y = 0, end ring radius
      # `ratio` at y = 1. The cylinderBasis frame (u, axis, v)
      # is left-handed (v = axis x u), so the unit ring runs
      # z = -sin(t) and the instance matrix carries -v: the
      # composed transform is a proper rotation and winding /
      # culling match the CPU expansion.
      proc ring(radius, y, t: float32): Vector3 =
        vec3(cos(t) * radius, y, -sin(t) * radius)
      for j in 0 ..< sides:
        let t0 = 2 * PI_F * j.float32 / sides.float32
        let t1 = 2 * PI_F * (j + 1).float32 / sides.float32
        let f = 0.6'f32 + 0.4'f32 * (0.5'f32 + 0.5'f32 * cos(t0))
        b.pbQuad(ring(1, 0, t0), ring(1, 0, t1),
                 ring(ratio, 1, t1), ring(ratio, 1, t0), f)
        b.pbTri(vec3(0, 0, 0), ring(1, 0, t1), ring(1, 0, t0),
                0.5, vec3(0, -1, 0))
        if ratio > 0:
          b.pbTri(vec3(0, 1, 0), ring(ratio, 1, t0),
                  ring(ratio, 1, t1), 0.9, vec3(0, 1, 0)))

proc capsuleUnitId(slices, rings: int, lenRatio: float32): uint32 =
  primUnitId("capsule:" & $slices & ":" & $rings & ":" & $lenRatio,
    proc(b: var PrimBuilder) =
      b.normalW = 127 # lights shader applies the CPU lit factor
      # Unit radius 1, cap centers at y = 0 and y = lenRatio,
      # white vertices with smooth normals (world-normal
      # shading happens in the shader, as the CPU litColor did).
      proc capPoint(centerY, capSign, a, t: float32):
          tuple[pos, normal: Vector3] =
        # z negated for the left-handed basis, as in the
        # cylinder unit geometry above.
        let n = vec3(cos(a) * cos(t), capSign * sin(a),
                     -cos(a) * sin(t))
        (vec3(n.x, centerY + n.y, n.z), n)
      for (centerY, capSign) in [(lenRatio, 1.0'f32), (0.0'f32, -1.0'f32)]:
        for i in 0 ..< rings:
          let a0 = (PI_F / 2) * i.float32 / rings.float32
          let a1 = (PI_F / 2) * (i + 1).float32 / rings.float32
          for j in 0 ..< slices:
            let t0 = 2 * PI_F * j.float32 / slices.float32
            let t1 = 2 * PI_F * (j + 1).float32 / slices.float32
            let p00 = capPoint(centerY, capSign, a0, t0)
            let p01 = capPoint(centerY, capSign, a0, t1)
            let p10 = capPoint(centerY, capSign, a1, t0)
            let p11 = capPoint(centerY, capSign, a1, t1)
            if capSign > 0:
              b.pbTriN(p00.pos, p01.pos, p10.pos, 1.0,
                       p00.normal, p01.normal, p10.normal)
              b.pbTriN(p01.pos, p11.pos, p10.pos, 1.0,
                       p01.normal, p11.normal, p10.normal)
            else:
              b.pbTriN(p00.pos, p10.pos, p01.pos, 1.0,
                       p00.normal, p10.normal, p01.normal)
              b.pbTriN(p01.pos, p10.pos, p11.pos, 1.0,
                       p01.normal, p10.normal, p11.normal)
      if lenRatio > 0:
        for j in 0 ..< slices:
          let t0 = 2 * PI_F * j.float32 / slices.float32
          let t1 = 2 * PI_F * (j + 1).float32 / slices.float32
          let n0 = vec3(cos(t0), 0, -sin(t0))
          let n1 = vec3(cos(t1), 0, -sin(t1))
          b.pbTriN(vec3(n0.x, 0, n0.z), vec3(n1.x, 0, n1.z),
                   vec3(n0.x, lenRatio, n0.z), 1.0, n0, n1, n0)
          b.pbTriN(vec3(n1.x, 0, n1.z), vec3(n1.x, lenRatio, n1.z),
                   vec3(n0.x, lenRatio, n0.z), 1.0, n1, n1, n0))

# ------------------------------------------------------------ clip planes
# rlgl commands (raylib exposes these through rlgl.h, not raylib.h).
proc rlSetClipPlanes*(nearPlane, farPlane: float64) =
  ## Set the near/far clip planes used by BeginMode3D projections.
  ## Tighten them for depth precision on large scenes (raylib defaults
  ## are 0.01/1000, which z-fights on big ground planes).
  cam3dNear = max(nearPlane.float32, 0.001'f32)
  cam3dFar = max(farPlane.float32, cam3dNear + 0.001'f32)
proc rlGetCullDistanceNear*(): float64 = cam3dNear.float64
proc rlGetCullDistanceFar*(): float64 = cam3dFar.float64

proc DrawLine3D*(startPos, endPos: Vector3, color: Color) =
  line3d(startPos, endPos, color)
proc DrawPoint3D*(position: Vector3, color: Color) =
  ## Point drawn as a small line cross (fixed world size).
  let s = 0.05'f32
  line3d(position - vec3(s, 0, 0), position + vec3(s, 0, 0), color)
  line3d(position - vec3(0, s, 0), position + vec3(0, s, 0), color)
  line3d(position - vec3(0, 0, s), position + vec3(0, 0, s), color)
proc DrawCircle3D*(center: Vector3, radius: float32,
                   rotationAxis: Vector3, rotationAngle: float32,
                   color: Color) =
  ## Circle in the XY plane rotated around rotationAxis (degrees).
  let axis = normalize(rotationAxis)
  let a = rotationAngle * DEG2RAD
  proc rot(p: Vector3): Vector3 =
    # Rodrigues
    p * cos(a) + cross(axis, p) * sin(a) +
      axis * (dot(axis, p) * (1 - cos(a)))
  const Segs = 36
  var prev = center + rot(vec3(radius, 0, 0))
  for i in 1 .. Segs:
    let t = i.float32 / Segs.float32 * 2 * PI_F
    let p = center + rot(vec3(cos(t) * radius, sin(t) * radius, 0))
    line3d(prev, p, color)
    prev = p
proc DrawTriangle3D*(v1, v2, v3: Vector3, color: Color) =
  tri3d(v1, v2, v3, color, cullBack = false)
proc DrawTriangleStrip3D*(points: openArray[Vector3], color: Color) =
  for i in 0 ..< points.len - 2:
    tri3d(points[i], points[i + 1], points[i + 2], color,
          cullBack = false)

proc cubeCorners(position, size: Vector3): array[8, Vector3] =
  let hx = size.x / 2; let hy = size.y / 2; let hz = size.z / 2
  [vec3(position.x - hx, position.y - hy, position.z - hz),
   vec3(position.x + hx, position.y - hy, position.z - hz),
   vec3(position.x + hx, position.y + hy, position.z - hz),
   vec3(position.x - hx, position.y + hy, position.z - hz),
   vec3(position.x - hx, position.y - hy, position.z + hz),
   vec3(position.x + hx, position.y - hy, position.z + hz),
   vec3(position.x + hx, position.y + hy, position.z + hz),
   vec3(position.x - hx, position.y + hy, position.z + hz)]

proc DrawCubeV*(position, size: Vector3, color: Color) =
  if not primVisible(position, size.length * 0.5'f32): return
  if primUnitOk() and drawPrimUnit(cubeUnitId(),
      primMat(vec3(size.x, 0, 0), vec3(0, size.y, 0),
              vec3(0, 0, size.z), position), color, baked = true):
    return
  let c = cubeCorners(position, size)
  quad3d(c[4], c[5], c[6], c[7], shade(color, 0.85)) # front +Z
  quad3d(c[1], c[0], c[3], c[2], shade(color, 0.55)) # back -Z
  quad3d(c[5], c[1], c[2], c[6], shade(color, 0.7))  # right +X
  quad3d(c[0], c[4], c[7], c[3], shade(color, 0.7))  # left -X
  quad3d(c[7], c[6], c[2], c[3], shade(color, 1.0))  # top +Y
  quad3d(c[0], c[1], c[5], c[4], shade(color, 0.4))  # bottom -Y
proc DrawCube*(position: Vector3, width, height, length: float32,
               color: Color) =
  DrawCubeV(position, vec3(width, height, length), color)
proc DrawCubeWiresV*(position, size: Vector3, color: Color) =
  let c = cubeCorners(position, size)
  for (a, b) in [(0, 1), (1, 2), (2, 3), (3, 0), (4, 5), (5, 6), (6, 7),
                 (7, 4), (0, 4), (1, 5), (2, 6), (3, 7)]:
    line3d(c[a], c[b], color)
proc DrawCubeWires*(position: Vector3, width, height, length: float32,
                    color: Color) =
  DrawCubeWiresV(position, vec3(width, height, length), color)

proc spherePoint(center: Vector3, radius, theta, phi: float32): Vector3 =
  vec3(center.x + radius * sin(phi) * cos(theta),
       center.y + radius * cos(phi),
       center.z + radius * sin(phi) * sin(theta))

proc DrawSphereEx*(centerPos: Vector3, radius: float32, rings, slices: int,
                   color: Color) =
  if not primVisible(centerPos, abs(radius)): return
  let r = max(rings, 2)
  let s = max(slices, 3)
  if primUnitOk() and drawPrimUnit(sphereUnitId(r, s),
      primMat(vec3(radius, 0, 0), vec3(0, radius, 0),
              vec3(0, 0, radius), centerPos), color, baked = true):
    return
  for i in 0 ..< r:
    let phi0 = PI_F * i.float32 / r.float32
    let phi1 = PI_F * (i + 1).float32 / r.float32
    let f = 0.55'f32 + 0.45'f32 * (1 - i.float32 / r.float32)
    for j in 0 ..< s:
      let th0 = 2 * PI_F * j.float32 / s.float32
      let th1 = 2 * PI_F * (j + 1).float32 / s.float32
      quad3d(spherePoint(centerPos, radius, th0, phi0),
             spherePoint(centerPos, radius, th1, phi0),
             spherePoint(centerPos, radius, th1, phi1),
             spherePoint(centerPos, radius, th0, phi1), shade(color, f))
proc DrawSphere*(centerPos: Vector3, radius: float32, color: Color) =
  DrawSphereEx(centerPos, radius, 16, 24, color)
proc DrawSphereWires*(centerPos: Vector3, radius: float32, rings,
                      slices: int, color: Color) =
  let r = max(rings, 2)
  let s = max(slices, 3)
  for i in 0 .. r:
    let phi = PI_F * i.float32 / r.float32
    var prev = spherePoint(centerPos, radius, 0, phi)
    for j in 1 .. s:
      let p = spherePoint(centerPos, radius,
                          2 * PI_F * j.float32 / s.float32, phi)
      line3d(prev, p, color)
      prev = p
  for j in 0 ..< s:
    let th = 2 * PI_F * j.float32 / s.float32
    var prev = spherePoint(centerPos, radius, th, 0)
    for i in 1 .. r:
      let p = spherePoint(centerPos, radius, th,
                          PI_F * i.float32 / r.float32)
      line3d(prev, p, color)
      prev = p

proc cylinderBasis(axis: Vector3): tuple[u, v: Vector3] =
  let helper = if abs(axis.y) < 0.9: vec3(0, 1, 0) else: vec3(1, 0, 0)
  let u = normalize(cross(helper, axis))
  (u, cross(axis, u))

proc DrawCylinderEx*(startPos, endPos: Vector3, startRadius, endRadius: float32,
                     sides: int, color: Color) =
  if not primVisible((startPos + endPos) * 0.5'f32,
      (endPos - startPos).length * 0.5'f32 +
      max(abs(startRadius), abs(endRadius))): return
  let axis = normalize(endPos - startPos)
  let (u, v) = cylinderBasis(axis)
  let s = max(sides, 3)
  if primUnitOk() and startRadius > 0 and endRadius >= 0 and
     (endPos - startPos).length > 1e-9 and drawPrimUnit(
      cylinderUnitId(s, endRadius / startRadius),
      primMat(u * startRadius, endPos - startPos, v * -startRadius,
              startPos), color, baked = true):
    return
  proc ringPoint(center: Vector3, radius, t: float32): Vector3 =
    center + u * (cos(t) * radius) + v * (sin(t) * radius)
  for j in 0 ..< s:
    let t0 = 2 * PI_F * j.float32 / s.float32
    let t1 = 2 * PI_F * (j + 1).float32 / s.float32
    let f = 0.6'f32 + 0.4'f32 * (0.5'f32 + 0.5'f32 * cos(t0))
    quad3d(ringPoint(startPos, startRadius, t0),
           ringPoint(startPos, startRadius, t1),
           ringPoint(endPos, endRadius, t1),
           ringPoint(endPos, endRadius, t0), shade(color, f))
    if startRadius > 0:
      tri3d(startPos, ringPoint(startPos, startRadius, t1),
            ringPoint(startPos, startRadius, t0), shade(color, 0.5))
    if endRadius > 0:
      tri3d(endPos, ringPoint(endPos, endRadius, t0),
            ringPoint(endPos, endRadius, t1), shade(color, 0.9))
proc DrawCylinder*(position: Vector3, radiusTop, radiusBottom,
                   height: float32, slices: int, color: Color) =
  DrawCylinderEx(position, position + vec3(0, height, 0), radiusBottom,
                 radiusTop, slices, color)
proc DrawCylinderWiresEx*(startPos, endPos: Vector3, startRadius,
                          endRadius: float32, sides: int, color: Color) =
  let axis = normalize(endPos - startPos)
  let (u, v) = cylinderBasis(axis)
  let s = max(sides, 3)
  proc ringPoint(center: Vector3, radius, t: float32): Vector3 =
    center + u * (cos(t) * radius) + v * (sin(t) * radius)
  for j in 0 ..< s:
    let t0 = 2 * PI_F * j.float32 / s.float32
    let t1 = 2 * PI_F * (j + 1).float32 / s.float32
    line3d(ringPoint(startPos, startRadius, t0),
           ringPoint(startPos, startRadius, t1), color)
    line3d(ringPoint(endPos, endRadius, t0),
           ringPoint(endPos, endRadius, t1), color)
    line3d(ringPoint(startPos, startRadius, t0),
           ringPoint(endPos, endRadius, t0), color)
proc DrawCylinderWires*(position: Vector3, radiusTop, radiusBottom,
                        height: float32, slices: int, color: Color) =
  DrawCylinderWiresEx(position, position + vec3(0, height, 0),
                      radiusBottom, radiusTop, slices, color)

proc DrawPlane*(centerPos: Vector3, size: Vector2, color: Color) =
  if not primVisible(centerPos,
      sqrt(size.x * size.x + size.y * size.y) * 0.5'f32): return
  if primUnitOk() and drawPrimUnit(planeUnitId(),
      primMat(vec3(size.x, 0, 0), vec3(0, 1, 0),
              vec3(0, 0, size.y), centerPos), color, baked = true):
    return
  let hx = size.x / 2
  let hz = size.y / 2
  # Winding front-face-up (cross product +Y), matching raylib:
  # the previous order pointed down, which zeroed the sun
  # diffuse in lighting shaders and, once the lights passes
  # started culling back faces, culled the ground entirely.
  # Explicit up normal kept for clarity.
  quad3dN(vec3(centerPos.x - hx, centerPos.y, centerPos.z - hz),
          vec3(centerPos.x - hx, centerPos.y, centerPos.z + hz),
          vec3(centerPos.x + hx, centerPos.y, centerPos.z + hz),
          vec3(centerPos.x + hx, centerPos.y, centerPos.z - hz),
          color, vec3(0, 1, 0))
proc DrawRay*(ray: Ray, color: Color) =
  line3d(ray.position, ray.position + ray.direction * 10, color)
proc DrawGrid*(slices: int, spacing: float32) =
  let half = slices.float32 * spacing / 2
  for i in 0 .. slices:
    let t = -half + i.float32 * spacing
    let col = if i == slices div 2: DARKGRAY else: LIGHTGRAY
    line3d(vec3(t, 0, -half), vec3(t, 0, half), col)
    line3d(vec3(-half, 0, t), vec3(half, 0, t), col)

# ------------------------------------------------------------------- camera
proc cameraForward(cam: Camera3D): Vector3 =
  normalize(cam.target - cam.position)
proc cameraRight(cam: Camera3D): Vector3 =
  normalize(cross(cameraForward(cam), cam.up))

proc rotateAroundAxis(v, axis: Vector3, angle: float32): Vector3 =
  let a = normalize(axis)
  v * cos(angle) + cross(a, v) * sin(angle) +
    a * (dot(a, v) * (1 - cos(angle)))

proc UpdateCameraPro*(camera: var Camera3D, movement, rotation: Vector3,
                      zoom: float32) =
  ## movement: x=forward/back, y=right/left, z=up/down.
  ## rotation: x=pitch, y=yaw, z=roll (degrees). zoom: moves toward target.
  let forward = cameraForward(camera)
  let right = cameraRight(camera)
  let up = cross(right, forward)
  let delta = forward * movement.x + right * movement.y + up * movement.z
  camera.position = camera.position + delta
  camera.target = camera.target + delta
  if rotation.y != 0:
    let view = rotateAroundAxis(camera.target - camera.position,
                                camera.up, -rotation.y * DEG2RAD)
    camera.target = camera.position + view
  if rotation.x != 0:
    let view = rotateAroundAxis(camera.target - camera.position,
                                cameraRight(camera),
                                rotation.x * DEG2RAD)
    camera.target = camera.position + view
  if rotation.z != 0:
    camera.up = rotateAroundAxis(camera.up, cameraForward(camera),
                                 rotation.z * DEG2RAD)
  if zoom != 0:
    let view = camera.target - camera.position
    let dist = max(view.length - zoom, 0.1'f32)
    camera.position = camera.target - normalize(view) * dist

proc UpdateCamera*(camera: var Camera3D, mode: int) =
  ## raylib modes: FREE/ORBITAL/FIRST_PERSON/THIRD_PERSON/CUSTOM.
  ## WASD/arrows move, mouse (drag or delta) rotates, wheel zooms.
  let dt = max(frameTime, 0.001'f32)
  if mode == CAMERA_CUSTOM.ord:
    return
  if mode == CAMERA_ORBITAL.ord:
    let view = rotateAroundAxis(camera.position - camera.target,
                                camera.up, 0.5'f32 * dt)
    camera.position = camera.target + view
    let wheel = GetMouseWheelMove()
    if wheel != 0:
      UpdateCameraPro(camera, vec3(0, 0, 0), vec3(0, 0, 0), wheel)
    return
  let moveSpeed = 5.0'f32 * dt
  var movement = vec3(0, 0, 0)
  if IsKeyDown(KEY_W) or IsKeyDown(KEY_UP): movement.x += moveSpeed
  if IsKeyDown(KEY_S) or IsKeyDown(KEY_DOWN): movement.x -= moveSpeed
  if IsKeyDown(KEY_D) or IsKeyDown(KEY_RIGHT): movement.y += moveSpeed
  if IsKeyDown(KEY_A) or IsKeyDown(KEY_LEFT): movement.y -= moveSpeed
  if IsKeyDown(KEY_SPACE) or IsKeyDown(KEY_E): movement.z += moveSpeed
  if IsKeyDown(KEY_Q) or IsKeyDown(KEY_LEFT_CONTROL):
    movement.z -= moveSpeed
  let delta = GetMouseDelta()
  let rotateAroundTarget = mode == CAMERA_THIRD_PERSON.ord
  if rotateAroundTarget:
    # Orbit the camera around the target with the mouse.
    var view = camera.position - camera.target
    view = rotateAroundAxis(view, camera.up, -delta.x * 0.003'f32)
    view = rotateAroundAxis(view, cameraRight(camera),
                            -delta.y * 0.003'f32)
    camera.position = camera.target + view
    UpdateCameraPro(camera, vec3(0, 0, 0), vec3(0, 0, 0),
                    GetMouseWheelMove())
  else:
    UpdateCameraPro(camera, movement,
                    vec3(-delta.y * 0.15'f32, delta.x * 0.15'f32, 0),
                    GetMouseWheelMove())

proc GetWorldToScreenEx*(position: Vector3, camera: Camera3D,
                         width, height: int): Vector2 =
  let aspect = width.float32 / max(height, 1).float32
  let m = mulMat(projMatrix(camera, aspect), viewMatrix(camera))
  let clip = transformPoint(m, position)
  if clip[3] == 0: return vec2(0, 0)
  let ndcX = clip[0] / clip[3]
  let ndcY = clip[1] / clip[3]
  vec2((ndcX + 1) / 2 * width.float32, (1 - ndcY) / 2 * height.float32)
proc GetWorldToScreen*(position: Vector3, camera: Camera3D): Vector2 =
  GetWorldToScreenEx(position, camera, screenW, screenH)

proc GetScreenToWorldRayEx*(position: Vector2, camera: Camera3D,
                            width, height: int): Ray =
  let aspect = width.float32 / max(height, 1).float32
  let ndcX = 2 * position.x / width.float32 - 1
  let ndcY = 1 - 2 * position.y / height.float32
  let forward = cameraForward(camera)
  let right = cameraRight(camera)
  let up = cross(right, forward)
  if camera.projection == CAMERA_ORTHOGRAPHIC.ord:
    let top = camera.fovy / 2
    let origin = camera.position + right * (ndcX * top * aspect) +
                 up * (ndcY * top)
    return Ray(position: origin, direction: forward)
  let tanHalf = tan(camera.fovy * DEG2RAD / 2)
  let dir = normalize(forward + right * (ndcX * tanHalf * aspect) +
                      up * (ndcY * tanHalf))
  Ray(position: camera.position, direction: dir)
proc GetScreenToWorldRay*(position: Vector2, camera: Camera3D): Ray =
  GetScreenToWorldRayEx(position, camera, screenW, screenH)

# ------------------------------------------------- capsule / billboard / box
# (raylib module: models; kept here with the other 3D primitives)

proc tri3dC(a, b, c: Vector3, ca, cb, cc: Color,
            na: Vector3 = vec3(0, 1, 0), nb: Vector3 = vec3(0, 1, 0),
            nc: Vector3 = vec3(0, 1, 0)) =
  triBegin(ca)
  vert3d(a, ca, vec2(0, 0), na); vert3d(b, cb, vec2(0, 0), nb)
  vert3d(c, cc, vec2(0, 0), nc)

const LightDir3d = vec3(0.35, 0.85, 0.4) ## fixed CPU light (see models.nim)
proc litColor(color: Color, normal: Vector3): Color =
  ## Simple diffuse + ambient, matching models.nim mesh lighting so
  ## primitives and meshes shade consistently.
  let n = normalize(normal)
  let d = max(dot(n, normalize(LightDir3d)), 0.0'f32)
  shade(color, 0.45'f32 + 0.55'f32 * d)

proc capsuleBasis(startPos, endPos: Vector3):
    tuple[axis, u, v: Vector3, sphereCase: bool] =
  var dir = endPos - startPos
  let sphereCase = dir.length < 1e-9
  if sphereCase: dir = vec3(0, 1, 0)
  let axis = normalize(dir)
  let (u, v) = cylinderBasis(axis)
  (axis, u, v, sphereCase)

proc DrawCapsule*(startPos, endPos: Vector3, radius: float32,
                  slices, rings: int, color: Color) =
  if not primVisible((startPos + endPos) * 0.5'f32,
      (endPos - startPos).length * 0.5'f32 + abs(radius)):
    return
  ## Capsule with the center of its sphere caps at startPos and endPos
  ## (raylib semantics). rings = subdivisions per hemisphere cap.
  let s = max(slices, 3)
  let r = max(rings, 1)
  let (axis, u, v, sphereCase) = capsuleBasis(startPos, endPos)
  if primUnitOk() and radius > 0 and drawPrimUnit(
      capsuleUnitId(s, r,
        (endPos - startPos).length / radius),
      primMat(u * radius, axis * radius, v * -radius, startPos),
      color, baked = false):
    return
  # Cap point: center + radius*(sin(a)*capAxis + cos(a)*(cos t*u + sin t*v))
  # with a in [0, PI/2] from the equator to the pole.
  proc capPoint(center, capAxis: Vector3, a, t: float32):
      tuple[pos, normal: Vector3] =
    let n = capAxis * sin(a) + u * (cos(a) * cos(t)) +
            v * (cos(a) * sin(t))
    (center + n * radius, n)
  for (center, capAxis) in [(endPos, axis), (startPos, axis * -1.0'f32)]:
    for i in 0 ..< r:
      let a0 = (PI_F / 2) * i.float32 / r.float32
      let a1 = (PI_F / 2) * (i + 1).float32 / r.float32
      for j in 0 ..< s:
        let t0 = 2 * PI_F * j.float32 / s.float32
        let t1 = 2 * PI_F * (j + 1).float32 / s.float32
        let p00 = capPoint(center, capAxis, a0, t0)
        let p01 = capPoint(center, capAxis, a0, t1)
        let p10 = capPoint(center, capAxis, a1, t0)
        let p11 = capPoint(center, capAxis, a1, t1)
        # Winding flipped for the start cap so faces point outwards.
        if capAxis == axis:
          tri3dC(p00.pos, p01.pos, p10.pos, litColor(color, p00.normal),
                 litColor(color, p01.normal), litColor(color, p10.normal),
                 p00.normal, p01.normal, p10.normal)
          tri3dC(p01.pos, p11.pos, p10.pos, litColor(color, p01.normal),
                 litColor(color, p11.normal), litColor(color, p10.normal),
                 p01.normal, p11.normal, p10.normal)
        else:
          tri3dC(p00.pos, p10.pos, p01.pos, litColor(color, p00.normal),
                 litColor(color, p10.normal), litColor(color, p01.normal),
                 p00.normal, p10.normal, p01.normal)
          tri3dC(p01.pos, p10.pos, p11.pos, litColor(color, p01.normal),
                 litColor(color, p10.normal), litColor(color, p11.normal),
                 p01.normal, p10.normal, p11.normal)
  if not sphereCase:
    for j in 0 ..< s:
      let t0 = 2 * PI_F * j.float32 / s.float32
      let t1 = 2 * PI_F * (j + 1).float32 / s.float32
      let n0 = u * cos(t0) + v * sin(t0)
      let n1 = u * cos(t1) + v * sin(t1)
      let a0 = startPos + n0 * radius
      let a1 = startPos + n1 * radius
      let b0 = endPos + n0 * radius
      let b1 = endPos + n1 * radius
      tri3dC(a0, a1, b0, litColor(color, n0), litColor(color, n1),
             litColor(color, n0), n0, n1, n0)
      tri3dC(a1, b1, b0, litColor(color, n1), litColor(color, n1),
             litColor(color, n0), n1, n1, n0)

proc DrawCapsuleWires*(startPos, endPos: Vector3, radius: float32,
                       slices, rings: int, color: Color) =
  ## Capsule wireframe, cap centers at startPos and endPos.
  let s = max(slices, 3)
  let r = max(rings, 1)
  let (axis, u, v, sphereCase) = capsuleBasis(startPos, endPos)
  proc capPoint(center, capAxis: Vector3, a, t: float32): Vector3 =
    center + (capAxis * sin(a) + u * (cos(a) * cos(t)) +
              v * (cos(a) * sin(t))) * radius
  for (center, capAxis) in [(endPos, axis), (startPos, axis * -1.0'f32)]:
    for i in 0 .. r: # rings (including equator and pole)
      let a = (PI_F / 2) * i.float32 / r.float32
      var prev = capPoint(center, capAxis, a, 0)
      for j in 1 .. s:
        let p = capPoint(center, capAxis, a,
                         2 * PI_F * j.float32 / s.float32)
        line3d(prev, p, color)
        prev = p
    for j in 0 ..< s: # meridians over the cap
      let t = 2 * PI_F * j.float32 / s.float32
      var prev = capPoint(center, capAxis, 0, t)
      for i in 1 .. r:
        let p = capPoint(center, capAxis,
                         (PI_F / 2) * i.float32 / r.float32, t)
        line3d(prev, p, color)
        prev = p
  if not sphereCase:
    for j in 0 ..< s:
      let t = 2 * PI_F * j.float32 / s.float32
      let n = u * cos(t) + v * sin(t)
      line3d(startPos + n * radius, endPos + n * radius, color)

proc DrawBoundingBox*(box: BoundingBox, color: Color) =
  ## Draw bounding box (wires).
  let size = vec3(abs(box.max.x - box.min.x), abs(box.max.y - box.min.y),
                  abs(box.max.z - box.min.z))
  let center = vec3(box.min.x + size.x / 2, box.min.y + size.y / 2,
                    box.min.z + size.z / 2)
  DrawCubeWires(center, size.x, size.y, size.z, color)

proc DrawBillboardPro*(camera: Camera3D, texture: Texture2D,
                       source: Rectangle, position, up: Vector3,
                       size, origin: Vector2, rotation: float32,
                       tint: Color) =
  ## Billboard defined by source rectangle and rotation (degrees,
  ## around the view axis through position). Same construction as
  ## raylib: right vector from the camera view matrix, up as given.
  let texture = resolveTexture(texture)
  if texture.internalTex == nil or texture.width == 0 or
     texture.height == 0:
    return
  let forward = normalize(camera.target - camera.position)
  var right = normalize(cross(forward, camera.up)) * size.x
  var upv = up * size.y
  var src = source
  var org = origin
  if size.x < 0:
    src.width = -src.width
    right = right * -1.0'f32
    org.x = -org.x
  if size.y < 0:
    src.height = -src.height
    upv = upv * -1.0'f32
    org.y = -org.y
  let origin3d = normalize(right) * org.x + normalize(upv) * org.y
  var points = [vec3(0, 0, 0), right, right + upv, upv]
  let rotAxis = cross(right, upv)
  for i in 0 ..< 4:
    points[i] = points[i] - origin3d
    if rotation != 0 and rotAxis.length > 1e-9:
      points[i] = rotateAroundAxis(points[i], rotAxis,
                                   rotation * DEG2RAD)
    points[i] = points[i] + position
  let tw = texture.width.float32
  let th = texture.height.float32
  let uvs = [vec2(src.x / tw, (src.y + src.height) / th),
             vec2((src.x + src.width) / tw, (src.y + src.height) / th),
             vec2((src.x + src.width) / tw, src.y / th),
             vec2(src.x / tw, src.y / th)]
  batchBegin(pkTri, tkColor, texture.internalTex,
             texture.internalSampler, depth = true)
  for idx in [0, 1, 2, 0, 2, 3]:
    vert3d(points[idx], tint, uvs[idx])

proc DrawBillboardRec*(camera: Camera3D, texture: Texture2D,
                       source: Rectangle, position: Vector3,
                       size: Vector2, tint: Color) =
  ## Billboard (part of a texture defined by a rectangle), locked on Y.
  DrawBillboardPro(camera, texture, source, position, vec3(0, 1, 0),
                   size, size * 0.5'f32, 0, tint)

proc DrawBillboard*(camera: Camera3D, texture: Texture2D,
                    position: Vector3, scale: float32, tint: Color) =
  ## Billboard texture; scale is its height in world units.
  let source = rect(0, 0, texture.width.float32, texture.height.float32)
  let aspect = if texture.height != 0:
      abs(texture.width.float32 / texture.height.float32) else: 1.0'f32
  DrawBillboardRec(camera, texture, source, position,
                   vec2(scale * aspect, scale), tint)
