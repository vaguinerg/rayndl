## *******************************************************************************************
## *
## *   raylib [core] example - Using bones as socket for calculating the positioning of something
## *
## *   Example originally created with raylib 4.5, last time updated with raylib 4.5
## *
## *   Example contributed by iP (@ipzaur) and reviewed by Ramon Santamaria (@raysan5)
## *
## *   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
## *   BSD-like license that allows static linking with closed source software
## *
## *   Copyright (c) 2024 iP (@ipzaur)
## *
## ********************************************************************************************
import rayndl

const BONE_SOCKETS = 3
const BONE_SOCKET_HAT = 0
const BONE_SOCKET_HAND_R = 1
const BONE_SOCKET_HAND_L = 2

# ------------------------------------------------------------------------------------
# Program main entry point
# ------------------------------------------------------------------------------------
proc run() =
  # Initialization
  # --------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  InitWindow(screenWidth, screenHeight, "raylib [models] example - bone socket")

  # Define the camera to look into our 3d world
  var camera = Camera3D()
  camera.position = vec3(5.0, 5.0, 5.0) # Camera position
  camera.target = vec3(0.0, 2.0, 0.0)   # Camera looking at point
  camera.up = vec3(0.0, 1.0, 0.0)       # Camera up vector (rotation towards target)
  camera.fovy = 45.0                    # Camera field-of-view Y
  camera.projection = CAMERA_PERSPECTIVE.ord # Camera projection type

  # Load gltf model
  var characterModel = LoadModel("resources/models/gltf/greenman.glb") # Load character model
  var equipModel: array[BONE_SOCKETS, Model] = [
    LoadModel("resources/models/gltf/greenman_hat.glb"),    # Index for the hat model is the same as BONE_SOCKET_HAT
    LoadModel("resources/models/gltf/greenman_sword.glb"),  # Index for the sword model is the same as BONE_SOCKET_HAND_R
    LoadModel("resources/models/gltf/greenman_shield.glb")  # Index for the shield model is the same as BONE_SOCKET_HAND_L
  ]

  var showEquip = [true, true, true]   # Toggle on/off equip

  # Load gltf model animations
  var animsCount = 0
  var animIndex = 0
  var animCurrentFrame = 0
  var modelAnimations = LoadModelAnimations("resources/models/gltf/greenman.glb", animsCount)

  # indices of bones for sockets
  var boneSocketIndex: array[BONE_SOCKETS, int] = [-1, -1, -1]

  # search bones for sockets
  for i in 0 ..< characterModel.boneCount:
    if TextIsEqual(characterModel.bones[i].name, "socket_hat"):
      boneSocketIndex[BONE_SOCKET_HAT] = i
      continue

    if TextIsEqual(characterModel.bones[i].name, "socket_hand_R"):
      boneSocketIndex[BONE_SOCKET_HAND_R] = i
      continue

    if TextIsEqual(characterModel.bones[i].name, "socket_hand_L"):
      boneSocketIndex[BONE_SOCKET_HAND_L] = i
      continue

  let position = vec3(0.0, 0.0, 0.0) # Set model position
  var angle = 0                      # Set angle for rotate character

  DisableCursor()                    # Limit cursor to relative movement inside the window

  SetTargetFPS(60)                   # Set our game to run at 60 frames-per-second
  # --------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():        # Detect window close button or ESC key
    # Update
    # ----------------------------------------------------------------------------------
    UpdateCamera(camera, CAMERA_THIRD_PERSON.ord)

    # Rotate character
    if IsKeyDown(KEY_F): angle = (angle + 1) mod 360
    elif IsKeyDown(KEY_H): angle = (360 + angle - 1) mod 360

    # Select current animation
    if IsKeyPressed(KEY_T): animIndex = (animIndex + 1) mod animsCount
    elif IsKeyPressed(KEY_G): animIndex = (animIndex + animsCount - 1) mod animsCount

    # Toggle shown of equip
    if IsKeyPressed(KEY_ONE): showEquip[BONE_SOCKET_HAT] = not showEquip[BONE_SOCKET_HAT]
    if IsKeyPressed(KEY_TWO): showEquip[BONE_SOCKET_HAND_R] = not showEquip[BONE_SOCKET_HAND_R]
    if IsKeyPressed(KEY_THREE): showEquip[BONE_SOCKET_HAND_L] = not showEquip[BONE_SOCKET_HAND_L]

    # Update model animation
    var anim = modelAnimations[animIndex]
    animCurrentFrame = (animCurrentFrame + 1) mod anim.frameCount
    UpdateModelAnimation(characterModel, anim, animCurrentFrame)
    # ----------------------------------------------------------------------------------

    # Draw
    # ----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    BeginMode3D(camera)
    # Draw character
    let characterRotate = QuaternionFromAxisAngle(vec3(0.0, 1.0, 0.0), angle.float32 * DEG2RAD)
    characterModel.transform = MatrixMultiply(QuaternionToMatrix(characterRotate), MatrixTranslate(position.x, position.y, position.z))
    UpdateModelAnimation(characterModel, anim, animCurrentFrame)
    DrawMesh(characterModel.meshes[0], characterModel.materials[1], characterModel.transform)

    # Draw equipments (hat, sword, shield)
    for i in 0 ..< BONE_SOCKETS:
      if not showEquip[i]: continue

      let transform = anim.framePoses[animCurrentFrame][boneSocketIndex[i]]
      let inRotation = characterModel.bindPose[boneSocketIndex[i]].rotation
      let outRotation = transform.rotation

      # Calculate socket rotation (angle between bone in initial pose and same bone in current animation frame)
      let rotate = QuaternionMultiply(outRotation, QuaternionInvert(inRotation))
      var matrixTransform = QuaternionToMatrix(rotate)
      # Translate socket to its position in the current animation
      matrixTransform = MatrixMultiply(matrixTransform, MatrixTranslate(transform.translation.x, transform.translation.y, transform.translation.z))
      # Transform the socket using the transform of the character (angle and translate)
      matrixTransform = MatrixMultiply(matrixTransform, characterModel.transform)

      # Draw mesh at socket position with socket angle rotation
      DrawMesh(equipModel[i].meshes[0], equipModel[i].materials[1], matrixTransform)

    DrawGrid(10, 1.0)
    EndMode3D()

    DrawText("Use the T/G to switch animation", 10, 10, 20, GRAY)
    DrawText("Use the F/H to rotate character left/right", 10, 35, 20, GRAY)
    DrawText("Use the 1,2,3 to toggle shown of hat, sword and shield", 10, 60, 20, GRAY)

    EndDrawing()
    # ----------------------------------------------------------------------------------

  # De-Initialization
  # --------------------------------------------------------------------------------------
  UnloadModelAnimations(modelAnimations, animsCount)
  UnloadModel(characterModel)         # Unload character model and meshes/material

  # Unload equipment model and meshes/material
  for i in 0 ..< BONE_SOCKETS: UnloadModel(equipModel[i])

  CloseWindow()              # Close window and OpenGL context
  # --------------------------------------------------------------------------------------

rayndlMain: run()
