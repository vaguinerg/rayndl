## *******************************************************************************************
## *
## *   raylib [models] example - Cubicmap loading and drawing
## *
## *   Example originally created with raylib 1.8, last time updated with raylib 3.5
## *
## *   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
## *   BSD-like license that allows static linking with closed source software
## *
## *   Copyright (c) 2015-2024 Ramon Santamaria (@raysan5)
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

  InitWindow(screenWidth, screenHeight, "raylib [models] example - cubesmap loading and drawing")

  # Define the camera to look into our 3d world
  var camera = Camera3D()
  camera.position = vec3(16.0, 14.0, 16.0)     # Camera position
  camera.target = vec3(0.0, 0.0, 0.0)          # Camera looking at point
  camera.up = vec3(0.0, 1.0, 0.0)              # Camera up vector (rotation towards target)
  camera.fovy = 45.0                           # Camera field-of-view Y
  camera.projection = CAMERA_PERSPECTIVE.ord   # Camera projection type

  var image = LoadImage("resources/cubicmap.png")      # Load cubicmap image (RAM)
  var cubicmap = LoadTextureFromImage(image)           # Convert image to texture to display (VRAM)

  var mesh = GenMeshCubicmap(image, vec3(1.0, 1.0, 1.0))
  var model = LoadModelFromMesh(mesh)

  # NOTE: By default each cube is mapped to one part of texture atlas
  var texture = LoadTexture("resources/cubicmap_atlas.png")    # Load map texture
  model.materials[0].maps[MATERIAL_MAP_DIFFUSE.ord].texture = texture    # Set map diffuse texture

  let mapPosition = vec3(-16.0, 0.0, -8.0)          # Set model position

  UnloadImage(image)     # Unload cubesmap image from RAM, already uploaded to VRAM

  var pause = false     # Pause camera orbital rotation (and zoom)

  SetTargetFPS(60)                   # Set our game to run at 60 frames-per-second
  # --------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():        # Detect window close button or ESC key
    # Update
    # ----------------------------------------------------------------------------------
    if IsKeyPressed(KEY_P): pause = not pause

    if not pause: UpdateCamera(camera, CAMERA_ORBITAL.ord)
    # ----------------------------------------------------------------------------------

    # Draw
    # ----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    BeginMode3D(camera)

    DrawModel(model, mapPosition, 1.0, WHITE)

    EndMode3D()

    DrawTextureEx(cubicmap, vec2(screenWidth.float32 - cubicmap.width.float32 * 4.0 - 20, 20.0), 0.0, 4.0, WHITE)
    DrawRectangleLines(screenWidth - cubicmap.width * 4 - 20, 20, cubicmap.width * 4, cubicmap.height * 4, GREEN)

    DrawText("cubicmap image used to", 658, 90, 10, GRAY)
    DrawText("generate map 3d model", 658, 104, 10, GRAY)

    DrawFPS(10, 10)

    EndDrawing()
    # ----------------------------------------------------------------------------------

  # De-Initialization
  # --------------------------------------------------------------------------------------
  UnloadTexture(cubicmap)    # Unload cubicmap texture
  UnloadTexture(texture)     # Unload map texture
  UnloadModel(model)         # Unload map model

  CloseWindow()              # Close window and OpenGL context
  # --------------------------------------------------------------------------------------

rayndlMain: run()
