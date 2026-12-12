# /*******************************************************************************************
# *
# *   raylib [core] example - 2D Camera platformer
# *
# *   Example originally created with raylib 2.5, last time updated with raylib 3.0
# *
# *   Example contributed by arvyy (@arvyy) and reviewed by Ramon Santamaria (@raysan5)
# *
# *   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
# *   BSD-like license that allows static linking with closed source software
# *
# *   Copyright (c) 2019-2024 arvyy (@arvyy)
# *
# ********************************************************************************************/
#
# Translated to Nim for rayndl (raylib API on SDL_GPU).

import rayndl

const G = 400
const PLAYER_JUMP_SPD = 350.0'f32
const PLAYER_HOR_SPD = 200.0'f32

type Player = object
  position: Vector2
  speed: float32
  canJump: bool

type EnvItem = object
  rect: Rectangle
  blocking: int
  color: Color

#----------------------------------------------------------------------------------
# Module functions declaration
#----------------------------------------------------------------------------------
proc UpdatePlayer(player: var Player, envItems: openArray[EnvItem], envItemsLength: int, delta: float32)
proc UpdateCameraCenter(camera: var Camera2D, player: var Player, envItems: openArray[EnvItem], envItemsLength: int, delta: float32, width, height: int)
proc UpdateCameraCenterInsideMap(camera: var Camera2D, player: var Player, envItems: openArray[EnvItem], envItemsLength: int, delta: float32, width, height: int)
proc UpdateCameraCenterSmoothFollow(camera: var Camera2D, player: var Player, envItems: openArray[EnvItem], envItemsLength: int, delta: float32, width, height: int)
proc UpdateCameraEvenOutOnLanding(camera: var Camera2D, player: var Player, envItems: openArray[EnvItem], envItemsLength: int, delta: float32, width, height: int)
proc UpdateCameraPlayerBoundsPush(camera: var Camera2D, player: var Player, envItems: openArray[EnvItem], envItemsLength: int, delta: float32, width, height: int)

