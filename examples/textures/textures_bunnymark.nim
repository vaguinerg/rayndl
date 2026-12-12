#[/*******************************************************************************************
*
*   raylib [textures] example - Bunnymark
*
*   Example originally created with raylib 1.6, last time updated with raylib 2.5
*
*   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
*   BSD-like license that allows static linking with closed source software
*
*   Copyright (c) 2014-2024 Ramon Santamaria (@raysan5)
*
********************************************************************************************/]#

import rayndl

const MAX_BUNNIES = 50000    # 50K bunnies limit

# This is the maximum amount of elements (quads) per batch
# NOTE: This value is defined in [rlgl] module and can be changed there
const MAX_BATCH_ELEMENTS = 8192

type Bunny = object
  position: Vector2
  speed: Vector2
  color: Color

#------------------------------------------------------------------------------------
# Program main entry point
#------------------------------------------------------------------------------------
proc run() =
  # Initialization
  #--------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  InitWindow(screenWidth, screenHeight, "raylib [textures] example - bunnymark")

  # Load bunny texture
  var texBunny = LoadTexture("resources/wabbit_alpha.png")

  var bunnies = newSeq[Bunny](MAX_BUNNIES)    # Bunnies array

  var bunniesCount = 0           # Bunnies counter

  SetTargetFPS(60)               # Set our game to run at 60 frames-per-second
  #--------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():    # Detect window close button or ESC key
    # Update
    #----------------------------------------------------------------------------------
    if IsMouseButtonDown(MOUSE_BUTTON_LEFT):
      # Create more bunnies
      for i in 0 ..< 100:
        if bunniesCount < MAX_BUNNIES:
          bunnies[bunniesCount].position = GetMousePosition()
          bunnies[bunniesCount].speed.x = float32(GetRandomValue(-250, 250)) / 60.0'f32
          bunnies[bunniesCount].speed.y = float32(GetRandomValue(-250, 250)) / 60.0'f32
          bunnies[bunniesCount].color = color(GetRandomValue(50, 240),
                                              GetRandomValue(80, 240),
                                              GetRandomValue(100, 240), 255)
          inc bunniesCount

    # Update bunnies
    for i in 0 ..< bunniesCount:
      bunnies[i].position.x += bunnies[i].speed.x
      bunnies[i].position.y += bunnies[i].speed.y

      if ((bunnies[i].position.x + float32(texBunny.width div 2)) > float32(GetScreenWidth())) or
          ((bunnies[i].position.x + float32(texBunny.width div 2)) < 0):
        bunnies[i].speed.x *= -1
      if ((bunnies[i].position.y + float32(texBunny.height div 2)) > float32(GetScreenHeight())) or
          ((bunnies[i].position.y + float32(texBunny.height div 2) - 40) < 0):
        bunnies[i].speed.y *= -1
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    for i in 0 ..< bunniesCount:
      # NOTE: When internal batch buffer limit is reached (MAX_BATCH_ELEMENTS),
      # a draw call is launched and buffer starts being filled again;
      # before issuing a draw call, updated vertex data from internal CPU buffer is send to GPU...
      # Process of sending data is costly and it could happen that GPU data has not been completely
      # processed for drawing while new data is tried to be sent (updating current in-use buffers)
      # it could generates a stall and consequently a frame drop, limiting the number of drawn bunnies
      DrawTexture(texBunny, int(bunnies[i].position.x), int(bunnies[i].position.y), bunnies[i].color)

    DrawRectangle(0, 0, screenWidth, 40, BLACK)
    DrawText(TextFormat("bunnies: %i", bunniesCount), 120, 10, 20, GREEN)
    DrawText(TextFormat("batched draw calls: %i", 1 + bunniesCount div MAX_BATCH_ELEMENTS), 320, 10, 20, MAROON)

    DrawFPS(10, 10)

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  # Unload bunnies data array (seq is freed automatically)

  UnloadTexture(texBunny)    # Unload bunny texture

  CloseWindow()              # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
