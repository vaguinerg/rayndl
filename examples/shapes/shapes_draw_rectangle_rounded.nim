#[*******************************************************************************************
*
*   raylib [shapes] example - draw rectangle rounded (with gui options)
*
*   Example originally created with raylib 2.5, last time updated with raylib 2.5
*
*   Example contributed by Vlad Adrian (@demizdor) and reviewed by Ramon Santamaria (@raysan5)
*
*   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
*   BSD-like license that allows static linking with closed source software
*
*   Copyright (c) 2018-2024 Vlad Adrian (@demizdor) and Ramon Santamaria (@raysan5)
*
*   Translated to Nim/rayndl from the original raylib C example.
*
********************************************************************************************]#

import rayndl

import raygui                 # Required for GUI controls

#------------------------------------------------------------------------------------
# Program main entry point
#------------------------------------------------------------------------------------
proc run() =
  # Initialization
  #--------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  InitWindow(screenWidth, screenHeight, "raylib [shapes] example - draw rectangle rounded")

  var roundness = 0.2'f32
  var width = 200.0'f32
  var height = 100.0'f32
  var segments = 0.0'f32
  var lineThick = 1.0'f32

  var drawRect = false
  var drawRoundedRect = true
  var drawRoundedLines = false

  SetTargetFPS(60)               # Set our game to run at 60 frames-per-second
  #--------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():    # Detect window close button or ESC key
    # Update
    #----------------------------------------------------------------------------------
    var rec = rect((GetScreenWidth().float32 - width - 250) / 2, (GetScreenHeight().float32 - height) / 2.0'f32, width, height)
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    DrawLine(560, 0, 560, GetScreenHeight(), Fade(LIGHTGRAY, 0.6'f32))
    DrawRectangle(560, 0, GetScreenWidth() - 500, GetScreenHeight(), Fade(LIGHTGRAY, 0.3'f32))

    if drawRect: DrawRectangleRec(rec, Fade(GOLD, 0.6'f32))
    if drawRoundedRect: DrawRectangleRounded(rec, roundness, segments.int, Fade(MAROON, 0.2'f32))
    if drawRoundedLines: DrawRectangleRoundedLinesEx(rec, roundness, segments.int, lineThick, Fade(MAROON, 0.4'f32))

    # Draw GUI controls
    #------------------------------------------------------------------------------
    GuiSliderBar(rect(640, 40, 105, 20), "Width", TextFormat("%.2f", width), width, 0, GetScreenWidth().float32 - 300)
    GuiSliderBar(rect(640, 70, 105, 20), "Height", TextFormat("%.2f", height), height, 0, GetScreenHeight().float32 - 50)
    GuiSliderBar(rect(640, 140, 105, 20), "Roundness", TextFormat("%.2f", roundness), roundness, 0.0'f32, 1.0'f32)
    GuiSliderBar(rect(640, 170, 105, 20), "Thickness", TextFormat("%.2f", lineThick), lineThick, 0, 20)
    GuiSliderBar(rect(640, 240, 105, 20), "Segments", TextFormat("%.2f", segments), segments, 0, 60)

    GuiCheckBox(rect(640, 320, 20, 20), "DrawRoundedRect", drawRoundedRect)
    GuiCheckBox(rect(640, 350, 20, 20), "DrawRoundedLines", drawRoundedLines)
    GuiCheckBox(rect(640, 380, 20, 20), "DrawRect", drawRect)
    #------------------------------------------------------------------------------

    DrawText(TextFormat("MODE: %s", if segments >= 4: "MANUAL" else: "AUTO"), 640, 280, 10, if segments >= 4: MAROON else: DARKGRAY)

    DrawFPS(10, 10)

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  CloseWindow()        # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
