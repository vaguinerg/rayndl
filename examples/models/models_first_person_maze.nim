## *******************************************************************************************
## *
## *   raylib [models] example - first person maze
## *
## *   Example originally created with raylib 2.5, last time updated with raylib 3.5
## *
## *   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
## *   BSD-like license that allows static linking with closed source software
## *
## *   Copyright (c) 2019-2024 Ramon Santamaria (@raysan5)
## *
## ********************************************************************************************
import rayndl

# ------------------------------------------------------------------------------------
# Program main entry point
# ------------------------------------------------------------------------------------
proc run() =
  # Initialization
  # --------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  InitWindow(screenWidth, screenHeight, "raylib [models] example - first person maze")

  # Define the camera to look into our 3d world
  var camera = Camera3D()
  camera.position = vec3(0.2, 0.4, 0.2)    # Camera position
  camera.target = vec3(0.185, 0.4, 0.0)    # Camera looking at point
  camera.up = vec3(0.0, 1.0, 0.0)          # Camera up vector (rotation towards target)
  camera.fovy = 45.0                       # Camera field-of-view Y
  camera.projection = CAMERA_PERSPECTIVE.ord # Camera projection type

  var imMap = LoadImage("resources/cubicmap.png")      # Load cubicmap image (RAM)
  var cubicmap = LoadTextureFromImage(imMap)           # Convert image to texture to display (VRAM)
  var mesh = GenMeshCubicmap(imMap, vec3(1.0, 1.0, 1.0))
  var model = LoadModelFromMesh(mesh)

  # NOTE: By default each cube is mapped to one part of texture atlas
  var texture = LoadTexture("resources/cubicmap_atlas.png")    # Load map texture
  model.materials[0].maps[MATERIAL_MAP_DIFFUSE.ord].texture = texture    # Set map diffuse texture

  # Get map image data to be used for collision detection
  var mapPixels = LoadImageColors(imMap)
  UnloadImage(imMap)             # Unload image from RAM

  let mapPosition = vec3(-16.0, 0.0, -8.0)  # Set model position

  DisableCursor()                # Limit cursor to relative movement inside the window

  SetTargetFPS(60)               # Set our game to run at 60 frames-per-second
  # --------------------------------------------------------------------------------------

  # Main game loop
  var playerCellX = 0
  var playerCellY = 0
  while not WindowShouldClose():    # Detect window close button or ESC key
    # Update
    # ----------------------------------------------------------------------------------
    let oldCamPos = camera.position    # Store old camera position

    UpdateCamera(camera, CAMERA_FIRST_PERSON.ord)

    # Check player collision (we simplify to 2D collision detection)
    let playerPos = vec2(camera.position.x, camera.position.z)
    let playerRadius = 0.1'f32  # Collision radius (player is modelled as a cilinder for collision)

    playerCellX = int(playerPos.x - mapPosition.x + 0.5)
    playerCellY = int(playerPos.y - mapPosition.z + 0.5)

    # Out-of-limits security check
    if playerCellX < 0: playerCellX = 0
    elif playerCellX >= cubicmap.width: playerCellX = cubicmap.width - 1

    if playerCellY < 0: playerCellY = 0
    elif playerCellY >= cubicmap.height: playerCellY = cubicmap.height - 1

    # Check map collisions using image data and player position
    # TODO: Improvement: Just check player surrounding cells for collision
    for y in 0 ..< cubicmap.height:
      for x in 0 ..< cubicmap.width:
        if (mapPixels[y * cubicmap.width + x].r == 255) and       # Collision: white pixel, only check R channel
            (CheckCollisionCircleRec(playerPos, playerRadius,
            rect(mapPosition.x - 0.5 + x.float32 * 1.0, mapPosition.z - 0.5 + y.float32 * 1.0, 1.0, 1.0))):
          # Collision detected, reset camera position
          camera.position = oldCamPos
    # ----------------------------------------------------------------------------------

    # Draw
    # ----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    BeginMode3D(camera)
    DrawModel(model, mapPosition, 1.0, WHITE)                     # Draw maze map
    EndMode3D()

    DrawTextureEx(cubicmap, vec2(GetScreenWidth().float32 - cubicmap.width.float32 * 4.0 - 20, 20.0), 0.0, 4.0, WHITE)
    DrawRectangleLines(GetScreenWidth() - cubicmap.width * 4 - 20, 20, cubicmap.width * 4, cubicmap.height * 4, GREEN)

    # Draw player position radar
    DrawRectangle(GetScreenWidth() - cubicmap.width * 4 - 20 + playerCellX * 4, 20 + playerCellY * 4, 4, 4, RED)

    DrawFPS(10, 10)

    EndDrawing()
    # ----------------------------------------------------------------------------------

  # De-Initialization
  # --------------------------------------------------------------------------------------
  UnloadImageColors(mapPixels)   # Unload color array

  UnloadTexture(cubicmap)        # Unload cubicmap texture
  UnloadTexture(texture)         # Unload map texture
  UnloadModel(model)             # Unload map model

  CloseWindow()                  # Close window and OpenGL context
  # --------------------------------------------------------------------------------------

rayndlMain: run()
