#[*******************************************************************************************
*
*   raylib [text] example - Font SDF loading
*
*   Example originally created with raylib 1.3, last time updated with raylib 4.0
*
*   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
*   BSD-like license that allows static linking with closed source software
*
*   Copyright (c) 2015-2024 Ramon Santamaria (@raysan5)
*
*   Translated to Nim/rayndl from the original raylib C example.
*
********************************************************************************************]#

import rayndl

# PLATFORM_DESKTOP
const GLSL_VERSION = 330

#------------------------------------------------------------------------------------
# Program main entry point
#------------------------------------------------------------------------------------
proc run() =
  # Initialization
  #--------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  InitWindow(screenWidth, screenHeight, "raylib [text] example - SDF fonts")

  # NOTE: Textures/Fonts MUST be loaded after Window initialization (OpenGL context is required)

  const msg = "Signed Distance Fields"

  # Loading file to memory
  var fileSize = 0
  var fileData = LoadFileData("resources/anonymous_pro_bold.ttf", fileSize)

  # Default font generation from TTF font
  var fontDefault = Font()
  fontDefault.baseSize = 16
  fontDefault.glyphCount = 95

  # Loading font data from memory data
  # Parameters > font size: 16, no glyphs array provided (0), glyphs count: 95 (autogenerate chars array)
  # NOTE: rayndl's LoadFontData takes the codepoints array directly; an empty
  #       array autogenerates the default 95 characters
  fontDefault.glyphs = LoadFontData(fileData, 16, newSeq[int](), FONT_DEFAULT)
  # Parameters > glyphs count: 95, font size: 16, glyphs padding in image: 4 px, pack method: 0 (default)
  # NOTE: rayndl's Font has no separate `recs` array; the atlas rectangles are
  #       stored back into each glyph (the C `fontDefault.recs`)
  var fontDefaultRecs: seq[Rectangle]
  var atlas = GenImageFontAtlas(fontDefault.glyphs, fontDefaultRecs, 16, 4, 0)
  for i in 0 ..< fontDefault.glyphs.len: fontDefault.glyphs[i].internalRec = fontDefaultRecs[i]
  fontDefault.texture = LoadTextureFromImage(atlas)
  UnloadImage(atlas)

  # SDF font generation from TTF font
  var fontSDF = Font()
  fontSDF.baseSize = 16
  fontSDF.glyphCount = 95
  # Parameters > font size: 16, no glyphs array provided (0), glyphs count: 0 (defaults to 95)
  fontSDF.glyphs = LoadFontData(fileData, 16, newSeq[int](), FONT_SDF)
  # Parameters > glyphs count: 95, font size: 16, glyphs padding in image: 0 px, pack method: 1 (Skyline algorythm)
  var fontSDFRecs: seq[Rectangle]
  atlas = GenImageFontAtlas(fontSDF.glyphs, fontSDFRecs, 16, 0, 1)
  for i in 0 ..< fontSDF.glyphs.len: fontSDF.glyphs[i].internalRec = fontSDFRecs[i]
  fontSDF.texture = LoadTextureFromImage(atlas)
  UnloadImage(atlas)

  UnloadFileData(fileData)      # Free memory from loaded file

  # Load SDF required shader (we use default vertex shader)
  var shader = LoadShader("", TextFormat("resources/shaders/glsl%i/sdf.fs", GLSL_VERSION))
  SetTextureFilter(fontSDF.texture, TEXTURE_FILTER_BILINEAR.ord)    # Required for SDF font

  var fontPosition = vec2(40, screenHeight.float32 / 2.0'f32 - 50)
  var textSize = vec2(0.0'f32, 0.0'f32)
  var fontSize = 16.0'f32
  var currentFont = 0            # 0 - fontDefault, 1 - fontSDF

  SetTargetFPS(60)               # Set our game to run at 60 frames-per-second
  #--------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():    # Detect window close button or ESC key
    # Update
    #----------------------------------------------------------------------------------
    fontSize += GetMouseWheelMove() * 8.0'f32

    if fontSize < 6: fontSize = 6

    if IsKeyDown(KEY_SPACE): currentFont = 1
    else: currentFont = 0

    if currentFont == 0: textSize = MeasureTextEx(fontDefault, msg, fontSize, 0)
    else: textSize = MeasureTextEx(fontSDF, msg, fontSize, 0)

    fontPosition.x = GetScreenWidth().float32 / 2 - textSize.x / 2
    fontPosition.y = GetScreenHeight().float32 / 2 - textSize.y / 2 + 80
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    if currentFont == 1:
      # NOTE: SDF fonts require a custom SDf shader to compute fragment color
      BeginShaderMode(shader)    # Activate SDF font shader
      DrawTextEx(fontSDF, msg, fontPosition, fontSize, 0, BLACK)
      EndShaderMode()            # Activate our default shader for next drawings

      DrawTexture(fontSDF.texture, 10, 10, BLACK)
    else:
      DrawTextEx(fontDefault, msg, fontPosition, fontSize, 0, BLACK)
      DrawTexture(fontDefault.texture, 10, 10, BLACK)

    if currentFont == 1: DrawText("SDF!", 320, 20, 80, RED)
    else: DrawText("default font", 315, 40, 30, GRAY)

    DrawText("FONT SIZE: 16.0", GetScreenWidth() - 240, 20, 20, DARKGRAY)
    DrawText(TextFormat("RENDER SIZE: %02.02f", fontSize), GetScreenWidth() - 240, 50, 20, DARKGRAY)
    DrawText("Use MOUSE WHEEL to SCALE TEXT!", GetScreenWidth() - 240, 90, 10, DARKGRAY)

    DrawText("HOLD SPACE to USE SDF FONT VERSION!", 340, GetScreenHeight() - 30, 20, MAROON)

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  UnloadFont(fontDefault)    # Default font unloading
  UnloadFont(fontSDF)        # SDF font unloading

  UnloadShader(shader)       # Unload SDF shader

  CloseWindow()              # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
