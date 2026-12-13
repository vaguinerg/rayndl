## test_rlights — lean rlights lighting module (contexts, lights,
## shadows, skyboxes, custom shaders) with pixel checks.
## Run headless like test_rayndl (Xvfb + SwiftShader Vulkan):
##   nim c -r tests/test_rlights.nim
## The API checks run without a GPU; the visual checks print SKIP
## when there is no GPU/Vulkan driver. Context shaders are
## precompiled SPIR-V, so no GLSL compiler is needed.

import std/[math, os, strformat]
import rayndl
import rayndl/backend as backend

var failures = 0
var checks = 0
proc check(cond: bool, name: string) =
  inc checks
  if cond:
    echo "  ok: ", name
  else:
    inc failures
    echo "  FAILED: ", name

proc near(a, b: float32, eps: float32 = 0.001): bool =
  abs(a - b) <= eps
proc nearV(a, b: Vector3, eps: float32 = 0.001): bool =
  near(a.x, b.x, eps) and near(a.y, b.y, eps) and near(a.z, b.z, eps)

echo "== API (no GPU) =="
check(RLG_MAX_LIGHTS_PER_MATERIAL == 8, "RLG_MAX_LIGHTS_PER_MATERIAL = 8")
check(RLG_COUNT_LOCS.ord == 31, "RLG_COUNT_LOCS = 31")
check(RLG_GetContext() == nil, "no active context at start")
check(RLG_GetShader(RLG_SHADER_MODEL) == nil,
      "RLG_GetShader nil without context")
check(nearV(RLG_GetViewPosition(), vec3(0, 0, 0)),
      "view position default without context")
RLG_UseLight(0, true) # no-op, must not crash
check(not RLG_IsLightUsed(0), "setters no-op without context")

let ctx = RLG_CreateContext()
check(RLG_GetContext() == nil,
      "RLG_CreateContext does not activate the context")
RLG_SetContext(ctx)
check(RLG_GetContext() == ctx, "RLG_SetContext/GetContext")

let ambient = RLG_GetAmbientColor()
check(ambient.r.int in 24 .. 26 and ambient.a == 255,
      "ambient default 0.1: " & $ambient)
RLG_SetAmbientColor(Color(r: 51, g: 102, b: 153, a: 255))
let ambient2 = RLG_GetAmbientColor()
check(ambient2.r == 51 and ambient2.g == 102 and ambient2.b == 153,
      "ambient set/get")
RLG_SetAmbientColor(Color(r: 25, g: 25, b: 25, a: 255))

RLG_SetViewPosition(1, 2, 3)
check(nearV(RLG_GetViewPosition(), vec3(1, 2, 3)), "view position XYZ")
RLG_SetViewPositionV(vec3(4, 5, 6))
check(nearV(RLG_GetViewPosition(), vec3(4, 5, 6)), "view position V")

var pMin, pMax: int
RLG_GetParallaxLayers(pMin, pMax)
check(pMin == 0 and pMax == 0, "parallax layers default 0/0")
RLG_SetParallaxLayers(8, 32)
RLG_GetParallaxLayers(pMin, pMax)
check(pMin == 8 and pMax == 32, "parallax layers set/get")
RLG_SetParallaxLayers(0, 0)

check(RLG_IsMapUsed(MATERIAL_MAP_ALBEDO), "albedo map used by default")
check(not RLG_IsMapUsed(MATERIAL_MAP_NORMAL),
      "normal map not used by default")
RLG_UseMap(MATERIAL_MAP_NORMAL, true)
check(RLG_IsMapUsed(MATERIAL_MAP_NORMAL), "RLG_UseMap normal on")
RLG_UseMap(MATERIAL_MAP_NORMAL, false)
check(near(RLG_GetDefaultMap(MATERIAL_MAP_METALNESS).value, 0.5),
      "default metalness value 0.5")
check(near(RLG_GetDefaultMap(MATERIAL_MAP_ROUGHNESS).value, 0.5),
      "default roughness value 0.5")
check(near(RLG_GetDefaultMap(MATERIAL_MAP_HEIGHT).value, 0.05),
      "default height value 0.05")
check(RLG_GetDefaultMap(MATERIAL_MAP_EMISSION).color == BLACK,
      "default emission color black")
check(not RLG_IsDefaultMapUsed(MATERIAL_MAP_ALBEDO),
      "default maps not used by default")
var defMap = RLG_GetDefaultMap(MATERIAL_MAP_ALBEDO)
defMap.color = RED
defMap.value = 0.25
RLG_SetDefaultMap(MATERIAL_MAP_ALBEDO, defMap)
RLG_UseDefaultMap(MATERIAL_MAP_ALBEDO, true)
check(RLG_IsDefaultMapUsed(MATERIAL_MAP_ALBEDO) and
      RLG_GetDefaultMap(MATERIAL_MAP_ALBEDO).color == RED and
      near(RLG_GetDefaultMap(MATERIAL_MAP_ALBEDO).value, 0.25),
      "default map set/get/use")
