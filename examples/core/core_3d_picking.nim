# /*******************************************************************************************
# *
# *   raylib [core] example - Picking in 3d mode
# *
# *   Example originally created with raylib 1.3, last time updated with raylib 4.0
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

  InitWindow(screenWidth, screenHeight, "raylib [core] example - 3d picking")

  # Define the camera to look into our 3d world
  var camera = Camera3D()
  camera.position = vec3(10.0'f32, 10.0'f32, 10.0'f32) # Camera position
  camera.target = vec3(0.0'f32, 0.0'f32, 0.0'f32)      # Camera looking at point
  camera.up = vec3(0.0'f32, 1.0'f32, 0.0'f32)          # Camera up vector (rotation towards target)
  camera.fovy = 45.0'f32                                # Camera field-of-view Y
  camera.projection = CAMERA_PERSPECTIVE.ord             # Camera projection type

  let cubePosition = vec3(0.0'f32, 1.0'f32, 0.0'f32)
  let cubeSize = vec3(2.0'f32, 2.0'f32, 2.0'f32)

  var ray = Ray()                    # Picking line ray
  var collision = RayCollision()     # Ray collision hit info

  SetTargetFPS(60)                   # Set our game to run at 60 frames-per-second
  #--------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():        # Detect window close button or ESC key
    # Update
    #----------------------------------------------------------------------------------
    if IsCursorHidden(): UpdateCamera(camera, CAMERA_FIRST_PERSON.ord)

    # Toggle camera controls
    if IsMouseButtonPressed(MOUSE_BUTTON_RIGHT):
      if IsCursorHidden(): EnableCursor()
      else: DisableCursor()

    if IsMouseButtonPressed(MOUSE_BUTTON_LEFT):
      if not collision.hit:
        ray = GetScreenToWorldRay(GetMousePosition(), camera)

        # Check collision between ray and box
        collision = GetRayCollisionBox(ray,
            BoundingBox(min: vec3(cubePosition.x - cubeSize.x / 2, cubePosition.y - cubeSize.y / 2, cubePosition.z - cubeSize.z / 2),
                        max: vec3(cubePosition.x + cubeSize.x / 2, cubePosition.y + cubeSize.y / 2, cubePosition.z + cubeSize.z / 2)))
      else: collision.hit = false
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    BeginMode3D(camera)

    if collision.hit:
      DrawCube(cubePosition, cubeSize.x, cubeSize.y, cubeSize.z, RED)
      DrawCubeWires(cubePosition, cubeSize.x, cubeSize.y, cubeSize.z, MAROON)

      DrawCubeWires(cubePosition, cubeSize.x + 0.2'f32, cubeSize.y + 0.2'f32, cubeSize.z + 0.2'f32, GREEN)
    else:
      DrawCube(cubePosition, cubeSize.x, cubeSize.y, cubeSize.z, GRAY)
      DrawCubeWires(cubePosition, cubeSize.x, cubeSize.y, cubeSize.z, DARKGRAY)

    DrawRay(ray, MAROON)
    DrawGrid(10, 1.0'f32)

    EndMode3D()

    DrawText("Try clicking on the box with your mouse!", 240, 10, 20, DARKGRAY)

    if collision.hit: DrawText("BOX SELECTED", (screenWidth - MeasureText("BOX SELECTED", 30)) div 2, (screenHeight.float32 * 0.1'f32).int, 30, GREEN)

    DrawText("Right click mouse to toggle camera controls", 10, 430, 10, GRAY)

    DrawFPS(10, 10)

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  CloseWindow()        # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
