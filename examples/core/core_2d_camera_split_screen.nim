# /*******************************************************************************************
# *
# *   raylib [core] example - 2d camera split screen
# *
# *   Addapted from the core_3d_camera_split_screen example:
# *       https://github.com/raysan5/raylib/blob/master/examples/core/core_3d_camera_split_screen.c
# *
# *   Example originally created with raylib 4.5, last time updated with raylib 4.5
# *
# *   Example contributed by Gabriel dos Santos Sanches (@gabrielssanches) and reviewed by Ramon Santamaria (@raysan5)
# *
# *   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
# *   BSD-like license that allows static linking with closed source software
# *
# *   Copyright (c) 2023 Gabriel dos Santos Sanches (@gabrielssanches)
# *
# ********************************************************************************************/
#
# Translated to Nim for rayndl (raylib API on SDL_GPU).

import rayndl

const PLAYER_SIZE = 40

#------------------------------------------------------------------------------------
# Program main entry point
#------------------------------------------------------------------------------------
proc run() =
  # Initialization
  #--------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 440

  InitWindow(screenWidth, screenHeight, "raylib [core] example - 2d camera split screen")

  var player1 = rect(200, 200, PLAYER_SIZE, PLAYER_SIZE)
  var player2 = rect(250, 200, PLAYER_SIZE, PLAYER_SIZE)

  var camera1 = Camera2D()
  camera1.target = vec2(player1.x, player1.y)
  camera1.offset = vec2(200.0'f32, 200.0'f32)
  camera1.rotation = 0.0'f32
  camera1.zoom = 1.0'f32

  var camera2 = Camera2D()
  camera2.target = vec2(player2.x, player2.y)
  camera2.offset = vec2(200.0'f32, 200.0'f32)
  camera2.rotation = 0.0'f32
  camera2.zoom = 1.0'f32

  let screenCamera1 = LoadRenderTexture(screenWidth div 2, screenHeight)
  let screenCamera2 = LoadRenderTexture(screenWidth div 2, screenHeight)

  # Build a flipped rectangle the size of the split view to use for drawing later
  let splitScreenRect = rect(0.0'f32, 0.0'f32, screenCamera1.texture.width.float32, -screenCamera1.texture.height.float32)

  SetTargetFPS(60)               # Set our game to run at 60 frames-per-second
  #--------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():    # Detect window close button or ESC key
    # Update
    #----------------------------------------------------------------------------------
    if IsKeyDown(KEY_S): player1.y += 3.0'f32
    elif IsKeyDown(KEY_W): player1.y -= 3.0'f32
    if IsKeyDown(KEY_D): player1.x += 3.0'f32
    elif IsKeyDown(KEY_A): player1.x -= 3.0'f32

    if IsKeyDown(KEY_UP): player2.y -= 3.0'f32
    elif IsKeyDown(KEY_DOWN): player2.y += 3.0'f32
    if IsKeyDown(KEY_RIGHT): player2.x += 3.0'f32
    elif IsKeyDown(KEY_LEFT): player2.x -= 3.0'f32

    camera1.target = vec2(player1.x, player1.y)
    camera2.target = vec2(player2.x, player2.y)
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    BeginTextureMode(screenCamera1)
    ClearBackground(RAYWHITE)

    BeginMode2D(camera1)

    # Draw full scene with first camera
    for i in 0 ..< screenWidth div PLAYER_SIZE + 1:
      DrawLineV(vec2((PLAYER_SIZE * i).float32, 0), vec2((PLAYER_SIZE * i).float32, screenHeight.float32), LIGHTGRAY)

    for i in 0 ..< screenHeight div PLAYER_SIZE + 1:
      DrawLineV(vec2(0, (PLAYER_SIZE * i).float32), vec2(screenWidth.float32, (PLAYER_SIZE * i).float32), LIGHTGRAY)

    for i in 0 ..< screenWidth div PLAYER_SIZE:
      for j in 0 ..< screenHeight div PLAYER_SIZE:
        DrawText(TextFormat("[%i,%i]", i, j), 10 + PLAYER_SIZE * i, 15 + PLAYER_SIZE * j, 10, LIGHTGRAY)

    DrawRectangleRec(player1, RED)
    DrawRectangleRec(player2, BLUE)
    EndMode2D()

    DrawRectangle(0, 0, GetScreenWidth() div 2, 30, Fade(RAYWHITE, 0.6'f32))
    DrawText("PLAYER1: W/S/A/D to move", 10, 10, 10, MAROON)

    EndTextureMode()

    BeginTextureMode(screenCamera2)
    ClearBackground(RAYWHITE)

    BeginMode2D(camera2)

    # Draw full scene with second camera
    for i in 0 ..< screenWidth div PLAYER_SIZE + 1:
      DrawLineV(vec2((PLAYER_SIZE * i).float32, 0), vec2((PLAYER_SIZE * i).float32, screenHeight.float32), LIGHTGRAY)

    for i in 0 ..< screenHeight div PLAYER_SIZE + 1:
      DrawLineV(vec2(0, (PLAYER_SIZE * i).float32), vec2(screenWidth.float32, (PLAYER_SIZE * i).float32), LIGHTGRAY)

    for i in 0 ..< screenWidth div PLAYER_SIZE:
      for j in 0 ..< screenHeight div PLAYER_SIZE:
        DrawText(TextFormat("[%i,%i]", i, j), 10 + PLAYER_SIZE * i, 15 + PLAYER_SIZE * j, 10, LIGHTGRAY)

    DrawRectangleRec(player1, RED)
    DrawRectangleRec(player2, BLUE)

    EndMode2D()

    DrawRectangle(0, 0, GetScreenWidth() div 2, 30, Fade(RAYWHITE, 0.6'f32))
    DrawText("PLAYER2: UP/DOWN/LEFT/RIGHT to move", 10, 10, 10, DARKBLUE)

    EndTextureMode()

    # Draw both views render textures to the screen side by side
    BeginDrawing()
    ClearBackground(BLACK)

    DrawTextureRec(screenCamera1.texture, splitScreenRect, vec2(0, 0), WHITE)
    DrawTextureRec(screenCamera2.texture, splitScreenRect, vec2(screenWidth.float32 / 2.0'f32, 0), WHITE)

    DrawRectangle(GetScreenWidth() div 2 - 2, 0, 4, GetScreenHeight(), LIGHTGRAY)
    EndDrawing()

  # De-Initialization
  #--------------------------------------------------------------------------------------
  UnloadRenderTexture(screenCamera1) # Unload render texture
  UnloadRenderTexture(screenCamera2) # Unload render texture

  CloseWindow()                      # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
