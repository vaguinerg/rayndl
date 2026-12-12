# /*******************************************************************************************
# *
# *   raylib [core] example - Initialize 3d camera free
# *
# *   Example originally created with raylib 1.3, last time updated with raylib 1.3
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

  InitWindow(screenWidth, screenHeight, "raylib [core] example - 3d camera free")

  # Define the camera to look into our 3d world
  var camera = Camera3D()
  camera.position = vec3(10.0'f32, 10.0'f32, 10.0'f32) # Camera position
  camera.target = vec3(0.0'f32, 0.0'f32, 0.0'f32)      # Camera looking at point
  camera.up = vec3(0.0'f32, 1.0'f32, 0.0'f32)          # Camera up vector (rotation towards target)
  camera.fovy = 45.0'f32                                # Camera field-of-view Y
  camera.projection = CAMERA_PERSPECTIVE.ord             # Camera projection type

  let cubePosition = vec3(0.0'f32, 0.0'f32, 0.0'f32)

  DisableCursor()                    # Limit cursor to relative movement inside the window

  SetTargetFPS(60)                   # Set our game to run at 60 frames-per-second
  #--------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():        # Detect window close button or ESC key
    # Update
    #----------------------------------------------------------------------------------
    UpdateCamera(camera, CAMERA_FREE.ord)

    if IsKeyPressed(KEY_Z): camera.target = vec3(0.0'f32, 0.0'f32, 0.0'f32)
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

    DrawRectangle(10, 10, 320, 93, Fade(SKYBLUE, 0.5'f32))
    DrawRectangleLines(10, 10, 320, 93, BLUE)

    DrawText("Free camera default controls:", 20, 20, 10, BLACK)
    DrawText("- Mouse Wheel to Zoom in-out", 40, 40, 10, DARKGRAY)
    DrawText("- Mouse Wheel Pressed to Pan", 40, 60, 10, DARKGRAY)
    DrawText("- Z to zoom to (0, 0, 0)", 40, 80, 10, DARKGRAY)

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  CloseWindow()        # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
