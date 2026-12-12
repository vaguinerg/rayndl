## test_models — models module: mesh generation, collisions, parsers
## (OBJ/MTL, glTF/GLB + animation, IQM, VOX, M3D ascii/binary/zlib)
## with files generated at runtime, plus GPU pixel checks when a
## Vulkan/Metal driver is available (otherwise prints SKIP).
## Run: nim c -r tests/test_models.nim (see README for SDL3 on Linux)

import std/[json, math, os, strformat, strutils]
import rayndl
import rayndl/models
import rayndl/images

var failures = 0
var checks = 0
proc check(cond: bool, name: string) =
  inc checks
  if cond:
    echo "  ok: ", name
  else:
    inc failures
    echo "  FAILED: ", name

proc approx(a, b, eps: float32): bool = abs(a - b) <= eps
proc approx3(a, b: Vector3, eps: float32): bool =
  approx(a.x, b.x, eps) and approx(a.y, b.y, eps) and approx(a.z, b.z, eps)

let tmpDir = "build/test_models_tmp"
createDir(tmpDir)

echo "== GenMesh* =="
let poly = GenMeshPoly(6, 2)
check(poly.vertexCount == 18 and poly.triangleCount == 6,
      "GenMeshPoly counts")
check(approx(GetMeshBoundingBox(poly).max.x, 1.732, 0.01),
      "GenMeshPoly bbox")
let plane = GenMeshPlane(4, 6, 2, 3)
check(plane.vertexCount == 12 and plane.triangleCount == 12 and
      plane.indices.len == 36, "GenMeshPlane indexed counts")
let cube = GenMeshCube(2, 3, 4)
check(cube.vertexCount == 24 and cube.triangleCount == 12,
      "GenMeshCube counts")
let cubeBox = GetMeshBoundingBox(cube)
check(approx3(cubeBox.min, vec3(-1, -1.5, -2), 0.001) and
      approx3(cubeBox.max, vec3(1, 1.5, 2), 0.001), "GenMeshCube bbox")
let sphere = GenMeshSphere(1.5, 8, 12)
check(sphere.triangleCount == 8 * 12 * 2, "GenMeshSphere triangles")
check(approx(GetMeshBoundingBox(sphere).max.y, 1.5, 0.001),
      "GenMeshSphere bbox top")
let hemi = GenMeshHemiSphere(2, 6, 10)
check(hemi.triangleCount == 6 * 10 * 2 and
      approx(GetMeshBoundingBox(hemi).min.y, 0, 0.01),
      "GenMeshHemiSphere")
let cylinder = GenMeshCylinder(1, 3, 10)
check(cylinder.triangleCount == 10 * 4 and
      approx(GetMeshBoundingBox(cylinder).max.y, 3, 0.001),
      "GenMeshCylinder")
let cone = GenMeshCone(1, 2, 10)
check(cone.triangleCount == 20 and
      approx(GetMeshBoundingBox(cone).max.y, 2, 0.001), "GenMeshCone")
let torus = GenMeshTorus(0.5, 4, 12, 8)
check(torus.triangleCount == 12 * 8 * 2 and
      approx(GetMeshBoundingBox(torus).max.x, 2, 0.05), "GenMeshTorus")
let knot = GenMeshKnot(1, 1, 32, 8)
check(knot.triangleCount == 32 * 8 * 2 and knot.vertexCount > 0,
      "GenMeshKnot")
var heightImg = GenImageColor(4, 4, BLACK)
for i in 0 ..< 16:
  heightImg.data[i * 4] = uint8(i * 16)
let heightmap = GenMeshHeightmap(heightImg, vec3(3, 2, 3))
check(heightmap.triangleCount == 18 and
      approx(GetMeshBoundingBox(heightmap).max.y, 240.0'f32 / 255 * 2,
             0.01), "GenMeshHeightmap")
UnloadImage(heightImg)
var cubicImg = GenImageColor(3, 3, BLACK)
for (x, z) in [(1, 1), (1, 0)]:
  let i = (z * 3 + x) * 4
  cubicImg.data[i] = 255; cubicImg.data[i + 1] = 255
  cubicImg.data[i + 2] = 255; cubicImg.data[i + 3] = 255
