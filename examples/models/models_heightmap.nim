## *******************************************************************************************
## *
## *   raylib [models] example - Heightmap loading and drawing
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

  InitWindow(screenWidth, screenHeight, "raylib [models] example - heightmap loading and drawing")

  # Define our custom camera to look into our 3d world
  var camera = Camera3D()
  camera.position = vec3(18.0, 21.0, 18.0)     # Camera position
  camera.target = vec3(0.0, 0.0, 0.0)          # Camera looking at point
  camera.up = vec3(0.0, 1.0, 0.0)              # Camera up vector (rotation towards target)
  camera.fovy = 45.0                           # Camera field-of-view Y
  camera.projection = CAMERA_PERSPECTIVE.ord   # Camera projection type

  var image = LoadImage("resources/heightmap.png")     # Load heightmap image (RAM)
  var texture = LoadTextureFromImage(image)            # Convert image to texture (VRAM)

  var mesh = GenMeshHeightmap(image, vec3(16, 8, 16)) # Generate heightmap mesh (RAM and VRAM)
  var model = LoadModelFromMesh(mesh)                  # Load model from generated mesh

  model.materials[0].maps[MATERIAL_MAP_DIFFUSE.ord].texture = texture # Set map diffuse texture
  let mapPosition = vec3(-8.0, 0.0, -8.0)           # Define model position

  UnloadImage(image)             # Unload heightmap image from RAM, already uploaded to VRAM

  SetTargetFPS(60)               # Set our game to run at 60 frames-per-second
  # --------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():    # Detect window close button or ESC key
    # Update
    # ----------------------------------------------------------------------------------
    UpdateCamera(camera, CAMERA_ORBITAL.ord)
    # ----------------------------------------------------------------------------------

    # Draw
    # ----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    BeginMode3D(camera)

    DrawModel(model, mapPosition, 1.0, RED)

    DrawGrid(20, 1.0)

    EndMode3D()

    DrawTexture(texture, screenWidth - texture.width - 20, 20, WHITE)
    DrawRectangleLines(screenWidth - texture.width - 20, 20, texture.width, texture.height, GREEN)

    DrawFPS(10, 10)

    EndDrawing()
    # ----------------------------------------------------------------------------------

  # De-Initialization
  # --------------------------------------------------------------------------------------
  UnloadTexture(texture)     # Unload texture
  UnloadModel(model)         # Unload model

  CloseWindow()              # Close window and OpenGL context
  # --------------------------------------------------------------------------------------

rayndlMain: run()
