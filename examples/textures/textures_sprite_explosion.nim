#[/*******************************************************************************************
*
*   raylib [textures] example - sprite explosion
*
*   Example originally created with raylib 2.5, last time updated with raylib 3.5
*
*   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
*   BSD-like license that allows static linking with closed source software
*
*   Copyright (c) 2019-2024 Anata and Ramon Santamaria (@raysan5)
*
********************************************************************************************/]#

import rayndl

const NUM_FRAMES_PER_LINE = 5
const NUM_LINES = 5

#------------------------------------------------------------------------------------
# Program main entry point
#------------------------------------------------------------------------------------
proc run() =
  # Initialization
  #--------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  InitWindow(screenWidth, screenHeight, "raylib [textures] example - sprite explosion")

  InitAudioDevice()

  # Load explosion sound
  var fxBoom = LoadSound("resources/boom.wav")

  # Load explosion texture
  var explosion = LoadTexture("resources/explosion.png")

  # Init variables for animation
  var frameWidth = float32(explosion.width div NUM_FRAMES_PER_LINE)   # Sprite one frame rectangle width
  var frameHeight = float32(explosion.height div NUM_LINES)           # Sprite one frame rectangle height
  var currentFrame = 0
  var currentLine = 0

  var frameRec = rect(0, 0, frameWidth, frameHeight)
  var position = vec2(0.0'f32, 0.0'f32)

  var active = false
  var framesCounter = 0

  SetTargetFPS(60)               # Set our game to run at 60 frames-per-second
  #---------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():    # Detect window close button or ESC key
    # Update
    #----------------------------------------------------------------------------------

    # Check for mouse button pressed and activate explosion (if not active)
    if IsMouseButtonPressed(MOUSE_BUTTON_LEFT) and not active:
      position = GetMousePosition()
      active = true

      position.x -= frameWidth / 2.0'f32
      position.y -= frameHeight / 2.0'f32

      PlaySound(fxBoom)

    # Compute explosion animation frames
    if active:
      inc framesCounter

      if framesCounter > 2:
        inc currentFrame

        if currentFrame >= NUM_FRAMES_PER_LINE:
          currentFrame = 0
          inc currentLine

          if currentLine >= NUM_LINES:
            currentLine = 0
            active = false

        framesCounter = 0

    frameRec.x = frameWidth * float32(currentFrame)
    frameRec.y = frameHeight * float32(currentLine)
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    # Draw explosion required frame rectangle
    if active: DrawTextureRec(explosion, frameRec, position, WHITE)

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  UnloadTexture(explosion)   # Unload texture
  UnloadSound(fxBoom)        # Unload sound

  CloseAudioDevice()

  CloseWindow()              # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
