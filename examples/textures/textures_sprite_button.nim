#[/*******************************************************************************************
*
*   raylib [textures] example - sprite button
*
*   Example originally created with raylib 2.5, last time updated with raylib 2.5
*
*   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
*   BSD-like license that allows static linking with closed source software
*
*   Copyright (c) 2019-2024 Ramon Santamaria (@raysan5)
*
********************************************************************************************/]#

import rayndl

const NUM_FRAMES = 3       # Number of frames (rectangles) for the button sprite texture

#------------------------------------------------------------------------------------
# Program main entry point
#------------------------------------------------------------------------------------
proc run() =
  # Initialization
  #--------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  InitWindow(screenWidth, screenHeight, "raylib [textures] example - sprite button")

  InitAudioDevice()      # Initialize audio device

  var fxButton = LoadSound("resources/buttonfx.wav")   # Load button sound
  var button = LoadTexture("resources/button.png") # Load button texture

  # Define frame rectangle for drawing
  var frameHeight = float32(button.height) / float32(NUM_FRAMES)
  var sourceRec = rect(0, 0, float32(button.width), frameHeight)

  # Define button bounds on screen
  var btnBounds = rect(float32(screenWidth) / 2.0'f32 - float32(button.width) / 2.0'f32, float32(screenHeight) / 2.0'f32 - float32(button.height div NUM_FRAMES) / 2.0'f32, float32(button.width), frameHeight)

  var btnState = 0               # Button state: 0-NORMAL, 1-MOUSE_HOVER, 2-PRESSED
  var btnAction = false         # Button action should be activated

  var mousePoint = vec2(0.0'f32, 0.0'f32)

  SetTargetFPS(60)
  #--------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():    # Detect window close button or ESC key
    # Update
    #----------------------------------------------------------------------------------
    mousePoint = GetMousePosition()
    btnAction = false

    # Check button state
    if CheckCollisionPointRec(mousePoint, btnBounds):
      if IsMouseButtonDown(MOUSE_BUTTON_LEFT): btnState = 2
      else: btnState = 1

      if IsMouseButtonReleased(MOUSE_BUTTON_LEFT): btnAction = true
    else:
      btnState = 0

    if btnAction:
      PlaySound(fxButton)

      # TODO: Any desired action

    # Calculate button frame rectangle to draw depending on button state
    sourceRec.y = float32(btnState) * frameHeight
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    DrawTextureRec(button, sourceRec, vec2(btnBounds.x, btnBounds.y), WHITE) # Draw button frame

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  UnloadTexture(button)  # Unload button texture
  UnloadSound(fxButton)  # Unload sound

  CloseAudioDevice()     # Close audio device

  CloseWindow()          # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
