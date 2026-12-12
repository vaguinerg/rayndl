# /*******************************************************************************************
# *
# *   raylib [core] example - 3d camera first person
# *
# *   Example originally created with raylib 1.3, last time updated with raylib 1.3
# *
# *   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
# *   BSD-like license that allows static linking with closed source software
# *
# *   Copyright (c) 2015-2024 Ramon Santamaria (@raysan5)
# *
# ********************************************************************************************/
#
# Translated to Nim for rayndl (raylib API on SDL_GPU).

import rayndl

const MAX_COLUMNS = 20

# NOTE: CameraYaw()/CameraPitch() come from raylib's rcamera.h, which
# rayndl does not provide; the two helpers below are a direct port of
# the rcamera.h implementation using rayndl's raymath commands.
proc GetCameraUp(camera: Camera3D): Vector3 = Vector3Normalize(camera.up)
proc GetCameraRight(camera: Camera3D): Vector3 =
  let forward = Vector3Normalize(Vector3Subtract(camera.target, camera.position))
  Vector3Normalize(Vector3CrossProduct(forward, GetCameraUp(camera)))

proc CameraYaw(camera: var Camera3D, angle: float32, rotateAroundTarget: bool) =
  # Rotation axis
  let up = GetCameraUp(camera)
  # View vector
  var targetPosition = Vector3Subtract(camera.target, camera.position)
  # Rotate view vector around up axis
  targetPosition = Vector3RotateByAxisAngle(targetPosition, up, angle)
  if rotateAroundTarget:
    # Move position relative to target
    camera.position = Vector3Subtract(camera.target, targetPosition)
  else: # rotate around camera.position
    # Move target relative to position
    camera.target = Vector3Add(camera.position, targetPosition)

proc CameraPitch(camera: var Camera3D, angleIn: float32, lockView, rotateAroundTarget, rotateUp: bool) =
  var angle = angleIn
  # Up direction
  let up = GetCameraUp(camera)
  # View vector
  var targetPosition = Vector3Subtract(camera.target, camera.position)
  if lockView:
    # In these camera modes we clamp the Pitch angle
    # to allow only viewing straight up or down.
    # Clamp view up
    var maxAngleUp = Vector3Angle(up, targetPosition)
    maxAngleUp -= 0.001'f32 # avoid numerical errors
    if angle > maxAngleUp: angle = maxAngleUp
    # Clamp view down
    var maxAngleDown = Vector3Angle(Vector3Negate(up), targetPosition)
    maxAngleDown *= -1.0'f32 # downwards angle is negative
    maxAngleDown += 0.001'f32 # avoid numerical errors
    if angle < maxAngleDown: angle = maxAngleDown
  # Rotation axis
  let right = GetCameraRight(camera)
  # Rotate view vector around right axis
  targetPosition = Vector3RotateByAxisAngle(targetPosition, right, angle)
  if rotateAroundTarget:
    # Move position relative to target
    camera.position = Vector3Subtract(camera.target, targetPosition)
  else: # rotate around camera.position
    # Move target relative to position
    camera.target = Vector3Add(camera.position, targetPosition)
  if rotateUp:
    # Rotate up direction around right axis
    camera.up = Vector3RotateByAxisAngle(camera.up, right, angle)

