## raylib [shaders] example - Simple shader mask
##
## Example originally created with raylib 2.5, last time updated with raylib 3.7
##
## Example contributed by Chris Camacho (@chriscamacho) and reviewed by Ramon Santamaria (@raysan5)
##
## Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
## BSD-like license that allows static linking with closed source software
##
## Copyright (c) 2019-2024 Chris Camacho (@chriscamacho) and Ramon Santamaria (@raysan5)
##
##
## After a model is loaded it has a default material, this material can be
## modified in place rather than creating one from scratch...
## While all of the maps have particular names, they can be used for any purpose
## except for three maps that are applied as cubic maps (see below)
import rayndl

const GLSL_VERSION = 330  # PLATFORM_DESKTOP (100 on Android/Web in the C original)

proc run() =
  # Initialization
  #--------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  InitWindow(screenWidth, screenHeight, "raylib [shaders] example - simple shader mask")

  # Define the camera to look into our 3d world
  var camera = Camera3D(position: vec3(0.0, 1.0, 2.0),   # Camera position
                        target: vec3(0.0, 0.0, 0.0),     # Camera looking at point
                        up: vec3(0.0, 1.0, 0.0),         # Camera up vector (rotation towards target)
                        fovy: 45.0,                      # Camera field-of-view Y
                        projection: CAMERA_PERSPECTIVE.ord)  # Camera projection type

  # Define our three models to show the shader on
  var torus = GenMeshTorus(0.3, 1, 16, 32)
  var model1 = LoadModelFromMesh(torus)

  var cube = GenMeshCube(0.8, 0.8, 0.8)
  var model2 = LoadModelFromMesh(cube)

  # Generate model to be shaded just to see the gaps in the other two
  var sphere = GenMeshSphere(1, 16, 16)
  var model3 = LoadModelFromMesh(sphere)

  # Load the shader
  var shader = LoadShader("", TextFormat("resources/shaders/glsl%i/mask.fs", GLSL_VERSION))

  # Load and apply the diffuse texture (colour map)
  var texDiffuse = LoadTexture("resources/plasma.png")
  model1.materials[0].maps[MATERIAL_MAP_DIFFUSE.ord].texture = texDiffuse
  model2.materials[0].maps[MATERIAL_MAP_DIFFUSE.ord].texture = texDiffuse

  # Using MATERIAL_MAP_EMISSION as a spare slot to use for 2nd texture
  # NOTE: Don't use MATERIAL_MAP_IRRADIANCE, MATERIAL_MAP_PREFILTER or  MATERIAL_MAP_CUBEMAP as they are bound as cube maps
  var texMask = LoadTexture("resources/mask.png")
  model1.materials[0].maps[MATERIAL_MAP_EMISSION.ord].texture = texMask
  model2.materials[0].maps[MATERIAL_MAP_EMISSION.ord].texture = texMask
  # NOTE: in C, Shader.locs is a fixed array; in Nim it is a seq and a
  # failed LoadShader leaves it empty, so size it before indexing.
  shader.locs.setLen(RL_MAX_SHADER_LOCATIONS)
  shader.locs[SHADER_LOC_MAP_EMISSION.ord] = GetShaderLocation(shader, "mask")

  # Frame is incremented each frame to animate the shader
  let shaderFrame = GetShaderLocation(shader, "frame")

  # Apply the shader to the two models
  # NOTE: rayndl's Material stores shaderId instead of a Shader object
  model1.materials[0].shaderId = shader.id.int
  model2.materials[0].shaderId = shader.id.int

  var framesCounter = 0
  var rotation = vec3(0, 0, 0)           # Model rotation angles

  DisableCursor()                    # Limit cursor to relative movement inside the window
  SetTargetFPS(60)                   # Set  to run at 60 frames-per-second
  #--------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():     # Detect window close button or ESC key
    # Update
    #----------------------------------------------------------------------------------
    UpdateCamera(camera, CAMERA_FIRST_PERSON.ord)

    inc framesCounter
    rotation.x += 0.01'f32
    rotation.y += 0.005'f32
    rotation.z -= 0.0025'f32

    # Send frames counter to shader for animation
    SetShaderValue(shader, shaderFrame, framesCounter.int32)

    # Rotate one of the models
    model1.transform = MatrixRotateXYZ(rotation)
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(DARKBLUE)

    BeginMode3D(camera)

    DrawModel(model1, vec3(0.5, 0.0, 0.0), 1, WHITE)
    DrawModelEx(model2, vec3(-0.5, 0.0, 0.0), vec3(1.0, 1.0, 0.0), 50, vec3(1.0, 1.0, 1.0), WHITE)
    DrawModel(model3, vec3(0.0, 0.0, -1.5), 1, WHITE)
    DrawGrid(10, 1.0)        # Draw a grid

    EndMode3D()

    DrawRectangle(16, 698, MeasureText(TextFormat("Frame: %i", framesCounter), 20) + 8, 42, BLUE)
    DrawText(TextFormat("Frame: %i", framesCounter), 20, 700, 20, WHITE)

    DrawFPS(10, 10)

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  UnloadModel(model1)
  UnloadModel(model2)
  UnloadModel(model3)

  UnloadTexture(texDiffuse)  # Unload default diffuse texture
  UnloadTexture(texMask)     # Unload texture mask

  UnloadShader(shader)       # Unload shader

  CloseWindow()              # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
