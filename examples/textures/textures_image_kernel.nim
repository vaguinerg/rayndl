#[/*******************************************************************************************
*
*   raylib [textures] example - Image loading and texture creation
*
*   NOTE: Images are loaded in CPU memory (RAM); textures are loaded in GPU memory (VRAM)
*
*   Example originally created with raylib 1.3, last time updated with raylib 1.3
*
*   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
*   BSD-like license that allows static linking with closed source software
*
*   Copyright (c) 2015-2024 Karim Salem (@kimo-s)
*
********************************************************************************************/]#

import rayndl

#------------------------------------------------------------------------------------
# Program main entry point
#------------------------------------------------------------------------------------
proc NormalizeKernel(kernel: var openArray[float32], size: int) =
  var sum = 0.0'f32
  for i in 0 ..< size: sum += kernel[i]

  if sum != 0.0'f32:
    for i in 0 ..< size: kernel[i] /= sum

proc run() =
  # Initialization
  #--------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  InitWindow(screenWidth, screenHeight, "raylib [textures] example - image convolution")

  var image = LoadImage("resources/cat.png")     # Loaded in CPU memory (RAM)

  var gaussiankernel = [
    1.0'f32, 2.0'f32, 1.0'f32,
    2.0'f32, 4.0'f32, 2.0'f32,
    1.0'f32, 2.0'f32, 1.0'f32]

  var sobelkernel = [
    1.0'f32, 0.0'f32, -1.0'f32,
    2.0'f32, 0.0'f32, -2.0'f32,
    1.0'f32, 0.0'f32, -1.0'f32]

  var sharpenkernel = [
    0.0'f32, -1.0'f32, 0.0'f32,
   -1.0'f32, 5.0'f32, -1.0'f32,
    0.0'f32, -1.0'f32, 0.0'f32]

  NormalizeKernel(gaussiankernel, 9)
  NormalizeKernel(sharpenkernel, 9)
  NormalizeKernel(sobelkernel, 9)

  var catSharpend = ImageCopy(image)
  ImageKernelConvolution(catSharpend, sharpenkernel, 9)

  var catSobel = ImageCopy(image)
  ImageKernelConvolution(catSobel, sobelkernel, 9)

  var catGaussian = ImageCopy(image)

  for i in 0 ..< 6:
    ImageKernelConvolution(catGaussian, gaussiankernel, 9)

  ImageCrop(image, rect(0, 0, 200, 450))
  ImageCrop(catGaussian, rect(0, 0, 200, 450))
  ImageCrop(catSobel, rect(0, 0, 200, 450))
  ImageCrop(catSharpend, rect(0, 0, 200, 450))

  # Images converted to texture, GPU memory (VRAM)
  var texture = LoadTextureFromImage(image)
  var catSharpendTexture = LoadTextureFromImage(catSharpend)
  var catSobelTexture = LoadTextureFromImage(catSobel)
  var catGaussianTexture = LoadTextureFromImage(catGaussian)

  # Once images have been converted to texture and uploaded to VRAM,
  # they can be unloaded from RAM
  UnloadImage(image)
  UnloadImage(catGaussian)
  UnloadImage(catSobel)
  UnloadImage(catSharpend)

  SetTargetFPS(60)     # Set our game to run at 60 frames-per-second
  #---------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():    # Detect window close button or ESC key
    # Update
    #----------------------------------------------------------------------------------
    # TODO: Update your variables here
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    DrawTexture(catSharpendTexture, 0, 0, WHITE)
    DrawTexture(catSobelTexture, 200, 0, WHITE)
    DrawTexture(catGaussianTexture, 400, 0, WHITE)
    DrawTexture(texture, 600, 0, WHITE)

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  UnloadTexture(texture)
  UnloadTexture(catGaussianTexture)
  UnloadTexture(catSobelTexture)
  UnloadTexture(catSharpendTexture)

  CloseWindow()                # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
