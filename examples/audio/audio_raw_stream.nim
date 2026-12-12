## *******************************************************************************************
## *
## *   raylib [audio] example - Raw audio streaming
## *
## *   Example originally created with raylib 1.6, last time updated with raylib 4.2
## *
## *   Example created by Ramon Santamaria (@raysan5) and reviewed by James Hofmann (@triplefox)
## *
## *   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
## *   BSD-like license that allows static linking with closed source software
## *
## *   Copyright (c) 2015-2024 Ramon Santamaria (@raysan5) and James Hofmann (@triplefox)
## *
## *   Translated to Nim/rayndl from raylib 5.5 examples/audio/audio_raw_stream.c
## *
## ********************************************************************************************

import rayndl

# NOTE: the callback runs on the audio thread (rayndl AudioCallback
# is a plain cdecl proc), so it uses the C math function directly
# and only touches plain global data, like the C original.
proc sinf(x: float32): float32 {.importc: "sinf", header: "<math.h>".}

const MAX_SAMPLES = 512
const MAX_SAMPLES_PER_UPDATE = 4096

# Cycles per second (hz)
var frequency = 440.0'f32

# Audio frequency, for smoothing
var audioFrequency = 440.0'f32

# Previous value, used to test if sine needs to be rewritten, and to smoothly modulate frequency
var oldFrequency = 1.0'f32

# Index for audio rendering
var sineIdx = 0.0'f32

# Audio input processing callback
proc AudioInputCallback(buffer: pointer, frames: uint32) {.cdecl.} =
  audioFrequency = frequency + (audioFrequency - frequency) * 0.95'f32

  let incr = audioFrequency / 44100.0'f32
  let d = cast[ptr UncheckedArray[int16]](buffer)

  for i in 0 ..< frames.int:
    d[i] = int16(32000.0'f32 * sinf(2 * PI_F * sineIdx))
    sineIdx += incr
    if sineIdx > 1.0'f32: sineIdx -= 1.0'f32

# ------------------------------------------------------------------------------------
# Program main entry point
# ------------------------------------------------------------------------------------
proc run() =
  # Initialization
  # --------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  InitWindow(screenWidth, screenHeight,
             "raylib [audio] example - raw audio streaming")

  InitAudioDevice()              # Initialize audio device

  SetAudioStreamBufferSizeDefault(MAX_SAMPLES_PER_UPDATE)

  # Init raw audio stream (sample rate: 44100, sample size: 16bit-short, channels: 1-mono)
  let stream = LoadAudioStream(44100, 16, 1)

  SetAudioStreamCallback(stream, AudioInputCallback)

  # Buffer for the single cycle waveform we are synthesizing
  var data = newSeq[int16](MAX_SAMPLES)

  # Frame buffer, describing the waveform when repeated over the course of a frame
  var writeBuf = newSeq[int16](MAX_SAMPLES_PER_UPDATE)

  PlayAudioStream(stream)        # Start processing stream buffer (no data loaded currently)

  # Position read in to determine next frequency
  var mousePosition = vec2(-100.0'f32, -100.0'f32)

  #[
  # Cycles per second (hz)
  var frequency = 440.0'f32

  # Previous value, used to test if sine needs to be rewritten, and to smoothly modulate frequency
  var oldFrequency = 1.0'f32

  # Cursor to read and copy the samples of the sine wave buffer
  var readCursor = 0
  ]#

  # Computed size in samples of the sine wave
  var waveLength = 1

  var position = vec2(0, 0)

  SetTargetFPS(30)               # Set our game to run at 30 frames-per-second
  # --------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():    # Detect window close button or ESC key
    # Update
    # ----------------------------------------------------------------------------------

    # Sample mouse input.
    mousePosition = GetMousePosition()

    if IsMouseButtonDown(MOUSE_BUTTON_LEFT):
      let fp = mousePosition.y
      frequency = 40.0'f32 + fp

      let pan = mousePosition.x / screenWidth.float32
      SetAudioStreamPan(stream, pan)

    # Rewrite the sine wave
    # Compute two cycles to allow the buffer padding, simplifying any modulation, resampling, etc.
    if frequency != oldFrequency:
      # Compute wavelength. Limit size in both directions.
      #var oldWavelength = waveLength
      waveLength = int(22050.0'f32 / frequency)
      if waveLength > MAX_SAMPLES div 2: waveLength = MAX_SAMPLES div 2
      if waveLength < 1: waveLength = 1

      # Write sine wave
      for i in 0 ..< waveLength * 2:
        data[i] = int16(sinf(2 * PI_F * i.float32 / waveLength.float32) * 32000)
      # Make sure the rest of the line is flat
      for j in waveLength * 2 ..< MAX_SAMPLES:
        data[j] = 0'i16

      # Scale read cursor's position to minimize transition artifacts
      #readCursor = int(readCursor.float32 * (waveLength.float32 / oldWavelength.float32))
      oldFrequency = frequency

    #[
    # Refill audio stream if required
    if IsAudioStreamProcessed(stream):
      # Synthesize a buffer that is exactly the requested size
      var writeCursor = 0

      while writeCursor < MAX_SAMPLES_PER_UPDATE:
        # Start by trying to write the whole chunk at once
        var writeLength = MAX_SAMPLES_PER_UPDATE - writeCursor

        # Limit to the maximum readable size
        let readLength = waveLength - readCursor

        if writeLength > readLength: writeLength = readLength

        # Write the slice
        copyMem(addr writeBuf[writeCursor], addr data[readCursor],
                writeLength * sizeof(int16))

        # Update cursors and loop audio
        readCursor = (readCursor + writeLength) mod waveLength

        writeCursor += writeLength

      # Copy finished frame to audio stream
      UpdateAudioStream(stream, addr writeBuf[0], MAX_SAMPLES_PER_UPDATE)
    ]#
    # ----------------------------------------------------------------------------------

    # Draw
    # ----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    DrawText(TextFormat("sine frequency: %i", int(frequency)),
             GetScreenWidth() - 220, 10, 20, RED)
    DrawText("click mouse button to change frequency or pan", 10, 10, 20,
             DARKGRAY)

    # Draw the current buffer state proportionate to the screen
    for i in 0 ..< screenWidth:
      position.x = i.float32
      position.y = 250 + 50 * data[i * MAX_SAMPLES div screenWidth].float32 / 32000.0'f32

      DrawPixelV(position, RED)

    EndDrawing()
    # ----------------------------------------------------------------------------------

  # De-Initialization
  # --------------------------------------------------------------------------------------
  data = @[]                 # Unload sine wave data
  writeBuf = @[]             # Unload write buffer

  UnloadAudioStream(stream)   # Close raw audio stream and delete buffers from RAM
  CloseAudioDevice()         # Close audio device (music streaming is automatically stopped)

  CloseWindow()              # Close window and OpenGL context
  # --------------------------------------------------------------------------------------

rayndlMain: run()
