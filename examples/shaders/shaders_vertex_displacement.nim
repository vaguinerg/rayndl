## raylib [shaders] example - Vertex displacement
##
## Example originally created with raylib 5.0, last time updated with raylib 4.5
##
## Example contributed by <Alex ZH> (@ZzzhHe) and reviewed by Ramon Santamaria (@raysan5)
##
## Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
## BSD-like license that allows static linking with closed source software
##
## Copyright (c) 2023 <Alex ZH> (@ZzzhHe)
import rayndl

# NOTE (rayndl adaptation): the C original includes raylib's simple
# examples/shaders/rlights.h helper but never creates a light with
# it (the displacement shader does its own shading), so there is
# nothing to migrate to rayndl's complete rlights module (RLG_*)
# here; the unused include is simply dropped.

const GLSL_VERSION = 330  # PLATFORM_DESKTOP (100 on Android/Web in the C original)

proc run() =
  # Initialization
  #--------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  InitWindow(screenWidth, screenHeight, "raylib [shaders] example - vertex displacement")

  # set up camera
  var camera = Camera3D(position: vec3(20.0, 5.0, -20.0),
                        target: vec3(0.0, 0.0, 0.0),
                        up: vec3(0.0, 1.0, 0.0),
                        fovy: 60.0,
                        projection: CAMERA_PERSPECTIVE.ord)

  # Load vertex and fragment shaders
  var shader = LoadShader(
      TextFormat("resources/shaders/glsl%i/vertex_displacement.vs", GLSL_VERSION),
      TextFormat("resources/shaders/glsl%i/vertex_displacement.fs", GLSL_VERSION))

  # Load perlin noise texture
  var perlinNoiseImage = GenImagePerlinNoise(512, 512, 0, 0, 1.0)
  var perlinNoiseMap = LoadTextureFromImage(perlinNoiseImage)
  UnloadImage(perlinNoiseImage)

  # Set shader uniform location
  let perlinNoiseMapLoc = GetShaderLocation(shader, "perlinNoiseMap")
  rlEnableShader(shader.id)
  rlActiveTextureSlot(1)
  rlEnableTexture(perlinNoiseMap.id)
  rlSetUniformSampler(perlinNoiseMapLoc, 1)

  # Create a plane mesh and model
  var planeMesh = GenMeshPlane(50, 50, 50, 50)
  var planeModel = LoadModelFromMesh(planeMesh)
  # Set plane model material
  planeModel.materials[0].shaderId = shader.id.int  # rayndl: Material stores shaderId

  var time = 0.0'f32

  SetTargetFPS(60)
  #--------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():     # Detect window close button or ESC key
    # Update
    #----------------------------------------------------------------------------------
    UpdateCamera(camera, CAMERA_FREE.ord) # Update camera

    time += GetFrameTime() # Update time variable
    SetShaderValue(shader, GetShaderLocation(shader, "time"), time) # Send time value to shader

    # Draw
    #----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    BeginMode3D(camera)

    BeginShaderMode(shader)
    # Draw plane model
    DrawModel(planeModel, vec3(0.0, 0.0, 0.0), 1.0, color(255, 255, 255, 255))
    EndShaderMode()

    EndMode3D()

    DrawText("Vertex displacement", 10, 10, 20, DARKGRAY)
    DrawFPS(10, 40)

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  UnloadShader(shader)
  UnloadModel(planeModel)
  UnloadTexture(perlinNoiseMap)

  CloseWindow()        # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
