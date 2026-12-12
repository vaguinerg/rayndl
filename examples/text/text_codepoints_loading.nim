#[*******************************************************************************************
*
*   raylib [text] example - Codepoints loading
*
*   Example originally created with raylib 4.2, last time updated with raylib 2.5
*
*   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
*   BSD-like license that allows static linking with closed source software
*
*   Copyright (c) 2022-2024 Ramon Santamaria (@raysan5)
*
*   Translated to Nim/rayndl from the original raylib C example.
*
********************************************************************************************]#

import rayndl

# Text to be displayed, must be UTF-8 (save this code file as UTF-8)
# NOTE: It can contain all the required text for the game,
# this text will be scanned to get all the required codepoints
var text = "いろはにほへと　ちりぬるを\nわかよたれそ　つねならむ\nうゐのおくやま　けふこえて\nあさきゆめみし　ゑひもせす"

# Remove codepoint duplicates if requested
proc CodepointRemoveDuplicates(codepoints: seq[int], codepointCount: int,
                               codepointResultCount: var int): seq[int]

#------------------------------------------------------------------------------------
# Program main entry point
#------------------------------------------------------------------------------------
proc run() =
  # Initialization
  #--------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  InitWindow(screenWidth, screenHeight, "raylib [text] example - codepoints loading")

  # Get codepoints from text
  var codepointCount = 0
  var codepoints = LoadCodepoints(text, codepointCount)

  # Removed duplicate codepoints to generate smaller font atlas
  var codepointsNoDupsCount = 0
  var codepointsNoDups = CodepointRemoveDuplicates(codepoints, codepointCount, codepointsNoDupsCount)
  UnloadCodepoints(codepoints)

  # Load font containing all the provided codepoint glyphs
  # A texture font atlas is automatically generated
  var font = LoadFontEx("resources/DotGothic16-Regular.ttf", 36,
                        codepointsNoDups.toOpenArray(0, codepointsNoDupsCount - 1))

  # Set bilinear scale filter for better font scaling
  SetTextureFilter(font.texture, TEXTURE_FILTER_BILINEAR.ord)

  SetTextLineSpacing(20)         # Set line spacing for multiline text (when line breaks are included '\n')

  # Free codepoints, atlas has already been generated
  codepointsNoDups = @[]

  var showFontAtlas = false

  var codepointSize = 0
  var ptrIndex = 0   # NOTE: byte index into `text`, replacing the C `char *ptr`

  SetTargetFPS(60)               # Set our game to run at 60 frames-per-second
  #--------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():    # Detect window close button or ESC key
    # Update
    #----------------------------------------------------------------------------------
    if IsKeyPressed(KEY_SPACE): showFontAtlas = not showFontAtlas

    # Testing code: getting next and previous codepoints on provided text
    if IsKeyPressed(KEY_RIGHT):
      # Get next codepoint in string and move pointer
      discard GetCodepointNext(text[ptrIndex .. ^1], codepointSize)
      ptrIndex += codepointSize
    elif IsKeyPressed(KEY_LEFT):
      # Get previous codepoint in string and move pointer
      discard GetCodepointPrevious(text[0 ..< ptrIndex], codepointSize)
      ptrIndex -= codepointSize
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    DrawRectangle(0, 0, GetScreenWidth(), 70, BLACK)
    DrawText(TextFormat("Total codepoints contained in provided text: %i", codepointCount), 10, 10, 20, GREEN)
    DrawText(TextFormat("Total codepoints required for font atlas (duplicates excluded): %i", codepointsNoDupsCount), 10, 40, 20, GREEN)

    if showFontAtlas:
      # Draw generated font texture atlas containing provided codepoints
      DrawTexture(font.texture, 150, 100, BLACK)
      DrawRectangleLines(150, 100, font.texture.width, font.texture.height, BLACK)
    else:
      # Draw provided text with laoded font, containing all required codepoint glyphs
      DrawTextEx(font, text, vec2(160, 110), 48, 5, BLACK)

    DrawText("Press SPACE to toggle font atlas view!", 10, GetScreenHeight() - 30, 20, GRAY)

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  UnloadFont(font)     # Unload font

  CloseWindow()        # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

# Remove codepoint duplicates if requested
# WARNING: This process could be a bit slow if there text to process is very long
proc CodepointRemoveDuplicates(codepoints: seq[int], codepointCount: int,
                               codepointResultCount: var int): seq[int] =
  var codepointsNoDupsCount = codepointCount
  var codepointsNoDups = codepoints

  # Remove duplicates
  var i = 0
  while i < codepointsNoDupsCount:
    var j = i + 1
    while j < codepointsNoDupsCount:
      if codepointsNoDups[i] == codepointsNoDups[j]:
        for k in j ..< codepointsNoDupsCount:
          codepointsNoDups[k] = if k + 1 < codepointsNoDups.len: codepointsNoDups[k + 1] else: 0

        codepointsNoDupsCount -= 1
        j -= 1
      j += 1
    i += 1

  # NOTE: The size of codepointsNoDups is the same as original array but
  # only required positions are filled (codepointsNoDupsCount)

  codepointResultCount = codepointsNoDupsCount
  codepointsNoDups

rayndlMain: run()
