## test_perf_final — pixel checks for the final performance
## consolidation: opt-in frustum culling (incl. rlights shadow
## cast), FLAG_OPAQUE_NO_BLEND_HINT, render scale (fixed +
## dynamic governor) and sampler maxLod (backend + rlgl).
## Run headless like test_rayndl (Xvfb + SwiftShader Vulkan).

import std/[math, strformat]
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

# CPU-only API surface (also exercised without a GPU).
check(not rlIsFrustumCullingEnabled(), "culling off by default")
rlEnableFrustumCulling()
check(rlIsFrustumCullingEnabled(), "rlEnableFrustumCulling")
rlDisableFrustumCulling()
rlSetFrustumCullingMargin(2.5)
check(abs(rlGetFrustumCullingMargin() - 2.5'f32) < 0.001,
      "culling margin set/get")
rlSetFrustumCullingMargin(0)
check(GetRenderScale() == 1.0'f32, "render scale 1.0 by default")
SetRenderScale(0.25)
check(GetRenderScale() == 0.5'f32, "render scale clamped to 0.5")
SetRenderScale(1.0)
check(GetDynamicRenderScaleTargetFPS() == 0, "governor off")

InitWindow(400, 300, "rayndl perf final test")
if not IsWindowReady():
  echo "  SKIP: no GPU/Vulkan driver; visual checks not run."
  echo fmt"result: {checks - failures}/{checks} checks (API only)"
  quit(if failures == 0: 0 else: 1)

proc capture(draw: proc()): Image =
  ## One frame with an in-frame screenshot request.
  BeginDrawing()
  draw()
  discard LoadImageFromScreen()
  EndDrawing()
  GetScreenshotImage()

proc pixelAt(img: Image, x, y: int): Color =
  let sx = x * img.width div 400
  let sy = y * img.height div 300
  let i = (sy * img.width + sx) * 4
  Color(r: img.data[i], g: img.data[i + 1], b: img.data[i + 2],
        a: img.data[i + 3])

proc sameImage(a, b: Image): bool =
  a.width == b.width and a.height == b.height and a.data == b.data

let cam = Camera3D(position: vec3(0, 2, 8), target: vec3(0, 0, 0),
                   up: vec3(0, 1, 0), fovy: 45,
                   projection: CAMERA_PERSPECTIVE.ord)
var cube = LoadModelFromMesh(GenMeshCube(2, 2, 2))
check(cube.meshes[0].internalSphereCached and
      cube.meshes[0].internalSphere.radius > 1.7'f32 and
      cube.meshes[0].internalSphere.radius < 1.8'f32,
      "mesh bounding sphere cached at upload: r=" &
      $cube.meshes[0].internalSphere.radius)
check(cube.meshes[0].internalColorsOpaque,
      "no vertex colors = proven opaque")

# ---------------------------------------------------------- culling
echo "== frustum culling =="
proc cullingScene(): Image =
  capture(proc() =
    ClearBackground(RAYWHITE)
    BeginMode3D(cam)
    DrawModel(cube, vec3(0, 0, 0), 1, RED)
    DrawModel(cube, vec3(60, 0, -10), 1, GREEN)  # outside frustum
    DrawModel(cube, vec3(0, 0, 30), 1, BLUE)     # behind camera
    EndMode3D())
rlDisableFrustumCulling()
let cullOff = cullingScene()
resetFrustumCullingStats()
rlEnableFrustumCulling()
let cullOn = cullingScene()
let stats = frustumCullingStats()
check(sameImage(cullOff, cullOn),
      "culling on/off screenshot identical (3D scene)")
check(stats.tested == 3 and stats.culled == 2,
      fmt"culling stats tested={stats.tested} culled={stats.culled}")
check(pixelAt(cullOn, 200, 150).r > 100,
      "visible object draws with culling on")

# Looking away: the cube is culled and the background shows.
resetFrustumCullingStats()
let awayCam = Camera3D(position: vec3(0, 2, 8),
                       target: vec3(0, 2, 30), up: vec3(0, 1, 0),
                       fovy: 45, projection: CAMERA_PERSPECTIVE.ord)
let away = capture(proc() =
  ClearBackground(RAYWHITE)
  BeginMode3D(awayCam)
  DrawModel(cube, vec3(0, 0, 0), 1, RED)
  EndMode3D())
check(frustumCullingStats().culled == 1,
      "looking away culls the cube")
check(pixelAt(away, 200, 150) == pixelAt(away, 10, 10),
      "culled object does not draw")

# Nested BeginMode3D restores the outer frustum.
resetFrustumCullingStats()
let nested = capture(proc() =
  ClearBackground(RAYWHITE)
  BeginMode3D(cam)
  BeginMode3D(awayCam)
  DrawModel(cube, vec3(0, 0, 0), 1, BLUE) # culled by inner frustum
  EndMode3D()
  DrawModel(cube, vec3(0, 0, 0), 1, RED)  # visible again outside
  EndMode3D())
check(frustumCullingStats().culled == 1 and
      pixelAt(nested, 200, 150).r > 100,
      "nested BeginMode3D save/restore frustum")
rlDisableFrustumCulling()

# Shadow cast through the light frustum: identical image on/off,
# and the shadow is really there.
echo "== culling + rlights shadow =="
let ctx = RLG_CreateContext()
RLG_SetContext(ctx)
RLG_UseLight(0, true)
RLG_SetLightType(0, RLG_DIRLIGHT)
RLG_SetLightXYZ(0, RLG_LIGHT_POSITION, 4, 5, 0)
RLG_SetLightTarget(0, 0, 0, 0)
RLG_EnableShadow(0, 512)
var plane = LoadModelFromMesh(GenMeshPlane(20, 20, 1, 1))
let shadowCam = Camera3D(position: vec3(0, 8, 8),
                         target: vec3(0, 0, 0), up: vec3(0, 1, 0),
                         fovy: 45,
                         projection: CAMERA_PERSPECTIVE.ord)
RLG_SetViewPositionV(shadowCam.position)
proc shadowScene(): Image =
  capture(proc() =
    ClearBackground(BLACK)
    RLG_UpdateShadowMap(0, proc(sh: Shader) =
      RLG_CastModel(sh, cube, vec3(0, 1, 0), 1)
      # Far outside the light frustum: culled from the cast when
      # culling is on, must not change the shadow either way.
      RLG_CastModel(sh, cube, vec3(80, 1, 80), 1))
    BeginMode3D(shadowCam)
    RLG_DrawModel(plane, vec3(0, 0, 0), 1, WHITE)
    RLG_DrawModel(cube, vec3(0, 1, 0), 1, WHITE)
    EndMode3D())
let shadowOff = shadowScene()
resetFrustumCullingStats()
rlEnableFrustumCulling()
let shadowOn = shadowScene()
let shadowStats = frustumCullingStats()
check(sameImage(shadowOff, shadowOn),
      "culling on/off screenshot identical (shadow scene)")
check(shadowStats.culled >= 1,
      fmt"shadow cast culled outside light frustum: {shadowStats}")
rlDisableFrustumCulling()
RLG_DisableShadow(0)

# ------------------------------------------------- opaque no-blend
echo "== FLAG_OPAQUE_NO_BLEND_HINT =="
proc blendScene(tint: Color): Image =
  capture(proc() =
    ClearBackground(SKYBLUE)
    BeginMode3D(cam)
    DrawModel(cube, vec3(0, 0, 0), 1, tint)
    EndMode3D())
SetConfigFlags(0)
let opaqueOff = blendScene(RED)
check(backend.frameOpaqueNoBlendDraws == 0,
      "no-blend path off without the flag")
SetConfigFlags(FLAG_OPAQUE_NO_BLEND_HINT)
let opaqueOn = blendScene(RED)
check(sameImage(opaqueOff, opaqueOn),
      "opaque scene identical with no-blend pipeline")
check(backend.frameOpaqueNoBlendDraws == 1,
      "no-blend path fired for opaque cube: " &
      $backend.frameOpaqueNoBlendDraws)
let translucentTint = Color(r: 255, g: 0, b: 0, a: 128)
SetConfigFlags(0)
let transOff = blendScene(translucentTint)
SetConfigFlags(FLAG_OPAQUE_NO_BLEND_HINT)
let transOn = blendScene(translucentTint)
check(sameImage(transOff, transOn),
      "translucent tint unchanged with the flag")
check(backend.frameOpaqueNoBlendDraws == 0,
      "translucent tint does not take no-blend path")

# Textured: opaque texture fires, translucent texture does not.
var greenImg = GenImageColor(16, 16, GREEN)
var greenTex = LoadTextureFromImage(greenImg)
UnloadImage(greenImg)
check(greenTex.internalOpaque, "opaque texture proven at load")
cube.materials[0].maps[MATERIAL_MAP_DIFFUSE.ord].texture = greenTex
let texOn = blendScene(WHITE)
check(backend.frameOpaqueNoBlendDraws == 1,
      "opaque textured cube takes no-blend path")
var ghostImg = GenImageColor(16, 16,
                             Color(r: 0, g: 255, b: 0, a: 128))
var ghostTex = LoadTextureFromImage(ghostImg)
UnloadImage(ghostImg)
check(not ghostTex.internalOpaque,
      "translucent texture not proven opaque")
cube.materials[0].maps[MATERIAL_MAP_DIFFUSE.ord].texture = ghostTex
discard blendScene(WHITE)
check(backend.frameOpaqueNoBlendDraws == 0,
      "translucent texture keeps blending")
# UpdateTexture drops the proof.
cube.materials[0].maps[MATERIAL_MAP_DIFFUSE.ord].texture = greenTex
var px = newSeq[uint8](16 * 16 * 4)
for i in 0 ..< 16 * 16:
  px[i * 4 + 1] = 255
  px[i * 4 + 3] = 255
UpdateTexture(greenTex, px)
discard blendScene(WHITE)
check(backend.frameOpaqueNoBlendDraws == 0,
      "UpdateTexture clears the opaque proof")
cube.materials[0].maps[MATERIAL_MAP_DIFFUSE.ord].texture = Texture2D()
SetConfigFlags(0)

# ------------------------------------------------------ render scale
echo "== render scale =="
proc scaleScene(): Image =
  capture(proc() =
    ClearBackground(RAYWHITE)
    BeginMode3D(cam)
    DrawModel(cube, vec3(0, 0, 0), 1, RED)
    DrawCube(vec3(0, 3, 0), 1, 1, 1, BLUE) # above: flip check
    EndMode3D()
    DrawRectangle(10, 10, 40, 20, MAROON)  # HUD, full resolution
    DrawText("HUD", 320, 270, 20, BLACK))
SetRenderScale(1.0)
let scale1 = scaleScene()
check(backend.frameRenderScaleComposites == 0,
      "scale 1.0 has no composite pass")
SetRenderScale(0.5)
let scale05 = scaleScene()
check(backend.frameRenderScaleComposites == 1,
      "scale 0.5 composites once")
check(backend.lastSceneW == 200 and backend.lastSceneH == 150,
      fmt"scene target {backend.lastSceneW}x{backend.lastSceneH}")
check(pixelAt(scale05, 200, 150).r > 100,
      "scale 0.5 cube draws at center")
check(pixelAt(scale05, 200, 55).b > pixelAt(scale05, 200, 55).r + 30,
      "scale 0.5 scene not flipped (blue cube above)")
check(pixelAt(scale05, 30, 20) == MAROON,
      "scale 0.5 HUD rectangle sharp/full-res")
check(pixelAt(scale05, 390, 10) == pixelAt(scale1, 390, 10),
      "scale 0.5 background matches clear color")
SetRenderScale(1.0)
let scale1Again = scaleScene()
check(sameImage(scale1, scale1Again),
      "scale back to 1.0 identical to before")

# Dynamic governor: an impossible target FPS steps the scale down.
SetDynamicRenderScale(10000, 0.5)
check(GetDynamicRenderScaleTargetFPS() == 10000, "governor on")
for frame in 0 ..< 70:
  BeginDrawing()
  ClearBackground(RAYWHITE)
  BeginMode3D(cam)
  DrawModel(cube, vec3(0, 0, 0), 1, RED)
  EndMode3D()
  EndDrawing()
check(GetRenderScale() < 1.0'f32,
      "governor stepped scale down: " & $GetRenderScale())
SetDynamicRenderScale(0)
check(GetRenderScale() == 1.0'f32 and
      GetDynamicRenderScaleTargetFPS() == 0,
      "governor disabled restores scale 1.0")

# ---------------------------------------------------------- maxLod
echo "== sampler maxLod =="
# 1px checkerboard: minified sampling must average to gray, which
# only happens when the sampler may leave the base mip level.
var checker = newSeq[uint8](64 * 64 * 4)
for y in 0 ..< 64:
  for x in 0 ..< 64:
    let v = if (x + y) mod 2 == 0: 255'u8 else: 0'u8
    let i = (y * 64 + x) * 4
    checker[i] = v; checker[i + 1] = v; checker[i + 2] = v
    checker[i + 3] = 255
let rlTexId = rlLoadTexture(addr checker[0], 64, 64,
                            RL_PIXELFORMAT_UNCOMPRESSED_R8G8B8A8.ord,
                            1)
check(rlTexId != 0, "rlLoadTexture checkerboard")
var mipCount = 0
rlGenTextureMipmaps(rlTexId, 64, 64,
                    RL_PIXELFORMAT_UNCOMPRESSED_R8G8B8A8.ord, mipCount)
check(mipCount > 1, "rlGenTextureMipmaps chain: " & $mipCount)
# Backend sampler: id-only texture (registry sampler is nil for
# rlgl textures, so resolveTexture builds backend.samplerFor).
let idOnly = Texture2D(id: rlTexId, width: 64, height: 64,
                       mipmaps: mipCount,
                       format: PIXELFORMAT_UNCOMPRESSED_R8G8B8A8.ord,
                       internalFilter: TEXTURE_FILTER_TRILINEAR.ord,
                       internalWrap: TEXTURE_WRAP_CLAMP.ord)
let backendImg = capture(proc() =
  ClearBackground(BLACK)
  DrawTexturePro(idOnly, rect(0, 0, 64, 64),
                 rect(100, 100, 8, 8), vec2(0, 0), 0, WHITE))
let backendPx = pixelAt(backendImg, 104, 104)
check(backendPx.r.int in 90 .. 165,
      "backend sampler minifies via mipmaps (gray): " & $backendPx)
# rlgl sampler: mip-linear min filter, minified quad.
rlTextureParameters(rlTexId, RL_TEXTURE_MIN_FILTER,
                    RL_TEXTURE_FILTER_MIP_LINEAR)
rlTextureParameters(rlTexId, RL_TEXTURE_MAG_FILTER,
                    RL_TEXTURE_FILTER_LINEAR)
rlTextureParameters(rlTexId, RL_TEXTURE_WRAP_S, RL_TEXTURE_WRAP_CLAMP)
rlTextureParameters(rlTexId, RL_TEXTURE_WRAP_T, RL_TEXTURE_WRAP_CLAMP)
let rlglImg = capture(proc() =
  ClearBackground(BLACK)
  rlSetTexture(rlTexId)
  rlColor4ub(255, 255, 255, 255)
  rlBegin(RL_QUADS)
  rlTexCoord2f(0, 0); rlVertex2f(100, 100)
  rlTexCoord2f(0, 1); rlVertex2f(100, 108)
  rlTexCoord2f(1, 1); rlVertex2f(108, 108)
  rlTexCoord2f(1, 0); rlVertex2f(108, 100)
  rlEnd()
  rlSetTexture(0))
let rlglPx = pixelAt(rlglImg, 104, 104)
check(rlglPx.r.int in 90 .. 165,
      "rlgl sampler minifies via mipmaps (gray): " & $rlglPx)

echo fmt"result: {checks - failures}/{checks} checks"
CloseWindow()
quit(if failures == 0: 0 else: 1)
