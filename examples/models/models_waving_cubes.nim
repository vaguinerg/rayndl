## *******************************************************************************************
## *
## *   raylib [models] example - Waving cubes
## *
## *   Example originally created with raylib 2.5, last time updated with raylib 3.7
## *
## *   Example contributed by Codecat (@codecat) and reviewed by Ramon Santamaria (@raysan5)
## *
## *   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
## *   BSD-like license that allows static linking with closed source software
## *
## *   Copyright (c) 2019-2024 Codecat (@codecat) and Ramon Santamaria (@raysan5)
## *
## ********************************************************************************************
import std/math       # Required for: sinf()
import rayndl

# ------------------------------------------------------------------------------------
# Program main entry point
# ------------------------------------------------------------------------------------
proc run() =
  # Initialization
  # --------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  InitWindow(screenWidth, screenHeight, "raylib [models] example - waving cubes")

  # Initialize the camera
  var camera = Camera3D()
  camera.position = vec3(30.0, 20.0, 30.0) # Camera position
  camera.target = vec3(0.0, 0.0, 0.0)      # Camera looking at point
  camera.up = vec3(0.0, 1.0, 0.0)          # Camera up vector (rotation towards target)
  camera.fovy = 70.0                       # Camera field-of-view Y
  camera.projection = CAMERA_PERSPECTIVE.ord # Camera projection type

  # Specify the amount of blocks in each direction
  const numBlocks = 15

  SetTargetFPS(60)
  # --------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():
    # Update
    # ----------------------------------------------------------------------------------
    let time = GetTime()

    # Calculate time scale for cube position and size
    let scale = (2.0'f32 + sin(time).float32) * 0.7'f32

    # Move camera around the scene
    let cameraTime = time * 0.3
    camera.position.x = cos(cameraTime).float32 * 40.0'f32
    camera.position.z = sin(cameraTime).float32 * 40.0'f32
    # ----------------------------------------------------------------------------------

    # Draw
    # ----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    BeginMode3D(camera)

    DrawGrid(10, 5.0)

    for x in 0 ..< numBlocks:
      for y in 0 ..< numBlocks:
        for z in 0 ..< numBlocks:
          # Scale of the blocks depends on x/y/z positions
          let blockScale = (x + y + z).float32 / 30.0'f32

          # Scatter makes the waving effect by adding blockScale over time
          let scatter = sin((blockScale * 20.0'f32 + (time * 4.0).float32).float64).float32

          # Calculate the cube position
          let cubePos = vec3(
              (x - numBlocks div 2).float32 * (scale * 3.0'f32) + scatter,
              (y - numBlocks div 2).float32 * (scale * 2.0'f32) + scatter,
              (z - numBlocks div 2).float32 * (scale * 3.0'f32) + scatter
          )

          # Pick a color with a hue depending on cube position for the rainbow color effect
          # NOTE: This function is quite costly to be done per cube and frame,
          # pre-catching the results into a separate array could improve performance
          let cubeColor = ColorFromHSV((((x + y + z) * 18) mod 360).float32, 0.75, 0.9)

          # Calculate cube size
          let cubeSize = (2.4'f32 - scale) * blockScale

          # And finally, draw the cube!
          DrawCube(cubePos, cubeSize, cubeSize, cubeSize, cubeColor)

    EndMode3D()

    DrawFPS(10, 10)

    EndDrawing()
    # ----------------------------------------------------------------------------------

  # De-Initialization
  # --------------------------------------------------------------------------------------
  CloseWindow()        # Close window and OpenGL context
  # --------------------------------------------------------------------------------------

rayndlMain: run()
