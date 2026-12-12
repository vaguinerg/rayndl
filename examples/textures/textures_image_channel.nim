#[/*******************************************************************************************
*
*   raylib [textures] example - Retrive image channel (mask)
*
*   NOTE: Images are loaded in CPU memory (RAM); textures are loaded in GPU memory (VRAM)
*
*   Example originally created with raylib 5.1-dev, last time updated with raylib 5.1-dev
*
*   Example contributed by Bruno Cabral (github.com/brccabral) and reviewed by Ramon Santamaria (@raysan5)
*
*   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
*   BSD-like license that allows static linking with closed source software
*
*   Copyright (c) 2024-2024 Bruno Cabral (github.com/brccabral) and Ramon Santamaria (@raysan5)
*
********************************************************************************************/]#

import rayndl

#------------------------------------------------------------------------------------
# Program main entry point
#------------------------------------------------------------------------------------
proc run() =
  # Initialization
  #--------------------------------------------------------------------------------------

  const screenWidth = 800
  const screenHeight = 450

  InitWindow(screenWidth, screenHeight, "raylib [textures] example - extract channel from image")

  var fudesumiImage = LoadImage("resources/fudesumi.png")

  var imageAlpha = ImageFromChannel(fudesumiImage, 3)
  ImageAlphaMask(imageAlpha, imageAlpha)

  var imageRed = ImageFromChannel(fudesumiImage, 0)
  ImageAlphaMask(imageRed, imageAlpha)

  var imageGreen = ImageFromChannel(fudesumiImage, 1)
  ImageAlphaMask(imageGreen, imageAlpha)

  var imageBlue = ImageFromChannel(fudesumiImage, 2)
  ImageAlphaMask(imageBlue, imageAlpha)

  var backgroundImage = GenImageChecked(screenWidth, screenHeight, screenWidth div 20, screenHeight div 20, ORANGE, YELLOW)

  var fudesumiTexture = LoadTextureFromImage(fudesumiImage)
  var textureAlpha = LoadTextureFromImage(imageAlpha)
  var textureRed = LoadTextureFromImage(imageRed)
  var textureGreen = LoadTextureFromImage(imageGreen)
  var textureBlue = LoadTextureFromImage(imageBlue)
  var backgroundTexture = LoadTextureFromImage(backgroundImage)

  # NOTE: In rayndl, UnloadImage also clears width/height, so the
  # rectangles below are computed before unloading the images
  var fudesumiRec = rect(0, 0, float32(fudesumiImage.width), float32(fudesumiImage.height))

  var fudesumiPos = rect(50, 10, float32(fudesumiImage.width) * 0.8'f32, float32(fudesumiImage.height) * 0.8'f32)
  var redPos = rect(410, 10, fudesumiPos.width / 2, fudesumiPos.height / 2)
  var greenPos = rect(600, 10, fudesumiPos.width / 2, fudesumiPos.height / 2)
  var bluePos = rect(410, 230, fudesumiPos.width / 2, fudesumiPos.height / 2)
  var alphaPos = rect(600, 230, fudesumiPos.width / 2, fudesumiPos.height / 2)

  UnloadImage(fudesumiImage)
  UnloadImage(imageAlpha)
  UnloadImage(imageRed)
  UnloadImage(imageGreen)
  UnloadImage(imageBlue)
  UnloadImage(backgroundImage)

  SetTargetFPS(60)               # Set our game to run at 60 frames-per-second

  #--------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():    # Detect window close button or ESC key
    # Draw
    #----------------------------------------------------------------------------------
    BeginDrawing()

    DrawTexture(backgroundTexture, 0, 0, WHITE)
    DrawTexturePro(fudesumiTexture, fudesumiRec, fudesumiPos, vec2(0, 0), 0, WHITE)

    DrawTexturePro(textureRed, fudesumiRec, redPos, vec2(0, 0), 0, RED)
    DrawTexturePro(textureGreen, fudesumiRec, greenPos, vec2(0, 0), 0, GREEN)
    DrawTexturePro(textureBlue, fudesumiRec, bluePos, vec2(0, 0), 0, BLUE)
    DrawTexturePro(textureAlpha, fudesumiRec, alphaPos, vec2(0, 0), 0, WHITE)

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  UnloadTexture(backgroundTexture)
  UnloadTexture(fudesumiTexture)
  UnloadTexture(textureRed)
  UnloadTexture(textureGreen)
  UnloadTexture(textureBlue)
  UnloadTexture(textureAlpha)
  CloseWindow()        # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
