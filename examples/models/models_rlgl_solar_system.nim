## *******************************************************************************************
## *
## *   raylib [models] example - rlgl module usage with push/pop matrix transformations
## *
## *   NOTE: This example uses [rlgl] module functionality (pseudo-OpenGL 1.1 style coding)
## *
## *   Example originally created with raylib 2.5, last time updated with raylib 4.0
## *
## *   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
## *   BSD-like license that allows static linking with closed source software
## *
## *   Copyright (c) 2018-2024 Ramon Santamaria (@raysan5)
## *
## ********************************************************************************************
import std/math           # Required for: cosf(), sinf()
import rayndl
# NOTE: rlgl is included in rayndl

# ------------------------------------------------------------------------------------
# Module Functions Declaration
# ------------------------------------------------------------------------------------
proc DrawSphereBasic(color: Color)      # Draw sphere without any matrix transformation

# ------------------------------------------------------------------------------------
# Program main entry point
# ------------------------------------------------------------------------------------
proc run() =
  # Initialization
  # --------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  const sunRadius = 4.0'f32
  const earthRadius = 0.6'f32
  const earthOrbitRadius = 8.0'f32
  const moonRadius = 0.16'f32
  const moonOrbitRadius = 1.5'f32

  InitWindow(screenWidth, screenHeight, "raylib [models] example - rlgl module usage with push/pop matrix transformations")

  # Define the camera to look into our 3d world
  var camera = Camera3D()
  camera.position = vec3(16.0, 16.0, 16.0) # Camera position
  camera.target = vec3(0.0, 0.0, 0.0)      # Camera looking at point
  camera.up = vec3(0.0, 1.0, 0.0)          # Camera up vector (rotation towards target)
  camera.fovy = 45.0                       # Camera field-of-view Y
  camera.projection = CAMERA_PERSPECTIVE.ord # Camera projection type

  var rotationSpeed = 0.2'f32         # General system rotation speed

  var earthRotation = 0.0'f32         # Rotation of earth around itself (days) in degrees
  var earthOrbitRotation = 0.0'f32    # Rotation of earth around the Sun (years) in degrees
  var moonRotation = 0.0'f32          # Rotation of moon around itself
  var moonOrbitRotation = 0.0'f32     # Rotation of moon around earth in degrees

  SetTargetFPS(60)                   # Set our game to run at 60 frames-per-second
  # --------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():        # Detect window close button or ESC key
    # Update
    # ----------------------------------------------------------------------------------
    UpdateCamera(camera, CAMERA_ORBITAL.ord)

    earthRotation += (5.0 * rotationSpeed)
    earthOrbitRotation += (365.0'f32 / 360.0 * (5.0 * rotationSpeed) * rotationSpeed)
    moonRotation += (2.0 * rotationSpeed)
    moonOrbitRotation += (8.0 * rotationSpeed)
    # ----------------------------------------------------------------------------------

    # Draw
    # ----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    BeginMode3D(camera)

    rlPushMatrix()
    rlScalef(sunRadius, sunRadius, sunRadius)          # Scale Sun
    DrawSphereBasic(GOLD)                              # Draw the Sun
    rlPopMatrix()

    rlPushMatrix()
    rlRotatef(earthOrbitRotation, 0.0, 1.0, 0.0)    # Rotation for Earth orbit around Sun
    rlTranslatef(earthOrbitRadius, 0.0, 0.0)         # Translation for Earth orbit

    rlPushMatrix()
    rlRotatef(earthRotation, 0.25, 1.0, 0.0)       # Rotation for Earth itself
    rlScalef(earthRadius, earthRadius, earthRadius) # Scale Earth

    DrawSphereBasic(BLUE)                          # Draw the Earth
    rlPopMatrix()

    rlRotatef(moonOrbitRotation, 0.0, 1.0, 0.0)     # Rotation for Moon orbit around Earth
    rlTranslatef(moonOrbitRadius, 0.0, 0.0)          # Translation for Moon orbit
    rlRotatef(moonRotation, 0.0, 1.0, 0.0)          # Rotation for Moon itself
    rlScalef(moonRadius, moonRadius, moonRadius)       # Scale Moon

    DrawSphereBasic(LIGHTGRAY)                         # Draw the Moon
    rlPopMatrix()

    # Some reference elements (not affected by previous matrix transformations)
    DrawCircle3D(vec3(0.0, 0.0, 0.0), earthOrbitRadius, vec3(1, 0, 0), 90.0, Fade(RED, 0.5))
    DrawGrid(20, 1.0)

    EndMode3D()

    DrawText("EARTH ORBITING AROUND THE SUN!", 400, 10, 20, MAROON)
    DrawFPS(10, 10)

    EndDrawing()
    # ----------------------------------------------------------------------------------

  # De-Initialization
  # --------------------------------------------------------------------------------------
  CloseWindow()        # Close window and OpenGL context
  # --------------------------------------------------------------------------------------

# --------------------------------------------------------------------------------------------
# Module Functions Definitions (local)
# --------------------------------------------------------------------------------------------

# Draw sphere without any matrix transformation
# NOTE: Sphere is drawn in world position ( 0, 0, 0 ) with radius 1.0
proc DrawSphereBasic(color: Color) =
  let rings = 16
  let slices = 16

  # Make sure there is enough space in the internal render batch
  # buffer to store all required vertex, batch is reseted if required
  discard rlCheckRenderBatchLimit((rings + 2) * slices * 6)

  rlBegin(RL_TRIANGLES)
  rlColor4ub(color.r, color.g, color.b, color.a)

  for i in 0 ..< (rings + 2):
    for j in 0 ..< slices:
      rlVertex3f(cos((DEG2RAD * (270 + (180 div (rings + 1)) * i).float32).float64).float32 * sin((DEG2RAD * (j * 360 div slices).float32).float64).float32,
                 sin((DEG2RAD * (270 + (180 div (rings + 1)) * i).float32).float64).float32,
                 cos((DEG2RAD * (270 + (180 div (rings + 1)) * i).float32).float64).float32 * cos((DEG2RAD * (j * 360 div slices).float32).float64).float32)
      rlVertex3f(cos((DEG2RAD * (270 + (180 div (rings + 1)) * (i + 1)).float32).float64).float32 * sin((DEG2RAD * ((j + 1) * 360 div slices).float32).float64).float32,
                 sin((DEG2RAD * (270 + (180 div (rings + 1)) * (i + 1)).float32).float64).float32,
                 cos((DEG2RAD * (270 + (180 div (rings + 1)) * (i + 1)).float32).float64).float32 * cos((DEG2RAD * ((j + 1) * 360 div slices).float32).float64).float32)
      rlVertex3f(cos((DEG2RAD * (270 + (180 div (rings + 1)) * (i + 1)).float32).float64).float32 * sin((DEG2RAD * (j * 360 div slices).float32).float64).float32,
                 sin((DEG2RAD * (270 + (180 div (rings + 1)) * (i + 1)).float32).float64).float32,
                 cos((DEG2RAD * (270 + (180 div (rings + 1)) * (i + 1)).float32).float64).float32 * cos((DEG2RAD * (j * 360 div slices).float32).float64).float32)

      rlVertex3f(cos((DEG2RAD * (270 + (180 div (rings + 1)) * i).float32).float64).float32 * sin((DEG2RAD * (j * 360 div slices).float32).float64).float32,
                 sin((DEG2RAD * (270 + (180 div (rings + 1)) * i).float32).float64).float32,
                 cos((DEG2RAD * (270 + (180 div (rings + 1)) * i).float32).float64).float32 * cos((DEG2RAD * (j * 360 div slices).float32).float64).float32)
      rlVertex3f(cos((DEG2RAD * (270 + (180 div (rings + 1)) * (i)).float32).float64).float32 * sin((DEG2RAD * ((j + 1) * 360 div slices).float32).float64).float32,
                 sin((DEG2RAD * (270 + (180 div (rings + 1)) * (i)).float32).float64).float32,
                 cos((DEG2RAD * (270 + (180 div (rings + 1)) * (i)).float32).float64).float32 * cos((DEG2RAD * ((j + 1) * 360 div slices).float32).float64).float32)
      rlVertex3f(cos((DEG2RAD * (270 + (180 div (rings + 1)) * (i + 1)).float32).float64).float32 * sin((DEG2RAD * ((j + 1) * 360 div slices).float32).float64).float32,
                 sin((DEG2RAD * (270 + (180 div (rings + 1)) * (i + 1)).float32).float64).float32,
                 cos((DEG2RAD * (270 + (180 div (rings + 1)) * (i + 1)).float32).float64).float32 * cos((DEG2RAD * ((j + 1) * 360 div slices).float32).float64).float32)
  rlEnd()

rayndlMain: run()
