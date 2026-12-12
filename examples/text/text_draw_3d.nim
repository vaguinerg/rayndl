#[*******************************************************************************************
*
*   raylib [text] example - Draw 3d
*
*   NOTE: Draw a 2D text in 3D space, each letter is drawn in a quad (or 2 quads if backface is set)
*   where the texture coodinates of each quad map to the texture coordinates of the glyphs
*   inside the font texture.
*
*   A more efficient approach, i believe, would be to render the text in a render texture and
*   map that texture to a plane and render that, or maybe a shader but my method allows more
*   flexibility...for example to change position of each letter individually to make somethink
*   like a wavy text effect.
*
*   Special thanks to:
*        @Nighten for the DrawTextStyle() code https://github.com/NightenDushi/Raylib_DrawTextStyle
*        Chris Camacho (codifies - http://bedroomcoders.co.uk/) for the alpha discard shader
*
*   Example originally created with raylib 3.5, last time updated with raylib 4.0
*
*   Example contributed by Vlad Adrian (@demizdor) and reviewed by Ramon Santamaria (@raysan5)
*
*   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
*   BSD-like license that allows static linking with closed source software
*
*   Copyright (c) 2021-2024 Vlad Adrian (@demizdor)
*
*   Translated to Nim/rayndl from the original raylib C example.
*
********************************************************************************************]#

import rayndl
import std/math       # Required for: sin()

# To make it work with the older RLGL module just comment the line below
# (RAYLIB_NEW_RLGL in the original C code; rayndl's rlgl is the new one)

#--------------------------------------------------------------------------------------
# Globals
#--------------------------------------------------------------------------------------
const LETTER_BOUNDRY_SIZE = 0.25'f32
const TEXT_MAX_LAYERS = 32
const LETTER_BOUNDRY_COLOR = VIOLET

var SHOW_LETTER_BOUNDRY = false
var SHOW_TEXT_BOUNDRY = false

#--------------------------------------------------------------------------------------
# Data Types definition
#--------------------------------------------------------------------------------------

# Configuration structure for waving the text
type WaveTextConfig = object
  waveRange: Vector3
  waveSpeed: Vector3
  waveOffset: Vector3

#--------------------------------------------------------------------------------------
# Module Functions Declaration
#--------------------------------------------------------------------------------------
# Draw a codepoint in 3D space
proc DrawTextCodepoint3D(font: Font, codepoint: int, position: Vector3, fontSize: float32, backface: bool, tint: Color)
# Draw a 2D text in 3D space
proc DrawText3D(font: Font, text: string, position: Vector3, fontSize, fontSpacing, lineSpacing: float32, backface: bool, tint: Color)
# Measure a text in 3D. For some reason `MeasureTextEx()` just doesn't seem to work so i had to use this instead.
proc MeasureText3D(font: Font, text: string, fontSize, fontSpacing, lineSpacing: float32): Vector3

# Draw a 2D text in 3D space and wave the parts that start with `~~` and end with `~~`.
# This is a modified version of the original code by @Nighten found here https://github.com/NightenDushi/Raylib_DrawTextStyle
proc DrawTextWave3D(font: Font, text: string, position: Vector3, fontSize, fontSpacing, lineSpacing: float32, backface: bool, config: ptr WaveTextConfig, time: float32, tint: Color)
# Measure a text in 3D ignoring the `~~` chars.
proc MeasureTextWave3D(font: Font, text: string, fontSize, fontSpacing, lineSpacing: float32): Vector3
# Generates a nice color with a random hue
proc GenerateRandomColor(s, v: float32): Color