RLG_UseDefaultMap(MATERIAL_MAP_ALBEDO, false)

check(not RLG_IsLightUsed(0), "light disabled by default")
check(RLG_GetLightType(0) == RLG_DIRLIGHT, "light directional by default")
check(near(RLG_GetLightValue(0, RLG_LIGHT_ENERGY), 1), "energy default 1")
check(near(RLG_GetLightValue(0, RLG_LIGHT_SPECULAR), 1),
      "specular default 1")
check(near(RLG_GetLightValue(0, RLG_LIGHT_SIZE), 0), "size default 0")
check(near(RLG_GetLightValue(0, RLG_LIGHT_INNER_CUTOFF), 180),
      "inner cutoff default 180")
check(near(RLG_GetLightValue(0, RLG_LIGHT_OUTER_CUTOFF), 180),
      "outer cutoff default 180")
check(near(RLG_GetLightValue(0, RLG_LIGHT_DISTANCE), 8),
      "distance default 8")
check(near(RLG_GetLightValue(0, RLG_LIGHT_ATTENUATION), 1),
      "attenuation default 1")
check(RLG_GetLightColor(0) == WHITE, "light color default white")
check(not RLG_IsShadowEnabled(0), "shadow disabled by default")
check(near(RLG_GetShadowBias(0), 0), "shadow bias 0 before enable")

RLG_UseLight(0, true)
check(RLG_IsLightUsed(0), "RLG_UseLight on")
RLG_ToggleLight(0)
check(not RLG_IsLightUsed(0), "RLG_ToggleLight off")
RLG_ToggleLight(0)
RLG_SetLightType(0, RLG_SPOTLIGHT)
check(RLG_GetLightType(0) == RLG_SPOTLIGHT, "light type set/get")
RLG_SetLightXYZ(0, RLG_LIGHT_POSITION, 1, 2, 3)
check(nearV(RLG_GetLightVec3(0, RLG_LIGHT_POSITION), vec3(1, 2, 3)),
      "light position XYZ")
RLG_SetLightVec3(0, RLG_LIGHT_DIRECTION, vec3(0, -1, 0))
check(nearV(RLG_GetLightVec3(0, RLG_LIGHT_DIRECTION), vec3(0, -1, 0)),
      "light direction Vec3")
check(nearV(RLG_GetLightTarget(0), vec3(1, 1, 3)),
      "light target = position + direction")
RLG_SetLightTarget(0, 1, 2, 0)
check(nearV(RLG_GetLightVec3(0, RLG_LIGHT_DIRECTION), vec3(0, 0, -1)),
      "RLG_SetLightTarget sets direction")
RLG_LightTranslate(0, 1, 0, 0)
check(nearV(RLG_GetLightVec3(0, RLG_LIGHT_POSITION), vec3(2, 2, 3)),
      "RLG_LightTranslate")
RLG_LightTranslateV(0, vec3(0, 1, 0))
check(nearV(RLG_GetLightVec3(0, RLG_LIGHT_POSITION), vec3(2, 3, 3)),
      "RLG_LightTranslateV")
RLG_SetLightValue(0, RLG_LIGHT_ENERGY, 2.5)
check(near(RLG_GetLightValue(0, RLG_LIGHT_ENERGY), 2.5), "energy set/get")
RLG_SetLightValue(0, RLG_LIGHT_COLOR, 0.5)
check(nearV(RLG_GetLightVec3(0, RLG_LIGHT_COLOR), vec3(0.5, 0.5, 0.5)),
      "color value sets gray")
RLG_SetLightColor(0, RED)
check(RLG_GetLightColor(0) == RED, "light color set/get")
check(near(RLG_GetLightValue(0, RLG_LIGHT_POSITION), 0),
      "GetLightValue(position) = 0 as in the original")

RLG_SetLightVec3(0, RLG_LIGHT_DIRECTION, vec3(0, 0, -1))
RLG_LightRotateY(0, 90)
check(nearV(RLG_GetLightVec3(0, RLG_LIGHT_DIRECTION), vec3(1, 0, 0), 0.01),
      "RLG_LightRotateY: " & $RLG_GetLightVec3(0, RLG_LIGHT_DIRECTION))
RLG_SetLightVec3(0, RLG_LIGHT_DIRECTION, vec3(0, 1, 0))
RLG_LightRotateX(0, 90)
check(nearV(RLG_GetLightVec3(0, RLG_LIGHT_DIRECTION), vec3(0, 0, -1), 0.01),
      "RLG_LightRotateX")
RLG_SetLightVec3(0, RLG_LIGHT_DIRECTION, vec3(1, 0, 0))
RLG_LightRotateZ(0, 90)
check(nearV(RLG_GetLightVec3(0, RLG_LIGHT_DIRECTION), vec3(0, -1, 0), 0.01),
      "RLG_LightRotateZ")
