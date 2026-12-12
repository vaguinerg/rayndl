# /*******************************************************************************************
# *
# *   raylib [core] example - 2d camera mouse zoom
# *
# *   Example originally created with raylib 4.2, last time updated with raylib 4.2
# *
# *   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
# *   BSD-like license that allows static linking with closed source software
# *
# *   Copyright (c) 2022-2024 Jeffery Myers (@JeffM2501)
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

  InitWindow(screenWidth, screenHeight, "raylib [core] example - 2d camera mouse zoom")

  var camera = Camera2D()
  camera.zoom = 1.0'f32

  var zoomMode = 0   # 0-Mouse Wheel, 1-Mouse Move

  SetTargetFPS(60)                   # Set our game to run at 60 frames-per-second
  #--------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():        # Detect window close button or ESC key
    # Update
    #----------------------------------------------------------------------------------
    if IsKeyPressed(KEY_ONE): zoomMode = 0
    elif IsKeyPressed(KEY_TWO): zoomMode = 1

    # Translate based on mouse right click
    if IsMouseButtonDown(MOUSE_BUTTON_LEFT):
      var delta = GetMouseDelta()
      delta = Vector2Scale(delta, -1.0'f32 / camera.zoom)
      camera.target = Vector2Add(camera.target, delta)

    if zoomMode == 0:
      # Zoom based on mouse wheel
      let wheel = GetMouseWheelMove()
      if wheel != 0:
        # Get the world point that is under the mouse
        let mouseWorldPos = GetScreenToWorld2D(GetMousePosition(), camera)

        # Set the offset to where the mouse is
        camera.offset = GetMousePosition()

        # Set the target to match, so that the camera maps the world space point
        # under the cursor to the screen space point under the cursor at any zoom
        camera.target = mouseWorldPos

        # Zoom increment
        var scaleFactor = 1.0'f32 + (0.25'f32 * abs(wheel))
        if wheel < 0: scaleFactor = 1.0'f32 / scaleFactor
        camera.zoom = Clamp(camera.zoom * scaleFactor, 0.125'f32, 64.0'f32)
    else:
      # Zoom based on mouse right click
      if IsMouseButtonPressed(MOUSE_BUTTON_RIGHT):
        # Get the world point that is under the mouse
        let mouseWorldPos = GetScreenToWorld2D(GetMousePosition(), camera)

        # Set the offset to where the mouse is
        camera.offset = GetMousePosition()

        # Set the target to match, so that the camera maps the world space point
        # under the cursor to the screen space point under the cursor at any zoom
        camera.target = mouseWorldPos
      if IsMouseButtonDown(MOUSE_BUTTON_RIGHT):
        # Zoom increment
        let deltaX = GetMouseDelta().x
        var scaleFactor = 1.0'f32 + (0.01'f32 * abs(deltaX))
        if deltaX < 0: scaleFactor = 1.0'f32 / scaleFactor
        camera.zoom = Clamp(camera.zoom * scaleFactor, 0.125'f32, 64.0'f32)
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    BeginDrawing()
    ClearBackground(RAYWHITE)

    BeginMode2D(camera)

    # Draw the 3d grid, rotated 90 degrees and centered around 0,0
    # just so we have something in the XY plane
    rlPushMatrix()
    rlTranslatef(0, 25 * 50, 0)
    rlRotatef(90, 1, 0, 0)
    DrawGrid(100, 50)
    rlPopMatrix()

    # Draw a reference circle
    DrawCircle(GetScreenWidth() div 2, GetScreenHeight() div 2, 50, MAROON)

    EndMode2D()

    # Draw mouse reference
    #Vector2 mousePos = GetWorldToScreen2D(GetMousePosition(), camera)
    DrawCircleV(GetMousePosition(), 4, DARKGRAY)
    DrawTextEx(GetFontDefault(), TextFormat("[%i, %i]", GetMouseX(), GetMouseY()),
        Vector2Add(GetMousePosition(), vec2(-44, -24)), 20, 2, BLACK)

    DrawText("[1][2] Select mouse zoom mode (Wheel or Move)", 20, 20, 20, DARKGRAY)
    if zoomMode == 0: DrawText("Mouse left button drag to move, mouse wheel to zoom", 20, 50, 20, DARKGRAY)
    else: DrawText("Mouse left button drag to move, mouse press and move to zoom", 20, 50, 20, DARKGRAY)

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  CloseWindow()        # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
