# /*******************************************************************************************
# *
# *   raylib [core] example - automation events
# *
# *   Example originally created with raylib 5.0, last time updated with raylib 5.0
# *
# *   Example based on 2d_camera_platformer example by arvyy (@arvyy)
# *
# *   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
# *   BSD-like license that allows static linking with closed source software
# *
# *   Copyright (c) 2023 Ramon Santamaria (@raysan5)
# *
# ********************************************************************************************/
#
# Translated to Nim for rayndl (raylib API on SDL_GPU).

import rayndl

const GRAVITY = 400
const PLAYER_JUMP_SPD = 350.0'f32
const PLAYER_HOR_SPD = 200.0'f32

const MAX_ENVIRONMENT_ELEMENTS = 5

type Player = object
  position: Vector2
  speed: float32
  canJump: bool

type EnvElement = object
  rect: Rectangle
  blocking: int
  color: Color

#------------------------------------------------------------------------------------
# Program main entry point
#------------------------------------------------------------------------------------
proc run() =
  # Initialization
  #--------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  InitWindow(screenWidth, screenHeight, "raylib [core] example - automation events")

  # Define player
  var player = Player()
  player.position = vec2(400, 280)
  player.speed = 0
  player.canJump = false

  # Define environment elements (platforms)
  var envElements: array[MAX_ENVIRONMENT_ELEMENTS, EnvElement] = [
    EnvElement(rect: rect(0, 0, 1000, 400), blocking: 0, color: LIGHTGRAY),
    EnvElement(rect: rect(0, 400, 1000, 200), blocking: 1, color: GRAY),
    EnvElement(rect: rect(300, 200, 400, 10), blocking: 1, color: GRAY),
    EnvElement(rect: rect(250, 300, 100, 10), blocking: 1, color: GRAY),
    EnvElement(rect: rect(650, 300, 100, 10), blocking: 1, color: GRAY)
  ]

  # Define camera
  var camera = Camera2D()
  camera.target = player.position
  camera.offset = vec2(screenWidth.float32 / 2.0'f32, screenHeight.float32 / 2.0'f32)
  camera.rotation = 0.0'f32
  camera.zoom = 1.0'f32

  # Automation events
  var aelist = LoadAutomationEventList("")  # Initialize list of automation events to record new events
  SetAutomationEventList(aelist)
  var eventRecording = false
  var eventPlaying = false

  var frameCounter = 0
  var playFrameCounter = 0
  var currentPlayFrame = 0

  SetTargetFPS(60)
  #--------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():
    # Update
    #----------------------------------------------------------------------------------
    let deltaTime = 0.015'f32 #GetFrameTime();

    # Dropped files logic
    #----------------------------------------------------------------------------------
    if IsFileDropped():
      var droppedFiles = LoadDroppedFiles()

      # Supports loading .rgs style files (text or binary) and .png style palette images
      if IsFileExtension(droppedFiles.paths[0], ".txt;.rae"):
        UnloadAutomationEventList(aelist)
        aelist = LoadAutomationEventList(droppedFiles.paths[0])
        SetAutomationEventList(aelist) # rayndl: Unload cleared the list pointer

        eventRecording = false

        # Reset scene state to play
        eventPlaying = true
        playFrameCounter = 0
        currentPlayFrame = 0

        player.position = vec2(400, 280)
        player.speed = 0
        player.canJump = false

        camera.target = player.position
        camera.offset = vec2(screenWidth.float32 / 2.0'f32, screenHeight.float32 / 2.0'f32)
        camera.rotation = 0.0'f32
        camera.zoom = 1.0'f32

      UnloadDroppedFiles(droppedFiles)   # Unload filepaths from memory
    #----------------------------------------------------------------------------------

    # Update player
    #----------------------------------------------------------------------------------
    if IsKeyDown(KEY_LEFT): player.position.x -= PLAYER_HOR_SPD * deltaTime
    if IsKeyDown(KEY_RIGHT): player.position.x += PLAYER_HOR_SPD * deltaTime
    if IsKeyDown(KEY_SPACE) and player.canJump:
      player.speed = -PLAYER_JUMP_SPD
      player.canJump = false

    var hitObstacle = 0
    for i in 0 ..< MAX_ENVIRONMENT_ELEMENTS:
      let element = envElements[i]
      if element.blocking != 0 and
          element.rect.x <= player.position.x and
          element.rect.x + element.rect.width >= player.position.x and
          element.rect.y >= player.position.y and
          element.rect.y <= player.position.y + player.speed * deltaTime:
        hitObstacle = 1
        player.speed = 0.0'f32
        player.position.y = element.rect.y

    if hitObstacle == 0:
      player.position.y += player.speed * deltaTime
      player.speed += GRAVITY.float32 * deltaTime
      player.canJump = false
    else: player.canJump = true

    if IsKeyPressed(KEY_R):
      # Reset game state
      player.position = vec2(400, 280)
      player.speed = 0
      player.canJump = false

      camera.target = player.position
      camera.offset = vec2(screenWidth.float32 / 2.0'f32, screenHeight.float32 / 2.0'f32)
      camera.rotation = 0.0'f32
      camera.zoom = 1.0'f32
    #----------------------------------------------------------------------------------

    # Events playing
    # NOTE: Logic must be before Camera update because it depends on mouse-wheel value,
    # that can be set by the played event... but some other inputs could be affected
    #----------------------------------------------------------------------------------
    if eventPlaying:
      # NOTE: Multiple events could be executed in a single frame
      while playFrameCounter == aelist.events[currentPlayFrame].frame:
        PlayAutomationEvent(aelist.events[currentPlayFrame])
        currentPlayFrame += 1

        if currentPlayFrame == aelist.count:
          eventPlaying = false
          currentPlayFrame = 0
          playFrameCounter = 0

          TraceLog(LOG_INFO, "FINISH PLAYING!")
          break

      playFrameCounter += 1
    #----------------------------------------------------------------------------------

    # Update camera
    #----------------------------------------------------------------------------------
    camera.target = player.position
    camera.offset = vec2(screenWidth.float32 / 2.0'f32, screenHeight.float32 / 2.0'f32)
    var minX = 1000.0'f32
    var minY = 1000.0'f32
    var maxX = -1000.0'f32
    var maxY = -1000.0'f32

    # WARNING: On event replay, mouse-wheel internal value is set
    camera.zoom += GetMouseWheelMove() * 0.05'f32
    if camera.zoom > 3.0'f32: camera.zoom = 3.0'f32
    elif camera.zoom < 0.25'f32: camera.zoom = 0.25'f32

    for i in 0 ..< MAX_ENVIRONMENT_ELEMENTS:
      let element = envElements[i]
      minX = min(element.rect.x, minX)
      maxX = max(element.rect.x + element.rect.width, maxX)
      minY = min(element.rect.y, minY)
      maxY = max(element.rect.y + element.rect.height, maxY)

    let maxv = GetWorldToScreen2D(vec2(maxX, maxY), camera)
    let minv = GetWorldToScreen2D(vec2(minX, minY), camera)

    if maxv.x < screenWidth.float32: camera.offset.x = screenWidth.float32 - (maxv.x - screenWidth.float32 / 2)
    if maxv.y < screenHeight.float32: camera.offset.y = screenHeight.float32 - (maxv.y - screenHeight.float32 / 2)
    if minv.x > 0: camera.offset.x = screenWidth.float32 / 2 - minv.x
    if minv.y > 0: camera.offset.y = screenHeight.float32 / 2 - minv.y
    #----------------------------------------------------------------------------------

    # Events management
    if IsKeyPressed(KEY_S):    # Toggle events recording
      if not eventPlaying:
        if eventRecording:
          StopAutomationEventRecording()
          eventRecording = false

          discard ExportAutomationEventList(aelist, "automation.rae")

          TraceLog(LOG_INFO, "RECORDED FRAMES: %i", aelist.count)
        else:
          SetAutomationEventBaseFrame(180)
          StartAutomationEventRecording()
          eventRecording = true
    elif IsKeyPressed(KEY_A): # Toggle events playing (WARNING: Starts next frame)
      if not eventRecording and (aelist.count > 0):
        # Reset scene state to play
        eventPlaying = true
        playFrameCounter = 0
        currentPlayFrame = 0

        player.position = vec2(400, 280)
        player.speed = 0
        player.canJump = false

        camera.target = player.position
        camera.offset = vec2(screenWidth.float32 / 2.0'f32, screenHeight.float32 / 2.0'f32)
        camera.rotation = 0.0'f32
        camera.zoom = 1.0'f32

    if eventRecording or eventPlaying: frameCounter += 1
    else: frameCounter = 0
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(LIGHTGRAY)

    BeginMode2D(camera)

    # Draw environment elements
    for i in 0 ..< MAX_ENVIRONMENT_ELEMENTS:
      DrawRectangleRec(envElements[i].rect, envElements[i].color)

    # Draw player rectangle
    DrawRectangleRec(rect(player.position.x - 20, player.position.y - 40, 40, 40), RED)

    EndMode2D()

    # Draw game controls
    DrawRectangle(10, 10, 290, 145, Fade(SKYBLUE, 0.5'f32))
    DrawRectangleLines(10, 10, 290, 145, Fade(BLUE, 0.8'f32))

    DrawText("Controls:", 20, 20, 10, BLACK)
    DrawText("- RIGHT | LEFT: Player movement", 30, 40, 10, DARKGRAY)
    DrawText("- SPACE: Player jump", 30, 60, 10, DARKGRAY)
    DrawText("- R: Reset game state", 30, 80, 10, DARKGRAY)

    DrawText("- S: START/STOP RECORDING INPUT EVENTS", 30, 110, 10, BLACK)
    DrawText("- A: REPLAY LAST RECORDED INPUT EVENTS", 30, 130, 10, BLACK)

    # Draw automation events recording indicator
    if eventRecording:
      DrawRectangle(10, 160, 290, 30, Fade(RED, 0.3'f32))
      DrawRectangleLines(10, 160, 290, 30, Fade(MAROON, 0.8'f32))
      DrawCircle(30, 175, 10, MAROON)

      if ((frameCounter div 15) mod 2) == 1: DrawText(TextFormat("RECORDING EVENTS... [%i]", aelist.count), 50, 170, 10, MAROON)
    elif eventPlaying:
      DrawRectangle(10, 160, 290, 30, Fade(LIME, 0.3'f32))
      DrawRectangleLines(10, 160, 290, 30, Fade(DARKGREEN, 0.8'f32))
      DrawTriangle(vec2(20, 155 + 10), vec2(20, 155 + 30), vec2(40, 155 + 20), DARKGREEN)

      if ((frameCounter div 15) mod 2) == 1: DrawText(TextFormat("PLAYING RECORDED EVENTS... [%i]", currentPlayFrame), 50, 170, 10, DARKGREEN)

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  CloseWindow()        # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
