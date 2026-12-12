## *******************************************************************************************
## *
## *   raylib example - point rendering
## *
## *   Example originally created with raylib 5.0, last time updated with raylib 5.0
## *
## *   Example contributed by Reese Gallagher (@satchelfrost) and reviewed by Ramon Santamaria (@raysan5)
## *
## *   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
## *   BSD-like license that allows static linking with closed source software
## *
## *   Copyright (c) 2024 Reese Gallagher (@satchelfrost)
## *
## ********************************************************************************************
import std/math          # Required for: cos(), sin()
import rayndl

# Required for: rand()
proc rand(): cint {.importc: "rand", header: "<stdlib.h>".}
const RAND_MAX = 2147483647

const MAX_POINTS = 10000000     # 10 million
const MIN_POINTS = 1000         # 1 thousand

# Generate mesh using points
proc GenMeshPoints(numPoints: int): Mesh

# ------------------------------------------------------------------------------------
# Program main entry point
# ------------------------------------------------------------------------------------
proc run() =
  # Initialization
  # --------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  InitWindow(screenWidth, screenHeight, "raylib [models] example - point rendering")

  var camera = Camera3D(
      position: vec3(3.0, 3.0, 3.0),
      target: vec3(0.0, 0.0, 0.0),
      up: vec3(0.0, 1.0, 0.0),
      fovy: 45.0,
      projection: CAMERA_PERSPECTIVE.ord
  )

  let position = vec3(0.0, 0.0, 0.0)
  var useDrawModelPoints = true
  var numPointsChanged = false
  var numPoints = 1000

  var mesh = GenMeshPoints(numPoints)
  var model = LoadModelFromMesh(mesh)

  #SetTargetFPS(60)
  # --------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():
    # Update
    # ----------------------------------------------------------------------------------
    UpdateCamera(camera, CAMERA_ORBITAL.ord)

    if IsKeyPressed(KEY_SPACE): useDrawModelPoints = not useDrawModelPoints
    if IsKeyPressed(KEY_UP):
      numPoints = if numPoints * 10 > MAX_POINTS: MAX_POINTS else: numPoints * 10
      numPointsChanged = true
    if IsKeyPressed(KEY_DOWN):
      numPoints = if numPoints div 10 < MIN_POINTS: MIN_POINTS else: numPoints div 10
      numPointsChanged = true

    # Upload a different point cloud size
    if numPointsChanged:
      UnloadModel(model)
      mesh = GenMeshPoints(numPoints)
      model = LoadModelFromMesh(mesh)
      numPointsChanged = false
    # ----------------------------------------------------------------------------------

    # Draw
    # ----------------------------------------------------------------------------------
    BeginDrawing()
    ClearBackground(BLACK)

    BeginMode3D(camera)

    # The new method only uploads the points once to the GPU
    if useDrawModelPoints:
      DrawModelPoints(model, position, 1.0, WHITE)
    else:
      # The old method must continually draw the "points" (lines)
      for i in 0 ..< numPoints:
        let pos = Vector3(
            x: mesh.vertices[i * 3 + 0],
            y: mesh.vertices[i * 3 + 1],
            z: mesh.vertices[i * 3 + 2],
        )
        let color = Color(
            r: mesh.colors[i * 4 + 0],
            g: mesh.colors[i * 4 + 1],
            b: mesh.colors[i * 4 + 2],
            a: mesh.colors[i * 4 + 3],
        )

        DrawPoint3D(pos, color)

    # Draw a unit sphere for reference
    DrawSphereWires(position, 1.0, 10, 10, YELLOW)

    EndMode3D()

    # Draw UI text
    DrawText(TextFormat("Point Count: %d", numPoints), 20, screenHeight - 50, 40, WHITE)
    DrawText("Up - increase points", 20, 70, 20, WHITE)
    DrawText("Down - decrease points", 20, 100, 20, WHITE)
    DrawText("Space - drawing function", 20, 130, 20, WHITE)

    if useDrawModelPoints: DrawText("Using: DrawModelPoints()", 20, 160, 20, GREEN)
    else: DrawText("Using: DrawPoint3D()", 20, 160, 20, RED)

    DrawFPS(10, 10)

    EndDrawing()
    # ----------------------------------------------------------------------------------

  # De-Initialization
  # --------------------------------------------------------------------------------------
  UnloadModel(model)

  CloseWindow()
  # --------------------------------------------------------------------------------------

# Generate a spherical point cloud
proc GenMeshPoints(numPoints: int): Mesh =
  var mesh = Mesh(
      triangleCount: 1,
      vertexCount: numPoints,
      # NOTE: rayndl mesh arrays are seqs (MemAlloc in the C code)
      vertices: newSeq[float32](numPoints * 3),
      colors: newSeq[uint8](numPoints * 4),
  )

  # https://en.wikipedia.org/wiki/Spherical_coordinate_system
  for i in 0 ..< numPoints:
    let theta = (PI * rand().float64 / RAND_MAX.float64).float32
    let phi = (2.0 * PI * rand().float64 / RAND_MAX.float64).float32
    let r = (10.0 * rand().float64 / RAND_MAX.float64).float32

    mesh.vertices[i * 3 + 0] = r * sin(theta.float64).float32 * cos(phi.float64).float32
    mesh.vertices[i * 3 + 1] = r * sin(theta.float64).float32 * sin(phi.float64).float32
    mesh.vertices[i * 3 + 2] = r * cos(theta.float64).float32

    let color = ColorFromHSV(r * 360.0, 1.0, 1.0)

    mesh.colors[i * 4 + 0] = color.r
    mesh.colors[i * 4 + 1] = color.g
    mesh.colors[i * 4 + 2] = color.b
    mesh.colors[i * 4 + 3] = color.a

  # Upload mesh data from CPU (RAM) to GPU (VRAM) memory
  UploadMesh(mesh, false)

  mesh

rayndlMain: run()
