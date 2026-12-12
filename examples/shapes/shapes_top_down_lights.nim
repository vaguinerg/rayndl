#[*******************************************************************************************
*
*   raylib [shapes] example - top down lights
*
*   Example originally created with raylib 4.2, last time updated with raylib 4.2
*
*   Example contributed by Vlad Adrian (@demizdor) and reviewed by Ramon Santamaria (@raysan5)
*
*   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
*   BSD-like license that allows static linking with closed source software
*
*   Copyright (c) 2022-2024 Jeffery Myers (@JeffM2501)
*
*   Translated to Nim/rayndl from the original raylib C example.
*
********************************************************************************************]#

import rayndl

# Custom Blend Modes
const RLGL_SRC_ALPHA = 0x0302
const RLGL_MIN = 0x8007
const RLGL_MAX = 0x8008

const MAX_BOXES = 20
const MAX_SHADOWS = MAX_BOXES * 3         # MAX_BOXES *3. Each box can cast up to two shadow volumes for the edges it is away from, and one for the box itself
const MAX_LIGHTS = 16

# Shadow geometry type
type ShadowGeometry = object
  vertices: array[4, Vector2]

# Light info type
type LightInfo = object
  active: bool                # Is this light slot active?
  dirty: bool                 # Does this light need to be updated?
  valid: bool                 # Is this light in a valid position?

  position: Vector2           # Light position
  mask: RenderTexture         # Alpha mask for the light
  outerRadius: float32        # The distance the light touches
  bounds: Rectangle           # A cached rectangle of the light bounds to help with culling

  shadows: array[MAX_SHADOWS, ShadowGeometry]
  shadowCount: int

var lights: array[MAX_LIGHTS, LightInfo]

# Move a light and mark it as dirty so that we update it's mask next frame
proc MoveLight(slot: int, x, y: float32) =
  lights[slot].dirty = true
  lights[slot].position.x = x
  lights[slot].position.y = y

  # update the cached bounds
  lights[slot].bounds.x = x - lights[slot].outerRadius
  lights[slot].bounds.y = y - lights[slot].outerRadius

# Compute a shadow volume for the edge
# It takes the edge and projects it back by the light radius and turns it into a quad
proc ComputeShadowVolumeForEdge(slot: int, sp, ep: Vector2) =
  if lights[slot].shadowCount >= MAX_SHADOWS: return

  var extension = lights[slot].outerRadius * 2

  var spVector = Vector2Normalize(Vector2Subtract(sp, lights[slot].position))
  var spProjection = Vector2Add(sp, Vector2Scale(spVector, extension))

  var epVector = Vector2Normalize(Vector2Subtract(ep, lights[slot].position))
  var epProjection = Vector2Add(ep, Vector2Scale(epVector, extension))

  lights[slot].shadows[lights[slot].shadowCount].vertices[0] = sp
  lights[slot].shadows[lights[slot].shadowCount].vertices[1] = ep
  lights[slot].shadows[lights[slot].shadowCount].vertices[2] = epProjection
  lights[slot].shadows[lights[slot].shadowCount].vertices[3] = spProjection

  lights[slot].shadowCount += 1

# Draw the light and shadows to the mask for a light
proc DrawLightMask(slot: int) =
  # Use the light mask
  BeginTextureMode(lights[slot].mask)

  ClearBackground(WHITE)

  # Force the blend mode to only set the alpha of the destination
  rlSetBlendFactors(RLGL_SRC_ALPHA, RLGL_SRC_ALPHA, RLGL_MIN)
  rlSetBlendMode(BLEND_CUSTOM.ord)

  # If we are valid, then draw the light radius to the alpha mask
  if lights[slot].valid: DrawCircleGradient(lights[slot].position.x.int, lights[slot].position.y.int, lights[slot].outerRadius, ColorAlpha(WHITE, 0), WHITE)

  rlDrawRenderBatchActive()

  # Cut out the shadows from the light radius by forcing the alpha to maximum
  rlSetBlendMode(BLEND_ALPHA.ord)
  rlSetBlendFactors(RLGL_SRC_ALPHA, RLGL_SRC_ALPHA, RLGL_MAX)
  rlSetBlendMode(BLEND_CUSTOM.ord)

  # Draw the shadows to the alpha mask
  for i in 0 ..< lights[slot].shadowCount:
    DrawTriangleFan(lights[slot].shadows[i].vertices, WHITE)

  rlDrawRenderBatchActive()

  # Go back to normal blend mode
  rlSetBlendMode(BLEND_ALPHA.ord)

  EndTextureMode()