RLG_SetLightVec3(0, RLG_LIGHT_DIRECTION, vec3(0, 0, -1))
RLG_LightRotate(0, vec3(0, 1, 0), 90)
let rotated = RLG_GetLightVec3(0, RLG_LIGHT_DIRECTION)
check(near(rotated.length, 1, 0.01) and not nearV(rotated, vec3(0, 0, -1), 0.1),
      "RLG_LightRotate axis: " & $rotated)

RLG_SetLightType(0, RLG_DIRLIGHT)
RLG_EnableShadow(0, 512)
check(RLG_IsShadowEnabled(0), "RLG_EnableShadow")
check(near(RLG_GetShadowBias(0), 0.0002), "dir shadow bias default")
RLG_SetShadowBias(0, 0.001)
check(near(RLG_GetShadowBias(0), 0.001), "shadow bias set/get")
RLG_SetLightType(0, RLG_OMNILIGHT)
check(RLG_IsShadowEnabled(0) and near(RLG_GetShadowBias(0), 0.05),
      "type change recreates shadow with omni bias")
RLG_DisableShadow(0)
check(not RLG_IsShadowEnabled(0), "RLG_DisableShadow")

# Invalid indices are ignored, not out-of-bounds accesses.
RLG_UseLight(-1, true)
RLG_UseLight(RLG_MAX_LIGHTS_PER_MATERIAL, true)
RLG_SetLightValue(99, RLG_LIGHT_ENERGY, 5)
RLG_UseMap(-1, true)
RLG_UseMap(99, true)
check(not RLG_IsLightUsed(-1) and not RLG_IsMapUsed(99),
      "invalid light/map indices ignored")

# Contexts are independent.
let ctx2 = RLG_CreateContext()
RLG_SetContext(ctx2)
check(not RLG_IsLightUsed(0), "second context has its own lights")
RLG_SetAmbientColor(WHITE)
RLG_SetContext(ctx)
check(RLG_GetAmbientColor().r.int in 24 .. 26,
      "first context ambient unchanged")
RLG_DestroyContext(ctx2)
RLG_DestroyContext(ctx)
check(RLG_GetContext() == nil, "destroying active context clears it")

echo "== GPU =="
InitWindow(800, 450, "rayndl rlights test")
if not IsWindowReady():
  echo "  SKIP: no GPU/Vulkan driver on this machine"
  echo fmt"result: {checks - failures}/{checks} checks (no GPU)"
  quit(if failures == 0: 0 else: 1)
echo "  driver SDL_GPU: ", GetGPUDriverName()

let rlg = RLG_CreateContext()
RLG_SetContext(rlg)
let modelShader = RLG_GetShader(RLG_SHADER_MODEL)
check(modelShader != nil, "RLG_GetShader model")
if modelShader == nil or not IsShaderValid(modelShader[]):
  echo "  SKIP: context shaders did not load (no glslc/glslangValidator?)"
  echo fmt"result: {checks - failures}/{checks} checks (no GLSL compiler)"
  RLG_DestroyContext(rlg)
  CloseWindow()
  quit(if failures == 0: 0 else: 1)
check(modelShader[].locs[RLG_LOC_MAP_ALBEDO.ord] >= 0,
      "model shader albedo loc")
check(modelShader[].locs[RLG_LOC_MATRIX_MVP.ord] >= 0,
      "model shader mvp loc")
check(IsShaderValid(RLG_GetShader(RLG_SHADER_DEPTH)[]),
      "depth shader valid")
check(IsShaderValid(RLG_GetShader(RLG_SHADER_DEPTH_CUBEMAP)[]),
      "depth cubemap shader valid")
check(IsShaderValid(RLG_GetShader(RLG_SHADER_SKYBOX)[]),
      "skybox shader valid")

proc pixelAt(img: Image, x, y: int): Color =
  let sx = x * img.width div 800
  let sy = y * img.height div 450
  let i = (sy * img.width + sx) * 4
  Color(r: img.data[i], g: img.data[i + 1], b: img.data[i + 2],
        a: img.data[i + 3])

var cube = LoadModelFromMesh(GenMeshCube(1, 1, 1))
cube.materials[0].maps[MATERIAL_MAP_ROUGHNESS.ord].value = 0.5
var plane = LoadModelFromMesh(GenMeshPlane(20, 20, 1, 1))
plane.materials[0].maps[MATERIAL_MAP_ROUGHNESS.ord].value = 0.5
let cam = Camera3D(position: vec3(2, 2, 2), target: vec3(0, 0, 0),
                   up: vec3(0, 1, 0), fovy: 45,
                   projection: CAMERA_PERSPECTIVE.ord)
RLG_SetViewPositionV(cam.position)

proc cubeFrame(): Image =
  for frame in 0 ..< 3:
    BeginDrawing()
    ClearBackground(BLACK)
    BeginMode3D(cam)
    RLG_DrawModel(cube, vec3(0, 0, 0), 1, WHITE)
    EndMode3D()
    EndDrawing()
  LoadImageFromScreen()

let ambientPx = pixelAt(cubeFrame(), 400, 225)
check(ambientPx.r.int in 10 .. 45,
      "ambient-only cube pixel: " & $ambientPx)

