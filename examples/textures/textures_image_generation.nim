#[/*******************************************************************************************
*
*   raylib [textures] example - Procedural images generation
*
*   Example originally created with raylib 1.8, last time updated with raylib 1.8
*
*   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
*   BSD-like license that allows static linking with closed source software
*
*   Copyright (c) 2O17-2024 Wilhem Barbier (@nounoursheureux) and Ramon Santamaria (@raysan5)
*
********************************************************************************************/]#

import rayndl

const NUM_TEXTURES = 9      # Currently we have 8 generation algorithms but some have multiple purposes (Linear and Square Gradients)

#------------------------------------------------------------------------------------
# Program main entry point
#------------------------------------------------------------------------------------
proc run() =
  # Initialization
  #--------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  InitWindow(screenWidth, screenHeight, "raylib [textures] example - procedural images generation")

  var verticalGradient = GenImageGradientLinear(screenWidth, screenHeight, 0, RED, BLUE)
  var horizontalGradient = GenImageGradientLinear(screenWidth, screenHeight, 90, RED, BLUE)
  var diagonalGradient = GenImageGradientLinear(screenWidth, screenHeight, 45, RED, BLUE)
  var radialGradient = GenImageGradientRadial(screenWidth, screenHeight, 0.0'f32, WHITE, BLACK)
  var squareGradient = GenImageGradientSquare(screenWidth, screenHeight, 0.0'f32, WHITE, BLACK)
  var checked = GenImageChecked(screenWidth, screenHeight, 32, 32, RED, BLUE)
  var whiteNoise = GenImageWhiteNoise(screenWidth, screenHeight, 0.5'f32)
  var perlinNoise = GenImagePerlinNoise(screenWidth, screenHeight, 50, 50, 4.0'f32)
  var cellular = GenImageCellular(screenWidth, screenHeight, 32)

  var textures: array[NUM_TEXTURES, Texture2D]

  textures[0] = LoadTextureFromImage(verticalGradient)
  textures[1] = LoadTextureFromImage(horizontalGradient)
  textures[2] = LoadTextureFromImage(diagonalGradient)
  textures[3] = LoadTextureFromImage(radialGradient)
  textures[4] = LoadTextureFromImage(squareGradient)
  textures[5] = LoadTextureFromImage(checked)
  textures[6] = LoadTextureFromImage(whiteNoise)
  textures[7] = LoadTextureFromImage(perlinNoise)
  textures[8] = LoadTextureFromImage(cellular)

  # Unload image data (CPU RAM)
  UnloadImage(verticalGradient)
  UnloadImage(horizontalGradient)
  UnloadImage(diagonalGradient)
  UnloadImage(radialGradient)
  UnloadImage(squareGradient)
  UnloadImage(checked)
  UnloadImage(whiteNoise)
  UnloadImage(perlinNoise)
  UnloadImage(cellular)

  var currentTexture = 0

  SetTargetFPS(60)
  #---------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():
    # Update
    #----------------------------------------------------------------------------------
    if IsMouseButtonPressed(MOUSE_BUTTON_LEFT) or IsKeyPressed(KEY_RIGHT):
      currentTexture = (currentTexture + 1) mod NUM_TEXTURES # Cycle between the textures
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    DrawTexture(textures[currentTexture], 0, 0, WHITE)

    DrawRectangle(30, 400, 325, 30, Fade(SKYBLUE, 0.5'f32))
    DrawRectangleLines(30, 400, 325, 30, Fade(WHITE, 0.5'f32))
    DrawText("MOUSE LEFT BUTTON to CYCLE PROCEDURAL TEXTURES", 40, 410, 10, WHITE)

    case currentTexture
    of 0: DrawText("VERTICAL GRADIENT", 560, 10, 20, RAYWHITE)
    of 1: DrawText("HORIZONTAL GRADIENT", 540, 10, 20, RAYWHITE)
    of 2: DrawText("DIAGONAL GRADIENT", 540, 10, 20, RAYWHITE)
    of 3: DrawText("RADIAL GRADIENT", 580, 10, 20, LIGHTGRAY)
    of 4: DrawText("SQUARE GRADIENT", 580, 10, 20, LIGHTGRAY)
    of 5: DrawText("CHECKED", 680, 10, 20, RAYWHITE)
    of 6: DrawText("WHITE NOISE", 640, 10, 20, RED)
    of 7: DrawText("PERLIN NOISE", 640, 10, 20, RED)
    of 8: DrawText("CELLULAR", 670, 10, 20, RAYWHITE)
    else: discard

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------

  # Unload textures data (GPU VRAM)
  for i in 0 ..< NUM_TEXTURES: UnloadTexture(textures[i])

  CloseWindow()                # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
