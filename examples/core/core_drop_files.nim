# /*******************************************************************************************
# *
# *   raylib [core] example - Windows drop files
# *
# *   NOTE: This example only works on platforms that support drag & drop (Windows, Linux, OSX, Html5?)
# *
# *   Example originally created with raylib 1.3, last time updated with raylib 4.2
# *
# *   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
# *   BSD-like license that allows static linking with closed source software
# *
# *   Copyright (c) 2015-2024 Ramon Santamaria (@raysan5)
# *
# ********************************************************************************************/
#
# Translated to Nim for rayndl (raylib API on SDL_GPU).

import rayndl

const MAX_FILEPATH_RECORDED = 4096
const MAX_FILEPATH_SIZE = 2048

#------------------------------------------------------------------------------------
# Program main entry point
#------------------------------------------------------------------------------------
proc run() =
  # Initialization
  #--------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  InitWindow(screenWidth, screenHeight, "raylib [core] example - drop files")

  var filePathCounter = 0
  var filePaths = newSeq[string](MAX_FILEPATH_RECORDED) # We will register a maximum of filepaths

  # Allocate space for the required file paths
  # (in Nim the seq of strings above already owns the storage)

  SetTargetFPS(60)               # Set our game to run at 60 frames-per-second
  #--------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():    # Detect window close button or ESC key
    # Update
    #----------------------------------------------------------------------------------
    if IsFileDropped():
      var droppedFiles = LoadDroppedFiles()

      let offset = filePathCounter
      for i in 0 ..< droppedFiles.count:
        if filePathCounter < (MAX_FILEPATH_RECORDED - 1):
          filePaths[offset + i] = droppedFiles.paths[i] # TextCopy equivalent
          filePathCounter += 1

      UnloadDroppedFiles(droppedFiles)    # Unload filepaths from memory
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    if filePathCounter == 0: DrawText("Drop your files to this window!", 100, 40, 20, DARKGRAY)
    else:
      DrawText("Dropped files:", 100, 40, 20, DARKGRAY)

      for i in 0 ..< filePathCounter:
        if i mod 2 == 0: DrawRectangle(0, 85 + 40 * i, screenWidth, 40, Fade(LIGHTGRAY, 0.5'f32))
        else: DrawRectangle(0, 85 + 40 * i, screenWidth, 40, Fade(LIGHTGRAY, 0.3'f32))

        DrawText(filePaths[i], 120, 100 + 40 * i, 10, GRAY)

      DrawText("Drop new files...", 100, 110 + 40 * filePathCounter, 20, DARKGRAY)

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  # Free allocated memory for all filepaths (the seq is released automatically)

  CloseWindow()          # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