RLG_UseLight(0, true)
RLG_SetLightType(0, RLG_OMNILIGHT)
RLG_SetLightXYZ(0, RLG_LIGHT_POSITION, 2, 2, 2)
let omniPx = pixelAt(cubeFrame(), 400, 225)
check(omniPx.r.int > ambientPx.r.int + 15,
      "omni-lit cube brighter: " & $omniPx)
RLG_SetLightColor(0, RED)
let redPx = pixelAt(cubeFrame(), 400, 225)
check(redPx.r.int > redPx.g.int + 10 and redPx.r.int > redPx.b.int + 10,
      "red light dominant channel: " & $redPx)
RLG_SetLightColor(0, WHITE)

# Directional / spot cutoff / omni distance.
RLG_SetLightType(0, RLG_DIRLIGHT)
RLG_SetLightXYZ(0, RLG_LIGHT_POSITION, 2, 2, 2)
RLG_SetLightTarget(0, 0, 0, 0)
let dirPx = pixelAt(cubeFrame(), 400, 225)
check(dirPx.r.int > ambientPx.r.int + 15,
      "directional-lit cube brighter: " & $dirPx)
RLG_SetLightType(0, RLG_SPOTLIGHT)
RLG_SetLightValue(0, RLG_LIGHT_INNER_CUTOFF, 10)
RLG_SetLightValue(0, RLG_LIGHT_OUTER_CUTOFF, 15)
RLG_SetLightTarget(0, 5, 5, 5) # pointing away from the cube
let spotAwayPx = pixelAt(cubeFrame(), 400, 225)
check(spotAwayPx.r.int <= ambientPx.r.int + 8,
      "spot cutoff excludes cube: " & $spotAwayPx)
RLG_SetLightTarget(0, 0, 0, 0)
let spotPx = pixelAt(cubeFrame(), 400, 225)
check(spotPx.r.int > spotAwayPx.r.int + 15,
      "spot aimed at cube lights it: " & $spotPx)
RLG_SetLightType(0, RLG_OMNILIGHT)
RLG_SetLightValue(0, RLG_LIGHT_DISTANCE, 1)
let omniFarPx = pixelAt(cubeFrame(), 400, 225)
check(omniFarPx.r.int <= ambientPx.r.int + 8,
      "omni beyond distance is dark: " & $omniFarPx)
RLG_SetLightValue(0, RLG_LIGHT_DISTANCE, 30)

# DrawMesh / DrawModelEx smoke checks.
for frame in 0 ..< 2:
  BeginDrawing()
  ClearBackground(BLACK)
  BeginMode3D(cam)
  RLG_DrawMesh(cube.meshes[0], cube.materials[0],
               Matrix(m0: 1, m5: 1, m10: 1, m15: 1))
  EndMode3D()
  EndDrawing()
check(pixelAt(LoadImageFromScreen(), 400, 225).r.int >
      ambientPx.r.int + 10, "RLG_DrawMesh lit")
for frame in 0 ..< 2:
  BeginDrawing()
  ClearBackground(BLACK)
  BeginMode3D(cam)
  RLG_DrawModelEx(cube, vec3(0, 0, 0), vec3(0, 1, 0), 30,
                  vec3(1, 1, 1), WHITE)
  EndMode3D()
  EndDrawing()
check(pixelAt(LoadImageFromScreen(), 400, 225).r.int >
      ambientPx.r.int + 10, "RLG_DrawModelEx lit")

# Shadows: offset light, cube on a plane, shadow falls left of cube.
let shadowCam = Camera3D(position: vec3(0, 8, 8), target: vec3(0, 0, 0),
                         up: vec3(0, 1, 0), fovy: 45,
                         projection: CAMERA_PERSPECTIVE.ord)
RLG_SetViewPositionV(shadowCam.position)
RLG_SetLightValue(0, RLG_LIGHT_ENERGY, 1)
proc shadowScene(castIt: bool): Image =
  for frame in 0 ..< 3:
    BeginDrawing()
    ClearBackground(BLACK)
    if castIt:
      RLG_UpdateShadowMap(0, proc(sh: Shader) =
        RLG_CastModel(sh, cube, vec3(0, 1, 0), 2))
    BeginMode3D(shadowCam)
    RLG_DrawModel(plane, vec3(0, 0, 0), 1, WHITE)
    RLG_DrawModel(cube, vec3(0, 1, 0), 2, WHITE)
    EndMode3D()
    EndDrawing()
  LoadImageFromScreen()

for (typ, name, sx) in [(RLG_OMNILIGHT, "omni", 200),
                        (RLG_SPOTLIGHT, "spot", 200),
                        (RLG_DIRLIGHT, "directional", 300)]:
  RLG_DisableShadow(0)
  RLG_SetLightType(0, typ)
  RLG_SetLightXYZ(0, RLG_LIGHT_POSITION, 4, 5, 0)
  RLG_SetLightTarget(0, 0, 0, 0)
  RLG_SetLightValue(0, RLG_LIGHT_INNER_CUTOFF, 60)
  RLG_SetLightValue(0, RLG_LIGHT_OUTER_CUTOFF, 70)
  let lit = pixelAt(shadowScene(false), sx, 260)
  RLG_EnableShadow(0, 512)
  check(RLG_GetShadowMap(0).width > 0, name & " shadow atlas exists")
  let shaded = pixelAt(shadowScene(true), sx, 260)
  check(lit.r.int > 40 and shaded.r.int < lit.r.int - 15,
        name & " shadow darkens plane: lit " & $lit &
        " shaded " & $shaded)
  RLG_DisableShadow(0)

