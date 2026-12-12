# /*******************************************************************************************
# *
# *   raylib [core] example - Generates a random sequence
# *
# *   Example originally created with raylib 5.0, last time updated with raylib 5.0
# *
# *   Example contributed by Dalton Overmyer (@REDl3east) and reviewed by Ramon Santamaria (@raysan5)
# *
# *   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
# *   BSD-like license that allows static linking with closed source software
# *
# *   Copyright (c) 2023 Dalton Overmyer (@REDl3east)
# *
# ********************************************************************************************/
#
# Translated to Nim for rayndl (raylib API on SDL_GPU).

import rayndl

type ColorRect = object
  c: Color
  r: Rectangle

proc GenerateRandomColor(): Color
proc GenerateRandomColorRectSequence(rectCount, rectWidth, screenWidth, screenHeight: float32): seq[ColorRect]
proc ShuffleColorRectSequence(rectangles: var seq[ColorRect], rectCount: int)
proc DrawTextCenterKeyHelp(key, text: string, posX, posY, fontSize: int, color: Color)

#------------------------------------------------------------------------------------
# Program main entry point
#------------------------------------------------------------------------------------
proc run() =
  # Initialization
  #--------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  InitWindow(screenWidth, screenHeight, "raylib [core] example - Generates a random sequence")

  var rectCount = 20
  var rectSize = screenWidth.float32 / rectCount.float32
  var rectangles = GenerateRandomColorRectSequence(rectCount.float32, rectSize, screenWidth.float32, 0.75'f32 * screenHeight.float32)

  SetTargetFPS(60)
  #--------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose(): # Detect window close button or ESC key
    # Update
    #----------------------------------------------------------------------------------

    if IsKeyPressed(KEY_SPACE):
      ShuffleColorRectSequence(rectangles, rectCount)

    if IsKeyPressed(KEY_UP):
      rectCount += 1
      rectSize = screenWidth.float32 / rectCount.float32
      rectangles = GenerateRandomColorRectSequence(rectCount.float32, rectSize, screenWidth.float32, 0.75'f32 * screenHeight.float32)

    if IsKeyPressed(KEY_DOWN):
      if rectCount >= 4:
        rectCount -= 1
        rectSize = screenWidth.float32 / rectCount.float32
        rectangles = GenerateRandomColorRectSequence(rectCount.float32, rectSize, screenWidth.float32, 0.75'f32 * screenHeight.float32)

    # Draw
    #----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    let fontSize = 20
    for x in 0 ..< rectCount:
      DrawRectangleRec(rectangles[x].r, rectangles[x].c)
      DrawTextCenterKeyHelp("SPACE", "to shuffle the sequence.", 10, screenHeight - 96, fontSize, BLACK)
      DrawTextCenterKeyHelp("UP", "to add a rectangle and generate a new sequence.", 10, screenHeight - 64, fontSize, BLACK)
      DrawTextCenterKeyHelp("DOWN", "to remove a rectangle and generate a new sequence.", 10, screenHeight - 32, fontSize, BLACK)

    let rectCountText = TextFormat("%d rectangles", rectCount)
    let rectCountTextSize = MeasureText(rectCountText, fontSize)
    DrawText(rectCountText, screenWidth - rectCountTextSize - 10, 10, fontSize, BLACK)

    DrawFPS(10, 10)

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------

  CloseWindow() # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

proc GenerateRandomColor(): Color =
  color(
    GetRandomValue(0, 255),
    GetRandomValue(0, 255),
    GetRandomValue(0, 255),
    255,
  )

proc GenerateRandomColorRectSequence(rectCount, rectWidth, screenWidth, screenHeight: float32): seq[ColorRect] =
  var seqValues = LoadRandomSequence(rectCount.int, 0, rectCount.int - 1)
  var rectangles = newSeq[ColorRect](rectCount.int)

  let rectSeqWidth = rectCount * rectWidth
  let startX = (screenWidth - rectSeqWidth) * 0.5'f32

  for x in 0 ..< rectCount.int:
    let rectHeight = Remap(seqValues[x].float32, 0, rectCount - 1, 0, screenHeight).int
    rectangles[x].c = GenerateRandomColor()
    rectangles[x].r = rect(
      startX + x.float32 * rectWidth, screenHeight - rectHeight.float32, rectWidth, rectHeight.float32
    )
  UnloadRandomSequence(seqValues)
  rectangles

proc ShuffleColorRectSequence(rectangles: var seq[ColorRect], rectCount: int) =
  var seqValues = LoadRandomSequence(rectCount, 0, rectCount - 1)
  for i1 in 0 ..< rectCount:
    let i2 = seqValues[i1]

    # swap only the color and height
    let tmp = rectangles[i1]
    rectangles[i1].c = rectangles[i2].c
    rectangles[i1].r.height = rectangles[i2].r.height
    rectangles[i1].r.y = rectangles[i2].r.y
    rectangles[i2].c = tmp.c
    rectangles[i2].r.height = tmp.r.height
    rectangles[i2].r.y = tmp.r.y

  UnloadRandomSequence(seqValues)

proc DrawTextCenterKeyHelp(key, text: string, posX, posY, fontSize: int, color: Color) =
  let spaceSize = MeasureText(" ", fontSize)
  let pressSize = MeasureText("Press", fontSize)
  let keySize = MeasureText(key, fontSize)
  let textSize = MeasureText(text, fontSize)
  let totalSize = pressSize + 2 * spaceSize + keySize + 2 * spaceSize + textSize
  discard totalSize
  var textSizeCurrent = 0

  DrawText("Press", posX, posY, fontSize, color)
  textSizeCurrent += pressSize + 2 * spaceSize
  DrawText(key, posX + textSizeCurrent, posY, fontSize, RED)
  DrawRectangle(posX + textSizeCurrent, posY + fontSize, keySize, 3, RED)
  textSizeCurrent += keySize + 2 * spaceSize
  DrawText(text, posX + textSizeCurrent, posY, fontSize, color)

rayndlMain: run()
