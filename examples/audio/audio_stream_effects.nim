## *******************************************************************************************
## *
## *   raylib [audio] example - Music stream processing effects
## *
## *   Example originally created with raylib 4.2, last time updated with raylib 5.0
## *
## *   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
## *   BSD-like license that allows static linking with closed source software
## *
## *   Copyright (c) 2022-2024 Ramon Santamaria (@raysan5)
## *
## *   Translated to Nim/rayndl from raylib 5.5 examples/audio/audio_stream_effects.c
## *
## ********************************************************************************************

import rayndl

# Required delay effect variables
# NOTE: the processors run on the audio thread (rayndl AudioCallback
# is a plain cdecl proc) and only touch this plain global data, like
# the C original; the delay buffer is allocated before playback and
# released after the audio device is closed.
var delayBuffer: seq[float32] = @[]
var delayBufferSize = 0'u32
var delayReadIndex = 2'u32
var delayWriteIndex = 0'u32

# Lowpass filter state (static variables in the C original)
var low: array[2, float32] = [0.0'f32, 0.0'f32]

# ------------------------------------------------------------------------------------
# Module Functions Definition
# ------------------------------------------------------------------------------------
# Audio effect: lowpass filter
proc AudioProcessEffectLPF(buffer: pointer, frames: uint32) {.cdecl.} =
  const cutoff = 70.0'f32 / 44100.0'f32   # 70 Hz lowpass filter
  let k = cutoff / (cutoff + 0.1591549431'f32)  # RC filter formula

  # Converts the buffer data before using it
  let bufferData = cast[ptr UncheckedArray[float32]](buffer)
  var i = 0
  while i < frames.int * 2:
    let l = bufferData[i]
    let r = bufferData[i + 1]

    low[0] += k * (l - low[0])
    low[1] += k * (r - low[1])
    bufferData[i] = low[0]
    bufferData[i + 1] = low[1]
    i += 2

# Audio effect: delay
proc AudioProcessEffectDelay(buffer: pointer, frames: uint32) {.cdecl.} =
  let samples = cast[ptr UncheckedArray[float32]](buffer)
  var i = 0
  while i < frames.int * 2:
    let leftDelay = delayBuffer[delayReadIndex.int]    # ERROR: Reading buffer -> WHY??? Maybe thread related???
    inc delayReadIndex
    let rightDelay = delayBuffer[delayReadIndex.int]
    inc delayReadIndex

    if delayReadIndex == delayBufferSize: delayReadIndex = 0

    samples[i] = 0.5'f32 * samples[i] + 0.5'f32 * leftDelay
    samples[i + 1] = 0.5'f32 * samples[i + 1] + 0.5'f32 * rightDelay

    delayBuffer[delayWriteIndex.int] = samples[i]
    inc delayWriteIndex
    delayBuffer[delayWriteIndex.int] = samples[i + 1]
    inc delayWriteIndex
    if delayWriteIndex == delayBufferSize: delayWriteIndex = 0
    i += 2

# ------------------------------------------------------------------------------------
# Program main entry point
# ------------------------------------------------------------------------------------
proc run() =
  # Initialization
  # --------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  InitWindow(screenWidth, screenHeight,
             "raylib [audio] example - stream effects")

  InitAudioDevice()              # Initialize audio device

  let music = LoadMusicStream("resources/country.mp3")

  # Allocate buffer for the delay effect
  delayBufferSize = 48000 * 2      # 1 second delay (device sampleRate*channels)
  delayBuffer = newSeq[float32](delayBufferSize.int)

  PlayMusicStream(music)

  var timePlayed = 0.0'f32       # Time played normalized [0.0f..1.0f]
  var pause = false              # Music playing paused

  var enableEffectLPF = false    # Enable effect low-pass-filter
  var enableEffectDelay = false  # Enable effect delay (1 second)

  SetTargetFPS(60)               # Set our game to run at 60 frames-per-second
  # --------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():    # Detect window close button or ESC key
    # Update
    # ----------------------------------------------------------------------------------
    UpdateMusicStream(music)   # Update music buffer with new stream data

    # Restart music playing (stop and play)
    if IsKeyPressed(KEY_SPACE):
      StopMusicStream(music)
      PlayMusicStream(music)

    # Pause/Resume music playing
    if IsKeyPressed(KEY_P):
      pause = not pause

      if pause: PauseMusicStream(music)
      else: ResumeMusicStream(music)

    # Add/Remove effect: lowpass filter
    if IsKeyPressed(KEY_F):
      enableEffectLPF = not enableEffectLPF
      if enableEffectLPF: AttachAudioStreamProcessor(music.stream,
                                                     AudioProcessEffectLPF)
      else: DetachAudioStreamProcessor(music.stream, AudioProcessEffectLPF)

    # Add/Remove effect: delay
    if IsKeyPressed(KEY_D):
      enableEffectDelay = not enableEffectDelay
      if enableEffectDelay: AttachAudioStreamProcessor(music.stream,
                                                       AudioProcessEffectDelay)
      else: DetachAudioStreamProcessor(music.stream, AudioProcessEffectDelay)

    # Get normalized time played for current music stream
    timePlayed = GetMusicTimePlayed(music) / GetMusicTimeLength(music)

    if timePlayed > 1.0'f32: timePlayed = 1.0'f32   # Make sure time played is no longer than music
    # ----------------------------------------------------------------------------------

    # Draw
    # ----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    DrawText("MUSIC SHOULD BE PLAYING!", 245, 150, 20, LIGHTGRAY)

    DrawRectangle(200, 180, 400, 12, LIGHTGRAY)
    DrawRectangle(200, 180, int(timePlayed * 400.0'f32), 12, MAROON)
    DrawRectangleLines(200, 180, 400, 12, GRAY)

    DrawText("PRESS SPACE TO RESTART MUSIC", 215, 230, 20, LIGHTGRAY)
    DrawText("PRESS P TO PAUSE/RESUME MUSIC", 208, 260, 20, LIGHTGRAY)

    DrawText(TextFormat("PRESS F TO TOGGLE LPF EFFECT: %s",
                        if enableEffectLPF: "ON" else: "OFF"),
             200, 320, 20, GRAY)
    DrawText(TextFormat("PRESS D TO TOGGLE DELAY EFFECT: %s",
                        if enableEffectDelay: "ON" else: "OFF"),
             180, 350, 20, GRAY)

    EndDrawing()
    # ----------------------------------------------------------------------------------

  # De-Initialization
  # --------------------------------------------------------------------------------------
  UnloadMusicStream(music)   # Unload music stream buffers from RAM

  CloseAudioDevice()         # Close audio device (music streaming is automatically stopped)

  delayBuffer = @[]          # Free delay buffer

  CloseWindow()              # Close window and OpenGL context
  # --------------------------------------------------------------------------------------

rayndlMain: run()
