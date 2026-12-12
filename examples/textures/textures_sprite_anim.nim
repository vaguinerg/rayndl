#[/*******************************************************************************************
*
*   raylib [textures] example - Sprite animation
*
*   Example originally created with raylib 1.3, last time updated with raylib 1.3
*
*   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
*   BSD-like license that allows static linking with closed source software
*
*   Copyright (c) 2014-2024 Ramon Santamaria (@raysan5)
*
********************************************************************************************/]#

import rayndl

const MAX_FRAME_SPEED = 15
const MIN_FRAME_SPEED = 1

#------------------------------------------------------------------------------------
# Program main entry point
#------------------------------------------------------------------------------------
proc run() =
  # Initialization
  #--------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  InitWindow(screenWidth, screenHeight, "raylib [texture] example - sprite anim")

  # NOTE: Textures MUST be loaded after Window initialization (OpenGL context is required)
  var scarfy = LoadTexture("resources/scarfy.png")        # Texture loading

  var position = vec2(350.0'f32, 280.0'f32)
  var frameRec = rect(0.0'f32, 0.0'f32, float32(scarfy.width) / 6, float32(scarfy.height))
  var currentFrame = 0

  var framesCounter = 0
  var framesSpeed = 8            # Number of spritesheet frames shown by second

  SetTargetFPS(60)               # Set our game to run at 60 frames-per-second
  #--------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():    # Detect window close button or ESC key
    # Update
    #----------------------------------------------------------------------------------
    inc framesCounter

    if framesCounter >= (60 div framesSpeed):
      framesCounter = 0
      inc currentFrame

      if currentFrame > 5: currentFrame = 0

      frameRec.x = float32(currentFrame) * float32(scarfy.width) / 6

    # Control frames speed
    if IsKeyPressed(KEY_RIGHT): inc framesSpeed
    elif IsKeyPressed(KEY_LEFT): dec framesSpeed

    if framesSpeed > MAX_FRAME_SPEED: framesSpeed = MAX_FRAME_SPEED
    elif framesSpeed < MIN_FRAME_SPEED: framesSpeed = MIN_FRAME_SPEED
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    DrawTexture(scarfy, 15, 40, WHITE)
    DrawRectangleLines(15, 40, scarfy.width, scarfy.height, LIME)
    DrawRectangleLines(15 + int(frameRec.x), 40 + int(frameRec.y), int(frameRec.width), int(frameRec.height), RED)

    DrawText("FRAME SPEED: ", 165, 210, 10, DARKGRAY)
    DrawText(TextFormat("%02i FPS", framesSpeed), 575, 210, 10, DARKGRAY)
    DrawText("PRESS RIGHT/LEFT KEYS to CHANGE SPEED!", 290, 240, 10, DARKGRAY)

    for i in 0 ..< MAX_FRAME_SPEED:
      if i < framesSpeed: DrawRectangle(250 + 21 * i, 205, 20, 20, RED)
      DrawRectangleLines(250 + 21 * i, 205, 20, 20, MAROON)

    DrawTextureRec(scarfy, frameRec, position, WHITE)  # Draw part of the texture

    DrawText("(c) Scarfy sprite by Eiden Marsal", screenWidth - 200, screenHeight - 20, 10, GRAY)

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  UnloadTexture(scarfy)       # Texture unloading

  CloseWindow()                # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
