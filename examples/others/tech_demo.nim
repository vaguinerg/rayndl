## rayndl example - tech demo
##
## A rotating showcase of the performance work in rayndl: one scene
## per technique, 8 seconds each, looping. Every scene is built to
## be far heavier than the old CPU paths could afford (thousands of
## instances, shadow-casting lights, transparent smoke, a culled
## city, GPU-skinned creatures, a heavy 2D HUD, dynamic render
## scale with mipmaps).
##
## An FPS governor watches the frame rate: below 60 FPS it steps
## the quality down (fewer instances/particles/lights, lower
## render scale), and with sustained headroom it steps back up,
## with hysteresis so it does not oscillate. It starts at Ultra on
## purpose; the governor is what holds 60.
##
## Controls: SPACE / RIGHT / tap / click skips to the next scene.
## Everything is procedural; no external assets.
##
## Test hooks (environment, desktop): RAYNDL_TECH_DEMO_SCENE_SECONDS,
## RAYNDL_TECH_DEMO_START_SCENE, RAYNDL_TECH_DEMO_FRAMES (exit after
## N frames), RAYNDL_TECH_DEMO_SCREENSHOT_DIR (one PNG per scene),
## RAYNDL_TECH_DEMO_QUALITY (fixed 0..4, governor off),
## RAYNDL_TECH_DEMO_SELFTEST=1 (governor logic check, no window).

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
# FPS governor: quality 0 (Low) .. 4 (Ultra), starts at Ultra.
# Steps down fast when under 60, steps up slowly with headroom,
# cooldown after every change (hysteresis, no oscillation).
type Governor = object
  quality: int
  emaFps: float32
  underTime: float32   # seconds spent below target
  overTime: float32    # seconds spent with headroom
  cooldown: float32
  changes: int

proc newGovernor(): Governor =
  Governor(quality: 4, emaFps: 60)

