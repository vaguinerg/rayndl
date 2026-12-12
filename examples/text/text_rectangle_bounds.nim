#[*******************************************************************************************
*
*   raylib [text] example - Rectangle bounds
*
*   Example originally created with raylib 2.5, last time updated with raylib 4.0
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

proc DrawTextBoxed(font: Font, text: string, rec: Rectangle, fontSize, spacing: float32, wordWrap: bool, tint: Color)   # Draw text using font inside rectangle limits
proc DrawTextBoxedSelectable(font: Font, text: string, rec: Rectangle, fontSize, spacing: float32, wordWrap: bool, tint: Color, selectStart, selectLength: int, selectTint, selectBackTint: Color)    # Draw text using font inside rectangle limits with support for text selection

#------------------------------------------------------------------------------------
# Program main entry point
#------------------------------------------------------------------------------------
proc run() =
  # Initialization
  #--------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  InitWindow(screenWidth, screenHeight, "raylib [text] example - draw text inside a rectangle")

  const text = "Text cannot escape\tthis container\t...word wrap also works when active so here's " &
    "a long text for testing.\n\nLorem ipsum dolor sit amet, consectetur adipiscing elit, sed do eiusmod " &
    "tempor incididunt ut labore et dolore magna aliqua. Nec ullamcorper sit amet risus nullam eget felis eget."

  var resizing = false
  var wordWrap = true

  var container = rect(25.0'f32, 25.0'f32, screenWidth.float32 - 50.0'f32, screenHeight.float32 - 250.0'f32)
  var resizer = rect(container.x + container.width - 17, container.y + container.height - 17, 14, 14)

  # Minimum width and heigh for the container rectangle
  const minWidth = 60.0'f32
  const minHeight = 60.0'f32
  const maxWidth = screenWidth.float32 - 50.0'f32
  const maxHeight = screenHeight.float32 - 160.0'f32

  var lastMouse = vec2(0.0'f32, 0.0'f32) # Stores last mouse coordinates
  var borderColor = MAROON         # Container border color
  var font = GetFontDefault()       # Get default system font

  SetTargetFPS(60)                   # Set our game to run at 60 frames-per-second
  #--------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():        # Detect window close button or ESC key
    # Update
    #----------------------------------------------------------------------------------
    if IsKeyPressed(KEY_SPACE): wordWrap = not wordWrap

    var mouse = GetMousePosition()

    # Check if the mouse is inside the container and toggle border color
    if CheckCollisionPointRec(mouse, container): borderColor = Fade(MAROON, 0.4'f32)
    elif not resizing: borderColor = MAROON

    # Container resizing logic
    if resizing:
      if IsMouseButtonReleased(MOUSE_BUTTON_LEFT): resizing = false

      var width = container.width + (mouse.x - lastMouse.x)
      container.width = if width > minWidth: (if width < maxWidth: width else: maxWidth) else: minWidth

      var height = container.height + (mouse.y - lastMouse.y)
      container.height = if height > minHeight: (if height < maxHeight: height else: maxHeight) else: minHeight
    else:
      # Check if we're resizing
      if IsMouseButtonDown(MOUSE_BUTTON_LEFT) and CheckCollisionPointRec(mouse, resizer): resizing = true

    # Move resizer rectangle properly
    resizer.x = container.x + container.width - 17
    resizer.y = container.y + container.height - 17

    lastMouse = mouse # Update mouse
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    DrawRectangleLinesEx(container, 3, borderColor)    # Draw container border

    # Draw text in container (add some padding)
    DrawTextBoxed(font, text, rect(container.x + 4, container.y + 4, container.width - 4, container.height - 4), 20.0'f32, 2.0'f32, wordWrap, GRAY)

    DrawRectangleRec(resizer, borderColor)             # Draw the resize box

    # Draw bottom info
    DrawRectangle(0, screenHeight - 54, screenWidth, 54, GRAY)
    DrawRectangleRec(rect(382.0'f32, screenHeight.float32 - 34.0'f32, 12.0'f32, 12.0'f32), MAROON)

    DrawText("Word Wrap: ", 313, screenHeight - 115, 20, BLACK)
    if wordWrap: DrawText("ON", 447, screenHeight - 115, 20, RED)
    else: DrawText("OFF", 447, screenHeight - 115, 20, BLACK)

    DrawText("Press [SPACE] to toggle word wrap", 218, screenHeight - 86, 20, GRAY)

    DrawText("Click hold & drag the    to resize the container", 155, screenHeight - 38, 20, RAYWHITE)

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  CloseWindow()        # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

#--------------------------------------------------------------------------------------
# Module functions definition
#--------------------------------------------------------------------------------------

# Draw text using font inside rectangle limits
proc DrawTextBoxed(font: Font, text: string, rec: Rectangle, fontSize, spacing: float32, wordWrap: bool, tint: Color) =
  DrawTextBoxedSelectable(font, text, rec, fontSize, spacing, wordWrap, tint, 0, 0, WHITE, WHITE)

# Draw text using font inside rectangle limits with support for text selection
proc DrawTextBoxedSelectable(font: Font, text: string, rec: Rectangle, fontSize, spacing: float32, wordWrap: bool, tint: Color, selectStart, selectLength: int, selectTint, selectBackTint: Color) =
  var selectStart = selectStart
  var length = TextLength(text)  # Total length in bytes of the text, scanned by codepoints in loop

  var textOffsetY = 0.0'f32          # Offset between lines (on line break '\n')
  var textOffsetX = 0.0'f32          # Offset X to next character to draw

  var scaleFactor = fontSize / font.baseSize.float32     # Character rectangle scaling factor

  # Word/character wrapping mechanism variables
  const MEASURE_STATE = 0
  const DRAW_STATE = 1
  var state = if wordWrap: MEASURE_STATE else: DRAW_STATE

  var startLine = -1         # Index where to begin drawing (where a line begins)
  var endLine = -1           # Index where to stop drawing (where a line ends)
  var lastk = -1             # Holds last value of the character position

  var i = 0
  var k = 0
  while i < length:
    # Get next codepoint from byte string and glyph index in font
    var codepointByteCount = 0
    var codepoint = GetCodepoint(text[i .. ^1], codepointByteCount)
    var index = GetGlyphIndex(font, codepoint)

    # NOTE: Normally we exit the decoding sequence as soon as a bad byte is found (and return 0x3f)
    # but we need to draw all of the bad bytes using the '?' symbol moving one byte
    if codepoint == 0x3f: codepointByteCount = 1
    i += (codepointByteCount - 1)

    var glyphWidth = 0.0'f32
    if codepoint != '\n'.ord:
      # NOTE: rayndl's Font has no separate `recs` array; the atlas rectangle
      #       of a glyph is font.glyphs[index].internalRec (C: font.recs[index])
      glyphWidth = if font.glyphs[index].advanceX == 0: font.glyphs[index].internalRec.width * scaleFactor else: font.glyphs[index].advanceX.float32 * scaleFactor

      if i + 1 < length: glyphWidth = glyphWidth + spacing

    # NOTE: When wordWrap is ON we first measure how much of the text we can draw before going outside of the rec container
    # We store this info in startLine and endLine, then we change states, draw the text between those two variables
    # and change states again and again recursively until the end of the text (or until we get outside of the container).
    # When wordWrap is OFF we don't need the measure state so we go to the drawing state immediately
    # and begin drawing on the next line before we can get outside the container.
    if state == MEASURE_STATE:
      # TODO: There are multiple types of spaces in UNICODE, maybe it's a good idea to add support for more
      # Ref: http://jkorpela.fi/chars/spaces.html
      if (codepoint == ' '.ord) or (codepoint == '\t'.ord) or (codepoint == '\n'.ord): endLine = i

      if (textOffsetX + glyphWidth) > rec.width:
        endLine = if endLine < 1: i else: endLine
        if i == endLine: endLine -= codepointByteCount
        if (startLine + codepointByteCount) == endLine: endLine = (i - codepointByteCount)

        state = 1 - state
      elif (i + 1) == length:
        endLine = i
        state = 1 - state
      elif codepoint == '\n'.ord:
        state = 1 - state

      if state == DRAW_STATE:
        textOffsetX = 0
        i = startLine
        glyphWidth = 0

        # Save character position when we switch states
        var tmp = lastk
        lastk = k - 1
        k = tmp
    else:
      if codepoint == '\n'.ord:
        if not wordWrap:
          textOffsetY += (font.baseSize.float32 + font.baseSize.float32 / 2) * scaleFactor
          textOffsetX = 0
      else:
        if not wordWrap and ((textOffsetX + glyphWidth) > rec.width):
          textOffsetY += (font.baseSize.float32 + font.baseSize.float32 / 2) * scaleFactor
          textOffsetX = 0

        # When text overflows rectangle height limit, just stop drawing
        if (textOffsetY + font.baseSize.float32 * scaleFactor) > rec.height: break

        # Draw selection background
        var isGlyphSelected = false
        if (selectStart >= 0) and (k >= selectStart) and (k < (selectStart + selectLength)):
          DrawRectangleRec(rect(rec.x + textOffsetX - 1, rec.y + textOffsetY, glyphWidth, font.baseSize.float32 * scaleFactor), selectBackTint)
          isGlyphSelected = true

        # Draw current character glyph
        if (codepoint != ' '.ord) and (codepoint != '\t'.ord):
          DrawTextCodepoint(font, codepoint, vec2(rec.x + textOffsetX, rec.y + textOffsetY), fontSize, if isGlyphSelected: selectTint else: tint)

      if wordWrap and (i == endLine):
        textOffsetY += (font.baseSize.float32 + font.baseSize.float32 / 2) * scaleFactor
        textOffsetX = 0
        startLine = endLine
        endLine = -1
        glyphWidth = 0
        selectStart += lastk - k
        k = lastk

        state = 1 - state

    if (textOffsetX != 0) or (codepoint != ' '.ord): textOffsetX += glyphWidth  # avoid leading spaces

    i += 1
    k += 1

rayndlMain: run()
