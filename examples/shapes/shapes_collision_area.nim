#[*******************************************************************************************
*
*   raylib [shapes] example - collision area
*
*   Example originally created with raylib 2.5, last time updated with raylib 2.5
*
*   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
*   BSD-like license that allows static linking with closed source software
*
*   Copyright (c) 2013-2024 Ramon Santamaria (@raysan5)
*
*   Translated to Nim/rayndl from the original raylib C example.
*
********************************************************************************************]#

import rayndl

#------------------------------------------------------------------------------------
# Program main entry point
#------------------------------------------------------------------------------------
proc run() =
  # Initialization
  #---------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  InitWindow(screenWidth, screenHeight, "raylib [shapes] example - collision area")

  # Box A: Moving box
  var boxA = rect(10, GetScreenHeight().float32 / 2.0'f32 - 50, 200, 100)
  var boxASpeedX = 4

  # Box B: Mouse moved box
  var boxB = rect(GetScreenWidth().float32 / 2.0'f32 - 30, GetScreenHeight().float32 / 2.0'f32 - 30, 60, 60)

  var boxCollision = Rectangle() # Collision rectangle

  var screenUpperLimit = 40      # Top menu limits

  var pause = false             # Movement pause
  var collision = false         # Collision detection

  SetTargetFPS(60)               # Set our game to run at 60 frames-per-second
  #----------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():    # Detect window close button or ESC key
    # Update
    #-----------------------------------------------------
    # Move box if not paused
    if not pause: boxA.x += boxASpeedX.float32

    # Bounce box on x screen limits
    if ((boxA.x + boxA.width) >= GetScreenWidth().float32) or (boxA.x <= 0): boxASpeedX *= -1

    # Update player-controlled-box (box02)
    boxB.x = GetMouseX().float32 - boxB.width / 2
    boxB.y = GetMouseY().float32 - boxB.height / 2

    # Make sure Box B does not go out of move area limits
    if (boxB.x + boxB.width) >= GetScreenWidth().float32: boxB.x = GetScreenWidth().float32 - boxB.width
    elif boxB.x <= 0: boxB.x = 0

    if (boxB.y + boxB.height) >= GetScreenHeight().float32: boxB.y = GetScreenHeight().float32 - boxB.height
    elif boxB.y <= screenUpperLimit.float32: boxB.y = screenUpperLimit.float32

    # Check boxes collision
    collision = CheckCollisionRecs(boxA, boxB)

    # Get collision rectangle (only on collision)
    if collision: boxCollision = GetCollisionRec(boxA, boxB)

    # Pause Box A movement
    if IsKeyPressed(KEY_SPACE): pause = not pause
    #-----------------------------------------------------

    # Draw
    #-----------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    DrawRectangle(0, 0, screenWidth, screenUpperLimit, if collision: RED else: BLACK)

    DrawRectangleRec(boxA, GOLD)
    DrawRectangleRec(boxB, BLUE)

    if collision:
      # Draw collision area
      DrawRectangleRec(boxCollision, LIME)

      # Draw collision message
      DrawText("COLLISION!", GetScreenWidth() div 2 - MeasureText("COLLISION!", 20) div 2, screenUpperLimit div 2 - 10, 20, BLACK)

      # Draw collision area
      DrawText(TextFormat("Collision Area: %i", boxCollision.width.int * boxCollision.height.int), GetScreenWidth() div 2 - 100, screenUpperLimit + 10, 20, BLACK)

    # Draw help instructions
    DrawText("Press SPACE to PAUSE/RESUME", 20, screenHeight - 35, 20, LIGHTGRAY)

    DrawFPS(10, 10)

    EndDrawing()
    #-----------------------------------------------------

  # De-Initialization
  #---------------------------------------------------------
  CloseWindow()        # Close window and OpenGL context
  #----------------------------------------------------------

rayndlMain: run()
