## models.nim — 3D models, meshes, materials, animations and 3D
## collisions, with the raylib 5.5 API (module: models).
##
## Rendering model: rayndl's batch carries clip position + color + uv
## (no normals in the shader), so meshes are lit on the CPU, per
## vertex: `ambient + diffuse * max(dot(normal, lightDir), 0)` with a
## fixed light direction (0.35, 0.85, 0.4) normalized, ambient 0.45,
## diffuse 0.55. The result multiplies material diffuse color, vertex
## color (if any), the DrawModel tint and the diffuse texture. This
## gives raylib-like solid shading without custom shaders. When a
## material carries a custom shader (Material.shaderId, raylib's
## material.shader), DrawMesh/DrawModel/DrawMeshInstanced activate
## it instead: material maps bind to its samplers by name
## (texture0/albedoMap/diffuseMap = diffuse, texture1/mraMap =
## metalness, normalMap, emissiveMap, ...; an unnamed map claims
## the first free sampler slot), the vertex attributes
## (vertexPosition/Normal/Tangent/TexCoord2/BoneIds/BoneWeights/
## instanceTransform) and the auto uniforms (mvp, matModel,
## matNormal, matView, matProjection, colDiffuse, boneMatrices)
## are fed per draw, and CPU lighting is skipped. A
## BeginShaderMode shader takes precedence over the material
## shader, as in raylib.
##
## Differences from raylib's C structs, by design:
## - Mesh arrays are `seq[...]` (vertices/texcoords/normals/... are
##   flat float32 arrays with the same layout as raylib).
## - Mesh.indices is seq[uint32] (raylib: unsigned short), so meshes
##   with more than 65535 vertices work.
## - Material has `shaderId: int` instead of a Shader object (the
##   Shader type belongs to another module; 0 = default shader) and
##   `maps: seq[MaterialMap]` of MAX_MATERIAL_MAPS entries.
## - BoneInfo.name / ModelAnimation.name are Nim strings.
## - UploadMesh(dynamic=false) creates persistent GPU buffers in a
##   slim indexed format (32-byte StaticVert: float3 position,
##   snorm8x4 packed normal, float2 uv, unorm8x4 color, padding;
##   plus a uint16 index buffer, uint32 above 65536 vertices):
##   DrawMesh/DrawModel with the default material then draw
##   indexed straight from them with an MVP uniform, no per-frame
##   CPU expansion or upload. Indexed meshes keep their vertices
##   as-is; unindexed meshes are deduplicated by exact packed
##   vertex at upload time (one-time CPU cost) instead of getting
##   sequential indices, which shrinks soup-style meshes a lot.
##   Missing colors default to white, missing uvs to (0,0),
##   missing/zero normals to the CPU path's shading (ambient only
##   for a zero normal). Triangles with out-of-range indices are
##   dropped whole on this path. GenMesh*/LoadModel/
##   LoadModelFromMesh upload automatically, as in raylib.
##   Custom/material shaders (BeginShaderMode or material
##   shaderId) draw from the same buffers: the
##   basic layout when the shader only inputs position/normal/
##   uv/color, otherwise a full 48-byte layout (StaticVertFull:
##   plus snorm8x4 tangent, float2 uv2, unorm8x4 bone ids/
##   weights) uploaded lazily on the first draw that needs it.
##   See customshaders.nim for the static shader variants and
##   which shaders qualify. DrawMeshInstanced is one indexed
##   instanced draw call from the same buffers, uploading only
##   the instance data (80 bytes each: transform + tint) as instanceTransform
##   attributes. Animated meshes skin on the GPU from the full
##   layout: the default material, fragment-only shaders and
##   attached-variant shaders use internal skinning (boneMatrices
##   uniform array, 128 bones max, pushed per draw), custom
##   shaders declaring
##   boneMatrices skin themselves with the auto-fed matrices;
##   UpdateModelAnimation therefore only computes bone matrices
##   and animVertices/animNormals are CPU-deformed on demand by
##   library readers (CPU fallback draws, wires/points,
##   GetRayCollisionMesh) — reading them directly after
##   UpdateModelAnimation may return the previous pose.
##   Wires/points, VR, dynamic=true, non-qualifying shaders and
##   animated meshes beyond the bone capacity keep the CPU batch
##   path (full 192-byte Vert with every raylib attribute, CPU
##   skinning). Bone weights pack in 1/255 steps on the GPU path.
##   Drawing also works without UploadMesh (CPU path). Editing
##   the CPU arrays after UploadMesh does not change what is
##   drawn until UpdateMeshBuffer, which repacks and re-uploads
##   both layouts (the full one only if it was already uploaded);
##   bone ids/weights assigned after the full layout was uploaded
##   likewise need UpdateMeshBuffer to take effect on the GPU.
##
## File formats (own parsers, no external libraries): OBJ (+MTL),
## glTF 2.0 / GLB (JSON + binary buffers, skins and animations),
## IQM (Inter-Quake Model v2), VOX (MagicaVoxel, incl. scene graph)
## and M3D (Model3D ASCII and binary, incl. zlib-compressed).

import std/[base64, json, math, os, sequtils, strformat, strutils, tables]
import ./types
import ./backend
import ./culling
import ./images
import ./textures

# ------------------------------------------------------------------- types
const MAX_MATERIAL_MAPS* = 12
const MAX_MESH_VERTEX_BUFFERS* = 9

type MaterialMapIndex* = enum
  MATERIAL_MAP_ALBEDO = 0
  MATERIAL_MAP_METALNESS = 1
  MATERIAL_MAP_NORMAL = 2
  MATERIAL_MAP_ROUGHNESS = 3
  MATERIAL_MAP_OCCLUSION = 4
  MATERIAL_MAP_EMISSION = 5
  MATERIAL_MAP_HEIGHT = 6
  MATERIAL_MAP_CUBEMAP = 7
  MATERIAL_MAP_IRRADIANCE = 8
  MATERIAL_MAP_PREFILTER = 9
  MATERIAL_MAP_BRDF = 10

const MATERIAL_MAP_DIFFUSE* = MATERIAL_MAP_ALBEDO
const MATERIAL_MAP_SPECULAR* = MATERIAL_MAP_METALNESS

type
  Mesh* = object
    vertexCount*: int
    triangleCount*: int
    vertices*: seq[float32]    ## XYZ per vertex
    texcoords*: seq[float32]   ## UV per vertex
    texcoords2*: seq[float32]  ## second UV set
    normals*: seq[float32]     ## XYZ per vertex
    tangents*: seq[float32]    ## XYZW per vertex
    colors*: seq[uint8]        ## RGBA per vertex
    indices*: seq[uint32]      ## triangle indices (empty = unindexed)
    animVertices*: seq[float32]
    animNormals*: seq[float32]
    boneIds*: seq[uint8]       ## 4 per vertex
    boneWeights*: seq[float32] ## 4 per vertex
    boneMatrices*: seq[Matrix]
    boneCount*: int
    vaoId*: uint32
    vboId*: seq[uint32]
    internalDynamic*: bool
    internalSphere*: BoundingSphere ## cached bind-pose bounding
                        ## sphere for frustum culling (radius -1 =
                        ## unknown, never culled); populated by
                        ## UploadMesh, recomputed by
                        ## UpdateMeshBuffer index 0, reset by
                        ## UnloadMesh. Copies share the vaoId-keyed
                        ## cache below, so updates apply to all.
    internalSphereCached*: bool ## internalSphere is populated
                        ## (a zero-initialized Mesh has radius 0,
                        ## which must not read as a valid sphere)
    internalColorsOpaque*: bool ## vertex-color alpha proven 1
                        ## (or no colors); cached at UploadMesh /
                        ## UpdateMeshBuffer index 3 for
                        ## FLAG_OPAQUE_NO_BLEND_HINT
    internalAnimDirty*: bool ## boneMatrices changed since
                        ## animVertices/animNormals were deformed
                        ## (see UpdateModelAnimation)

  MaterialMap* = object
    texture*: Texture2D
    color*: Color
    value*: float32

  Material* = object
    shaderId*: int ## 0 = default shader (see module doc)
    maps*: seq[MaterialMap] ## MAX_MATERIAL_MAPS entries
    params*: array[4, float32]

  Transform* = object
    translation*: Vector3
    rotation*: Quaternion
    scale*: Vector3

  BoneInfo* = object
    name*: string
    parent*: int

  Model* = object
    transform*: Matrix
    meshCount*: int
    materialCount*: int
    meshes*: seq[Mesh]
    materials*: seq[Material]
    meshMaterial*: seq[int]
    boneCount*: int
    bones*: seq[BoneInfo]
    bindPose*: seq[Transform] ## global (model-space) bone transforms

  ModelAnimation* = object
    boneCount*: int
    frameCount*: int
    bones*: seq[BoneInfo]
    framePoses*: seq[seq[Transform]] ## [frame][bone], global transforms
    name*: string

# ------------------------------------------------------------ matrix math
# Internal helpers (raymath equivalents live in their own module).
proc matIdentity(): Matrix =
  Matrix(m0: 1, m5: 1, m10: 1, m15: 1)

proc matFromArray(a: array[16, float32]): Matrix =
  ## Column-major array (glTF / backend Mat4 layout) to Matrix.
  Matrix(m0: a[0], m1: a[1], m2: a[2], m3: a[3],
         m4: a[4], m5: a[5], m6: a[6], m7: a[7],
         m8: a[8], m9: a[9], m10: a[10], m11: a[11],
         m12: a[12], m13: a[13], m14: a[14], m15: a[15])

proc matToArray(m: Matrix): array[16, float32] =
  [m.m0, m.m1, m.m2, m.m3, m.m4, m.m5, m.m6, m.m7,
   m.m8, m.m9, m.m10, m.m11, m.m12, m.m13, m.m14, m.m15]

proc matMul(a, b: Matrix): Matrix =
  ## a * b (apply b first, then a), column-major like raymath.
  matFromArray(mulMat(matToArray(a), matToArray(b)))

proc matTranslate(x, y, z: float32): Matrix =
  result = matIdentity()
  result.m12 = x; result.m13 = y; result.m14 = z

proc matScale(x, y, z: float32): Matrix =
  Matrix(m0: x, m5: y, m10: z, m15: 1)

proc matRotateAxis(axis: Vector3, angleDeg: float32): Matrix =
  let a = normalize(axis)
  let t = angleDeg * DEG2RAD
  let c = cos(t); let s = sin(t); let ic = 1 - c
  result = matIdentity()
  result.m0 = c + a.x * a.x * ic
  result.m1 = a.y * a.x * ic + a.z * s
  result.m2 = a.z * a.x * ic - a.y * s
  result.m4 = a.x * a.y * ic - a.z * s
  result.m5 = c + a.y * a.y * ic
  result.m6 = a.z * a.y * ic + a.x * s
  result.m8 = a.x * a.z * ic + a.y * s
  result.m9 = a.y * a.z * ic - a.x * s
  result.m10 = c + a.z * a.z * ic

proc quatNormalize(q: Quaternion): Quaternion =
  let l = sqrt(q.x * q.x + q.y * q.y + q.z * q.z + q.w * q.w)
  if l < 1e-9: vec4(0, 0, 0, 1)
  else: vec4(q.x / l, q.y / l, q.z / l, q.w / l)

proc quatMul(a, b: Quaternion): Quaternion =
  ## Apply b first, then a (raymath QuaternionMultiply order).
  vec4(a.w * b.x + a.x * b.w + a.y * b.z - a.z * b.y,
       a.w * b.y - a.x * b.z + a.y * b.w + a.z * b.x,
       a.w * b.z + a.x * b.y - a.y * b.x + a.z * b.w,
       a.w * b.w - a.x * b.x - a.y * b.y - a.z * b.z)

proc quatRotate(q: Quaternion, v: Vector3): Vector3 =
  let u = vec3(q.x, q.y, q.z)
  v + cross(u, cross(u, v) + v * q.w) * 2.0'f32

proc quatToMatrix(qIn: Quaternion): Matrix =
  let q = quatNormalize(qIn)
  let (x, y, z, w) = (q.x, q.y, q.z, q.w)
  result = matIdentity()
  result.m0 = 1 - 2 * (y * y + z * z)
  result.m1 = 2 * (x * y + z * w)
  result.m2 = 2 * (x * z - y * w)
  result.m4 = 2 * (x * y - z * w)
  result.m5 = 1 - 2 * (x * x + z * z)
  result.m6 = 2 * (y * z + x * w)
  result.m8 = 2 * (x * z + y * w)
  result.m9 = 2 * (y * z - x * w)
  result.m10 = 1 - 2 * (x * x + y * y)

proc matToQuat(m: Matrix): Quaternion =
  ## Rotation part of m (assumed orthonormal-ish) to quaternion.
  let trace = m.m0 + m.m5 + m.m10
  if trace > 0:
    let s = sqrt(trace + 1) * 2
    vec4((m.m6 - m.m9) / s, (m.m8 - m.m2) / s, (m.m1 - m.m4) / s, s / 4)
  elif m.m0 > m.m5 and m.m0 > m.m10:
    let s = sqrt(1 + m.m0 - m.m5 - m.m10) * 2
    vec4(s / 4, (m.m4 + m.m1) / s, (m.m8 + m.m2) / s, (m.m6 - m.m9) / s)
  elif m.m5 > m.m10:
    let s = sqrt(1 + m.m5 - m.m0 - m.m10) * 2
    vec4((m.m4 + m.m1) / s, s / 4, (m.m9 + m.m6) / s, (m.m8 - m.m2) / s)
  else:
    let s = sqrt(1 + m.m10 - m.m0 - m.m5) * 2
    vec4((m.m8 + m.m2) / s, (m.m9 + m.m6) / s, s / 4, (m.m1 - m.m4) / s)

proc matDecompose(m: Matrix): Transform =
  ## Translation / rotation / scale of an affine matrix.
  result.translation = vec3(m.m12, m.m13, m.m14)
  let sx = vec3(m.m0, m.m1, m.m2).length
  let sy = vec3(m.m4, m.m5, m.m6).length
  let sz = vec3(m.m8, m.m9, m.m10).length
  result.scale = vec3(sx, sy, sz)
  var rot = m
  if sx > 1e-9:
    rot.m0 /= sx; rot.m1 /= sx; rot.m2 /= sx
  if sy > 1e-9:
    rot.m4 /= sy; rot.m5 /= sy; rot.m6 /= sy
  if sz > 1e-9:
    rot.m8 /= sz; rot.m9 /= sz; rot.m10 /= sz
  # Negative determinant: fold the sign into the X scale.
  let det = m.m0 * (m.m5 * m.m10 - m.m6 * m.m9) -
            m.m4 * (m.m1 * m.m10 - m.m2 * m.m9) +
            m.m8 * (m.m1 * m.m6 - m.m2 * m.m5)
  if det < 0:
    result.scale.x = -sx
    rot.m0 = -rot.m0; rot.m1 = -rot.m1; rot.m2 = -rot.m2
  result.rotation = quatNormalize(matToQuat(rot))

proc transformToMatrix(t: Transform): Matrix =
  matMul(matTranslate(t.translation.x, t.translation.y, t.translation.z),
         matMul(quatToMatrix(t.rotation),
                matScale(t.scale.x, t.scale.y, t.scale.z)))

proc matInvert(m: Matrix): Matrix =
  ## General 4x4 inverse (Gauss-Jordan with partial pivoting);
  ## identity if singular.
  var a: array[4, array[8, float64]]
  let src = matToArray(m) # column-major: src[col*4+row]
  for row in 0 ..< 4:
    for col in 0 ..< 4:
      a[row][col] = src[col * 4 + row].float64
    a[row][4 + row] = 1
  for col in 0 ..< 4:
    var pivot = col
    for row in col + 1 ..< 4:
      if abs(a[row][col]) > abs(a[pivot][col]):
        pivot = row
    if abs(a[pivot][col]) < 1e-12:
      return matIdentity()
    if pivot != col:
      swap(a[pivot], a[col])
    let invPivot = 1.0 / a[col][col]
    for j in 0 ..< 8:
      a[col][j] *= invPivot
    for row in 0 ..< 4:
      if row != col and a[row][col] != 0:
        let factor = a[row][col]
        for j in 0 ..< 8:
          a[row][j] -= factor * a[col][j]
  var inv: array[16, float32]
  for row in 0 ..< 4:
    for col in 0 ..< 4:
      inv[col * 4 + row] = a[row][4 + col].float32
  matFromArray(inv)

proc xformPoint(m: Matrix, p: Vector3): Vector3 =
  vec3(m.m0 * p.x + m.m4 * p.y + m.m8 * p.z + m.m12,
       m.m1 * p.x + m.m5 * p.y + m.m9 * p.z + m.m13,
       m.m2 * p.x + m.m6 * p.y + m.m10 * p.z + m.m14)

proc xformNormal(m: Matrix, n: Vector3): Vector3 =
  ## Upper 3x3 only; normalized by the caller. Exact for rotation and
  ## uniform scale, a good approximation otherwise.
  vec3(m.m0 * n.x + m.m4 * n.y + m.m8 * n.z,
       m.m1 * n.x + m.m5 * n.y + m.m9 * n.z,
       m.m2 * n.x + m.m6 * n.y + m.m10 * n.z)

proc buildPoseFromParents(bones: seq[BoneInfo],
                          pose: var seq[Transform]) =
  ## Local TRS -> global TRS, in place (raylib
  ## BuildPoseFromParentJoints). Bones are NOT assumed ordered
  ## parent-before-child: glTF skin joint lists routinely put a
  ## child before its parent (robot.glb starts 42, 0, 38, ...), so
  ## resolve in passes until every bone's parent is done; a cycle
  ## degrades to treating the cyclic bones as roots instead of
  ## looping forever.
  let n = min(bones.len, pose.len)
  var done = newSeq[bool](n)
  var remaining = n
  while remaining > 0:
    var progressed = false
    for i in 0 ..< n:
      if done[i]: continue
      let parent = bones[i].parent
      if parent >= 0 and parent < n and parent != i and
         not done[parent]:
        continue
      if parent >= 0 and parent < n and parent != i:
        let p = pose[parent]
        pose[i].rotation = quatNormalize(quatMul(p.rotation,
                                                 pose[i].rotation))
        pose[i].translation = quatRotate(p.rotation,
            vec3(pose[i].translation.x * p.scale.x,
                 pose[i].translation.y * p.scale.y,
                 pose[i].translation.z * p.scale.z)) + p.translation
        pose[i].scale = vec3(pose[i].scale.x * p.scale.x,
                             pose[i].scale.y * p.scale.y,
                             pose[i].scale.z * p.scale.z)
      done[i] = true
      dec remaining
      progressed = true
    if not progressed:
      # Parent cycle: leave the rest as local transforms.
      break

# ------------------------------------------------------------- mesh core
var nextMeshId: uint32 = 1

proc packStaticVert(mesh: Mesh, i: int): StaticVert =
  ## One slim static vertex (see StaticVert in backend.nim).
  ## Defaults match the old expanded path: white without colors,
  ## (0,0) without uvs, +Y without normals. A present but
  ## zero-length normal packs as (0,0,0) and the static shader
  ## shades it ambient-only, like the CPU path. Normals are
  ## normalized before packing (the shader re-normalizes after
  ## the model transform, so only direction is stored, in snorm8
  ## steps of 1/127).
  if mesh.vertices.len >= mesh.vertexCount * 3:
    result.x = mesh.vertices[i * 3]
    result.y = mesh.vertices[i * 3 + 1]
    result.z = mesh.vertices[i * 3 + 2]
  var n = vec3(0, 1, 0)
  if mesh.normals.len >= mesh.vertexCount * 3:
    n = normalize(vec3(mesh.normals[i * 3], mesh.normals[i * 3 + 1],
                       mesh.normals[i * 3 + 2]))
  result.nx = int8(round(clamp(n.x, -1, 1) * 127))
  result.ny = int8(round(clamp(n.y, -1, 1) * 127))
  result.nz = int8(round(clamp(n.z, -1, 1) * 127))
  if mesh.texcoords.len >= mesh.vertexCount * 2:
    result.u = mesh.texcoords[i * 2]
    result.v = mesh.texcoords[i * 2 + 1]
  if mesh.colors.len >= mesh.vertexCount * 4:
    result.r = mesh.colors[i * 4]
    result.g = mesh.colors[i * 4 + 1]
    result.b = mesh.colors[i * 4 + 2]
    result.a = mesh.colors[i * 4 + 3]
  else:
    result.r = 255; result.g = 255; result.b = 255; result.a = 255

proc packStaticVertFull(mesh: Mesh, i: int): StaticVertFull =
  ## One full static vertex (see StaticVertFull in backend.nim):
  ## the basic fields plus tangent/uv2/bone ids/weights, with the
  ## CPU path's defaults (tangent +X w=1, uv2 (0,0), bone ids 0,
  ## bone weights (1,0,0,0)). Tangent xyz is normalized before
  ## packing (snorm8); w keeps only its sign. Bone weights pack
  ## in 1/255 steps; bone ids are exact (unorm8, unscaled by the
  ## static shader variant).
  let basic = packStaticVert(mesh, i)
  result.x = basic.x; result.y = basic.y; result.z = basic.z
  result.nx = basic.nx; result.ny = basic.ny
  result.nz = basic.nz; result.nw = basic.nw
  result.u = basic.u; result.v = basic.v
  result.r = basic.r; result.g = basic.g
  result.b = basic.b; result.a = basic.a
  var tan = vec4(1, 0, 0, 1)
  if mesh.tangents.len >= mesh.vertexCount * 4:
    let t = vec4(mesh.tangents[i * 4], mesh.tangents[i * 4 + 1],
                 mesh.tangents[i * 4 + 2], mesh.tangents[i * 4 + 3])
    let xyz = normalize(vec3(t.x, t.y, t.z))
    tan = vec4(xyz.x, xyz.y, xyz.z, if t.w < 0: -1.0'f32 else: 1.0'f32)
  result.tx = int8(round(clamp(tan.x, -1, 1) * 127))
  result.ty = int8(round(clamp(tan.y, -1, 1) * 127))
  result.tz = int8(round(clamp(tan.z, -1, 1) * 127))
  result.tw = int8(round(clamp(tan.w, -1, 1) * 127))
  if mesh.texcoords2.len >= mesh.vertexCount * 2:
    result.u2 = mesh.texcoords2[i * 2]
    result.v2 = mesh.texcoords2[i * 2 + 1]
  if mesh.boneIds.len >= mesh.vertexCount * 4:
    result.bix = mesh.boneIds[i * 4]
    result.biy = mesh.boneIds[i * 4 + 1]
    result.biz = mesh.boneIds[i * 4 + 2]
    result.biw = mesh.boneIds[i * 4 + 3]
  if mesh.boneWeights.len >= mesh.vertexCount * 4:
    result.bwx = uint8(round(clamp(mesh.boneWeights[i * 4], 0, 1) * 255))
    result.bwy = uint8(round(clamp(mesh.boneWeights[i * 4 + 1], 0, 1) * 255))
    result.bwz = uint8(round(clamp(mesh.boneWeights[i * 4 + 2], 0, 1) * 255))
    result.bww = uint8(round(clamp(mesh.boneWeights[i * 4 + 3], 0, 1) * 255))
  else:
    result.bwx = 255

type PackedStaticMesh[T] = object
  verts: seq[T]
  indices16: seq[uint16] ## exactly one of indices16/indices32
  indices32: seq[uint32] ## is filled (by final vertex count)

proc packStaticMesh[T](mesh: Mesh,
                       pack: proc(mesh: Mesh, i: int): T):
    PackedStaticMesh[T] =
  ## Slim indexed form of a mesh for the static GPU buffers.
  ## Indexed meshes keep vertex order; unindexed meshes are
  ## deduplicated by exact packed vertex bits, so triangle soup
  ## sharing corners collapses (the full layout dedups on all
  ## attributes, so it can keep more vertices than the basic).
  ## Triangles with any out-of-range index are dropped whole.
  var indices = newSeqOfCap[uint32](mesh.triangleCount * 3)
  if mesh.indices.len >= mesh.triangleCount * 3 and
     mesh.triangleCount > 0:
    result.verts = newSeq[T](mesh.vertexCount)
    for i in 0 ..< mesh.vertexCount:
      result.verts[i] = pack(mesh, i)
    for t in 0 ..< mesh.triangleCount:
      let a = mesh.indices[t * 3]
      let b = mesh.indices[t * 3 + 1]
      let c = mesh.indices[t * 3 + 2]
      if a.int < mesh.vertexCount and b.int < mesh.vertexCount and
         c.int < mesh.vertexCount:
        indices.add a; indices.add b; indices.add c
  else:
    var seen = initTable[string, uint32]()
    result.verts = newSeqOfCap[T](mesh.triangleCount * 3)
    for t in 0 ..< mesh.triangleCount:
      var tri: array[3, uint32]
      var ok = true
      for k in 0 ..< 3:
        let i = t * 3 + k
        if i >= mesh.vertexCount:
          ok = false; break
        let v = pack(mesh, i)
        # Exact-bits key over the whole packed vertex (the basic
        # layout's 4 pad bytes are zero).
        var key = newString(sizeof(T))
        copyMem(addr key[0], unsafeAddr v, sizeof(T))
        if key in seen:
          tri[k] = seen[key]
        else:
          tri[k] = result.verts.len.uint32
          seen[key] = tri[k]
          result.verts.add v
      if ok:
        indices.add tri[0]; indices.add tri[1]; indices.add tri[2]
  if result.verts.len <= 65536:
    result.indices16 = newSeq[uint16](indices.len)
    for i, idx in indices:
      result.indices16[i] = idx.uint16
  else:
    result.indices32 = indices

proc uploadPackedStatic(mesh: Mesh): bool =
  if not ready: return false # packed lazily at first draw instead
  let packed = packStaticMesh(mesh, packStaticVert)
  if packed.indices16.len > 0:
    uploadStaticMesh(mesh.vaoId, packed.verts,
                     unsafeAddr packed.indices16[0],
                     packed.indices16.len, false)
  elif packed.indices32.len > 0:
    uploadStaticMesh(mesh.vaoId, packed.verts,
                     unsafeAddr packed.indices32[0],
                     packed.indices32.len, true)
  else:
    false

proc uploadStaticIfNeeded(mesh: Mesh) =
  ## Create the GPU buffers on first use when UploadMesh ran
  ## before InitWindow (device not up yet).
  if mesh.vaoId > 0 and not mesh.internalDynamic and
     staticMeshBuffer(mesh.vaoId).buf == nil and ready:
    discard uploadPackedStatic(mesh)

proc uploadPackedStaticFull(mesh: Mesh): bool =
  if not ready: return false
  let packed = packStaticMesh(mesh, packStaticVertFull)
  if packed.indices16.len > 0:
    uploadStaticMeshFull(mesh.vaoId, packed.verts,
                         unsafeAddr packed.indices16[0],
                         packed.indices16.len, false)
  elif packed.indices32.len > 0:
    uploadStaticMeshFull(mesh.vaoId, packed.verts,
                         unsafeAddr packed.indices32[0],
                         packed.indices32.len, true)
  else:
    false

proc uploadStaticFullIfNeeded(mesh: Mesh) =
  ## Create the full-layout buffers on first use (custom shader
  ## inputting tangent/uv2/bone data).
  if mesh.vaoId > 0 and not mesh.internalDynamic and
     staticMeshBuffer(mesh.vaoId).fullBuf == nil and ready:
    discard uploadPackedStaticFull(mesh)

# Per-vaoId cache of the culling sphere + vertex-color opacity.
# Mesh copies share the vaoId (and the static GPU buffers), so the
# cache lives here keyed by vaoId, like backend's staticBuffers:
# UpdateMeshBuffer through one copy then applies to every copy.
type MeshCacheEntry = object
  sphere: BoundingSphere
  colorsOpaque: bool
var meshCache: Table[uint32, MeshCacheEntry]

proc computeMeshCache(mesh: Mesh): MeshCacheEntry =
  result.sphere = if mesh.vertices.len >= 3:
      boundingSphereFromVertices(
        mesh.vertices[0 ..< min(mesh.vertices.len,
                                max(mesh.vertexCount, 0) * 3)])
    else:
      unknownSphere()
  result.colorsOpaque = mesh.colors.len == 0 or
    (mesh.vertexCount > 0 and
     mesh.colors.len >= mesh.vertexCount * 4 and
     (block:
        var ok = true
        for i in 0 ..< mesh.vertexCount:
          if mesh.colors[i * 4 + 3] != 255:
            ok = false
            break
        ok))

