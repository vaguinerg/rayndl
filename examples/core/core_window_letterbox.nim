# /*******************************************************************************************
# *
# *   raylib [core] example - window scale letterbox (and virtual mouse)
# *
# *   Example originally created with raylib 2.5, last time updated with raylib 4.0
# *
# *   Example contributed by Anata (@anatagawa) and reviewed by Ramon Santamaria (@raysan5)
# *
# *   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
# *   BSD-like license that allows static linking with closed source software
# *
# *   Copyright (c) 2019-2024 Anata (@anatagawa) and Ramon Santamaria (@raysan5)
# *
# ********************************************************************************************/
#
# Translated to Nim for rayndl (raylib API on SDL_GPU).

import rayndl

# MAX/MIN macros from the original map to Nim's built-in max/min.

#------------------------------------------------------------------------------------
# Program main entry point
#------------------------------------------------------------------------------------
proc run() =
  const windowWidth = 800
  const windowHeight = 450

  # Enable config flags for resizable window and vertical synchro
  SetConfigFlags(FLAG_WINDOW_RESIZABLE.ord.uint32 or FLAG_VSYNC_HINT.ord.uint32)
  InitWindow(windowWidth, windowHeight, "raylib [core] example - window scale letterbox")
  SetWindowMinSize(320, 240)

  let gameScreenWidth = 640
  let gameScreenHeight = 480

  # Render texture initialization, used to hold the rendering result so we can easily resize it
  var target = LoadRenderTexture(gameScreenWidth, gameScreenHeight)
  SetTextureFilter(target.texture, TEXTURE_FILTER_BILINEAR)  # Texture scale filter to use

  var colors: array[10, Color]
  for i in 0 ..< 10: colors[i] = color(GetRandomValue(100, 250), GetRandomValue(50, 150), GetRandomValue(10, 100), 255)

  SetTargetFPS(60)                   # Set our game to run at 60 frames-per-second
  #--------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():        # Detect window close button or ESC key
    # Update
    #----------------------------------------------------------------------------------
    # Compute required framebuffer scaling
    let scale = min(GetScreenWidth().float32 / gameScreenWidth.float32, GetScreenHeight().float32 / gameScreenHeight.float32)

    if IsKeyPressed(KEY_SPACE):
      # Recalculate random colors for the bars
      for i in 0 ..< 10: colors[i] = color(GetRandomValue(100, 250), GetRandomValue(50, 150), GetRandomValue(10, 100), 255)

    # Update virtual mouse (clamped mouse value behind game screen)
    let mouse = GetMousePosition()
    var virtualMouse = Vector2()
    virtualMouse.x = (mouse.x - (GetScreenWidth().float32 - (gameScreenWidth.float32 * scale)) * 0.5'f32) / scale
    virtualMouse.y = (mouse.y - (GetScreenHeight().float32 - (gameScreenHeight.float32 * scale)) * 0.5'f32) / scale
    virtualMouse = Vector2Clamp(virtualMouse, vec2(0, 0), vec2(gameScreenWidth.float32, gameScreenHeight.float32))

    # Apply the same transformation as the virtual mouse to the real mouse (i.e. to work with raygui)
    #SetMouseOffset(-(GetScreenWidth() - (gameScreenWidth*scale))*0.5f, -(GetScreenHeight() - (gameScreenHeight*scale))*0.5f);
    #SetMouseScale(1/scale, 1/scale);
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    # Draw everything in the render texture, note this will not be rendered on screen, yet
    BeginTextureMode(target)
    ClearBackground(RAYWHITE)  # Clear render texture background color

    for i in 0 ..< 10: DrawRectangle(0, (gameScreenHeight div 10) * i, gameScreenWidth, gameScreenHeight div 10, colors[i])

    DrawText("If executed inside a window,\nyou can resize the window,\nand see the screen scaling!", 10, 25, 20, WHITE)
    DrawText(TextFormat("Default Mouse: [%i , %i]", mouse.x.int, mouse.y.int), 350, 25, 20, GREEN)
    DrawText(TextFormat("Virtual Mouse: [%i , %i]", virtualMouse.x.int, virtualMouse.y.int), 350, 55, 20, YELLOW)
    EndTextureMode()

    BeginDrawing()
    ClearBackground(BLACK)     # Clear screen background

    # Draw render texture to screen, properly scaled
    DrawTexturePro(target.texture, rect(0.0'f32, 0.0'f32, target.texture.width.float32, -target.texture.height.float32),
                   rect((GetScreenWidth().float32 - (gameScreenWidth.float32 * scale)) * 0.5'f32, (GetScreenHeight().float32 - (gameScreenHeight.float32 * scale)) * 0.5'f32,
                   gameScreenWidth.float32 * scale, gameScreenHeight.float32 * scale), vec2(0, 0), 0.0'f32, WHITE)
    EndDrawing()
    #--------------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  UnloadRenderTexture(target)        # Unload render texture

  CloseWindow()                      # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
