## *******************************************************************************************
## *
## *   raylib [models] example - Drawing billboards
## *
## *   Example originally created with raylib 1.3, last time updated with raylib 3.5
## *
## *   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
## *   BSD-like license that allows static linking with closed source software
## *
## *   Copyright (c) 2015-2024 Ramon Santamaria (@raysan5)
## *
## ********************************************************************************************
import rayndl

# ------------------------------------------------------------------------------------
# Program main entry point
# ------------------------------------------------------------------------------------
proc run() =
  # Initialization
  # --------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  InitWindow(screenWidth, screenHeight, "raylib [models] example - drawing billboards")

  # Define the camera to look into our 3d world
  var camera = Camera3D()
  camera.position = vec3(5.0, 4.0, 5.0)    # Camera position
  camera.target = vec3(0.0, 2.0, 0.0)      # Camera looking at point
  camera.up = vec3(0.0, 1.0, 0.0)          # Camera up vector (rotation towards target)
  camera.fovy = 45.0                       # Camera field-of-view Y
  camera.projection = CAMERA_PERSPECTIVE.ord # Camera projection type

  var bill = LoadTexture("resources/billboard.png")    # Our billboard texture
  let billPositionStatic = vec3(0.0, 2.0, 0.0)         # Position of static billboard
  let billPositionRotating = vec3(1.0, 2.0, 1.0)       # Position of rotating billboard

  # Entire billboard texture, source is used to take a segment from a larger texture.
  let source = rect(0.0, 0.0, bill.width.float32, bill.height.float32)

  # NOTE: Billboard locked on axis-Y
  let billUp = vec3(0.0, 1.0, 0.0)

  # Set the height of the rotating billboard to 1.0 with the aspect ratio fixed
  let size = vec2(source.width / source.height, 1.0)

  # Rotate around origin
  # Here we choose to rotate around the image center
  let origin = Vector2Scale(size, 0.5)

  # Distance is needed for the correct billboard draw order
  # Larger distance (further away from the camera) should be drawn prior to smaller distance.
  var distanceStatic: float32
  var distanceRotating: float32
  var rotation = 0.0'f32

  SetTargetFPS(60)                   # Set our game to run at 60 frames-per-second
  # --------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():        # Detect window close button or ESC key
    # Update
    # ----------------------------------------------------------------------------------
    UpdateCamera(camera, CAMERA_ORBITAL.ord)

    rotation += 0.4
    distanceStatic = Vector3Distance(camera.position, billPositionStatic)
    distanceRotating = Vector3Distance(camera.position, billPositionRotating)
    # ----------------------------------------------------------------------------------

    # Draw
    # ----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    BeginMode3D(camera)

    DrawGrid(10, 1.0)        # Draw a grid

    # Draw order matters!
    if distanceStatic > distanceRotating:
      DrawBillboard(camera, bill, billPositionStatic, 2.0, WHITE)
      DrawBillboardPro(camera, bill, source, billPositionRotating, billUp, size, origin, rotation, WHITE)
    else:
      DrawBillboardPro(camera, bill, source, billPositionRotating, billUp, size, origin, rotation, WHITE)
      DrawBillboard(camera, bill, billPositionStatic, 2.0, WHITE)

    EndMode3D()

    DrawFPS(10, 10)

    EndDrawing()
    # ----------------------------------------------------------------------------------

  # De-Initialization
  # --------------------------------------------------------------------------------------
  UnloadTexture(bill)        # Unload texture

  CloseWindow()              # Close window and OpenGL context
  # --------------------------------------------------------------------------------------

rayndlMain: run()
