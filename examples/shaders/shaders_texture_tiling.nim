## raylib [shaders] example - texture tiling
##
## Example demonstrates how to tile a texture on a 3D model using raylib.
##
## Example contributed by Luis Almeida (@luis605) and reviewed by Ramon Santamaria (@raysan5)
##
## Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
## BSD-like license that allows static linking with closed source software
##
## Copyright (c) 2023 Luis Almeida (@luis605)
import rayndl

const GLSL_VERSION = 330  # PLATFORM_DESKTOP (100 on Android/Web in the C original)

proc run() =
  # Initialization
  #--------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  InitWindow(screenWidth, screenHeight, "raylib [shaders] example - texture tiling")

  # Define the camera to look into our 3d world
  var camera = Camera3D(position: vec3(4.0, 4.0, 4.0),   # Camera position
                        target: vec3(0.0, 0.5, 0.0),     # Camera looking at point
                        up: vec3(0.0, 1.0, 0.0),         # Camera up vector (rotation towards target)
                        fovy: 45.0,                      # Camera field-of-view Y
                        projection: CAMERA_PERSPECTIVE.ord)  # Camera projection type

  # Load a cube model
  var cube = GenMeshCube(1.0, 1.0, 1.0)
  var model = LoadModelFromMesh(cube)

  # Load a texture and assign to cube model
  var texture = LoadTexture("resources/cubicmap_atlas.png")
  model.materials[0].maps[MATERIAL_MAP_DIFFUSE.ord].texture = texture

  # Set the texture tiling using a shader
  let tiling = vec2(3.0, 3.0)
  var shader = LoadShader("", TextFormat("resources/shaders/glsl%i/tiling.fs", GLSL_VERSION))
  SetShaderValue(shader, GetShaderLocation(shader, "tiling"), tiling)
  model.materials[0].shaderId = shader.id.int  # rayndl: Material stores shaderId

  DisableCursor()                    # Limit cursor to relative movement inside the window

  SetTargetFPS(60)                   # Set our game to run at 60 frames-per-second
  #--------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():     # Detect window close button or ESC key
    # Update
    #----------------------------------------------------------------------------------
    UpdateCamera(camera, CAMERA_FREE.ord)

    if IsKeyPressed(KEY_Z): camera.target = vec3(0.0, 0.5, 0.0)
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    BeginMode3D(camera)

    BeginShaderMode(shader)
    DrawModel(model, vec3(0.0, 0.0, 0.0), 2.0, WHITE)
    EndShaderMode()

    DrawGrid(10, 1.0)

    EndMode3D()

    DrawText("Use mouse to rotate the camera", 10, 10, 20, DARKGRAY)

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  UnloadModel(model)         # Unload model
  UnloadShader(shader)       # Unload shader
  UnloadTexture(texture)     # Unload texture

  CloseWindow()              # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
