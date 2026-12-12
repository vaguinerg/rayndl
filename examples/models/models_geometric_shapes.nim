## *******************************************************************************************
## *
## *   raylib [models] example - Draw some basic geometric shapes (cube, sphere, cylinder...)
## *
## *   Example originally created with raylib 1.0, last time updated with raylib 3.5
## *
## *   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
## *   BSD-like license that allows static linking with closed source software
## *
## *   Copyright (c) 2014-2024 Ramon Santamaria (@raysan5)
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

  InitWindow(screenWidth, screenHeight, "raylib [models] example - geometric shapes")

  # Define the camera to look into our 3d world
  var camera = Camera3D()
  camera.position = vec3(0.0, 10.0, 10.0)
  camera.target = vec3(0.0, 0.0, 0.0)
  camera.up = vec3(0.0, 1.0, 0.0)
  camera.fovy = 45.0
  camera.projection = CAMERA_PERSPECTIVE.ord

  SetTargetFPS(60)               # Set our game to run at 60 frames-per-second
  # --------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():    # Detect window close button or ESC key
    # Update
    # ----------------------------------------------------------------------------------
    # TODO: Update your variables here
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

    DrawCapsule(vec3(-3.0, 1.5, -4.0), vec3(-4.0, -1.0, -4.0), 1.2, 8, 8, VIOLET)
    DrawCapsuleWires(vec3(-3.0, 1.5, -4.0), vec3(-4.0, -1.0, -4.0), 1.2, 8, 8, PURPLE)

    DrawGrid(10, 1.0)        # Draw a grid

    EndMode3D()

    DrawFPS(10, 10)

    EndDrawing()
    # ----------------------------------------------------------------------------------

  # De-Initialization
  # --------------------------------------------------------------------------------------
  CloseWindow()        # Close window and OpenGL context
  # --------------------------------------------------------------------------------------

rayndlMain: run()