# Setup a light
proc SetupLight(slot: int, x, y, radius: float32) =
  lights[slot].active = true
  lights[slot].valid = false  # The light must prove it is valid
  lights[slot].mask = LoadRenderTexture(GetScreenWidth(), GetScreenHeight())
  lights[slot].outerRadius = radius

  lights[slot].bounds.width = radius * 2
  lights[slot].bounds.height = radius * 2

  MoveLight(slot, x, y)

  # Force the render texture to have something in it
  DrawLightMask(slot)

# See if a light needs to update it's mask
proc UpdateLight(slot: int, boxes: openArray[Rectangle], count: int): bool =
  if not lights[slot].active or not lights[slot].dirty: return false

  lights[slot].dirty = false
  lights[slot].shadowCount = 0
  lights[slot].valid = false

  for i in 0 ..< count:
    # Are we in a box? if so we are not valid
    if CheckCollisionPointRec(lights[slot].position, boxes[i]): return false

    # If this box is outside our bounds, we can skip it
    if not CheckCollisionRecs(lights[slot].bounds, boxes[i]): continue

    # Check the edges that are on the same side we are, and cast shadow volumes out from them

    # Top
    var sp = vec2(boxes[i].x, boxes[i].y)
    var ep = vec2(boxes[i].x + boxes[i].width, boxes[i].y)

    if lights[slot].position.y > ep.y: ComputeShadowVolumeForEdge(slot, sp, ep)

    # Right
    sp = ep
    ep.y += boxes[i].height
    if lights[slot].position.x < ep.x: ComputeShadowVolumeForEdge(slot, sp, ep)

    # Bottom
    sp = ep
    ep.x -= boxes[i].width
    if lights[slot].position.y < ep.y: ComputeShadowVolumeForEdge(slot, sp, ep)

    # Left
    sp = ep
    ep.y -= boxes[i].height
    if lights[slot].position.x > ep.x: ComputeShadowVolumeForEdge(slot, sp, ep)

    # The box itself
    lights[slot].shadows[lights[slot].shadowCount].vertices[0] = vec2(boxes[i].x, boxes[i].y)
    lights[slot].shadows[lights[slot].shadowCount].vertices[1] = vec2(boxes[i].x, boxes[i].y + boxes[i].height)
    lights[slot].shadows[lights[slot].shadowCount].vertices[2] = vec2(boxes[i].x + boxes[i].width, boxes[i].y + boxes[i].height)
    lights[slot].shadows[lights[slot].shadowCount].vertices[3] = vec2(boxes[i].x + boxes[i].width, boxes[i].y)
    lights[slot].shadowCount += 1

  lights[slot].valid = true

  DrawLightMask(slot)

  true

# Set up some boxes
proc SetupBoxes(boxes: var openArray[Rectangle], count: var int) =
  boxes[0] = rect(150, 80, 40, 40)
  boxes[1] = rect(1200, 700, 40, 40)
  boxes[2] = rect(200, 600, 40, 40)
  boxes[3] = rect(1000, 50, 40, 40)
  boxes[4] = rect(500, 350, 40, 40)

  for i in 5 ..< MAX_BOXES:
    boxes[i] = rect(GetRandomValue(0, GetScreenWidth()).float32, GetRandomValue(0, GetScreenHeight()).float32, GetRandomValue(10, 100).float32, GetRandomValue(10, 100).float32)

  count = MAX_BOXES

