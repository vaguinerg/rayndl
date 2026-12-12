#[/*******************************************************************************************
*
*   raylib [textures] example - N-patch drawing
*
*   NOTE: Images are loaded in CPU memory (RAM); textures are loaded in GPU memory (VRAM)
*
*   Example originally created with raylib 2.0, last time updated with raylib 2.5
*
*   Example contributed by Jorge A. Gomes (@overdev) and reviewed by Ramon Santamaria (@raysan5)
*
*   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
*   BSD-like license that allows static linking with closed source software
*
*   Copyright (c) 2018-2024 Jorge A. Gomes (@overdev) and Ramon Santamaria (@raysan5)
*
********************************************************************************************/]#

import rayndl

#------------------------------------------------------------------------------------
# Program main entry point
#------------------------------------------------------------------------------------
proc run() =
  # Initialization
  #--------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  InitWindow(screenWidth, screenHeight, "raylib [textures] example - N-patch drawing")

  # NOTE: Textures MUST be loaded after Window initialization (OpenGL context is required)
  var nPatchTexture = LoadTexture("resources/ninepatch_button.png")

  var mousePosition = vec2(0, 0)
  var origin = vec2(0.0'f32, 0.0'f32)

  # Position and size of the n-patches
  var dstRec1 = rect(480.0'f32, 160.0'f32, 32.0'f32, 32.0'f32)
  var dstRec2 = rect(160.0'f32, 160.0'f32, 32.0'f32, 32.0'f32)
  var dstRecH = rect(160.0'f32, 93.0'f32, 32.0'f32, 32.0'f32)
  var dstRecV = rect(92.0'f32, 160.0'f32, 32.0'f32, 32.0'f32)

  # A 9-patch (NPATCH_NINE_PATCH) changes its sizes in both axis
  var ninePatchInfo1 = NPatchInfo(source: rect(0.0'f32, 0.0'f32, 64.0'f32, 64.0'f32), left: 12, top: 40, right: 12, bottom: 12, layout: NPATCH_NINE_PATCH.ord)
  var ninePatchInfo2 = NPatchInfo(source: rect(0.0'f32, 128.0'f32, 64.0'f32, 64.0'f32), left: 16, top: 16, right: 16, bottom: 16, layout: NPATCH_NINE_PATCH.ord)

  # A horizontal 3-patch (NPATCH_THREE_PATCH_HORIZONTAL) changes its sizes along the x axis only
  var h3PatchInfo = NPatchInfo(source: rect(0.0'f32, 64.0'f32, 64.0'f32, 64.0'f32), left: 8, top: 8, right: 8, bottom: 8, layout: NPATCH_THREE_PATCH_HORIZONTAL.ord)

  # A vertical 3-patch (NPATCH_THREE_PATCH_VERTICAL) changes its sizes along the y axis only
  var v3PatchInfo = NPatchInfo(source: rect(0.0'f32, 192.0'f32, 64.0'f32, 64.0'f32), left: 6, top: 6, right: 6, bottom: 6, layout: NPATCH_THREE_PATCH_VERTICAL.ord)

  SetTargetFPS(60)
  #---------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():    # Detect window close button or ESC key
    # Update
    #----------------------------------------------------------------------------------
    mousePosition = GetMousePosition()

    # Resize the n-patches based on mouse position
    dstRec1.width = mousePosition.x - dstRec1.x
    dstRec1.height = mousePosition.y - dstRec1.y
    dstRec2.width = mousePosition.x - dstRec2.x
    dstRec2.height = mousePosition.y - dstRec2.y
    dstRecH.width = mousePosition.x - dstRecH.x
    dstRecV.height = mousePosition.y - dstRecV.y

    # Set a minimum width and/or height
    if dstRec1.width < 1.0'f32: dstRec1.width = 1.0'f32
    if dstRec1.width > 300.0'f32: dstRec1.width = 300.0'f32
    if dstRec1.height < 1.0'f32: dstRec1.height = 1.0'f32
    if dstRec2.width < 1.0'f32: dstRec2.width = 1.0'f32
    if dstRec2.width > 300.0'f32: dstRec2.width = 300.0'f32
    if dstRec2.height < 1.0'f32: dstRec2.height = 1.0'f32
    if dstRecH.width < 1.0'f32: dstRecH.width = 1.0'f32
    if dstRecV.height < 1.0'f32: dstRecV.height = 1.0'f32
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    # Draw the n-patches
    DrawTextureNPatch(nPatchTexture, ninePatchInfo2, dstRec2, origin, 0.0'f32, WHITE)
    DrawTextureNPatch(nPatchTexture, ninePatchInfo1, dstRec1, origin, 0.0'f32, WHITE)
    DrawTextureNPatch(nPatchTexture, h3PatchInfo, dstRecH, origin, 0.0'f32, WHITE)
    DrawTextureNPatch(nPatchTexture, v3PatchInfo, dstRecV, origin, 0.0'f32, WHITE)

    # Draw the source texture
    DrawRectangleLines(5, 88, 74, 266, BLUE)
    DrawTexture(nPatchTexture, 10, 93, WHITE)
    DrawText("TEXTURE", 15, 360, 10, DARKGRAY)

    DrawText("Move the mouse to stretch or shrink the n-patches", 10, 20, 20, DARKGRAY)

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  UnloadTexture(nPatchTexture)       # Texture unloading

  CloseWindow()                # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