# Static buffers: model draw + shadow cast upload no vertices
# per frame (full layout for the model shader, basic for depth);
# instanced draws upload only the instance matrices.
RLG_SetLightType(0, RLG_DIRLIGHT)
RLG_SetLightXYZ(0, RLG_LIGHT_POSITION, 4, 5, 0)
RLG_SetLightTarget(0, 0, 0, 0)
RLG_EnableShadow(0, 512)
let staticShadowImg = shadowScene(true)
check(backend.frameVertexUploadBytes == 0,
      "rlights draw+shadow cast upload no vertices/frame")
check(backend.staticMeshBuffer(cube.meshes[0].vaoId).fullBuf != nil,
      "rlights model shader uses the full static layout")
check(pixelAt(staticShadowImg, 300, 260).r.int >= 0,
      "rlights static shadow scene renders")
RLG_DisableShadow(0)
for frame in 0 ..< 2:
  BeginDrawing()
  ClearBackground(BLACK)
  BeginMode3D(cam)
  RLG_DrawMeshInstanced(cube.meshes[0], cube.materials[0],
    [Matrix(m0: 1, m5: 1, m10: 1, m15: 1)])
  EndMode3D()
  EndDrawing()
check(backend.frameVertexUploadBytes == 64 and
      backend.frameDrawCalls == 1,
      "RLG_DrawMeshInstanced GPU: 64 bytes, one draw call")

# Phase 4: rlights GPU instancing at scale + GPU skinning.
echo "== rlights instancing + skinning =="
var gridMats: seq[Matrix]
for gy in 0 ..< 25:
  for gx in 0 ..< 40:
    gridMats.add Matrix(m0: 0.09, m5: 0.09, m10: 0.09,
                        m12: -5 + gx.float32 * 0.256,
                        m13: -3 + gy.float32 * 0.25, m15: 1)
let frontCam = Camera3D(position: vec3(0, 0, 8),
                        target: vec3(0, 0, 0), up: vec3(0, 1, 0),
                        fovy: 45,
                        projection: CAMERA_PERSPECTIVE.ord)
RLG_SetViewPositionV(frontCam.position)
RLG_UseLight(0, true)
RLG_SetLightType(0, RLG_OMNILIGHT)
RLG_SetLightXYZ(0, RLG_LIGHT_POSITION, 2, 2, 6)
RLG_SetLightValue(0, RLG_LIGHT_ENERGY, 3)
for frame in 0 ..< 2:
  BeginDrawing()
  ClearBackground(BLACK)
  BeginMode3D(frontCam)
  RLG_DrawMeshInstanced(cube.meshes[0], cube.materials[0], gridMats)
  EndMode3D()
  EndDrawing()
check(backend.frameVertexUploadBytes == 1000 * 64 and
      backend.frameDrawCalls == 1,
      "RLG 1000 instances: upload " &
      $backend.frameVertexUploadBytes & " bytes, one draw call")
check(pixelAt(LoadImageFromScreen(), 408, 225).r.int > 30,
      "RLG instanced grid lit pixel: " &
      $pixelAt(LoadImageFromScreen(), 408, 225))

proc rlgSkinnedCube(bone: Matrix): Mesh =
  result = GenMeshCube(2, 2, 2)
  result.boneIds = newSeq[uint8](result.vertexCount * 4)
  result.boneWeights = newSeq[float32](result.vertexCount * 4)
  for i in 0 ..< result.vertexCount:
    result.boneWeights[i * 4] = 1
  result.animVertices = result.vertices
  result.animNormals = result.normals
  result.boneMatrices = @[bone]
  result.boneCount = 1
  result.internalAnimDirty = true
let identM = Matrix(m0: 1, m5: 1, m10: 1, m15: 1)
let shift2 = Matrix(m0: 1, m5: 1, m10: 1, m12: 2, m15: 1)
var skinCube = rlgSkinnedCube(shift2)
for frame in 0 ..< 2:
  BeginDrawing()
  ClearBackground(BLACK)
  BeginMode3D(frontCam)
  RLG_DrawMesh(skinCube, cube.materials[0], identM)
  EndMode3D()
  EndDrawing()
let rlgSkinPx = pixelAt(LoadImageFromScreen(), 535, 225)
check(rlgSkinPx.r.int > 30 and
      pixelAt(LoadImageFromScreen(), 400, 225).r.int < 20 and
      backend.frameVertexUploadBytes == 0 and
      backend.frameBoneUploadBytes == 128 * 64,
      "RLG GPU skinning pose +2X: " & $rlgSkinPx)
