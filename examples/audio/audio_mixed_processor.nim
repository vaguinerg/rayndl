## *******************************************************************************************
## *
## *   raylib [audio] example - Mixed audio processing
## *
## *   Example originally created with raylib 4.2, last time updated with raylib 4.2
## *
## *   Example contributed by hkc (@hatkidchan) and reviewed by Ramon Santamaria (@raysan5)
## *
## *   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
## *   BSD-like license that allows static linking with closed source software
## *
## *   Copyright (c) 2023 hkc (@hatkidchan)
## *
## *   Translated to Nim/rayndl from raylib 5.5 examples/audio/audio_mixed_processor.c
## *
## ********************************************************************************************

import rayndl

# NOTE: the processor runs on the audio thread (rayndl AudioCallback
# is a plain cdecl proc), so it uses the C math functions directly
# and only touches plain global data, like the C original.
proc powf(x, y: float32): float32 {.importc: "powf", header: "<math.h>".}
proc fabsf(x: float32): float32 {.importc: "fabsf", header: "<math.h>".}

var exponent = 1.0'f32                    # Audio exponentiation value
var averageVolume: array[400, float32]    # Average volume history

# ------------------------------------------------------------------------------------
# Audio processing function
# ------------------------------------------------------------------------------------
proc ProcessAudio(buffer: pointer, frames: uint32) {.cdecl.} =
  let samples = cast[ptr UncheckedArray[float32]](buffer)  # Samples internally stored as <float>s
  var average = 0.0'f32                    # Temporary average volume

  for frame in 0 ..< frames.int:
    let left = addr samples[frame * 2 + 0]
    let right = addr samples[frame * 2 + 1]

    left[] = powf(fabsf(left[]), exponent) * (if left[] < 0.0'f32: -1.0'f32 else: 1.0'f32)
    right[] = powf(fabsf(right[]), exponent) * (if right[] < 0.0'f32: -1.0'f32 else: 1.0'f32)

    average += fabsf(left[]) / frames.float32   # accumulating average volume
    average += fabsf(right[]) / frames.float32

  # Moving history to the left
  for i in 0 ..< 399: averageVolume[i] = averageVolume[i + 1]

  averageVolume[399] = average         # Adding last average value

# ------------------------------------------------------------------------------------
# Program main entry point
# ------------------------------------------------------------------------------------
proc run() =
  # Initialization
  # --------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  InitWindow(screenWidth, screenHeight,
             "raylib [audio] example - processing mixed output")

  InitAudioDevice()              # Initialize audio device

  AttachAudioMixedProcessor(ProcessAudio)

  let music = LoadMusicStream("resources/country.mp3")
  let sound = LoadSound("resources/coin.wav")

  PlayMusicStream(music)

  SetTargetFPS(60)               # Set our game to run at 60 frames-per-second
  # --------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():    # Detect window close button or ESC key
    # Update
    # ----------------------------------------------------------------------------------
    UpdateMusicStream(music)   # Update music buffer with new stream data

    # Modify processing variables
    # ----------------------------------------------------------------------------------
    if IsKeyPressed(KEY_LEFT): exponent -= 0.05'f32
    if IsKeyPressed(KEY_RIGHT): exponent += 0.05'f32

    if exponent <= 0.5'f32: exponent = 0.5'f32
    if exponent >= 3.0'f32: exponent = 3.0'f32

    if IsKeyPressed(KEY_SPACE): PlaySound(sound)

    # Draw
    # ----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    DrawText("MUSIC SHOULD BE PLAYING!", 255, 150, 20, LIGHTGRAY)

    DrawText(TextFormat("EXPONENT = %.2f", exponent), 215, 180, 20, LIGHTGRAY)

    DrawRectangle(199, 199, 402, 34, LIGHTGRAY)
    for i in 0 ..< 400:
      DrawLine(201 + i, 232 - int(averageVolume[i] * 32), 201 + i, 232, MAROON)
    DrawRectangleLines(199, 199, 402, 34, GRAY)

    DrawText("PRESS SPACE TO PLAY OTHER SOUND", 200, 250, 20, LIGHTGRAY)
    DrawText("USE LEFT AND RIGHT ARROWS TO ALTER DISTORTION", 140, 280, 20,
             LIGHTGRAY)

    EndDrawing()
    # ----------------------------------------------------------------------------------

  # De-Initialization
  # --------------------------------------------------------------------------------------
  UnloadMusicStream(music)   # Unload music stream buffers from RAM

  DetachAudioMixedProcessor(ProcessAudio)  # Disconnect audio processor

  CloseAudioDevice()         # Close audio device (music streaming is automatically stopped)

  CloseWindow()              # Close window and OpenGL context
  # --------------------------------------------------------------------------------------

rayndlMain: run()
