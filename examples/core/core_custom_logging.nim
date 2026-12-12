# /*******************************************************************************************
# *
# *   raylib [core] example - Custom logging
# *
# *   Example originally created with raylib 2.5, last time updated with raylib 2.5
# *
# *   Example contributed by Pablo Marcos Oltra (@pamarcos) and reviewed by Ramon Santamaria (@raysan5)
# *
# *   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
# *   BSD-like license that allows static linking with closed source software
# *
# *   Copyright (c) 2018-2024 Pablo Marcos Oltra (@pamarcos) and Ramon Santamaria (@raysan5)
# *
# ********************************************************************************************/
#
# Translated to Nim for rayndl (raylib API on SDL_GPU).

import rayndl
import std/times   # Required for: time_t, tm, time(), localtime(), strftime() equivalents

# Custom logging function
# NOTE: rayndl's TraceLogCallback receives the message already formatted
# (proc (logLevel: int, text: string)) instead of C's va_list args.
proc CustomLog(msgType: int, text: string) =
  let timeStr = now().format("yyyy-MM-dd HH:mm:ss")
  stdout.write("[" & timeStr & "] ")

  case msgType
  of LOG_INFO.ord: stdout.write("[INFO] : ")
  of LOG_ERROR.ord: stdout.write("[ERROR]: ")
  of LOG_WARNING.ord: stdout.write("[WARN] : ")
  of LOG_DEBUG.ord: stdout.write("[DEBUG]: ")
  else: discard

  stdout.write(text)
  stdout.write("\n")
  stdout.flushFile()

#------------------------------------------------------------------------------------
# Program main entry point
#------------------------------------------------------------------------------------
proc run() =
  # Initialization
  #--------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  # Set custom logger
  SetTraceLogCallback(CustomLog)

  InitWindow(screenWidth, screenHeight, "raylib [core] example - custom logging")

  SetTargetFPS(60)               # Set our game to run at 60 frames-per-second
  #--------------------------------------------------------------------------------------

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

    DrawText("Check out the console output to see the custom logger in action!", 60, 200, 20, LIGHTGRAY)

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  CloseWindow()        # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
