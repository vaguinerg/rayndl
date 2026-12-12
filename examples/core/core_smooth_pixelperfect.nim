# /*******************************************************************************************
# *
# *   raylib [core] example - Smooth Pixel-perfect camera
# *
# *   Example originally created with raylib 3.7, last time updated with raylib 4.0
# *
# *   Example contributed by Giancamillo Alessandroni (@NotManyIdeasDev) and
# *   reviewed by Ramon Santamaria (@raysan5)
# *
# *   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
# *   BSD-like license that allows static linking with closed source software
# *
# *   Copyright (c) 2021-2024 Giancamillo Alessandroni (@NotManyIdeasDev) and Ramon Santamaria (@raysan5)
# *
# ********************************************************************************************/
#
# Translated to Nim for rayndl (raylib API on SDL_GPU).

import rayndl
import std/math       # Required for: sinf(), cosf()

#------------------------------------------------------------------------------------
# Program main entry point
#------------------------------------------------------------------------------------
proc run() =
  # Initialization
  #--------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  const virtualScreenWidth = 160
  const virtualScreenHeight = 90

  const virtualRatio = screenWidth.float32 / virtualScreenWidth.float32

  InitWindow(screenWidth, screenHeight, "raylib [core] example - smooth pixel-perfect camera")

  var worldSpaceCamera = Camera2D()  # Game world camera
  worldSpaceCamera.zoom = 1.0'f32

  var screenSpaceCamera = Camera2D() # Smoothing camera
  screenSpaceCamera.zoom = 1.0'f32

  let target = LoadRenderTexture(virtualScreenWidth, virtualScreenHeight) # This is where we'll draw all our objects.

  let rec01 = rect(70.0'f32, 35.0'f32, 20.0'f32, 20.0'f32)
  let rec02 = rect(90.0'f32, 55.0'f32, 30.0'f32, 10.0'f32)
  let rec03 = rect(80.0'f32, 65.0'f32, 15.0'f32, 25.0'f32)

  # The target's height is flipped (in the source Rectangle), due to OpenGL reasons
  let sourceRec = rect(0.0'f32, 0.0'f32, target.texture.width.float32, -target.texture.height.float32)
  let destRec = rect(-virtualRatio, -virtualRatio, screenWidth.float32 + (virtualRatio * 2), screenHeight.float32 + (virtualRatio * 2))

  let origin = vec2(0.0'f32, 0.0'f32)

  var rotation = 0.0'f32

  var cameraX = 0.0'f32
  var cameraY = 0.0'f32

  SetTargetFPS(60)
  #--------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():    # Detect window close button or ESC key
    # Update
    #----------------------------------------------------------------------------------
    rotation += 60.0'f32 * GetFrameTime()   # Rotate the rectangles, 60 degrees per second

    # Make the camera move to demonstrate the effect
    cameraX = (sin(GetTime().float32) * 50.0'f32) - 10.0'f32
    cameraY = cos(GetTime().float32) * 30.0'f32

    # Set the camera's target to the values computed above
    screenSpaceCamera.target = vec2(cameraX, cameraY)

    # Round worldSpace coordinates, keep decimals into screenSpace coordinates
    worldSpaceCamera.target.x = trunc(screenSpaceCamera.target.x)
    screenSpaceCamera.target.x -= worldSpaceCamera.target.x
    screenSpaceCamera.target.x *= virtualRatio

    worldSpaceCamera.target.y = trunc(screenSpaceCamera.target.y)
    screenSpaceCamera.target.y -= worldSpaceCamera.target.y
    screenSpaceCamera.target.y *= virtualRatio
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    BeginTextureMode(target)
    ClearBackground(RAYWHITE)

    BeginMode2D(worldSpaceCamera)
    DrawRectanglePro(rec01, origin, rotation, BLACK)
    DrawRectanglePro(rec02, origin, -rotation, RED)
    DrawRectanglePro(rec03, origin, rotation + 45.0'f32, BLUE)
    EndMode2D()
    EndTextureMode()

    BeginDrawing()
    ClearBackground(RED)

    BeginMode2D(screenSpaceCamera)
    DrawTexturePro(target.texture, sourceRec, destRec, origin, 0.0'f32, WHITE)
    EndMode2D()

    DrawText(TextFormat("Screen resolution: %ix%i", screenWidth, screenHeight), 10, 10, 20, DARKBLUE)
    DrawText(TextFormat("World resolution: %ix%i", virtualScreenWidth, virtualScreenHeight), 10, 40, 20, DARKGREEN)
    DrawFPS(GetScreenWidth() - 95, 10)
    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  UnloadRenderTexture(target)    # Unload render texture

  CloseWindow()                  # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
