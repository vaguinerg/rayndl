## camera3d.nim — 3D primitives and camera, raylib API.
## raylib's right-handed convention (Y up); projection on the CPU,
## a real depth buffer in SDL_GPU. Simple per-face shading on solids
## (as raylib does without lighting: flat color with a slight per-face
## variation to give a sense of volume).

import std/math
import ./types
import ./backend
import ./input

proc shade(color: Color, f: float32): Color =
  Color(r: uint8(min(color.r.float32 * f, 255)),
        g: uint8(min(color.g.float32 * f, 255)),
        b: uint8(min(color.b.float32 * f, 255)), a: color.a)

proc tri3d(a, b, c: Vector3, color: Color) =
  batchBegin(pkTri, depth = true)
  vert3d(a, color); vert3d(b, color); vert3d(c, color)
proc quad3d(a, b, c, d: Vector3, color: Color) =
  tri3d(a, b, c, color); tri3d(a, c, d, color)
proc line3d(a, b: Vector3, color: Color) =
  batchBegin(pkLine, depth = true)
  vert3d(a, color); vert3d(b, color)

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
  tri3d(v1, v2, v3, color)
proc DrawTriangleStrip3D*(points: openArray[Vector3], color: Color) =
  for i in 0 ..< points.len - 2:
    tri3d(points[i], points[i + 1], points[i + 2], color)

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
  let r = max(rings, 2)
  let s = max(slices, 3)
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
  let axis = normalize(endPos - startPos)
  let (u, v) = cylinderBasis(axis)
  let s = max(sides, 3)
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
  let hx = size.x / 2
  let hz = size.y / 2
  quad3d(vec3(centerPos.x - hx, centerPos.y, centerPos.z - hz),
         vec3(centerPos.x + hx, centerPos.y, centerPos.z - hz),
         vec3(centerPos.x + hx, centerPos.y, centerPos.z + hz),
         vec3(centerPos.x - hx, centerPos.y, centerPos.z + hz), color)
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