check(skinCube.animVertices == skinCube.vertices,
      "RLG GPU skinning leaves animVertices at bind pose")
# CPU fallback (dynamic) same pose, vertices uploaded.
var cpuSkinCube = rlgSkinnedCube(shift2)
cpuSkinCube.internalDynamic = true
for frame in 0 ..< 2:
  BeginDrawing()
  ClearBackground(BLACK)
  BeginMode3D(frontCam)
  RLG_DrawMesh(cpuSkinCube, cube.materials[0], identM)
  EndMode3D()
  EndDrawing()
let rlgCpuPx = pixelAt(LoadImageFromScreen(), 535, 225)
check(abs(rlgCpuPx.r.int - rlgSkinPx.r.int) < 25 and
      backend.frameVertexUploadBytes > 0,
      "RLG CPU skinning fallback matches GPU pose: " &
      $rlgCpuPx & " vs " & $rlgSkinPx)
UnloadMesh(cpuSkinCube)
# Instanced + skinned: bone +1X, instances -2.5/+0.5 -> -1.5/+1.5.
var skinInstCube = rlgSkinnedCube(
  Matrix(m0: 1, m5: 1, m10: 1, m12: 1, m15: 1))
for frame in 0 ..< 2:
  BeginDrawing()
  ClearBackground(BLACK)
  BeginMode3D(frontCam)
  RLG_DrawMeshInstanced(skinInstCube, cube.materials[0],
    [Matrix(m0: 1, m5: 1, m10: 1, m12: -2.5, m15: 1),
     Matrix(m0: 1, m5: 1, m10: 1, m12: 0.5, m15: 1)])
  EndMode3D()
  EndDrawing()
check(pixelAt(LoadImageFromScreen(), 300, 225).r.int > 30 and
      pixelAt(LoadImageFromScreen(), 500, 225).r.int > 30 and
      pixelAt(LoadImageFromScreen(), 400, 225).r.int < 20 and
      backend.frameVertexUploadBytes == 2 * 64 and
      backend.frameDrawCalls == 1,
      "RLG instanced+skinned: " &
      $pixelAt(LoadImageFromScreen(), 300, 225) & " " &
      $pixelAt(LoadImageFromScreen(), 500, 225))
UnloadMesh(skinInstCube)
# Skinned shadow caster: cube posed +2X casts onto the plane;
# the shadow scene uploads no vertices (depth skinned variant).
RLG_SetLightType(0, RLG_DIRLIGHT)
RLG_SetLightXYZ(0, RLG_LIGHT_POSITION, 4, 5, 0)
RLG_SetLightTarget(0, 0, 0, 0)
RLG_EnableShadow(0, 512)
RLG_SetViewPositionV(shadowCam.position)
for frame in 0 ..< 3:
  BeginDrawing()
  ClearBackground(BLACK)
  RLG_UpdateShadowMap(0, proc(sh: Shader) =
    RLG_CastMesh(sh, skinCube, identM))
  BeginMode3D(shadowCam)
  RLG_DrawModel(plane, vec3(0, 0, 0), 1, WHITE)
  EndMode3D()
  EndDrawing()
check(backend.frameVertexUploadBytes == 0,
      "RLG skinned shadow cast uploads no vertices")
RLG_DisableShadow(0)
UnloadMesh(skinCube)
RLG_SetViewPositionV(cam.position)

# Emission, PBR values, albedo/normal maps.
RLG_SetViewPositionV(cam.position)
RLG_UseLight(0, false)
cube.materials[0].maps[MATERIAL_MAP_EMISSION.ord].color =
  Color(r: 255, g: 0, b: 0, a: 255)
let emissionPx = pixelAt(cubeFrame(), 400, 225)
check(emissionPx.r.int > 200 and emissionPx.g.int < 60,
      "emission color glows without light: " & $emissionPx)
cube.materials[0].maps[MATERIAL_MAP_EMISSION.ord].color = BLACK

RLG_UseLight(0, true)
RLG_SetLightType(0, RLG_OMNILIGHT)
RLG_SetLightXYZ(0, RLG_LIGHT_POSITION, 2, 2, 2)
RLG_SetLightValue(0, RLG_LIGHT_ENERGY, 3)
cube.materials[0].maps[MATERIAL_MAP_METALNESS.ord].value = 0
cube.materials[0].maps[MATERIAL_MAP_ROUGHNESS.ord].value = 1
let dielectricPx = pixelAt(cubeFrame(), 400, 225)
cube.materials[0].maps[MATERIAL_MAP_METALNESS.ord].value = 1
cube.materials[0].maps[MATERIAL_MAP_ROUGHNESS.ord].value = 0.05
let metalPx = pixelAt(cubeFrame(), 400, 225)
check(dielectricPx.r.int > metalPx.r.int + 30,
      "PBR metalness/roughness change shading: dielectric " &
      $dielectricPx & " metal " & $metalPx)
