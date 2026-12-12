# /*******************************************************************************************
# *
# *   raylib [core] example - 3d cmaera split screen
# *
# *   Example originally created with raylib 3.7, last time updated with raylib 4.0
# *
# *   Example contributed by Jeffery Myers (@JeffM2501) and reviewed by Ramon Santamaria (@raysan5)
# *
# *   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
# *   BSD-like license that allows static linking with closed source software
# *
# *   Copyright (c) 2021-2024 Jeffery Myers (@JeffM2501)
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

  InitWindow(screenWidth, screenHeight, "raylib [core] example - 3d camera split screen")

  # Setup player 1 camera and screen
  var cameraPlayer1 = Camera3D()
  cameraPlayer1.fovy = 45.0'f32
  cameraPlayer1.up.y = 1.0'f32
  cameraPlayer1.target.y = 1.0'f32
  cameraPlayer1.position.z = -3.0'f32
  cameraPlayer1.position.y = 1.0'f32

  let screenPlayer1 = LoadRenderTexture(screenWidth div 2, screenHeight)

  # Setup player two camera and screen
  var cameraPlayer2 = Camera3D()
  cameraPlayer2.fovy = 45.0'f32
  cameraPlayer2.up.y = 1.0'f32
  cameraPlayer2.target.y = 3.0'f32
  cameraPlayer2.position.x = -3.0'f32
  cameraPlayer2.position.y = 3.0'f32

  let screenPlayer2 = LoadRenderTexture(screenWidth div 2, screenHeight)

  # Build a flipped rectangle the size of the split view to use for drawing later
  let splitScreenRect = rect(0.0'f32, 0.0'f32, screenPlayer1.texture.width.float32, -screenPlayer1.texture.height.float32)

  # Grid data
  let count = 5
  let spacing = 4.0'f32

  SetTargetFPS(60)               # Set our game to run at 60 frames-per-second
  #--------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():    # Detect window close button or ESC key
    # Update
    #----------------------------------------------------------------------------------
    # If anyone moves this frame, how far will they move based on the time since the last frame
    # this moves thigns at 10 world units per second, regardless of the actual FPS
    let offsetThisFrame = 10.0'f32 * GetFrameTime()

    # Move Player1 forward and backwards (no turning)
    if IsKeyDown(KEY_W):
      cameraPlayer1.position.z += offsetThisFrame
      cameraPlayer1.target.z += offsetThisFrame
    elif IsKeyDown(KEY_S):
      cameraPlayer1.position.z -= offsetThisFrame
      cameraPlayer1.target.z -= offsetThisFrame

    # Move Player2 forward and backwards (no turning)
    if IsKeyDown(KEY_UP):
      cameraPlayer2.position.x += offsetThisFrame
      cameraPlayer2.target.x += offsetThisFrame
    elif IsKeyDown(KEY_DOWN):
      cameraPlayer2.position.x -= offsetThisFrame
      cameraPlayer2.target.x -= offsetThisFrame
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    # Draw Player1 view to the render texture
    BeginTextureMode(screenPlayer1)
    ClearBackground(SKYBLUE)

    BeginMode3D(cameraPlayer1)

    # Draw scene: grid of cube trees on a plane to make a "world"
    DrawPlane(vec3(0, 0, 0), vec2(50, 50), BEIGE) # Simple world plane

    var x = -count.float32 * spacing
    while x <= count.float32 * spacing:
      var z = -count.float32 * spacing
      while z <= count.float32 * spacing:
        DrawCube(vec3(x, 1.5'f32, z), 1, 1, 1, LIME)
        DrawCube(vec3(x, 0.5'f32, z), 0.25'f32, 1, 0.25'f32, BROWN)
        z += spacing
      x += spacing

    # Draw a cube at each player's position
    DrawCube(cameraPlayer1.position, 1, 1, 1, RED)
    DrawCube(cameraPlayer2.position, 1, 1, 1, BLUE)

    EndMode3D()

    DrawRectangle(0, 0, GetScreenWidth() div 2, 40, Fade(RAYWHITE, 0.8'f32))
    DrawText("PLAYER1: W/S to move", 10, 10, 20, MAROON)

    EndTextureMode()

    # Draw Player2 view to the render texture
    BeginTextureMode(screenPlayer2)
    ClearBackground(SKYBLUE)

    BeginMode3D(cameraPlayer2)

    # Draw scene: grid of cube trees on a plane to make a "world"
    DrawPlane(vec3(0, 0, 0), vec2(50, 50), BEIGE) # Simple world plane

    x = -count.float32 * spacing
    while x <= count.float32 * spacing:
      var z = -count.float32 * spacing
      while z <= count.float32 * spacing:
        DrawCube(vec3(x, 1.5'f32, z), 1, 1, 1, LIME)
        DrawCube(vec3(x, 0.5'f32, z), 0.25'f32, 1, 0.25'f32, BROWN)
        z += spacing
      x += spacing

    # Draw a cube at each player's position
    DrawCube(cameraPlayer1.position, 1, 1, 1, RED)
    DrawCube(cameraPlayer2.position, 1, 1, 1, BLUE)

    EndMode3D()

    DrawRectangle(0, 0, GetScreenWidth() div 2, 40, Fade(RAYWHITE, 0.8'f32))
    DrawText("PLAYER2: UP/DOWN to move", 10, 10, 20, DARKBLUE)

    EndTextureMode()

    # Draw both views render textures to the screen side by side
    BeginDrawing()
    ClearBackground(BLACK)

    DrawTextureRec(screenPlayer1.texture, splitScreenRect, vec2(0, 0), WHITE)
    DrawTextureRec(screenPlayer2.texture, splitScreenRect, vec2(screenWidth.float32 / 2.0'f32, 0), WHITE)

    DrawRectangle(GetScreenWidth() div 2 - 2, 0, 4, GetScreenHeight(), LIGHTGRAY)
    EndDrawing()

  # De-Initialization
  #--------------------------------------------------------------------------------------
  UnloadRenderTexture(screenPlayer1) # Unload render texture
  UnloadRenderTexture(screenPlayer2) # Unload render texture

  CloseWindow()                      # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
