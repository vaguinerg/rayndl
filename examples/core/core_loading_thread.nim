# /*******************************************************************************************
# *
# *   raylib [core] example - loading thread
# *
# *   NOTE: This example requires linking with pthreads library on MinGW,
# *   it can be accomplished passing -static parameter to compiler
# *
# *   Example originally created with raylib 2.5, last time updated with raylib 3.0
# *
# *   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
# *
# *   Copyright (c) 2014-2024 Ramon Santamaria (@raysan5)
# *
# ********************************************************************************************/
#
# Translated to Nim for rayndl (raylib API on SDL_GPU).

import rayndl

# WARNING: This example does not build on Windows with MSVC compiler
# (Nim equivalent: std/atomics + system Thread instead of pthread/stdatomic)
import std/[atomics, monotimes, times]

# Using C11 atomics for synchronization
# NOTE: A plain bool (or any plain data type for that matter) can't be used for inter-thread synchronization
var dataLoaded: Atomic[bool] # Data Loaded completion indicator
proc LoadDataThread() {.thread.}     # Loading data thread function declaration

var dataProgress: Atomic[int]                # Data progress accumulator

#------------------------------------------------------------------------------------
# Program main entry point
#------------------------------------------------------------------------------------
proc run() =
  # Initialization
  #--------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  InitWindow(screenWidth, screenHeight, "raylib [core] example - loading thread")

  var threadId: Thread[void]     # Loading data thread id

  type State = enum STATE_WAITING, STATE_LOADING, STATE_FINISHED
  var state = STATE_WAITING
  var framesCounter = 0

  SetTargetFPS(60)               # Set our game to run at 60 frames-per-second
  #--------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():    # Detect window close button or ESC key
    # Update
    #----------------------------------------------------------------------------------
    case state
    of STATE_WAITING:
      if IsKeyPressed(KEY_ENTER):
        try:
          createThread(threadId, LoadDataThread)
          TraceLog(LOG_INFO, "Loading thread initialized successfully")
        except Exception:
          TraceLog(LOG_ERROR, "Error creating loading thread")

        state = STATE_LOADING
    of STATE_LOADING:
      framesCounter += 1
      if dataLoaded.load(moRelaxed):
        framesCounter = 0
        joinThread(threadId)
        TraceLog(LOG_INFO, "Loading thread terminated successfully")

        state = STATE_FINISHED
    of STATE_FINISHED:
      if IsKeyPressed(KEY_ENTER):
        # Reset everything to launch again
        dataLoaded.store(false, moRelaxed)
        dataProgress.store(0, moRelaxed)
        state = STATE_WAITING
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    case state
    of STATE_WAITING: DrawText("PRESS ENTER to START LOADING DATA", 150, 170, 20, DARKGRAY)
    of STATE_LOADING:
      DrawRectangle(150, 200, dataProgress.load(moRelaxed), 60, SKYBLUE)
      if ((framesCounter div 15) mod 2) != 0: DrawText("LOADING DATA...", 240, 210, 40, DARKBLUE)
    of STATE_FINISHED:
      DrawRectangle(150, 200, 500, 60, LIME)
      DrawText("DATA LOADED!", 250, 210, 40, GREEN)

    DrawRectangleLines(150, 200, 500, 60, DARKGRAY)

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  CloseWindow()        # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

# Loading data thread function definition
proc LoadDataThread() {.thread.} =
  var timeCounter = 0            # Time counted in ms
  let prevTime = getMonoTime()   # Previous time (clock() equivalent)

  # We simulate data loading with a time counter for 5 seconds
  while timeCounter < 5000:
    let currentTime = getMonoTime() - prevTime
    timeCounter = int(currentTime.inMilliseconds)

    # We accumulate time over a global variable to be used in
    # main thread as a progress bar
    dataProgress.store(timeCounter div 10, moRelaxed)

  # When data has finished loading, we set global variable
  dataLoaded.store(true, moRelaxed)

rayndlMain: run()
