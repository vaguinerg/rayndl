# /*******************************************************************************************
# *
# *   raylib [core] example - Mouse input
# *
# *   Example originally created with raylib 1.0, last time updated with raylib 4.0
# *
# *   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
# *   BSD-like license that allows static linking with closed source software
# *
# *   Copyright (c) 2014-2024 Ramon Santamaria (@raysan5)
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

  InitWindow(screenWidth, screenHeight, "raylib [core] example - mouse input")

  var ballPosition = vec2(-100.0'f32, -100.0'f32)
  var ballColor = DARKBLUE

  SetTargetFPS(60)               # Set our game to run at 60 frames-per-second
  #---------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():    # Detect window close button or ESC key
    # Update
    #----------------------------------------------------------------------------------
    ballPosition = GetMousePosition()

    if IsMouseButtonPressed(MOUSE_BUTTON_LEFT): ballColor = MAROON
    elif IsMouseButtonPressed(MOUSE_BUTTON_MIDDLE): ballColor = LIME
    elif IsMouseButtonPressed(MOUSE_BUTTON_RIGHT): ballColor = DARKBLUE
    elif IsMouseButtonPressed(MOUSE_BUTTON_SIDE): ballColor = PURPLE
    elif IsMouseButtonPressed(MOUSE_BUTTON_EXTRA): ballColor = YELLOW
    elif IsMouseButtonPressed(MOUSE_BUTTON_FORWARD): ballColor = ORANGE
    elif IsMouseButtonPressed(MOUSE_BUTTON_BACK): ballColor = BEIGE
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    DrawCircleV(ballPosition, 40, ballColor)

    DrawText("move ball with mouse and click mouse button to change color", 10, 10, 20, DARKGRAY)

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  CloseWindow()        # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
