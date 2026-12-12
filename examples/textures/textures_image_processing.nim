#[/*******************************************************************************************
*
*   raylib [textures] example - Image processing
*
*   NOTE: Images are loaded in CPU memory (RAM); textures are loaded in GPU memory (VRAM)
*
*   Example originally created with raylib 1.4, last time updated with raylib 3.5
*
*   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
*   BSD-like license that allows static linking with closed source software
*
*   Copyright (c) 2016-2024 Ramon Santamaria (@raysan5)
*
********************************************************************************************/]#

import rayndl

const NUM_PROCESSES = 9

type ImageProcess = enum
  NONE = 0,
  COLOR_GRAYSCALE,
  COLOR_TINT,
  COLOR_INVERT,
  COLOR_CONTRAST,
  COLOR_BRIGHTNESS,
  GAUSSIAN_BLUR,
  FLIP_VERTICAL,
  FLIP_HORIZONTAL

const processText = [
  "NO PROCESSING",
  "COLOR GRAYSCALE",
  "COLOR TINT",
  "COLOR INVERT",
  "COLOR CONTRAST",
  "COLOR BRIGHTNESS",
  "GAUSSIAN BLUR",
  "FLIP VERTICAL",
  "FLIP HORIZONTAL"
]

#------------------------------------------------------------------------------------
# Program main entry point
#------------------------------------------------------------------------------------
proc run() =
  # Initialization
  #--------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  InitWindow(screenWidth, screenHeight, "raylib [textures] example - image processing")

  # NOTE: Textures MUST be loaded after Window initialization (OpenGL context is required)

  var imOrigin = LoadImage("resources/parrots.png")   # Loaded in CPU memory (RAM)
  ImageFormat(imOrigin, PIXELFORMAT_UNCOMPRESSED_R8G8B8A8.ord)         # Format image to RGBA 32bit (required for texture update) <-- ISSUE
  var texture = LoadTextureFromImage(imOrigin)    # Image converted to texture, GPU memory (VRAM)

  var imCopy = ImageCopy(imOrigin)

  var currentProcess = NONE
  var textureReload = false

  var toggleRecs: array[NUM_PROCESSES, Rectangle]
  var mouseHoverRec = -1

  for i in 0 ..< NUM_PROCESSES: toggleRecs[i] = rect(40.0'f32, float32(50 + 32 * i), 150.0'f32, 30.0'f32)

  SetTargetFPS(60)
  #---------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():    # Detect window close button or ESC key
    # Update
    #----------------------------------------------------------------------------------

    # Mouse toggle group logic
    for i in 0 ..< NUM_PROCESSES:
      if CheckCollisionPointRec(GetMousePosition(), toggleRecs[i]):
        mouseHoverRec = i

        if IsMouseButtonReleased(MOUSE_BUTTON_LEFT):
          currentProcess = ImageProcess(i)
          textureReload = true
        break
      else:
        mouseHoverRec = -1

    # Keyboard toggle group logic
    if IsKeyPressed(KEY_DOWN):
      currentProcess = ImageProcess(currentProcess.ord + 1)
      if currentProcess.ord > (NUM_PROCESSES - 1): currentProcess = ImageProcess(0)
      textureReload = true
    elif IsKeyPressed(KEY_UP):
      currentProcess = ImageProcess(currentProcess.ord - 1)
      if currentProcess.ord < 0: currentProcess = ImageProcess(7)
      textureReload = true

    # Reload texture when required
    if textureReload:
      UnloadImage(imCopy)                # Unload image-copy data
      imCopy = ImageCopy(imOrigin)     # Restore image-copy from image-origin

      # NOTE: Image processing is a costly CPU process to be done every frame,
      # If image processing is required in a frame-basis, it should be done
      # with a texture and by shaders
      case currentProcess
      of COLOR_GRAYSCALE: ImageColorGrayscale(imCopy)
      of COLOR_TINT: ImageColorTint(imCopy, GREEN)
      of COLOR_INVERT: ImageColorInvert(imCopy)
      of COLOR_CONTRAST: ImageColorContrast(imCopy, -40)
      of COLOR_BRIGHTNESS: ImageColorBrightness(imCopy, -80)
      of GAUSSIAN_BLUR: ImageBlurGaussian(imCopy, 10)
      of FLIP_VERTICAL: ImageFlipVertical(imCopy)
      of FLIP_HORIZONTAL: ImageFlipHorizontal(imCopy)
      else: discard

      var pixels = LoadImageColors(imCopy)    # Load pixel data from image (RGBA 32bit)
      UpdateTexture(texture, addr pixels[0])             # Update texture with new image data
      UnloadImageColors(pixels)                  # Unload pixels data from RAM

      textureReload = false
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    DrawText("IMAGE PROCESSING:", 40, 30, 10, DARKGRAY)

    # Draw rectangles
    for i in 0 ..< NUM_PROCESSES:
      DrawRectangleRec(toggleRecs[i], if (i == currentProcess.ord) or (i == mouseHoverRec): SKYBLUE else: LIGHTGRAY)
      DrawRectangleLines(int(toggleRecs[i].x), int(toggleRecs[i].y), int(toggleRecs[i].width), int(toggleRecs[i].height), if (i == currentProcess.ord) or (i == mouseHoverRec): BLUE else: GRAY)
      DrawText(processText[i], int(toggleRecs[i].x + toggleRecs[i].width / 2 - float32(MeasureText(processText[i], 10) div 2)), int(toggleRecs[i].y) + 11, 10, if (i == currentProcess.ord) or (i == mouseHoverRec): DARKBLUE else: DARKGRAY)

    DrawTexture(texture, screenWidth - texture.width - 60, screenHeight div 2 - texture.height div 2, WHITE)
    DrawRectangleLines(screenWidth - texture.width - 60, screenHeight div 2 - texture.height div 2, texture.width, texture.height, BLACK)

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  UnloadTexture(texture)       # Unload texture from VRAM
  UnloadImage(imOrigin)        # Unload image-origin from RAM
  UnloadImage(imCopy)          # Unload image-copy from RAM

  CloseWindow()                # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
