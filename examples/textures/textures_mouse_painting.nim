#[/*******************************************************************************************
*
*   raylib [textures] example - Mouse painting
*
*   Example originally created with raylib 3.0, last time updated with raylib 3.0
*
*   Example contributed by Chris Dill (@MysteriousSpace) and reviewed by Ramon Santamaria (@raysan5)
*
*   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
*   BSD-like license that allows static linking with closed source software
*
*   Copyright (c) 2019-2024 Chris Dill (@MysteriousSpace) and Ramon Santamaria (@raysan5)
*
********************************************************************************************/]#

import rayndl

const MAX_COLORS_COUNT = 23          # Number of colors available

#------------------------------------------------------------------------------------
# Program main entry point
#------------------------------------------------------------------------------------
proc run() =
  # Initialization
  #--------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  InitWindow(screenWidth, screenHeight, "raylib [textures] example - mouse painting")

  # Colors to choose from
  var colors: array[MAX_COLORS_COUNT, Color] = [
      RAYWHITE, YELLOW, GOLD, ORANGE, PINK, RED, MAROON, GREEN, LIME, DARKGREEN,
      SKYBLUE, BLUE, DARKBLUE, PURPLE, VIOLET, DARKPURPLE, BEIGE, BROWN, DARKBROWN,
      LIGHTGRAY, GRAY, DARKGRAY, BLACK]

  # Define colorsRecs data (for every rectangle)
  var colorsRecs: array[MAX_COLORS_COUNT, Rectangle]

  for i in 0 ..< MAX_COLORS_COUNT:
    colorsRecs[i].x = 10 + 30.0'f32 * float32(i) + float32(2 * i)
    colorsRecs[i].y = 10
    colorsRecs[i].width = 30
    colorsRecs[i].height = 30

  var colorSelected = 0
  var colorSelectedPrev = colorSelected
  var colorMouseHover = 0
  var brushSize = 20.0'f32
  var mouseWasPressed = false

  var btnSaveRec = rect(750, 10, 40, 30)
  var btnSaveMouseHover = false
  var showSaveMessage = false
  var saveMessageCounter = 0

  # Create a RenderTexture2D to use as a canvas
  var target = LoadRenderTexture(screenWidth, screenHeight)

  # Clear render texture before entering the game loop
  BeginTextureMode(target)
  ClearBackground(colors[0])
  EndTextureMode()

  SetTargetFPS(120)              # Set our game to run at 120 frames-per-second
  #--------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():    # Detect window close button or ESC key
    # Update
    #----------------------------------------------------------------------------------
    var mousePos = GetMousePosition()

    # Move between colors with keys
    if IsKeyPressed(KEY_RIGHT): inc colorSelected
    elif IsKeyPressed(KEY_LEFT): dec colorSelected

    if colorSelected >= MAX_COLORS_COUNT: colorSelected = MAX_COLORS_COUNT - 1
    elif colorSelected < 0: colorSelected = 0

    # Choose color with mouse
    for i in 0 ..< MAX_COLORS_COUNT:
      if CheckCollisionPointRec(mousePos, colorsRecs[i]):
        colorMouseHover = i
        break
      else:
        colorMouseHover = -1

    if (colorMouseHover >= 0) and IsMouseButtonPressed(MOUSE_BUTTON_LEFT):
      colorSelected = colorMouseHover
      colorSelectedPrev = colorSelected

    # Change brush size
    brushSize += GetMouseWheelMove() * 5
    if brushSize < 2: brushSize = 2
    if brushSize > 50: brushSize = 50

    if IsKeyPressed(KEY_C):
      # Clear render texture to clear color
      BeginTextureMode(target)
      ClearBackground(colors[0])
      EndTextureMode()

    if IsMouseButtonDown(MOUSE_BUTTON_LEFT) or (GetGestureDetected() == GESTURE_DRAG.ord):
      # Paint circle into render texture
      # NOTE: To avoid discontinuous circles, we could store
      # previous-next mouse points and just draw a line using brush size
      BeginTextureMode(target)
      if mousePos.y > 50: DrawCircle(int(mousePos.x), int(mousePos.y), brushSize, colors[colorSelected])
      EndTextureMode()

    if IsMouseButtonDown(MOUSE_BUTTON_RIGHT):
      if not mouseWasPressed:
        colorSelectedPrev = colorSelected
        colorSelected = 0

      mouseWasPressed = true

      # Erase circle from render texture
      BeginTextureMode(target)
      if mousePos.y > 50: DrawCircle(int(mousePos.x), int(mousePos.y), brushSize, colors[0])
      EndTextureMode()
    elif IsMouseButtonReleased(MOUSE_BUTTON_RIGHT) and mouseWasPressed:
      colorSelected = colorSelectedPrev
      mouseWasPressed = false

    # Check mouse hover save button
    if CheckCollisionPointRec(mousePos, btnSaveRec): btnSaveMouseHover = true
    else: btnSaveMouseHover = false

    # Image saving logic
    # NOTE: Saving painted texture to a default named image
    if (btnSaveMouseHover and IsMouseButtonReleased(MOUSE_BUTTON_LEFT)) or IsKeyPressed(KEY_S):
      var image = LoadImageFromTexture(target.texture)
      ImageFlipVertical(image)
      discard ExportImage(image, "my_amazing_texture_painting.png")
      UnloadImage(image)
      showSaveMessage = true

    if showSaveMessage:
      # On saving, show a full screen message for 2 seconds
      inc saveMessageCounter
      if saveMessageCounter > 240:
        showSaveMessage = false
        saveMessageCounter = 0
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    # NOTE: Render texture must be y-flipped due to default OpenGL coordinates (left-bottom)
    DrawTextureRec(target.texture, rect(0, 0, float32(target.texture.width), float32(-target.texture.height)), vec2(0, 0), WHITE)

    # Draw drawing circle for reference
    if mousePos.y > 50:
      if IsMouseButtonDown(MOUSE_BUTTON_RIGHT): DrawCircleLines(int(mousePos.x), int(mousePos.y), brushSize, GRAY)
      else: DrawCircle(GetMouseX(), GetMouseY(), brushSize, colors[colorSelected])

    # Draw top panel
    DrawRectangle(0, 0, GetScreenWidth(), 50, RAYWHITE)
    DrawLine(0, 50, GetScreenWidth(), 50, LIGHTGRAY)

    # Draw color selection rectangles
    for i in 0 ..< MAX_COLORS_COUNT: DrawRectangleRec(colorsRecs[i], colors[i])
    DrawRectangleLines(10, 10, 30, 30, LIGHTGRAY)

    if colorMouseHover >= 0: DrawRectangleRec(colorsRecs[colorMouseHover], Fade(WHITE, 0.6'f32))

    DrawRectangleLinesEx(rect(colorsRecs[colorSelected].x - 2, colorsRecs[colorSelected].y - 2,
                         colorsRecs[colorSelected].width + 4, colorsRecs[colorSelected].height + 4), 2, BLACK)

    # Draw save image button
    DrawRectangleLinesEx(btnSaveRec, 2, if btnSaveMouseHover: RED else: BLACK)
    DrawText("SAVE!", 755, 20, 10, if btnSaveMouseHover: RED else: BLACK)

    # Draw save image message
    if showSaveMessage:
      DrawRectangle(0, 0, GetScreenWidth(), GetScreenHeight(), Fade(RAYWHITE, 0.8'f32))
      DrawRectangle(0, 150, GetScreenWidth(), 80, BLACK)
      DrawText("IMAGE SAVED:  my_amazing_texture_painting.png", 150, 180, 20, RAYWHITE)

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  UnloadRenderTexture(target)    # Unload render texture

  CloseWindow()                  # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
