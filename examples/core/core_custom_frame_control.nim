# /*******************************************************************************************
# *
# *   raylib [core] example - custom frame control
# *
# *   NOTE: WARNING: This is an example for advanced users willing to have full control over
# *   the frame processes. By default, EndDrawing() calls the following processes:
# *       1. Draw remaining batch data: rlDrawRenderBatchActive()
# *       2. SwapScreenBuffer()
# *       3. Frame time control: WaitTime()
# *       4. PollInputEvents()
# *
# *   To avoid steps 2, 3 and 4, flag SUPPORT_CUSTOM_FRAME_CONTROL can be enabled in
# *   config.h (it requires recompiling raylib). This way those steps are up to the user.
# *
# *   Note that enabling this flag invalidates some functions:
# *       - GetFrameTime()
# *       - SetTargetFPS()
# *       - GetFPS()
# *
# *   Example originally created with raylib 4.0, last time updated with raylib 4.0
# *
# *   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
# *   BSD-like license that allows static linking with closed source software
# *
# *   Copyright (c) 2021-2024 Ramon Santamaria (@raysan5)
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

  InitWindow(screenWidth, screenHeight, "raylib [core] example - custom frame control")

  # Custom timming variables
  var previousTime = GetTime()    # Previous time measure
  var currentTime = 0.0           # Current time measure
  var updateDrawTime = 0.0        # Update + Draw time
  var waitTime = 0.0              # Wait time (if target fps required)
  var deltaTime = 0.0'f32         # Frame time (Update + Draw + Wait time)

  var timeCounter = 0.0'f32       # Accumulative time counter (seconds)
  var position = 0.0'f32          # Circle position
  var pause = false               # Pause control flag

  var targetFPS = 60              # Our initial target fps
  #--------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():        # Detect window close button or ESC key
    # Update
    #----------------------------------------------------------------------------------
    PollInputEvents()              # Poll input events (SUPPORT_CUSTOM_FRAME_CONTROL)

    if IsKeyPressed(KEY_SPACE): pause = not pause

    if IsKeyPressed(KEY_UP): targetFPS += 20
    elif IsKeyPressed(KEY_DOWN): targetFPS -= 20

    if targetFPS < 0: targetFPS = 0

    if not pause:
      position += 200 * deltaTime  # We move at 200 pixels per second
      if position >= GetScreenWidth().float32: position = 0
      timeCounter += deltaTime   # We count time (seconds)
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    for i in 0 ..< GetScreenWidth() div 200: DrawRectangle(200 * i, 0, 1, GetScreenHeight(), SKYBLUE)

    DrawCircle(position.int, GetScreenHeight() div 2 - 25, 50, RED)

    DrawText(TextFormat("%03.0f ms", timeCounter * 1000.0'f32), position.int - 40, GetScreenHeight() div 2 - 100, 20, MAROON)
    DrawText(TextFormat("PosX: %03.0f", position), position.int - 50, GetScreenHeight() div 2 + 40, 20, BLACK)

    DrawText("Circle is moving at a constant 200 pixels/sec,\nindependently of the frame rate.", 10, 10, 20, DARKGRAY)
    DrawText("PRESS SPACE to PAUSE MOVEMENT", 10, GetScreenHeight() - 60, 20, GRAY)
    DrawText("PRESS UP | DOWN to CHANGE TARGET FPS", 10, GetScreenHeight() - 30, 20, GRAY)
    DrawText(TextFormat("TARGET FPS: %i", targetFPS), GetScreenWidth() - 220, 10, 20, LIME)
    DrawText(TextFormat("CURRENT FPS: %i", if deltaTime > 0: (1.0'f32 / deltaTime).int else: 0), GetScreenWidth() - 220, 40, 20, GREEN) # deltaTime is 0 on the first frame

    EndDrawing()

    # NOTE: In case raylib is configured to SUPPORT_CUSTOM_FRAME_CONTROL,
    # Events polling, screen buffer swap and frame time control must be managed by the user

    SwapScreenBuffer()         # Flip the back buffer to screen (front buffer)

    currentTime = GetTime()
    updateDrawTime = currentTime - previousTime

    if targetFPS > 0:          # We want a fixed frame rate
      waitTime = (1.0 / targetFPS.float64) - updateDrawTime
      if waitTime > 0.0:
        WaitTime(waitTime)
        currentTime = GetTime()
        deltaTime = (currentTime - previousTime).float32
    else: deltaTime = updateDrawTime.float32    # Framerate could be variable

    previousTime = currentTime
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  CloseWindow()        # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