let cubicmap = GenMeshCubicmap(cubicImg, vec3(1, 1, 1))
# Two adjacent cubes: 12 faces - 2 hidden = 10 faces = 20 triangles.
check(cubicmap.triangleCount == 20, "GenMeshCubicmap exposed faces")
UnloadImage(cubicImg)
var tangentMesh = GenMeshCube(1, 1, 1)
GenMeshTangents(tangentMesh)
check(tangentMesh.tangents.len == tangentMesh.vertexCount * 4,
      "GenMeshTangents")

echo "== mesh upload/update/export =="
var upMesh = GenMeshCube(1, 1, 1)
check(upMesh.vaoId > 0 and upMesh.vboId.len == MAX_MESH_VERTEX_BUFFERS,
      "UploadMesh ids (via GenMesh)")
var newPos = [10.0'f32, 0, 0]
UpdateMeshBuffer(upMesh, 0, addr newPos[0], 12, 0)
check(upMesh.vertices[0] == 10, "UpdateMeshBuffer position")
check(ExportMesh(cube, tmpDir / "cube.obj"), "ExportMesh .obj")
let reloaded = LoadModel(tmpDir / "cube.obj")
check(reloaded.meshes.len == 1 and
      reloaded.meshes[0].triangleCount == 12, "ExportMesh roundtrip")
check(ExportMeshAsCode(cube, tmpDir / "cube.h"), "ExportMeshAsCode")
check(readFile(tmpDir / "cube.h").contains("CUBE_VERTEX_COUNT 24"),
      "ExportMeshAsCode content")

echo "== collisions =="
check(CheckCollisionSpheres(vec3(0, 0, 0), 1, vec3(1.5, 0, 0), 1),
      "CheckCollisionSpheres hit")
check(not CheckCollisionSpheres(vec3(0, 0, 0), 1, vec3(3, 0, 0), 1),
      "CheckCollisionSpheres miss")
let box1 = BoundingBox(min: vec3(-1, -1, -1), max: vec3(1, 1, 1))
let box2 = BoundingBox(min: vec3(0.5, 0, 0), max: vec3(2, 2, 2))
check(CheckCollisionBoxes(box1, box2), "CheckCollisionBoxes")
check(CheckCollisionBoxSphere(box1, vec3(1.5, 0, 0), 0.6),
      "CheckCollisionBoxSphere hit")
check(not CheckCollisionBoxSphere(box1, vec3(2, 0, 0), 0.5),
      "CheckCollisionBoxSphere miss")
let rayZ = Ray(position: vec3(0, 0, 5), direction: vec3(0, 0, -1))
let hitSphere = GetRayCollisionSphere(rayZ, vec3(0, 0, 0), 1)
check(hitSphere.hit and approx(hitSphere.distance, 4, 0.001) and
      approx3(hitSphere.normal, vec3(0, 0, 1), 0.001),
      "GetRayCollisionSphere")
let hitBox = GetRayCollisionBox(rayZ, box1)
check(hitBox.hit and approx(hitBox.distance, 4, 0.001) and
      approx3(hitBox.normal, vec3(0, 0, 1), 0.001), "GetRayCollisionBox")
let hitTri = GetRayCollisionTriangle(rayZ, vec3(-1, -1, 0),
                                     vec3(1, -1, 0), vec3(0, 1, 0))
check(hitTri.hit and approx(hitTri.distance, 5, 0.001),
      "GetRayCollisionTriangle")
let hitQuad = GetRayCollisionQuad(rayZ, vec3(-1, -1, 0), vec3(1, -1, 0),
                                  vec3(1, 1, 0), vec3(-1, 1, 0))
check(hitQuad.hit and approx(hitQuad.distance, 5, 0.001),
      "GetRayCollisionQuad")
let identity = Matrix(m0: 1, m5: 1, m10: 1, m15: 1)
let hitMesh = GetRayCollisionMesh(rayZ, cube, identity)
check(hitMesh.hit and approx(hitMesh.distance, 3, 0.001),
      "GetRayCollisionMesh cube front")
let missMesh = GetRayCollisionMesh(
  Ray(position: vec3(5, 5, 5), direction: vec3(0, 0, -1)), cube,
  identity)
check(not missMesh.hit, "GetRayCollisionMesh miss")

echo "== OBJ + MTL =="
writeFile(tmpDir / "quad.mtl", """
newmtl redmat
Kd 1.0 0.0 0.0
Ks 0.5 0.5 0.5
Ns 100
newmtl greenmat
Kd 0.0 1.0 0.0
""")
writeFile(tmpDir / "quad.obj", """
mtllib quad.mtl
o Quad
v -1 -1 0
v 1 -1 0
v 1 1 0
v -1 1 0
vt 0 0
vt 1 0
vt 1 1
vt 0 1
vn 0 0 1
usemtl redmat
f 1/1/1 2/2/1 3/3/1
usemtl greenmat
f 1/1/1 3/3/1 4/4/1
""")
let objModel = LoadModel(tmpDir / "quad.obj")
check(objModel.meshes.len == 2, "OBJ split by material")
check(objModel.materials.len == 2 and
      objModel.materials[0].maps[MATERIAL_MAP_DIFFUSE.ord].color.r == 255,
      "OBJ MTL diffuse color")
check(objModel.meshMaterial == @[0, 1], "OBJ mesh-material mapping")
check(approx(objModel.meshes[0].texcoords[1], 1.0, 0.001),
      "OBJ texcoord V flipped")
check(IsModelValid(objModel), "IsModelValid OBJ")
check(approx3(GetModelBoundingBox(objModel).max, vec3(1, 1, 0), 0.001),
      "GetModelBoundingBox OBJ")
var matCount = 0
let mats = LoadMaterials(tmpDir / "quad.mtl", matCount)
check(matCount == 2 and mats.len == 2 and IsMaterialValid(mats[0]),
      "LoadMaterials .mtl")

echo "== glTF / GLB + animation =="
# Skinned quad: bottom verts on bone 0, top verts on bone 1 (child of
# bone 0 at y=1). Animation moves bone 1 from (0,1,0) to (1,1,0).
proc f32Bytes(values: openArray[float32]): seq[uint8] =
  result = newSeq[uint8](values.len * 4)
  if values.len > 0:
    copyMem(addr result[0], unsafeAddr values[0], values.len * 4)
proc u16Bytes(values: openArray[uint16]): seq[uint8] =
  result = newSeq[uint8](values.len * 2)
  if values.len > 0:
    copyMem(addr result[0], unsafeAddr values[0], values.len * 2)
proc pad4(data: var seq[uint8], padByte: uint8) =
  while data.len mod 4 != 0:
    data.add padByte

var binData: seq[uint8]
var bufferViews: seq[JsonNode]
var accessors: seq[JsonNode]
proc addAccessor(data: seq[uint8], componentType: int, typeName: string,
                 count: int, normalized: bool = false): int =
  pad4(binData, 0)
  let offset = binData.len
  binData.add data
  bufferViews.add %*{"buffer": 0, "byteOffset": offset,
                     "byteLength": data.len}
  var acc = %*{"bufferView": bufferViews.len - 1,
               "componentType": componentType, "count": count,
               "type": typeName}
  if normalized:
    acc["normalized"] = %true
  accessors.add acc
  accessors.len - 1

let posAcc = addAccessor(f32Bytes([-1'f32, -1, 0, 1, -1, 0, 1, 1, 0,
                                   -1, 1, 0]), 5126, "VEC3", 4)
let normAcc = addAccessor(f32Bytes([0'f32, 0, 1, 0, 0, 1, 0, 0, 1,
                                    0, 0, 1]), 5126, "VEC3", 4)
let uvAcc = addAccessor(f32Bytes([0'f32, 1, 1, 1, 1, 0, 0, 0]),
                        5126, "VEC2", 4)
let jointsAcc = addAccessor(@[0'u8, 0, 0, 0, 0, 0, 0, 0,
                              1, 0, 0, 0, 1, 0, 0, 0], 5121, "VEC4", 4)
let weightsAcc = addAccessor(f32Bytes([1'f32, 0, 0, 0, 1, 0, 0, 0,
                                       1, 0, 0, 0, 1, 0, 0, 0]),
                             5126, "VEC4", 4)
let idxAcc = addAccessor(u16Bytes([0'u16, 1, 2, 0, 2, 3]), 5123,
                         "SCALAR", 6)
# Inverse bind matrices: bone0 identity, bone1 translate(0,-1,0).
let ibmAcc = addAccessor(f32Bytes([
  1'f32, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1,
  1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, -1, 0, 1]), 5126, "MAT4", 2)
let timeAcc = addAccessor(f32Bytes([0'f32, 0.5]), 5126, "SCALAR", 2)
let transAcc = addAccessor(f32Bytes([0'f32, 1, 0, 1, 1, 0]),
                           5126, "VEC3", 2)
let gltfJson = %*{
  "asset": {"version": "2.0"},
  "scene": 0,
  "scenes": [{"nodes": [0, 1]}],
  "nodes": [
    {"mesh": 0, "name": "quad"},
    {"name": "bone0", "children": [2]},
    {"name": "bone1", "translation": [0, 1, 0]}],
  "meshes": [{"primitives": [{
    "attributes": {"POSITION": posAcc, "NORMAL": normAcc,
                   "TEXCOORD_0": uvAcc, "JOINTS_0": jointsAcc,
                   "WEIGHTS_0": weightsAcc},
    "indices": idxAcc, "material": 0}]}],
  "materials": [{"pbrMetallicRoughness": {
    "baseColorFactor": [0, 1, 0, 1], "metallicFactor": 0.2,
    "roughnessFactor": 0.8}}],
  "skins": [{"joints": [1, 2], "inverseBindMatrices": ibmAcc}],
  "animations": [{"name": "slide",
    "channels": [{"sampler": 0,
                  "target": {"node": 2, "path": "translation"}}],
    "samplers": [{"input": timeAcc, "output": transAcc,
                  "interpolation": "LINEAR"}]}],
  "buffers": [{"byteLength": binData.len}],
  "bufferViews": bufferViews,
  "accessors": accessors}
var jsonBytes: seq[uint8]
for c in $gltfJson:
  jsonBytes.add c.uint8
pad4(jsonBytes, 0x20)
pad4(binData, 0)
var glb: seq[uint8]
proc addU32(data: var seq[uint8], v: uint32) =
  for i in 0 ..< 4:
    data.add uint8(v shr (8 * i))
glb.add @[byte('g'), byte('l'), byte('T'), byte('F')]
addU32(glb, 2)
addU32(glb, (12 + 8 + jsonBytes.len + 8 + binData.len).uint32)
addU32(glb, jsonBytes.len.uint32)
addU32(glb, 0x4E4F534A'u32) # JSON
glb.add jsonBytes
addU32(glb, binData.len.uint32)
addU32(glb, 0x004E4942'u32) # BIN
glb.add binData
writeFile(tmpDir / "quad.glb", cast[string](glb))
var glbModel = LoadModel(tmpDir / "quad.glb")
check(glbModel.meshes.len == 1 and
      glbModel.meshes[0].vertexCount == 4 and
      glbModel.meshes[0].triangleCount == 2, "GLB mesh")
check(glbModel.materials.len == 2 and
      glbModel.materials[1].maps[MATERIAL_MAP_ALBEDO.ord].color.g == 255,
      "GLB material base color")
check(glbModel.bones.len == 2 and glbModel.bones[1].parent == 0,
      "GLB skin bones")
var anims = LoadModelAnimations(tmpDir / "quad.glb")
check(anims.len == 1 and anims[0].frameCount > 10,
      "GLB animations sampled")
check(IsModelAnimationValid(glbModel, anims[0]),
      "IsModelAnimationValid GLB")
UpdateModelAnimation(glbModel, anims[0], anims[0].frameCount - 1)
let animVerts = glbModel.meshes[0].animVertices
check(animVerts.len == 12 and approx(animVerts[0], -1, 0.01) and
      approx(animVerts[6], 2, 0.05),
      "GLB CPU skinning moves top verts +X: " & $animVerts)
UpdateModelAnimation(glbModel, anims[0], 0)
check(approx(glbModel.meshes[0].animVertices[6], 1, 0.05),
      "GLB CPU skinning frame 0 is bind pose")
UnloadModelAnimations(anims)

echo "== IQM =="
proc buildIqm(): seq[uint8] =
  let text = "\0mesh\0tex.png\0bone0\0wave\0"
  # offsets: mesh=1, tex.png=6, bone0=14, wave=20
  var data = newSeq[uint8](124)
  let magic = "INTERQUAKEMODEL\0"
  for i, c in magic:
    data[i] = c.uint8
  proc putU32(off: int, v: uint32) =
    for i in 0 ..< 4:
      data[off + i] = uint8(v shr (8 * i))
  proc appendU32(v: uint32) =
    for i in 0 ..< 4:
      data.add uint8(v shr (8 * i))
  proc appendF32(v: float32) =
    appendU32(cast[uint32](v))
  proc appendI32(v: int32) =
    appendU32(cast[uint32](v))
  let ofsText = data.len
  for c in text:
    data.add c.uint8
  while data.len mod 4 != 0:
    data.add 0
  let ofsMeshes = data.len
  appendU32(1); appendU32(6)          # name, material
  appendU32(0); appendU32(3)          # first_vertex, num_vertexes
  appendU32(0); appendU32(1)          # first_triangle, num_triangles
  let ofsTriangles = data.len
  appendU32(0); appendU32(1); appendU32(2)
  let ofsVertexArrays = data.len
  # position, texcoord, normal, blendindexes, blendweights
  var vaOffsets: seq[int]
  let vaTypes = [0, 1, 2, 4, 5]
  let vaFormats = [7, 7, 7, 1, 1]
  let vaSizes = [3, 2, 3, 4, 4]
  for i in 0 ..< 5:
    vaOffsets.add 0 # patched below
    appendU32(vaTypes[i].uint32); appendU32(0)
    appendU32(vaFormats[i].uint32); appendU32(vaSizes[i].uint32)
    appendU32(0)
  proc patchVa(idx, offset: int) =
    let off = ofsVertexArrays + idx * 20 + 16
    for i in 0 ..< 4:
      data[off + i] = uint8(offset.uint32 shr (8 * i))
  patchVa(0, data.len)
  for v in [-1'f32, -1, 0, 1, -1, 0, 0, 1, 0]:
    appendF32(v)
  patchVa(1, data.len)
  for v in [0'f32, 0, 1, 0, 0.5, 1]:
    appendF32(v)
  patchVa(2, data.len)
  for v in [0'f32, 0, 1, 0, 0, 1, 0, 0, 1]:
    appendF32(v)
  patchVa(3, data.len)
  for i in 0 ..< 12:
    data.add 0 # all bone 0
  patchVa(4, data.len)
  for i in 0 ..< 3:
    data.add @[255'u8, 0, 0, 0]
  while data.len mod 4 != 0:
    data.add 0
  let ofsJoints = data.len
  appendU32(14); appendI32(-1)        # name, parent
  appendF32(0); appendF32(0); appendF32(0)
  appendF32(0); appendF32(0); appendF32(0); appendF32(1)
  appendF32(1); appendF32(1); appendF32(1)
  let ofsPoses = data.len
  appendI32(-1); appendU32(1)         # parent, mask (tx channel)
  for v in [0'f32, 0, 0, 0, 0, 0, 1, 1, 1, 1]:
    appendF32(v)                      # channeloffset
  for v in [0.01'f32, 0, 0, 0, 0, 0, 0, 0, 0, 0]:
    appendF32(v)                      # channelscale
  let ofsAnims = data.len
  appendU32(20); appendU32(0); appendU32(2) # name, first_frame, frames
  appendF32(30); appendU32(0)               # framerate, flags
  let ofsFrames = data.len
  data.add @[0'u8, 0, 100, 0] # frame channel values 0 and 100
  putU32(16, 2)               # version
  putU32(20, data.len.uint32) # filesize
  putU32(28, text.len.uint32); putU32(32, ofsText.uint32)
  putU32(36, 1); putU32(40, ofsMeshes.uint32)
  putU32(44, 5); putU32(48, 3); putU32(52, ofsVertexArrays.uint32)
  putU32(56, 1); putU32(60, ofsTriangles.uint32)
  putU32(68, 1); putU32(72, ofsJoints.uint32)
  putU32(76, 1); putU32(80, ofsPoses.uint32)
  putU32(84, 1); putU32(88, ofsAnims.uint32)
  putU32(92, 2); putU32(96, 1); putU32(100, ofsFrames.uint32)
  data
writeFile(tmpDir / "tri.iqm", cast[string](buildIqm()))
var iqmModel = LoadModel(tmpDir / "tri.iqm")
check(iqmModel.meshes.len == 1 and
      iqmModel.meshes[0].vertexCount == 3 and
      iqmModel.meshes[0].triangleCount == 1, "IQM mesh")
check(iqmModel.bones.len == 1 and iqmModel.bones[0].name == "bone0",
      "IQM bones")
let iqmAnims = LoadModelAnimations(tmpDir / "tri.iqm")
check(iqmAnims.len == 1 and iqmAnims[0].frameCount == 2 and
      iqmAnims[0].name == "wave", "IQM animation")
UpdateModelAnimation(iqmModel, iqmAnims[0], 1)
check(approx(iqmModel.meshes[0].animVertices[0], 0, 0.01),
      "IQM skinning translates +X by 1")

echo "== VOX =="
proc buildVox(): seq[uint8] =
  result.add @[byte('V'), byte('O'), byte('X'), byte(' ')]
  addU32(result, 150)
  var mainChildren: seq[uint8]
  proc chunk(id: string, content: seq[uint8]): seq[uint8] =
    for c in id:
      result.add c.uint8
    addU32(result, content.len.uint32)
    addU32(result, 0)
    result.add content
  var sizeContent: seq[uint8]
  addU32(sizeContent, 2); addU32(sizeContent, 1); addU32(sizeContent, 1)
  mainChildren.add chunk("SIZE", sizeContent)
  var xyziContent: seq[uint8]
  addU32(xyziContent, 2)
  xyziContent.add @[0'u8, 0, 0, 1, 1, 0, 0, 2]
  mainChildren.add chunk("XYZI", xyziContent)
  var rgbaContent = newSeq[uint8](256 * 4)
  rgbaContent[0] = 255; rgbaContent[3] = 255      # palette[1] red
  rgbaContent[4] = 0; rgbaContent[5] = 255
  rgbaContent[7] = 255                            # palette[2] green
  mainChildren.add chunk("RGBA", rgbaContent)
  for c in "MAIN":
    result.add c.uint8
  addU32(result, 0)
  addU32(result, mainChildren.len.uint32)
  result.add mainChildren
writeFile(tmpDir / "two.vox", cast[string](buildVox()))
let voxModel = LoadModel(tmpDir / "two.vox")
check(voxModel.meshes.len == 1 and voxModel.meshes[0].vertexCount > 0,
      "VOX mesh")
let voxBox = GetModelBoundingBox(voxModel)
check(approx(voxBox.max.x - voxBox.min.x, 0.5, 0.001) and
      approx(voxBox.max.y - voxBox.min.y, 0.25, 0.001), "VOX bbox scale")
var hasRed = false
for i in countup(0, voxModel.meshes[0].colors.len - 4, 4):
  if voxModel.meshes[0].colors[i] == 255 and
     voxModel.meshes[0].colors[i + 1] == 0:
    hasRed = true
check(hasRed, "VOX palette vertex colors")

echo "== M3D ascii =="
writeFile(tmpDir / "tri.m3d", """
3dmo 2.0
Test Triangle
MIT
rayndl
A test model

Material redmat
Kd #FF0000FF

Vertex
-0.5 -0.5 0 1
0.5 -0.5 0 1
0 0.5 0 1
0 0 1 0

Textmap
0 0
1 0
0 1

Mesh
u redmat
0/0/3 1/1/3 2/2/3

End
""")
let m3dModel = LoadModel(tmpDir / "tri.m3d")
check(m3dModel.meshes.len == 1 and
      m3dModel.meshes[0].triangleCount == 1, "M3D ascii mesh")
check(m3dModel.materials.len == 2 and
      m3dModel.materials[1].maps[MATERIAL_MAP_DIFFUSE.ord].color.r == 255,
      "M3D ascii material Kd")
check(approx(GetModelBoundingBox(m3dModel).max.x, 1.0, 0.001),
      "M3D ascii scale applied")

echo "== M3D binary (+zlib) =="
proc buildM3dBinary(): seq[uint8] =
  # Strings area inside HEAD: name, license, author, desc, material.
  let strings = "Tri\0MIT\0rayndl\0desc\0redmat\0"
  let matNameOff = strings.find("redmat")
  var head: seq[uint8]
  for c in "HEAD":
    head.add c.uint8
  addU32(head, (16 + strings.len).uint32)
  # scale 1.0
  addU32(head, cast[uint32](1.0'f32))
  # types: vc=float(2), vi=u16(1), si=u16(1), ci=u32(2), ti=none(3),
  # bi=none(3), nb=1(0), sk=none(3), fc=none(3), hi=none(3),
  # fi=none(3), vd=u8(0), vp=u8(0)
  let types = 2'u32 or (1'u32 shl 2) or (1'u32 shl 4) or (2'u32 shl 6) or
              (3'u32 shl 8) or (3'u32 shl 10) or (3'u32 shl 14) or
              (3'u32 shl 16) or (3'u32 shl 18) or (3'u32 shl 20)
  addU32(head, types)
  for c in strings:
    head.add c.uint8
  var chunks: seq[uint8]
  proc chunk(id: string, content: seq[uint8]): seq[uint8] =
    for c in id:
      result.add c.uint8
    addU32(result, (8 + content.len).uint32)
    result.add content
  var vrts: seq[uint8]
  for v in [-1'f32, -1, 0, 1, 1, -1, 0, 1, 0, 1, 0, 1]:
    addU32(vrts, cast[uint32](v))
    if vrts.len mod 20 == 16:
      addU32(vrts, 0) # vertex color (none)
  chunks.add chunk("VRTS", vrts)
  var mtrl: seq[uint8]
  mtrl.add uint8(matNameOff); mtrl.add 0 # name offset u16
  mtrl.add 0                             # prop Kd
  addU32(mtrl, 0xFF0000FF'u32)           # ABGR red
  chunks.add chunk("MTRL", mtrl)
  var meshChunk: seq[uint8]
  meshChunk.add 0 # use material
  meshChunk.add uint8(matNameOff); meshChunk.add 0
  meshChunk.add 0x30 # 3 vertices, no texcoord/normal
  for idx in [0'u16, 1, 2]:
    meshChunk.add uint8(idx); meshChunk.add 0
  chunks.add chunk("MESH", meshChunk)
  result.add @[byte('3'), byte('D'), byte('M'), byte('O')]
  addU32(result, (8 + head.len + chunks.len + 4).uint32)
  result.add head
  result.add chunks
  for c in "OMD3":
    result.add c.uint8
writeFile(tmpDir / "tri_bin.m3d", cast[string](buildM3dBinary()))
let m3dBinModel = LoadModel(tmpDir / "tri_bin.m3d")
check(m3dBinModel.meshes.len == 1 and
      m3dBinModel.meshes[0].triangleCount == 1, "M3D binary mesh")
check(m3dBinModel.materials.len == 2 and
      m3dBinModel.materials[1].maps[MATERIAL_MAP_DIFFUSE.ord].color.r ==
        255, "M3D binary material Kd")
check(m3dBinModel.meshes[0].normals.len == 9,
      "M3D binary normals generated")

# Same M3D binary model, zlib-compressed (embedded bytes).
let m3dZlibBytes: seq[uint8] = @[
  51'u8, 68, 77, 79, 107, 0, 0, 0, 120, 156, 243, 112, 117, 116, 209,
  102, 0, 129, 6, 251, 105, 231, 237, 25, 66, 138, 50, 25, 124, 61, 67,
  24, 138, 18, 43, 243, 82, 114, 24, 82, 82, 139, 147, 25, 138, 82, 83,
  114, 19, 75, 24, 194, 130, 66, 130, 93, 32, 74, 247, 67, 48, 68, 27,
  130, 70, 23, 67, 151, 103, 96, 240, 13, 9, 242, 225, 7, 210, 34, 12,
  12, 255, 129, 200, 215, 53, 216, 67, 136, 1, 204, 55, 96, 96, 96, 100,
  96, 98, 240, 247, 117, 49, 6, 0, 84, 165, 27, 100]
writeFile(tmpDir / "tri_zlib.m3d", cast[string](m3dZlibBytes))
let m3dZlibModel = LoadModel(tmpDir / "tri_zlib.m3d")
check(m3dZlibModel.meshes.len == 1 and
      m3dZlibModel.meshes[0].triangleCount == 1 and
      m3dZlibModel.materials[1].maps[MATERIAL_MAP_DIFFUSE.ord].color.r ==
        255, "M3D zlib-compressed (own inflate)")

echo "== GPU =="
InitWindow(800, 450, "rayndl models test")
if not IsWindowReady():
  echo "  SKIP: no GPU/Vulkan driver; pixel checks not run."
  echo fmt"result: {checks - failures}/{checks} checks (CPU only)"
  quit(if failures == 0: 0 else: 1)

proc pixelAt(img: Image, x, y: int): Color =
  let sx = x * img.width div 800
  let sy = y * img.height div 450
  let i = (sy * img.width + sx) * 4
  Color(r: img.data[i], g: img.data[i + 1], b: img.data[i + 2],
        a: img.data[i + 3])

var camera = Camera3D(position: vec3(0, 0, 8), target: vec3(0, 0, 0),
                      up: vec3(0, 1, 0), fovy: 45,
                      projection: CAMERA_PERSPECTIVE.ord)

# Red cube model in the center.
var cubeModel = LoadModelFromMesh(GenMeshCube(2, 2, 2))
cubeModel.materials[0].maps[MATERIAL_MAP_DIFFUSE.ord].color = RED
check(IsModelValid(cubeModel), "IsModelValid cube model")
for frame in 0 ..< 3:
  BeginDrawing()
  ClearBackground(RAYWHITE)
  BeginMode3D(camera)
  DrawModel(cubeModel, vec3(0, 0, 0), 1, WHITE)
  DrawBoundingBox(GetModelBoundingBox(cubeModel), BLACK)
  EndMode3D()
  EndDrawing()
var img = LoadImageFromScreen()
var center = pixelAt(img, 400, 225)
check(center.r.int > 100 and center.g.int < 100 and center.b.int < 100,
      "DrawModel red cube center: " & $center)

# GLB green quad (bind pose) + wires.
UpdateModelAnimation(glbModel, LoadModelAnimations(
  tmpDir / "quad.glb")[0], 0)
for frame in 0 ..< 3:
  BeginDrawing()
  ClearBackground(RAYWHITE)
  BeginMode3D(camera)
  DrawModelEx(glbModel, vec3(0, 0, 0), vec3(0, 1, 0), 0,
              vec3(2, 2, 2), WHITE)
  DrawModelWires(glbModel, vec3(0, 0, 0), 2, BLACK)
  EndMode3D()
  EndDrawing()
img = LoadImageFromScreen()
center = pixelAt(img, 400, 225)
check(center.g.int > 80 and center.r.int < 120,
      "DrawModel GLB green quad center: " & $center)

# Capsule + billboard + instanced cubes.
var greenImg = GenImageColor(32, 32, GREEN)
var greenTex = LoadTextureFromImage(greenImg)
UnloadImage(greenImg)
for frame in 0 ..< 3:
  BeginDrawing()
  ClearBackground(RAYWHITE)
  BeginMode3D(camera)
  DrawCapsule(vec3(-2.5, -1, 0), vec3(-2.5, 1, 0), 0.5, 12, 6, RED)
  DrawCapsuleWires(vec3(2.5, -1, 0), vec3(2.5, 1, 0), 0.5, 8, 4, BLUE)
  DrawBillboard(camera, greenTex, vec3(0, 0, 0), 2, WHITE)
  DrawCylinderWiresEx(vec3(-2.5, -2, 0), vec3(-2.5, -1.2, 0),
                      0.4, 0.4, 10, DARKGRAY)
  EndMode3D()
  EndDrawing()
img = LoadImageFromScreen()
center = pixelAt(img, 400, 225)
check(center.g.int > 150 and center.r.int < 80,
      "DrawBillboard green center: " & $center)
let capsulePixel = pixelAt(img, 400 - 190, 225)
check(capsulePixel.r.int > 80 and capsulePixel.g.int < 110,
      "DrawCapsule red left: " & $capsulePixel)

var blueMat = LoadMaterialDefault()
blueMat.maps[MATERIAL_MAP_DIFFUSE.ord].color = BLUE
let transforms = [
  Matrix(m0: 1, m5: 1, m10: 1, m12: -2, m15: 1),
  Matrix(m0: 1, m5: 1, m10: 1, m12: 2, m15: 1)]
for frame in 0 ..< 3:
  BeginDrawing()
  ClearBackground(RAYWHITE)
  BeginMode3D(camera)
  DrawMeshInstanced(GenMeshCube(1.5, 1.5, 1.5), blueMat, transforms)
  DrawMesh(GenMeshSphere(0.7, 12, 16), blueMat,
           Matrix(m0: 1, m5: 1, m10: 1, m13: 1.8, m15: 1))
  EndMode3D()
  EndDrawing()
img = LoadImageFromScreen()
let leftCube = pixelAt(img, 400 - 150, 225)
let rightCube = pixelAt(img, 400 + 150, 225)
check(leftCube.b.int > 80 and rightCube.b.int > 80,
      "DrawMeshInstanced two blue cubes: " & $leftCube & " " & $rightCube)

UnloadTexture(greenTex)
UnloadModel(cubeModel)
CloseWindow()
echo fmt"result: {checks - failures}/{checks} checks passed"
quit(if failures == 0: 0 else: 1)
