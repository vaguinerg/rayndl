## *******************************************************************************************
## *
## *   raylib [audio] example - Module playing (streaming)
## *
## *   Example originally created with raylib 1.5, last time updated with raylib 3.5
## *
## *   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
## *   BSD-like license that allows static linking with closed source software
## *
## *   Copyright (c) 2016-2024 Ramon Santamaria (@raysan5)
## *
## *   Translated to Nim/rayndl from raylib 5.5 examples/audio/audio_module_playing.c
## *
## ********************************************************************************************

import rayndl

const MAX_CIRCLES = 64

type CircleWave = object
  position: Vector2
  radius: float32
  alpha: float32
  speed: float32
  color: Color

# ------------------------------------------------------------------------------------
# Program main entry point
# ------------------------------------------------------------------------------------
proc run() =
  # Initialization
  # --------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  SetConfigFlags(FLAG_MSAA_4X_HINT)  # NOTE: Try to enable MSAA 4X

  InitWindow(screenWidth, screenHeight,
             "raylib [audio] example - module playing (streaming)")

  InitAudioDevice()                  # Initialize audio device

  let colors: array[14, Color] = [ORANGE, RED, GOLD, LIME, BLUE, VIOLET,
                                  BROWN, LIGHTGRAY, PINK, YELLOW, GREEN,
                                  SKYBLUE, PURPLE, BEIGE]

  # Creates some circles for visual effect
  var circles: array[MAX_CIRCLES, CircleWave]

  for i in countdown(MAX_CIRCLES - 1, 0):
    circles[i].alpha = 0.0'f32
    circles[i].radius = GetRandomValue(10, 40).float32
    circles[i].position.x = GetRandomValue(int(circles[i].radius),
                                           int(screenWidth.float32 - circles[i].radius)).float32
    circles[i].position.y = GetRandomValue(int(circles[i].radius),
                                           int(screenHeight.float32 - circles[i].radius)).float32
    circles[i].speed = GetRandomValue(1, 100).float32 / 2000.0'f32
    circles[i].color = colors[GetRandomValue(0, 13)]

  var music = LoadMusicStream("resources/mini1111.xm")
  music.looping = false
  var pitch = 1.0'f32

  PlayMusicStream(music)

  var timePlayed = 0.0'f32
  var pause = false

  SetTargetFPS(60)               # Set our game to run at 60 frames-per-second
  # --------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():    # Detect window close button or ESC key
    # Update
    # ----------------------------------------------------------------------------------
    UpdateMusicStream(music)      # Update music buffer with new stream data

    # Restart music playing (stop and play)
    if IsKeyPressed(KEY_SPACE):
      StopMusicStream(music)
      PlayMusicStream(music)
      pause = false

    # Pause/Resume music playing
    if IsKeyPressed(KEY_P):
      pause = not pause

      if pause: PauseMusicStream(music)
      else: ResumeMusicStream(music)

    if IsKeyDown(KEY_DOWN): pitch -= 0.01'f32
    elif IsKeyDown(KEY_UP): pitch += 0.01'f32

    SetMusicPitch(music, pitch)

    # Get timePlayed scaled to bar dimensions
    timePlayed = GetMusicTimePlayed(music) / GetMusicTimeLength(music) *
                 (screenWidth - 40).float32

    # Color circles animation
    for i in countdown(MAX_CIRCLES - 1, 0):
      if pause: break
      circles[i].alpha += circles[i].speed
      circles[i].radius += circles[i].speed * 10.0'f32

      if circles[i].alpha > 1.0'f32: circles[i].speed *= -1

      if circles[i].alpha <= 0.0'f32:
        circles[i].alpha = 0.0'f32
        circles[i].radius = GetRandomValue(10, 40).float32
        circles[i].position.x = GetRandomValue(int(circles[i].radius),
                                               int(screenWidth.float32 - circles[i].radius)).float32
        circles[i].position.y = GetRandomValue(int(circles[i].radius),
                                               int(screenHeight.float32 - circles[i].radius)).float32
        circles[i].color = colors[GetRandomValue(0, 13)]
        circles[i].speed = GetRandomValue(1, 100).float32 / 2000.0'f32
    # ----------------------------------------------------------------------------------

    # Draw
    # ----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    for i in countdown(MAX_CIRCLES - 1, 0):
      DrawCircleV(circles[i].position, circles[i].radius,
                  Fade(circles[i].color, circles[i].alpha))

    # Draw time bar
    DrawRectangle(20, screenHeight - 20 - 12, screenWidth - 40, 12, LIGHTGRAY)
    DrawRectangle(20, screenHeight - 20 - 12, int(timePlayed), 12, MAROON)
    DrawRectangleLines(20, screenHeight - 20 - 12, screenWidth - 40, 12, GRAY)

    # Draw help instructions
    DrawRectangle(20, 20, 425, 145, WHITE)
    DrawRectangleLines(20, 20, 425, 145, GRAY)
    DrawText("PRESS SPACE TO RESTART MUSIC", 40, 40, 20, BLACK)
    DrawText("PRESS P TO PAUSE/RESUME", 40, 70, 20, BLACK)
    DrawText("PRESS UP/DOWN TO CHANGE SPEED", 40, 100, 20, BLACK)
    DrawText(TextFormat("SPEED: %f", pitch), 40, 130, 20, MAROON)

    EndDrawing()
    # ----------------------------------------------------------------------------------

  # De-Initialization
  # --------------------------------------------------------------------------------------
  UnloadMusicStream(music)          # Unload music stream buffers from RAM

  CloseAudioDevice()     # Close audio device (music streaming is automatically stopped)

  CloseWindow()          # Close window and OpenGL context
  # --------------------------------------------------------------------------------------

rayndlMain: run()
