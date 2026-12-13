## rayndl example - tech demo
##
## A rotating showcase of the performance work in rayndl: one scene
## per technique, 15 seconds each, looping. Every scene is built to
## be far heavier than the old CPU paths could afford (thousands of
## instances, shadow-casting lights, transparent smoke, a culled
## city, GPU-skinned creatures, a heavy 2D HUD, mipmapped spheres).
##
## This is a benchmark by QUANTITY with a fixed ceiling per
## scene: every scene starts at 8% of its ceiling and ramps the
## quantity up every 0.75 s while the FPS stays at or above 58,
## stepping back (x0.8) whenever the FPS drops below 55. The
## HUD shows the current count, the ceiling, the maximum
## reached this scene and the FPS - that maximum is the
## benchmark result. Quantity is the only variable: no quality
## levels, no render scale. Starting low also means nothing huge
## is allocated/drawn on the first frame (an earlier full-blast
## version reset the Android GUI on a Galaxy A17, likely GPU
## memory/watchdog). No MSAA (it forced a full-screen multisample
## offscreen + resolve on mobile); fixed flags:
## FLAG_DIRECT_SWAPCHAIN_HINT, FLAG_OPAQUE_NO_BLEND_HINT.
##
## Scene changes and a 5-second heartbeat are written with
## TraceLog, which rayndl also appends to its log.txt (on Android:
## Android/data/<package>/files/log.txt), so a crash report can
## say exactly which scene and second it died in.
##
## Controls: SPACE / RIGHT / tap / click skips to the next scene.
## Everything is procedural; no external assets.
##
## Test hooks (environment, desktop): RAYNDL_TECH_DEMO_SCENE_SECONDS,
## RAYNDL_TECH_DEMO_START_SCENE, RAYNDL_TECH_DEMO_FRAMES (exit after
## N frames), RAYNDL_TECH_DEMO_SCREENSHOT_DIR (one PNG per scene),
## RAYNDL_TECH_DEMO_RAMP=full (start at the ceiling, screenshots).

import std/[algorithm, math, os, strformat, strutils]
import rayndl