#------------------------------------------------------------------------------------
# Program main entry point
#------------------------------------------------------------------------------------
proc run() =
  # Initialization
  #--------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  InitWindow(screenWidth, screenHeight, "raylib [core] example - 2d camera")

  var player = Player()
  player.position = vec2(400, 280)
  player.speed = 0
  player.canJump = false
  var envItems = [
    EnvItem(rect: rect(0, 0, 1000, 400), blocking: 0, color: LIGHTGRAY),
    EnvItem(rect: rect(0, 400, 1000, 200), blocking: 1, color: GRAY),
    EnvItem(rect: rect(300, 200, 400, 10), blocking: 1, color: GRAY),
    EnvItem(rect: rect(250, 300, 100, 10), blocking: 1, color: GRAY),
    EnvItem(rect: rect(650, 300, 100, 10), blocking: 1, color: GRAY)
  ]

  let envItemsLength = envItems.len

  var camera = Camera2D()
  camera.target = player.position
  camera.offset = vec2(screenWidth.float32 / 2.0'f32, screenHeight.float32 / 2.0'f32)
  camera.rotation = 0.0'f32
  camera.zoom = 1.0'f32

  # Store pointers to the multiple update camera functions
  let cameraUpdaters = [
    UpdateCameraCenter,
    UpdateCameraCenterInsideMap,
    UpdateCameraCenterSmoothFollow,
    UpdateCameraEvenOutOnLanding,
    UpdateCameraPlayerBoundsPush
  ]

  var cameraOption = 0
  let cameraUpdatersLength = cameraUpdaters.len

  let cameraDescriptions = [
    "Follow player center",
    "Follow player center, but clamp to map edges",
    "Follow player center; smoothed",
    "Follow player center horizontally; update player center vertically after landing",
    "Player push camera on getting too close to screen edge"
  ]

  SetTargetFPS(60)
  #--------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():
    # Update
    #----------------------------------------------------------------------------------
    let deltaTime = GetFrameTime()

    UpdatePlayer(player, envItems, envItemsLength, deltaTime)

    camera.zoom += GetMouseWheelMove() * 0.05'f32

    if camera.zoom > 3.0'f32: camera.zoom = 3.0'f32
    elif camera.zoom < 0.25'f32: camera.zoom = 0.25'f32

    if IsKeyPressed(KEY_R):
      camera.zoom = 1.0'f32
      player.position = vec2(400, 280)

    if IsKeyPressed(KEY_C): cameraOption = (cameraOption + 1) mod cameraUpdatersLength

    # Call update camera function by its pointer
    cameraUpdaters[cameraOption](camera, player, envItems, envItemsLength, deltaTime, screenWidth, screenHeight)
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(LIGHTGRAY)

    BeginMode2D(camera)

    for i in 0 ..< envItemsLength: DrawRectangleRec(envItems[i].rect, envItems[i].color)

    let playerRect = rect(player.position.x - 20, player.position.y - 40, 40.0'f32, 40.0'f32)
    DrawRectangleRec(playerRect, RED)

    DrawCircleV(player.position, 5.0'f32, GOLD)

    EndMode2D()

    DrawText("Controls:", 20, 20, 10, BLACK)
    DrawText("- Right/Left to move", 40, 40, 10, DARKGRAY)
    DrawText("- Space to jump", 40, 60, 10, DARKGRAY)
    DrawText("- Mouse Wheel to Zoom in-out, R to reset zoom", 40, 80, 10, DARKGRAY)
    DrawText("- C to change camera mode", 40, 100, 10, DARKGRAY)
    DrawText("Current camera mode:", 20, 120, 10, BLACK)
    DrawText(cameraDescriptions[cameraOption], 40, 140, 10, DARKGRAY)

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  CloseWindow()        # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

proc UpdatePlayer(player: var Player, envItems: openArray[EnvItem], envItemsLength: int, delta: float32) =
  if IsKeyDown(KEY_LEFT): player.position.x -= PLAYER_HOR_SPD * delta
  if IsKeyDown(KEY_RIGHT): player.position.x += PLAYER_HOR_SPD * delta
  if IsKeyDown(KEY_SPACE) and player.canJump:
    player.speed = -PLAYER_JUMP_SPD
    player.canJump = false

  var hitObstacle = false
  for i in 0 ..< envItemsLength:
    let ei = envItems[i]
    if ei.blocking != 0 and
        ei.rect.x <= player.position.x and
        ei.rect.x + ei.rect.width >= player.position.x and
        ei.rect.y >= player.position.y and
        ei.rect.y <= player.position.y + player.speed * delta:
      hitObstacle = true
      player.speed = 0.0'f32
      player.position.y = ei.rect.y
      break

  if not hitObstacle:
    player.position.y += player.speed * delta
    player.speed += G.float32 * delta
    player.canJump = false
  else: player.canJump = true

proc UpdateCameraCenter(camera: var Camera2D, player: var Player, envItems: openArray[EnvItem], envItemsLength: int, delta: float32, width, height: int) =
  camera.offset = vec2(width.float32 / 2.0'f32, height.float32 / 2.0'f32)
  camera.target = player.position

proc UpdateCameraCenterInsideMap(camera: var Camera2D, player: var Player, envItems: openArray[EnvItem], envItemsLength: int, delta: float32, width, height: int) =
  camera.target = player.position
  camera.offset = vec2(width.float32 / 2.0'f32, height.float32 / 2.0'f32)
  var minX = 1000.0'f32
  var minY = 1000.0'f32
  var maxX = -1000.0'f32
  var maxY = -1000.0'f32

  for i in 0 ..< envItemsLength:
    let ei = envItems[i]
    minX = min(ei.rect.x, minX)
    maxX = max(ei.rect.x + ei.rect.width, maxX)
    minY = min(ei.rect.y, minY)
    maxY = max(ei.rect.y + ei.rect.height, maxY)

  let maxv = GetWorldToScreen2D(vec2(maxX, maxY), camera)
  let minv = GetWorldToScreen2D(vec2(minX, minY), camera)

  if maxv.x < width.float32: camera.offset.x = width.float32 - (maxv.x - width.float32 / 2)
  if maxv.y < height.float32: camera.offset.y = height.float32 - (maxv.y - height.float32 / 2)
  if minv.x > 0: camera.offset.x = width.float32 / 2 - minv.x
  if minv.y > 0: camera.offset.y = height.float32 / 2 - minv.y

proc UpdateCameraCenterSmoothFollow(camera: var Camera2D, player: var Player, envItems: openArray[EnvItem], envItemsLength: int, delta: float32, width, height: int) =
  var minSpeed {.global.} = 30.0'f32
  var minEffectLength {.global.} = 10.0'f32
  var fractionSpeed {.global.} = 0.8'f32

  camera.offset = vec2(width.float32 / 2.0'f32, height.float32 / 2.0'f32)
  let diff = Vector2Subtract(player.position, camera.target)
  let length = Vector2Length(diff)

  if length > minEffectLength:
    let speed = max(fractionSpeed * length, minSpeed)
    camera.target = Vector2Add(camera.target, Vector2Scale(diff, speed * delta / length))

proc UpdateCameraEvenOutOnLanding(camera: var Camera2D, player: var Player, envItems: openArray[EnvItem], envItemsLength: int, delta: float32, width, height: int) =
  var evenOutSpeed {.global.} = 700.0'f32
  var eveningOut {.global.} = false
  var evenOutTarget {.global.}: float32

  camera.offset = vec2(width.float32 / 2.0'f32, height.float32 / 2.0'f32)
  camera.target.x = player.position.x

  if eveningOut:
    if evenOutTarget > camera.target.y:
      camera.target.y += evenOutSpeed * delta

      if camera.target.y > evenOutTarget:
        camera.target.y = evenOutTarget
        eveningOut = false
    else:
      camera.target.y -= evenOutSpeed * delta

      if camera.target.y < evenOutTarget:
        camera.target.y = evenOutTarget
        eveningOut = false
  else:
    if player.canJump and (player.speed == 0) and (player.position.y != camera.target.y):
      eveningOut = true
      evenOutTarget = player.position.y

proc UpdateCameraPlayerBoundsPush(camera: var Camera2D, player: var Player, envItems: openArray[EnvItem], envItemsLength: int, delta: float32, width, height: int) =
  var bbox {.global.} = vec2(0.2'f32, 0.2'f32)

  let bboxWorldMin = GetScreenToWorld2D(vec2((1 - bbox.x) * 0.5'f32 * width.float32, (1 - bbox.y) * 0.5'f32 * height.float32), camera)
  let bboxWorldMax = GetScreenToWorld2D(vec2((1 + bbox.x) * 0.5'f32 * width.float32, (1 + bbox.y) * 0.5'f32 * height.float32), camera)
  camera.offset = vec2((1 - bbox.x) * 0.5'f32 * width.float32, (1 - bbox.y) * 0.5'f32 * height.float32)

  if player.position.x < bboxWorldMin.x: camera.target.x = player.position.x
  if player.position.y < bboxWorldMin.y: camera.target.y = player.position.y
  if player.position.x > bboxWorldMax.x: camera.target.x = bboxWorldMin.x + (player.position.x - bboxWorldMax.x)
  if player.position.y > bboxWorldMax.y: camera.target.y = bboxWorldMin.y + (player.position.y - bboxWorldMax.y)

rayndlMain: run()
