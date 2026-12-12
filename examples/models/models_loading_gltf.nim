## *******************************************************************************************
## *
## *   raylib [models] example - loading gltf with animations
## *
## *   LIMITATIONS:
## *     - Only supports 1 armature per file, and skips loading it if there are multiple armatures
## *     - Only supports linear interpolation (default method in Blender when checked
## *       "Always Sample Animations" when exporting a GLTF file)
## *     - Only supports translation/rotation/scale animation channel.path,
## *       weights not considered (i.e. morph targets)
## *
## *   Example originally created with raylib 3.7, last time updated with raylib 4.2
## *
## *   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
## *   BSD-like license that allows static linking with closed source software
## *
## *   Copyright (c) 2020-2024 Ramon Santamaria (@raysan5)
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

  InitWindow(screenWidth, screenHeight, "raylib [models] example - loading gltf animations")

  # Define the camera to look into our 3d world
  var camera = Camera3D()
  camera.position = vec3(6.0, 6.0, 6.0)    # Camera position
  camera.target = vec3(0.0, 2.0, 0.0)      # Camera looking at point
  camera.up = vec3(0.0, 1.0, 0.0)          # Camera up vector (rotation towards target)
  camera.fovy = 45.0                       # Camera field-of-view Y
  camera.projection = CAMERA_PERSPECTIVE.ord # Camera projection type

  # Load gltf model
  var model = LoadModel("resources/models/gltf/robot.glb")
  let position = vec3(0.0, 0.0, 0.0) # Set model position

  # Load gltf model animations
  var animsCount = 0
  var animIndex = 0
  var animCurrentFrame = 0
  var modelAnimations = LoadModelAnimations("resources/models/gltf/robot.glb", animsCount)

  SetTargetFPS(60)                   # Set our game to run at 60 frames-per-second
  # --------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():        # Detect window close button or ESC key
    # Update
    # ----------------------------------------------------------------------------------
    UpdateCamera(camera, CAMERA_ORBITAL.ord)

    # Select current animation
    if IsMouseButtonPressed(MOUSE_BUTTON_RIGHT): animIndex = (animIndex + 1) mod animsCount
    elif IsMouseButtonPressed(MOUSE_BUTTON_LEFT): animIndex = (animIndex + animsCount - 1) mod animsCount

    # Update model animation
    var anim = modelAnimations[animIndex]
    animCurrentFrame = (animCurrentFrame + 1) mod anim.frameCount
    UpdateModelAnimation(model, anim, animCurrentFrame)
    # ----------------------------------------------------------------------------------

    # Draw
    # ----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    BeginMode3D(camera)
    DrawModel(model, position, 1.0, WHITE)    # Draw animated model
    DrawGrid(10, 1.0)
    EndMode3D()

    DrawText("Use the LEFT/RIGHT mouse buttons to switch animation", 10, 10, 20, GRAY)
    DrawText(TextFormat("Animation: %s", anim.name), 10, GetScreenHeight() - 20, 10, DARKGRAY)

    EndDrawing()
    # ----------------------------------------------------------------------------------

  # De-Initialization
  # --------------------------------------------------------------------------------------
  UnloadModel(model)         # Unload model and meshes/material

  CloseWindow()              # Close window and OpenGL context
  # --------------------------------------------------------------------------------------

rayndlMain: run()