# ------------------------------------------------------------------
# Deterministic RNG so layouts are identical on every run/device.
var rngState = 0x2545F491'u32
proc rnd(): float32 =
  rngState = rngState * 1664525'u32 + 1013904223'u32
  ((rngState shr 9) and 0x7FFFFF'u32).float32 / 8388608.0'f32
proc rndRange(a, b: float32): float32 = a + rnd() * (b - a)
proc fract(x: float32): float32 = x - floor(x)

# ------------------------------------------------------------------
const SceneCount = 7
const SceneNames = [
  "Instanced Forest",
  "Lights and Shadows",
  "Smoke",
  "Frustum-Culled City",
  "GPU-Skinned Creatures",
  "Heavy 2D HUD",
  "Mipmapped Spheres"]
const SceneTech = [
  "DrawMeshInstanced: thousands of trees, 2 draw calls",
  "rlights: moving spotlights with shadows, static GPU geometry",
  "thousands of transparent billboards (lean 2D batch)",
  "rlEnableFrustumCulling: off-screen buildings skipped",
  "GPU skinning: bone matrices only, no CPU vertex deformation",
  "lean indexed 2D batch: thousands of shapes and texts",
  "GenTextureMipmaps: checker spheres near and far, scale 1.0"]

# Fixed quantity ceiling per scene. The ramp starts at 8% of
# the ceiling and climbs in steps while the FPS allows, so
# nothing huge is allocated/drawn on the first frame: an
# earlier full-blast version (6000 trees, 6 shadow lights,
# 5000 billboards, 3136 buildings, 96 creatures, 6000 2D
# elements, MSAA 4x, all on frame one) reset the Android GUI
# on a Galaxy A17, likely GPU memory/watchdog. Ceilings are
# sized for that class of device (Mali-G68, shared memory).
const MaxCounts = [15000, 8, 5000, 5000, 250, 4000, 150]
  # trees, lights, smoke, buildings, creatures, 2D elements, spheres
const RampStartFraction = 0.08'f32 # start at 8% of the ceiling
const RampStepSecs  = 0.75'f32
const RampUpFactor  = 1.25'f32 # per step while FPS >= 58
const RampDownFactor = 0.8'f32 # per step while FPS < 55

type Demo = object
  scene: int
  sceneTime: float32
  sceneSeconds: float32
  counterText: string
  totalFrames: int
  lastHeartbeat: float32
  qty: float32         # current quantity, capped at the ceiling
  rampTimer: float32
  rampBoost: bool      # test hook: start at the ceiling
  fpsEma: float32
  curCount: int        # quantity drawn this frame
  maxReached: int      # max quantity reached this scene
  # shared assets
  ground: Model
  trunkMesh, foliageMesh: Mesh
  treeTrunks, treeTops: seq[Matrix]
  knotModel, sphereModel, cubeModel: Model
  smokeTex: Texture2D
  buildingModel: Model
  buildings: seq[tuple[pos: Vector3, scale: float32, tint: Color]]
  creatureBase: Model
  creatures: seq[Model]
  creatureAnim: ModelAnimation
  checkerTex: Texture2D
  spheres: seq[Vector3]
  trunkMat, leafMat, checkerGroundMat, checkerSphereMat: Material
  creatureTints: seq[Color]
  rlgCtx: RLG_Context
  shotDir: string
  shotTaken: bool
  smokeOrder: seq[tuple[dist: float32, idx: int]]

proc orbitCamera(radius, height, speed, t: float32,
                 targetY: float32 = 0): Camera3D =
  let a = t * speed
  Camera3D(position: vec3(sin(a) * radius, height, cos(a) * radius),
           target: vec3(0, targetY, 0), up: vec3(0, 1, 0),
           fovy: 50, projection: CAMERA_PERSPECTIVE.ord)

proc ceiling(d: Demo): int = MaxCounts[d.scene]

proc rampCount(d: var Demo, minimum: int = 1): int =
  ## Current quantity, never above the scene ceiling; tracks
  ## the maximum reached.
  result = clamp(int(d.qty), minimum, d.ceiling)
  d.curCount = result
  if result > d.maxReached: d.maxReached = result

proc updateRamp(d: var Demo, dt: float32) =
  ## Quantity ramp with ceiling: start at 8% of the ceiling,
  ## step up every 0.75 s while FPS >= 58, step back (x0.8)
  ## while FPS < 55. The band between holds the quantity.
  if dt <= 0: return
  let fps = 1.0'f32 / dt
  d.fpsEma = if d.fpsEma <= 0: fps
             else: d.fpsEma * 0.92'f32 + fps * 0.08'f32
  d.rampTimer += dt
  if d.rampTimer < RampStepSecs: return
  d.rampTimer = 0
  let cap = d.ceiling.float32
  if d.fpsEma >= 58.0'f32 and d.qty < cap:
    d.qty = min(cap, max(d.qty * RampUpFactor, d.qty + 1))
    TraceLog(LOG_INFO, "tech demo: ramp up qty %i/%i (ema %i FPS)",
             $int(d.qty), $d.ceiling, $int(d.fpsEma))
  elif d.fpsEma < 55.0'f32:
    let floorQty = max(1.0'f32, cap * RampStartFraction)
    d.qty = max(floorQty, d.qty * RampDownFactor)
    TraceLog(LOG_INFO, "tech demo: ramp down qty %i/%i (ema %i FPS)",
             $int(d.qty), $d.ceiling, $int(d.fpsEma))

# ------------------------------------------------------------- assets
proc makeSmokeTexture(): Texture2D =
  ## Soft radial-gradient sprite, generated per pixel.
  const S = 128
  var img = GenImageColor(S, S, color(0, 0, 0, 0))
  for y in 0 ..< S:
    for x in 0 ..< S:
      let dx = (x.float32 / S - 0.5'f32) * 2
      let dy = (y.float32 / S - 0.5'f32) * 2
      let d = sqrt(dx * dx + dy * dy)
      let a = clamp(1.0'f32 - d, 0, 1)
      let alpha = int(a * a * a * 230)
      ImageDrawPixel(img, x, y, color(235, 238, 245, alpha))
  result = LoadTextureFromImage(img)
  UnloadImage(img)

proc makeCheckerTexture(): Texture2D =
  var img = GenImageChecked(512, 512, 32, 32,
                            color(240, 240, 240, 255),
                            color(30, 90, 200, 255))
  result = LoadTextureFromImage(img)
  UnloadImage(img)
  GenTextureMipmaps(result) # GPU mip chain for the far field

proc makeCreatureMesh(): Mesh =
  ## Tapered tube along +X with a chain of 8 bones; vertices blend
  ## the two nearest bones. Pure procedural skinning demo.
  const Segs = 28
  const Radial = 10
  const Bones = 8
  const Length = 6.0'f32
  result.vertexCount = (Segs + 1) * Radial
  result.triangleCount = Segs * Radial * 2
  for s in 0 .. Segs:
    let u = s.float32 / Segs.float32
    let x = (u - 0.5'f32) * Length
    let radius = 0.55'f32 * sin(PI.float32 * (0.15'f32 + 0.85'f32 * u)) *
                 (1.0'f32 - u * 0.55'f32) + 0.05'f32
    let boneF = u * (Bones - 1).float32
    let b0 = min(int(boneF), Bones - 2)
    let w1 = boneF - b0.float32
    for r in 0 ..< Radial:
      let ang = r.float32 / Radial.float32 * 2 * PI.float32
      let cy = cos(ang); let sz = sin(ang)
      result.vertices.add [x, cy * radius, sz * radius]
      result.normals.add [0.0'f32, cy, sz]
      result.texcoords.add [u * 4, r.float32 / Radial.float32]
      result.colors.add [255'u8, 255, 255, 255]
      result.boneIds.add [b0.uint8, (b0 + 1).uint8, 0'u8, 0]
      result.boneWeights.add [1.0'f32 - w1, w1, 0, 0]
  for s in 0 ..< Segs:
    for r in 0 ..< Radial:
      let a = (s * Radial + r).uint32
      let b = (s * Radial + (r + 1) mod Radial).uint32
      let c = ((s + 1) * Radial + r).uint32
      let e = ((s + 1) * Radial + (r + 1) mod Radial).uint32
      result.indices.add [a, c, b, b, c, e]
  result.boneCount = Bones
  UploadMesh(result, false)

proc makeCreatureAnim(): ModelAnimation =
  ## 60-frame swimming wave over the 8-bone chain.
  const Bones = 8
  const Frames = 60
  result.boneCount = Bones
  result.frameCount = Frames
  result.name = "swim"
  for b in 0 ..< Bones:
    result.bones.add BoneInfo(name: "bone" & $b,
                              parent: b - 1)
  for f in 0 ..< Frames:
    var pose: seq[Transform]
    let phase = f.float32 / Frames.float32 * 2 * PI.float32
    for b in 0 ..< Bones:
      let u = b.float32 / (Bones - 1).float32
      let x = (u - 0.5'f32) * 6.0'f32
      let sway = sin(phase - u * 4.5'f32) * 0.45'f32 * u
      let bend = cos(phase - u * 4.5'f32) * 0.35'f32 * u
      pose.add Transform(
        translation: vec3(x, sway, 0),
        rotation: QuaternionFromAxisAngle(vec3(0, 0, 1), bend),
        scale: vec3(1, 1, 1))
    result.framePoses.add pose

proc buildAssets(d: var Demo) =
  d.ground = LoadModelFromMesh(GenMeshPlane(300, 300, 1, 1))
  d.trunkMesh = GenMeshCylinder(0.18, 1.6, 6)
  UploadMesh(d.trunkMesh, false)
  d.foliageMesh = GenMeshCone(1.1, 3.4, 8)
  UploadMesh(d.foliageMesh, false)
  d.knotModel = LoadModelFromMesh(GenMeshKnot(1.1, 0.45, 48, 16))
  d.sphereModel = LoadModelFromMesh(GenMeshSphere(1.0, 16, 24))
  d.cubeModel = LoadModelFromMesh(GenMeshCube(1.6, 1.6, 1.6))
  d.smokeTex = makeSmokeTexture()
  d.buildingModel = LoadModelFromMesh(GenMeshCube(1, 1, 1))
  # Creatures: copies of one skinned model, each with its own bone
  # matrices (phase offset), sharing the uploaded static buffers.
  var base = LoadModelFromMesh(makeCreatureMesh())
  base.boneCount = 8
  for b in 0 ..< 8:
    base.bones.add BoneInfo(name: "bone" & $b, parent: b - 1)
    let u = b.float32 / 7.0'f32
    base.bindPose.add Transform(
      translation: vec3((u - 0.5'f32) * 6.0'f32, 0, 0),
      rotation: QuaternionFromAxisAngle(vec3(0, 0, 1), 0),
      scale: vec3(1, 1, 1))
  d.creatureAnim = makeCreatureAnim()
  d.creatureBase = base
  d.checkerTex = makeCheckerTexture()
  # rlights context (shadow atlas) is created lazily on first
  # entering the lights scene, not at startup.
  # Materials are created once here, never per frame.
  d.trunkMat = LoadMaterialDefault()
  d.trunkMat.maps[MATERIAL_MAP_DIFFUSE.ord].color =
    color(110, 74, 44, 255)
  d.leafMat = LoadMaterialDefault()
  d.leafMat.maps[MATERIAL_MAP_DIFFUSE.ord].color =
    color(34, 150, 62, 255)
  d.checkerGroundMat = LoadMaterialDefault()
  d.checkerGroundMat.maps[MATERIAL_MAP_DIFFUSE.ord].texture =
    d.checkerTex
  d.checkerGroundMat.maps[MATERIAL_MAP_DIFFUSE.ord].color = WHITE
  d.checkerSphereMat = LoadMaterialDefault()
  d.checkerSphereMat.maps[MATERIAL_MAP_DIFFUSE.ord].texture =
    d.checkerTex
  d.checkerSphereMat.maps[MATERIAL_MAP_DIFFUSE.ord].color =
    color(255, 190, 120, 255)

# ------------------------------------------- incremental growth
# Scene data grows on demand as the ramp climbs toward the
# ceiling (seq.add is amortized); nothing for the full ceiling
# is allocated up front.
proc ensureTrees(d: var Demo, n: int): int =
  result = n
  while d.treeTrunks.len < n:
    let x = rndRange(-95, 95); let z = rndRange(-95, 95)
    let s = rndRange(0.8, 2.1)
    let rot = MatrixRotateY(rndRange(0, 6.28))
    d.treeTrunks.add MatrixMultiply(rot, MatrixMultiply(
      MatrixScale(s, s, s), MatrixTranslate(x, 0.8 * s, z)))
    d.treeTops.add MatrixMultiply(rot, MatrixMultiply(
      MatrixScale(s, s, s), MatrixTranslate(x, (1.6 + 1.7) * s, z)))

proc ensureBuildings(d: var Demo, n: int): int =
  result = n
  while d.buildings.len < n:
    let i = d.buildings.len
    let fi = i.float32
    # Golden-angle spiral, denser near the center.
    let r = 4.6'f32 * sqrt(fi + 1)
    let a = fi * 2.39996'f32
    let h = 2.0'f32 + fract(fi * 0.754877'f32) * 14.0'f32
    d.buildings.add (
      pos: vec3(sin(a) * r, h / 2, cos(a) * r),
      scale: h,
      tint: color(int(90 + 140 * fract(fi * 0.318'f32)),
                  int(90 + 130 * fract(fi * 0.531'f32)),
                  int(120 + 135 * fract(fi * 0.731'f32)), 255))

proc ensureCreatures(d: var Demo, n: int): int =
  result = n
  const palette = [color(255, 140, 60, 255), color(80, 200, 255, 255),
                   color(180, 255, 120, 255), color(255, 110, 190, 255),
                   color(255, 220, 90, 255)]
  while d.creatures.len < n:
    d.creatureTints.add palette[d.creatures.len mod palette.len]
    d.creatures.add d.creatureBase

proc ensureSpheres(d: var Demo, n: int): int =
  result = n
  while d.spheres.len < n:
    let fi = d.spheres.len.float32
    d.spheres.add vec3(rndRange(-45, 45), rndRange(1, 9),
                       25.0'f32 - fract(fi * 0.618034'f32) * 95.0'f32)

# ------------------------------------------------------------- scenes
proc sceneForest(d: var Demo, t: float32) =
  let n = d.ensureTrees(d.rampCount())
  let cam = orbitCamera(70, 26, 0.07, t, 4)
  BeginMode3D(cam)
  DrawModel(d.ground, vec3(0, 0, 0), 1, color(46, 110, 52, 255))
  DrawMeshInstanced(d.trunkMesh, d.trunkMat, d.treeTrunks, n)
  DrawMeshInstanced(d.foliageMesh, d.leafMat, d.treeTops, n)
  EndMode3D()
  d.counterText = fmt"{n}/{MaxCounts[0]} trees = {n * 2} instances " &
                  fmt"(max {d.maxReached} trees), 2 draw calls"

proc lightSceneObjects(d: var Demo, castShader: Shader,
                       casting: bool) =
  ## Shared by the shadow cast and the lit draw.
  if casting:
    RLG_CastModel(castShader, d.ground, vec3(0, -1.6, 0), 1)
  else:
    RLG_DrawModel(d.ground, vec3(0, -1.6, 0), 1,
                  color(120, 125, 140, 255))
  let rings = 6 # fixed heavy static geometry
  for ring in 0 ..< rings:
    let radius = 5.0'f32 + ring.float32 * 5.0'f32
    let count = 6 + ring * 4
    for i in 0 ..< count:
      let a = i.float32 / count.float32 * 2 * PI.float32 +
              ring.float32 * 0.4'f32
      let pos = vec3(sin(a) * radius, 0.6, cos(a) * radius)
      let model = if (i + ring) mod 3 == 0: d.knotModel
                  elif (i + ring) mod 3 == 1: d.sphereModel
                  else: d.cubeModel
      if casting:
        RLG_CastModel(castShader, model, pos, 1.4)
      else:
        RLG_DrawModel(model, pos, 1.4, WHITE)
  if casting:
    RLG_CastModel(castShader, d.knotModel, vec3(0, 3.2, 0), 2.2)
  else:
    RLG_DrawModel(d.knotModel, vec3(0, 3.2, 0), 2.2, WHITE)

proc ensureRlights(d: var Demo) =
  if d.rlgCtx != nil: return
  TraceLog(LOG_INFO, "tech demo: creating rlights context")
  d.rlgCtx = RLG_CreateContext()
  RLG_SetContext(d.rlgCtx)
  RLG_SetAmbientColor(color(96, 102, 124, 255))
  let lightColors = [color(255, 90, 70, 255), color(80, 200, 255, 255),
                     color(255, 210, 80, 255), color(150, 255, 140, 255),
                     color(255, 120, 220, 255), color(120, 140, 255, 255),
                     color(255, 160, 60, 255), color(90, 255, 230, 255)]
  for i in 0 ..< MaxCounts[1]:
    RLG_UseLight(i, true)
    # Spotlights, not omni: one shadow pass per light instead of
    # six cubemap faces (4 omni at 1024 meant 24 cast passes and
    # a 5120x5120 atlas - 9 FPS on a Galaxy A17). 8 spots at 512
    # are 8 passes and a 1536x1536 atlas.
    RLG_SetLightType(i, RLG_SPOTLIGHT)
    RLG_EnableShadow(i, 512)
    RLG_SetLightColor(i, lightColors[i mod lightColors.len])
    RLG_SetLightValue(i, RLG_LIGHT_ENERGY, 1.1)
    RLG_SetLightValue(i, RLG_LIGHT_INNER_CUTOFF, 32)
    RLG_SetLightValue(i, RLG_LIGHT_OUTER_CUTOFF, 48)
    RLG_SetLightValue(i, RLG_LIGHT_DISTANCE, 70)
    RLG_SetLightTarget(i, 0, 0, 0)

proc sceneLights(d: var Demo, t: float32) =
  d.ensureRlights()
  let lights = d.rampCount()
  let cam = orbitCamera(30, 15, 0.11, t, 1)
  RLG_SetViewPositionV(cam.position)
  for i in 0 ..< MaxCounts[1]:
    RLG_UseLight(i, i < lights)
    if i < lights:
      let a = t * (0.35'f32 + i.float32 * 0.09'f32) +
              i.float32 * 1.05'f32
      let r = 13.0'f32 + 4.0'f32 * sin(t * 0.5'f32 + i.float32)
      RLG_SetLightXYZ(i, RLG_LIGHT_POSITION,
                      sin(a) * r, 7.0'f32 + 2.5'f32 * sin(t + i.float32 * 2),
                      cos(a) * r)
      # Aim at a moving point on a ring, not all at the center:
      # spread color pools instead of one blown-out white spot.
      let ta = -a * 0.7'f32 + i.float32 * 0.8'f32
      RLG_SetLightTarget(i, sin(ta) * 9.0'f32, 0, cos(ta) * 9.0'f32)
  var demo = addr d
  for i in 0 ..< lights:
    RLG_UpdateShadowMap(i, proc(shader: Shader) =
      demo[].lightSceneObjects(shader, true))
  BeginMode3D(cam)
  for i in 0 ..< lights:
    DrawSphere(RLG_GetLightVec3(i, RLG_LIGHT_POSITION), 0.35,
               RLG_GetLightColor(i))
  d.lightSceneObjects(Shader(), false)
  EndMode3D()
  d.counterText = fmt"{lights}/{MaxCounts[1]} spot shadow lights " &
                  fmt"(max {d.maxReached}, rlights limit 8), " &
                  "512 shadow, 98 models"

proc sceneSmoke(d: var Demo, t: float32) =
  let n = d.rampCount()
  let cam = orbitCamera(52, 18, 0.06, t + 14.0, 7)
  BeginMode3D(cam)
  DrawModel(d.ground, vec3(0, 0, 0), 1, color(52, 56, 68, 255))
  for i in 0 ..< 5:
    DrawCube(vec3((i - 2).float32 * 9, 2.5, 0), 4, 5, 4,
             color(90, 96, 112, 255))
  # Deterministic particle field: position is a pure function of
  # (index, time); the count is fixed.
  # Drawn back-to-front so transparent puffs blend correctly.
  d.smokeOrder.setLen(0)
  for i in 0 ..< n:
    let fi = i.float32
    let h1 = fract(fi * 0.618034'f32)
    let h2 = fract(fi * 0.754877'f32 + 0.31'f32)
    let life = fract(h1 + t * (0.04'f32 + h2 * 0.035'f32))
    let px = (i mod 5 - 2).float32 * 9 + life * 8.0'f32
    let py = 5.0'f32 + life * 17.0'f32
    let dx = px - cam.position.x
    let dy = py - cam.position.y
    let dz = 0.0'f32 - cam.position.z
    d.smokeOrder.add (dx * dx + dy * dy + dz * dz, i)
  d.smokeOrder.sort(proc(a, b: tuple[dist: float32, idx: int]): int =
    cmp(b.dist, a.dist))
  for entry in d.smokeOrder:
    let i = entry.idx
    let fi = i.float32
    # Independent hashes per particle so columns do not band.
    let h1 = fract(fi * 0.618034'f32)
    let h2 = fract(fi * 0.754877'f32 + 0.31'f32)
    let h3 = fract(fi * 0.318310'f32 + 0.67'f32)
    let life = fract(h1 + t * (0.04'f32 + h2 * 0.035'f32))
    let chimney = (i mod 5 - 2).float32 * 9
    let swirl = h3 * 6.28318'f32 + t * (0.4'f32 + h2 * 0.6'f32)
    let spread = (0.5'f32 + life * 4.2'f32) * (0.4'f32 + h3)
    let pos = vec3(chimney + sin(swirl) * spread +
                   life * 8.0'f32, # wind drift
                   5.0'f32 + life * 17.0'f32,
                   cos(swirl) * spread)
    let size = (1.4'f32 + life * 4.2'f32) * (0.75'f32 + h2 * 0.6'f32)
    let alpha = int(120.0'f32 * (1.0'f32 - life) *
                    min(1.0'f32, life * 6.0'f32))
    DrawBillboardPro(cam, d.smokeTex,
                     rect(0, 0, 128, 128), pos, vec3(0, 1, 0),
                     vec2(size, size), vec2(size / 2, size / 2),
                     h1 * 360.0'f32 + t * 12.0'f32,
                     color(208, 214, 226, alpha))
  EndMode3D()
  d.counterText = fmt"{n}/{MaxCounts[2]} smoke billboards (max {d.maxReached})"

proc sceneCity(d: var Demo, t: float32) =
  let n = d.ensureBuildings(d.rampCount())
  let cam = orbitCamera(58, 30, 0.16, t, 4)
  resetFrustumCullingStats()
  BeginMode3D(cam)
  DrawModel(d.ground, vec3(0, -0.05, 0), 1, color(44, 48, 58, 255))
  # Tint goes through DrawModelEx: no per-building model/material
  # copies per frame.
  for i in 0 ..< n:
    let b = d.buildings[i]
    DrawModelEx(d.buildingModel, b.pos, vec3(0, 1, 0), 0,
                  vec3(4.2, b.scale, 4.2), b.tint)
  EndMode3D()
  let stats = frustumCullingStats()
  d.counterText = fmt"{n}/{MaxCounts[3]} buildings (max {d.maxReached}): " &
                  fmt"{stats.tested - stats.culled} drawn, " &
                  fmt"{stats.culled} culled off-screen"

proc sceneCreatures(d: var Demo, t: float32) =
  let n = d.ensureCreatures(d.rampCount())
  let cam = orbitCamera(30, 11, 0.09, t, 3)
  BeginMode3D(cam)
  DrawModel(d.ground, vec3(0, -3.4, 0), 1, color(24, 70, 96, 255))
  let frame = int(t * 30) mod 60
  for i in 0 ..< n:
    let fi = i.float32
    let a = fi * 2.39996'f32
    let r = 4.0'f32 + fract(fi * 0.754877'f32) * 17.0'f32
    let pos = vec3(sin(a + t * 0.12'f32) * r,
                   2.6'f32 + sin(t * 0.9'f32 + fi) * 1.4'f32,
                   cos(a + t * 0.12'f32) * r)
    UpdateModelAnimation(d.creatures[i], d.creatureAnim,
                         (frame + i * 7) mod 60)
    DrawModel(d.creatures[i], pos, 0.85, d.creatureTints[i])
  EndMode3D()
  d.counterText = fmt"{n}/{MaxCounts[4]} GPU-skinned creatures " &
                  fmt"(max {d.maxReached}), 8 bones each"

proc sceneHud(d: var Demo, t: float32) =
  let n = d.rampCount()
  let w = GetScreenWidth(); let h = GetScreenHeight()
  ClearBackground(color(16, 18, 28, 255))
  for i in 0 ..< n:
    let fi = i.float32
    let x = fract(fi * 0.618034'f32 + t * 0.021'f32) * w.float32
    let y = fract(fi * 0.754877'f32 + sin(t * 0.6'f32 + fi) * 0.01'f32) *
            h.float32
    let c = color(int(90 + 140 * fract(fi * 0.318'f32)),
                  int(90 + 140 * fract(fi * 0.531'f32)),
                  int(140 + 110 * fract(fi * 0.731'f32)), 200)
    case i mod 4
    of 0: DrawRectangle(int(x), int(y), 26, 14, c)
    of 1: DrawCircle(int(x), int(y), 9, c)
    of 2: DrawText("rayndl", int(x), int(y), 16, c)
    else: DrawRectangleLines(int(x), int(y), 30, 18, c)
  d.counterText = fmt"{n}/{MaxCounts[5]} 2D shapes/texts per frame " &
                  fmt"(max {d.maxReached})"

proc sceneMipmaps(d: var Demo, t: float32) =
  let n = d.ensureSpheres(d.rampCount())
  let cam = Camera3D(position: vec3(sin(t * 0.1'f32) * 16, 7, 34),
                     target: vec3(0, 2, -30), up: vec3(0, 1, 0),
                     fovy: 55, projection: CAMERA_PERSPECTIVE.ord)
  BeginMode3D(cam)
  DrawMesh(d.ground.meshes[0], d.checkerGroundMat,
           MatrixTranslate(0, 0, -60))
  for i in 0 ..< n:
    let p = d.spheres[i]
    DrawMesh(d.sphereModel.meshes[0], d.checkerSphereMat,
             MatrixMultiply(MatrixScale(1.6, 1.6, 1.6),
                            MatrixTranslate(p.x, p.y +
                              sin(t * 1.3'f32 + i.float32) * 0.5'f32,
                              p.z)))
  EndMode3D()
  d.counterText = fmt"{n}/{MaxCounts[6]} mipmapped spheres " &
                  fmt"(max {d.maxReached}), render scale 1.00"

# ---------------------------------------------------------- scene flow
proc enterScene(d: var Demo, scene: int) =
  d.scene = scene
  d.sceneTime = 0
  d.shotTaken = false
  d.lastHeartbeat = 0
  d.qty = MaxCounts[scene].float32 *
          (if d.rampBoost: 1.0'f32 else: RampStartFraction)
  d.rampTimer = 0
  d.fpsEma = 0
  d.curCount = 0
  d.maxReached = 0
  # The only per-scene library switch; everything else is fixed.
  if scene == 3: rlEnableFrustumCulling()
  else: rlDisableFrustumCulling()
  TraceLog(LOG_INFO, "tech demo: scene %i/%i %s at t=%.1fs frame %i",
           $(scene + 1), $SceneCount, SceneNames[scene],
           formatFloat(GetTime(), ffDecimal, 1), $d.totalFrames)

proc drawHud(d: Demo) =
  let w = GetScreenWidth()
  DrawRectangle(0, 0, w, 86, color(8, 10, 16, 205))
  DrawText(fmt"rayndl tech demo  {d.scene + 1}/{SceneCount}  " &
           SceneNames[d.scene], 16, 10, 30, RAYWHITE)
  DrawText(SceneTech[d.scene], 16, 46, 20, color(160, 200, 255, 255))
  let fps = GetFPS()
  let fpsColor = if fps >= 60: color(120, 255, 140, 255)
                 elif fps >= 45: color(255, 220, 110, 255)
                 else: color(255, 120, 110, 255)
  DrawText(fmt"{fps} FPS", w - 170, 10, 34, fpsColor)
  DrawText("quantity ramp - no MSAA", w - 330, 50, 20, RAYWHITE)
  DrawRectangle(0, GetScreenHeight() - 40, w, 40,
                color(8, 10, 16, 205))
  DrawText(d.counterText, 16, GetScreenHeight() - 32, 22,
           color(255, 230, 160, 255))
  # Scene progress bar.
  let frac = clamp(d.sceneTime / d.sceneSeconds, 0, 1)
  DrawRectangle(0, 86, int(w.float32 * frac), 4,
                color(90, 200, 255, 255))

proc run() =
  # No MSAA: on mobile it forces a full-screen multisample
  # offscreen + resolve (large GPU memory, and it disables the
  # direct-swapchain path).
  SetConfigFlags(FLAG_DIRECT_SWAPCHAIN_HINT.ord.uint32 or
                 FLAG_OPAQUE_NO_BLEND_HINT.ord.uint32)
  InitWindow(1280, 720, "rayndl tech demo")
  var d = Demo(sceneSeconds: 15.0'f32)
  let secs = getEnv("RAYNDL_TECH_DEMO_SCENE_SECONDS")
  if secs.len > 0: d.sceneSeconds = max(0.2'f32, parseFloat(secs).float32)
  d.rampBoost = getEnv("RAYNDL_TECH_DEMO_RAMP") == "full"
  d.shotDir = getEnv("RAYNDL_TECH_DEMO_SCREENSHOT_DIR")
  if d.shotDir.len > 0: createDir(d.shotDir)
  let maxFrames = block:
    let v = getEnv("RAYNDL_TECH_DEMO_FRAMES")
    if v.len > 0: parseInt(v) else: 0
  TraceLog(LOG_INFO, "tech demo: building assets")
  d.buildAssets()
  TraceLog(LOG_INFO, "tech demo: assets ready")
  let startScene = block:
    let v = getEnv("RAYNDL_TECH_DEMO_START_SCENE")
    if v.len > 0: clamp(parseInt(v), 0, SceneCount - 1) else: 0
  d.enterScene(startScene)
  SetTargetFPS(0) # uncapped: benchmark measures raw FPS
  var frames = 0
  while not WindowShouldClose():
    let dt = GetFrameTime()
    let t = GetTime().float32
    d.sceneTime += dt
    d.totalFrames = frames
    d.updateRamp(dt)
    if d.sceneTime - d.lastHeartbeat >= 5.0'f32:
      d.lastHeartbeat = d.sceneTime
      TraceLog(LOG_INFO,
        "tech demo: scene %i %s, %.1fs in scene, qty %i/%i " &
        "(max %i), %i FPS, frame %i",
        $(d.scene + 1), SceneNames[d.scene],
        formatFloat(d.sceneTime, ffDecimal, 1), $d.curCount,
        $d.ceiling, $d.maxReached, $GetFPS(), $frames)
    let skip = IsKeyPressed(KEY_SPACE) or IsKeyPressed(KEY_RIGHT) or
               IsMouseButtonPressed(MOUSE_BUTTON_LEFT.ord) or
               GetTouchPointCount() > 0 and d.sceneTime > 0.4'f32
    if skip or d.sceneTime >= d.sceneSeconds:
      d.enterScene((d.scene + 1) mod SceneCount)
    BeginDrawing()
    case d.scene
    of 0:
      ClearBackground(color(135, 196, 235, 255)); d.sceneForest(t)
    of 1:
      ClearBackground(color(10, 12, 22, 255)); d.sceneLights(t)
    of 2:
      ClearBackground(color(70, 82, 104, 255)); d.sceneSmoke(t)
    of 3:
      ClearBackground(color(24, 30, 48, 255)); d.sceneCity(t)
    of 4:
      ClearBackground(color(10, 44, 70, 255)); d.sceneCreatures(t)
    of 5:
      d.sceneHud(t) # clears itself
    else:
      ClearBackground(color(120, 180, 235, 255)); d.sceneMipmaps(t)
    d.drawHud()
    if d.shotDir.len > 0 and not d.shotTaken and
       d.sceneTime > min(1.0'f32, d.sceneSeconds * 0.5'f32):
      TakeScreenshot(d.shotDir / fmt"scene{d.scene + 1}_" &
                     SceneNames[d.scene].replace(" ", "_") & ".png")
      d.shotTaken = true
    EndDrawing()
    inc frames
    if maxFrames > 0 and frames >= maxFrames: break
  if d.rlgCtx != nil: RLG_DestroyContext(d.rlgCtx)
  CloseWindow()

rayndlMain: run()
