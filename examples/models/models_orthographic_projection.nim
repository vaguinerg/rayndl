## *******************************************************************************************
## *
## *   raylib [models] example - Show the difference between perspective and orthographic projection
## *
## *   Example originally created with raylib 2.0, last time updated with raylib 3.7
## *
## *   Example contributed by Max Danielsson (@autious) and reviewed by Ramon Santamaria (@raysan5)
## *
## *   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
## *   BSD-like license that allows static linking with closed source software
## *
## *   Copyright (c) 2018-2024 Max Danielsson (@autious) and Ramon Santamaria (@raysan5)
## *
## ********************************************************************************************
import rayndl

const FOVY_PERSPECTIVE = 45.0'f32
const WIDTH_ORTHOGRAPHIC = 10.0'f32

# ------------------------------------------------------------------------------------
# Program main entry point
# ------------------------------------------------------------------------------------
proc run() =
  # Initialization
  # --------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  InitWindow(screenWidth, screenHeight, "raylib [models] example - geometric shapes")

  # Define the camera to look into our 3d world
  var camera = Camera3D(position: vec3(0.0, 10.0, 10.0), target: vec3(0.0, 0.0, 0.0),
                        up: vec3(0.0, 1.0, 0.0), fovy: FOVY_PERSPECTIVE,
                        projection: CAMERA_PERSPECTIVE.ord)

  SetTargetFPS(60)               # Set our game to run at 60 frames-per-second
  # --------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():    # Detect window close button or ESC key
    # Update
    # ----------------------------------------------------------------------------------
    if IsKeyPressed(KEY_SPACE):
      if camera.projection == CAMERA_PERSPECTIVE.ord:
        camera.fovy = WIDTH_ORTHOGRAPHIC
        camera.projection = CAMERA_ORTHOGRAPHIC.ord
      else:
        camera.fovy = FOVY_PERSPECTIVE
        camera.projection = CAMERA_PERSPECTIVE.ord
    # ----------------------------------------------------------------------------------

    # Draw
    # ----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    BeginMode3D(camera)

    DrawCube(vec3(-4.0, 0.0, 2.0), 2.0, 5.0, 2.0, RED)
    DrawCubeWires(vec3(-4.0, 0.0, 2.0), 2.0, 5.0, 2.0, GOLD)
    DrawCubeWires(vec3(-4.0, 0.0, -2.0), 3.0, 6.0, 2.0, MAROON)

    DrawSphere(vec3(-1.0, 0.0, -2.0), 1.0, GREEN)
    DrawSphereWires(vec3(1.0, 0.0, 2.0), 2.0, 16, 16, LIME)

    DrawCylinder(vec3(4.0, 0.0, -2.0), 1.0, 2.0, 3.0, 4, SKYBLUE)
    DrawCylinderWires(vec3(4.0, 0.0, -2.0), 1.0, 2.0, 3.0, 4, DARKBLUE)
    DrawCylinderWires(vec3(4.5, -1.0, 2.0), 1.0, 1.0, 2.0, 6, BROWN)

    DrawCylinder(vec3(1.0, 0.0, -4.0), 0.0, 1.5, 3.0, 8, GOLD)
    DrawCylinderWires(vec3(1.0, 0.0, -4.0), 0.0, 1.5, 3.0, 8, PINK)

    DrawGrid(10, 1.0)        # Draw a grid

    EndMode3D()

    DrawText("Press Spacebar to switch camera type", 10, GetScreenHeight() - 30, 20, DARKGRAY)

    if camera.projection == CAMERA_ORTHOGRAPHIC.ord: DrawText("ORTHOGRAPHIC", 10, 40, 20, BLACK)
    elif camera.projection == CAMERA_PERSPECTIVE.ord: DrawText("PERSPECTIVE", 10, 40, 20, BLACK)

    DrawFPS(10, 10)

    EndDrawing()
    # ----------------------------------------------------------------------------------

  # De-Initialization
  # --------------------------------------------------------------------------------------
  CloseWindow()        # Close window and OpenGL context
  # --------------------------------------------------------------------------------------

rayndlMain: run()
