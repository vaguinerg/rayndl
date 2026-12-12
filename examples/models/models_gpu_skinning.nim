## *******************************************************************************************
## *
## *   raylib [core] example - Doing skinning on the gpu using a vertex shader
## *
## *   Example originally created with raylib 4.5, last time updated with raylib 4.5
## *
## *   Example contributed by Daniel Holden (@orangeduck) and reviewed by Ramon Santamaria (@raysan5)
## *
## *   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
## *   BSD-like license that allows static linking with closed source software
## *
## *   Copyright (c) 2024 Daniel Holden (@orangeduck)
## *
## *   Note: Due to limitations in the Apple OpenGL driver, this feature does not work on MacOS
## *
## ********************************************************************************************
import rayndl

when defined(android):
  const GLSL_VERSION = 100
else: # PLATFORM_DESKTOP
  const GLSL_VERSION = 330

# ------------------------------------------------------------------------------------
# Program main entry point
# ------------------------------------------------------------------------------------
proc run() =
  # Initialization
  # --------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  InitWindow(screenWidth, screenHeight, "raylib [models] example - GPU skinning")

  # Define the camera to look into our 3d world
  var camera = Camera3D()
  camera.position = vec3(5.0, 5.0, 5.0) # Camera position
  camera.target = vec3(0.0, 2.0, 0.0)   # Camera looking at point
  camera.up = vec3(0.0, 1.0, 0.0)       # Camera up vector (rotation towards target)
  camera.fovy = 45.0                    # Camera field-of-view Y
  camera.projection = CAMERA_PERSPECTIVE.ord # Camera projection type

  # Load gltf model
  var characterModel = LoadModel("resources/models/gltf/greenman.glb") # Load character model

  # Load skinning shader
  var skinningShader = LoadShader(TextFormat("resources/shaders/glsl%i/skinning.vs", GLSL_VERSION),
                                  TextFormat("resources/shaders/glsl%i/skinning.fs", GLSL_VERSION))

  # NOTE: rayndl's Material has shaderId instead of a Shader object
  characterModel.materials[1].shaderId = skinningShader.id.int

  # Load gltf model animations
  var animsCount = 0
  var animIndex = 0
  var animCurrentFrame = 0
  var modelAnimations = LoadModelAnimations("resources/models/gltf/greenman.glb", animsCount)

  let position = vec3(0.0, 0.0, 0.0) # Set model position

  DisableCursor()                    # Limit cursor to relative movement inside the window

  SetTargetFPS(60)                   # Set our game to run at 60 frames-per-second
  # --------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():        # Detect window close button or ESC key
    # Update
    # ----------------------------------------------------------------------------------
    UpdateCamera(camera, CAMERA_THIRD_PERSON.ord)

    # Select current animation
    if IsKeyPressed(KEY_T): animIndex = (animIndex + 1) mod animsCount
    elif IsKeyPressed(KEY_G): animIndex = (animIndex + animsCount - 1) mod animsCount

    # Update model animation
    var anim = modelAnimations[animIndex]
    animCurrentFrame = (animCurrentFrame + 1) mod anim.frameCount
    characterModel.transform = MatrixTranslate(position.x, position.y, position.z)
    UpdateModelAnimationBones(characterModel, anim, animCurrentFrame)
    # ----------------------------------------------------------------------------------

    # Draw
    # ----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    BeginMode3D(camera)

    # Draw character mesh, pose calculation is done in shader (GPU skinning)
    DrawMesh(characterModel.meshes[0], characterModel.materials[1], characterModel.transform)

    DrawGrid(10, 1.0)

    EndMode3D()

    DrawText("Use the T/G to switch animation", 10, 10, 20, GRAY)

    EndDrawing()
    # ----------------------------------------------------------------------------------

  # De-Initialization
  # --------------------------------------------------------------------------------------
  UnloadModelAnimations(modelAnimations, animsCount) # Unload model animation
  UnloadModel(characterModel)    # Unload model and meshes/material
  UnloadShader(skinningShader)   # Unload GPU skinning shader

  CloseWindow()                  # Close window and OpenGL context
  # --------------------------------------------------------------------------------------

rayndlMain: run()