cube.materials[0].maps[MATERIAL_MAP_METALNESS.ord].value = 0
cube.materials[0].maps[MATERIAL_MAP_ROUGHNESS.ord].value = 0.5
RLG_SetLightValue(0, RLG_LIGHT_ENERGY, 1)

var greenImg = GenImageColor(16, 16, Color(r: 0, g: 255, b: 0, a: 255))
let greenTex = LoadTextureFromImage(greenImg)
UnloadImage(greenImg)
cube.materials[0].maps[MATERIAL_MAP_ALBEDO.ord].texture = greenTex
let albedoPx = pixelAt(cubeFrame(), 400, 225)
check(albedoPx.g.int > albedoPx.r.int + 30,
      "albedo texture sampled: " & $albedoPx)
RLG_UseMap(MATERIAL_MAP_ALBEDO, false)
let albedoOffPx = pixelAt(cubeFrame(), 400, 225)
check(abs(albedoOffPx.g.int - albedoOffPx.r.int) < 15,
      "RLG_UseMap(albedo, false) stops sampling: " & $albedoOffPx)
RLG_UseMap(MATERIAL_MAP_ALBEDO, true)
cube.materials[0].maps[MATERIAL_MAP_ALBEDO.ord].texture = Texture2D()

var smallPlane = LoadModelFromMesh(GenMeshPlane(2, 2, 1, 1))
smallPlane.materials[0].maps[MATERIAL_MAP_ROUGHNESS.ord].value = 0.5
let planeCam = Camera3D(position: vec3(0, 3, 3), target: vec3(0, 0, 0),
                        up: vec3(0, 1, 0), fovy: 45,
                        projection: CAMERA_PERSPECTIVE.ord)
RLG_SetViewPositionV(planeCam.position)
RLG_SetLightXYZ(0, RLG_LIGHT_POSITION, 0, 3, 3)
proc planeFrame(): Image =
  for frame in 0 ..< 3:
    BeginDrawing()
    ClearBackground(BLACK)
    BeginMode3D(planeCam)
    RLG_DrawModel(smallPlane, vec3(0, 0, 0), 1, WHITE)
    EndMode3D()
    EndDrawing()
  LoadImageFromScreen()
var flatImg = GenImageColor(16, 16, Color(r: 128, g: 128, b: 255, a: 255))
let flatTex = LoadTextureFromImage(flatImg)
UnloadImage(flatImg)
smallPlane.materials[0].maps[MATERIAL_MAP_NORMAL.ord].texture = flatTex
RLG_UseMap(MATERIAL_MAP_NORMAL, true)
let flatPx = pixelAt(planeFrame(), 400, 225)
var tiltImg = GenImageColor(16, 16, Color(r: 255, g: 128, b: 128, a: 255))
let tiltTex = LoadTextureFromImage(tiltImg)
UnloadImage(tiltImg)
smallPlane.materials[0].maps[MATERIAL_MAP_NORMAL.ord].texture = tiltTex
let tiltPx = pixelAt(planeFrame(), 400, 225)
check(tiltPx.r.int < flatPx.r.int - 8,
      "normal map tilts shading: flat " & $flatPx & " tilted " & $tiltPx)
RLG_UseMap(MATERIAL_MAP_NORMAL, false)

# Skybox from a cubemap-layout image (distinct face colors).
let tmp = getTempDir()
let faceCols = [Color(r: 255, g: 0, b: 0, a: 255),
                Color(r: 0, g: 255, b: 0, a: 255),
                Color(r: 0, g: 0, b: 255, a: 255),
                Color(r: 255, g: 255, b: 0, a: 255),
                Color(r: 0, g: 255, b: 255, a: 255),
                Color(r: 255, g: 0, b: 255, a: 255)]
var skyImg = GenImageColor(96, 16, BLACK)
for f in 0 ..< 6:
  for y in 0 ..< 16:
    for x in 0 ..< 16:
      ImageDrawPixel(skyImg, f * 16 + x, y, faceCols[f])
let skyPath = tmp / "rayndl_test_skybox.png"
discard ExportImage(skyImg, skyPath)
UnloadImage(skyImg)
let sky = RLG_LoadSkybox(skyPath)
check(sky.cubemap.width == 16 and sky.irradiance.width == 16 and
      not sky.isHDR, "RLG_LoadSkybox cubemap (irradiance aliases)")
proc skyFrame(target, up: Vector3, skybox: RLG_Skybox): Image =
  let c = Camera3D(position: vec3(0, 0, 0), target: target, up: up,
                   fovy: 45, projection: CAMERA_PERSPECTIVE.ord)
  for frame in 0 ..< 3:
    BeginDrawing()
    ClearBackground(BLACK)
    BeginMode3D(c)
    RLG_DrawSkybox(skybox)
    EndMode3D()
    EndDrawing()
  LoadImageFromScreen()
let skyNegZ = pixelAt(skyFrame(vec3(0, 0, -1), vec3(0, 1, 0), sky),
                      400, 225)
