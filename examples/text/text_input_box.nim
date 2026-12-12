#[*******************************************************************************************
*
*   raylib [text] example - Input Box
*
*   Example originally created with raylib 1.7, last time updated with raylib 3.5
*
*   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
*   BSD-like license that allows static linking with closed source software
*
*   Copyright (c) 2017-2024 Ramon Santamaria (@raysan5)
*
*   Translated to Nim/rayndl from the original raylib C example.
*
********************************************************************************************]#

import rayndl

const MAX_INPUT_CHARS = 9

# Check if any key is pressed
# NOTE: We limit keys check to keys between 32 (KEY_SPACE) and 126
proc IsAnyKeyPressed(): bool =
  var keyPressed = false
  var key = GetKeyPressed()

  if (key >= 32) and (key <= 126): keyPressed = true

  keyPressed

#------------------------------------------------------------------------------------
# Program main entry point
#------------------------------------------------------------------------------------
proc run() =
  # Initialization
  #--------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  InitWindow(screenWidth, screenHeight, "raylib [text] example - input box")

  var name = ""      # NOTE: One extra space required for null terminator char '\0' (not needed for Nim strings)
  var letterCount = 0

  var textBox = rect(screenWidth.float32 / 2.0'f32 - 100, 180, 225, 50)
  var mouseOnText = false

  var framesCounter = 0

  SetTargetFPS(60)               # Set our game to run at 60 frames-per-second
  #--------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():    # Detect window close button or ESC key
    # Update
    #----------------------------------------------------------------------------------
    if CheckCollisionPointRec(GetMousePosition(), textBox): mouseOnText = true
    else: mouseOnText = false

    if mouseOnText:
      # Set the window's cursor to the I-Beam
      SetMouseCursor(MOUSE_CURSOR_IBEAM)

      # Get char pressed (unicode character) on the queue
      var key = GetCharPressed()

      # Check if more characters have been pressed on the same frame
      while key > 0:
        # NOTE: Only allow keys in range [32..125]
        if (key >= 32) and (key <= 125) and (letterCount < MAX_INPUT_CHARS):
          name.add key.char
          letterCount += 1

        key = GetCharPressed()  # Check next character in the queue

      if IsKeyPressed(KEY_BACKSPACE):
        letterCount -= 1
        if letterCount < 0: letterCount = 0
        name.setLen(letterCount)
    else:
      SetMouseCursor(MOUSE_CURSOR_DEFAULT)

    if mouseOnText: framesCounter += 1
    else: framesCounter = 0
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    DrawText("PLACE MOUSE OVER INPUT BOX!", 240, 140, 20, GRAY)

    DrawRectangleRec(textBox, LIGHTGRAY)
    if mouseOnText: DrawRectangleLines(textBox.x.int, textBox.y.int, textBox.width.int, textBox.height.int, RED)
    else: DrawRectangleLines(textBox.x.int, textBox.y.int, textBox.width.int, textBox.height.int, DARKGRAY)

    DrawText(name, textBox.x.int + 5, textBox.y.int + 8, 40, MAROON)

    DrawText(TextFormat("INPUT CHARS: %i/%i", letterCount, MAX_INPUT_CHARS), 315, 250, 20, DARKGRAY)

    if mouseOnText:
      if letterCount < MAX_INPUT_CHARS:
        # Draw blinking underscore char
        if (((framesCounter div 20) mod 2) == 0): DrawText("_", textBox.x.int + 8 + MeasureText(name, 40), textBox.y.int + 12, 40, MAROON)
      else:
        DrawText("Press BACKSPACE to delete chars...", 230, 300, 20, GRAY)

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  CloseWindow()        # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