#------------------------------------------------------------------------------------
# Program main entry point
#------------------------------------------------------------------------------------
proc run() =
  # Initialization
  #--------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  SetConfigFlags((FLAG_MSAA_4X_HINT.ord or FLAG_VSYNC_HINT.ord).uint32)
  InitWindow(screenWidth, screenHeight, "raylib [text] example - draw 2D text in 3D")

  var spin = true        # Spin the camera?
  var multicolor = false # Multicolor mode

  # Define the camera to look into our 3d world
  var camera = Camera3D()
  camera.position = vec3(-10.0'f32, 15.0'f32, -10.0'f32)   # Camera position
  camera.target = vec3(0.0'f32, 0.0'f32, 0.0'f32)          # Camera looking at point
  camera.up = vec3(0.0'f32, 1.0'f32, 0.0'f32)              # Camera up vector (rotation towards target)
  camera.fovy = 45.0'f32                                    # Camera field-of-view Y
  camera.projection = CAMERA_PERSPECTIVE.ord                 # Camera projection type

  var cameraMode = CAMERA_ORBITAL.ord

  var cubePosition = vec3(0.0'f32, 1.0'f32, 0.0'f32)
  var cubeSize = vec3(2.0'f32, 2.0'f32, 2.0'f32)

  # Use the default font
  var font = GetFontDefault()
  var fontSize = 8.0'f32
  var fontSpacing = 0.5'f32
  var lineSpacing = -1.0'f32

  # Set the text (using markdown!)
  var text = "Hello ~~World~~ in 3D!"   # NOTE: char text[64] in C, so 63 chars max
  var tbox = Vector3()
  var layers = 1
  var quads = 0
  var layerDistance = 0.01'f32

  var wcfg = WaveTextConfig()
  wcfg.waveSpeed.x = 3.0'f32
  wcfg.waveSpeed.y = 3.0'f32
  wcfg.waveSpeed.z = 0.5'f32
  wcfg.waveOffset.x = 0.35'f32
  wcfg.waveOffset.y = 0.35'f32
  wcfg.waveOffset.z = 0.35'f32
  wcfg.waveRange.x = 0.45'f32
  wcfg.waveRange.y = 0.45'f32
  wcfg.waveRange.z = 0.45'f32

  var time = 0.0'f32

  # Setup a light and dark color
  var light = MAROON
  var dark = RED

  # Load the alpha discard shader
  var alphaDiscard = LoadShader("", "resources/shaders/glsl330/alpha_discard.fs")

  # Array filled with multiple random colors (when multicolor mode is set)
  var multi: array[TEXT_MAX_LAYERS, Color]

  DisableCursor()                    # Limit cursor to relative movement inside the window

  SetTargetFPS(60)                   # Set our game to run at 60 frames-per-second
  #--------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():        # Detect window close button or ESC key
    # Update
    #----------------------------------------------------------------------------------
    UpdateCamera(camera, cameraMode)

    # Handle font files dropped
    if IsFileDropped():
      var droppedFiles = LoadDroppedFiles()

      # NOTE: We only support first ttf file dropped
      if IsFileExtension(droppedFiles.paths[0], ".ttf"):
        UnloadFont(font)
        font = LoadFontEx(droppedFiles.paths[0], fontSize.int, newSeq[int]())
      elif IsFileExtension(droppedFiles.paths[0], ".fnt"):
        UnloadFont(font)
        font = LoadFont(droppedFiles.paths[0])
        fontSize = font.baseSize.float32

      UnloadDroppedFiles(droppedFiles)    # Unload filepaths from memory

    # Handle Events
    if IsKeyPressed(KEY_F1): SHOW_LETTER_BOUNDRY = not SHOW_LETTER_BOUNDRY
    if IsKeyPressed(KEY_F2): SHOW_TEXT_BOUNDRY = not SHOW_TEXT_BOUNDRY
    if IsKeyPressed(KEY_F3):
      # Handle camera change
      spin = not spin
      # we need to reset the camera when changing modes
      camera = Camera3D()
      camera.target = vec3(0.0'f32, 0.0'f32, 0.0'f32)          # Camera looking at point
      camera.up = vec3(0.0'f32, 1.0'f32, 0.0'f32)              # Camera up vector (rotation towards target)
      camera.fovy = 45.0'f32                                    # Camera field-of-view Y
      camera.projection = CAMERA_PERSPECTIVE.ord                 # Camera mode type

      if spin:
        camera.position = vec3(-10.0'f32, 15.0'f32, -10.0'f32)   # Camera position
        cameraMode = CAMERA_ORBITAL.ord
      else:
        camera.position = vec3(10.0'f32, 10.0'f32, -10.0'f32)   # Camera position
        cameraMode = CAMERA_FREE.ord

    # Handle clicking the cube
    if IsMouseButtonPressed(MOUSE_BUTTON_LEFT):
      var ray = GetScreenToWorldRay(GetMousePosition(), camera)

      # Check collision between ray and box
      var collision = GetRayCollisionBox(ray,
                          BoundingBox(min: vec3(cubePosition.x - cubeSize.x / 2, cubePosition.y - cubeSize.y / 2, cubePosition.z - cubeSize.z / 2),
                                      max: vec3(cubePosition.x + cubeSize.x / 2, cubePosition.y + cubeSize.y / 2, cubePosition.z + cubeSize.z / 2)))
      if collision.hit:
        # Generate new random colors
        light = GenerateRandomColor(0.5'f32, 0.78'f32)
        dark = GenerateRandomColor(0.4'f32, 0.58'f32)

    # Handle text layers changes
    if IsKeyPressed(KEY_HOME):
      if layers > 1: layers -= 1
    elif IsKeyPressed(KEY_END):
      if layers < TEXT_MAX_LAYERS: layers += 1

    # Handle text changes
    if IsKeyPressed(KEY_LEFT): fontSize -= 0.5'f32
    elif IsKeyPressed(KEY_RIGHT): fontSize += 0.5'f32
    elif IsKeyPressed(KEY_UP): fontSpacing -= 0.1'f32
    elif IsKeyPressed(KEY_DOWN): fontSpacing += 0.1'f32
    elif IsKeyPressed(KEY_PAGE_UP): lineSpacing -= 0.1'f32
    elif IsKeyPressed(KEY_PAGE_DOWN): lineSpacing += 0.1'f32
    elif IsKeyDown(KEY_INSERT): layerDistance -= 0.001'f32
    elif IsKeyDown(KEY_DELETE): layerDistance += 0.001'f32
    elif IsKeyPressed(KEY_TAB):
      multicolor = not multicolor   # Enable /disable multicolor mode

      if multicolor:
        # Fill color array with random colors
        for i in 0 ..< TEXT_MAX_LAYERS:
          multi[i] = GenerateRandomColor(0.5'f32, 0.8'f32)
          multi[i].a = GetRandomValue(0, 255).uint8

    # Handle text input
    var ch = GetCharPressed()
    if IsKeyPressed(KEY_BACKSPACE):
      # Remove last char
      var len = TextLength(text)
      if len > 0: text.setLen(len - 1)
    elif IsKeyPressed(KEY_ENTER):
      # handle newline
      var len = TextLength(text)
      if len < 64 - 1:
        text.add '\n'
    else:
      # append only printable chars
      var len = TextLength(text)
      if len < 64 - 1 and ch != 0:
        text.add ch.char

    # Measure 3D text so we can center it
    tbox = MeasureTextWave3D(font, text, fontSize, fontSpacing, lineSpacing)

    quads = 0                      # Reset quad counter
    time += GetFrameTime()         # Update timer needed by `DrawTextWave3D()`
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    BeginMode3D(camera)
    DrawCubeV(cubePosition, cubeSize, dark)
    DrawCubeWires(cubePosition, 2.1'f32, 2.1'f32, 2.1'f32, light)

    DrawGrid(10, 2.0'f32)

    # Use a shader to handle the depth buffer issue with transparent textures
    # NOTE: more info at https://bedroomcoders.co.uk/raylib-billboards-advanced-use/
    BeginShaderMode(alphaDiscard)

    # Draw the 3D text above the red cube
    rlPushMatrix()
    rlRotatef(90.0'f32, 1.0'f32, 0.0'f32, 0.0'f32)
    rlRotatef(90.0'f32, 0.0'f32, 0.0'f32, -1.0'f32)

    for i in 0 ..< layers:
      var clr = light
      if multicolor: clr = multi[i]
      DrawTextWave3D(font, text, vec3(-tbox.x / 2.0'f32, layerDistance * i.float32, -4.5'f32), fontSize, fontSpacing, lineSpacing, true, addr wcfg, time, clr)

    # Draw the text boundry if set
    if SHOW_TEXT_BOUNDRY: DrawCubeWiresV(vec3(0.0'f32, 0.0'f32, -4.5'f32 + tbox.z / 2), tbox, dark)
    rlPopMatrix()

    # Don't draw the letter boundries for the 3D text below
    var slb = SHOW_LETTER_BOUNDRY
    SHOW_LETTER_BOUNDRY = false

    # Draw 3D options (use default font)
    #-------------------------------------------------------------------------
    rlPushMatrix()
    rlRotatef(180.0'f32, 0.0'f32, 1.0'f32, 0.0'f32)
    var opt = TextFormat("< SIZE: %2.1f >", fontSize)
    quads += TextLength(opt)
    var m = MeasureText3D(GetFontDefault(), opt, 8.0'f32, 1.0'f32, 0.0'f32)
    var pos = vec3(-m.x / 2.0'f32, 0.01'f32, 2.0'f32)
    DrawText3D(GetFontDefault(), opt, pos, 8.0'f32, 1.0'f32, 0.0'f32, false, BLUE)
    pos.z += 0.5'f32 + m.z

    opt = TextFormat("< SPACING: %2.1f >", fontSpacing)
    quads += TextLength(opt)
    m = MeasureText3D(GetFontDefault(), opt, 8.0'f32, 1.0'f32, 0.0'f32)
    pos.x = -m.x / 2.0'f32
    DrawText3D(GetFontDefault(), opt, pos, 8.0'f32, 1.0'f32, 0.0'f32, false, BLUE)
    pos.z += 0.5'f32 + m.z

    opt = TextFormat("< LINE: %2.1f >", lineSpacing)
    quads += TextLength(opt)
    m = MeasureText3D(GetFontDefault(), opt, 8.0'f32, 1.0'f32, 0.0'f32)
    pos.x = -m.x / 2.0'f32
    DrawText3D(GetFontDefault(), opt, pos, 8.0'f32, 1.0'f32, 0.0'f32, false, BLUE)
    pos.z += 1.0'f32 + m.z

    opt = TextFormat("< LBOX: %3s >", if slb: "ON" else: "OFF")
    quads += TextLength(opt)
    m = MeasureText3D(GetFontDefault(), opt, 8.0'f32, 1.0'f32, 0.0'f32)
    pos.x = -m.x / 2.0'f32
    DrawText3D(GetFontDefault(), opt, pos, 8.0'f32, 1.0'f32, 0.0'f32, false, RED)
    pos.z += 0.5'f32 + m.z

    opt = TextFormat("< TBOX: %3s >", if SHOW_TEXT_BOUNDRY: "ON" else: "OFF")
    quads += TextLength(opt)
    m = MeasureText3D(GetFontDefault(), opt, 8.0'f32, 1.0'f32, 0.0'f32)
    pos.x = -m.x / 2.0'f32
    DrawText3D(GetFontDefault(), opt, pos, 8.0'f32, 1.0'f32, 0.0'f32, false, RED)
    pos.z += 0.5'f32 + m.z

    opt = TextFormat("< LAYER DISTANCE: %.3f >", layerDistance)
    quads += TextLength(opt)
    m = MeasureText3D(GetFontDefault(), opt, 8.0'f32, 1.0'f32, 0.0'f32)
    pos.x = -m.x / 2.0'f32
    DrawText3D(GetFontDefault(), opt, pos, 8.0'f32, 1.0'f32, 0.0'f32, false, DARKPURPLE)
    rlPopMatrix()
    #-------------------------------------------------------------------------

    # Draw 3D info text (use default font)
    #-------------------------------------------------------------------------
    opt = "All the text displayed here is in 3D"
    quads += 36
    m = MeasureText3D(GetFontDefault(), opt, 10.0'f32, 0.5'f32, 0.0'f32)
    pos = vec3(-m.x / 2.0'f32, 0.01'f32, 2.0'f32)
    DrawText3D(GetFontDefault(), opt, pos, 10.0'f32, 0.5'f32, 0.0'f32, false, DARKBLUE)
    pos.z += 1.5'f32 + m.z

    opt = "press [Left]/[Right] to change the font size"
    quads += 44
    m = MeasureText3D(GetFontDefault(), opt, 6.0'f32, 0.5'f32, 0.0'f32)
    pos.x = -m.x / 2.0'f32
    DrawText3D(GetFontDefault(), opt, pos, 6.0'f32, 0.5'f32, 0.0'f32, false, DARKBLUE)
    pos.z += 0.5'f32 + m.z

    opt = "press [Up]/[Down] to change the font spacing"
    quads += 44
    m = MeasureText3D(GetFontDefault(), opt, 6.0'f32, 0.5'f32, 0.0'f32)
    pos.x = -m.x / 2.0'f32
    DrawText3D(GetFontDefault(), opt, pos, 6.0'f32, 0.5'f32, 0.0'f32, false, DARKBLUE)
    pos.z += 0.5'f32 + m.z

    opt = "press [PgUp]/[PgDown] to change the line spacing"
    quads += 48
    m = MeasureText3D(GetFontDefault(), opt, 6.0'f32, 0.5'f32, 0.0'f32)
    pos.x = -m.x / 2.0'f32
    DrawText3D(GetFontDefault(), opt, pos, 6.0'f32, 0.5'f32, 0.0'f32, false, DARKBLUE)
    pos.z += 0.5'f32 + m.z

    opt = "press [F1] to toggle the letter boundry"
    quads += 39
    m = MeasureText3D(GetFontDefault(), opt, 6.0'f32, 0.5'f32, 0.0'f32)
    pos.x = -m.x / 2.0'f32
    DrawText3D(GetFontDefault(), opt, pos, 6.0'f32, 0.5'f32, 0.0'f32, false, DARKBLUE)
    pos.z += 0.5'f32 + m.z

    opt = "press [F2] to toggle the text boundry"
    quads += 37
    m = MeasureText3D(GetFontDefault(), opt, 6.0'f32, 0.5'f32, 0.0'f32)
    pos.x = -m.x / 2.0'f32
    DrawText3D(GetFontDefault(), opt, pos, 6.0'f32, 0.5'f32, 0.0'f32, false, DARKBLUE)
    #-------------------------------------------------------------------------

    SHOW_LETTER_BOUNDRY = slb
    EndShaderMode()

    EndMode3D()

    # Draw 2D info text & stats
    #-------------------------------------------------------------------------
    DrawText("Drag & drop a font file to change the font!\nType something, see what happens!\n\n" &
    "Press [F3] to toggle the camera", 10, 35, 10, BLACK)

    quads += TextLength(text) * 2 * layers
    var tmp = TextFormat("%2i layer(s) | %s camera | %4i quads (%4i verts)", layers, if spin: "ORBITAL" else: "FREE", quads, quads * 4)
    var width = MeasureText(tmp, 10)
    DrawText(tmp, screenWidth - 20 - width, 10, 10, DARKGREEN)

    tmp = "[Home]/[End] to add/remove 3D text layers"
    width = MeasureText(tmp, 10)
    DrawText(tmp, screenWidth - 20 - width, 25, 10, DARKGRAY)

    tmp = "[Insert]/[Delete] to increase/decrease distance between layers"
    width = MeasureText(tmp, 10)
    DrawText(tmp, screenWidth - 20 - width, 40, 10, DARKGRAY)

    tmp = "click the [CUBE] for a random color"
    width = MeasureText(tmp, 10)
    DrawText(tmp, screenWidth - 20 - width, 55, 10, DARKGRAY)

    tmp = "[Tab] to toggle multicolor mode"
    width = MeasureText(tmp, 10)
    DrawText(tmp, screenWidth - 20 - width, 70, 10, DARKGRAY)
    #-------------------------------------------------------------------------

    DrawFPS(10, 10)

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  UnloadFont(font)
  CloseWindow()        # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

#--------------------------------------------------------------------------------------
# Module Functions Definitions
#--------------------------------------------------------------------------------------
# Draw codepoint at specified position in 3D space
proc DrawTextCodepoint3D(font: Font, codepoint: int, position: Vector3, fontSize: float32, backface: bool, tint: Color) =
  var position = position
  # Character index position in sprite font
  # NOTE: In case a codepoint is not available in the font, index returned points to '?'
  var index = GetGlyphIndex(font, codepoint)
  var scale = fontSize / font.baseSize.float32

  # Character destination rectangle on screen
  # NOTE: We consider charsPadding on drawing
  position.x += (font.glyphs[index].offsetX - font.glyphPadding).float32 / font.baseSize.float32 * scale
  position.z += (font.glyphs[index].offsetY - font.glyphPadding).float32 / font.baseSize.float32 * scale

  # Character source rectangle from font texture atlas
  # NOTE: We consider chars padding when drawing, it could be required for outline/glow shader effects
  # NOTE: rayndl's Font has no separate `recs` array; the atlas rectangle of a
  #       glyph is font.glyphs[index].internalRec (C: font.recs[index])
  var srcRec = rect(font.glyphs[index].internalRec.x - font.glyphPadding.float32, font.glyphs[index].internalRec.y - font.glyphPadding.float32,
                    font.glyphs[index].internalRec.width + 2.0'f32 * font.glyphPadding.float32, font.glyphs[index].internalRec.height + 2.0'f32 * font.glyphPadding.float32)

  var width = (font.glyphs[index].internalRec.width + 2.0'f32 * font.glyphPadding.float32) / font.baseSize.float32 * scale
  var height = (font.glyphs[index].internalRec.height + 2.0'f32 * font.glyphPadding.float32) / font.baseSize.float32 * scale

  if font.texture.id > 0:
    const x = 0.0'f32
    const y = 0.0'f32
    const z = 0.0'f32

    # normalized texture coordinates of the glyph inside the font texture (0.0f -> 1.0f)
    let tx = srcRec.x / font.texture.width.float32
    let ty = srcRec.y / font.texture.height.float32
    let tw = (srcRec.x + srcRec.width) / font.texture.width.float32
    let th = (srcRec.y + srcRec.height) / font.texture.height.float32

    if SHOW_LETTER_BOUNDRY: DrawCubeWiresV(vec3(position.x + width / 2, position.y, position.z + height / 2), vec3(width, LETTER_BOUNDRY_SIZE, height), LETTER_BOUNDRY_COLOR)

    discard rlCheckRenderBatchLimit(4 + 4 * (if backface: 1 else: 0))
    rlSetTexture(font.texture.id)

    rlPushMatrix()
    rlTranslatef(position.x, position.y, position.z)

    rlBegin(RL_QUADS)
    rlColor4ub(tint.r, tint.g, tint.b, tint.a)

    # Front Face
    rlNormal3f(0.0'f32, 1.0'f32, 0.0'f32)                                   # Normal Pointing Up
    rlTexCoord2f(tx, ty); rlVertex3f(x, y, z)                               # Top Left Of The Texture and Quad
    rlTexCoord2f(tx, th); rlVertex3f(x, y, z + height)                      # Bottom Left Of The Texture and Quad
    rlTexCoord2f(tw, th); rlVertex3f(x + width, y, z + height)              # Bottom Right Of The Texture and Quad
    rlTexCoord2f(tw, ty); rlVertex3f(x + width, y, z)                       # Top Right Of The Texture and Quad

    if backface:
      # Back Face
      rlNormal3f(0.0'f32, -1.0'f32, 0.0'f32)                              # Normal Pointing Down
      rlTexCoord2f(tx, ty); rlVertex3f(x, y, z)                           # Top Right Of The Texture and Quad
      rlTexCoord2f(tw, ty); rlVertex3f(x + width, y, z)                   # Top Left Of The Texture and Quad
      rlTexCoord2f(tw, th); rlVertex3f(x + width, y, z + height)          # Bottom Left Of The Texture and Quad
      rlTexCoord2f(tx, th); rlVertex3f(x, y, z + height)                  # Bottom Right Of The Texture and Quad

    rlEnd()
    rlPopMatrix()

    rlSetTexture(0)

# Draw a 2D text in 3D space
proc DrawText3D(font: Font, text: string, position: Vector3, fontSize, fontSpacing, lineSpacing: float32, backface: bool, tint: Color) =
  var length = TextLength(text)          # Total length in bytes of the text, scanned by codepoints in loop

  var textOffsetY = 0.0'f32               # Offset between lines (on line break '\n')
  var textOffsetX = 0.0'f32               # Offset X to next character to draw

  var scale = fontSize / font.baseSize.float32

  var i = 0
  while i < length:
    # Get next codepoint from byte string and glyph index in font
    var codepointByteCount = 0
    var codepoint = GetCodepoint(text[i .. ^1], codepointByteCount)
    var index = GetGlyphIndex(font, codepoint)

    # NOTE: Normally we exit the decoding sequence as soon as a bad byte is found (and return 0x3f)
    # but we need to draw all the bad bytes using the '?' symbol moving one byte
    if codepoint == 0x3f: codepointByteCount = 1

    if codepoint == '\n'.ord:
      # NOTE: Fixed line spacing of 1.5 line-height
      # TODO: Support custom line spacing defined by user
      textOffsetY += scale + lineSpacing / font.baseSize.float32 * scale
      textOffsetX = 0.0'f32
    else:
      if (codepoint != ' '.ord) and (codepoint != '\t'.ord):
        DrawTextCodepoint3D(font, codepoint, vec3(position.x + textOffsetX, position.y, position.z + textOffsetY), fontSize, backface, tint)

      if font.glyphs[index].advanceX == 0: textOffsetX += (font.glyphs[index].internalRec.width + fontSpacing) / font.baseSize.float32 * scale
      else: textOffsetX += (font.glyphs[index].advanceX.float32 + fontSpacing) / font.baseSize.float32 * scale

    i += codepointByteCount   # Move text bytes counter to next codepoint

# Measure a text in 3D. For some reason `MeasureTextEx()` just doesn't seem to work so i had to use this instead.
proc MeasureText3D(font: Font, text: string, fontSize, fontSpacing, lineSpacing: float32): Vector3 =
  var len = TextLength(text)
  var tempLen = 0                # Used to count longer text line num chars
  var lenCounter = 0

  var tempTextWidth = 0.0'f32     # Used to count longer text line width

  var scale = fontSize / font.baseSize.float32
  var textHeight = scale
  var textWidth = 0.0'f32

  var letter = 0                 # Current character
  var index = 0                  # Index position in sprite font

  var i = 0
  while i < len:
    lenCounter += 1

    var next = 0
    letter = GetCodepoint(text[i .. ^1], next)
    index = GetGlyphIndex(font, letter)

    # NOTE: normally we exit the decoding sequence as soon as a bad byte is found (and return 0x3f)
    # but we need to draw all of the bad bytes using the '?' symbol so to not skip any we set next = 1
    if letter == 0x3f: next = 1
    i += next - 1

    if letter != '\n'.ord:
      if font.glyphs[index].advanceX != 0: textWidth += (font.glyphs[index].advanceX.float32 + fontSpacing) / font.baseSize.float32 * scale
      else: textWidth += (font.glyphs[index].internalRec.width + font.glyphs[index].offsetX.float32) / font.baseSize.float32 * scale
    else:
      if tempTextWidth < textWidth: tempTextWidth = textWidth
      lenCounter = 0
      textWidth = 0.0'f32
      textHeight += scale + lineSpacing / font.baseSize.float32 * scale

    if tempLen < lenCounter: tempLen = lenCounter

    i += 1

  if tempTextWidth < textWidth: tempTextWidth = textWidth

  var vec = Vector3()
  vec.x = tempTextWidth + ((tempLen - 1).float32 * fontSpacing / font.baseSize.float32 * scale) # Adds chars spacing to measure
  vec.y = 0.25'f32
  vec.z = textHeight

  vec

# Draw a 2D text in 3D space and wave the parts that start with `~~` and end with `~~`.
# This is a modified version of the original code by @Nighten found here https://github.com/NightenDushi/Raylib_DrawTextStyle
proc DrawTextWave3D(font: Font, text: string, position: Vector3, fontSize, fontSpacing, lineSpacing: float32, backface: bool, config: ptr WaveTextConfig, time: float32, tint: Color) =
  var length = TextLength(text)          # Total length in bytes of the text, scanned by codepoints in loop

  var textOffsetY = 0.0'f32               # Offset between lines (on line break '\n')
  var textOffsetX = 0.0'f32               # Offset X to next character to draw

  var scale = fontSize / font.baseSize.float32

  var wave = false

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

    if codepoint == '\n'.ord:
      # NOTE: Fixed line spacing of 1.5 line-height
      # TODO: Support custom line spacing defined by user
      textOffsetY += scale + lineSpacing / font.baseSize.float32 * scale
      textOffsetX = 0.0'f32
      k = 0
    elif codepoint == '~'.ord:
      if i + 1 < length and GetCodepoint(text[i + 1 .. ^1], codepointByteCount) == '~'.ord:
        codepointByteCount += 1
        wave = not wave
    else:
      if (codepoint != ' '.ord) and (codepoint != '\t'.ord):
        var pos = position
        if wave: # Apply the wave effect
          pos.x += sin(time * config.waveSpeed.x - k.float32 * config.waveOffset.x) * config.waveRange.x
          pos.y += sin(time * config.waveSpeed.y - k.float32 * config.waveOffset.y) * config.waveRange.y
          pos.z += sin(time * config.waveSpeed.z - k.float32 * config.waveOffset.z) * config.waveRange.z

        DrawTextCodepoint3D(font, codepoint, vec3(pos.x + textOffsetX, pos.y, pos.z + textOffsetY), fontSize, backface, tint)

      if font.glyphs[index].advanceX == 0: textOffsetX += (font.glyphs[index].internalRec.width + fontSpacing) / font.baseSize.float32 * scale
      else: textOffsetX += (font.glyphs[index].advanceX.float32 + fontSpacing) / font.baseSize.float32 * scale

    i += codepointByteCount   # Move text bytes counter to next codepoint
    k += 1

# Measure a text in 3D ignoring the `~~` chars.
proc MeasureTextWave3D(font: Font, text: string, fontSize, fontSpacing, lineSpacing: float32): Vector3 =
  var len = TextLength(text)
  var tempLen = 0                # Used to count longer text line num chars
  var lenCounter = 0

  var tempTextWidth = 0.0'f32     # Used to count longer text line width

  var scale = fontSize / font.baseSize.float32
  var textHeight = scale
  var textWidth = 0.0'f32

  var letter = 0                 # Current character
  var index = 0                  # Index position in sprite font

  var i = 0
  while i < len:
    lenCounter += 1

    var next = 0
    letter = GetCodepoint(text[i .. ^1], next)
    index = GetGlyphIndex(font, letter)

    # NOTE: normally we exit the decoding sequence as soon as a bad byte is found (and return 0x3f)
    # but we need to draw all of the bad bytes using the '?' symbol so to not skip any we set next = 1
    if letter == 0x3f: next = 1
    i += next - 1

    if letter != '\n'.ord:
      if letter == '~'.ord and i + 1 < len and GetCodepoint(text[i + 1 .. ^1], next) == '~'.ord:
        i += 1
      else:
        if font.glyphs[index].advanceX != 0: textWidth += (font.glyphs[index].advanceX.float32 + fontSpacing) / font.baseSize.float32 * scale
        else: textWidth += (font.glyphs[index].internalRec.width + font.glyphs[index].offsetX.float32) / font.baseSize.float32 * scale
    else:
      if tempTextWidth < textWidth: tempTextWidth = textWidth
      lenCounter = 0
      textWidth = 0.0'f32
      textHeight += scale + lineSpacing / font.baseSize.float32 * scale

    if tempLen < lenCounter: tempLen = lenCounter

    i += 1

  if tempTextWidth < textWidth: tempTextWidth = textWidth

  var vec = Vector3()
  vec.x = tempTextWidth + ((tempLen - 1).float32 * fontSpacing / font.baseSize.float32 * scale) # Adds chars spacing to measure
  vec.y = 0.25'f32
  vec.z = textHeight

  vec

# Generates a nice color with a random hue
proc GenerateRandomColor(s, v: float32): Color =
  const Phi = 0.618033988749895'f32 # Golden ratio conjugate
  var h = GetRandomValue(0, 360).float32
  h = (h + h * Phi) mod 360.0'f32
  ColorFromHSV(h, s, v)

rayndlMain: run()
