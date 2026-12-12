#[*******************************************************************************************
*
*   raylib [shapes] example - rectangle scaling by mouse
*
*   Example originally created with raylib 2.5, last time updated with raylib 2.5
*
*   Example contributed by Vlad Adrian (@demizdor) and reviewed by Ramon Santamaria (@raysan5)
*
*   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
*   BSD-like license that allows static linking with closed source software
*
*   Copyright (c) 2018-2024 Vlad Adrian (@demizdor) and Ramon Santamaria (@raysan5)
*
*   Translated to Nim/rayndl from the original raylib C example.
*
********************************************************************************************]#

import rayndl

const MOUSE_SCALE_MARK_SIZE = 12

#------------------------------------------------------------------------------------
# Program main entry point
#------------------------------------------------------------------------------------
proc run() =
  # Initialization
  #--------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  InitWindow(screenWidth, screenHeight, "raylib [shapes] example - rectangle scaling mouse")

  var rec = rect(100, 100, 200, 80)

  var mousePosition = Vector2()

  var mouseScaleReady = false
  var mouseScaleMode = false

  SetTargetFPS(60)               # Set our game to run at 60 frames-per-second
  #--------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():    # Detect window close button or ESC key
    # Update
    #----------------------------------------------------------------------------------
    mousePosition = GetMousePosition()

    if CheckCollisionPointRec(mousePosition, rect(rec.x + rec.width - MOUSE_SCALE_MARK_SIZE.float32, rec.y + rec.height - MOUSE_SCALE_MARK_SIZE.float32, MOUSE_SCALE_MARK_SIZE.float32, MOUSE_SCALE_MARK_SIZE.float32)):
      mouseScaleReady = true
      if IsMouseButtonPressed(MOUSE_BUTTON_LEFT): mouseScaleMode = true
    else:
      mouseScaleReady = false

    if mouseScaleMode:
      mouseScaleReady = true

      rec.width = (mousePosition.x - rec.x)
      rec.height = (mousePosition.y - rec.y)

      # Check minimum rec size
      if rec.width < MOUSE_SCALE_MARK_SIZE.float32: rec.width = MOUSE_SCALE_MARK_SIZE.float32
      if rec.height < MOUSE_SCALE_MARK_SIZE.float32: rec.height = MOUSE_SCALE_MARK_SIZE.float32

      # Check maximum rec size
      if rec.width > (GetScreenWidth().float32 - rec.x): rec.width = GetScreenWidth().float32 - rec.x
      if rec.height > (GetScreenHeight().float32 - rec.y): rec.height = GetScreenHeight().float32 - rec.y

      if IsMouseButtonReleased(MOUSE_BUTTON_LEFT): mouseScaleMode = false
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    DrawText("Scale rectangle dragging from bottom-right corner!", 10, 10, 20, GRAY)

    DrawRectangleRec(rec, Fade(GREEN, 0.5'f32))

    if mouseScaleReady:
      DrawRectangleLinesEx(rec, 1, RED)
      DrawTriangle(vec2(rec.x + rec.width - MOUSE_SCALE_MARK_SIZE.float32, rec.y + rec.height),
                   vec2(rec.x + rec.width, rec.y + rec.height),
                   vec2(rec.x + rec.width, rec.y + rec.height - MOUSE_SCALE_MARK_SIZE.float32), RED)

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  CloseWindow()        # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
