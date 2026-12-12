#[/*******************************************************************************************
*
*   raylib [textures] example - Fog of war
*
*   Example originally created with raylib 4.2, last time updated with raylib 4.2
*
*   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
*   BSD-like license that allows static linking with closed source software
*
*   Copyright (c) 2018-2024 Ramon Santamaria (@raysan5)
*
********************************************************************************************/]#

import rayndl

const MAP_TILE_SIZE = 32         # Tiles size 32x32 pixels
const PLAYER_SIZE = 16         # Player size
const PLAYER_TILE_VISIBILITY = 2   # Player can see 2 tiles around its position

# Map data type
type Map = object
  tilesX: int            # Number of tiles in X axis
  tilesY: int            # Number of tiles in Y axis
  tileIds: seq[uint8]    # Tile ids (tilesX*tilesY), defines type of tile to draw
  tileFog: seq[uint8]    # Tile fog state (tilesX*tilesY), defines if a tile has fog or half-fog

#------------------------------------------------------------------------------------
# Program main entry point
#------------------------------------------------------------------------------------
proc run() =
  # Initialization
  #--------------------------------------------------------------------------------------
  var screenWidth = 800
  var screenHeight = 450

  InitWindow(screenWidth, screenHeight, "raylib [textures] example - fog of war")

  var map: Map
  map.tilesX = 25
  map.tilesY = 15

  # NOTE: We can have up to 256 values for tile ids and for tile fog state,
  # probably we don't need that many values for fog state, it can be optimized
  # to use only 2 bits per fog state (reducing size by 4) but logic will be a bit more complex
  map.tileIds = newSeq[uint8](map.tilesX * map.tilesY)
  map.tileFog = newSeq[uint8](map.tilesX * map.tilesY)

  # Load map tiles (generating 2 random tile ids for testing)
  # NOTE: Map tile ids should be probably loaded from an external map file
  for i in 0 ..< map.tilesY * map.tilesX: map.tileIds[i] = uint8(GetRandomValue(0, 1))

  # Player position on the screen (pixel coordinates, not tile coordinates)
  var playerPosition = vec2(180, 130)
  var playerTileX = 0
  var playerTileY = 0

  # Render texture to render fog of war
  # NOTE: To get an automatic smooth-fog effect we use a render texture to render fog
  # at a smaller size (one pixel per tile) and scale it on drawing with bilinear filtering
  var fogOfWar = LoadRenderTexture(map.tilesX, map.tilesY)
  SetTextureFilter(fogOfWar.texture, TEXTURE_FILTER_BILINEAR)

  SetTargetFPS(60)               # Set our game to run at 60 frames-per-second
  #--------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():    # Detect window close button or ESC key
    # Update
    #----------------------------------------------------------------------------------
    # Move player around
    if IsKeyDown(KEY_RIGHT): playerPosition.x += 5
    if IsKeyDown(KEY_LEFT): playerPosition.x -= 5
    if IsKeyDown(KEY_DOWN): playerPosition.y += 5
    if IsKeyDown(KEY_UP): playerPosition.y -= 5

    # Check player position to avoid moving outside tilemap limits
    if playerPosition.x < 0: playerPosition.x = 0
    elif (playerPosition.x + float32(PLAYER_SIZE)) > float32(map.tilesX * MAP_TILE_SIZE):
      playerPosition.x = float32(map.tilesX * MAP_TILE_SIZE - PLAYER_SIZE)
    if playerPosition.y < 0: playerPosition.y = 0
    elif (playerPosition.y + float32(PLAYER_SIZE)) > float32(map.tilesY * MAP_TILE_SIZE):
      playerPosition.y = float32(map.tilesY * MAP_TILE_SIZE - PLAYER_SIZE)

    # Previous visited tiles are set to partial fog
    for i in 0 ..< map.tilesX * map.tilesY:
      if map.tileFog[i] == 1: map.tileFog[i] = 2

    # Get current tile position from player pixel position
    playerTileX = int((playerPosition.x + float32(MAP_TILE_SIZE div 2)) / float32(MAP_TILE_SIZE))
    playerTileY = int((playerPosition.y + float32(MAP_TILE_SIZE div 2)) / float32(MAP_TILE_SIZE))

    # Check visibility and update fog
    # NOTE: We check tilemap limits to avoid processing tiles out-of-array-bounds (it could crash program)
    for y in (playerTileY - PLAYER_TILE_VISIBILITY) ..< (playerTileY + PLAYER_TILE_VISIBILITY):
      for x in (playerTileX - PLAYER_TILE_VISIBILITY) ..< (playerTileX + PLAYER_TILE_VISIBILITY):
        if (x >= 0) and (x < map.tilesX) and (y >= 0) and (y < map.tilesY):
          map.tileFog[y * map.tilesX + x] = 1
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    # Draw fog of war to a small render texture for automatic smoothing on scaling
    BeginTextureMode(fogOfWar)
    ClearBackground(BLANK)
    for y in 0 ..< map.tilesY:
      for x in 0 ..< map.tilesX:
        if map.tileFog[y * map.tilesX + x] == 0: DrawRectangle(x, y, 1, 1, BLACK)
        elif map.tileFog[y * map.tilesX + x] == 2: DrawRectangle(x, y, 1, 1, Fade(BLACK, 0.8'f32))
    EndTextureMode()

    BeginDrawing()

    ClearBackground(RAYWHITE)

    for y in 0 ..< map.tilesY:
      for x in 0 ..< map.tilesX:
        # Draw tiles from id (and tile borders)
        DrawRectangle(x * MAP_TILE_SIZE, y * MAP_TILE_SIZE, MAP_TILE_SIZE, MAP_TILE_SIZE,
                      if map.tileIds[y * map.tilesX + x] == 0: BLUE else: Fade(BLUE, 0.9'f32))
        DrawRectangleLines(x * MAP_TILE_SIZE, y * MAP_TILE_SIZE, MAP_TILE_SIZE, MAP_TILE_SIZE, Fade(DARKBLUE, 0.5'f32))

    # Draw player
    DrawRectangleV(playerPosition, vec2(float32(PLAYER_SIZE), float32(PLAYER_SIZE)), RED)

    # Draw fog of war (scaled to full map, bilinear filtering)
    DrawTexturePro(fogOfWar.texture, rect(0, 0, float32(fogOfWar.texture.width), float32(-fogOfWar.texture.height)),
                   rect(0, 0, float32(map.tilesX * MAP_TILE_SIZE), float32(map.tilesY * MAP_TILE_SIZE)),
                   vec2(0, 0), 0.0'f32, WHITE)

    # Draw player current tile
    DrawText(TextFormat("Current tile: [%i,%i]", playerTileX, playerTileY), 10, 10, 20, RAYWHITE)
    DrawText("ARROW KEYS to move", 10, screenHeight - 25, 20, RAYWHITE)

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  # Free allocated map tile ids / tile fog state (seqs are freed automatically)

  UnloadRenderTexture(fogOfWar)  # Unload render texture

  CloseWindow()          # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
