# /*******************************************************************************************
# *
# *   raylib [core] example - Input Gestures Detection
# *
# *   Example originally created with raylib 1.4, last time updated with raylib 4.2
# *
# *   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
# *   BSD-like license that allows static linking with closed source software
# *
# *   Copyright (c) 2016-2024 Ramon Santamaria (@raysan5)
# *
# ********************************************************************************************/
#
# Translated to Nim for rayndl (raylib API on SDL_GPU).

import rayndl

const MAX_GESTURE_STRINGS = 20

#------------------------------------------------------------------------------------
# Program main entry point
#------------------------------------------------------------------------------------
proc run() =
  # Initialization
  #--------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  InitWindow(screenWidth, screenHeight, "raylib [core] example - input gestures")

  var touchPosition = vec2(0, 0)
  let touchArea = rect(220, 10, screenWidth.float32 - 230.0'f32, screenHeight.float32 - 20.0'f32)

  var gesturesCount = 0
  var gestureStrings: array[MAX_GESTURE_STRINGS, string]

  var currentGesture = GESTURE_NONE.ord
  var lastGesture = GESTURE_NONE.ord

  #SetGesturesEnabled(0b0000000000001001);   // Enable only some gestures to be detected

  SetTargetFPS(60)               # Set our game to run at 60 frames-per-second
  #--------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():    # Detect window close button or ESC key
    # Update
    #----------------------------------------------------------------------------------
    lastGesture = currentGesture
    currentGesture = GetGestureDetected()
    touchPosition = GetTouchPosition(0)

    if CheckCollisionPointRec(touchPosition, touchArea) and (currentGesture != GESTURE_NONE.ord):
      if currentGesture != lastGesture:
        # Store gesture string
        case currentGesture
        of GESTURE_TAP.ord: gestureStrings[gesturesCount] = "GESTURE TAP"
        of GESTURE_DOUBLETAP.ord: gestureStrings[gesturesCount] = "GESTURE DOUBLETAP"
        of GESTURE_HOLD.ord: gestureStrings[gesturesCount] = "GESTURE HOLD"
        of GESTURE_DRAG.ord: gestureStrings[gesturesCount] = "GESTURE DRAG"
        of GESTURE_SWIPE_RIGHT.ord: gestureStrings[gesturesCount] = "GESTURE SWIPE RIGHT"
        of GESTURE_SWIPE_LEFT.ord: gestureStrings[gesturesCount] = "GESTURE SWIPE LEFT"
        of GESTURE_SWIPE_UP.ord: gestureStrings[gesturesCount] = "GESTURE SWIPE UP"
        of GESTURE_SWIPE_DOWN.ord: gestureStrings[gesturesCount] = "GESTURE SWIPE DOWN"
        of GESTURE_PINCH_IN.ord: gestureStrings[gesturesCount] = "GESTURE PINCH IN"
        of GESTURE_PINCH_OUT.ord: gestureStrings[gesturesCount] = "GESTURE PINCH OUT"
        else: discard

        gesturesCount += 1

        # Reset gestures strings
        if gesturesCount >= MAX_GESTURE_STRINGS:
          for i in 0 ..< MAX_GESTURE_STRINGS: gestureStrings[i] = ""

          gesturesCount = 0
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    DrawRectangleRec(touchArea, GRAY)
    DrawRectangle(225, 15, screenWidth - 240, screenHeight - 30, RAYWHITE)

    DrawText("GESTURES TEST AREA", screenWidth - 270, screenHeight - 40, 20, Fade(GRAY, 0.5'f32))

    for i in 0 ..< gesturesCount:
      if i mod 2 == 0: DrawRectangle(10, 30 + 20 * i, 200, 20, Fade(LIGHTGRAY, 0.5'f32))
      else: DrawRectangle(10, 30 + 20 * i, 200, 20, Fade(LIGHTGRAY, 0.3'f32))

      if i < gesturesCount - 1: DrawText(gestureStrings[i], 35, 36 + 20 * i, 10, DARKGRAY)
      else: DrawText(gestureStrings[i], 35, 36 + 20 * i, 10, MAROON)

    DrawRectangleLines(10, 29, 200, screenHeight - 50, GRAY)
    DrawText("DETECTED GESTURES", 50, 15, 10, GRAY)

    if currentGesture != GESTURE_NONE.ord: DrawCircleV(touchPosition, 30, MAROON)

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  CloseWindow()        # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
