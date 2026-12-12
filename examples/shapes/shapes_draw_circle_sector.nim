#[*******************************************************************************************
*
*   raylib [shapes] example - draw circle sector (with gui options)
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
import std/math

import raygui                 # Required for GUI controls

#------------------------------------------------------------------------------------
# Program main entry point
#------------------------------------------------------------------------------------
proc run() =
  # Initialization
  #--------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  InitWindow(screenWidth, screenHeight, "raylib [shapes] example - draw circle sector")

  var center = vec2((GetScreenWidth() - 300).float32 / 2.0'f32, GetScreenHeight().float32 / 2.0'f32)

  var outerRadius = 180.0'f32
  var startAngle = 0.0'f32
  var endAngle = 180.0'f32
  var segments = 10.0'f32
  var minSegments = 4.0'f32

  SetTargetFPS(60)               # Set our game to run at 60 frames-per-second
  #--------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():    # Detect window close button or ESC key
    # Update
    #----------------------------------------------------------------------------------
    # NOTE: All variables update happens inside GUI control functions
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    DrawLine(500, 0, 500, GetScreenHeight(), Fade(LIGHTGRAY, 0.6'f32))
    DrawRectangle(500, 0, GetScreenWidth() - 500, GetScreenHeight(), Fade(LIGHTGRAY, 0.3'f32))

    DrawCircleSector(center, outerRadius, startAngle, endAngle, segments.int, Fade(MAROON, 0.3'f32))
    DrawCircleSectorLines(center, outerRadius, startAngle, endAngle, segments.int, Fade(MAROON, 0.6'f32))

    # Draw GUI controls
    #------------------------------------------------------------------------------
    GuiSliderBar(rect(600, 40, 120, 20), "StartAngle", TextFormat("%.2f", startAngle), startAngle, 0, 720)
    GuiSliderBar(rect(600, 70, 120, 20), "EndAngle", TextFormat("%.2f", endAngle), endAngle, 0, 720)

    GuiSliderBar(rect(600, 140, 120, 20), "Radius", TextFormat("%.2f", outerRadius), outerRadius, 0, 200)
    GuiSliderBar(rect(600, 170, 120, 20), "Segments", TextFormat("%.2f", segments), segments, 0, 100)
    #------------------------------------------------------------------------------

    minSegments = trunc(ceil((endAngle - startAngle) / 90))
    DrawText(TextFormat("MODE: %s", if segments >= minSegments: "MANUAL" else: "AUTO"), 600, 200, 10, if segments >= minSegments: MAROON else: DARKGRAY)

    DrawFPS(10, 10)

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  CloseWindow()        # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