#------------------------------------------------------------------------------------
# Program main entry point
#------------------------------------------------------------------------------------
proc run() =
  # Initialization
  #--------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  InitWindow(screenWidth, screenHeight, "raylib [core] example - 3d camera first person")

  # Define the camera to look into our 3d world (position, target, up vector)
  var camera = Camera3D()
  camera.position = vec3(0.0'f32, 2.0'f32, 4.0'f32)    # Camera position
  camera.target = vec3(0.0'f32, 2.0'f32, 0.0'f32)      # Camera looking at point
  camera.up = vec3(0.0'f32, 1.0'f32, 0.0'f32)          # Camera up vector (rotation towards target)
  camera.fovy = 60.0'f32                                # Camera field-of-view Y
  camera.projection = CAMERA_PERSPECTIVE.ord             # Camera projection type

  var cameraMode = CAMERA_FIRST_PERSON.ord

  # Generates some random columns
  var heights: array[MAX_COLUMNS, float32]
  var positions: array[MAX_COLUMNS, Vector3]
  var colors: array[MAX_COLUMNS, Color]

  for i in 0 ..< MAX_COLUMNS:
    heights[i] = GetRandomValue(1, 12).float32
    positions[i] = vec3(GetRandomValue(-15, 15).float32, heights[i] / 2.0'f32, GetRandomValue(-15, 15).float32)
    colors[i] = color(GetRandomValue(20, 255), GetRandomValue(10, 55), 30, 255)

  DisableCursor()                    # Limit cursor to relative movement inside the window

  SetTargetFPS(60)                   # Set our game to run at 60 frames-per-second
  #--------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():        # Detect window close button or ESC key
    # Update
    #----------------------------------------------------------------------------------
    # Switch camera mode
    if IsKeyPressed(KEY_ONE):
      cameraMode = CAMERA_FREE.ord
      camera.up = vec3(0.0'f32, 1.0'f32, 0.0'f32) # Reset roll

    if IsKeyPressed(KEY_TWO):
      cameraMode = CAMERA_FIRST_PERSON.ord
      camera.up = vec3(0.0'f32, 1.0'f32, 0.0'f32) # Reset roll

    if IsKeyPressed(KEY_THREE):
      cameraMode = CAMERA_THIRD_PERSON.ord
      camera.up = vec3(0.0'f32, 1.0'f32, 0.0'f32) # Reset roll

    if IsKeyPressed(KEY_FOUR):
      cameraMode = CAMERA_ORBITAL.ord
      camera.up = vec3(0.0'f32, 1.0'f32, 0.0'f32) # Reset roll

    # Switch camera projection
    if IsKeyPressed(KEY_P):
      if camera.projection == CAMERA_PERSPECTIVE.ord:
        # Create isometric view
        cameraMode = CAMERA_THIRD_PERSON.ord
        # Note: The target distance is related to the render distance in the orthographic projection
        camera.position = vec3(0.0'f32, 2.0'f32, -100.0'f32)
        camera.target = vec3(0.0'f32, 2.0'f32, 0.0'f32)
        camera.up = vec3(0.0'f32, 1.0'f32, 0.0'f32)
        camera.projection = CAMERA_ORTHOGRAPHIC.ord
        camera.fovy = 20.0'f32 # near plane width in CAMERA_ORTHOGRAPHIC
        CameraYaw(camera, -135 * DEG2RAD, true)
        CameraPitch(camera, -45 * DEG2RAD, true, true, false)
      elif camera.projection == CAMERA_ORTHOGRAPHIC.ord:
        # Reset to default view
        cameraMode = CAMERA_THIRD_PERSON.ord
        camera.position = vec3(0.0'f32, 2.0'f32, 10.0'f32)
        camera.target = vec3(0.0'f32, 2.0'f32, 0.0'f32)
        camera.up = vec3(0.0'f32, 1.0'f32, 0.0'f32)
        camera.projection = CAMERA_PERSPECTIVE.ord
        camera.fovy = 60.0'f32

    # Update camera computes movement internally depending on the camera mode
    # Some default standard keyboard/mouse inputs are hardcoded to simplify use
    # For advance camera controls, it's reecommended to compute camera movement manually
    UpdateCamera(camera, cameraMode)                  # Update camera

    #[
        // Camera PRO usage example (EXPERIMENTAL)
        // This new camera function allows custom movement/rotation values to be directly provided
        // as input parameters, with this approach, rcamera module is internally independent of raylib inputs
        UpdateCameraPro(&camera,
            (Vector3){
                (IsKeyDown(KEY_W) || IsKeyDown(KEY_UP))*0.1f -      // Move forward-backward
                (IsKeyDown(KEY_S) || IsKeyDown(KEY_DOWN))*0.1f,
                (IsKeyDown(KEY_D) || IsKeyDown(KEY_RIGHT))*0.1f -   // Move right-left
                (IsKeyDown(KEY_A) || IsKeyDown(KEY_LEFT))*0.1f,
                0.0f                                                // Move up-down
            },
            (Vector3){
                GetMouseDelta().x*0.05f,                            // Rotation: yaw
                GetMouseDelta().y*0.05f,                            // Rotation: pitch
                0.0f                                                // Rotation: roll
            },
            GetMouseWheelMove()*2.0f);                              // Move to target (zoom)
    ]#
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    BeginMode3D(camera)

    DrawPlane(vec3(0.0'f32, 0.0'f32, 0.0'f32), vec2(32.0'f32, 32.0'f32), LIGHTGRAY) # Draw ground
    DrawCube(vec3(-16.0'f32, 2.5'f32, 0.0'f32), 1.0'f32, 5.0'f32, 32.0'f32, BLUE)     # Draw a blue wall
    DrawCube(vec3(16.0'f32, 2.5'f32, 0.0'f32), 1.0'f32, 5.0'f32, 32.0'f32, LIME)      # Draw a green wall
    DrawCube(vec3(0.0'f32, 2.5'f32, 16.0'f32), 32.0'f32, 5.0'f32, 1.0'f32, GOLD)      # Draw a yellow wall

    # Draw some cubes around
    for i in 0 ..< MAX_COLUMNS:
      DrawCube(positions[i], 2.0'f32, heights[i], 2.0'f32, colors[i])
      DrawCubeWires(positions[i], 2.0'f32, heights[i], 2.0'f32, MAROON)

    # Draw player cube
    if cameraMode == CAMERA_THIRD_PERSON.ord:
      DrawCube(camera.target, 0.5'f32, 0.5'f32, 0.5'f32, PURPLE)
      DrawCubeWires(camera.target, 0.5'f32, 0.5'f32, 0.5'f32, DARKPURPLE)

    EndMode3D()

    # Draw info boxes
    DrawRectangle(5, 5, 330, 100, Fade(SKYBLUE, 0.5'f32))
    DrawRectangleLines(5, 5, 330, 100, BLUE)

    DrawText("Camera controls:", 15, 15, 10, BLACK)
    DrawText("- Move keys: W, A, S, D, Space, Left-Ctrl", 15, 30, 10, BLACK)
    DrawText("- Look around: arrow keys or mouse", 15, 45, 10, BLACK)
    DrawText("- Camera mode keys: 1, 2, 3, 4", 15, 60, 10, BLACK)
    DrawText("- Zoom keys: num-plus, num-minus or mouse scroll", 15, 75, 10, BLACK)
    DrawText("- Camera projection key: P", 15, 90, 10, BLACK)

    DrawRectangle(600, 5, 195, 100, Fade(SKYBLUE, 0.5'f32))
    DrawRectangleLines(600, 5, 195, 100, BLUE)

    DrawText("Camera status:", 610, 15, 10, BLACK)
    DrawText(TextFormat("- Mode: %s", if cameraMode == CAMERA_FREE.ord: "FREE"
                                      elif cameraMode == CAMERA_FIRST_PERSON.ord: "FIRST_PERSON"
                                      elif cameraMode == CAMERA_THIRD_PERSON.ord: "THIRD_PERSON"
                                      elif cameraMode == CAMERA_ORBITAL.ord: "ORBITAL" else: "CUSTOM"), 610, 30, 10, BLACK)
    DrawText(TextFormat("- Projection: %s", if camera.projection == CAMERA_PERSPECTIVE.ord: "PERSPECTIVE"
                                            elif camera.projection == CAMERA_ORTHOGRAPHIC.ord: "ORTHOGRAPHIC" else: "CUSTOM"), 610, 45, 10, BLACK)
    DrawText(TextFormat("- Position: (%06.3f, %06.3f, %06.3f)", camera.position.x, camera.position.y, camera.position.z), 610, 60, 10, BLACK)
    DrawText(TextFormat("- Target: (%06.3f, %06.3f, %06.3f)", camera.target.x, camera.target.y, camera.target.z), 610, 75, 10, BLACK)
    DrawText(TextFormat("- Up: (%06.3f, %06.3f, %06.3f)", camera.up.x, camera.up.y, camera.up.z), 610, 90, 10, BLACK)

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  CloseWindow()        # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
