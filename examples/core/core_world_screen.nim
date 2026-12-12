# /*******************************************************************************************
# *
# *   raylib [core] example - World to screen
# *
# *   Example originally created with raylib 1.3, last time updated with raylib 1.4
# *
# *   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
# *   BSD-like license that allows static linking with closed source software
# *
# *   Copyright (c) 2015-2024 Ramon Santamaria (@raysan5)
# *
# ********************************************************************************************/
#
# Translated to Nim for rayndl (raylib API on SDL_GPU).

import rayndl

#------------------------------------------------------------------------------------
# Program main entry point
#------------------------------------------------------------------------------------
proc run() =
  # Initialization
  #--------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  InitWindow(screenWidth, screenHeight, "raylib [core] example - core world screen")

  # Define the camera to look into our 3d world
  var camera = Camera3D()
  camera.position = vec3(10.0'f32, 10.0'f32, 10.0'f32) # Camera position
  camera.target = vec3(0.0'f32, 0.0'f32, 0.0'f32)      # Camera looking at point
  camera.up = vec3(0.0'f32, 1.0'f32, 0.0'f32)          # Camera up vector (rotation towards target)
  camera.fovy = 45.0'f32                                # Camera field-of-view Y
  camera.projection = CAMERA_PERSPECTIVE.ord             # Camera projection type

  let cubePosition = vec3(0.0'f32, 0.0'f32, 0.0'f32)
  var cubeScreenPosition = vec2(0.0'f32, 0.0'f32)

  DisableCursor()                    # Limit cursor to relative movement inside the window

  SetTargetFPS(60)                   # Set our game to run at 60 frames-per-second
  #--------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():        # Detect window close button or ESC key
    # Update
    #----------------------------------------------------------------------------------
    UpdateCamera(camera, CAMERA_THIRD_PERSON.ord)

    # Calculate cube screen space position (with a little offset to be in top)
    cubeScreenPosition = GetWorldToScreen(vec3(cubePosition.x, cubePosition.y + 2.5'f32, cubePosition.z), camera)
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    BeginMode3D(camera)

    DrawCube(cubePosition, 2.0'f32, 2.0'f32, 2.0'f32, RED)
    DrawCubeWires(cubePosition, 2.0'f32, 2.0'f32, 2.0'f32, MAROON)

    DrawGrid(10, 1.0'f32)

    EndMode3D()

    DrawText("Enemy: 100 / 100", cubeScreenPosition.x.int - MeasureText("Enemy: 100/100", 20) div 2, cubeScreenPosition.y.int, 20, BLACK)

    DrawText(TextFormat("Cube position in screen space coordinates: [%i, %i]", cubeScreenPosition.x.int, cubeScreenPosition.y.int), 10, 10, 20, LIME)
    DrawText("Text 2d should be always on top of the cube", 10, 40, 20, GRAY)

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  CloseWindow()        # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
