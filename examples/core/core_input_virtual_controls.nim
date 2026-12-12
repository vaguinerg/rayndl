# /*******************************************************************************************
# *
# *   raylib [core] example - input virtual controls
# *
# *   Example originally created with raylib 5.0, last time updated with raylib 5.0
# *
# *   Example create by GreenSnakeLinux (@GreenSnakeLinux),
# *   lighter by oblerion (@oblerion) and
# *   reviewed by Ramon Santamaria (@raysan5)
# *
# *   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
# *   BSD-like license that allows static linking with closed source software
# *
# *   Copyright (c) 2024 Ramon Santamaria (@raysan5)
# *
# ********************************************************************************************/
#
# Translated to Nim for rayndl (raylib API on SDL_GPU).

import rayndl
import std/math
#------------------------------------------------------------------------------------
# Program main entry point
#------------------------------------------------------------------------------------
proc run() =
  # Initialization
  #--------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  InitWindow(screenWidth, screenHeight, "raylib [core] example - input virtual controls")

  const dpadX = 90.0'f32
  const dpadY = 300.0'f32
  const dpadRad = 25.0'f32 #radius of each pad
  let dpadColor = BLUE
  var dpadKeydown = -1 #-1 if not down, else 0,1,2,3

  const dpadCollider: array[4, array[2, float32]] = [ # collider array with x,y position
    [dpadX, dpadY - dpadRad * 1.5'f32], #up
    [dpadX - dpadRad * 1.5'f32, dpadY], #left
    [dpadX + dpadRad * 1.5'f32, dpadY], #right
    [dpadX, dpadY + dpadRad * 1.5'f32]  #down
  ]
  const dpadLabel = "XYBA" #label of Dpad

  var playerX = 100.0'f32
  var playerY = 100.0'f32

  SetTargetFPS(60)
  #--------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():    # Detect window close button or ESC key
    # Update
    #--------------------------------------------------------------------------
    dpadKeydown = -1 #reset
    var inputX = 0
    var inputY = 0
    if GetTouchPointCount() > 0:
      #use touch pos
      inputX = GetTouchX()
      inputY = GetTouchY()
    else:
      #use mouse pos
      inputX = GetMouseX()
      inputY = GetMouseY()
    for i in 0 ..< 4:
      #test distance each collider and input < radius
      if abs(dpadCollider[i][1] - inputY.float32) + abs(dpadCollider[i][0] - inputX.float32) < dpadRad:
        dpadKeydown = i
        break
    # move player
    case dpadKeydown
    of 0: playerY -= 50 * GetFrameTime()
    of 1: playerX -= 50 * GetFrameTime()
    of 2: playerX += 50 * GetFrameTime()
    of 3: playerY += 50 * GetFrameTime()
    else: discard
    #--------------------------------------------------------------------------
    # Draw
    #--------------------------------------------------------------------------
    BeginDrawing()
    ClearBackground(RAYWHITE)
    for i in 0 ..< 4:
      #draw all pad
      DrawCircleV(vec2(dpadCollider[i][0], dpadCollider[i][1]), dpadRad, dpadColor)
      if i != dpadKeydown:
        #draw label
        DrawText(TextSubtext(dpadLabel, i, 1),
                 dpadCollider[i][0].int - 7,
                 dpadCollider[i][1].int - 8, 20, BLACK)

    DrawRectangleRec(rect(playerX - 4, playerY - 4, 75, 28), RED)
    DrawText("Player", playerX.int, playerY.int, 20, WHITE)
    EndDrawing()
    #--------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  CloseWindow()        # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
