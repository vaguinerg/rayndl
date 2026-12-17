## rayndl example - lights wind sway (SetWind).
## Instanced pine trees and grass plus a segmented flag on a
## pole, all swaying in the vertex shader: displacement is
## weighted by world height, so trunks, grass roots and the
## pole base stay planted while canopies, grass tips and the
## flag move. Phase varies with world position, so instances
## never sway in sync, and the shadow pass displaces casters
## identically, so shadows sway with the geometry.
## Tap, click or SPACE cycles wind off / gentle / strong.
## Hemisphere ambient and a touch of linear fog for depth;
## the camera orbits slowly.

import std/[math, os]
import rayndl

var seed = 123456789'u32
proc rnd(): float32 =
  ## Deterministic LCG so the scene is the same every run.
  seed = seed * 1664525'u32 + 1013904223'u32
  float32(seed shr 8) / float32(1 shl 24)
proc rndRange(a, b: float32): float32 = a + rnd() * (b - a)

proc makeFlagMesh(): Mesh =
  ## Segmented vertical cloth plane (XY, facing +Z), hoist
  ## edge at x = 0 so it hangs from the pole; the wind
  ## ripple travels across the segments.
  const SegX = 14
  const SegY = 6
  const W = 2.3'f32
  const H = 1.35'f32
  result.vertexCount = (SegX + 1) * (SegY + 1)
  result.triangleCount = SegX * SegY * 2
  for j in 0 .. SegY:
    for i in 0 .. SegX:
      let u = i.float32 / SegX.float32
      let v = j.float32 / SegY.float32
      result.vertices.add [u * W, v * H, 0.0'f32]
      result.normals.add [0.0'f32, 0, 1]
      result.texcoords.add [u, 1.0'f32 - v]
      result.colors.add [255'u8, 255, 255, 255]
  for j in 0 ..< SegY:
    for i in 0 ..< SegX:
      let a = (j * (SegX + 1) + i).uint32
      let b = a + 1
      let c = a + (SegX + 1).uint32
      let d = c + 1
      result.indices.add [a, b, c, b, d, c]
  UploadMesh(result, false)

proc run() =
  InitWindow(1280, 720, "rayndl [lights] wind")
  SetTargetFPS(60)
  InitLights()
  let sky = Color(r: 135, g: 190, b: 230, a: 255)
  SetAmbientLight(sky, Color(r: 90, g: 110, b: 60, a: 255),
                  0.45)
  SetFog(sky, 35, 110)
  SetShadowArea(24)
  discard AddLight(SunLight(vec3(-0.45, -1, -0.3), WHITE, 1.0))
  rlDisableBackfaceCulling() # flag cloth is double-sided

  var mode = 1 # 0 off, 1 gentle, 2 strong
  proc applyWind() =
    case mode
    of 1: SetWind(0.18, 1.4, vec2(1, 0.35), height = 4)
    of 2: SetWind(0.45, 2.6, vec2(1, 0.35), height = 4)
    else: ClearWind()
  applyWind()

  # Trees: instanced trunks + canopies (2 draw calls).
  var trunkMesh = GenMeshCylinder(0.16, 1.9, 7)
  UploadMesh(trunkMesh, false)
  var foliageMesh = GenMeshCone(1.3, 3.8, 9)
  UploadMesh(foliageMesh, false)
  var trunkMat = LoadMaterialDefault()
  trunkMat.maps[MATERIAL_MAP_DIFFUSE.ord].color =
    Color(r: 110, g: 74, b: 44, a: 255)
  var leafMat = LoadMaterialDefault()
  leafMat.maps[MATERIAL_MAP_DIFFUSE.ord].color =
    Color(r: 34, g: 140, b: 58, a: 255)
  var trunks, canopies: seq[Matrix]
  for i in 0 ..< 90:
    let ang = rnd() * 2 * PI.float32
    let rad = rndRange(9, 44)
    let x = cos(ang) * rad
    let z = sin(ang) * rad
    let s = rndRange(0.8, 1.6)
    let rot = MatrixRotateY(rnd() * 2 * PI.float32)
    trunks.add MatrixMultiply(MatrixTranslate(x, 0, z),
      MatrixMultiply(rot, MatrixScale(s, s, s)))
    canopies.add MatrixMultiply(
      MatrixTranslate(x, 1.55 * s, z),
      MatrixMultiply(rot, MatrixScale(s, s, s)))

  # Grass: instanced thin cones, tips sway, roots pinned.
  var grassMesh = GenMeshCone(0.09, 0.85, 5)
  UploadMesh(grassMesh, false)
  var grassMat = LoadMaterialDefault()
  grassMat.maps[MATERIAL_MAP_DIFFUSE.ord].color =
    Color(r: 70, g: 170, b: 70, a: 255)
  var grass: seq[Matrix]
  for i in 0 ..< 700:
    let ang = rnd() * 2 * PI.float32
    let rad = rndRange(1.5, 30)
    let s = rndRange(0.7, 1.5)
    grass.add MatrixMultiply(
      MatrixTranslate(cos(ang) * rad, 0, sin(ang) * rad),
      MatrixMultiply(MatrixRotateY(rnd() * 2 * PI.float32),
                     MatrixScale(s, s * rndRange(0.8, 1.6), s)))

  # Flag on a pole at the center.
  var poleMesh = GenMeshCylinder(0.07, 5.6, 8)
  UploadMesh(poleMesh, false)
  var poleMat = LoadMaterialDefault()
  poleMat.maps[MATERIAL_MAP_DIFFUSE.ord].color =
    Color(r: 200, g: 200, b: 205, a: 255)
  var flagMesh = makeFlagMesh()
  var flagMat = LoadMaterialDefault()
  flagMat.maps[MATERIAL_MAP_DIFFUSE.ord].color =
    Color(r: 220, g: 50, b: 45, a: 255)

  var frame = 0
  while not WindowShouldClose():
    if IsKeyPressed(KEY_SPACE) or
       IsGestureDetected(GESTURE_TAP):
      mode = (mode + 1) mod 3
      applyWind()

    let t = float32(GetTime())
    let ang = 0.7'f32 + t * 0.05'f32
    let camera = Camera3D(
      position: vec3(sin(ang) * 20, 7.5, cos(ang) * 20),
      target: vec3(0, 2.4, 0), up: vec3(0, 1, 0), fovy: 50,
      projection: CAMERA_PERSPECTIVE.ord)
    BeginDrawing()
    ClearBackground(sky)
    DrawWithLights(camera):
      DrawPlane(vec3(0, 0, 0), vec2(160, 160),
                Color(r: 86, g: 150, b: 74, a: 255))
      DrawMeshInstanced(trunkMesh, trunkMat, trunks)
      DrawMeshInstanced(foliageMesh, leafMat, canopies)
      DrawMeshInstanced(grassMesh, grassMat, grass)
      DrawMesh(poleMesh, poleMat, MatrixTranslate(0, 0, 0))
      DrawMesh(flagMesh, flagMat,
               MatrixTranslate(0.08, 4.05, 0))
    DrawText("wind: " & ["off", "gentle", "strong"][mode],
             16, 14, 28, DARKGRAY)
    DrawText("SPACE / tap: cycle wind", 16, 48, 20, DARKGRAY)
    inc frame
    let shot = getEnv("RAYNDL_WIND_SCREENSHOT")
    if shot.len > 0 and frame == 45:
      TakeScreenshot(shot)
      EndDrawing()
      break
    EndDrawing()

  CloseLights()
  CloseWindow()

rayndlMain: run()
