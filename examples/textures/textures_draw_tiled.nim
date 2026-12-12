#[/*******************************************************************************************
*
*   raylib [textures] example - Draw part of the texture tiled
*
*   Example originally created with raylib 3.0, last time updated with raylib 4.2
*
*   Example contributed by Vlad Adrian (@demizdor) and reviewed by Ramon Santamaria (@raysan5)
*
*   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
*   BSD-like license that allows static linking with closed source software
*
*   Copyright (c) 2020-2024 Vlad Adrian (@demizdor) and Ramon Santamaria (@raysan5)
*
********************************************************************************************/]#

import rayndl

const OPT_WIDTH = 220       # Max width for the options container
const MARGIN_SIZE = 8       # Size for the margins
const COLOR_SIZE = 16       # Size of the color select buttons

# Draw part of a texture (defined by a rectangle) with rotation and scale tiled into dest.
proc DrawTextureTiled(texture: Texture2D, source: Rectangle, dest: Rectangle, origin: Vector2, rotation: float32, scale: float32, tint: Color)

#------------------------------------------------------------------------------------
# Program main entry point
#------------------------------------------------------------------------------------
proc run() =
  # Initialization
  #--------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  SetConfigFlags(FLAG_WINDOW_RESIZABLE) # Make the window resizable
  InitWindow(screenWidth, screenHeight, "raylib [textures] example - Draw part of a texture tiled")

  # NOTE: Textures MUST be loaded after Window initialization (OpenGL context is required)
  var texPattern = LoadTexture("resources/patterns.png")
  SetTextureFilter(texPattern, TEXTURE_FILTER_TRILINEAR) # Makes the texture smoother when upscaled

  # Coordinates for all patterns inside the texture
  const recPattern = [
    rect(3, 3, 66, 66),
    rect(75, 3, 100, 100),
    rect(3, 75, 66, 66),
    rect(7, 156, 50, 50),
    rect(85, 106, 90, 45),
    rect(75, 154, 100, 60)
  ]

  # Setup colors
  const colors = [BLACK, MAROON, ORANGE, BLUE, PURPLE, BEIGE, LIME, RED, DARKGRAY, SKYBLUE]
  const MAX_COLORS = colors.len
  var colorRec: array[MAX_COLORS, Rectangle]

  # Calculate rectangle for each color
  var x = 0
  var y = 0
  for i in 0 ..< MAX_COLORS:
    colorRec[i].x = 2.0'f32 + float32(MARGIN_SIZE + x)
    colorRec[i].y = 22.0'f32 + 256.0'f32 + float32(MARGIN_SIZE + y)
    colorRec[i].width = float32(COLOR_SIZE) * 2.0'f32
    colorRec[i].height = float32(COLOR_SIZE)

    if i == (MAX_COLORS div 2 - 1):
      x = 0
      y += COLOR_SIZE + MARGIN_SIZE
    else:
      x += (COLOR_SIZE * 2 + MARGIN_SIZE)

  var activePattern = 0
  var activeCol = 0
  var scale = 1.0'f32
  var rotation = 0.0'f32

  SetTargetFPS(60)
  #---------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():    # Detect window close button or ESC key
    # Update
    #----------------------------------------------------------------------------------
    # Handle mouse
    if IsMouseButtonPressed(MOUSE_BUTTON_LEFT):
      let mouse = GetMousePosition()

      # Check which pattern was clicked and set it as the active pattern
      for i in 0 ..< recPattern.len:
        if CheckCollisionPointRec(mouse, rect(float32(2 + MARGIN_SIZE) + recPattern[i].x, float32(40 + MARGIN_SIZE) + recPattern[i].y, recPattern[i].width, recPattern[i].height)):
          activePattern = i
          break

      # Check to see which color was clicked and set it as the active color
      for i in 0 ..< MAX_COLORS:
        if CheckCollisionPointRec(mouse, colorRec[i]):
          activeCol = i
          break

    # Handle keys

    # Change scale
    if IsKeyPressed(KEY_UP): scale += 0.25'f32
    if IsKeyPressed(KEY_DOWN): scale -= 0.25'f32
    if scale > 10.0'f32: scale = 10.0'f32
    elif scale <= 0.0'f32: scale = 0.25'f32

    # Change rotation
    if IsKeyPressed(KEY_LEFT): rotation -= 25.0'f32
    if IsKeyPressed(KEY_RIGHT): rotation += 25.0'f32

    # Reset
    if IsKeyPressed(KEY_SPACE): rotation = 0.0'f32; scale = 1.0'f32
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    BeginDrawing()
    ClearBackground(RAYWHITE)

    # Draw the tiled area
    DrawTextureTiled(texPattern, recPattern[activePattern], rect(float32(OPT_WIDTH + MARGIN_SIZE), float32(MARGIN_SIZE), float32(GetScreenWidth() - OPT_WIDTH) - 2.0'f32 * float32(MARGIN_SIZE), float32(GetScreenHeight()) - 2.0'f32 * float32(MARGIN_SIZE)),
        vec2(0.0'f32, 0.0'f32), rotation, scale, colors[activeCol])

    # Draw options
    DrawRectangle(MARGIN_SIZE, MARGIN_SIZE, OPT_WIDTH - MARGIN_SIZE, GetScreenHeight() - 2 * MARGIN_SIZE, ColorAlpha(LIGHTGRAY, 0.5'f32))

    DrawText("Select Pattern", 2 + MARGIN_SIZE, 30 + MARGIN_SIZE, 10, BLACK)
    DrawTexture(texPattern, 2 + MARGIN_SIZE, 40 + MARGIN_SIZE, BLACK)
    DrawRectangle(2 + MARGIN_SIZE + int(recPattern[activePattern].x), 40 + MARGIN_SIZE + int(recPattern[activePattern].y), int(recPattern[activePattern].width), int(recPattern[activePattern].height), ColorAlpha(DARKBLUE, 0.3'f32))

    DrawText("Select Color", 2 + MARGIN_SIZE, 10 + 256 + MARGIN_SIZE, 10, BLACK)
    for i in 0 ..< MAX_COLORS:
      DrawRectangleRec(colorRec[i], colors[i])
      if activeCol == i: DrawRectangleLinesEx(colorRec[i], 3, ColorAlpha(WHITE, 0.5'f32))

    DrawText("Scale (UP/DOWN to change)", 2 + MARGIN_SIZE, 80 + 256 + MARGIN_SIZE, 10, BLACK)
    DrawText(TextFormat("%.2fx", scale), 2 + MARGIN_SIZE, 92 + 256 + MARGIN_SIZE, 20, BLACK)

    DrawText("Rotation (LEFT/RIGHT to change)", 2 + MARGIN_SIZE, 122 + 256 + MARGIN_SIZE, 10, BLACK)
    DrawText(TextFormat("%.0f degrees", rotation), 2 + MARGIN_SIZE, 134 + 256 + MARGIN_SIZE, 20, BLACK)

    DrawText("Press [SPACE] to reset", 2 + MARGIN_SIZE, 164 + 256 + MARGIN_SIZE, 10, DARKBLUE)

    # Draw FPS
    DrawText(TextFormat("%i FPS", GetFPS()), 2 + MARGIN_SIZE, 2 + MARGIN_SIZE, 20, BLACK)
    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  UnloadTexture(texPattern)        # Unload texture

  CloseWindow()              # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

# Draw part of a texture (defined by a rectangle) with rotation and scale tiled into dest.
proc DrawTextureTiled(texture: Texture2D, source: Rectangle, dest: Rectangle, origin: Vector2, rotation: float32, scale: float32, tint: Color) =
  if (texture.id <= 0) or (scale <= 0.0'f32): return  # Wanna see a infinite loop?!...just delete this line!
  if (source.width == 0) or (source.height == 0): return

  let tileWidth = int(source.width * scale)
  let tileHeight = int(source.height * scale)
  if (dest.width < float32(tileWidth)) and (dest.height < float32(tileHeight)):
    # Can fit only one tile
    DrawTexturePro(texture, rect(source.x, source.y, (dest.width / float32(tileWidth)) * source.width, (dest.height / float32(tileHeight)) * source.height),
                rect(dest.x, dest.y, dest.width, dest.height), origin, rotation, tint)
  elif dest.width <= float32(tileWidth):
    # Tiled vertically (one column)
    var dy = 0
    while float32(dy + tileHeight) < dest.height:
      DrawTexturePro(texture, rect(source.x, source.y, (dest.width / float32(tileWidth)) * source.width, source.height), rect(dest.x, dest.y + float32(dy), dest.width, float32(tileHeight)), origin, rotation, tint)
      dy += tileHeight

    # Fit last tile
    if float32(dy) < dest.height:
      DrawTexturePro(texture, rect(source.x, source.y, (dest.width / float32(tileWidth)) * source.width, ((dest.height - float32(dy)) / float32(tileHeight)) * source.height),
                    rect(dest.x, dest.y + float32(dy), dest.width, dest.height - float32(dy)), origin, rotation, tint)
  elif dest.height <= float32(tileHeight):
    # Tiled horizontally (one row)
    var dx = 0
    while float32(dx + tileWidth) < dest.width:
      DrawTexturePro(texture, rect(source.x, source.y, source.width, (dest.height / float32(tileHeight)) * source.height), rect(dest.x + float32(dx), dest.y, float32(tileWidth), dest.height), origin, rotation, tint)
      dx += tileWidth

    # Fit last tile
    if float32(dx) < dest.width:
      DrawTexturePro(texture, rect(source.x, source.y, ((dest.width - float32(dx)) / float32(tileWidth)) * source.width, (dest.height / float32(tileHeight)) * source.height),
                    rect(dest.x + float32(dx), dest.y, dest.width - float32(dx), dest.height), origin, rotation, tint)
  else:
    # Tiled both horizontally and vertically (rows and columns)
    var dx = 0
    while float32(dx + tileWidth) < dest.width:
      var dy = 0
      while float32(dy + tileHeight) < dest.height:
        DrawTexturePro(texture, source, rect(dest.x + float32(dx), dest.y + float32(dy), float32(tileWidth), float32(tileHeight)), origin, rotation, tint)
        dy += tileHeight

      if float32(dy) < dest.height:
        DrawTexturePro(texture, rect(source.x, source.y, source.width, ((dest.height - float32(dy)) / float32(tileHeight)) * source.height),
            rect(dest.x + float32(dx), dest.y + float32(dy), float32(tileWidth), dest.height - float32(dy)), origin, rotation, tint)
      dx += tileWidth

    # Fit last column of tiles
    if float32(dx) < dest.width:
      var dy = 0
      while float32(dy + tileHeight) < dest.height:
        DrawTexturePro(texture, rect(source.x, source.y, ((dest.width - float32(dx)) / float32(tileWidth)) * source.width, source.height),
                    rect(dest.x + float32(dx), dest.y + float32(dy), dest.width - float32(dx), float32(tileHeight)), origin, rotation, tint)
        dy += tileHeight

      # Draw final tile in the bottom right corner
      if float32(dy) < dest.height:
        DrawTexturePro(texture, rect(source.x, source.y, ((dest.width - float32(dx)) / float32(tileWidth)) * source.width, ((dest.height - float32(dy)) / float32(tileHeight)) * source.height),
            rect(dest.x + float32(dx), dest.y + float32(dy), dest.width - float32(dx), dest.height - float32(dy)), origin, rotation, tint)

rayndlMain: run()