proc updateGovernor(g: var Governor, dt, fps: float32) =
  if dt <= 0: return
  # Frame-rate EMA (~0.5 s window) so single hitches do not count.
  let a = min(1.0'f32, dt * 2.0'f32)
  g.emaFps += (fps - g.emaFps) * a
  g.cooldown = max(0.0'f32, g.cooldown - dt)
  if g.emaFps < 57.0'f32:
    g.underTime += dt
    g.overTime = 0
  elif g.emaFps >= 59.5'f32:
    g.overTime += dt
    g.underTime = 0
  else:
    g.underTime = 0
    g.overTime = 0
  if g.cooldown > 0: return
  if g.underTime >= 0.6'f32 and g.quality > 0:
    dec g.quality
    inc g.changes
    g.underTime = 0
    g.cooldown = 1.5'f32
  elif g.overTime >= 5.0'f32 and g.quality < 4:
    inc g.quality
    inc g.changes
    g.overTime = 0
    g.cooldown = 3.0'f32

const QualityNames = ["Low", "Medium", "High", "Very High", "Ultra"]
# Render scale per quality (scene 7 uses the dynamic governor).
const QualityScale = [0.55'f32, 0.7, 0.85, 1.0, 1.0]

proc governorSelfTest(): int =
  ## Pure-logic check of the governor (no window/GPU needed).
  var failures = 0
  proc expect(cond: bool, name: string) =
    if cond: echo "  ok: ", name
    else:
      inc failures
      echo "  FAILED: ", name
  var g = newGovernor()
  expect(g.quality == 4, "starts at Ultra")
  for i in 0 ..< 60: updateGovernor(g, 1.0'f32 / 30, 30) # 2 s @30
  expect(g.quality < 4, "drops quality under 60 FPS")
  let dropped = g.quality
  for i in 0 ..< 60 * 20: updateGovernor(g, 1.0'f32 / 30, 30)
  expect(g.quality == 0, "bottoms out at Low, never below")
  for i in 0 ..< 60 * 30: updateGovernor(g, 1.0'f32 / 60, 60)
  expect(g.quality > dropped, "climbs back with headroom")
  var g2 = newGovernor()
  for i in 0 ..< 60 * 10: updateGovernor(g2, 1.0'f32 / 60, 60)
  expect(g2.quality == 4 and g2.changes == 0,
         "no oscillation at a steady 60 FPS")
  var g3 = newGovernor()
  for i in 0 ..< 10: updateGovernor(g3, 1.0'f32 / 60, 5) # hitch
  expect(g3.quality == 4, "brief hitch does not drop quality")
  echo "governor selftest: ", (if failures == 0: "PASS" else: "FAIL")
  failures

# ------------------------------------------------------------------
const SceneCount = 7
const SceneNames = [
  "Instanced Forest",
  "Lights and Shadows",
  "Smoke",
  "Frustum-Culled City",
  "GPU-Skinned Creatures",
  "Heavy 2D HUD",
  "Dynamic Render Scale + Mipmaps"]
const SceneTech = [
  "DrawMeshInstanced: thousands of trees, 2 draw calls",
  "rlights: moving shadow-casting lights, static GPU geometry",
  "thousands of transparent billboards (lean 2D batch)",
  "rlEnableFrustumCulling: off-screen buildings skipped",
  "GPU skinning: bone matrices only, no CPU vertex deformation",
  "lean indexed 2D batch: thousands of shapes and texts",
  "SetDynamicRenderScale(60) + GenTextureMipmaps"]

# Per-quality counts [Low .. Ultra]
const TreeCount    = [800, 1500, 2500, 4000, 6000]
const LightCount   = [2, 3, 4, 5, 6]
const SmokeCount   = [600, 1200, 2200, 3500, 5000]
const BuildingGrid = [24, 32, 40, 48, 56] # grid side, squared
const CreatureCount = [12, 24, 40, 64, 96]
const HudCount     = [800, 1600, 2800, 4200, 6000]
const ScaleSpheres = [60, 120, 220, 360, 520]

type Demo = object
  scene: int
  sceneTime: float32
  sceneSeconds: float32
  gov: Governor
  fixedQuality: int # -1 = governor active
  counterText: string
  # shared assets
  ground: Model
  trunkMesh, foliageMesh: Mesh
  treeTrunks, treeTops: seq[Matrix]
  knotModel, sphereModel, cubeModel: Model
  smokeTex: Texture2D
  buildingModel: Model
  buildings: seq[tuple[pos: Vector3, scale: float32, tint: Color]]
  creatures: seq[Model]
  creatureAnim: ModelAnimation
  checkerTex: Texture2D
  scaleSpheres: seq[Vector3]
  rlgCtx: RLG_Context
  shotDir: string
  shotTaken: bool
  smokeOrder: seq[tuple[dist: float32, idx: int]]

proc quality(d: Demo): int =
  if d.fixedQuality >= 0: d.fixedQuality else: d.gov.quality

proc orbitCamera(radius, height, speed, t: float32,
                 targetY: float32 = 0): Camera3D =
  let a = t * speed
  Camera3D(position: vec3(sin(a) * radius, height, cos(a) * radius),
           target: vec3(0, targetY, 0), up: vec3(0, 1, 0),
           fovy: 50, projection: CAMERA_PERSPECTIVE.ord)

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
  let maxTrees = TreeCount[^1]
  for i in 0 ..< maxTrees:
    let x = rndRange(-95, 95); let z = rndRange(-95, 95)
    let s = rndRange(0.8, 2.1)
    let rot = MatrixRotateY(rndRange(0, 6.28))
    d.treeTrunks.add MatrixMultiply(rot, MatrixMultiply(
      MatrixScale(s, s, s), MatrixTranslate(x, 0.8 * s, z)))
    d.treeTops.add MatrixMultiply(rot, MatrixMultiply(
      MatrixScale(s, s, s), MatrixTranslate(x, (1.6 + 1.7) * s, z)))
  d.knotModel = LoadModelFromMesh(GenMeshKnot(1.1, 0.45, 96, 24))
  d.sphereModel = LoadModelFromMesh(GenMeshSphere(1.0, 24, 32))
  d.cubeModel = LoadModelFromMesh(GenMeshCube(1.6, 1.6, 1.6))
  d.smokeTex = makeSmokeTexture()
  d.buildingModel = LoadModelFromMesh(GenMeshCube(1, 1, 1))
  let side = BuildingGrid[^1]
  for gx in 0 ..< side:
    for gz in 0 ..< side:
      let h = rndRange(2, 16)
      d.buildings.add (
        pos: vec3((gx - side div 2).float32 * 7, h / 2,
                  (gz - side div 2).float32 * 7),
        scale: h,
        tint: color(int(rndRange(90, 230)), int(rndRange(90, 220)),
                    int(rndRange(120, 255)), 255))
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
  let palette = [color(255, 140, 60, 255), color(80, 200, 255, 255),
                 color(180, 255, 120, 255), color(255, 110, 190, 255),
                 color(255, 220, 90, 255)]
  for i in 0 ..< CreatureCount[^1]:
    var m = base
    m.materials[0].maps[MATERIAL_MAP_DIFFUSE.ord].color =
      palette[i mod palette.len]
    d.creatures.add m
  d.checkerTex = makeCheckerTexture()
  for i in 0 ..< ScaleSpheres[^1]:
    d.scaleSpheres.add vec3(rndRange(-45, 45), rndRange(1, 9),
                            rndRange(-70, 25))
  d.rlgCtx = RLG_CreateContext()
  RLG_SetContext(d.rlgCtx)
  RLG_SetAmbientColor(color(96, 102, 124, 255))
  let lightColors = [color(255, 90, 70, 255), color(80, 200, 255, 255),
                     color(255, 210, 80, 255), color(150, 255, 140, 255),
                     color(255, 120, 230, 255), color(140, 160, 255, 255)]
  for i in 0 ..< 6:
    RLG_UseLight(i, true)
    RLG_SetLightType(i, RLG_OMNILIGHT)
    RLG_EnableShadow(i, 1024)
    RLG_SetLightColor(i, lightColors[i])
    RLG_SetLightValue(i, RLG_LIGHT_ENERGY, 3.6)
    RLG_SetLightTarget(i, 0, 0, 0)

# ------------------------------------------------------------- scenes
proc sceneForest(d: var Demo, t: float32) =
  let q = d.quality
  let n = TreeCount[q]
  let cam = orbitCamera(70, 26, 0.07, t, 4)
  BeginMode3D(cam)
  DrawModel(d.ground, vec3(0, 0, 0), 1, color(46, 110, 52, 255))
  var trunkMat = LoadMaterialDefault()
  trunkMat.maps[MATERIAL_MAP_DIFFUSE.ord].color =
    color(110, 74, 44, 255)
  var leafMat = LoadMaterialDefault()
  leafMat.maps[MATERIAL_MAP_DIFFUSE.ord].color =
    color(34, 150, 62, 255)
  DrawMeshInstanced(d.trunkMesh, trunkMat, d.treeTrunks[0 ..< n])
  DrawMeshInstanced(d.foliageMesh, leafMat, d.treeTops[0 ..< n])
  EndMode3D()
  d.counterText = fmt"{n} trees = {n * 2} instances, 2 draw calls"

proc lightSceneObjects(d: var Demo, castShader: Shader,
                       casting: bool) =
  ## Shared by the shadow cast and the lit draw.
  let q = d.quality
  if casting:
    RLG_CastModel(castShader, d.ground, vec3(0, -1.6, 0), 1)
  else:
    RLG_DrawModel(d.ground, vec3(0, -1.6, 0), 1,
                  color(120, 125, 140, 255))
  let rings = 3 + q # heavier static geometry at higher quality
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

proc sceneLights(d: var Demo, t: float32) =
  let q = d.quality
  let lights = LightCount[q]
  let cam = orbitCamera(30, 15, 0.11, t, 1)
  RLG_SetViewPositionV(cam.position)
  for i in 0 ..< 6:
    RLG_UseLight(i, i < lights)
    if i < lights:
      let a = t * (0.35'f32 + i.float32 * 0.09'f32) +
              i.float32 * 1.05'f32
      let r = 13.0'f32 + 4.0'f32 * sin(t * 0.5'f32 + i.float32)
      RLG_SetLightXYZ(i, RLG_LIGHT_POSITION,
                      sin(a) * r, 7.0'f32 + 2.5'f32 * sin(t + i.float32 * 2),
                      cos(a) * r)
      RLG_SetLightTarget(i, 0, 0, 0)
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
  d.counterText = fmt"{lights} shadow-casting lights, " &
                  fmt"{(3 + q) * 14} heavy static models"

proc sceneSmoke(d: var Demo, t: float32) =
  let q = d.quality
  let n = SmokeCount[q]
  let cam = orbitCamera(52, 18, 0.06, t + 14.0, 7)
  BeginMode3D(cam)
  DrawModel(d.ground, vec3(0, 0, 0), 1, color(52, 56, 68, 255))
  for i in 0 ..< 5:
    DrawCube(vec3((i - 2).float32 * 9, 2.5, 0), 4, 5, 4,
             color(90, 96, 112, 255))
  # Deterministic particle field: position is a pure function of
  # (index, time), so quality changes just draw fewer of them.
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
  d.counterText = fmt"{n} transparent smoke billboards"

proc sceneCity(d: var Demo, t: float32) =
  let q = d.quality
  let side = BuildingGrid[q]
  let total = side * side
  let cam = orbitCamera(58, 30, 0.16, t, 4)
  resetFrustumCullingStats()
  BeginMode3D(cam)
  DrawModel(d.ground, vec3(0, -0.05, 0), 1, color(44, 48, 58, 255))
  # Buildings are stored on the Ultra grid; draw the centered
  # sub-grid for this quality level.
  let ultraSide = BuildingGrid[^1]
  let off = (ultraSide - side) div 2
  for gx in 0 ..< side:
    for gz in 0 ..< side:
      let b = d.buildings[(gx + off) * ultraSide + (gz + off)]
      var m = d.buildingModel
      m.materials[0].maps[MATERIAL_MAP_DIFFUSE.ord].color = b.tint
      DrawModelEx(m, b.pos, vec3(0, 1, 0), 0,
                    vec3(4.2, b.scale, 4.2), WHITE)
  EndMode3D()
  let stats = frustumCullingStats()
  d.counterText = fmt"{total} buildings: {stats.tested - stats.culled} " &
                  fmt"drawn, {stats.culled} culled off-screen"

proc sceneCreatures(d: var Demo, t: float32) =
  let q = d.quality
  let n = CreatureCount[q]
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
    DrawModel(d.creatures[i], pos, 0.85, WHITE)
  EndMode3D()
  d.counterText = fmt"{n} GPU-skinned creatures, 8 bones each"

proc sceneHud(d: var Demo, t: float32) =
  let q = d.quality
  let n = HudCount[q]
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
  d.counterText = fmt"{n} 2D shapes/texts per frame"

proc sceneScale(d: var Demo, t: float32) =
  let q = d.quality
  let n = ScaleSpheres[q]
  let cam = Camera3D(position: vec3(sin(t * 0.1'f32) * 16, 7, 34),
                     target: vec3(0, 2, -30), up: vec3(0, 1, 0),
                     fovy: 55, projection: CAMERA_PERSPECTIVE.ord)
  BeginMode3D(cam)
  var groundMat = LoadMaterialDefault()
  groundMat.maps[MATERIAL_MAP_DIFFUSE.ord].texture = d.checkerTex
  groundMat.maps[MATERIAL_MAP_DIFFUSE.ord].color = WHITE
  DrawMesh(d.ground.meshes[0], groundMat,
           MatrixTranslate(0, 0, -60))
  var sphereMat = LoadMaterialDefault()
  sphereMat.maps[MATERIAL_MAP_DIFFUSE.ord].texture = d.checkerTex
  sphereMat.maps[MATERIAL_MAP_DIFFUSE.ord].color =
    color(255, 190, 120, 255)
  for i in 0 ..< n:
    let p = d.scaleSpheres[i]
    DrawMesh(d.sphereModel.meshes[0], sphereMat,
             MatrixMultiply(MatrixScale(1.6, 1.6, 1.6),
                            MatrixTranslate(p.x, p.y +
                              sin(t * 1.3'f32 + i.float32) * 0.5'f32,
                              p.z)))
  EndMode3D()
  d.counterText = fmt"{n} mipmapped spheres, render scale " &
                  fmt"{GetRenderScale():.2f} (dynamic, target 60)"

# ---------------------------------------------------------- scene flow
proc enterScene(d: var Demo, scene: int) =
  d.scene = scene
  d.sceneTime = 0
  d.shotTaken = false
  # Per-scene library switches; everything else stays default.
  if scene == 3: rlEnableFrustumCulling()
  else: rlDisableFrustumCulling()
  if scene == 6:
    SetDynamicRenderScale(60, 0.5)
  else:
    SetRenderScale(QualityScale[d.quality])

proc applyQualityScale(d: Demo) =
  if d.scene != 6:
    SetRenderScale(QualityScale[d.quality])

proc drawHud(d: Demo) =
  let w = GetScreenWidth()
  DrawRectangle(0, 0, w, 86, color(8, 10, 16, 205))
  DrawText(fmt"rayndl tech demo  {d.scene + 1}/{SceneCount}  " &
           SceneNames[d.scene], 16, 10, 30, RAYWHITE)
  DrawText(SceneTech[d.scene], 16, 46, 20, color(160, 200, 255, 255))
  let fps = GetFPS()
  let fpsColor = if fps >= 58: color(120, 255, 140, 255)
                 elif fps >= 45: color(255, 220, 110, 255)
                 else: color(255, 120, 110, 255)
  DrawText(fmt"{fps} FPS", w - 170, 10, 34, fpsColor)
  DrawText(fmt"quality: {QualityNames[d.quality]}" &
           (if d.fixedQuality >= 0: " (fixed)" else: " (governor)"),
           w - 330, 50, 20, RAYWHITE)
  DrawRectangle(0, GetScreenHeight() - 40, w, 40,
                color(8, 10, 16, 205))
  DrawText(d.counterText, 16, GetScreenHeight() - 32, 22,
           color(255, 230, 160, 255))
  # Scene progress bar.
  let frac = clamp(d.sceneTime / d.sceneSeconds, 0, 1)
  DrawRectangle(0, 86, int(w.float32 * frac), 4,
                color(90, 200, 255, 255))

proc run() =
  if getEnv("RAYNDL_TECH_DEMO_SELFTEST") == "1":
    quit(governorSelfTest())
  SetConfigFlags(FLAG_MSAA_4X_HINT.ord.uint32 or
                 FLAG_DIRECT_SWAPCHAIN_HINT.ord.uint32 or
                 FLAG_OPAQUE_NO_BLEND_HINT.ord.uint32)
  InitWindow(1280, 720, "rayndl tech demo")
  var d = Demo(gov: newGovernor(), fixedQuality: -1,
               sceneSeconds: 8.0'f32)
  let secs = getEnv("RAYNDL_TECH_DEMO_SCENE_SECONDS")
  if secs.len > 0: d.sceneSeconds = max(0.2'f32, parseFloat(secs).float32)
  let qual = getEnv("RAYNDL_TECH_DEMO_QUALITY")
  if qual.len > 0: d.fixedQuality = clamp(parseInt(qual), 0, 4)
  d.shotDir = getEnv("RAYNDL_TECH_DEMO_SCREENSHOT_DIR")
  if d.shotDir.len > 0: createDir(d.shotDir)
  let maxFrames = block:
    let v = getEnv("RAYNDL_TECH_DEMO_FRAMES")
    if v.len > 0: parseInt(v) else: 0
  d.buildAssets()
  let startScene = block:
    let v = getEnv("RAYNDL_TECH_DEMO_START_SCENE")
    if v.len > 0: clamp(parseInt(v), 0, SceneCount - 1) else: 0
  d.enterScene(startScene)
  SetTargetFPS(0) # uncapped: the governor + vsync hold the pace
  var frames = 0
  var lastQuality = d.quality
  while not WindowShouldClose():
    let dt = GetFrameTime()
    let t = GetTime().float32
    if d.fixedQuality < 0 and dt > 0:
      updateGovernor(d.gov, dt, 1.0'f32 / dt)
      if d.quality != lastQuality:
        lastQuality = d.quality
        d.applyQualityScale()
    d.sceneTime += dt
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
      ClearBackground(color(120, 180, 235, 255)); d.sceneScale(t)
    d.drawHud()
    if d.shotDir.len > 0 and not d.shotTaken and
       d.sceneTime > min(1.0'f32, d.sceneSeconds * 0.5'f32):
      TakeScreenshot(d.shotDir / fmt"scene{d.scene + 1}_" &
                     SceneNames[d.scene].replace(" ", "_") & ".png")
      d.shotTaken = true
    EndDrawing()
    inc frames
    if maxFrames > 0 and frames >= maxFrames: break
  RLG_DestroyContext(d.rlgCtx)
  CloseWindow()

rayndlMain: run()
