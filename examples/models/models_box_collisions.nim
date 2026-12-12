## *******************************************************************************************
## *
## *   raylib [models] example - Detect basic 3d collisions (box vs sphere vs box)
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

  InitWindow(screenWidth, screenHeight, "raylib [models] example - box collisions")

  # Define the camera to look into our 3d world
  var camera = Camera3D(position: vec3(0.0, 10.0, 10.0), target: vec3(0.0, 0.0, 0.0),
                        up: vec3(0.0, 1.0, 0.0), fovy: 45.0, projection: 0)

  var playerPosition = vec3(0.0, 1.0, 2.0)
  let playerSize = vec3(1.0, 2.0, 1.0)
  var playerColor = GREEN

  let enemyBoxPos = vec3(-4.0, 1.0, 0.0)
  let enemyBoxSize = vec3(2.0, 2.0, 2.0)

  let enemySpherePos = vec3(4.0, 0.0, 0.0)
  let enemySphereSize = 1.5'f32

  var collision = false

  SetTargetFPS(60)               # Set our game to run at 60 frames-per-second
  # --------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():    # Detect window close button or ESC key
    # Update
    # ----------------------------------------------------------------------------------

    # Move player
    if IsKeyDown(KEY_RIGHT): playerPosition.x += 0.2
    elif IsKeyDown(KEY_LEFT): playerPosition.x -= 0.2
    elif IsKeyDown(KEY_DOWN): playerPosition.z += 0.2
    elif IsKeyDown(KEY_UP): playerPosition.z -= 0.2

    collision = false

    # Check collisions player vs enemy-box
    if CheckCollisionBoxes(
        BoundingBox(min: vec3(playerPosition.x - playerSize.x / 2,
                              playerPosition.y - playerSize.y / 2,
                              playerPosition.z - playerSize.z / 2),
                    max: vec3(playerPosition.x + playerSize.x / 2,
                              playerPosition.y + playerSize.y / 2,
                              playerPosition.z + playerSize.z / 2)),
        BoundingBox(min: vec3(enemyBoxPos.x - enemyBoxSize.x / 2,
                              enemyBoxPos.y - enemyBoxSize.y / 2,
                              enemyBoxPos.z - enemyBoxSize.z / 2),
                    max: vec3(enemyBoxPos.x + enemyBoxSize.x / 2,
                              enemyBoxPos.y + enemyBoxSize.y / 2,
                              enemyBoxPos.z + enemyBoxSize.z / 2))):
      collision = true

    # Check collisions player vs enemy-sphere
    if CheckCollisionBoxSphere(
        BoundingBox(min: vec3(playerPosition.x - playerSize.x / 2,
                              playerPosition.y - playerSize.y / 2,
                              playerPosition.z - playerSize.z / 2),
                    max: vec3(playerPosition.x + playerSize.x / 2,
                              playerPosition.y + playerSize.y / 2,
                              playerPosition.z + playerSize.z / 2)),
        enemySpherePos, enemySphereSize):
      collision = true

    if collision: playerColor = RED
    else: playerColor = GREEN
    # ----------------------------------------------------------------------------------

    # Draw
    # ----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    BeginMode3D(camera)

    # Draw enemy-box
    DrawCube(enemyBoxPos, enemyBoxSize.x, enemyBoxSize.y, enemyBoxSize.z, GRAY)
    DrawCubeWires(enemyBoxPos, enemyBoxSize.x, enemyBoxSize.y, enemyBoxSize.z, DARKGRAY)

    # Draw enemy-sphere
    DrawSphere(enemySpherePos, enemySphereSize, GRAY)
    DrawSphereWires(enemySpherePos, enemySphereSize, 16, 16, DARKGRAY)

    # Draw player
    DrawCubeV(playerPosition, playerSize, playerColor)

    DrawGrid(10, 1.0)        # Draw a grid

    EndMode3D()

    DrawText("Move player with arrow keys to collide", 220, 40, 20, GRAY)

    DrawFPS(10, 10)

    EndDrawing()
    # ----------------------------------------------------------------------------------

  # De-Initialization
  # --------------------------------------------------------------------------------------
  CloseWindow()        # Close window and OpenGL context
  # --------------------------------------------------------------------------------------

rayndlMain: run()
