# /*******************************************************************************************
# *
# *   raylib [core] example - 2D Camera system
# *
# *   Example originally created with raylib 1.5, last time updated with raylib 3.0
# *
# *   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
# *   BSD-like license that allows static linking with closed source software
# *
# *   Copyright (c) 2016-2024 Ramon Santamaria (@raysan5)
# *
# ********************************************************************************************/
#
# Translated to Nim for rayndl (raylib API on SDL_GPU).

import rayndl

const MAX_BUILDINGS = 100

#------------------------------------------------------------------------------------
# Program main entry point
#------------------------------------------------------------------------------------
proc run() =
  # Initialization
  #--------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  InitWindow(screenWidth, screenHeight, "raylib [core] example - 2d camera")

  var player = rect(400, 280, 40, 40)
  var buildings: array[MAX_BUILDINGS, Rectangle]
  var buildColors: array[MAX_BUILDINGS, Color]

  var spacing = 0

  for i in 0 ..< MAX_BUILDINGS:
    buildings[i].width = GetRandomValue(50, 200).float32
    buildings[i].height = GetRandomValue(100, 800).float32
    buildings[i].y = screenHeight.float32 - 130.0'f32 - buildings[i].height
    buildings[i].x = -6000.0'f32 + spacing.float32

    spacing += buildings[i].width.int

    buildColors[i] = color(GetRandomValue(200, 240), GetRandomValue(200, 240), GetRandomValue(200, 250), 255)

  var camera = Camera2D()
  camera.target = vec2(player.x + 20.0'f32, player.y + 20.0'f32)
  camera.offset = vec2(screenWidth.float32 / 2.0'f32, screenHeight.float32 / 2.0'f32)
  camera.rotation = 0.0'f32
  camera.zoom = 1.0'f32

  SetTargetFPS(60)                   # Set our game to run at 60 frames-per-second
  #--------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():        # Detect window close button or ESC key
    # Update
    #----------------------------------------------------------------------------------
    # Player movement
    if IsKeyDown(KEY_RIGHT): player.x += 2
    elif IsKeyDown(KEY_LEFT): player.x -= 2

    # Camera target follows player
    camera.target = vec2(player.x + 20, player.y + 20)

    # Camera rotation controls
    if IsKeyDown(KEY_A): camera.rotation -= 1
    elif IsKeyDown(KEY_S): camera.rotation += 1

    # Limit camera rotation to 80 degrees (-40 to 40)
    if camera.rotation > 40: camera.rotation = 40
    elif camera.rotation < -40: camera.rotation = -40

    # Camera zoom controls
    camera.zoom += GetMouseWheelMove() * 0.05'f32

    if camera.zoom > 3.0'f32: camera.zoom = 3.0'f32
    elif camera.zoom < 0.1'f32: camera.zoom = 0.1'f32

    # Camera reset (zoom and rotation)
    if IsKeyPressed(KEY_R):
      camera.zoom = 1.0'f32
      camera.rotation = 0.0'f32
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    BeginMode2D(camera)

    DrawRectangle(-6000, 320, 13000, 8000, DARKGRAY)

    for i in 0 ..< MAX_BUILDINGS: DrawRectangleRec(buildings[i], buildColors[i])

    DrawRectangleRec(player, RED)

    DrawLine(camera.target.x.int, -screenHeight * 10, camera.target.x.int, screenHeight * 10, GREEN)
    DrawLine(-screenWidth * 10, camera.target.y.int, screenWidth * 10, camera.target.y.int, GREEN)

    EndMode2D()

    DrawText("SCREEN AREA", 640, 10, 20, RED)

    DrawRectangle(0, 0, screenWidth, 5, RED)
    DrawRectangle(0, 5, 5, screenHeight - 10, RED)
    DrawRectangle(screenWidth - 5, 5, 5, screenHeight - 10, RED)
    DrawRectangle(0, screenHeight - 5, screenWidth, 5, RED)

    DrawRectangle(10, 10, 250, 113, Fade(SKYBLUE, 0.5'f32))
    DrawRectangleLines(10, 10, 250, 113, BLUE)

    DrawText("Free 2d camera controls:", 20, 20, 10, BLACK)
    DrawText("- Right/Left to move Offset", 40, 40, 10, DARKGRAY)
    DrawText("- Mouse Wheel to Zoom in-out", 40, 60, 10, DARKGRAY)
    DrawText("- A / S to Rotate", 40, 80, 10, DARKGRAY)
    DrawText("- R to reset Zoom and Rotation", 40, 100, 10, DARKGRAY)

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  CloseWindow()        # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