#------------------------------------------------------------------------------------
# Program main entry point
#------------------------------------------------------------------------------------
proc run() =
  # Initialization
  #--------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  InitWindow(screenWidth, screenHeight, "raylib [shapes] example - top down lights")

  # Initialize our 'world' of boxes
  var boxCount = 0
  var boxes: array[MAX_BOXES, Rectangle]
  SetupBoxes(boxes, boxCount)

  # Create a checkerboard ground texture
  var img = GenImageChecked(64, 64, 32, 32, DARKBROWN, DARKGRAY)
  var backgroundTexture = LoadTextureFromImage(img)
  UnloadImage(img)

  # Create a global light mask to hold all the blended lights
  var lightMask = LoadRenderTexture(GetScreenWidth(), GetScreenHeight())

  # Setup initial light
  SetupLight(0, 600, 400, 300)
  var nextLight = 1

  var showLines = false

  SetTargetFPS(60)               # Set our game to run at 60 frames-per-second
  #--------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():    # Detect window close button or ESC key
    # Update
    #----------------------------------------------------------------------------------
    # Drag light 0
    if IsMouseButtonDown(MOUSE_BUTTON_LEFT): MoveLight(0, GetMousePosition().x, GetMousePosition().y)

    # Make a new light
    if IsMouseButtonPressed(MOUSE_BUTTON_RIGHT) and (nextLight < MAX_LIGHTS):
      SetupLight(nextLight, GetMousePosition().x, GetMousePosition().y, 200)
      nextLight += 1

    # Toggle debug info
    if IsKeyPressed(KEY_F1): showLines = not showLines

    # Update the lights and keep track if any were dirty so we know if we need to update the master light mask
    var dirtyLights = false
    for i in 0 ..< MAX_LIGHTS:
      if UpdateLight(i, boxes, boxCount): dirtyLights = true

    # Update the light mask
    if dirtyLights:
      # Build up the light mask
      BeginTextureMode(lightMask)

      ClearBackground(BLACK)

      # Force the blend mode to only set the alpha of the destination
      rlSetBlendFactors(RLGL_SRC_ALPHA, RLGL_SRC_ALPHA, RLGL_MIN)
      rlSetBlendMode(BLEND_CUSTOM.ord)

      # Merge in all the light masks
      for i in 0 ..< MAX_LIGHTS:
        if lights[i].active: DrawTextureRec(lights[i].mask.texture, rect(0, 0, GetScreenWidth().float32, -GetScreenHeight().float32), Vector2Zero(), WHITE)

      rlDrawRenderBatchActive()

      # Go back to normal blend
      rlSetBlendMode(BLEND_ALPHA.ord)
      EndTextureMode()
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(BLACK)

    # Draw the tile background
    DrawTextureRec(backgroundTexture, rect(0, 0, GetScreenWidth().float32, GetScreenHeight().float32), Vector2Zero(), WHITE)

    # Overlay the shadows from all the lights
    DrawTextureRec(lightMask.texture, rect(0, 0, GetScreenWidth().float32, -GetScreenHeight().float32), Vector2Zero(), ColorAlpha(WHITE, if showLines: 0.75'f32 else: 1.0'f32))

    # Draw the lights
    for i in 0 ..< MAX_LIGHTS:
      if lights[i].active: DrawCircle(lights[i].position.x.int, lights[i].position.y.int, 10, if i == 0: YELLOW else: WHITE)

    if showLines:
      for s in 0 ..< lights[0].shadowCount:
        DrawTriangleFan(lights[0].shadows[s].vertices, DARKPURPLE)

      for b in 0 ..< boxCount:
        if CheckCollisionRecs(boxes[b], lights[0].bounds): DrawRectangleRec(boxes[b], PURPLE)

        DrawRectangleLines(boxes[b].x.int, boxes[b].y.int, boxes[b].width.int, boxes[b].height.int, DARKBLUE)

      DrawText("(F1) Hide Shadow Volumes", 10, 50, 10, GREEN)
    else:
      DrawText("(F1) Show Shadow Volumes", 10, 50, 10, GREEN)

    DrawFPS(screenWidth - 80, 10)
    DrawText("Drag to move light #1", 10, 10, 10, DARKGREEN)
    DrawText("Right click to add new light", 10, 30, 10, DARKGREEN)

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  UnloadTexture(backgroundTexture)
  UnloadRenderTexture(lightMask)
  for i in 0 ..< MAX_LIGHTS:
    if lights[i].active: UnloadRenderTexture(lights[i].mask)

  CloseWindow()        # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