proc refreshMeshCache(mesh: var Mesh) =
  let entry = computeMeshCache(mesh)
  mesh.internalSphere = entry.sphere
  mesh.internalSphereCached = true
  mesh.internalColorsOpaque = entry.colorsOpaque
  if mesh.vaoId > 0:
    meshCache[mesh.vaoId] = entry

proc meshCacheEntry(mesh: Mesh): MeshCacheEntry =
  ## Cached entry for a draw: vaoId table first (copies), then the
  ## fields on the Mesh itself, else unknown/not-opaque.
  if mesh.vaoId > 0 and mesh.vaoId in meshCache:
    return meshCache[mesh.vaoId]
  if mesh.internalSphereCached:
    return MeshCacheEntry(sphere: mesh.internalSphere,
                          colorsOpaque: mesh.internalColorsOpaque)
  MeshCacheEntry(sphere: unknownSphere(), colorsOpaque: false)

proc UploadMesh*(mesh: var Mesh, dynamic: bool) =
  ## Upload the mesh to the GPU (see module doc). dynamic=false
  ## creates the persistent slim indexed static buffers; dynamic=true
  ## keeps the CPU batch path. Assigns vaoId/vboId as in raylib.
  if mesh.vaoId > 0:
    logMsg(fmt"VAO: [ID {mesh.vaoId}] Trying to re-load an already loaded mesh")
    return
  mesh.internalDynamic = dynamic
  mesh.vaoId = nextMeshId
  inc nextMeshId
  # So rlEnableVertexArray(mesh.vaoId) recognizes it, as in raylib
  # where the mesh VAO is a real GL vertex array (lightmap example
  # binds it to add a texcoords2 attribute buffer).
  registerVaoId(mesh.vaoId)
  mesh.vboId = newSeq[uint32](MAX_MESH_VERTEX_BUFFERS)
  # Buffer slots follow raylib's shader attribute locations:
  # 0 position, 1 texcoord, 2 normal, 3 color, 4 tangent,
  # 5 texcoord2, 6 indices, 7 boneIds, 8 boneWeights.
  let present = [mesh.vertices.len > 0, mesh.texcoords.len > 0,
                 mesh.normals.len > 0, mesh.colors.len > 0,
                 mesh.tangents.len > 0, mesh.texcoords2.len > 0,
                 mesh.indices.len > 0, mesh.boneIds.len > 0,
                 mesh.boneWeights.len > 0]
  for i in 0 ..< MAX_MESH_VERTEX_BUFFERS:
    if present[i]:
      mesh.vboId[i] = nextMeshId
      inc nextMeshId
  refreshMeshCache(mesh)
  if not dynamic:
    discard uploadPackedStatic(mesh)

proc UnloadMesh*(mesh: var Mesh) =
  ## Release mesh data. (var parameter: Nim seqs copy on assignment,
  ## unlike raylib's raw pointers, so unloading must mutate in place.)
  mesh.vertices.setLen(0); mesh.texcoords.setLen(0)
  mesh.texcoords2.setLen(0); mesh.normals.setLen(0)
  mesh.tangents.setLen(0); mesh.colors.setLen(0)
  mesh.indices.setLen(0); mesh.animVertices.setLen(0)
  mesh.animNormals.setLen(0); mesh.boneIds.setLen(0)
  mesh.boneWeights.setLen(0); mesh.boneMatrices.setLen(0)
  mesh.internalAnimDirty = false
  mesh.internalSphere = unknownSphere()
  mesh.internalSphereCached = false
  mesh.internalColorsOpaque = false
  if mesh.vaoId > 0:
    meshCache.del(mesh.vaoId)
  mesh.vboId.setLen(0)
  mesh.vertexCount = 0
  mesh.triangleCount = 0
  releaseStaticMesh(mesh.vaoId)
  unregisterVaoId(mesh.vaoId)
  mesh.vaoId = 0

proc meshVertex(mesh: Mesh, i: int, animated: bool): Vector3 =
  let src = if animated and mesh.animVertices.len >= (i + 1) * 3:
              mesh.animVertices else: mesh.vertices
  vec3(src[i * 3], src[i * 3 + 1], src[i * 3 + 2])

proc GetMeshBoundingBox*(mesh: Mesh): BoundingBox =
  ## Compute mesh bounding box limits (bind pose vertices).
  if mesh.vertexCount == 0 or mesh.vertices.len < 3:
    return BoundingBox()
  result.min = meshVertex(mesh, 0, false)
  result.max = result.min
  for i in 1 ..< mesh.vertexCount:
    let v = meshVertex(mesh, i, false)
    result.min = vec3(min(result.min.x, v.x), min(result.min.y, v.y),
                      min(result.min.z, v.z))
    result.max = vec3(max(result.max.x, v.x), max(result.max.y, v.y),
                      max(result.max.z, v.z))

proc computeNormals(mesh: var Mesh) =
  ## Smooth-ish normals from faces (accumulated, then normalized).
  mesh.normals = newSeq[float32](mesh.vertexCount * 3)
  proc triIndex(mesh: Mesh, t, k: int): int =
    if mesh.indices.len > 0: mesh.indices[t * 3 + k].int
    else: t * 3 + k
  for t in 0 ..< mesh.triangleCount:
    let ia = triIndex(mesh, t, 0)
    let ib = triIndex(mesh, t, 1)
    let ic = triIndex(mesh, t, 2)
    if ia >= mesh.vertexCount or ib >= mesh.vertexCount or
       ic >= mesh.vertexCount:
      continue
    let a = meshVertex(mesh, ia, false)
    let b = meshVertex(mesh, ib, false)
    let c = meshVertex(mesh, ic, false)
    let n = cross(b - a, c - a)
    for idx in [ia, ib, ic]:
      mesh.normals[idx * 3] += n.x
      mesh.normals[idx * 3 + 1] += n.y
      mesh.normals[idx * 3 + 2] += n.z
  for i in 0 ..< mesh.vertexCount:
    let n = normalize(vec3(mesh.normals[i * 3], mesh.normals[i * 3 + 1],
                           mesh.normals[i * 3 + 2]))
    mesh.normals[i * 3] = n.x
    mesh.normals[i * 3 + 1] = n.y
    mesh.normals[i * 3 + 2] = n.z

proc finalizeMesh(mesh: var Mesh, upload: bool = true) =
  ## Fill counts, default texcoords/normals when missing, upload.
  if mesh.vertexCount == 0:
    mesh.vertexCount = mesh.vertices.len div 3
  if mesh.triangleCount == 0:
    mesh.triangleCount = if mesh.indices.len > 0:
        mesh.indices.len div 3 else: mesh.vertexCount div 3
  if mesh.texcoords.len == 0 and mesh.vertexCount > 0:
    mesh.texcoords = newSeq[float32](mesh.vertexCount * 2)
  if mesh.normals.len == 0 and mesh.vertexCount > 0:
    computeNormals(mesh)
  if upload:
    UploadMesh(mesh, false)

# Mesh builder used by generators and parsers (unindexed triangles).
type MeshBuilder = object
  mesh: Mesh

proc addVert(b: var MeshBuilder, pos, normal: Vector3, uv: Vector2,
             color: Color = WHITE, withColor: bool = false) =
  b.mesh.vertices.add [pos.x, pos.y, pos.z]
  b.mesh.normals.add [normal.x, normal.y, normal.z]
  b.mesh.texcoords.add [uv.x, uv.y]
  if withColor:
    b.mesh.colors.add [color.r, color.g, color.b, color.a]
  inc b.mesh.vertexCount

proc addTri(b: var MeshBuilder, a, b2, c: Vector3, na, nb, nc: Vector3,
            uva, uvb, uvc: Vector2, color: Color = WHITE,
            withColor: bool = false) =
  b.addVert(a, na, uva, color, withColor)
  b.addVert(b2, nb, uvb, color, withColor)
  b.addVert(c, nc, uvc, color, withColor)
  inc b.mesh.triangleCount

proc addQuad(b: var MeshBuilder, a, b2, c, d: Vector3,
             na, nb, nc, nd: Vector3,
             uva, uvb, uvc, uvd: Vector2, color: Color = WHITE,
             withColor: bool = false) =
  ## a-b-c-d around the perimeter.
  b.addTri(a, b2, c, na, nb, nc, uva, uvb, uvc, color, withColor)
  b.addTri(a, c, d, na, nc, nd, uva, uvc, uvd, color, withColor)

proc addQuadFlat(b: var MeshBuilder, a, b2, c, d: Vector3, normal: Vector3,
                 color: Color = WHITE, withColor: bool = false) =
  b.addQuad(a, b2, c, d, normal, normal, normal, normal,
            vec2(0, 0), vec2(1, 0), vec2(1, 1), vec2(0, 1),
            color, withColor)

# --------------------------------------------------------- mesh generation
proc GenMeshPoly*(sides: int, radius: float32): Mesh =
  ## Generate polygonal mesh (flat, in the XZ plane, normal +Y).
  if sides < 3: return Mesh()
  var b: MeshBuilder
  let step = 2 * PI_F / sides.float32
  for i in 0 ..< sides:
    let a0 = step * i.float32
    let a1 = step * (i + 1).float32
    b.addTri(vec3(0, 0, 0),
             vec3(sin(a0) * radius, 0, cos(a0) * radius),
             vec3(sin(a1) * radius, 0, cos(a1) * radius),
             vec3(0, 1, 0), vec3(0, 1, 0), vec3(0, 1, 0),
             vec2(0.5, 0.5), vec2(0.5 + sin(a0) / 2, 0.5 + cos(a0) / 2),
             vec2(0.5 + sin(a1) / 2, 0.5 + cos(a1) / 2))
  result = b.mesh
  finalizeMesh(result)

