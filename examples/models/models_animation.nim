## *******************************************************************************************
## *
## *   raylib [models] example - Load 3d model with animations and play them
## *
## *   Example originally created with raylib 2.5, last time updated with raylib 3.5
## *
## *   Example contributed by Culacant (@culacant) and reviewed by Ramon Santamaria (@raysan5)
## *
## *   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
## *   BSD-like license that allows static linking with closed source software
## *
## *   Copyright (c) 2019-2024 Culacant (@culacant) and Ramon Santamaria (@raysan5)
## *
## ********************************************************************************************
## *
## *   NOTE: To export a model from blender, make sure it is not posed, the vertices need to be
## *         in the same position as they would be in edit mode and the scale of your models is
## *         set to 0. Scaling can be done from the export menu.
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

  InitWindow(screenWidth, screenHeight, "raylib [models] example - model animation")

  # Define the camera to look into our 3d world
  var camera = Camera3D()
  camera.position = vec3(10.0, 10.0, 10.0) # Camera position
  camera.target = vec3(0.0, 0.0, 0.0)      # Camera looking at point
  camera.up = vec3(0.0, 1.0, 0.0)          # Camera up vector (rotation towards target)
  camera.fovy = 45.0                       # Camera field-of-view Y
  camera.projection = CAMERA_PERSPECTIVE.ord # Camera mode type

  var model = LoadModel("resources/models/iqm/guy.iqm")                    # Load the animated model mesh and basic data
  var texture = LoadTexture("resources/models/iqm/guytex.png")             # Load model texture and set material
  SetMaterialTexture(model.materials[0], MATERIAL_MAP_DIFFUSE, texture)    # Set model material map texture

  let position = vec3(0.0, 0.0, 0.0)            # Set model position

  # Load animation data
  var animsCount = 0
  var anims = LoadModelAnimations("resources/models/iqm/guyanim.iqm", animsCount)
  var animFrameCounter = 0

  DisableCursor()                    # Catch cursor
  SetTargetFPS(60)                   # Set our game to run at 60 frames-per-second
  # --------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():        # Detect window close button or ESC key
    # Update
    # ----------------------------------------------------------------------------------
    UpdateCamera(camera, CAMERA_FIRST_PERSON.ord)

    # Play animation when spacebar is held down
    if IsKeyDown(KEY_SPACE):
      inc animFrameCounter
      UpdateModelAnimation(model, anims[0], animFrameCounter)
      if animFrameCounter >= anims[0].frameCount: animFrameCounter = 0
    # ----------------------------------------------------------------------------------

    # Draw
    # ----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    BeginMode3D(camera)

    DrawModelEx(model, position, vec3(1.0, 0.0, 0.0), -90.0, vec3(1.0, 1.0, 1.0), WHITE)

    for i in 0 ..< model.boneCount:
      DrawCube(anims[0].framePoses[animFrameCounter][i].translation, 0.2, 0.2, 0.2, RED)

    DrawGrid(10, 1.0)         # Draw a grid

    EndMode3D()

    DrawText("PRESS SPACE to PLAY MODEL ANIMATION", 10, 10, 20, MAROON)
    DrawText("(c) Guy IQM 3D model by @culacant", screenWidth - 200, screenHeight - 20, 10, GRAY)

    EndDrawing()
    # ----------------------------------------------------------------------------------

  # De-Initialization
  # --------------------------------------------------------------------------------------
  UnloadTexture(texture)                     # Unload texture
  UnloadModelAnimations(anims, animsCount)   # Unload model animations data
  UnloadModel(model)                         # Unload model

  CloseWindow()                  # Close window and OpenGL context
  # --------------------------------------------------------------------------------------

rayndlMain: run()