check(skyNegZ.r.int > 200 and skyNegZ.b.int > 200 and skyNegZ.g.int < 60,
      "skybox -Z face magenta: " & $skyNegZ)
let skyPosX = pixelAt(skyFrame(vec3(1, 0, 0), vec3(0, 1, 0), sky),
                      400, 225)
check(skyPosX.r.int > 200 and skyPosX.g.int < 60,
      "skybox +X face red: " & $skyPosX)
let skyPosY = pixelAt(skyFrame(vec3(0, 1, 0), vec3(0, 0, -1), sky),
                      400, 225)
check(skyPosY.b.int > 200 and skyPosY.r.int < 60,
      "skybox +Y face blue: " & $skyPosY)
RLG_UnloadSkybox(sky)

# Skybox from an equirectangular panorama (top red, bottom blue).
var panoImg = GenImageColor(64, 32, BLACK)
for y in 0 ..< 32:
  for x in 0 ..< 64:
    ImageDrawPixel(panoImg, x, y,
                   if y < 16: Color(r: 255, g: 0, b: 0, a: 255)
                   else: Color(r: 0, g: 0, b: 255, a: 255))
let panoPath = tmp / "rayndl_test_pano.png"
discard ExportImage(panoImg, panoPath)
UnloadImage(panoImg)
let skyHdr = RLG_LoadSkyboxHDR(panoPath, 32,
  PIXELFORMAT_UNCOMPRESSED_R16G16B16A16.ord)
check(skyHdr.cubemap.width == 64 and skyHdr.isHDR,
      "RLG_LoadSkyboxHDR panorama")
let hdrImg = skyFrame(vec3(0, 0, -1), vec3(0, 1, 0), skyHdr)
let hdrTop = pixelAt(hdrImg, 400, 60)
let hdrBottom = pixelAt(hdrImg, 400, 390)
check(hdrTop.r.int > hdrTop.b.int + 40,
      "HDR skybox top is red: " & $hdrTop)
check(hdrBottom.b.int > hdrBottom.r.int + 40,
      "HDR skybox bottom is blue: " & $hdrBottom)
let hdrUp = pixelAt(skyFrame(vec3(0, 1, 0), vec3(0, 0, -1), skyHdr),
                    400, 225)
check(hdrUp.r.int > hdrUp.b.int + 40, "HDR skybox zenith red: " & $hdrUp)
RLG_UnloadSkybox(skyHdr)

# EXT_LoadShaderEx: concatenated chunks, id usable as material shader.
let extId = EXT_LoadShaderEx(
  ["#version 330\nin vec3 vertexPosition;\nuniform mat4 mvp;\n" &
   "void main() { gl_Position = mvp * vec4(vertexPosition, 1.0); }"],
  ["#version 330\nout vec4 finalColor;\n",
   "void main() { finalColor = vec4(1.0, 0.0, 1.0, 1.0); }"])
check(extId != 0, "EXT_LoadShaderEx returns a shader id")
cube.materials[0].shaderId = extId.int
for frame in 0 ..< 2:
  BeginDrawing()
  ClearBackground(BLACK)
  BeginMode3D(cam)
  DrawModel(cube, vec3(0, 0, 0), 1, WHITE)
  EndMode3D()
  EndDrawing()
let extPx = pixelAt(LoadImageFromScreen(), 400, 225)
check(extPx.r.int > 200 and extPx.b.int > 200 and extPx.g.int < 60,
      "EXT_LoadShaderEx shader draws magenta: " & $extPx)
cube.materials[0].shaderId = 0

# Custom shader code replaces the model shader; it must follow
# the lean layout (uniform names synced by the module).
const customVS = """
#version 330
in vec3 vertexPosition;
in vec2 vertexTexCoord;
in vec3 vertexNormal;
in vec4 vertexColor;
uniform mat4 mvp;
out vec2 fragTexCoord;
out vec4 fragColor;
void main()
{
    fragTexCoord = vertexTexCoord;
    fragColor = vertexColor;
    gl_Position = mvp * vec4(vertexPosition, 1.0);
}
"""
const customFS = """
#version 330
in vec2 fragTexCoord;
in vec4 fragColor;
uniform vec3 colAmbient;
uniform vec4 lightColor[8];
out vec4 finalColor;
void main()
{
    finalColor = vec4(colAmbient + lightColor[0].rgb, 1.0);
}
"""
RLG_SetCustomShaderCode(RLG_SHADER_MODEL, customVS, customFS)
check(IsShaderValid(RLG_GetShader(RLG_SHADER_MODEL)[]),
      "custom model shader valid")
RLG_SetViewPositionV(cam.position)
RLG_UseLight(0, true)
RLG_SetLightColor(0, Color(r: 0, g: 0, b: 255, a: 255))
let customPx = pixelAt(cubeFrame(), 400, 225)
check(customPx.b.int > customPx.r.int + 40,
      "custom shader lights cube blue: " & $customPx)

RLG_DestroyContext(rlg)
CloseWindow()
echo fmt"result: {checks - failures}/{checks} checks"
quit(if failures == 0: 0 else: 1)
