# /*******************************************************************************************
# *
# *   raylib [core] example - Storage save/load values
# *
# *   Example originally created with raylib 1.4, last time updated with raylib 4.2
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

const STORAGE_DATA_FILE = "storage.data"   # Storage file

# NOTE: Storage positions must start with 0, directly related to file memory layout
type StorageData = enum
  STORAGE_POSITION_SCORE = 0
  STORAGE_POSITION_HISCORE = 1

# Persistent storage functions
proc SaveStorageValue(position: int, value: int): bool
proc LoadStorageValue(position: int): int

#------------------------------------------------------------------------------------
# Program main entry point
#------------------------------------------------------------------------------------
proc run() =
  # Initialization
  #--------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  InitWindow(screenWidth, screenHeight, "raylib [core] example - storage save/load values")

  var score = 0
  var hiscore = 0
  var framesCounter = 0

  SetTargetFPS(60)               # Set our game to run at 60 frames-per-second
  #--------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():    # Detect window close button or ESC key
    # Update
    #----------------------------------------------------------------------------------
    if IsKeyPressed(KEY_R):
      score = GetRandomValue(1000, 2000)
      hiscore = GetRandomValue(2000, 4000)

    if IsKeyPressed(KEY_ENTER):
      discard SaveStorageValue(STORAGE_POSITION_SCORE.ord, score)
      discard SaveStorageValue(STORAGE_POSITION_HISCORE.ord, hiscore)
    elif IsKeyPressed(KEY_SPACE):
      # NOTE: If requested position could not be found, value 0 is returned
      score = LoadStorageValue(STORAGE_POSITION_SCORE.ord)
      hiscore = LoadStorageValue(STORAGE_POSITION_HISCORE.ord)

    framesCounter += 1
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    DrawText(TextFormat("SCORE: %i", score), 280, 130, 40, MAROON)
    DrawText(TextFormat("HI-SCORE: %i", hiscore), 210, 200, 50, BLACK)

    DrawText(TextFormat("frames: %i", framesCounter), 10, 10, 20, LIME)

    DrawText("Press R to generate random numbers", 220, 40, 20, LIGHTGRAY)
    DrawText("Press ENTER to SAVE values", 250, 310, 20, LIGHTGRAY)
    DrawText("Press SPACE to LOAD values", 252, 350, 20, LIGHTGRAY)

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  CloseWindow()        # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

# Save integer value to storage file (to defined position)
# NOTE: Storage positions is directly related to file memory layout (4 bytes each integer)
proc SaveStorageValue(position: int, value: int): bool =
  var success = false
  var dataSize = 0
  var fileData = LoadFileData(STORAGE_DATA_FILE, dataSize)

  if FileExists(STORAGE_DATA_FILE):
    if dataSize <= (position * sizeof(int32)):
      # Increase data size up to position and store value
      let newDataSize = (position + 1) * sizeof(int32)
      fileData.setLen(newDataSize) # RL_REALLOC equivalent
      var v = value.int32
      copyMem(addr fileData[position * sizeof(int32)], addr v, sizeof(int32))
    else:
      # Replace value on selected position
      var v = value.int32
      copyMem(addr fileData[position * sizeof(int32)], addr v, sizeof(int32))

    success = SaveFileData(STORAGE_DATA_FILE, fileData)

    TraceLog(LOG_INFO, "FILEIO: [%s] Saved storage value: %i", STORAGE_DATA_FILE, value)
  else:
    TraceLog(LOG_INFO, "FILEIO: [%s] File created successfully", STORAGE_DATA_FILE)

    dataSize = (position + 1) * sizeof(int32)
    fileData = newSeq[uint8](dataSize)
    var v = value.int32
    copyMem(addr fileData[position * sizeof(int32)], addr v, sizeof(int32))

    success = SaveFileData(STORAGE_DATA_FILE, fileData)
    UnloadFileData(fileData)

    TraceLog(LOG_INFO, "FILEIO: [%s] Saved storage value: %i", STORAGE_DATA_FILE, value)

  success

# Load integer value from storage file (from defined position)
# NOTE: If requested position could not be found, value 0 is returned
proc LoadStorageValue(position: int): int =
  var value = 0
  var dataSize = 0
  var fileData = LoadFileData(STORAGE_DATA_FILE, dataSize)

  if FileExists(STORAGE_DATA_FILE):
    if dataSize < (position * 4): TraceLog(LOG_WARNING, "FILEIO: [%s] Failed to find storage position: %i", STORAGE_DATA_FILE, position)
    elif dataSize >= (position + 1) * sizeof(int32):
      var v: int32
      copyMem(addr v, addr fileData[position * sizeof(int32)], sizeof(int32))
      value = v.int

    UnloadFileData(fileData)

    TraceLog(LOG_INFO, "FILEIO: [%s] Loaded storage value: %i", STORAGE_DATA_FILE, value)

  value

rayndlMain: run()