proc GenMeshPlane*(width, length: float32, resX, resZ: int): Mesh =
  ## Generate plane mesh (with subdivisions), XZ plane, normal +Y.
  ## Indexed, like raylib: (resX+1)*(resZ+1) vertices.
  let rx = max(resX, 1)
  let rz = max(resZ, 1)
  result.vertexCount = (rx + 1) * (rz + 1)
  result.triangleCount = rx * rz * 2
  for z in 0 .. rz:
    for x in 0 .. rx:
      result.vertices.add [(x.float32 / rx.float32 - 0.5'f32) * width, 0,
                           (z.float32 / rz.float32 - 0.5'f32) * length]
      result.normals.add [0.0'f32, 1, 0]
      result.texcoords.add [x.float32 / rx.float32,
                            z.float32 / rz.float32]
  for z in 0 ..< rz:
    for x in 0 ..< rx:
      let i = (x + z * (rx + 1)).uint32
      let row = (rx + 1).uint32
      result.indices.add [i + row, i + 1, i, i + row, i + row + 1, i + 1]
  finalizeMesh(result)

proc GenMeshCube*(width, height, length: float32): Mesh =
  ## Generate cuboid mesh (24 vertices, 12 triangles, centered).
  let x = width / 2; let y = height / 2; let z = length / 2
  # Each face: 4 corners counter-clockwise seen from outside.
  let faces: array[6, tuple[corners: array[4, Vector3],
                            normal: Vector3]] = [
    ([vec3(-x, -y, z), vec3(x, -y, z), vec3(x, y, z),
      vec3(-x, y, z)], vec3(0, 0, 1)),           # front +Z
    ([vec3(x, -y, -z), vec3(-x, -y, -z), vec3(-x, y, -z),
      vec3(x, y, -z)], vec3(0, 0, -1)),          # back -Z
    ([vec3(x, -y, z), vec3(x, -y, -z), vec3(x, y, -z),
      vec3(x, y, z)], vec3(1, 0, 0)),            # right +X
    ([vec3(-x, -y, -z), vec3(-x, -y, z), vec3(-x, y, z),
      vec3(-x, y, -z)], vec3(-1, 0, 0)),         # left -X
    ([vec3(-x, y, z), vec3(x, y, z), vec3(x, y, -z),
      vec3(-x, y, -z)], vec3(0, 1, 0)),          # top +Y
    ([vec3(-x, -y, -z), vec3(x, -y, -z), vec3(x, -y, z),
      vec3(-x, -y, z)], vec3(0, -1, 0))]         # bottom -Y
  result.vertexCount = 24
  result.triangleCount = 12
  for f, face in faces:
    for k, corner in face.corners:
      result.vertices.add [corner.x, corner.y, corner.z]
      result.normals.add [face.normal.x, face.normal.y, face.normal.z]
      result.texcoords.add [if k in {1, 2}: 1.0'f32 else: 0.0'f32,
                            if k in {2, 3}: 1.0'f32 else: 0.0'f32]
    let base = (f * 4).uint32
    result.indices.add [base, base + 1, base + 2,
                        base, base + 2, base + 3]
  finalizeMesh(result)

proc sphereVertex(radius, theta, phi: float32):
    tuple[pos, normal: Vector3, uv: Vector2] =
  let n = vec3(sin(phi) * cos(theta), cos(phi), sin(phi) * sin(theta))
  (n * radius, n, vec2(theta / (2 * PI_F), phi / PI_F))

proc GenMeshSphere*(radius: float32, rings, slices: int): Mesh =
  ## Generate sphere mesh (standard sphere, centered at origin).
  if rings < 3 or slices < 3: return Mesh()
  var b: MeshBuilder
  for i in 0 ..< rings:
    let phi0 = PI_F * i.float32 / rings.float32
    let phi1 = PI_F * (i + 1).float32 / rings.float32
    for j in 0 ..< slices:
      let th0 = 2 * PI_F * j.float32 / slices.float32
      let th1 = 2 * PI_F * (j + 1).float32 / slices.float32
      let a = sphereVertex(radius, th0, phi0)
      let b2 = sphereVertex(radius, th1, phi0)
      let c = sphereVertex(radius, th1, phi1)
      let d = sphereVertex(radius, th0, phi1)
      b.addQuad(a.pos, d.pos, c.pos, b2.pos, a.normal, d.normal,
                c.normal, b2.normal, a.uv, d.uv, c.uv, b2.uv)
  result = b.mesh
  finalizeMesh(result)

proc GenMeshHemiSphere*(radius: float32, rings, slices: int): Mesh =
  ## Generate half-sphere mesh (no bottom cap), dome over XZ plane.
  if rings < 3 or slices < 3: return Mesh()
  let r = max(radius, 0.0'f32)
  var b: MeshBuilder
  for i in 0 ..< rings:
    let phi0 = (PI_F / 2) * i.float32 / rings.float32
    let phi1 = (PI_F / 2) * (i + 1).float32 / rings.float32
    for j in 0 ..< slices:
      let th0 = 2 * PI_F * j.float32 / slices.float32
      let th1 = 2 * PI_F * (j + 1).float32 / slices.float32
      let a = sphereVertex(r, th0, phi0)
      let b2 = sphereVertex(r, th1, phi0)
      let c = sphereVertex(r, th1, phi1)
      let d = sphereVertex(r, th0, phi1)
      b.addQuad(a.pos, d.pos, c.pos, b2.pos, a.normal, d.normal,
                c.normal, b2.normal, a.uv, d.uv, c.uv, b2.uv)
  result = b.mesh
  finalizeMesh(result)

proc GenMeshCylinder*(radius, height: float32, slices: int): Mesh =
  ## Generate cylinder mesh: base at y=0, top at y=height, with caps.
  if slices < 3: return Mesh()
  var b: MeshBuilder
  for j in 0 ..< slices:
    let t0 = 2 * PI_F * j.float32 / slices.float32
    let t1 = 2 * PI_F * (j + 1).float32 / slices.float32
    let n0 = vec3(cos(t0), 0, sin(t0))
    let n1 = vec3(cos(t1), 0, sin(t1))
    let u0 = j.float32 / slices.float32
    let u1 = (j + 1).float32 / slices.float32
    b.addQuad(n0 * radius, n1 * radius, n1 * radius + vec3(0, height, 0),
              n0 * radius + vec3(0, height, 0), n0, n1, n1, n0,
              vec2(u0, 0), vec2(u1, 0), vec2(u1, 1), vec2(u0, 1))
    b.addTri(vec3(0, height, 0), n0 * radius + vec3(0, height, 0),
             n1 * radius + vec3(0, height, 0),
             vec3(0, 1, 0), vec3(0, 1, 0), vec3(0, 1, 0),
             vec2(0.5, 0.5), vec2(0.5 + cos(t0) / 2, 0.5 + sin(t0) / 2),
             vec2(0.5 + cos(t1) / 2, 0.5 + sin(t1) / 2))
    b.addTri(vec3(0, 0, 0), n1 * radius, n0 * radius,
             vec3(0, -1, 0), vec3(0, -1, 0), vec3(0, -1, 0),
             vec2(0.5, 0.5), vec2(0.5 + cos(t1) / 2, 0.5 + sin(t1) / 2),
             vec2(0.5 + cos(t0) / 2, 0.5 + sin(t0) / 2))
  result = b.mesh
  finalizeMesh(result)

proc GenMeshCone*(radius, height: float32, slices: int): Mesh =
  ## Generate cone mesh: base at y=0, apex at y=height, with base cap.
  if slices < 3: return Mesh()
  var b: MeshBuilder
  # Side normal tilts by the cone slope.
  let slope = radius / max(height, 1e-9)
  for j in 0 ..< slices:
    let t0 = 2 * PI_F * j.float32 / slices.float32
    let t1 = 2 * PI_F * (j + 1).float32 / slices.float32
    let n0 = normalize(vec3(cos(t0), slope, sin(t0)))
    let n1 = normalize(vec3(cos(t1), slope, sin(t1)))
    let u0 = j.float32 / slices.float32
    let u1 = (j + 1).float32 / slices.float32
    b.addTri(vec3(cos(t0) * radius, 0, sin(t0) * radius),
             vec3(cos(t1) * radius, 0, sin(t1) * radius),
             vec3(0, height, 0), n0, n1,
             normalize(n0 + n1), vec2(u0, 0), vec2(u1, 0),
             vec2((u0 + u1) / 2, 1))
    b.addTri(vec3(0, 0, 0), vec3(cos(t1) * radius, 0, sin(t1) * radius),
             vec3(cos(t0) * radius, 0, sin(t0) * radius),
             vec3(0, -1, 0), vec3(0, -1, 0), vec3(0, -1, 0),
             vec2(0.5, 0.5), vec2(0.5 + cos(t1) / 2, 0.5 + sin(t1) / 2),
             vec2(0.5 + cos(t0) / 2, 0.5 + sin(t0) / 2))
  result = b.mesh
  finalizeMesh(result)

proc GenMeshTorus*(radius, size: float32, radSeg, sides: int): Mesh =
  ## Generate torus mesh. radius is the tube/ring ratio in (0.1..1)
  ## and size the overall diameter scale, as in raylib (par_shapes):
  ## ring radius = size/2 * ... vertices span about [-size/2, size/2].
  if sides < 3 or radSeg < 3: return Mesh()
  let ratio = clamp(radius, 0.1'f32, 1.0'f32)
  let ringR = size / 2 / (1 + ratio)     # center circle radius
  let tubeR = ringR * ratio              # tube radius
  var b: MeshBuilder
  proc torusVertex(u, v: float32): tuple[pos, normal: Vector3, uv: Vector2] =
    let cu = cos(u); let su = sin(u)
    let center = vec3(cu * ringR, 0, su * ringR)
    let n = vec3(cu * cos(v), sin(v), su * cos(v))
    (center + n * tubeR, n, vec2(u / (2 * PI_F), v / (2 * PI_F)))
  for i in 0 ..< radSeg:
    let u0 = 2 * PI_F * i.float32 / radSeg.float32
    let u1 = 2 * PI_F * (i + 1).float32 / radSeg.float32
    for j in 0 ..< sides:
      let v0 = 2 * PI_F * j.float32 / sides.float32
      let v1 = 2 * PI_F * (j + 1).float32 / sides.float32
      let a = torusVertex(u0, v0)
      let b2 = torusVertex(u1, v0)
      let c = torusVertex(u1, v1)
      let d = torusVertex(u0, v1)
      b.addQuad(a.pos, d.pos, c.pos, b2.pos, a.normal, d.normal,
                c.normal, b2.normal, a.uv, d.uv, c.uv, b2.uv)
  result = b.mesh
  finalizeMesh(result)

proc GenMeshKnot*(radius, size: float32, radSeg, sides: int): Mesh =
  ## Generate trefoil knot mesh. radius is the tube ratio in
  ## (0.5..3), size scales the whole knot, as in raylib.
  if sides < 3 or radSeg < 3: return Mesh()
  let ratio = clamp(radius, 0.5'f32, 3.0'f32)
  let tubeR = 0.1'f32 * ratio
  # Trefoil center curve (par_shapes parameterization).
  proc curve(t: float32): Vector3 =
    let r = 2 + cos(3 * t)
    vec3(r * cos(2 * t), r * sin(2 * t), sin(3 * t)) * 0.5'f32
  var b: MeshBuilder
  # Parallel-transport-ish frames along the curve.
  var frames: seq[tuple[center, n, bin: Vector3]]
  var prevN = vec3(0, 0, 1)
  for i in 0 .. radSeg:
    let t = 2 * PI_F * i.float32 / radSeg.float32
    let center = curve(t)
    let tangent = normalize(curve(t + 0.01) - curve(t - 0.01))
    var n = prevN - tangent * dot(prevN, tangent)
    if n.length < 1e-6: n = vec3(1, 0, 0) - tangent * tangent.x
    n = normalize(n)
    prevN = n
    frames.add (center, n, normalize(cross(tangent, n)))
  proc knotVertex(i, j: int): tuple[pos, normal: Vector3, uv: Vector2] =
    let f = frames[i mod (radSeg + 1)]
    let v = 2 * PI_F * j.float32 / sides.float32
    let n = f.n * cos(v) + f.bin * sin(v)
    ((f.center + n * tubeR) * size, n,
     vec2(i.float32 / radSeg.float32, j.float32 / sides.float32))
  for i in 0 ..< radSeg:
    for j in 0 ..< sides:
      let a = knotVertex(i, j)
      let b2 = knotVertex(i + 1, j)
      let c = knotVertex(i + 1, j + 1)
      let d = knotVertex(i, j + 1)
      b.addQuad(a.pos, b2.pos, c.pos, d.pos, a.normal, b2.normal,
                c.normal, d.normal, a.uv, b2.uv, c.uv, d.uv)
  result = b.mesh
  finalizeMesh(result)

proc imagePixel(image: Image, x, y: int): Color =
  if image.data.len < (y * image.width + x + 1) * 4: return BLACK
  let i = (y * image.width + x) * 4
  Color(r: image.data[i], g: image.data[i + 1], b: image.data[i + 2],
        a: image.data[i + 3])

proc GenMeshHeightmap*(heightmap: Image, size: Vector3): Mesh =
  ## Generate heightmap mesh from image data: red channel is height,
  ## mesh spans [0,size.x] x [0,size.y] x [0,size.z] (raylib layout).
  if heightmap.width < 2 or heightmap.height < 2: return Mesh()
  let mapX = heightmap.width
  let mapZ = heightmap.height
  proc heightAt(x, z: int): Vector3 =
    let h = imagePixel(heightmap, x, z).r.float32 / 255.0'f32
    vec3(x.float32 / (mapX - 1).float32 * size.x, h * size.y,
         z.float32 / (mapZ - 1).float32 * size.z)
  var b: MeshBuilder
  for z in 0 ..< mapZ - 1:
    for x in 0 ..< mapX - 1:
      let p00 = heightAt(x, z)
      let p10 = heightAt(x + 1, z)
      let p01 = heightAt(x, z + 1)
      let p11 = heightAt(x + 1, z + 1)
      let u0 = x.float32 / (mapX - 1).float32
      let u1 = (x + 1).float32 / (mapX - 1).float32
      let v0 = z.float32 / (mapZ - 1).float32
      let v1 = (z + 1).float32 / (mapZ - 1).float32
      # Normals filled by computeNormals in finalizeMesh (smooth).
      b.mesh.vertices.add [p00.x, p00.y, p00.z, p01.x, p01.y, p01.z,
                           p11.x, p11.y, p11.z, p00.x, p00.y, p00.z,
                           p11.x, p11.y, p11.z, p10.x, p10.y, p10.z]
      b.mesh.texcoords.add [u0, v0, u0, v1, u1, v1, u0, v0, u1, v1, u1, v0]
      b.mesh.vertexCount += 6
      b.mesh.triangleCount += 2
  result = b.mesh
  finalizeMesh(result)

proc GenMeshCubicmap*(cubicmap: Image, cubeSize: Vector3): Mesh =
  ## Generate cubes-based map mesh: WHITE pixels become cubes of
  ## cubeSize, only exposed faces are emitted (raylib behavior).
  ## Cube (x,z) spans [x*cubeSize.x, (x+1)*cubeSize.x] etc., y in
  ## [0, cubeSize.y]. Texcoords use a 4x3 atlas layout like raylib
  ## (top / front / back / left / right / bottom regions).
  if cubicmap.width == 0 or cubicmap.height == 0: return Mesh()
  proc isCube(x, z: int): bool =
    x >= 0 and z >= 0 and x < cubicmap.width and z < cubicmap.height and
      imagePixel(cubicmap, x, z) == WHITE
  # Atlas regions (u0,v0,u1,v1) in a 4x3 grid, as in raylib.
  const atlas = [
    (0.25'f32, 0.0'f32, 0.5'f32, 1.0'f32 / 3),        # top
    (0.25'f32, 2.0'f32 / 3, 0.5'f32, 1.0'f32),        # bottom
    (0.25'f32, 1.0'f32 / 3, 0.5'f32, 2.0'f32 / 3),    # front (+Z)
    (0.75'f32, 1.0'f32 / 3, 1.0'f32, 2.0'f32 / 3),    # back (-Z)
    (0.0'f32, 1.0'f32 / 3, 0.25'f32, 2.0'f32 / 3),    # left (-X)
    (0.5'f32, 1.0'f32 / 3, 0.75'f32, 2.0'f32 / 3)]    # right (+X)
  var b: MeshBuilder
  proc face(b: var MeshBuilder, a, b2, c, d, normal: Vector3, region: int) =
    let (u0, v0, u1, v1) = atlas[region]
    b.addQuad(a, b2, c, d, normal, normal, normal, normal,
              vec2(u0, v1), vec2(u1, v1), vec2(u1, v0), vec2(u0, v0))
  for z in 0 ..< cubicmap.height:
    for x in 0 ..< cubicmap.width:
      if not isCube(x, z): continue
      let x0 = x.float32 * cubeSize.x
      let x1 = x0 + cubeSize.x
      let z0 = z.float32 * cubeSize.z
      let z1 = z0 + cubeSize.z
      let y0 = 0.0'f32
      let y1 = cubeSize.y
      b.face(vec3(x0, y1, z1), vec3(x1, y1, z1), vec3(x1, y1, z0),
             vec3(x0, y1, z0), vec3(0, 1, 0), 0)                 # top
      b.face(vec3(x0, y0, z0), vec3(x1, y0, z0), vec3(x1, y0, z1),
             vec3(x0, y0, z1), vec3(0, -1, 0), 1)                # bottom
      if not isCube(x, z + 1):
        b.face(vec3(x0, y0, z1), vec3(x1, y0, z1), vec3(x1, y1, z1),
               vec3(x0, y1, z1), vec3(0, 0, 1), 2)               # front
      if not isCube(x, z - 1):
        b.face(vec3(x1, y0, z0), vec3(x0, y0, z0), vec3(x0, y1, z0),
               vec3(x1, y1, z0), vec3(0, 0, -1), 3)              # back
      if not isCube(x - 1, z):
        b.face(vec3(x0, y0, z0), vec3(x0, y0, z1), vec3(x0, y1, z1),
               vec3(x0, y1, z0), vec3(-1, 0, 0), 4)              # left
      if not isCube(x + 1, z):
        b.face(vec3(x1, y0, z1), vec3(x1, y0, z0), vec3(x1, y1, z0),
               vec3(x1, y1, z1), vec3(1, 0, 0), 5)               # right
  result = b.mesh
  finalizeMesh(result)

proc GenMeshTangents*(mesh: var Mesh) =
  ## Compute mesh tangents (XYZW, w = handedness) from positions,
  ## normals and texcoords.
  if mesh.vertexCount == 0 or mesh.texcoords.len == 0: return
  if mesh.normals.len == 0: computeNormals(mesh)
  var tan1 = newSeq[Vector3](mesh.vertexCount)
  var tan2 = newSeq[Vector3](mesh.vertexCount)
  proc triIndex(mesh: Mesh, t, k: int): int =
    if mesh.indices.len > 0: mesh.indices[t * 3 + k].int else: t * 3 + k
  for t in 0 ..< mesh.triangleCount:
    let ia = triIndex(mesh, t, 0)
    let ib = triIndex(mesh, t, 1)
    let ic = triIndex(mesh, t, 2)
    if ia >= mesh.vertexCount or ib >= mesh.vertexCount or
       ic >= mesh.vertexCount:
      continue
    let p0 = meshVertex(mesh, ia, false)
    let p1 = meshVertex(mesh, ib, false)
    let p2 = meshVertex(mesh, ic, false)
    let uv0 = vec2(mesh.texcoords[ia * 2], mesh.texcoords[ia * 2 + 1])
    let uv1 = vec2(mesh.texcoords[ib * 2], mesh.texcoords[ib * 2 + 1])
    let uv2 = vec2(mesh.texcoords[ic * 2], mesh.texcoords[ic * 2 + 1])
    let e1 = p1 - p0
    let e2 = p2 - p0
    let duv1 = uv1 - uv0
    let duv2 = uv2 - uv0
    let det = duv1.x * duv2.y - duv2.x * duv1.y
    if abs(det) < 1e-12: continue
    let r = 1.0'f32 / det
    let sdir = (e1 * duv2.y - e2 * duv1.y) * r
    let tdir = (e2 * duv1.x - e1 * duv2.x) * r
    for idx in [ia, ib, ic]:
      tan1[idx] = tan1[idx] + sdir
      tan2[idx] = tan2[idx] + tdir
  mesh.tangents = newSeq[float32](mesh.vertexCount * 4)
  for i in 0 ..< mesh.vertexCount:
    let n = vec3(mesh.normals[i * 3], mesh.normals[i * 3 + 1],
                 mesh.normals[i * 3 + 2])
    var t = tan1[i] - n * dot(n, tan1[i])
    if t.length < 1e-9:
      t = if abs(n.x) < 0.9: cross(vec3(1, 0, 0), n)
          else: cross(vec3(0, 1, 0), n)
    t = normalize(t)
    let w = if dot(cross(n, t), tan2[i]) < 0: -1.0'f32 else: 1.0'f32
    mesh.tangents[i * 4] = t.x
    mesh.tangents[i * 4 + 1] = t.y
    mesh.tangents[i * 4 + 2] = t.z
    mesh.tangents[i * 4 + 3] = w

# --------------------------------------------------------------- materials
proc LoadMaterialDefault*(): Material =
  ## Load default material (diffuse/specular maps, white colors).
  ## Like raylib, only the diffuse and specular map colors are
  ## white; the other maps start black (so e.g. the emission color
  ## of a default material does not glow under PBR shaders).
  result.shaderId = 0
  result.maps = newSeq[MaterialMap](MAX_MATERIAL_MAPS)
  for i in 0 ..< MAX_MATERIAL_MAPS:
    result.maps[i].color = BLACK
    result.maps[i].value = 0
  result.maps[MATERIAL_MAP_DIFFUSE.ord].color = WHITE
  result.maps[MATERIAL_MAP_SPECULAR.ord].color = WHITE
  result.maps[MATERIAL_MAP_DIFFUSE.ord].value = 1

proc IsMaterialValid*(material: Material): bool =
  ## Check if a material is valid (maps allocated; shaderId >= 0,
  ## where 0 is the default shader).
  material.maps.len >= MAX_MATERIAL_MAPS and material.shaderId >= 0

proc UnloadMaterial*(material: Material) =
  ## Unload material textures (maps themselves are GC-managed).
  ## NOTE: like raylib, this unloads every map texture; do not call
  ## it for materials sharing textures you still use elsewhere.
  for map in material.maps:
    if map.texture.internalTex != nil:
      UnloadTexture(map.texture)

proc SetMaterialTexture*(material: var Material, mapType: int,
                         texture: Texture2D) =
  ## Set texture for a material map type. Previous texture should be
  ## manually unloaded (raylib semantics).
  if material.maps.len < MAX_MATERIAL_MAPS:
    material.maps.setLen(MAX_MATERIAL_MAPS)
  if mapType >= 0 and mapType < MAX_MATERIAL_MAPS:
    material.maps[mapType].texture = texture
proc SetMaterialTexture*(material: var Material,
                         mapType: MaterialMapIndex, texture: Texture2D) =
  SetMaterialTexture(material, mapType.ord, texture)

proc SetModelMeshMaterial*(model: var Model, meshId, materialId: int) =
  ## Set material for a mesh.
  if meshId < 0 or meshId >= model.meshes.len:
    logMsg("MESH: Id greater than mesh count")
  elif materialId < 0 or materialId >= model.materials.len:
    logMsg("MATERIAL: Id greater than material count")
  else:
    if model.meshMaterial.len < model.meshes.len:
      model.meshMaterial.setLen(model.meshes.len)
    model.meshMaterial[meshId] = materialId

# ------------------------------------------------------------ mesh drawing
const LightDir = vec3(0.35, 0.85, 0.4) ## fixed CPU light direction
proc litFactor(normal: Vector3): float32 =
  let n = normalize(normal)
  0.45'f32 + 0.55'f32 * max(dot(n, normalize(LightDir)), 0.0'f32)

proc mulColor(a, b: Color): Color =
  Color(r: uint8(a.r.int * b.r.int div 255),
        g: uint8(a.g.int * b.g.int div 255),
        b: uint8(a.b.int * b.b.int div 255),
        a: uint8(a.a.int * b.a.int div 255))

proc scaleColor(c: Color, f: float32): Color =
  Color(r: uint8(clamp(c.r.float32 * f, 0, 255)),
        g: uint8(clamp(c.g.float32 * f, 0, 255)),
        b: uint8(clamp(c.b.float32 * f, 0, 255)), a: c.a)

type DrawMode = enum dmSolid, dmWires, dmPoints

# Reusable scratch for drawMeshInternal's CPU path: capacity is
# kept across draws, so steady-state mesh drawing allocates
# nothing here. drawMeshInternal never re-enters itself while
# these are live (no user callbacks run during vertex emission;
# the rlgl flush hook runs before, in runBeforeBatchHook), and
# DrawModel/DrawMeshInstanced call it strictly sequentially.
var
  scratchPos, scratchNor, scratchRawNor: seq[Vector3]
  scratchExtra: seq[ShaderTexBinding]
  scratchBones: seq[Mat4]
  scratchInstances: seq[InstanceData]

proc ensureAnimVertices(mesh: var Mesh)
  ## Forward: CPU-deform animVertices/animNormals if dirty
  ## (defined with the animation procs below).

proc drawMeshInternal(meshIn: Mesh, material: Material,
                      transform: Matrix, tint: Color,
                      mode: DrawMode, instanced: bool = false,
                      instances: seq[Matrix] = @[]) =
  ## `instanced` = raylib DrawMeshInstanced semantics for a single
  ## CPU-path draw (mvp = proj*view, instanceTransform = transform);
  ## `instances` non-empty = real GPU instancing attempt with one
  ## transform per instance, falling back to per-instance CPU
  ## draws when the combination has no static variant.
  var mesh = meshIn
  var instances = instances
  if mesh.vertexCount == 0 or mesh.vertices.len == 0: return
  let diffuse = if material.maps.len > MATERIAL_MAP_DIFFUSE.ord:
      material.maps[MATERIAL_MAP_DIFFUSE.ord]
    else:
      MaterialMap(color: WHITE)
  let baseColor = mulColor(diffuse.color, tint)
  let tex = resolveTexture(diffuse.texture)
  # Material shader (raylib material.shader): activated for the
  # draw unless a BeginShaderMode shader is active, which wins.
  let materialShader =
    if material.shaderId > 0:
      shaderById.getOrDefault(material.shaderId.uint32)
    else:
      nil
  let effectiveShader =
    if activeShader != nil: activeShader else: materialShader
  # Frustum culling gate (on by default; rlDisableFrustumCulling
  # opts out). Only plain DrawMesh/DrawModel inside BeginMode3D:
  # explicit instanced draws (per-instance transforms), VR (two
  # eye frustums), animated meshes (pose may leave the bind-pose
  # sphere) and draws outside BeginMode3D are never culled.
  # A custom vertex shader may displace vertices beyond the
  # sphere, so it is excluded too — except the lights passes,
  # whose shader displacement is only wind (the lights module
  # widens the margin by the wind strength). The shadow cast
  # goes through BeginMode3D with the light camera, so casters
  # test against the light frustum.
  let animatedMesh =
    mesh.animVertices.len >= mesh.vertexCount * 3 and
    mesh.boneWeights.len > 0
  let customVertexShader = effectiveShader != nil and
    effectiveShader.vertShader != nil and not lightsOpaquePass
  if inMode3d and not vrActive and not instanced and
     instances.len == 0 and not animatedMesh and
     not customVertexShader:
    if not sphereVisibleNow(transformBoundingSphere(
        meshCacheEntry(mesh).sphere, transform)):
      return
  # Fog culling gate (lights lit pass only; armed/disarmed by
  # the lights module, automatic while fog is on, opt out
  # with SetFogCullingEnabled(false)). Solid draws only:
  # wires/points and animated meshes (pose may leave the
  # bind-pose sphere) are never fog-culled, and the shadow
  # passes never arm it, so far casters still shadow. The
  # per-instance CPU fallback below re-enters with
  # instanced = true and is not gated twice.
  if mode == dmSolid and not animatedMesh and not instanced:
    if instances.len > 0:
      var kept: seq[Matrix]
      for t in instances:
        if sphereFogVisible(transformBoundingSphere(
            meshCacheEntry(mesh).sphere, t)):
          kept.add t
      if kept.len == 0: return
      instances = kept
    elif not sphereFogVisible(transformBoundingSphere(
        meshCacheEntry(mesh).sphere, transform)):
      return
  let wantInstanced = instances.len > 0
  let useTex = mode == dmSolid and
    (tex.internalTex != nil or effectiveShader != nil)
  let animated = mesh.animVertices.len >= mesh.vertexCount * 3 and
                 mesh.boneWeights.len > 0
  # GPU skinning comes in two forms: the shader declares
  # boneMatrices and skins itself (user skinning, auto-fed through
  # the uniform snapshot), or the variant skins internally from
  # bone matrices the backend pushes (default material,
  # fragment-only shaders; capacity MaxGpuBones or the
  # attached variant's boneCount). Anything else animated keeps
  # CPU skinning (animVertices deformed on demand).
  var userBoneCapacity = 0
  if effectiveShader != nil:
    for au in effectiveShader.autoUniforms:
      if au.kind == 6 and au.stage == 0:
        userBoneCapacity = max(userBoneCapacity, au.count)
  let hasBoneData = mesh.boneIds.len >= mesh.vertexCount * 4 and
    mesh.boneWeights.len >= mesh.vertexCount * 4 and
    mesh.boneMatrices.len > 0
  # shaderSkins: the shader skins itself whenever bone matrices
  # exist, even on the CPU fallback (bind-pose attributes plus
  # bone matrices truncated to the declared array, raylib-style);
  # gpuSkinning additionally requires the mesh to fit the array
  # for the static GPU path.
  let shaderSkins = userBoneCapacity > 0 and
    mesh.boneMatrices.len > 0
  let gpuSkinning = shaderSkins and
    mesh.boneMatrices.len <= userBoneCapacity
  let internalSkin = animated and hasBoneData and not gpuSkinning and
    userBoneCapacity == 0 and mesh.boneMatrices.len <= MaxGpuBones
  # Auto-instancing: a plain opaque DrawMesh/DrawModel of an
  # uploaded static mesh is recorded as a one-instance instanced
  # draw, so adjacent repeats of the same mesh/material/state
  # merge into a single GPU draw in batchBeginEx (transform and
  # tint ride per instance; nothing reorders). Only combinations
  # whose instanced shader semantics are known qualify: default
  # material, fragment-only custom shader (embedded passthrough
  # variant) and the lights passes. A custom vertex shader
  # keeps the plain static draw (its matModel/instanceTransform
  # expectations are the caller's), as do animated, translucent,
  # dynamic and unuploaded meshes.
  let provenOpaque = baseColor.a == 255 and
    meshCacheEntry(mesh).colorsOpaque and
    (tex.internalTex == nil or tex.internalOpaque)
  let autoInstanced = not wantInstanced and not instanced and
    mode == dmSolid and not vrActive and not animated and
    not mesh.internalDynamic and mesh.vaoId > 0 and
    blendMode == BLEND_ALPHA.ord and provenOpaque and
    not customVertexShader
  let instancedSemantics = instanced or wantInstanced or autoInstanced
  # Per-instance tint attribute: embedded default and lights
  # instanced shaders input it; fragment-only custom shaders
  # keep colDiffuse as the tint (merging then requires it equal).
  let instanceColor = instancedSemantics and
    (effectiveShader == nil or lightsOpaquePass)
  let variantIdx = (if wantInstanced or autoInstanced:
                      SV_INSTANCED else: 0) +
                   (if internalSkin: SV_SKINNED else: 0)
  proc fillShaderState(st: var BatchState) =
    ## Auto uniforms (mvp/matModel/matNormal/view/proj, bone
    ## matrices) and material-map sampler bindings for a custom
    ## shader draw; shared by the static GPU path and the CPU
    ## batch path so both feed the shader identically.
    if effectiveShader != nil:
      # Only compute the auto matrices the shader actually declares
      # (matNormal costs a full 4x4 inverse per mesh; most shaders
      # never declare it). Undeclared slots stay zero and are never
      # patched into the snapshot.
      var need: array[5, bool] # mvp, matModel, matNormal, view, proj
      for au in effectiveShader.autoUniforms:
        if au.kind >= 0 and au.kind < 5: need[au.kind] = true
      if need[0] or need[1] or need[2] or need[3] or need[4]:
        new st.autoMats
      if instancedSemantics:
        # raylib DrawMeshInstanced: mvp = proj*view, the instance
        # transform arrives as the instanceTransform attribute.
        if need[0]: st.autoMats[0] = viewProj
        if need[1]: st.autoMats[1] = identityMat()
        if need[2]: st.autoMats[2] = identityMat()
      else:
        if need[0]:
          st.autoMats[0] = mulMat(viewProj, matToArray(transform))
        if need[1]: st.autoMats[1] = matToArray(transform)
        if need[2]:
          let inv = matToArray(matInvert(transform))
          for col in 0 ..< 4:
            for row in 0 ..< 4:
              st.autoMats[2][col * 4 + row] = inv[row * 4 + col]
      if need[3] or need[4]:
        let (view, proj) = viewProjMatrices() # per-frame cache
        if need[3]: st.autoMats[3] = view
        if need[4]: st.autoMats[4] = proj
      if shaderSkins:
        scratchBones.setLen(0)
        for bm in mesh.boneMatrices:
          scratchBones.add matToArray(bm)
        st.boneMatrices = scratchBones
      # Material maps -> sampler slots (diffuse is slot 0, the drawn
      # texture; the rest bind by the shader's sampler names).
      scratchExtra.setLen(0)
      for b in effectiveShader.extraTextures:
        scratchExtra.add b
      proc bindSlot(slot: int, mapTex: Texture2D) =
        scratchExtra.keepItIf(not (it.slot == slot and not it.vertex))
        scratchExtra.add ShaderTexBinding(slot: slot, vertex: false,
          tex: mapTex.internalTex, sampler: mapTex.internalSampler)
      for mapType in 0 ..< min(material.maps.len, MAX_MATERIAL_MAPS):
        let mapTex = resolveTexture(material.maps[mapType].texture)
        if mapTex.internalTex == nil: continue
        let slot = effectiveShader.mapSlots[mapType]
        if slot > 0:
          bindSlot(slot, mapTex)
        elif slot < 0 and effectiveShader == materialShader:
          # No sampler named for this map (simple_mask's `mask`):
          # claim the first unbound fragment slot above 0.
          for cand in effectiveShader.fragSamplerSlots:
            if cand <= 0: continue
            var claimed = false
            for e in scratchExtra:
              if e.slot == cand and not e.vertex:
                claimed = true; break
            if not claimed:
              bindSlot(cand, mapTex)
              break
      st.extraTex = scratchExtra
      st.useExtraTex = true
  # Opaque no-blend (on by default; rlDisableOpaqueNoBlend opts
  # out, FLAG_OPAQUE_NO_BLEND_HINT is a legacy no-op): this draw
  # may use a no-blend pipeline only when its fragment alpha is
  # proven 1 everywhere — default shader only (a custom shader
  # could output any alpha), BLEND_ALPHA (other modes use the
  # destination color/alpha even at alpha 1), material diffuse
  # color and tint alpha 255 (baseColor), vertex colors proven
  # opaque at upload, and the diffuse texture proven opaque at
  # load (or no texture). Instanced and auto-instanced draws
  # qualify too; VR and the CPU/dynamic paths keep blending.
  # With alpha 1, BLEND_ALPHA is src*1 + dst*0, so
  # disabling blend is pixel-identical and skips the destination
  # read on tile GPUs.
  # Inside the lights shadow/lit passes the same proof applies
  # without the flag and with the lit/depth shader active (its
  # alpha is tex * vertex * colDiffuse, all proven 1 here), and
  # the draw also culls back faces.
  let opaqueNoBlend =
    rlIsOpaqueNoBlendEnabled() and
    mode == dmSolid and
    (effectiveShader == nil or lightsOpaquePass) and
    blendMode == BLEND_ALPHA.ord and
    baseColor.a == 255 and not vrActive and
    mesh.vaoId > 0 and not mesh.internalDynamic and
    meshCacheEntry(mesh).colorsOpaque and
    (not useTex or tex.internalOpaque)
  # Backface culling is the raylib default for opaque solid
  # meshes (DrawModel/DrawMesh/instanced, static and CPU paths);
  # rlDisableBackfaceCulling turns it off. Proven-opaque only:
  # translucent draws keep both sides, as do wires/points.
  # Material has no double-sided flag in rayndl (raylib has
  # none either), so rlDisableBackfaceCulling is the escape
  # hatch for open/double-sided content.
  let meshCullMode =
    if mode == dmSolid and baseColor.a == 255 and
       meshCacheEntry(mesh).colorsOpaque and
       (not useTex or tex.internalOpaque):
      currentCullMode()
    else: 0
  # Static GPU path: solid, no VR, uploaded mesh. Default
  # material, fragment-only custom shader (embedded passthrough
  # variant) and custom shaders with a variant for this
  # combination (see customshaders.nim) all draw indexed from the
  # persistent buffers — basic layout, or full layout when the
  # variant inputs tangent/uv2/bone data — in one draw call,
  # instanced when `instances` is non-empty or the draw
  # auto-instanced (only instance data uploads, 80 bytes each).
  # An animated mesh only
  # qualifies with GPU skinning (user boneMatrices uniform or
  # internal variant skinning); otherwise the CPU path's
  # animVertices would be ignored. Order inside the segment is
  # preserved because the command joins the same ordered cmd list
  # as CPU batch draws.
  if mode == dmSolid and (wantInstanced or not instanced) and
     not vrActive and not mesh.internalDynamic and
     mesh.vaoId > 0 and
     (not animated or gpuSkinning or internalSkin):
    var full = internalSkin
    var shaderOk = true
    var variantBoneOffset = 160 # embedded family: after params
    var variantBoneCapacity = MaxGpuBones
    if effectiveShader != nil and effectiveShader.vertShader != nil:
      if effectiveShader.variants[variantIdx].state == 0 and
         effectiveShader.ensureVariant != nil:
        discard effectiveShader.ensureVariant(effectiveShader,
                                              variantIdx)
      let variant = effectiveShader.variants[variantIdx]
      shaderOk = variant.state == 1 and variant.shader != nil
      if internalSkin:
        # Internal skinning needs an attached skinned variant
        # whose boneMatrices array fits this mesh.
        shaderOk = shaderOk and
          variant.boneCount >= mesh.boneMatrices.len
        variantBoneOffset = variant.boneOffset
        variantBoneCapacity = variant.boneCount
      # Locations 3/6/7/8 (uv2/tangent/bone ids/weights) need
      # the full layout; 1/2/4/5 are in the basic one.
      full = full or (shaderOk and
        (variant.attribMask and 0b111001000'u32) != 0)
    if shaderOk:
      if full: uploadStaticFullIfNeeded(mesh)
      else: uploadStaticIfNeeded(mesh)
      let sb = staticMeshBuffer(mesh.vaoId)
      let buf = if full: sb.fullBuf else: sb.buf
      if buf != nil:
        runBeforeBatchHook()
        # Instanced: mvp is proj*view and each instance matrix is
        # the model transform (raylib semantics).
        let mvp = if instancedSemantics: viewProj
                  else: mulMat(viewProj, matToArray(transform))
        let model = if instancedSemantics: identityMat()
                    else: matToArray(transform)
        var uniforms: array[160, uint8] # stack, no per-draw alloc
        copyMem(addr uniforms[0], unsafeAddr mvp[0], 64)
        copyMem(addr uniforms[64], unsafeAddr model[0], 64)
        let cd = [baseColor.r.float32 / 255,
                  baseColor.g.float32 / 255,
                  baseColor.b.float32 / 255,
                  baseColor.a.float32 / 255]
        # With per-instance tint the uniform stays white and the
        # color rides the instance attribute, so differently
        # tinted repeats still merge into one draw.
        let uniformCd = if instanceColor:
                          [1.0'f32, 1, 1, 1] else: cd
        copyMem(addr uniforms[128], unsafeAddr uniformCd[0], 16)
        # params.x: 1 = CPU-style lighting + colDiffuse (default
        # material), 0 = passthrough raw vertex color
        # (fragment-only custom shader).
        let params = [(if effectiveShader != nil and
                          effectiveShader.vertShader == nil:
                         0.0'f32 else: 1.0'f32), 0, 0, 0]
        copyMem(addr uniforms[144], unsafeAddr params[0], 16)
        var st = BatchState(prim: pkTri,
          texKind: if useTex: tkColor else: tkNone,
          tex: if useTex: tex.internalTex else: nil,
          sampler: if useTex: tex.internalSampler else: nil,
          depthTest: true, depthWrite: true,
          noBlend: opaqueNoBlend,
          cullMode: meshCullMode,
          scissor: if scissorStack.len > 0: scissorStack[^1]
                   else: [-1, -1, -1, -1],
          shader: materialShader,
          useShaderOverride: materialShader != nil,
          hasAuto: effectiveShader != nil,
          colDiffuse: uniformCd,
          hasColDiffuse: effectiveShader != nil,
          staticBuf: buf,
          staticIndexBuf: if full: sb.fullIndexBuf
                          else: sb.indexBuf,
          staticIndex32: if full: sb.fullIndex32 else: sb.index32,
          staticCount: if full: sb.fullIndexCount
                       else: sb.indexCount,
          staticUniforms: addr uniforms, staticFull: full,
          instanceColor: instanceColor,
          variant: variantIdx)
        if wantInstanced or autoInstanced:
          scratchInstances.setLen(0)
          if autoInstanced:
            scratchInstances.add InstanceData(
              mat: matToArray(transform), color: cd)
          else:
            for t in instances:
              scratchInstances.add InstanceData(
                mat: matToArray(t), color: cd)
          st.instances = scratchInstances
        if internalSkin:
          scratchBones.setLen(0)
          for bm in mesh.boneMatrices:
            scratchBones.add matToArray(bm)
          st.skinBones = scratchBones
          st.skinBoneOffset = variantBoneOffset
          st.skinBoneCapacity = variantBoneCapacity
        fillShaderState(st)
        batchBeginEx(st)
        return
  if wantInstanced:
    # No static variant for this combination (dynamic mesh, VR,
    # exotic/precompiled shader without an instanced variant,
    # animated mesh without GPU skinning): per-instance CPU draws
    # with raylib instancing semantics, as before. Deform once
    # here so the per-instance draws share the pose.
    if animated:
      ensureAnimVertices(mesh)
    for t in instances:
      drawMeshInternal(mesh, material, t, tint, mode,
                       instanced = true)
    return
  if animated:
    # CPU path reads animVertices/animNormals: deform on demand
    # (UpdateModelAnimation only updated the bone matrices).
    ensureAnimVertices(mesh)
  # Pre-transform positions/normals once per draw (scratch reuse).
  scratchPos.setLen(mesh.vertexCount)
  scratchNor.setLen(mesh.vertexCount)
  scratchRawNor.setLen(mesh.vertexCount)
  var pos = addr scratchPos
  var nor = addr scratchNor
  var rawNor = addr scratchRawNor
  for i in 0 ..< mesh.vertexCount:
    pos[][i] = xformPoint(transform, meshVertex(mesh, i, animated))
    if animated and mesh.animNormals.len >= mesh.vertexCount * 3:
      rawNor[][i] = vec3(mesh.animNormals[i * 3],
                       mesh.animNormals[i * 3 + 1],
                       mesh.animNormals[i * 3 + 2])
    elif mesh.normals.len >= mesh.vertexCount * 3:
      rawNor[][i] = vec3(mesh.normals[i * 3], mesh.normals[i * 3 + 1],
                       mesh.normals[i * 3 + 2])
    else:
      rawNor[][i] = vec3(0, 1, 0)
    nor[][i] = xformNormal(transform, rawNor[][i])
  proc vertColor(i: int): Color =
    if effectiveShader != nil and mode == dmSolid:
      # The shader does its own lighting; vertexColor is the raw
      # vertex color and colDiffuse carries diffuse*tint.
      if mesh.colors.len >= mesh.vertexCount * 4:
        return Color(r: mesh.colors[i * 4], g: mesh.colors[i * 4 + 1],
                     b: mesh.colors[i * 4 + 2],
                     a: mesh.colors[i * 4 + 3])
      return WHITE
    var c = baseColor
    if mesh.colors.len >= mesh.vertexCount * 4:
      c = mulColor(c, Color(r: mesh.colors[i * 4],
                            g: mesh.colors[i * 4 + 1],
                            b: mesh.colors[i * 4 + 2],
                            a: mesh.colors[i * 4 + 3]))
    if mode == dmSolid:
      c = scaleColor(c, litFactor(nor[][i]))
    c
  proc uvOf(i: int): Vector2 =
    if mesh.texcoords.len >= mesh.vertexCount * 2:
      vec2(mesh.texcoords[i * 2], mesh.texcoords[i * 2 + 1])
    else:
      vec2(0, 0)
  proc attrsOf(i: int): VertAttrs =
    # A boneMatrices shader skins in the vertex shader, so it
    # sees bind-pose position/normal even on the CPU fallback;
    # other shaders see the CPU-posed attributes.
    result.modelPos = meshVertex(mesh, i,
                                 animated and not shaderSkins)
    result.hasModelPos = true
    result.normal = if shaderSkins and
                       mesh.normals.len >= mesh.vertexCount * 3:
                      vec3(mesh.normals[i * 3],
                           mesh.normals[i * 3 + 1],
                           mesh.normals[i * 3 + 2])
                    else: rawNor[][i]
    if mesh.tangents.len >= mesh.vertexCount * 4:
      result.tangent = vec4(mesh.tangents[i * 4],
                            mesh.tangents[i * 4 + 1],
                            mesh.tangents[i * 4 + 2],
                            mesh.tangents[i * 4 + 3])
    if mesh.texcoords2.len >= mesh.vertexCount * 2:
      result.uv2 = vec2(mesh.texcoords2[i * 2],
                        mesh.texcoords2[i * 2 + 1])
    if mesh.boneIds.len >= mesh.vertexCount * 4:
      for k in 0 ..< 4:
        result.boneIds[k] = mesh.boneIds[i * 4 + k].float32
    if mesh.boneWeights.len >= mesh.vertexCount * 4:
      for k in 0 ..< 4:
        result.boneWeights[k] = mesh.boneWeights[i * 4 + k]
    result.instance = matToArray(transform)
    result.hasInstance = true
  proc triIndex(t, k: int): int =
    if mesh.indices.len > 0: mesh.indices[t * 3 + k].int else: t * 3 + k
  # Batch state: material shader + map bindings + auto uniforms.
  runBeforeBatchHook()
  var st = BatchState(
    prim: if mode == dmSolid: pkTri else: pkLine,
    texKind: if useTex: tkColor else: tkNone,
    tex: if useTex: tex.internalTex else: nil,
    sampler: if useTex: tex.internalSampler else: nil,
    depthTest: true, depthWrite: true, cullMode: meshCullMode,
    scissor: if scissorStack.len > 0: scissorStack[^1]
             else: [-1, -1, -1, -1],
    shader: materialShader, useShaderOverride: materialShader != nil,
    hasAuto: effectiveShader != nil,
    colDiffuse: [baseColor.r.float32 / 255, baseColor.g.float32 / 255,
                 baseColor.b.float32 / 255, baseColor.a.float32 / 255],
    hasColDiffuse: effectiveShader != nil)
  fillShaderState(st)
  batchBeginEx(st)
  case mode
  of dmSolid:
    for t in 0 ..< mesh.triangleCount:
      for k in 0 ..< 3:
        let i = triIndex(t, k)
        if i < mesh.vertexCount:
          vert3dEx(pos[][i], vertColor(i), uvOf(i), attrsOf(i))
  of dmWires:
    for t in 0 ..< mesh.triangleCount:
      let idx = [triIndex(t, 0), triIndex(t, 1), triIndex(t, 2)]
      if idx[0] >= mesh.vertexCount or idx[1] >= mesh.vertexCount or
         idx[2] >= mesh.vertexCount:
        continue
      for (a, b) in [(0, 1), (1, 2), (2, 0)]:
        vert3dEx(pos[][idx[a]], vertColor(idx[a]), uvOf(idx[a]),
                 attrsOf(idx[a]))
        vert3dEx(pos[][idx[b]], vertColor(idx[b]), uvOf(idx[b]),
                 attrsOf(idx[b]))
  of dmPoints:
    # Points as small crosses (fixed world size, like DrawPoint3D).
    let s = 0.02'f32
    for i in 0 ..< mesh.vertexCount:
      let c = vertColor(i)
      let at = attrsOf(i)
      vert3dEx(pos[][i] - vec3(s, 0, 0), c, uvOf(i), at)
      vert3dEx(pos[][i] + vec3(s, 0, 0), c, uvOf(i), at)
      vert3dEx(pos[][i] - vec3(0, s, 0), c, uvOf(i), at)
      vert3dEx(pos[][i] + vec3(0, s, 0), c, uvOf(i), at)
      vert3dEx(pos[][i] - vec3(0, 0, s), c, uvOf(i), at)
      vert3dEx(pos[][i] + vec3(0, 0, s), c, uvOf(i), at)

proc DrawMesh*(mesh: Mesh, material: Material, transform: Matrix) =
  ## Draw a 3d mesh with material and transform. The material
  ## shader (material.shaderId) is activated for the draw, with
  ## material maps bound to its samplers; a BeginShaderMode shader
  ## takes precedence, as in raylib.
  drawMeshInternal(mesh, material, transform, WHITE, dmSolid)

proc DrawMeshInstanced*(mesh: Mesh, material: Material,
                        transforms: openArray[Matrix]) =
  ## Draw multiple mesh instances with material and different
  ## transforms. (raylib takes a pointer + count; here an openArray.
  ## An overload with an explicit count is provided below.) Each
  ## instance transform is also fed as the instanceTransform
  ## vertex attribute, and mvp is proj*view (raylib semantics).
  ## Uploaded meshes draw as one indexed instanced draw call from
  ## the persistent static buffers, uploading only the instance
  ## data (80 bytes each); dynamic meshes, VR and shaders
  ## without an instanced variant keep the per-instance CPU path.
  if transforms.len == 0: return
  var mats = newSeq[Matrix](transforms.len)
  for i, t in transforms: mats[i] = t
  drawMeshInternal(mesh, material,
                   Matrix(m0: 1, m5: 1, m10: 1, m15: 1), WHITE,
                   dmSolid, instances = mats)

proc DrawMeshInstanced*(mesh: Mesh, material: Material,
                        transforms: openArray[Matrix], instances: int) =
  let n = min(instances, transforms.len)
  if n <= 0: return
  var mats = newSeq[Matrix](n)
  for i in 0 ..< n: mats[i] = transforms[i]
  drawMeshInternal(mesh, material,
                   Matrix(m0: 1, m5: 1, m10: 1, m15: 1), WHITE,
                   dmSolid, instances = mats)

proc UpdateMeshBuffer*(mesh: var Mesh, index: int, data: pointer,
                       dataSize, offset: int) =
  ## Update mesh vertex data for a specific buffer index (raylib
  ## attribute locations: 0 position, 1 texcoord, 2 normal, 3 color,
  ## 4 tangent, 5 texcoord2, 6 indices, 7 boneIds, 8 boneWeights).
  ## dataSize/offset are in bytes, as in raylib. The CPU arrays are
  ## updated in place, which is what the batch reads at draw time.
  ## (var parameter: Nim seqs copy on assignment, unlike raylib's
  ## raw pointers.)
  if data == nil or dataSize <= 0 or offset < 0: return
  proc copyInto(dst: pointer, dstLen: int) =
    if offset < dstLen:
      let n = min(dataSize, dstLen - offset)
      copyMem(cast[pointer](cast[uint](dst) + offset.uint), data, n)
  # NOTE: pointers are taken inline; passing a seq to a helper proc
  # would copy its buffer and the update would land in the copy.
  case index
  of 0:
    if mesh.vertices.len > 0:
      copyInto(unsafeAddr mesh.vertices[0], mesh.vertices.len * 4)
  of 1:
    if mesh.texcoords.len > 0:
      copyInto(unsafeAddr mesh.texcoords[0], mesh.texcoords.len * 4)
  of 2:
    if mesh.normals.len > 0:
      copyInto(unsafeAddr mesh.normals[0], mesh.normals.len * 4)
  of 3:
    if mesh.colors.len > 0:
      copyInto(unsafeAddr mesh.colors[0], mesh.colors.len)
  of 4:
    if mesh.tangents.len > 0:
      copyInto(unsafeAddr mesh.tangents[0], mesh.tangents.len * 4)
  of 5:
    if mesh.texcoords2.len > 0:
      copyInto(unsafeAddr mesh.texcoords2[0], mesh.texcoords2.len * 4)
  of 6:
    # raylib indices are unsigned short; ours are uint32. Accept both:
    # if dataSize matches the uint16 layout, expand; else copy raw.
    if dataSize + offset <= mesh.indices.len * 2 and
       dataSize != mesh.indices.len * 4:
      let src = cast[ptr UncheckedArray[uint16]](data)
      let startIdx = offset div 2
      for i in 0 ..< dataSize div 2:
        if startIdx + i < mesh.indices.len:
          mesh.indices[startIdx + i] = src[i].uint32
    elif mesh.indices.len > 0:
      copyInto(unsafeAddr mesh.indices[0], mesh.indices.len * 4)
  of 7:
    if mesh.boneIds.len > 0:
      copyInto(unsafeAddr mesh.boneIds[0], mesh.boneIds.len)
  of 8:
    if mesh.boneWeights.len > 0:
      copyInto(unsafeAddr mesh.boneWeights[0], mesh.boneWeights.len * 4)
  else: discard
  if index == 0 or index == 3:
    # Positions/colors changed: refresh the culling sphere and
    # the vertex-color opacity proof (vaoId cache, all copies).
    refreshMeshCache(mesh)
  # Keep the static GPU buffers in sync (no-op on the CPU path):
  # repack from the updated CPU arrays and replace the buffers
  # (the full layout only if it was already uploaded).
  if mesh.vaoId > 0 and not mesh.internalDynamic:
    let sb = staticMeshBuffer(mesh.vaoId)
    if sb.buf != nil:
      discard uploadPackedStatic(mesh)
    if sb.fullBuf != nil:
      discard uploadPackedStaticFull(mesh)

proc ExportMesh*(mesh: Mesh, fileName: string): bool =
  ## Export mesh data to file (.obj), returns true on success.
  if not fileName.toLowerAscii.endsWith(".obj"):
    logMsg("MESH: ExportMesh only supports .obj: " & fileName)
    return false
  var s = "# rayndl mesh exporter\n"
  s.add fmt"# Vertex Count:     {mesh.vertexCount}" & "\n"
  s.add fmt"# Triangle Count:   {mesh.triangleCount}" & "\n\ng mesh\n"
  for i in 0 ..< mesh.vertexCount:
    let v = meshVertex(mesh, i, false)
    s.add fmt"v {v.x:.6f} {v.y:.6f} {v.z:.6f}" & "\n"
  for i in 0 ..< mesh.vertexCount:
    let uv = if mesh.texcoords.len >= mesh.vertexCount * 2:
        vec2(mesh.texcoords[i * 2], mesh.texcoords[i * 2 + 1])
      else: vec2(0, 0)
    s.add fmt"vt {uv.x:.6f} {uv.y:.6f}" & "\n"
  for i in 0 ..< mesh.vertexCount:
    let n = if mesh.normals.len >= mesh.vertexCount * 3:
        vec3(mesh.normals[i * 3], mesh.normals[i * 3 + 1],
             mesh.normals[i * 3 + 2])
      else: vec3(0, 1, 0)
    s.add fmt"vn {n.x:.6f} {n.y:.6f} {n.z:.6f}" & "\n"
  for t in 0 ..< mesh.triangleCount:
    var idx: array[3, int]
    for k in 0 ..< 3:
      idx[k] = if mesh.indices.len > 0: mesh.indices[t * 3 + k].int
               else: t * 3 + k
    s.add fmt"f {idx[0]+1}/{idx[0]+1}/{idx[0]+1} " &
          fmt"{idx[1]+1}/{idx[1]+1}/{idx[1]+1} " &
          fmt"{idx[2]+1}/{idx[2]+1}/{idx[2]+1}" & "\n"
  try:
    writeFile(fileName, s)
    true
  except IOError:
    false

proc ExportMeshAsCode*(mesh: Mesh, fileName: string): bool =
  ## Export mesh as code file (.h) defining arrays of vertex
  ## attributes, in raylib's format.
  let base = fileName.extractFilename.changeFileExt("")
  var s = fmt"/* Mesh data for: {base} */" & "\n\n"
  s.add fmt"#define {base.toUpperAscii}_VERTEX_COUNT {mesh.vertexCount}" &
        "\n"
  s.add fmt"#define {base.toUpperAscii}_TRIANGLE_COUNT " &
        fmt"{mesh.triangleCount}" & "\n\n"
  proc floatArray(name: string, data: seq[float32]): string =
    result = fmt"static float {base}_{name}[] = {{" & "\n    "
    for i, v in data:
      result.add fmt"{v:.6f}f"
      if i < data.len - 1: result.add ", "
      if (i + 1) mod 6 == 0 and i < data.len - 1: result.add "\n    "
    result.add "\n};\n\n"
  s.add floatArray("vertices", mesh.vertices)
  if mesh.texcoords.len > 0: s.add floatArray("texcoords", mesh.texcoords)
  if mesh.normals.len > 0: s.add floatArray("normals", mesh.normals)
  if mesh.colors.len > 0:
    s.add fmt"static unsigned char {base}_colors[] = {{" & "\n    "
    for i, v in mesh.colors:
      s.add $v
      if i < mesh.colors.len - 1: s.add ", "
      if (i + 1) mod 12 == 0 and i < mesh.colors.len - 1:
        s.add "\n    "
    s.add "\n};\n\n"
  if mesh.indices.len > 0:
    s.add fmt"static unsigned int {base}_indices[] = {{" & "\n    "
    for i, v in mesh.indices:
      s.add $v
      if i < mesh.indices.len - 1: s.add ", "
      if (i + 1) mod 12 == 0 and i < mesh.indices.len - 1:
        s.add "\n    "
    s.add "\n};\n\n"
  try:
    writeFile(fileName, s)
    true
  except IOError:
    false

# ------------------------------------------------------------ model core
proc syncModelCounts(model: var Model) =
  model.meshCount = model.meshes.len
  model.materialCount = model.materials.len
  model.boneCount = model.bones.len
  if model.meshMaterial.len < model.meshes.len:
    model.meshMaterial.setLen(model.meshes.len)

proc LoadModelFromMesh*(mesh: Mesh): Model =
  ## Load model from generated mesh (default material). Uploads
  ## the mesh statically if it was not uploaded yet, as in raylib.
  result.transform = matIdentity()
  var m = mesh
  if m.vaoId == 0 and m.vertexCount > 0:
    UploadMesh(m, false)
  result.meshes = @[m]
  result.materials = @[LoadMaterialDefault()]
  result.meshMaterial = @[0]
  syncModelCounts(result)

proc IsModelValid*(model: Model): bool =
  ## Check if a model is valid (meshes/materials present and meshes
  ## uploaded, as in raylib).
  if model.meshes.len == 0 or model.materials.len == 0 or
     model.meshMaterial.len < model.meshes.len:
    return false
  for mesh in model.meshes:
    if mesh.vertices.len > 0 and mesh.vaoId == 0: return false
  true

proc UnloadModel*(model: var Model) =
  ## Unload model (including meshes) from memory. Material textures
  ## are NOT unloaded (raylib semantics: user may share them).
  for i in 0 ..< model.meshes.len:
    UnloadMesh(model.meshes[i])

proc GetModelBoundingBox*(model: Model): BoundingBox =
  ## Compute model bounding box limits (considers all meshes).
  ## model.transform is applied to the min/max corners (raylib
  ## behavior; exact for translation/scale, approximate for rotation).
  if model.meshes.len == 0: return BoundingBox()
  result = GetMeshBoundingBox(model.meshes[0])
  for i in 1 ..< model.meshes.len:
    let b = GetMeshBoundingBox(model.meshes[i])
    result.min = vec3(min(result.min.x, b.min.x),
                      min(result.min.y, b.min.y),
                      min(result.min.z, b.min.z))
    result.max = vec3(max(result.max.x, b.max.x),
                      max(result.max.y, b.max.y),
                      max(result.max.z, b.max.z))
  let tMin = xformPoint(model.transform, result.min)
  let tMax = xformPoint(model.transform, result.max)
  result.min = vec3(min(tMin.x, tMax.x), min(tMin.y, tMax.y),
                    min(tMin.z, tMax.z))
  result.max = vec3(max(tMin.x, tMax.x), max(tMin.y, tMax.y),
                    max(tMin.z, tMax.z))

proc drawModelInternal(model: Model, position, rotationAxis: Vector3,
                       rotationAngle: float32, scale: Vector3,
                       tint: Color, mode: DrawMode) =
  var transform = matTranslate(position.x, position.y, position.z)
  if rotationAngle != 0 and rotationAxis.length > 1e-9:
    transform = matMul(transform, matRotateAxis(rotationAxis,
                                                rotationAngle))
  transform = matMul(transform, matScale(scale.x, scale.y, scale.z))
  transform = matMul(transform, model.transform)
  for i, mesh in model.meshes:
    let matIdx = if i < model.meshMaterial.len: model.meshMaterial[i]
                 else: 0
    let material = if matIdx >= 0 and matIdx < model.materials.len:
        model.materials[matIdx]
      elif model.materials.len > 0: model.materials[0]
      else: LoadMaterialDefault()
    drawMeshInternal(mesh, material, transform, tint, mode)

proc DrawModel*(model: Model, position: Vector3, scale: float32,
                tint: Color) =
  ## Draw a model (with texture if set).
  drawModelInternal(model, position, vec3(0, 1, 0), 0,
                    vec3(scale, scale, scale), tint, dmSolid)

proc DrawModelEx*(model: Model, position, rotationAxis: Vector3,
                  rotationAngle: float32, scale: Vector3, tint: Color) =
  ## Draw a model with extended parameters.
  drawModelInternal(model, position, rotationAxis, rotationAngle, scale,
                    tint, dmSolid)

proc DrawModelWires*(model: Model, position: Vector3, scale: float32,
                     tint: Color) =
  ## Draw a model wires.
  drawModelInternal(model, position, vec3(0, 1, 0), 0,
                    vec3(scale, scale, scale), tint, dmWires)

proc DrawModelWiresEx*(model: Model, position, rotationAxis: Vector3,
                       rotationAngle: float32, scale: Vector3,
                       tint: Color) =
  ## Draw a model wires with extended parameters.
  drawModelInternal(model, position, rotationAxis, rotationAngle, scale,
                    tint, dmWires)

proc DrawModelPoints*(model: Model, position: Vector3, scale: float32,
                      tint: Color) =
  ## Draw a model as points.
  drawModelInternal(model, position, vec3(0, 1, 0), 0,
                    vec3(scale, scale, scale), tint, dmPoints)

proc DrawModelPointsEx*(model: Model, position, rotationAxis: Vector3,
                        rotationAngle: float32, scale: Vector3,
                        tint: Color) =
  ## Draw a model as points with extended parameters.
  drawModelInternal(model, position, rotationAxis, rotationAngle, scale,
                    tint, dmPoints)

# -------------------------------------------------------------- collisions
proc CheckCollisionSpheres*(center1: Vector3, radius1: float32,
                            center2: Vector3, radius2: float32): bool =
  ## Check collision between two spheres.
  let d = center2 - center1
  dot(d, d) <= (radius1 + radius2) * (radius1 + radius2)

proc CheckCollisionBoxes*(box1, box2: BoundingBox): bool =
  ## Check collision between two bounding boxes.
  box1.max.x >= box2.min.x and box1.min.x <= box2.max.x and
  box1.max.y >= box2.min.y and box1.min.y <= box2.max.y and
  box1.max.z >= box2.min.z and box1.min.z <= box2.max.z

proc CheckCollisionBoxSphere*(box: BoundingBox, center: Vector3,
                              radius: float32): bool =
  ## Check collision between box and sphere.
  var dmin = 0.0'f32
  if center.x < box.min.x: dmin += (center.x - box.min.x) ^ 2
  elif center.x > box.max.x: dmin += (center.x - box.max.x) ^ 2
  if center.y < box.min.y: dmin += (center.y - box.min.y) ^ 2
  elif center.y > box.max.y: dmin += (center.y - box.max.y) ^ 2
  if center.z < box.min.z: dmin += (center.z - box.min.z) ^ 2
  elif center.z > box.max.z: dmin += (center.z - box.max.z) ^ 2
  dmin <= radius * radius

proc GetRayCollisionSphere*(ray: Ray, center: Vector3,
                            radius: float32): RayCollision =
  ## Get collision info between ray and sphere.
  let oc = center - ray.position
  let tca = dot(oc, ray.direction)
  let d2 = dot(oc, oc) - tca * tca
  let r2 = radius * radius
  if d2 > r2: return RayCollision(hit: false)
  let thc = sqrt(r2 - d2)
  var dist = tca - thc
  if dist < 0:
    dist = tca + thc # origin inside: hit the far side
    if dist < 0: return RayCollision(hit: false)
    result.point = ray.position + ray.direction * dist
    result.normal = normalize(center - result.point) # raylib: inwards
  else:
    result.point = ray.position + ray.direction * dist
    result.normal = normalize(result.point - center)
  result.hit = true
  result.distance = dist

proc GetRayCollisionBox*(ray: Ray, box: BoundingBox): RayCollision =
  ## Get collision info between ray and box (slab method; negative
  ## distance when the origin is inside, as in raylib).
  let inside = ray.position.x > box.min.x and
               ray.position.x < box.max.x and
               ray.position.y > box.min.y and
               ray.position.y < box.max.y and
               ray.position.z > box.min.z and
               ray.position.z < box.max.z
  var dir = ray.direction
  if inside: dir = dir * -1.0'f32
  let inv = vec3(1.0'f32 / dir.x, 1.0'f32 / dir.y, 1.0'f32 / dir.z)
  let t0 = vec3((box.min.x - ray.position.x) * inv.x,
                (box.min.y - ray.position.y) * inv.y,
                (box.min.z - ray.position.z) * inv.z)
  let t1 = vec3((box.max.x - ray.position.x) * inv.x,
                (box.max.y - ray.position.y) * inv.y,
                (box.max.z - ray.position.z) * inv.z)
  let tmin = max(max(min(t0.x, t1.x), min(t0.y, t1.y)), min(t0.z, t1.z))
  let tmax = min(min(max(t0.x, t1.x), max(t0.y, t1.y)), max(t0.z, t1.z))
  if tmax < 0 or tmin > tmax:
    return RayCollision(hit: false)
  result.hit = true
  result.distance = tmin
  result.point = ray.position + dir * tmin
  # Normal from the dominant axis of center->point (raylib method).
  let center = (box.min + box.max) * 0.5'f32
  let size = box.max - box.min
  var n = vec3((result.point.x - center.x) * 2.01'f32 /
                 (if size.x == 0: 1.0'f32 else: size.x),
               (result.point.y - center.y) * 2.01'f32 /
                 (if size.y == 0: 1.0'f32 else: size.y),
               (result.point.z - center.z) * 2.01'f32 /
                 (if size.z == 0: 1.0'f32 else: size.z))
  n = vec3(n.x.int.float32, n.y.int.float32, n.z.int.float32)
  result.normal = normalize(n)
  if inside:
    result.distance = -result.distance
    result.normal = result.normal * -1.0'f32

proc GetRayCollisionTriangle*(ray: Ray, p1, p2, p3: Vector3):
    RayCollision =
  ## Get collision info between ray and triangle
  ## (Moller-Trumbore, double-sided like raylib).
  let e1 = p2 - p1
  let e2 = p3 - p1
  let pvec = cross(ray.direction, e2)
  let det = dot(e1, pvec)
  if abs(det) < 1e-9: return RayCollision(hit: false)
  let invDet = 1.0'f32 / det
  let tvec = ray.position - p1
  let u = dot(tvec, pvec) * invDet
  if u < 0 or u > 1: return RayCollision(hit: false)
  let qvec = cross(tvec, e1)
  let v = dot(ray.direction, qvec) * invDet
  if v < 0 or u + v > 1: return RayCollision(hit: false)
  let dist = dot(e2, qvec) * invDet
  if dist < 0: return RayCollision(hit: false)
  result.hit = true
  result.distance = dist
  result.point = ray.position + ray.direction * dist
  result.normal = normalize(cross(e1, e2))
  if dot(result.normal, ray.direction) > 0:
    result.normal = result.normal * -1.0'f32

proc GetRayCollisionQuad*(ray: Ray, p1, p2, p3, p4: Vector3):
    RayCollision =
  ## Get collision info between ray and quad (two triangles:
  ## p1-p2-p3 and p1-p3-p4, raylib order).
  result = GetRayCollisionTriangle(ray, p1, p2, p3)
  let second = GetRayCollisionTriangle(ray, p1, p3, p4)
  if second.hit and (not result.hit or second.distance < result.distance):
    result = second

proc GetRayCollisionMesh*(ray: Ray, meshIn: Mesh,
                          transform: Matrix): RayCollision =
  ## Get collision info between ray and mesh (nearest triangle hit;
  ## animated vertices are used when present, deformed on demand
  ## if UpdateModelAnimation left them dirty).
  var mesh = meshIn
  if mesh.internalAnimDirty:
    ensureAnimVertices(mesh)
  result = RayCollision(hit: false, distance: high(float32))
  let animated = mesh.animVertices.len >= mesh.vertexCount * 3 and
                 mesh.boneWeights.len > 0
  proc triIndex(t, k: int): int =
    if mesh.indices.len > 0: mesh.indices[t * 3 + k].int else: t * 3 + k
  for t in 0 ..< mesh.triangleCount:
    let ia = triIndex(t, 0)
    let ib = triIndex(t, 1)
    let ic = triIndex(t, 2)
    if ia >= mesh.vertexCount or ib >= mesh.vertexCount or
       ic >= mesh.vertexCount:
      continue
    let hit = GetRayCollisionTriangle(ray,
      xformPoint(transform, meshVertex(mesh, ia, animated)),
      xformPoint(transform, meshVertex(mesh, ib, animated)),
      xformPoint(transform, meshVertex(mesh, ic, animated)))
    if hit.hit and hit.distance < result.distance:
      result = hit
  if not result.hit:
    result.distance = 0

# -------------------------------------------------------------- animations
proc IsModelAnimationValid*(model: Model, anim: ModelAnimation): bool =
  ## Check model animation skeleton match (bone count and parents).
  if model.bones.len != anim.bones.len: return false
  for i in 0 ..< model.bones.len:
    if model.bones[i].parent != anim.bones[i].parent: return false
  true

proc ensureAnimVertices(mesh: var Mesh) =
  ## CPU-deform animVertices/animNormals from the current
  ## boneMatrices when they are dirty (weighted sum of bone
  ## matrices, exactly like raylib's UpdateModelAnimation).
  ## Called on demand by every library reader of the animated
  ## arrays (CPU draw path, wires/points, GetRayCollisionMesh);
  ## GPU-skinned draws never call it. Note Mesh is passed by
  ## value in the draw/collision APIs, so the deformation happens
  ## on the call's copy and the caller's mesh stays dirty: a CPU
  ## fallback draw re-deforms per call (the same work
  ## UpdateModelAnimation used to do up front), while reading
  ## mesh.animVertices directly after UpdateModelAnimation may
  ## return the previous pose until a library reader runs.
  if not mesh.internalAnimDirty: return
  mesh.internalAnimDirty = false
  if mesh.boneWeights.len == 0 or mesh.boneIds.len == 0: return
  if mesh.animVertices.len < mesh.vertexCount * 3:
    mesh.animVertices = newSeq[float32](mesh.vertexCount * 3)
  if mesh.animNormals.len < mesh.vertexCount * 3:
    mesh.animNormals = newSeq[float32](mesh.vertexCount * 3)
  for i in 0 ..< mesh.vertexCount:
    let v = meshVertex(mesh, i, false)
    let n = if mesh.normals.len >= mesh.vertexCount * 3:
        vec3(mesh.normals[i * 3], mesh.normals[i * 3 + 1],
             mesh.normals[i * 3 + 2])
      else: vec3(0, 1, 0)
    var av = vec3(0, 0, 0)
    var an = vec3(0, 0, 0)
    var totalWeight = 0.0'f32
    for j in 0 ..< 4:
      let w = mesh.boneWeights[i * 4 + j]
      if w == 0: continue
      let boneId = mesh.boneIds[i * 4 + j].int
      if boneId >= mesh.boneMatrices.len: continue
      let bm = mesh.boneMatrices[boneId]
      av = av + xformPoint(bm, v) * w
      an = an + xformNormal(bm, n) * w
      totalWeight += w
    if totalWeight == 0:
      av = v
      an = n
    mesh.animVertices[i * 3] = av.x
    mesh.animVertices[i * 3 + 1] = av.y
    mesh.animVertices[i * 3 + 2] = av.z
    let nn = normalize(an)
    mesh.animNormals[i * 3] = nn.x
    mesh.animNormals[i * 3 + 1] = nn.y
    mesh.animNormals[i * 3 + 2] = nn.z

proc UpdateModelAnimationBones*(model: var Model, anim: ModelAnimation,
                                frame: int) =
  ## Update model animated bone transform matrices for a given frame.
  ## boneMatrix = framePose * inverse(bindPose), both global TRS
  ## (raylib computes the same with a TRS formula). Stored in
  ## mesh.boneMatrices; animVertices/animNormals are marked dirty
  ## and CPU-deformed on demand (see ensureAnimVertices), while
  ## GPU-skinned draws read the bone matrices directly.
  if anim.frameCount == 0 or anim.framePoses.len == 0: return
  let f = ((frame mod anim.frameCount) + anim.frameCount) mod
          anim.frameCount
  if f >= anim.framePoses.len: return
  let pose = anim.framePoses[f]
  for mi in 0 ..< model.meshes.len:
    var mesh = addr model.meshes[mi]
    if mesh.boneCount == 0 and model.bones.len > 0:
      mesh.boneCount = model.bones.len
    if mesh.boneMatrices.len < mesh.boneCount:
      mesh.boneMatrices.setLen(mesh.boneCount)
    for boneId in 0 ..< min(mesh.boneCount, pose.len):
      if boneId < model.bindPose.len:
        mesh.boneMatrices[boneId] = matMul(
          transformToMatrix(pose[boneId]),
          matInvert(transformToMatrix(model.bindPose[boneId])))
      else:
        mesh.boneMatrices[boneId] = transformToMatrix(pose[boneId])
    if mesh.boneWeights.len > 0 and mesh.boneIds.len > 0:
      mesh.internalAnimDirty = true

proc UpdateModelAnimation*(model: var Model, anim: ModelAnimation,
                           frame: int) =
  ## Update model animation pose. Only the bone matrices are
  ## computed here: GPU-skinned draws (default material,
  ## fragment-only shaders and custom shaders declaring
  ## boneMatrices) pose the mesh on the GPU from the static
  ## buffers, and animVertices/animNormals are CPU-deformed on
  ## demand by the first library reader that needs them (CPU
  ## draw fallback, wires/points, GetRayCollisionMesh). Reading
  ## mesh.animVertices directly right after this call may return
  ## the previous pose; the arrays are kept allocated (bind pose
  ## until first deformed) so their length stays valid.
  UpdateModelAnimationBones(model, anim, frame)
  for mi in 0 ..< model.meshes.len:
    var mesh = addr model.meshes[mi]
    if mesh.boneWeights.len == 0 or mesh.boneIds.len == 0: continue
    if mesh.animVertices.len < mesh.vertexCount * 3:
      mesh.animVertices = mesh.vertices
      mesh.animVertices.setLen(mesh.vertexCount * 3)
    if mesh.animNormals.len < mesh.vertexCount * 3:
      mesh.animNormals = mesh.normals
      mesh.animNormals.setLen(mesh.vertexCount * 3)

proc UnloadModelAnimation*(anim: var ModelAnimation) =
  ## Unload animation data.
  anim.bones.setLen(0)
  anim.framePoses.setLen(0)
  anim.boneCount = 0
  anim.frameCount = 0

proc UnloadModelAnimations*(animations: var seq[ModelAnimation]) =
  ## Unload animation array data. (raylib: pointer + count.)
  for i in 0 ..< animations.len:
    UnloadModelAnimation(animations[i])

proc UnloadModelAnimations*(animations: var seq[ModelAnimation],
                            animCount: int) =
  for i in 0 ..< min(animCount, animations.len):
    UnloadModelAnimation(animations[i])

# ------------------------------------------------------------ file helpers
proc readFileBytes(fileName: string): seq[uint8] =
  try:
    let s = readFile(fileName)
    result = newSeq[uint8](s.len)
    if s.len > 0: copyMem(addr result[0], unsafeAddr s[0], s.len)
  except IOError:
    result = @[]

proc u8At(data: seq[uint8], off: int): uint8 =
  if off >= 0 and off < data.len: data[off] else: 0
proc u16At(data: seq[uint8], off: int): uint16 =
  u8At(data, off).uint16 or (u8At(data, off + 1).uint16 shl 8)
proc u32At(data: seq[uint8], off: int): uint32 =
  u16At(data, off).uint32 or (u16At(data, off + 2).uint32 shl 16)
proc i32At(data: seq[uint8], off: int): int32 = cast[int32](u32At(data, off))
proc f32At(data: seq[uint8], off: int): float32 =
  cast[float32](u32At(data, off))
proc f64At(data: seq[uint8], off: int): float64 =
  let lo = u32At(data, off).uint64
  let hi = u32At(data, off + 4).uint64
  cast[float64](lo or (hi shl 32))
proc strAt(data: seq[uint8], off: int, maxLen: int = -1): string =
  var i = off
  while i >= 0 and i < data.len and data[i] != 0 and
        (maxLen < 0 or i - off < maxLen):
    result.add data[i].char
    inc i
proc magicAt(data: seq[uint8], off: int, magic: string): bool =
  if off < 0 or off + magic.len > data.len: return false
  for i, c in magic:
    if data[off + i] != c.uint8: return false
  true

proc loadTextureRelative(baseDir, name: string): Texture2D =
  ## Load a texture by path relative to the model file (also tries
  ## the path as given, and just the file name inside baseDir).
  if name.len == 0: return Texture2D()
  let candidates = [baseDir / name, name, baseDir / name.extractFilename]
  for path in candidates:
    if fileExists(path):
      return LoadTexture(path)
  logMsg("TEXTURE: Failed to load texture: " & name)
  Texture2D()

proc colorFromFloats(r, g, b, a: float32): Color =
  Color(r: uint8(clamp(r, 0, 1) * 255), g: uint8(clamp(g, 0, 1) * 255),
        b: uint8(clamp(b, 0, 1) * 255), a: uint8(clamp(a, 0, 1) * 255))

# ---------------------------------------------------------------- OBJ / MTL
type MtlMaterial = object
  name: string
  material: Material

proc parseMtl(fileName: string): seq[MtlMaterial] =
  ## Parse a Wavefront .mtl file into raylib materials.
  let baseDir = fileName.parentDir
  var text: string
  try:
    text = readFile(fileName)
  except IOError:
    logMsg("MATERIAL: Failed to open MTL file: " & fileName)
    return @[]
  var cur = -1
  for rawLine in text.splitLines:
    let line = rawLine.strip
    if line.len == 0 or line[0] == '#': continue
    let parts = line.splitWhitespace
    if parts.len == 0: continue
    let key = parts[0]
    if key == "newmtl":
      result.add MtlMaterial(name: if parts.len > 1: parts[1] else: "",
                             material: LoadMaterialDefault())
      cur = result.len - 1
      continue
    if cur < 0: continue
    var mat = addr result[cur].material
    proc floats(n: int): seq[float32] =
      for i in 1 .. min(n, parts.len - 1):
        try: result.add parseFloat(parts[i]).float32
        except ValueError: result.add 0
    proc texName(): string =
      # map_* lines may carry options (-s u v w, -o ..., -bm f):
      # the file name is the last token.
      if parts.len > 1: parts[^1] else: ""
    case key
    of "Kd":
      let f = floats(3)
      if f.len == 3:
        mat.maps[MATERIAL_MAP_DIFFUSE.ord].color =
          colorFromFloats(f[0], f[1], f[2], 1)
    of "Ka":
      let f = floats(3)
      if f.len == 3:
        mat.maps[MATERIAL_MAP_OCCLUSION.ord].color =
          colorFromFloats(f[0], f[1], f[2], 1)
    of "Ks":
      let f = floats(3)
      if f.len == 3:
        mat.maps[MATERIAL_MAP_SPECULAR.ord].color =
          colorFromFloats(f[0], f[1], f[2], 1)
    of "Ke":
      let f = floats(3)
      if f.len == 3:
        mat.maps[MATERIAL_MAP_EMISSION.ord].color =
          colorFromFloats(f[0], f[1], f[2], 1)
    of "Ns":
      let f = floats(1)
      if f.len == 1:
        mat.maps[MATERIAL_MAP_NORMAL.ord].value = f[0] # raylib quirk
        mat.maps[MATERIAL_MAP_ROUGHNESS.ord].value =
          clamp(1.0'f32 - f[0] / 1000.0'f32, 0, 1)
    of "d":
      let f = floats(1)
      if f.len == 1:
        mat.maps[MATERIAL_MAP_DIFFUSE.ord].color.a =
          uint8(clamp(f[0], 0, 1) * 255)
    of "Tr":
      let f = floats(1)
      if f.len == 1:
        mat.maps[MATERIAL_MAP_DIFFUSE.ord].color.a =
          uint8(clamp(1.0'f32 - f[0], 0, 1) * 255)
    of "Pr":
      let f = floats(1)
      if f.len == 1: mat.maps[MATERIAL_MAP_ROUGHNESS.ord].value = f[0]
    of "Pm":
      let f = floats(1)
      if f.len == 1: mat.maps[MATERIAL_MAP_METALNESS.ord].value = f[0]
    of "map_Kd":
      mat.maps[MATERIAL_MAP_DIFFUSE.ord].texture =
        loadTextureRelative(baseDir, texName())
    of "map_Ks":
      mat.maps[MATERIAL_MAP_SPECULAR.ord].texture =
        loadTextureRelative(baseDir, texName())
    of "map_Ka":
      mat.maps[MATERIAL_MAP_OCCLUSION.ord].texture =
        loadTextureRelative(baseDir, texName())
    of "map_Ke":
      mat.maps[MATERIAL_MAP_EMISSION.ord].texture =
        loadTextureRelative(baseDir, texName())
    of "map_bump", "bump", "map_Bump":
      mat.maps[MATERIAL_MAP_NORMAL.ord].texture =
        loadTextureRelative(baseDir, texName())
    of "disp":
      mat.maps[MATERIAL_MAP_HEIGHT.ord].texture =
        loadTextureRelative(baseDir, texName())
    of "map_Pr":
      mat.maps[MATERIAL_MAP_ROUGHNESS.ord].texture =
        loadTextureRelative(baseDir, texName())
    of "map_Pm":
      mat.maps[MATERIAL_MAP_METALNESS.ord].texture =
        loadTextureRelative(baseDir, texName())
    else:
      discard # illum, Ni, Tf, sharpness, ...: stored nowhere in raylib

proc LoadMaterials*(fileName: string): seq[Material] =
  ## Load materials from model file (.mtl, as in raylib).
  if fileName.toLowerAscii.endsWith(".mtl"):
    for m in parseMtl(fileName):
      result.add m.material
  else:
    logMsg("MATERIAL: LoadMaterials only supports .mtl: " & fileName)

proc LoadMaterials*(fileName: string, materialCount: var int):
    seq[Material] =
  result = LoadMaterials(fileName)
  materialCount = result.len

proc loadObj(fileName: string): Model =
  ## Wavefront OBJ: shapes (o/g) and material changes split meshes,
  ## polygons are fan-triangulated, texcoord V is flipped and vertex
  ## colors default to white, all as in raylib. Vertex colors in
  ## `v x y z r g b` lines are honored (extension).
  var text: string
  try:
    text = readFile(fileName)
  except IOError:
    logMsg("MODEL: Unable to read obj file " & fileName)
    return Model(transform: matIdentity())
  let baseDir = fileName.parentDir
  var positions: seq[Vector3]
  var vertColors: seq[Color]
  var hasVertColors = false
  var texcoords: seq[Vector2]
  var normals: seq[Vector3]
  var materials: seq[MtlMaterial]
  # Meshes under construction, split by shape/material like raylib.
  var builders: seq[MeshBuilder]
  var builderMats: seq[int] # index into materials, -1 = default
  var curMat = -1
  var curBuilder = -1
  var needNewMesh = true
  proc ensureBuilder() =
    if needNewMesh or curBuilder < 0:
      builders.add MeshBuilder()
      builderMats.add curMat
      curBuilder = builders.len - 1
      needNewMesh = false
  proc resolve(idx, count: int): int =
    if idx > 0: idx - 1
    elif idx < 0: count + idx
    else: -1
  for rawLine in text.splitLines:
    let line = rawLine.strip
    if line.len == 0 or line[0] == '#': continue
    let parts = line.splitWhitespace
    if parts.len == 0: continue
    case parts[0]
    of "v":
      if parts.len >= 4:
        try:
          positions.add vec3(parseFloat(parts[1]).float32,
                             parseFloat(parts[2]).float32,
                             parseFloat(parts[3]).float32)
          if parts.len >= 7:
            hasVertColors = true
            vertColors.add colorFromFloats(
              parseFloat(parts[4]).float32, parseFloat(parts[5]).float32,
              parseFloat(parts[6]).float32, 1)
          else:
            vertColors.add WHITE
        except ValueError:
          discard
    of "vt":
      if parts.len >= 3:
        try:
          texcoords.add vec2(parseFloat(parts[1]).float32,
                             parseFloat(parts[2]).float32)
        except ValueError:
          discard
    of "vn":
      if parts.len >= 4:
        try:
          normals.add vec3(parseFloat(parts[1]).float32,
                           parseFloat(parts[2]).float32,
                           parseFloat(parts[3]).float32)
        except ValueError:
          discard
    of "mtllib":
      if parts.len >= 2:
        let mtlName = parts[1 .. ^1].join(" ")
        let mtlPath = if fileExists(baseDir / mtlName): baseDir / mtlName
                      else: mtlName
        for m in parseMtl(mtlPath):
          materials.add m
    of "usemtl":
      let name = if parts.len >= 2: parts[1] else: ""
      var found = -1
      for i, m in materials:
        if m.name == name: found = i; break
      if found != curMat:
        curMat = found
        # Material change starts a new mesh (raylib behavior), but
        # only once the current one has faces.
        if curBuilder >= 0 and builders[curBuilder].mesh.vertexCount > 0:
          needNewMesh = true
        elif curBuilder >= 0:
          builderMats[curBuilder] = curMat
    of "o", "g":
      if curBuilder >= 0 and builders[curBuilder].mesh.vertexCount > 0:
        needNewMesh = true
    of "f":
      if parts.len < 4: continue
      ensureBuilder()
      type Corner = tuple[pos, uv, normal: int]
      var corners: seq[Corner]
      for tok in parts[1 .. ^1]:
        let segs = tok.split('/')
        var c: Corner = (-1, -1, -1)
        try:
          if segs.len >= 1 and segs[0].len > 0:
            c.pos = resolve(parseInt(segs[0]), positions.len)
          if segs.len >= 2 and segs[1].len > 0:
            c.uv = resolve(parseInt(segs[1]), texcoords.len)
          if segs.len >= 3 and segs[2].len > 0:
            c.normal = resolve(parseInt(segs[2]), normals.len)
        except ValueError:
          discard
        corners.add c
      # Fan triangulation.
      for i in 1 ..< corners.len - 1:
        for c in [corners[0], corners[i], corners[i + 1]]:
          if c.pos < 0 or c.pos >= positions.len: continue
          let uv = if c.uv >= 0 and c.uv < texcoords.len:
              vec2(texcoords[c.uv].x, 1.0'f32 - texcoords[c.uv].y)
            else: vec2(0, 0)
          let n = if c.normal >= 0 and c.normal < normals.len:
              normals[c.normal]
            else: vec3(0, 0, 0) # filled by computeNormals below
          let col = if hasVertColors and c.pos < vertColors.len:
              vertColors[c.pos]
            else: WHITE
          builders[curBuilder].addVert(positions[c.pos], n, uv, col,
                                       withColor = true)
        inc builders[curBuilder].mesh.triangleCount
    else:
      discard # s, l, p, vp, ... ignored
  result.transform = matIdentity()
  for i, b in builders:
    if b.mesh.vertexCount == 0: continue
    var mesh = b.mesh
    # If any normal was missing (zero), recompute all from faces.
    var missingNormals = false
    for j in countup(0, mesh.normals.len - 3, 3):
      if mesh.normals[j] == 0 and mesh.normals[j + 1] == 0 and
         mesh.normals[j + 2] == 0:
        missingNormals = true
        break
    if missingNormals:
      mesh.normals.setLen(0)
    finalizeMesh(mesh)
    result.meshes.add mesh
    result.meshMaterial.add builderMats[i] # remapped below
  if materials.len > 0:
    for m in materials:
      result.materials.add m.material
    for i in 0 ..< result.meshMaterial.len:
      if result.meshMaterial[i] < 0:
        result.meshMaterial[i] = 0
  else:
    result.materials = @[LoadMaterialDefault()]
    for i in 0 ..< result.meshMaterial.len:
      result.meshMaterial[i] = 0
  syncModelCounts(result)

# ------------------------------------------------------------------- glTF
# ref object on purpose: the binary buffer is megabytes, and Nim
# seq assignment is a deep copy — a value GltfData (or a
# `let buf = g.buffers[i]`) copies the whole GLB buffer on every
# accessor read, which made robot.glb animations take >45 s.
type GltfData = ref object
  root: JsonNode
  buffers: seq[seq[uint8]]
  baseDir: string
  textures: seq[Texture2D] ## cached by image index, id 0 = not loaded
  textureLoaded: seq[bool]

proc jget(node: JsonNode, key: string): JsonNode =
  if node != nil and node.kind == JObject and node.hasKey(key):
    node[key]
  else:
    nil
proc jarr(node: JsonNode, key: string): seq[JsonNode] =
  ## Copy of the element list — fine for small arrays (nodes,
  ## materials); use jcount/jat for accessors/bufferViews, which
  ## number in the thousands and are read per accessor.
  let n = jget(node, key)
  if n != nil and n.kind == JArray: n.elems else: @[]
proc jcount(node: JsonNode, key: string): int =
  let n = jget(node, key)
  if n != nil and n.kind == JArray: n.elems.len else: 0
proc jat(node: JsonNode, key: string, i: int): JsonNode =
  let n = jget(node, key)
  if n != nil and n.kind == JArray and i >= 0 and i < n.elems.len:
    n.elems[i]
  else:
    nil
proc jint(node: JsonNode, key: string, default: int = 0): int =
  let n = jget(node, key)
  if n != nil and n.kind in {JInt, JFloat}: n.getInt else: default
proc jfloat(node: JsonNode, key: string, default: float32 = 0): float32 =
  let n = jget(node, key)
  if n != nil and n.kind in {JInt, JFloat}: n.getFloat.float32
  else: default
proc jstr(node: JsonNode, key: string): string =
  let n = jget(node, key)
  if n != nil and n.kind == JString: n.getStr else: ""
proc jfloats(node: JsonNode): seq[float32] =
  if node != nil and node.kind == JArray:
    for e in node.elems:
      result.add e.getFloat.float32

proc decodeDataUri(uri: string): seq[uint8] =
  ## data:[mime][;base64],payload
  let comma = uri.find(',')
  if comma < 0: return @[]
  let header = uri[0 ..< comma]
  let payload = uri[comma + 1 .. ^1]
  if header.contains("base64"):
    let decoded = decode(payload)
    result = newSeq[uint8](decoded.len)
    if decoded.len > 0:
      copyMem(addr result[0], unsafeAddr decoded[0], decoded.len)
  else:
    # Percent-encoded text payload.
    var i = 0
    while i < payload.len:
      if payload[i] == '%' and i + 2 < payload.len:
        try:
          result.add parseHexInt(payload[i + 1 .. i + 2]).uint8
          i += 3
          continue
        except ValueError:
          discard
      result.add payload[i].uint8
      inc i

proc decodeUrl(s: string): string

proc loadGltfData(fileName: string): GltfData =
  result = GltfData()
  result.baseDir = fileName.parentDir
  let data = readFileBytes(fileName)
  if data.len == 0:
    logMsg("MODEL: Failed to read glTF file: " & fileName)
    return
  var jsonText = ""
  var binChunk: seq[uint8]
  if magicAt(data, 0, "glTF"):
    # GLB container.
    if data.len < 20:
      logMsg("MODEL: Invalid GLB file: " & fileName)
      return
    var off = 12
    while off + 8 <= data.len:
      let chunkLen = u32At(data, off).int
      let chunkType = u32At(data, off + 4)
      if off + 8 + chunkLen > data.len: break
      if chunkType == 0x4E4F534A'u32: # JSON
        jsonText = newString(chunkLen)
        if chunkLen > 0:
          copyMem(addr jsonText[0], unsafeAddr data[off + 8], chunkLen)
      elif chunkType == 0x004E4942'u32: # BIN\0
        binChunk = data[off + 8 ..< off + 8 + chunkLen]
      off += 8 + chunkLen
  else:
    jsonText = newString(data.len)
    copyMem(addr jsonText[0], unsafeAddr data[0], data.len)
  try:
    result.root = parseJson(jsonText)
  except JsonParsingError, ValueError:
    logMsg("MODEL: Failed to parse glTF JSON: " & fileName)
    result.root = nil
    return
  for buf in jarr(result.root, "buffers"):
    let uri = jstr(buf, "uri")
    if uri.len == 0:
      result.buffers.add binChunk
    elif uri.startsWith("data:"):
      result.buffers.add decodeDataUri(uri)
    else:
      let path = result.baseDir / decodeUrl(uri)
      result.buffers.add readFileBytes(path)
  let imageCount = jarr(result.root, "images").len
  result.textures = newSeq[Texture2D](imageCount)
  result.textureLoaded = newSeq[bool](imageCount)

proc decodeUrl(s: string): string =
  var i = 0
  while i < s.len:
    if s[i] == '%' and i + 2 < s.len:
      try:
        result.add parseHexInt(s[i + 1 .. i + 2]).char
        i += 3
        continue
      except ValueError:
        discard
    result.add s[i]
    inc i

proc gltfComponentSize(componentType: int): int =
  case componentType
  of 5120, 5121: 1
  of 5122, 5123: 2
  of 5125, 5126: 4
  else: 0

proc gltfTypeComponents(typeName: string): int =
  case typeName
  of "SCALAR": 1
  of "VEC2": 2
  of "VEC3": 3
  of "VEC4", "MAT2": 4
  of "MAT3": 9
  of "MAT4": 16
  else: 0

proc gltfReadAccessor(g: GltfData, accessorIdx: int): seq[float32] =
  ## Read an accessor as floats (normalized integers converted).
  if accessorIdx < 0 or accessorIdx >= jcount(g.root, "accessors"):
    return @[]
  let acc = jat(g.root, "accessors", accessorIdx)
  let componentType = jint(acc, "componentType")
  let count = jint(acc, "count")
  let comps = gltfTypeComponents(jstr(acc, "type"))
  let normalized = jget(acc, "normalized") != nil and
                   jget(acc, "normalized").getBool
  if comps == 0 or count == 0: return @[]
  result = newSeq[float32](count * comps)
  let bvIdx = jint(acc, "bufferView", -1)
  if bvIdx >= 0 and bvIdx < jcount(g.root, "bufferViews"):
    let bv = jat(g.root, "bufferViews", bvIdx)
    let bufferIdx = jint(bv, "buffer")
    if bufferIdx >= 0 and bufferIdx < g.buffers.len:
      # Template, not `let`: binding the seq would deep-copy the
      # whole binary buffer on every accessor read.
      template buf: untyped = g.buffers[bufferIdx]
      let compSize = gltfComponentSize(componentType)
      let stride = jint(bv, "byteStride", comps * compSize)
      let base = jint(bv, "byteOffset") + jint(acc, "byteOffset")
      for i in 0 ..< count:
        for c in 0 ..< comps:
          let off = base + i * stride + c * compSize
          var v = 0.0'f32
          case componentType
          of 5120: # BYTE
            v = cast[int8](u8At(buf, off)).float32
            if normalized: v = max(v / 127.0'f32, -1.0'f32)
          of 5121: # UNSIGNED_BYTE
            v = u8At(buf, off).float32
            if normalized: v /= 255.0'f32
          of 5122: # SHORT
            v = cast[int16](u16At(buf, off)).float32
            if normalized: v = max(v / 32767.0'f32, -1.0'f32)
          of 5123: # UNSIGNED_SHORT
            v = u16At(buf, off).float32
            if normalized: v /= 65535.0'f32
          of 5125: # UNSIGNED_INT
            v = u32At(buf, off).float32
            if normalized: v /= 4294967295.0'f32
          of 5126: # FLOAT
            v = f32At(buf, off)
          else: discard
          result[i * comps + c] = v
  # Sparse accessor overrides.
  let sparse = jget(acc, "sparse")
  if sparse != nil:
    let sparseCount = jint(sparse, "count")
    let indicesNode = jget(sparse, "indices")
    let valuesNode = jget(sparse, "values")
    if indicesNode != nil and valuesNode != nil:
      # Read sparse indices/values through temporary accessors.
      proc readSparsePart(part: JsonNode, compType, comps: int):
          seq[float32] =
        let bvIdx2 = jint(part, "bufferView", -1)
        if bvIdx2 < 0 or bvIdx2 >= jcount(g.root, "bufferViews"):
          return @[]
        let bv = jat(g.root, "bufferViews", bvIdx2)
        let bufferIdx = jint(bv, "buffer")
        if bufferIdx < 0 or bufferIdx >= g.buffers.len: return @[]
        template buf: untyped = g.buffers[bufferIdx]
        let compSize = gltfComponentSize(compType)
        let base = jint(bv, "byteOffset") + jint(part, "byteOffset")
        result = newSeq[float32](sparseCount * comps)
        for i in 0 ..< sparseCount * comps:
          let off = base + i * compSize
          result[i] = case compType
            of 5121: u8At(buf, off).float32
            of 5123: u16At(buf, off).float32
            of 5125: u32At(buf, off).float32
            of 5126: f32At(buf, off)
            else: 0.0'f32
      let sIdx = readSparsePart(indicesNode,
                                jint(indicesNode, "componentType"), 1)
      let sVal = readSparsePart(valuesNode, componentType, comps)
      for i in 0 ..< min(sparseCount, sIdx.len):
        let target = sIdx[i].int
        if target >= 0 and target < count:
          for c in 0 ..< comps:
            if i * comps + c < sVal.len:
              var v = sVal[i * comps + c]
              if normalized:
                case componentType
                of 5120: v = max(v / 127.0'f32, -1.0'f32)
                of 5121: v /= 255.0'f32
                of 5122: v = max(v / 32767.0'f32, -1.0'f32)
                of 5123: v /= 65535.0'f32
                else: discard
              result[target * comps + c] = v

proc gltfTexture(g: var GltfData, textureIdx: int): Texture2D =
  ## Resolve textures[i].source image to a GPU texture (cached).
  let textures = jarr(g.root, "textures")
  if textureIdx < 0 or textureIdx >= textures.len: return Texture2D()
  let imageIdx = jint(textures[textureIdx], "source", -1)
  let images = jarr(g.root, "images")
  if imageIdx < 0 or imageIdx >= images.len: return Texture2D()
  if g.textureLoaded[imageIdx]:
    return g.textures[imageIdx]
  g.textureLoaded[imageIdx] = true
  let image = images[imageIdx]
  let uri = jstr(image, "uri")
  var img: Image
  if uri.startsWith("data:"):
    let bytes = decodeDataUri(uri)
    if bytes.len > 0:
      img = LoadImageFromMemory(".png", bytes)
  elif uri.len > 0:
    img = LoadImage(g.baseDir / decodeUrl(uri))
  else:
    let bvIdx = jint(image, "bufferView", -1)
    if bvIdx >= 0 and bvIdx < jcount(g.root, "bufferViews"):
      let bv = jat(g.root, "bufferViews", bvIdx)
      let bufferIdx = jint(bv, "buffer")
      if bufferIdx >= 0 and bufferIdx < g.buffers.len:
        let start = jint(bv, "byteOffset")
        let length = jint(bv, "byteLength")
        template buf: untyped = g.buffers[bufferIdx]
        if start >= 0 and length > 0 and start + length <= buf.len:
          img = LoadImageFromMemory(".png", buf[start ..< start + length])
  if img.width > 0:
    result = LoadTextureFromImage(img)
    UnloadImage(img)
    g.textures[imageIdx] = result

proc gltfNodeLocalMatrix(node: JsonNode): Matrix =
  let m = jfloats(jget(node, "matrix"))
  if m.len == 16:
    var a: array[16, float32]
    for i in 0 ..< 16: a[i] = m[i]
    return matFromArray(a)
  let t = jfloats(jget(node, "translation"))
  let r = jfloats(jget(node, "rotation"))
  let s = jfloats(jget(node, "scale"))
  let tr = Transform(
    translation: if t.len == 3: vec3(t[0], t[1], t[2]) else: vec3(0, 0, 0),
    rotation: if r.len == 4: vec4(r[0], r[1], r[2], r[3])
              else: vec4(0, 0, 0, 1),
    scale: if s.len == 3: vec3(s[0], s[1], s[2]) else: vec3(1, 1, 1))
  transformToMatrix(tr)

proc gltfNodeParents(g: GltfData): seq[int] =
  let nodes = jarr(g.root, "nodes")
  result = newSeq[int](nodes.len)
  for i in 0 ..< nodes.len: result[i] = -1
  for i, node in nodes:
    for child in jarr(node, "children"):
      let c = child.getInt
      if c >= 0 and c < nodes.len:
        result[c] = i

proc gltfNodeWorldMatrix(g: GltfData, parents: seq[int],
                         nodeIdx: int): Matrix =
  let nodes = jarr(g.root, "nodes")
  result = matIdentity()
  var chain: seq[int]
  var cur = nodeIdx
  while cur >= 0 and cur < nodes.len:
    chain.add cur
    cur = parents[cur]
  for i in countdown(chain.len - 1, 0):
    result = matMul(result, gltfNodeLocalMatrix(nodes[chain[i]]))

proc gltfSkinBones(g: GltfData): tuple[bones: seq[BoneInfo],
                                       joints: seq[int]] =
  ## First skin only (raylib limitation).
  let skins = jarr(g.root, "skins")
  if skins.len == 0: return (@[], @[])
  let nodes = jarr(g.root, "nodes")
  let parents = gltfNodeParents(g)
  for j in jarr(skins[0], "joints"):
    result.joints.add j.getInt
  for joint in result.joints:
    var parentBone = -1
    if joint >= 0 and joint < parents.len:
      let p = parents[joint]
      for i, j2 in result.joints:
        if j2 == p: parentBone = i; break
    let name = if joint >= 0 and joint < nodes.len:
        jstr(nodes[joint], "name")
      else: ""
    result.bones.add BoneInfo(name: name, parent: parentBone)

proc loadGltf(fileName: string): Model =
  var g = loadGltfData(fileName)
  result.transform = matIdentity()
  if g.root == nil: return
  let nodes = jarr(g.root, "nodes")
  let parents = gltfNodeParents(g)
  # Materials: index 0 is the default, glTF materials follow (raylib).
  result.materials = @[LoadMaterialDefault()]
  for matNode in jarr(g.root, "materials"):
    var mat = LoadMaterialDefault()
    let pbr = jget(matNode, "pbrMetallicRoughness")
    if pbr != nil:
      let baseColor = jfloats(jget(pbr, "baseColorFactor"))
      if baseColor.len == 4:
        mat.maps[MATERIAL_MAP_ALBEDO.ord].color =
          colorFromFloats(baseColor[0], baseColor[1], baseColor[2],
                          baseColor[3])
      let bct = jget(pbr, "baseColorTexture")
      if bct != nil:
        mat.maps[MATERIAL_MAP_ALBEDO.ord].texture =
          gltfTexture(g, jint(bct, "index", -1))
      mat.maps[MATERIAL_MAP_METALNESS.ord].value =
        jfloat(pbr, "metallicFactor", 1)
      mat.maps[MATERIAL_MAP_ROUGHNESS.ord].value =
        jfloat(pbr, "roughnessFactor", 1)
      let mrt = jget(pbr, "metallicRoughnessTexture")
      if mrt != nil:
        let tex = gltfTexture(g, jint(mrt, "index", -1))
        mat.maps[MATERIAL_MAP_METALNESS.ord].texture = tex
        mat.maps[MATERIAL_MAP_ROUGHNESS.ord].texture = tex
    let normalTex = jget(matNode, "normalTexture")
    if normalTex != nil:
      mat.maps[MATERIAL_MAP_NORMAL.ord].texture =
        gltfTexture(g, jint(normalTex, "index", -1))
      mat.maps[MATERIAL_MAP_NORMAL.ord].value =
        jfloat(normalTex, "scale", 1)
    let occTex = jget(matNode, "occlusionTexture")
    if occTex != nil:
      mat.maps[MATERIAL_MAP_OCCLUSION.ord].texture =
        gltfTexture(g, jint(occTex, "index", -1))
      mat.maps[MATERIAL_MAP_OCCLUSION.ord].value =
        jfloat(occTex, "strength", 1)
    let emissive = jfloats(jget(matNode, "emissiveFactor"))
    if emissive.len == 3:
      mat.maps[MATERIAL_MAP_EMISSION.ord].color =
        colorFromFloats(emissive[0], emissive[1], emissive[2], 1)
    let emissiveTex = jget(matNode, "emissiveTexture")
    if emissiveTex != nil:
      mat.maps[MATERIAL_MAP_EMISSION.ord].texture =
        gltfTexture(g, jint(emissiveTex, "index", -1))
    result.materials.add mat
  # Skin / bones.
  let (bones, joints) = gltfSkinBones(g)
  result.bones = bones
  if joints.len > 0:
    let skins = jarr(g.root, "skins")
    let ibmIdx = jint(skins[0], "inverseBindMatrices", -1)
    let ibm = if ibmIdx >= 0: gltfReadAccessor(g, ibmIdx) else: @[]
    for i, joint in joints:
      var world: Matrix
      if ibm.len >= (i + 1) * 16:
        var a: array[16, float32]
        for k in 0 ..< 16: a[k] = ibm[i * 16 + k]
        world = matInvert(matFromArray(a))
      else:
        world = gltfNodeWorldMatrix(g, parents, joint)
      result.bindPose.add matDecompose(world)
  # Meshes: every primitive of every node becomes a Mesh, with the
  # node world transform baked into the vertices (raylib behavior).
  let meshes = jarr(g.root, "meshes")
  for nodeIdx, node in nodes:
    let meshIdx = jint(node, "mesh", -1)
    if meshIdx < 0 or meshIdx >= meshes.len: continue
    let nodeWorld = gltfNodeWorldMatrix(g, parents, nodeIdx)
    for prim in jarr(meshes[meshIdx], "primitives"):
      let mode = jint(prim, "mode", 4)
      if mode notin {4, 5, 6}: continue # triangles / strip / fan
      let attrs = jget(prim, "attributes")
      if attrs == nil: continue
      let posIdx = jint(attrs, "POSITION", -1)
      if posIdx < 0: continue
      # Skinned vertices stay in mesh-local space: skinning applies
      # jointWorld * inverseBindMatrix, which already yields world
      # space. Baking the mesh node world here double-transforms
      # rigs whose mesh/rig nodes carry scale/rotation (Sketchfab).
      let world = if jint(attrs, "JOINTS_0", -1) >= 0 and
                     joints.len > 0: matIdentity()
                  else: nodeWorld
      let positions = gltfReadAccessor(g, posIdx)
      let vertexCount = positions.len div 3
      if vertexCount == 0: continue
      var mesh: Mesh
      mesh.vertexCount = vertexCount
      mesh.vertices = newSeq[float32](vertexCount * 3)
      for i in 0 ..< vertexCount:
        let p = xformPoint(world, vec3(positions[i * 3],
                                       positions[i * 3 + 1],
                                       positions[i * 3 + 2]))
        mesh.vertices[i * 3] = p.x
        mesh.vertices[i * 3 + 1] = p.y
        mesh.vertices[i * 3 + 2] = p.z
      let normalIdx = jint(attrs, "NORMAL", -1)
      if normalIdx >= 0:
        let normals = gltfReadAccessor(g, normalIdx)
        if normals.len >= vertexCount * 3:
          mesh.normals = newSeq[float32](vertexCount * 3)
          for i in 0 ..< vertexCount:
            let n = normalize(xformNormal(world,
              vec3(normals[i * 3], normals[i * 3 + 1],
                   normals[i * 3 + 2])))
            mesh.normals[i * 3] = n.x
            mesh.normals[i * 3 + 1] = n.y
            mesh.normals[i * 3 + 2] = n.z
      let uvIdx = jint(attrs, "TEXCOORD_0", -1)
      if uvIdx >= 0:
        let uvs = gltfReadAccessor(g, uvIdx)
        if uvs.len >= vertexCount * 2:
          mesh.texcoords = uvs[0 ..< vertexCount * 2]
      let uv2Idx = jint(attrs, "TEXCOORD_1", -1)
      if uv2Idx >= 0:
        let uvs = gltfReadAccessor(g, uv2Idx)
        if uvs.len >= vertexCount * 2:
          mesh.texcoords2 = uvs[0 ..< vertexCount * 2]
      let colorIdx = jint(attrs, "COLOR_0", -1)
      if colorIdx >= 0:
        let colors = gltfReadAccessor(g, colorIdx)
        let comps = if colors.len >= vertexCount * 4: 4
                    elif colors.len >= vertexCount * 3: 3
                    else: 0
        if comps > 0:
          mesh.colors = newSeq[uint8](vertexCount * 4)
          for i in 0 ..< vertexCount:
            let c = colorFromFloats(colors[i * comps],
                                    colors[i * comps + 1],
                                    colors[i * comps + 2],
                                    if comps == 4: colors[i * comps + 3]
                                    else: 1)
            mesh.colors[i * 4] = c.r
            mesh.colors[i * 4 + 1] = c.g
            mesh.colors[i * 4 + 2] = c.b
            mesh.colors[i * 4 + 3] = c.a
      let tangentIdx = jint(attrs, "TANGENT", -1)
      if tangentIdx >= 0:
        let tangents = gltfReadAccessor(g, tangentIdx)
        if tangents.len >= vertexCount * 4:
          mesh.tangents = newSeq[float32](vertexCount * 4)
          for i in 0 ..< vertexCount:
            let t = normalize(xformNormal(world,
              vec3(tangents[i * 4], tangents[i * 4 + 1],
                   tangents[i * 4 + 2])))
            mesh.tangents[i * 4] = t.x
            mesh.tangents[i * 4 + 1] = t.y
            mesh.tangents[i * 4 + 2] = t.z
            mesh.tangents[i * 4 + 3] = tangents[i * 4 + 3]
      let jointsIdx = jint(attrs, "JOINTS_0", -1)
      let weightsIdx = jint(attrs, "WEIGHTS_0", -1)
      if jointsIdx >= 0 and weightsIdx >= 0 and joints.len > 0:
        let jointData = gltfReadAccessor(g, jointsIdx)
        let weightData = gltfReadAccessor(g, weightsIdx)
        if jointData.len >= vertexCount * 4 and
           weightData.len >= vertexCount * 4:
          mesh.boneIds = newSeq[uint8](vertexCount * 4)
          mesh.boneWeights = newSeq[float32](vertexCount * 4)
          for i in 0 ..< vertexCount * 4:
            mesh.boneIds[i] = clamp(jointData[i].int, 0, 255).uint8
            mesh.boneWeights[i] = weightData[i]
          mesh.boneCount = joints.len
          mesh.boneMatrices = newSeq[Matrix](joints.len)
          for i in 0 ..< joints.len:
            mesh.boneMatrices[i] = matIdentity()
          mesh.animVertices = mesh.vertices
          if mesh.normals.len > 0:
            mesh.animNormals = mesh.normals
      # Indices (convert strip/fan to triangles).
      var rawIndices: seq[uint32]
      let indicesIdx = jint(prim, "indices", -1)
      if indicesIdx >= 0:
        for v in gltfReadAccessor(g, indicesIdx):
          rawIndices.add v.uint32
      else:
        for i in 0 ..< vertexCount:
          rawIndices.add i.uint32
      case mode
      of 4:
        mesh.indices = rawIndices
      of 5: # triangle strip
        for i in 0 ..< rawIndices.len - 2:
          if i mod 2 == 0:
            mesh.indices.add [rawIndices[i], rawIndices[i + 1],
                              rawIndices[i + 2]]
          else:
            mesh.indices.add [rawIndices[i + 1], rawIndices[i],
                              rawIndices[i + 2]]
      of 6: # triangle fan
        for i in 1 ..< rawIndices.len - 1:
          mesh.indices.add [rawIndices[0], rawIndices[i],
                            rawIndices[i + 1]]
      else: discard
      mesh.triangleCount = mesh.indices.len div 3
      finalizeMesh(mesh)
      result.meshes.add mesh
      let matIdx = jint(prim, "material", -1)
      result.meshMaterial.add(if matIdx >= 0: matIdx + 1 else: 0)
  syncModelCounts(result)

proc quatSlerp(a, b: Quaternion, t: float32): Quaternion =
  var bb = b
  var d = a.x * b.x + a.y * b.y + a.z * b.z + a.w * b.w
  if d < 0:
    bb = vec4(-b.x, -b.y, -b.z, -b.w)
    d = -d
  if d > 0.9995:
    return quatNormalize(vec4(a.x + (bb.x - a.x) * t,
                              a.y + (bb.y - a.y) * t,
                              a.z + (bb.z - a.z) * t,
                              a.w + (bb.w - a.w) * t))
  let theta = arccos(clamp(d, -1, 1))
  let sinTheta = sin(theta)
  let wa = sin((1 - t) * theta) / sinTheta
  let wb = sin(t * theta) / sinTheta
  vec4(a.x * wa + bb.x * wb, a.y * wa + bb.y * wb,
       a.z * wa + bb.z * wb, a.w * wa + bb.w * wb)

proc loadGltfAnimations(fileName: string): seq[ModelAnimation] =
  var g = loadGltfData(fileName)
  if g.root == nil: return @[]
  let (bones, joints) = gltfSkinBones(g)
  if joints.len == 0: return @[]
  let nodes = jarr(g.root, "nodes")
  for animNode in jarr(g.root, "animations"):
    var anim: ModelAnimation
    anim.name = jstr(animNode, "name")
    anim.bones = bones
    anim.boneCount = bones.len
    let samplers = jarr(animNode, "samplers")
    # Per-bone channels: (sampler index) for translation/rotation/scale.
    type Channels = object
      translation, rotation, scale: int
    var channels = newSeq[Channels](bones.len)
    for i in 0 ..< bones.len:
      channels[i] = Channels(translation: -1, rotation: -1, scale: -1)
    var duration = 0.0'f32
    for channel in jarr(animNode, "channels"):
      let target = jget(channel, "target")
      if target == nil: continue
      let nodeIdx = jint(target, "node", -1)
      var boneIdx = -1
      for i, joint in joints:
        if joint == nodeIdx: boneIdx = i; break
      if boneIdx < 0: continue
      let samplerIdx = jint(channel, "sampler", -1)
      if samplerIdx < 0 or samplerIdx >= samplers.len: continue
      case jstr(target, "path")
      of "translation": channels[boneIdx].translation = samplerIdx
      of "rotation": channels[boneIdx].rotation = samplerIdx
      of "scale": channels[boneIdx].scale = samplerIdx
      else: continue
      # Duration from the input accessor's declared max (glTF
      # requires min/max on animation inputs); reading every
      # channel's times here doubled the accessor work.
      let inputAcc = jat(g.root, "accessors",
                         jint(samplers[samplerIdx], "input", -1))
      let maxVals = jfloats(jget(inputAcc, "max"))
      if maxVals.len > 0:
        duration = max(duration, maxVals[0])
      else:
        let times = gltfReadAccessor(g, jint(samplers[samplerIdx],
                                             "input", -1))
        if times.len > 0:
          duration = max(duration, times[^1])
    const AnimDelayMs = 17.0'f32 # ~60 fps, as in raylib
    anim.frameCount = int(duration * 1000.0'f32 / AnimDelayMs) + 1
    # Cache sampler data.
    type SamplerData = object
      times, values: seq[float32]
      interpolation: string
    var samplerData = newSeq[SamplerData](samplers.len)
    for i, sampler in samplers:
      samplerData[i].times = gltfReadAccessor(g, jint(sampler, "input", -1))
      samplerData[i].values = gltfReadAccessor(g,
                                              jint(sampler, "output", -1))
      samplerData[i].interpolation = jstr(sampler, "interpolation")
      if samplerData[i].interpolation.len == 0:
        samplerData[i].interpolation = "LINEAR"
    proc sampleAt(sd: SamplerData, time: float32, comps: int,
                  isRotation: bool): seq[float32] =
      if sd.times.len == 0 or sd.values.len == 0: return @[]
      let cubic = sd.interpolation == "CUBICSPLINE"
      let stride = if cubic: comps * 3 else: comps
      proc keyValue(k: int): seq[float32] =
        let base = k * stride + (if cubic: comps else: 0)
        if base + comps <= sd.values.len:
          sd.values[base ..< base + comps]
        else:
          newSeq[float32](comps)
      if time <= sd.times[0]: return keyValue(0)
      if time >= sd.times[^1]: return keyValue(sd.times.len - 1)
      var k = 0
      while k < sd.times.len - 2 and sd.times[k + 1] < time:
        inc k
      let t0 = sd.times[k]
      let t1 = sd.times[k + 1]
      let t = if t1 > t0: (time - t0) / (t1 - t0) else: 0.0'f32
      if sd.interpolation == "STEP":
        return keyValue(k)
      let v0 = keyValue(k)
      let v1 = keyValue(k + 1)
      if cubic:
        # Cubic Hermite spline with in/out tangents.
        let dt = t1 - t0
        result = newSeq[float32](comps)
        for c in 0 ..< comps:
          let outTangent = sd.values[k * stride + 2 * comps + c] * dt
          let inTangent = sd.values[(k + 1) * stride + c] * dt
          let t2 = t * t
          let t3 = t2 * t
          result[c] = (2 * t3 - 3 * t2 + 1) * v0[c] +
                      (t3 - 2 * t2 + t) * outTangent +
                      (-2 * t3 + 3 * t2) * v1[c] +
                      (t3 - t2) * inTangent
        if isRotation and comps == 4:
          let q = quatNormalize(vec4(result[0], result[1], result[2],
                                     result[3]))
          result = @[q.x, q.y, q.z, q.w]
        return
      if isRotation and comps == 4:
        let q = quatSlerp(vec4(v0[0], v0[1], v0[2], v0[3]),
                          vec4(v1[0], v1[1], v1[2], v1[3]), t)
        return @[q.x, q.y, q.z, q.w]
      result = newSeq[float32](comps)
      for c in 0 ..< comps:
        result[c] = v0[c] + (v1[c] - v0[c]) * t
    # Ancestor world matrix above each bone's root joint (rig root
    # scale/rotation from FBX conversions must be part of the pose).
    let parents = gltfNodeParents(g)
    var ancestorMats = newSeq[Matrix](bones.len)
    for boneIdx, joint in joints:
      var root = joint
      while root >= 0 and root < parents.len and parents[root] >= 0 and
            parents[root] in joints:
        root = parents[root]
      let anc = if root >= 0 and root < parents.len: parents[root]
                else: -1
      ancestorMats[boneIdx] = if anc >= 0:
          gltfNodeWorldMatrix(g, parents, anc)
        else: matIdentity()
    # Node base transforms, parsed once per animation instead of
    # per bone per frame.
    var basePose = newSeq[Transform](bones.len)
    for boneIdx, joint in joints:
      let node = if joint >= 0 and joint < nodes.len: nodes[joint]
                 else: nil
      let t0 = jfloats(jget(node, "translation"))
      let r0 = jfloats(jget(node, "rotation"))
      let s0 = jfloats(jget(node, "scale"))
      basePose[boneIdx] = Transform(
        translation: if t0.len == 3: vec3(t0[0], t0[1], t0[2])
                     else: vec3(0, 0, 0),
        rotation: if r0.len == 4: vec4(r0[0], r0[1], r0[2], r0[3])
                  else: vec4(0, 0, 0, 1),
        scale: if s0.len == 3: vec3(s0[0], s0[1], s0[2])
               else: vec3(1, 1, 1))
    for frame in 0 ..< anim.frameCount:
      let time = frame.float32 * AnimDelayMs / 1000.0'f32
      var pose = newSeq[Transform](bones.len)
      for boneIdx in 0 ..< joints.len:
        var tr = basePose[boneIdx]
        let ch = channels[boneIdx]
        if ch.translation >= 0:
          let v = sampleAt(samplerData[ch.translation], time, 3, false)
          if v.len == 3: tr.translation = vec3(v[0], v[1], v[2])
        if ch.rotation >= 0:
          let v = sampleAt(samplerData[ch.rotation], time, 4, true)
          if v.len == 4: tr.rotation = vec4(v[0], v[1], v[2], v[3])
        if ch.scale >= 0:
          let v = sampleAt(samplerData[ch.scale], time, 3, false)
          if v.len == 3: tr.scale = vec3(v[0], v[1], v[2])
        pose[boneIdx] = tr
      buildPoseFromParents(bones, pose)
      for boneIdx in 0 ..< pose.len:
        pose[boneIdx] = matDecompose(matMul(ancestorMats[boneIdx],
          transformToMatrix(pose[boneIdx])))
      anim.framePoses.add pose
    result.add anim

# -------------------------------------------------------------------- IQM
type IqmData = object
  data: seq[uint8]
  numMeshes, ofsMeshes: int
  numVertexArrays, numVertexes, ofsVertexArrays: int
  numTriangles, ofsTriangles: int
  numJoints, ofsJoints: int
  numPoses, ofsPoses: int
  numAnims, ofsAnims: int
  numFrames, numFrameChannels, ofsFrames: int
  ofsText: int
  ok: bool

proc parseIqm(fileName: string): IqmData =
  result.data = readFileBytes(fileName)
  let d = result.data
  if d.len < 124 or not magicAt(d, 0, "INTERQUAKEMODEL"):
    logMsg("MODEL: IQM file is not a valid model: " & fileName)
    return
  if u32At(d, 16) != 2:
    logMsg("MODEL: IQM file version not supported: " & fileName)
    return
  # Header layout (all uint32 after the 16-byte magic).
  result.ofsText = u32At(d, 32).int
  result.numMeshes = u32At(d, 36).int
  result.ofsMeshes = u32At(d, 40).int
  result.numVertexArrays = u32At(d, 44).int
  result.numVertexes = u32At(d, 48).int
  result.ofsVertexArrays = u32At(d, 52).int
  result.numTriangles = u32At(d, 56).int
  result.ofsTriangles = u32At(d, 60).int
  result.numJoints = u32At(d, 68).int
  result.ofsJoints = u32At(d, 72).int
  result.numPoses = u32At(d, 76).int
  result.ofsPoses = u32At(d, 80).int
  result.numAnims = u32At(d, 84).int
  result.ofsAnims = u32At(d, 88).int
  result.numFrames = u32At(d, 92).int
  result.numFrameChannels = u32At(d, 96).int
  result.ofsFrames = u32At(d, 100).int
  result.ok = true

proc iqmText(iqm: IqmData, offset: int): string =
  strAt(iqm.data, iqm.ofsText + offset, 256)

proc loadIqm(fileName: string): Model =
  let iqm = parseIqm(fileName)
  result.transform = matIdentity()
  if not iqm.ok: return
  let d = iqm.data
  let baseDir = fileName.parentDir
  # Vertex arrays by type: 0 position, 1 texcoord, 2 normal,
  # 3 tangent, 4 blend indexes, 5 blend weights, 6 color.
  var arrayOffset: array[7, int]
  for i in 0 ..< 7: arrayOffset[i] = -1
  for i in 0 ..< iqm.numVertexArrays:
    let off = iqm.ofsVertexArrays + i * 20
    let vaType = u32At(d, off).int
    # format at +8, size at +12, offset at +16
    if vaType >= 0 and vaType < 7:
      arrayOffset[vaType] = u32At(d, off + 16).int
  for m in 0 ..< iqm.numMeshes:
    let off = iqm.ofsMeshes + m * 24
    let materialName = iqmText(iqm, u32At(d, off + 4).int)
    let firstVertex = u32At(d, off + 8).int
    let numVertexes = u32At(d, off + 12).int
    let firstTriangle = u32At(d, off + 16).int
    let numTriangles = u32At(d, off + 20).int
    var mesh: Mesh
    mesh.vertexCount = numVertexes
    mesh.triangleCount = numTriangles
    proc readFloats(vaType, comps: int): seq[float32] =
      if arrayOffset[vaType] < 0: return @[]
      result = newSeq[float32](numVertexes * comps)
      for i in 0 ..< numVertexes * comps:
        result[i] = f32At(d, arrayOffset[vaType] +
                             (firstVertex * comps + i) * 4)
    mesh.vertices = readFloats(0, 3)
    mesh.texcoords = readFloats(1, 2)
    mesh.normals = readFloats(2, 3)
    mesh.tangents = readFloats(3, 4)
    if arrayOffset[6] >= 0:
      mesh.colors = newSeq[uint8](numVertexes * 4)
      for i in 0 ..< numVertexes * 4:
        mesh.colors[i] = u8At(d, arrayOffset[6] + firstVertex * 4 + i)
    if arrayOffset[4] >= 0:
      mesh.boneIds = newSeq[uint8](numVertexes * 4)
      for i in 0 ..< numVertexes * 4:
        mesh.boneIds[i] = u8At(d, arrayOffset[4] + firstVertex * 4 + i)
    if arrayOffset[5] >= 0:
      mesh.boneWeights = newSeq[float32](numVertexes * 4)
      for i in 0 ..< numVertexes * 4:
        mesh.boneWeights[i] =
          u8At(d, arrayOffset[5] + firstVertex * 4 + i).float32 / 255.0'f32
    mesh.indices = newSeq[uint32](numTriangles * 3)
    for t in 0 ..< numTriangles:
      let toff = iqm.ofsTriangles + (firstTriangle + t) * 12
      # IQM winding is reversed for raylib (see rmodels.c).
      mesh.indices[t * 3] = u32At(d, toff + 8) - firstVertex.uint32
      mesh.indices[t * 3 + 1] = u32At(d, toff + 4) - firstVertex.uint32
      mesh.indices[t * 3 + 2] = u32At(d, toff) - firstVertex.uint32
    if mesh.boneIds.len > 0:
      mesh.animVertices = mesh.vertices
      mesh.animNormals = mesh.normals
    finalizeMesh(mesh)
    result.meshes.add mesh
    var mat = LoadMaterialDefault()
    if materialName.len > 0 and
       (fileExists(baseDir / materialName) or
        fileExists(materialName) or
        fileExists(baseDir / materialName.extractFilename)):
      # The IQM material field is a material *name*, not always a
      # texture path (guy.iqm: "Materialcube", no such file; the
      # example assigns guytex.png itself). raylib blindly tries
      # LoadTexture(basePath/material) and logs a failure; only
      # load when the file is really there.
      mat.maps[MATERIAL_MAP_ALBEDO.ord].texture =
        loadTextureRelative(baseDir, materialName)
    result.materials.add mat
    result.meshMaterial.add m
  # Joints -> bones + bind pose (local, then globalized).
  for i in 0 ..< iqm.numJoints:
    let off = iqm.ofsJoints + i * 48
    result.bones.add BoneInfo(
      name: iqmText(iqm, u32At(d, off).int),
      parent: i32At(d, off + 4).int)
    result.bindPose.add Transform(
      translation: vec3(f32At(d, off + 8), f32At(d, off + 12),
                        f32At(d, off + 16)),
      rotation: quatNormalize(vec4(f32At(d, off + 20), f32At(d, off + 24),
                                   f32At(d, off + 28), f32At(d, off + 32))),
      scale: vec3(f32At(d, off + 36), f32At(d, off + 40),
                  f32At(d, off + 44)))
  if result.bones.len > 0:
    buildPoseFromParents(result.bones, result.bindPose)
    for mesh in result.meshes.mitems:
      mesh.boneCount = result.bones.len
      mesh.boneMatrices = newSeq[Matrix](result.bones.len)
      for i in 0 ..< result.bones.len:
        mesh.boneMatrices[i] = matIdentity()
  if result.materials.len == 0:
    result.materials = @[LoadMaterialDefault()]
  syncModelCounts(result)

proc loadIqmAnimations(fileName: string): seq[ModelAnimation] =
  let iqm = parseIqm(fileName)
  if not iqm.ok or iqm.numAnims == 0: return @[]
  let d = iqm.data
  # Poses: parent, mask, channeloffset[10], channelscale[10].
  type Pose = object
    parent, mask: int
    offset, scale: array[10, float32]
  var poses: seq[Pose]
  for i in 0 ..< iqm.numPoses:
    let off = iqm.ofsPoses + i * 88
    var pose: Pose
    pose.parent = i32At(d, off).int
    pose.mask = u32At(d, off + 4).int
    for c in 0 ..< 10:
      pose.offset[c] = f32At(d, off + 8 + c * 4)
      pose.scale[c] = f32At(d, off + 48 + c * 4)
    poses.add pose
  # Bones come from the poses, not the joints (raylib
  # LoadModelAnimationsIQM: boneCount = num_poses, parent from the
  # pose). Animation-only files like guyanim.iqm have num_joints
  # = 0 with 14 poses; taking bones from the joints gave
  # boneCount 0 and empty framePoses. Joint names are copied when
  # the skeleton is in the same file, else raylib's placeholder.
  var bones: seq[BoneInfo]
  for i in 0 ..< poses.len:
    let name = if i < iqm.numJoints:
        iqmText(iqm, u32At(d, iqm.ofsJoints + i * 48).int)
      else:
        "ANIMJOINTNAME"
    bones.add BoneInfo(name: name, parent: poses[i].parent)
  for a in 0 ..< iqm.numAnims:
    let off = iqm.ofsAnims + a * 20
    var anim: ModelAnimation
    anim.name = iqmText(iqm, u32At(d, off).int)
    let firstFrame = u32At(d, off + 4).int
    anim.frameCount = u32At(d, off + 8).int
    anim.bones = bones
    anim.boneCount = bones.len
    for frame in 0 ..< anim.frameCount:
      var pose = newSeq[Transform](bones.len)
      var channel = 0
      let frameOff = iqm.ofsFrames +
                     (firstFrame + frame) * iqm.numFrameChannels * 2
      for i in 0 ..< poses.len:
        var values: array[10, float32]
        for c in 0 ..< 10:
          values[c] = poses[i].offset[c]
          if (poses[i].mask and (1 shl c)) != 0:
            values[c] += u16At(d, frameOff + channel * 2).float32 *
                         poses[i].scale[c]
            inc channel
        pose[i] = Transform(
          translation: vec3(values[0], values[1], values[2]),
          rotation: quatNormalize(vec4(values[3], values[4], values[5],
                                       values[6])),
          scale: vec3(values[7], values[8], values[9]))
      buildPoseFromParents(bones, pose)
      anim.framePoses.add pose
    result.add anim

# -------------------------------------------------------------------- VOX
type
  VoxModel = object
    size: array[3, int]
    voxels: seq[tuple[x, y, z: int, colorIdx: uint8]]
  VoxNode = object
    kind: string # nTRN, nGRP, nSHP
    childId: int
    modelId: int
    rotation: array[9, float32] # row-major 3x3, MagicaVoxel axes
    translation: Vector3
    children: seq[int]

proc parseVoxDict(data: seq[uint8], off: var int, limit: int):
    Table[string, string] =
  ## MagicaVoxel DICT: int32 count, then string pairs (int32 len + bytes).
  let count = i32At(data, off).int
  off += 4
  for i in 0 ..< count:
    if off >= limit: break
    let keyLen = i32At(data, off).int
    off += 4
    var key = ""
    for k in 0 ..< keyLen:
      key.add u8At(data, off + k).char
    off += keyLen
    let valLen = i32At(data, off).int
    off += 4
    var val = ""
    for k in 0 ..< valLen:
      val.add u8At(data, off + k).char
    off += valLen
    result[key] = val

proc voxRotationMatrix(r: int): array[9, float32] =
  ## MagicaVoxel packed rotation byte to a 3x3 matrix (row-major).
  let idx0 = r and 3
  let idx1 = (r shr 2) and 3
  let sign0 = if (r and 16) != 0: -1.0'f32 else: 1.0'f32
  let sign1 = if (r and 32) != 0: -1.0'f32 else: 1.0'f32
  let sign2 = if (r and 64) != 0: -1.0'f32 else: 1.0'f32
  result[idx0] = sign0
  result[3 + idx1] = sign1
  # Third row = cross product direction, signed.
  let idx2 = 3 - idx0 - idx1
  # Permutation parity: (0,1,2) even, (1,0,2)... compute cross of rows.
  var row0, row1: array[3, float32]
  row0[idx0] = sign0
  row1[idx1] = sign1
  let cr = cross(vec3(row0[0], row0[1], row0[2]),
                 vec3(row1[0], row1[1], row1[2]))
  result[6] = cr.x * sign2
  result[7] = cr.y * sign2
  result[8] = cr.z * sign2
  discard idx2

proc loadVox(fileName: string): Model =
  ## MagicaVoxel VOX: SIZE/XYZI models, RGBA palette, and the
  ## nTRN/nGRP/nSHP scene graph when present. Voxels become exposed
  ## cube faces with vertex colors, scaled by 0.25 and axis-swapped
  ## (x, z, -y) like raylib's vox_loader.
  let data = readFileBytes(fileName)
  result.transform = matIdentity()
  if data.len < 8 or not magicAt(data, 0, "VOX "):
    logMsg("MODEL: Failed to load VOX file: " & fileName)
    return
  let version = u32At(data, 4)
  if version != 150 and version != 200:
    logMsg("MODEL: VOX version not supported: " & $version)
    return
  var models: seq[VoxModel]
  var palette: array[256, Color]
  var hasPalette = false
  var nodes = initTable[int, VoxNode]()
  var rootNodeId = -1
  # Walk chunks recursively (MAIN has children; others are leaves).
  proc walk(off, limit: int) =
    var p = off
    while p + 12 <= limit and p + 12 <= data.len:
      let chunkId = strAt(data, p, 4)
      let contentSize = u32At(data, p + 4).int
      let childrenSize = u32At(data, p + 8).int
      let content = p + 12
      let children = content + contentSize
      case chunkId
      of "MAIN":
        walk(children, children + childrenSize)
      of "SIZE":
        models.add VoxModel(size: [u32At(data, content).int,
                                   u32At(data, content + 4).int,
                                   u32At(data, content + 8).int])
      of "XYZI":
        if models.len > 0:
          let count = u32At(data, content).int
          for i in 0 ..< count:
            let o = content + 4 + i * 4
            models[^1].voxels.add (u8At(data, o).int, u8At(data, o + 1).int,
                                   u8At(data, o + 2).int, u8At(data, o + 3))
      of "RGBA":
        hasPalette = true
        for i in 0 ..< 255:
          let o = content + i * 4
          palette[i + 1] = Color(r: u8At(data, o), g: u8At(data, o + 1),
                                 b: u8At(data, o + 2), a: u8At(data, o + 3))
      of "nTRN":
        var q = content
        let nodeId = i32At(data, q).int; q += 4
        discard parseVoxDict(data, q, content + contentSize)
        let childId = i32At(data, q).int; q += 4
        q += 4 # reserved
        q += 4 # layer id
        let numFrames = i32At(data, q).int; q += 4
        var node = VoxNode(kind: "nTRN", childId: childId, modelId: -1)
        node.rotation = [1.0'f32, 0, 0, 0, 1, 0, 0, 0, 1]
        for f in 0 ..< numFrames:
          let dict = parseVoxDict(data, q, content + contentSize)
          if f == 0:
            if dict.hasKey("_r"):
              try:
                node.rotation =
                  voxRotationMatrix(parseInt(dict["_r"].strip))
              except ValueError:
                discard
            if dict.hasKey("_t"):
              let parts = dict["_t"].splitWhitespace
              if parts.len == 3:
                try:
                  node.translation = vec3(parseFloat(parts[0]).float32,
                                          parseFloat(parts[1]).float32,
                                          parseFloat(parts[2]).float32)
                except ValueError:
                  discard
        nodes[nodeId] = node
        if rootNodeId < 0: rootNodeId = nodeId
      of "nGRP":
        var q = content
        let nodeId = i32At(data, q).int; q += 4
        discard parseVoxDict(data, q, content + contentSize)
        let numChildren = i32At(data, q).int; q += 4
        var node = VoxNode(kind: "nGRP", childId: -1, modelId: -1)
        node.rotation = [1.0'f32, 0, 0, 0, 1, 0, 0, 0, 1]
        for i in 0 ..< numChildren:
          node.children.add i32At(data, q).int
          q += 4
        nodes[nodeId] = node
      of "nSHP":
        var q = content
        let nodeId = i32At(data, q).int; q += 4
        discard parseVoxDict(data, q, content + contentSize)
        let numModels = i32At(data, q).int; q += 4
        var node = VoxNode(kind: "nSHP", childId: -1, modelId: -1)
        node.rotation = [1.0'f32, 0, 0, 0, 1, 0, 0, 0, 1]
        for i in 0 ..< numModels:
          let modelId = i32At(data, q).int; q += 4
          discard parseVoxDict(data, q, content + contentSize)
          if i == 0: node.modelId = modelId
        nodes[nodeId] = node
      else:
        discard # PACK, MATL, LAYR, rOBJ, rCAM, NOTE, IMAP: not needed
      p = children + childrenSize
  walk(8, data.len)
  if not hasPalette:
    # No RGBA chunk: MagicaVoxel's default palette is not embedded;
    # fall back to a grayscale ramp so models still render.
    for i in 0 ..< 256:
      palette[i] = Color(r: i.uint8, g: i.uint8, b: i.uint8, a: 255)
  # Collect placed voxels in MagicaVoxel coordinates (x right, y
  # depth, z up), then convert to raylib axes when emitting faces.
  type PlacedVoxel = tuple[x, y, z: int, colorIdx: uint8]
  var placed: seq[PlacedVoxel]
  var occupancy = initTable[(int, int, int), uint8]()
  proc placeModel(modelIdx: int, rotation: array[9, float32],
                  translation: Vector3) =
    if modelIdx < 0 or modelIdx >= models.len: return
    let model = models[modelIdx]
    let center = vec3(model.size[0].float32 / 2, model.size[1].float32 / 2,
                      model.size[2].float32 / 2)
    for v in model.voxels:
      # Voxel centers relative to the model center, rotated, then
      # translated (scene graph transforms are in voxel units).
      let local = vec3(v.x.float32 + 0.5'f32 - center.x,
                       v.y.float32 + 0.5'f32 - center.y,
                       v.z.float32 + 0.5'f32 - center.z)
      let rotated = vec3(
        rotation[0] * local.x + rotation[1] * local.y +
          rotation[2] * local.z,
        rotation[3] * local.x + rotation[4] * local.y +
          rotation[5] * local.z,
        rotation[6] * local.x + rotation[7] * local.y +
          rotation[8] * local.z)
      let world = rotated + translation
      let key = (floor(world.x).int, floor(world.y).int,
                 floor(world.z).int)
      if key notin occupancy:
        occupancy[key] = v.colorIdx
        placed.add (key[0], key[1], key[2], v.colorIdx)
  if nodes.len > 0 and rootNodeId >= 0:
    proc visit(nodeId: int, rotation: array[9, float32],
               translation: Vector3, depth: int) =
      if depth > 64 or nodeId notin nodes: return
      let node = nodes[nodeId]
      # Compose: world = parent * node.
      var rot: array[9, float32]
      for r in 0 ..< 3:
        for c in 0 ..< 3:
          rot[r * 3 + c] = rotation[r * 3] * node.rotation[c] +
                           rotation[r * 3 + 1] * node.rotation[3 + c] +
                           rotation[r * 3 + 2] * node.rotation[6 + c]
      let t = vec3(
        rotation[0] * node.translation.x +
          rotation[1] * node.translation.y +
          rotation[2] * node.translation.z,
        rotation[3] * node.translation.x +
          rotation[4] * node.translation.y +
          rotation[5] * node.translation.z,
        rotation[6] * node.translation.x +
          rotation[7] * node.translation.y +
          rotation[8] * node.translation.z) + translation
      case node.kind
      of "nTRN": visit(node.childId, rot, t, depth + 1)
      of "nGRP":
        for child in node.children:
          visit(child, rot, t, depth + 1)
      of "nSHP": placeModel(node.modelId, rot, t)
      else: discard
    visit(rootNodeId, [1.0'f32, 0, 0, 0, 1, 0, 0, 0, 1], vec3(0, 0, 0), 0)
  else:
    # Legacy file: models at the origin, voxel (x,y,z) as stored.
    # Shift by +size/2 so placeModel's centering lands at 0..size.
    for i, model in models:
      placeModel(i, [1.0'f32, 0, 0, 0, 1, 0, 0, 0, 1],
                 vec3(model.size[0].float32 / 2,
                      model.size[1].float32 / 2,
                      model.size[2].float32 / 2))
  # Emit exposed faces. Convert MagicaVoxel (x, y, z-up) to raylib
  # (x, z, -y) with 0.25 scale, like vox_loader.
  proc toRaylib(x, y, z: float32): Vector3 =
    vec3(x * 0.25'f32, z * 0.25'f32, -y * 0.25'f32)
  var b: MeshBuilder
  for v in placed:
    let color = palette[v.colorIdx.int]
    let x = v.x.float32; let y = v.y.float32; let z = v.z.float32
    # Six faces, each checked against the neighbor voxel.
    let faces: array[6, tuple[dx, dy, dz: int, corners: array[4, Vector3],
                               normal: Vector3]] = [
      (-1, 0, 0, [toRaylib(x, y, z), toRaylib(x, y + 1, z),
                  toRaylib(x, y + 1, z + 1), toRaylib(x, y, z + 1)],
       vec3(-1, 0, 0)),
      (1, 0, 0, [toRaylib(x + 1, y + 1, z), toRaylib(x + 1, y, z),
                 toRaylib(x + 1, y, z + 1), toRaylib(x + 1, y + 1, z + 1)],
       vec3(1, 0, 0)),
      (0, -1, 0, [toRaylib(x + 1, y, z), toRaylib(x, y, z),
                  toRaylib(x, y, z + 1), toRaylib(x + 1, y, z + 1)],
       vec3(0, 0, 1)),
      (0, 1, 0, [toRaylib(x, y + 1, z), toRaylib(x + 1, y + 1, z),
                 toRaylib(x + 1, y + 1, z + 1), toRaylib(x, y + 1, z + 1)],
       vec3(0, 0, -1)),
      (0, 0, -1, [toRaylib(x, y + 1, z), toRaylib(x, y, z),
                  toRaylib(x + 1, y, z), toRaylib(x + 1, y + 1, z)],
       vec3(0, -1, 0)),
      (0, 0, 1, [toRaylib(x, y, z + 1), toRaylib(x, y + 1, z + 1),
                 toRaylib(x + 1, y + 1, z + 1), toRaylib(x + 1, y, z + 1)],
       vec3(0, 1, 0))]
    for face in faces:
      if (v.x + face.dx, v.y + face.dy, v.z + face.dz) in occupancy:
        continue
      b.addQuadFlat(face.corners[0], face.corners[1], face.corners[2],
                    face.corners[3], face.normal, color,
                    withColor = true)
  var mesh = b.mesh
  finalizeMesh(mesh)
  result.meshes = @[mesh]
  result.materials = @[LoadMaterialDefault()]
  result.meshMaterial = @[0]
  syncModelCounts(result)

# -------------------------------------------------------------------- M3D
# Small DEFLATE inflater (RFC 1951) for zlib-compressed M3D data and
# inlined assets; no external zlib dependency.
type BitReader = object
  data: seq[uint8]
  pos: int
  bitBuf: uint32
  bitCount: int

proc readBits(br: var BitReader, count: int): int =
  while br.bitCount < count:
    let b = if br.pos < br.data.len: br.data[br.pos] else: 0'u8
    inc br.pos
    br.bitBuf = br.bitBuf or (b.uint32 shl br.bitCount)
    br.bitCount += 8
  result = (br.bitBuf and ((1'u32 shl count) - 1)).int
  br.bitBuf = br.bitBuf shr count
  br.bitCount -= count

type Huffman = object
  counts: array[16, int]
  symbols: seq[int]

proc buildHuffman(lengths: seq[int]): Huffman =
  for l in lengths:
    if l > 0: inc result.counts[l]
  var offsets: array[16, int]
  for i in 1 ..< 15:
    offsets[i + 1] = offsets[i] + result.counts[i]
  result.symbols = newSeq[int](lengths.len)
  for sym, l in lengths:
    if l > 0:
      result.symbols[offsets[l]] = sym
      inc offsets[l]

proc decodeSymbol(br: var BitReader, h: Huffman): int =
  var code = 0
  var first = 0
  var index = 0
  for len in 1 ..< 16:
    code = code or br.readBits(1)
    let count = h.counts[len]
    if code - first < count:
      return h.symbols[index + (code - first)]
    index += count
    first = (first + count) shl 1
    code = code shl 1
  -1

proc inflate(data: seq[uint8], start: int = 0): seq[uint8] =
  ## Raw DEFLATE stream starting at `start`.
  const lengthBase = [3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23,
                      27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163,
                      195, 227, 258]
  const lengthExtra = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2,
                       3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0]
  const distBase = [1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97,
                    129, 193, 257, 385, 513, 769, 1025, 1537, 2049,
                    3073, 4097, 6145, 8193, 12289, 16385, 24577]
  const distExtra = [0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6,
                     7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13]
  var br = BitReader(data: data, pos: start)
  while true:
    let final = br.readBits(1)
    let blockType = br.readBits(2)
    case blockType
    of 0: # stored
      br.bitBuf = 0
      br.bitCount = 0
      if br.pos + 4 > data.len: return result
      let len = u16At(data, br.pos).int
      br.pos += 4
      for i in 0 ..< len:
        if br.pos < data.len:
          result.add data[br.pos]
          inc br.pos
    of 1, 2: # fixed / dynamic Huffman
      var litLengths: seq[int]
      var distLengths: seq[int]
      if blockType == 1:
        litLengths = newSeq[int](288)
        for i in 0 ..< 144: litLengths[i] = 8
        for i in 144 ..< 256: litLengths[i] = 9
        for i in 256 ..< 280: litLengths[i] = 7
        for i in 280 ..< 288: litLengths[i] = 8
        distLengths = newSeq[int](32)
        for i in 0 ..< 32: distLengths[i] = 5
      else:
        let hlit = br.readBits(5) + 257
        let hdist = br.readBits(5) + 1
        let hclen = br.readBits(4) + 4
        const order = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3,
                       13, 2, 14, 1, 15]
        var codeLengths = newSeq[int](19)
        for i in 0 ..< hclen:
          codeLengths[order[i]] = br.readBits(3)
        let codeHuff = buildHuffman(codeLengths)
        var lengths: seq[int]
        while lengths.len < hlit + hdist:
          let sym = br.decodeSymbol(codeHuff)
          case sym
          of 0 .. 15:
            lengths.add sym
          of 16:
            let repeat = 3 + br.readBits(2)
            let prev = if lengths.len > 0: lengths[^1] else: 0
            for i in 0 ..< repeat: lengths.add prev
          of 17:
            let repeat = 3 + br.readBits(3)
            for i in 0 ..< repeat: lengths.add 0
          of 18:
            let repeat = 11 + br.readBits(7)
            for i in 0 ..< repeat: lengths.add 0
          else:
            return result
        litLengths = lengths[0 ..< hlit]
        distLengths = lengths[hlit ..< hlit + hdist]
      let litHuff = buildHuffman(litLengths)
      let distHuff = buildHuffman(distLengths)
      while true:
        let sym = br.decodeSymbol(litHuff)
        if sym < 0 or sym == 256:
          break
        elif sym < 256:
          result.add sym.uint8
        else:
          let li = sym - 257
          if li >= lengthBase.len: return result
          var length = lengthBase[li]
          if lengthExtra[li] > 0:
            length += br.readBits(lengthExtra[li])
          let distSym = br.decodeSymbol(distHuff)
          if distSym < 0 or distSym >= distBase.len: return result
          var dist = distBase[distSym]
          if distExtra[distSym] > 0:
            dist += br.readBits(distExtra[distSym])
          if dist > result.len: return result
          var fromPos = result.len - dist
          for i in 0 ..< length:
            result.add result[fromPos]
            inc fromPos
    else:
      return result
    if final == 1:
      break

proc zlibInflate(data: seq[uint8]): seq[uint8] =
  ## zlib stream (2-byte header + DEFLATE + Adler32).
  if data.len < 2: return @[]
  inflate(data, 2)

type
  M3dVertex = object
    x, y, z, w: float32
    color: uint32 ## ABGR packed (alpha in the top byte), as in M3D
    skinId: int
  M3dSkin = object
    boneIds: array[4, int]
    weights: array[4, float32]
  M3dBone = object
    parent: int
    name: string
    pos, ori: int ## vertex indices
  M3dProp = object
    typeId: int
    color: uint32
    fnum: float32
    texName: string
  M3dMaterial = object
    name: string
    props: seq[M3dProp]
  M3dFace = object
    materialId: int
    vertex, normal, texcoord: array[3, int]
  M3dTransform = object
    boneId, pos, ori: int
  M3dFrame = object
    msec: int
    transforms: seq[M3dTransform]
  M3dAction = object
    name: string
    durationMs: int
    frames: seq[M3dFrame]
  M3dVoxType = object
    name: string
    color: uint32
    materialId: int
  M3dVoxBlock = object
    x, y, z, w, h, d: int
    data: seq[int] ## voxel type indices, 0xFFFF = empty
  M3dData = object
    scale: float32
    vertices: seq[M3dVertex]
    tmap: seq[Vector2]
    skins: seq[M3dSkin]
    bones: seq[M3dBone]
    materials: seq[M3dMaterial]
    faces: seq[M3dFace]
    actions: seq[M3dAction]
    voxTypes: seq[M3dVoxType]
    voxBlocks: seq[M3dVoxBlock]
    inlined: Table[string, seq[uint8]]
    baseDir: string
    ok: bool

proc m3dColor(c: uint32): Color =
  ## ABGR packed -> Color (alpha 0 with RGB set means opaque).
  result = Color(r: uint8(c), g: uint8(c shr 8), b: uint8(c shr 16),
                 a: uint8(c shr 24))
  if result.a == 0 and (c and 0xFFFFFF'u32) != 0:
    result.a = 255

const M3dPropDefs: array[17, tuple[format, id: int, key: string]] = [
  (0, 0, "Kd"), (0, 1, "Ka"), (0, 2, "Ks"), (4, 3, "Ns"), (0, 4, "Ke"),
  (0, 5, "Tf"), (4, 6, "Km"), (4, 7, "d"), (1, 8, "il"),
  (4, 64, "Pr"), (4, 65, "Pm"), (4, 66, "Ps"), (4, 67, "Ni"),
  (4, 68, "Nt"), (5, 134, "bump"), (5, 136, "map_N"), (5, 193, "refl")]
# format: 0 color, 1 uint8, 2 uint16, 3 uint32, 4 float, 5 map

proc m3dPropFormat(typeId: int): int =
  if typeId >= 128: return 5
  for def in M3dPropDefs:
    if def.id == typeId: return def.format
  -1

proc parseM3dAscii(text, baseDir: string): M3dData =
  result.baseDir = baseDir
  result.scale = 1
  let lines = text.splitLines
  if lines.len == 0 or not lines[0].startsWith("3dmo"):
    return
  let headerParts = lines[0].splitWhitespace
  if headerParts.len >= 2:
    try:
      result.scale = parseFloat(headerParts[1]).float32
    except ValueError:
      discard
  if result.scale <= 0: result.scale = 1
  # Skip name/license/author/desc: desc ends at the first blank line.
  var i = 1
  var skipped = 0
  while i < lines.len and skipped < 3:
    inc i
    inc skipped
  while i < lines.len and lines[i].strip.len > 0:
    inc i
  # Sections: keyword line, data lines, blank line.
  while i < lines.len:
    while i < lines.len and lines[i].strip.len == 0:
      inc i
    if i >= lines.len: break
    let header = lines[i].strip
    inc i
    var body: seq[string]
    while i < lines.len and lines[i].strip.len > 0:
      body.add lines[i].strip
      inc i
    let headerParts2 = header.splitWhitespace
    if headerParts2.len == 0: continue
    case headerParts2[0]
    of "End":
      break
    of "Textmap":
      for line in body:
        let p = line.splitWhitespace
        if p.len >= 2:
          try:
            result.tmap.add vec2(parseFloat(p[0]).float32,
                                 parseFloat(p[1]).float32)
          except ValueError:
            discard
    of "Vertex":
      for line in body:
        let p = line.splitWhitespace
        if p.len < 4: continue
        var v = M3dVertex(w: 1, skinId: -1)
        try:
          v.x = parseFloat(p[0]).float32
          v.y = parseFloat(p[1]).float32
          v.z = parseFloat(p[2]).float32
          v.w = parseFloat(p[3]).float32
        except ValueError:
          continue
        var idx = 4
        if idx < p.len and p[idx].startsWith("#"):
          try:
            v.color = parseHexInt(p[idx][1 .. ^1]).uint32
          except ValueError:
            discard
          inc idx
        # Optional skin: boneId[:weight] pairs.
        var skin: M3dSkin
        var hasSkin = false
        var totalWeight = 0.0'f32
        var slot = 0
        while idx < p.len and slot < 4:
          let pair = p[idx].split(':')
          try:
            skin.boneIds[slot] = parseInt(pair[0])
            skin.weights[slot] = if pair.len >= 2:
                parseFloat(pair[1]).float32
              elif slot == 0: 1.0'f32
              else: 0.0'f32
            totalWeight += skin.weights[slot]
            hasSkin = true
          except ValueError:
            discard
          inc idx
          inc slot
        if hasSkin and skin.weights[0] > 0:
          if totalWeight > 0 and totalWeight != 1:
            for s in 0 ..< 4:
              skin.weights[s] /= totalWeight
          var found = -1
          for si, existing in result.skins:
            if existing == skin: found = si; break
          if found < 0:
            result.skins.add skin
            found = result.skins.len - 1
          v.skinId = found
        result.vertices.add v
    of "Bones":
      var levelStack: seq[int] = @[-1]
      for line in body:
        var level = 0
        var rest = line
        while rest.startsWith("/"):
          inc level
          rest = rest[1 .. ^1]
        let p = rest.splitWhitespace
        if p.len < 3: continue
        while levelStack.len <= level + 1:
          levelStack.add -1
        let boneIdx = result.bones.len
        levelStack[level + 1] = boneIdx
        try:
          result.bones.add M3dBone(parent: levelStack[level],
                                   pos: parseInt(p[0]),
                                   ori: parseInt(p[1]),
                                   name: p[2 .. ^1].join("_"))
        except ValueError:
          discard
    of "Material":
      var mat = M3dMaterial(
        name: if headerParts2.len >= 2: headerParts2[1] else: "")
      for line in body:
        let p = line.splitWhitespace
        if p.len < 2: continue
        var key = p[0]
        var isMap = false
        if key.startsWith("map_"):
          isMap = true
          key = key[4 .. ^1]
        var typeId = -1
        var format = -1
        for def in M3dPropDefs:
          if def.key == key or def.key == p[0]:
            typeId = def.id
            format = def.format
            break
        if typeId < 0: continue
        if isMap and typeId < 128:
          typeId += 128
          format = 5
        var prop = M3dProp(typeId: typeId)
        case format
        of 0:
          var hex = p[1]
          if hex.startsWith("#"): hex = hex[1 .. ^1]
          try:
            prop.color = parseHexInt(hex).uint32
          except ValueError:
            discard
        of 4:
          try:
            prop.fnum = parseFloat(p[1]).float32
          except ValueError:
            discard
        of 5:
          prop.texName = p[1]
        else:
          try:
            prop.fnum = parseInt(p[1]).float32
          except ValueError:
            discard
        mat.props.add prop
      result.materials.add mat
    of "Mesh":
      var materialId = -1
      for line in body:
        let p = line.splitWhitespace
        if p.len == 0: continue
        if p[0] == "u":
          materialId = -1
          if p.len >= 2:
            for mi, mat in result.materials:
              if mat.name == p[1]: materialId = mi; break
            if materialId < 0:
              result.materials.add M3dMaterial(name: p[1])
              materialId = result.materials.len - 1
        elif p[0] == "p":
          discard # parameter set, not needed for rendering
        elif p.len >= 3:
          var face = M3dFace(materialId: materialId,
                             normal: [-1, -1, -1],
                             texcoord: [-1, -1, -1])
          var valid = true
          for k in 0 ..< 3:
            let segs = p[k].split('/')
            try:
              face.vertex[k] = parseInt(segs[0])
              if segs.len >= 2 and segs[1].len > 0:
                face.texcoord[k] = parseInt(segs[1])
              if segs.len >= 3 and segs[2].len > 0:
                face.normal[k] = parseInt(segs[2])
            except ValueError:
              valid = false
          if valid:
            result.faces.add face
    of "Action":
      var action: M3dAction
      if headerParts2.len >= 3:
        try:
          action.durationMs = parseInt(headerParts2[1])
        except ValueError:
          discard
        action.name = headerParts2[2]
      action.frames.add M3dFrame(msec: 0)
      for line in body:
        let p = line.splitWhitespace
        if p.len == 0: continue
        if p[0] == "f":
          var msec = 0
          if p.len >= 2:
            try: msec = parseInt(p[1])
            except ValueError: discard
          if action.frames.len == 1 and
             action.frames[0].transforms.len == 0 and msec == 0:
            discard # first frame marker
          else:
            action.frames.add M3dFrame(msec: msec)
        elif p.len >= 3:
          try:
            action.frames[^1].transforms.add M3dTransform(
              boneId: parseInt(p[0]), pos: parseInt(p[1]),
              ori: parseInt(p[2]))
          except ValueError:
            discard
      result.actions.add action
    of "VoxTypes", "Voxtypes":
      for line in body:
        let p = line.splitWhitespace
        if p.len == 0: continue
        var vt = M3dVoxType(name: p[0], materialId: -1)
        for tok in p[1 .. ^1]:
          if tok.startsWith("#"):
            try:
              vt.color = parseHexInt(tok[1 .. ^1]).uint32
            except ValueError:
              discard
          else:
            for mi, mat in result.materials:
              if mat.name == tok: vt.materialId = mi; break
        result.voxTypes.add vt
    of "Voxel":
      # "Voxel <name> <x> <y> <z> <w> <h> <d>" then RLE-ish rows of
      # type indices (hex bytes in the reference format are complex;
      # support plain integer lists, one z-slice per line group).
      if headerParts2.len >= 8:
        try:
          var blk = M3dVoxBlock(
            x: parseInt(headerParts2[2]), y: parseInt(headerParts2[3]),
            z: parseInt(headerParts2[4]), w: parseInt(headerParts2[5]),
            h: parseInt(headerParts2[6]), d: parseInt(headerParts2[7]))
          for line in body:
            for tok in line.splitWhitespace:
              try:
                blk.data.add parseInt(tok)
              except ValueError:
                discard
          result.voxBlocks.add blk
        except ValueError:
          discard
    else:
      discard # Preview, Shape, Labels, Assets, Extra: not rendered
  result.ok = true

proc parseM3dBinary(data: seq[uint8], baseDir: string): M3dData =
  result.baseDir = baseDir
  result.scale = 1
  if data.len < 16 or not magicAt(data, 0, "3DMO"):
    return
  var raw = data
  var offset = 8 # after 3DMO chunk header (magic + length)
  # Optional preview chunk.
  if magicAt(raw, offset, "PRVW"):
    offset += u32At(raw, offset + 4).int
  if not magicAt(raw, offset, "HEAD"):
    # Rest is zlib-compressed, starting with the HEAD chunk.
    let decompressed = zlibInflate(raw[offset .. ^1])
    if decompressed.len == 0 or not magicAt(decompressed, 0, "HEAD"):
      logMsg("MODEL: M3D decompression failed")
      return
    raw = decompressed
    offset = 0
  let headStart = offset
  let headLen = u32At(raw, offset + 4).int
  result.scale = f32At(raw, offset + 8)
  if result.scale <= 0: result.scale = 1
  let types = u32At(raw, offset + 12)
  proc typeSize(shift: int): int =
    1 shl ((types shr shift) and 3).int
  let vcS = typeSize(0)   # vertex coordinate
  let viS = typeSize(2)   # vertex index
  var siS = typeSize(4)   # string offset
  var ciS = typeSize(6)   # color index
  var tiS = typeSize(8)   # tmap index
  var biS = typeSize(10)  # bone index
  let nbS = typeSize(12)  # bones per vertex
  var skS = typeSize(14)  # skin index
  var fcS = typeSize(16)  # frame counter
  var hiS = typeSize(18)  # shape index
  var fiS = typeSize(20)  # face index
  let vdS = typeSize(22)  # voxel dimension
  let vpS = typeSize(24)  # voxel pixel
  if ciS == 8: ciS = 0
  if tiS == 8: tiS = 0
  if biS == 8: biS = 0
  if skS == 8: skS = 0
  if fcS == 8: fcS = 0
  if hiS == 8: hiS = 0
  if fiS == 8: fiS = 0
  discard hiS; discard fiS
  let strBase = headStart + 16
  proc getIdx(off: var int, size: int): int =
    ## Index of `size` bytes; all-ones means undefined (-1).
    if size == 0: return -1
    var v = 0'u32
    for i in 0 ..< size:
      v = v or (u8At(raw, off + i).uint32 shl (8 * i))
    off += size
    if v == (1'u32 shl (8 * size)) - 1: -1 else: v.int
  proc getStr(off: var int): string =
    let strOff = getIdx(off, siS)
    if strOff < 0: "" else: strAt(raw, strBase + strOff, 256)
  proc getCoord(off: var int): float32 =
    case vcS
    of 1:
      result = cast[int8](u8At(raw, off)).float32 / 127.0'f32
      off += 1
    of 2:
      result = cast[int16](u16At(raw, off)).float32 / 32767.0'f32
      off += 2
    of 4:
      result = f32At(raw, off)
      off += 4
    of 8:
      result = f64At(raw, off).float32
      off += 8
    else:
      result = 0
  var cmap: seq[uint32]
  proc getColor(off: var int): uint32 =
    case ciS
    of 1:
      let idx = u8At(raw, off).int
      off += 1
      result = if idx < cmap.len: cmap[idx] else: 0
    of 2:
      let idx = u16At(raw, off).int
      off += 2
      result = if idx < cmap.len: cmap[idx] else: 0
    of 4:
      result = u32At(raw, off)
      off += 4
    else:
      result = 0
  var chunkOff = headStart + headLen
  while chunkOff + 8 <= raw.len and not magicAt(raw, chunkOff, "OMD3"):
    let chunkId = strAt(raw, chunkOff, 4)
    let chunkLen = u32At(raw, chunkOff + 4).int
    if chunkLen < 8 or chunkOff + chunkLen > raw.len + 8:
      break
    let content = chunkOff + 8
    let chunkEnd = min(chunkOff + chunkLen, raw.len)
    var p = content
    case chunkId
    of "CMAP":
      let count = (chunkEnd - content) div 4
      cmap = newSeq[uint32](count)
      for i in 0 ..< count:
        cmap[i] = u32At(raw, content + i * 4)
    of "TMAP":
      while p + 2 * vcS <= chunkEnd:
        let u = getCoord(p)
        let v = getCoord(p)
        # Quantized coordinates are unsigned in TMAP.
        result.tmap.add vec2(
          if vcS == 1: (u * 127.0'f32) / 255.0'f32
          elif vcS == 2: (u * 32767.0'f32) / 65535.0'f32
          else: u,
          if vcS == 1: (v * 127.0'f32) / 255.0'f32
          elif vcS == 2: (v * 32767.0'f32) / 65535.0'f32
          else: v)
    of "VRTS":
      let recLen = 4 * vcS + ciS + skS
      if recLen > 0:
        let count = (chunkEnd - content) div recLen
        for i in 0 ..< count:
          var v = M3dVertex(skinId: -1)
          v.x = getCoord(p); v.y = getCoord(p)
          v.z = getCoord(p); v.w = getCoord(p)
          v.color = getColor(p)
          v.skinId = getIdx(p, skS)
          result.vertices.add v
    of "BONE":
      let numBones = getIdx(p, biS)
      let numSkins = getIdx(p, skS)
      for i in 0 ..< max(numBones, 0):
        var bone: M3dBone
        bone.parent = getIdx(p, biS)
        bone.name = getStr(p)
        bone.pos = getIdx(p, viS)
        bone.ori = getIdx(p, viS)
        result.bones.add bone
      for i in 0 ..< max(numSkins, 0):
        var skin: M3dSkin
        for s in 0 ..< 4:
          skin.boneIds[s] = -1
        var weights: array[8, uint8]
        if nbS == 1:
          weights[0] = 255
        else:
          for w in 0 ..< min(nbS, 8):
            weights[w] = u8At(raw, p + w)
          p += nbS
        var total = 0.0'f32
        for j in 0 ..< nbS:
          if weights[j] != 0:
            if j < 4:
              skin.weights[j] = weights[j].float32 / 255.0'f32
              total += skin.weights[j]
              skin.boneIds[j] = getIdx(p, biS)
            else:
              discard getIdx(p, biS)
        if total > 0 and total != 1:
          for s in 0 ..< 4:
            skin.weights[s] /= total
        result.skins.add skin
    of "MTRL":
      var mat: M3dMaterial
      mat.name = getStr(p)
      while p < chunkEnd:
        let typeId = u8At(raw, p).int
        inc p
        var prop = M3dProp(typeId: typeId)
        case m3dPropFormat(typeId)
        of 0:
          prop.color = getColor(p)
        of 1:
          prop.fnum = u8At(raw, p).float32
          inc p
        of 2:
          prop.fnum = u16At(raw, p).float32
          p += 2
        of 3:
          prop.fnum = u32At(raw, p).float32
          p += 4
        of 4:
          prop.fnum = f32At(raw, p)
          p += 4
        of 5:
          prop.texName = getStr(p)
        else:
          p = chunkEnd
          break
        mat.props.add prop
      result.materials.add mat
    of "MESH":
      var materialId = -1
      while p < chunkEnd:
        let header = u8At(raw, p).int
        inc p
        let numVerts = header shr 4
        let flags = header and 15
        if numVerts == 0:
          if flags == 0: # use material
            let name = getStr(p)
            materialId = -1
            for mi, mat in result.materials:
              if mat.name == name: materialId = mi; break
          else: # use parameter
            discard getStr(p)
          continue
        if numVerts != 3:
          logMsg("MODEL: M3D only triangle meshes are supported")
          break
        var face = M3dFace(materialId: materialId,
                           normal: [-1, -1, -1], texcoord: [-1, -1, -1])
        for k in 0 ..< 3:
          face.vertex[k] = getIdx(p, viS)
          if (flags and 1) != 0:
            face.texcoord[k] = getIdx(p, tiS)
          if (flags and 2) != 0:
            face.normal[k] = getIdx(p, viS)
          if (flags and 4) != 0:
            discard getIdx(p, viS) # vertex maximum
        result.faces.add face
    of "ACTN":
      var action: M3dAction
      action.name = getStr(p)
      let numFrames = u16At(raw, p).int
      p += 2
      if numFrames >= 1 and p + 4 <= chunkEnd:
        action.durationMs = u32At(raw, p).int
        p += 4
        for f in 0 ..< numFrames:
          var frame: M3dFrame
          frame.msec = u32At(raw, p).int
          p += 4
          let numTransforms = getIdx(p, fcS)
          for t in 0 ..< max(numTransforms, 0):
            frame.transforms.add M3dTransform(
              boneId: getIdx(p, biS), pos: getIdx(p, viS),
              ori: getIdx(p, viS))
          action.frames.add frame
      result.actions.add action
    of "ASET":
      let name = getStr(p)
      if name.len > 0 and p < chunkEnd:
        result.inlined[name] = raw[p ..< chunkEnd]
    of "VOXT":
      let recLen = ciS + siS + 3 + skS
      if recLen > 0:
        let count = (chunkEnd - content) div recLen
        for i in 0 ..< count:
          if p >= chunkEnd: break
          var vt = M3dVoxType(materialId: -1)
          vt.color = getColor(p)
          vt.name = getStr(p)
          for mi, mat in result.materials:
            if mat.name == vt.name: vt.materialId = mi; break
          p += 3 # rotation, shape, numitem (sub-voxels not expanded)
          discard getIdx(p, skS)
          result.voxTypes.add vt
    of "VOXD":
      discard getStr(p) # layer name
      var blk: M3dVoxBlock
      proc getDim(off: var int, signed: bool): int =
        case vdS
        of 1:
          result = if signed: cast[int8](u8At(raw, off)).int
                   else: u8At(raw, off).int
          off += 1
        of 2:
          result = if signed: cast[int16](u16At(raw, off)).int
                   else: u16At(raw, off).int
          off += 2
        of 4:
          result = if signed: i32At(raw, off).int
                   else: u32At(raw, off).int
          off += 4
        else:
          result = 0
      blk.x = getDim(p, true); blk.y = getDim(p, true)
      blk.z = getDim(p, true)
      blk.w = getDim(p, false); blk.h = getDim(p, false)
      blk.d = getDim(p, false)
      p += 2 # uncertain, groupid
      let total = blk.w * blk.h * blk.d
      blk.data = newSeq[int](total)
      for i in 0 ..< total: blk.data[i] = -1
      var filled = 0
      while p < chunkEnd and filled < total:
        let header = u8At(raw, p).int
        inc p
        let runLen = (header and 0x7F) + 1
        if (header and 0x80) != 0:
          let value = getIdx(p, vpS)
          for i in 0 ..< runLen:
            if filled < total:
              blk.data[filled] = value
              inc filled
        else:
          for i in 0 ..< runLen:
            if filled < total:
              blk.data[filled] = getIdx(p, vpS)
              inc filled
            else:
              discard getIdx(p, vpS)
      result.voxBlocks.add blk
    else:
      discard # PRVW, LBLS, SHPE, PROC, extra chunks
    chunkOff += chunkLen
  result.ok = true

proc parseM3d(fileName: string): M3dData =
  let data = readFileBytes(fileName)
  if data.len == 0:
    logMsg("MODEL: Failed to read M3D file: " & fileName)
    return M3dData(baseDir: fileName.parentDir, scale: 1)
  if magicAt(data, 0, "3dmo"):
    var text = newString(data.len)
    copyMem(addr text[0], unsafeAddr data[0], data.len)
    parseM3dAscii(text, fileName.parentDir)
  elif magicAt(data, 0, "3DMO"):
    parseM3dBinary(data, fileName.parentDir)
  else:
    logMsg("MODEL: Invalid M3D file: " & fileName)
    M3dData(baseDir: fileName.parentDir, scale: 1)

proc m3dTexture(m3d: M3dData, name: string): Texture2D =
  if name.len == 0: return Texture2D()
  # Inlined asset first (may be zlib-compressed), then external file.
  for key in [name, name & ".png", name.extractFilename,
              name.extractFilename & ".png"]:
    if key in m3d.inlined:
      var bytes = m3d.inlined[key]
      var img = LoadImageFromMemory(".png", bytes)
      if img.width == 0:
        bytes = zlibInflate(bytes)
        if bytes.len > 0:
          img = LoadImageFromMemory(".png", bytes)
      if img.width > 0:
        result = LoadTextureFromImage(img)
        UnloadImage(img)
        return
  loadTextureRelative(m3d.baseDir, name)

proc m3dToModel(m3d: M3dData): Model =
  result.transform = matIdentity()
  if not m3d.ok: return
  # Materials: index 0 default, M3D materials follow (raylib).
  result.materials = @[LoadMaterialDefault()]
  for m3dMat in m3d.materials:
    var mat = LoadMaterialDefault()
    for prop in m3dMat.props:
      case prop.typeId
      of 0: # Kd
        mat.maps[MATERIAL_MAP_DIFFUSE.ord].color = m3dColor(prop.color)
      of 1: # Ka
        mat.maps[MATERIAL_MAP_OCCLUSION.ord].color = m3dColor(prop.color)
      of 2: # Ks
        mat.maps[MATERIAL_MAP_SPECULAR.ord].color = m3dColor(prop.color)
      of 3: # Ns
        mat.maps[MATERIAL_MAP_SPECULAR.ord].value = prop.fnum
      of 4: # Ke
        mat.maps[MATERIAL_MAP_EMISSION.ord].color = m3dColor(prop.color)
      of 65: # Pm
        mat.maps[MATERIAL_MAP_METALNESS.ord].value = prop.fnum
      of 64: # Pr
        mat.maps[MATERIAL_MAP_ROUGHNESS.ord].value = prop.fnum
      of 66: # Ps
        mat.maps[MATERIAL_MAP_NORMAL.ord].value = prop.fnum
      of 128: # map_Kd
        mat.maps[MATERIAL_MAP_DIFFUSE.ord].texture =
          m3dTexture(m3d, prop.texName)
      of 129: # map_Ka
        mat.maps[MATERIAL_MAP_OCCLUSION.ord].texture =
          m3dTexture(m3d, prop.texName)
      of 130: # map_Ks
        mat.maps[MATERIAL_MAP_SPECULAR.ord].texture =
          m3dTexture(m3d, prop.texName)
      of 132: # map_Ke
        mat.maps[MATERIAL_MAP_EMISSION.ord].texture =
          m3dTexture(m3d, prop.texName)
      of 134: # map_Km (bump)
        mat.maps[MATERIAL_MAP_NORMAL.ord].texture =
          m3dTexture(m3d, prop.texName)
      of 136: # map_N
        mat.maps[MATERIAL_MAP_NORMAL.ord].texture =
          m3dTexture(m3d, prop.texName)
      of 193: # map_Pm
        mat.maps[MATERIAL_MAP_ROUGHNESS.ord].texture =
          m3dTexture(m3d, prop.texName)
      else:
        discard
    result.materials.add mat
  let hasSkin = m3d.bones.len > 0 and m3d.skins.len > 0
  # Faces grouped by material into meshes (raylib behavior).
  var facesByMaterial: seq[tuple[materialId: int, faces: seq[M3dFace]]]
  for face in m3d.faces:
    var found = -1
    for i, group in facesByMaterial:
      if group.materialId == face.materialId: found = i; break
    if found < 0:
      facesByMaterial.add (face.materialId, @[face])
    else:
      facesByMaterial[found].faces.add face
  for group in facesByMaterial:
    var mesh: Mesh
    mesh.vertexCount = group.faces.len * 3
    mesh.triangleCount = group.faces.len
    mesh.vertices = newSeq[float32](mesh.vertexCount * 3)
    mesh.texcoords = newSeq[float32](mesh.vertexCount * 2)
    mesh.normals = newSeq[float32](mesh.vertexCount * 3)
    var hasNormals = false
    var hasColors = group.materialId < 0
    for face in group.faces:
      for k in 0 ..< 3:
        let vi = face.vertex[k]
        if vi >= 0 and vi < m3d.vertices.len and
           (m3d.vertices[vi].color and 0xFF000000'u32) != 0:
          hasColors = true
    if hasColors:
      mesh.colors = newSeq[uint8](mesh.vertexCount * 4)
      for i in 0 ..< mesh.vertexCount * 4:
        mesh.colors[i] = 255
    if hasSkin:
      mesh.boneIds = newSeq[uint8](mesh.vertexCount * 4)
      mesh.boneWeights = newSeq[float32](mesh.vertexCount * 4)
      mesh.animVertices = newSeq[float32](mesh.vertexCount * 3)
      mesh.animNormals = newSeq[float32](mesh.vertexCount * 3)
    var v = 0
    for face in group.faces:
      for k in 0 ..< 3:
        let vi = face.vertex[k]
        if vi >= 0 and vi < m3d.vertices.len:
          let vert = m3d.vertices[vi]
          mesh.vertices[v * 3] = vert.x * m3d.scale
          mesh.vertices[v * 3 + 1] = vert.y * m3d.scale
          mesh.vertices[v * 3 + 2] = vert.z * m3d.scale
          if hasColors and (vert.color and 0xFF000000'u32) != 0:
            let c = m3dColor(vert.color)
            mesh.colors[v * 4] = c.r
            mesh.colors[v * 4 + 1] = c.g
            mesh.colors[v * 4 + 2] = c.b
            mesh.colors[v * 4 + 3] = c.a
          if hasSkin:
            if vert.skinId >= 0 and vert.skinId < m3d.skins.len:
              let skin = m3d.skins[vert.skinId]
              for s in 0 ..< 4:
                mesh.boneIds[v * 4 + s] =
                  clamp(skin.boneIds[s], 0, 255).uint8
                mesh.boneWeights[v * 4 + s] = skin.weights[s]
            else:
              # Boneless vertices go to the special "NO BONE" bone.
              mesh.boneIds[v * 4] = m3d.bones.len.uint8
              mesh.boneWeights[v * 4] = 1
        let ti = face.texcoord[k]
        if ti >= 0 and ti < m3d.tmap.len:
          mesh.texcoords[v * 2] = m3d.tmap[ti].x
          mesh.texcoords[v * 2 + 1] = 1.0'f32 - m3d.tmap[ti].y
        let ni = face.normal[k]
        if ni >= 0 and ni < m3d.vertices.len:
          hasNormals = true
          mesh.normals[v * 3] = m3d.vertices[ni].x
          mesh.normals[v * 3 + 1] = m3d.vertices[ni].y
          mesh.normals[v * 3 + 2] = m3d.vertices[ni].z
        inc v
    if not hasNormals:
      mesh.normals.setLen(0)
    if hasSkin:
      mesh.animVertices = mesh.vertices
      if mesh.normals.len > 0:
        mesh.animNormals = mesh.normals
    finalizeMesh(mesh)
    if hasSkin and mesh.animNormals.len == 0:
      mesh.animNormals = mesh.normals
    result.meshes.add mesh
    result.meshMaterial.add group.materialId + 1
  # Voxel-only models: emit exposed cube faces with vertex colors.
  if result.meshes.len == 0 and m3d.voxBlocks.len > 0:
    var occupancy = initTable[(int, int, int), int]()
    for blk in m3d.voxBlocks:
      for z in 0 ..< blk.d:
        for y in 0 ..< blk.h:
          for x in 0 ..< blk.w:
            let idx = x + y * blk.w + z * blk.w * blk.h
            if idx < blk.data.len and blk.data[idx] >= 0:
              occupancy[(blk.x + x, blk.y + y, blk.z + z)] =
                blk.data[idx]
    var b: MeshBuilder
    let s = m3d.scale
    for pos, typeIdx in occupancy:
      let (x, y, z) = pos
      let color = if typeIdx < m3d.voxTypes.len:
          m3dColor(m3d.voxTypes[typeIdx].color)
        else: WHITE
      let x0 = x.float32 * s; let x1 = x0 + s
      let y0 = y.float32 * s; let y1 = y0 + s
      let z0 = z.float32 * s; let z1 = z0 + s
      if (x, y + 1, z) notin occupancy:
        b.addQuadFlat(vec3(x0, y1, z1), vec3(x1, y1, z1),
                      vec3(x1, y1, z0), vec3(x0, y1, z0),
                      vec3(0, 1, 0), color, withColor = true)
      if (x, y - 1, z) notin occupancy:
        b.addQuadFlat(vec3(x0, y0, z0), vec3(x1, y0, z0),
                      vec3(x1, y0, z1), vec3(x0, y0, z1),
                      vec3(0, -1, 0), color, withColor = true)
      if (x, y, z + 1) notin occupancy:
        b.addQuadFlat(vec3(x0, y0, z1), vec3(x1, y0, z1),
                      vec3(x1, y1, z1), vec3(x0, y1, z1),
                      vec3(0, 0, 1), color, withColor = true)
      if (x, y, z - 1) notin occupancy:
        b.addQuadFlat(vec3(x1, y0, z0), vec3(x0, y0, z0),
                      vec3(x0, y1, z0), vec3(x1, y1, z0),
                      vec3(0, 0, -1), color, withColor = true)
      if (x - 1, y, z) notin occupancy:
        b.addQuadFlat(vec3(x0, y0, z0), vec3(x0, y0, z1),
                      vec3(x0, y1, z1), vec3(x0, y1, z0),
                      vec3(-1, 0, 0), color, withColor = true)
      if (x + 1, y, z) notin occupancy:
        b.addQuadFlat(vec3(x1, y0, z1), vec3(x1, y0, z0),
                      vec3(x1, y1, z0), vec3(x1, y1, z1),
                      vec3(1, 0, 0), color, withColor = true)
    var mesh = b.mesh
    finalizeMesh(mesh)
    result.meshes = @[mesh]
    result.meshMaterial = @[0]
  # Bones + bind pose, plus the special "NO BONE" bone (raylib).
  if m3d.bones.len > 0:
    for bone in m3d.bones:
      result.bones.add BoneInfo(name: bone.name, parent: bone.parent)
      var tr = Transform(rotation: vec4(0, 0, 0, 1),
                         scale: vec3(1, 1, 1))
      if bone.pos >= 0 and bone.pos < m3d.vertices.len:
        let v = m3d.vertices[bone.pos]
        tr.translation = vec3(v.x * m3d.scale, v.y * m3d.scale,
                              v.z * m3d.scale)
      if bone.ori >= 0 and bone.ori < m3d.vertices.len:
        let v = m3d.vertices[bone.ori]
        tr.rotation = quatNormalize(vec4(v.x, v.y, v.z, v.w))
      result.bindPose.add tr
    buildPoseFromParents(result.bones, result.bindPose)
    result.bones.add BoneInfo(name: "NO BONE", parent: -1)
    result.bindPose.add Transform(rotation: vec4(0, 0, 0, 1),
                                  scale: vec3(1, 1, 1))
    for mesh in result.meshes.mitems:
      if mesh.boneIds.len > 0:
        mesh.boneCount = result.bones.len
        mesh.boneMatrices = newSeq[Matrix](result.bones.len)
        for i in 0 ..< result.bones.len:
          mesh.boneMatrices[i] = matIdentity()
  syncModelCounts(result)

proc loadM3d(fileName: string): Model =
  m3dToModel(parseM3d(fileName))

proc m3dPoseAt(m3d: M3dData, action: M3dAction, msec: int):
    seq[Transform] =
  ## Interpolated local bone transforms at a timestamp: sparse frame
  ## transforms are carried forward and lerped/slerped between frames
  ## (equivalent of m3d_pose in the reference implementation).
  result = newSeq[Transform](m3d.bones.len)
  for i, bone in m3d.bones:
    result[i] = Transform(rotation: vec4(0, 0, 0, 1),
                          scale: vec3(1, 1, 1))
    if bone.pos >= 0 and bone.pos < m3d.vertices.len:
      let v = m3d.vertices[bone.pos]
      result[i].translation = vec3(v.x * m3d.scale, v.y * m3d.scale,
                                   v.z * m3d.scale)
    if bone.ori >= 0 and bone.ori < m3d.vertices.len:
      let v = m3d.vertices[bone.ori]
      result[i].rotation = quatNormalize(vec4(v.x, v.y, v.z, v.w))
  # Effective transform per bone at each keyframe (carry-forward).
  proc applyFrame(pose: var seq[Transform], frame: M3dFrame) =
    for tr in frame.transforms:
      if tr.boneId < 0 or tr.boneId >= pose.len: continue
      if tr.pos >= 0 and tr.pos < m3d.vertices.len:
        let v = m3d.vertices[tr.pos]
        pose[tr.boneId].translation = vec3(v.x * m3d.scale,
                                           v.y * m3d.scale,
                                           v.z * m3d.scale)
      if tr.ori >= 0 and tr.ori < m3d.vertices.len:
        let v = m3d.vertices[tr.ori]
        pose[tr.boneId].rotation =
          quatNormalize(vec4(v.x, v.y, v.z, v.w))
  var prevPose = result
  var prevMsec = 0
  for frame in action.frames:
    if frame.msec > msec:
      var nextPose = prevPose
      applyFrame(nextPose, frame)
      let span = frame.msec - prevMsec
      let t = if span > 0:
          (msec - prevMsec).float32 / span.float32
        else: 0.0'f32
      for i in 0 ..< result.len:
        result[i].translation = prevPose[i].translation +
          (nextPose[i].translation - prevPose[i].translation) * t
        result[i].rotation = quatSlerp(prevPose[i].rotation,
                                       nextPose[i].rotation, t)
      return
    applyFrame(prevPose, frame)
    prevMsec = frame.msec
  result = prevPose

proc loadM3dAnimations(fileName: string): seq[ModelAnimation] =
  let m3d = parseM3d(fileName)
  if not m3d.ok or m3d.actions.len == 0 or m3d.bones.len == 0 or
     m3d.skins.len == 0:
    return @[]
  var bones: seq[BoneInfo]
  for bone in m3d.bones:
    bones.add BoneInfo(name: bone.name, parent: bone.parent)
  bones.add BoneInfo(name: "NO BONE", parent: -1)
  const AnimDelayMs = 17
  for action in m3d.actions:
    var anim: ModelAnimation
    anim.name = action.name
    anim.bones = bones
    anim.boneCount = bones.len
    anim.frameCount = max(action.durationMs div AnimDelayMs, 1)
    for frame in 0 ..< anim.frameCount:
      var pose = m3dPoseAt(m3d, action, frame * AnimDelayMs)
      buildPoseFromParents(bones[0 ..< m3d.bones.len], pose)
      pose.add Transform(rotation: vec4(0, 0, 0, 1),
                         scale: vec3(1, 1, 1))
      anim.framePoses.add pose
    result.add anim

# ------------------------------------------------------------- dispatchers
proc LoadModel*(fileName: string): Model =
  ## Load model from files (meshes and materials): .obj, .iqm,
  ## .gltf, .glb, .vox and .m3d, as in raylib.
  let lower = fileName.toLowerAscii
  if lower.endsWith(".obj"):
    result = loadObj(fileName)
  elif lower.endsWith(".iqm"):
    result = loadIqm(fileName)
  elif lower.endsWith(".gltf") or lower.endsWith(".glb"):
    result = loadGltf(fileName)
  elif lower.endsWith(".vox"):
    result = loadVox(fileName)
  elif lower.endsWith(".m3d"):
    result = loadM3d(fileName)
  else:
    logMsg("MODEL: Unsupported model file format: " & fileName)
    result = Model(transform: matIdentity())
  if result.meshes.len == 0:
    logMsg("MESH: [" & fileName & "] Failed to load model mesh(es) data")
  if result.materials.len == 0:
    result.materials = @[LoadMaterialDefault()]
    if result.meshMaterial.len < result.meshes.len:
      result.meshMaterial.setLen(result.meshes.len)
  syncModelCounts(result)

proc LoadModelAnimations*(fileName: string): seq[ModelAnimation] =
  ## Load model animations from file (.iqm, .m3d, .gltf/.glb).
  let lower = fileName.toLowerAscii
  if lower.endsWith(".iqm"):
    loadIqmAnimations(fileName)
  elif lower.endsWith(".m3d"):
    loadM3dAnimations(fileName)
  elif lower.endsWith(".gltf") or lower.endsWith(".glb"):
    loadGltfAnimations(fileName)
  else:
    logMsg("MODEL: Unsupported animation file format: " & fileName)
    @[]

proc LoadModelAnimations*(fileName: string, animCount: var int):
    seq[ModelAnimation] =
  result = LoadModelAnimations(fileName)
  animCount = result.len
