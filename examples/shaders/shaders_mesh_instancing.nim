## raylib [shaders] example - Mesh instancing
##
## Example originally created with raylib 3.7, last time updated with raylib 4.2
##
## Example contributed by @seanpringle and reviewed by Max (@moliad) and Ramon Santamaria (@raysan5)
##
## Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
## BSD-like license that allows static linking with closed source software
##
## Copyright (c) 2020-2024 @seanpringle, Max (@moliad) and Ramon Santamaria (@raysan5)
import rayndl
import ./rlights

const GLSL_VERSION = 330  # PLATFORM_DESKTOP (100 on Android/Web in the C original)

const MAX_INSTANCES = 10000

proc run() =
  # Initialization
  #--------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  InitWindow(screenWidth, screenHeight, "raylib [shaders] example - mesh instancing")

  # Define the camera to look into our 3d world
  var camera = Camera3D(position: vec3(-125.0, 125.0, -125.0),  # Camera position
                        target: vec3(0.0, 0.0, 0.0),            # Camera looking at point
                        up: vec3(0.0, 1.0, 0.0),                # Camera up vector (rotation towards target)
                        fovy: 45.0,                             # Camera field-of-view Y
                        projection: CAMERA_PERSPECTIVE.ord)     # Camera projection type

  # Define mesh to be instanced
  var cube = GenMeshCube(1.0, 1.0, 1.0)

  # Define transforms to be uploaded to GPU for instances
  var transforms = newSeq[Matrix](MAX_INSTANCES)  # Pre-multiplied transformations passed to rlgl

  # Translate and rotate cubes randomly
  for i in 0 ..< MAX_INSTANCES:
    let translation = MatrixTranslate(GetRandomValue(-50, 50).float32,
                                      GetRandomValue(-50, 50).float32,
                                      GetRandomValue(-50, 50).float32)
    let axis = Vector3Normalize(vec3(GetRandomValue(0, 360).float32,
                                     GetRandomValue(0, 360).float32,
                                     GetRandomValue(0, 360).float32))
    let angle = GetRandomValue(0, 10).float32 * DEG2RAD
    let rotation = MatrixRotate(axis, angle)

    transforms[i] = MatrixMultiply(rotation, translation)

  # Load lighting shader
  var shader = LoadShader(TextFormat("resources/shaders/glsl%i/lighting_instancing.vs", GLSL_VERSION),
                          TextFormat("resources/shaders/glsl%i/lighting.fs", GLSL_VERSION))
  # NOTE: in C, Shader.locs is a fixed array; in Nim it is a seq and a
  # failed LoadShader leaves it empty, so size it before indexing.
  shader.locs.setLen(RL_MAX_SHADER_LOCATIONS)
  # Get shader locations
  shader.locs[SHADER_LOC_MATRIX_MVP.ord] = GetShaderLocation(shader, "mvp")
  shader.locs[SHADER_LOC_VECTOR_VIEW.ord] = GetShaderLocation(shader, "viewPos")
  shader.locs[SHADER_LOC_MATRIX_MODEL.ord] = GetShaderLocationAttrib(shader, "instanceTransform")

  # Set shader value: ambient light level
  let ambientLoc = GetShaderLocation(shader, "ambient")
  SetShaderValue(shader, ambientLoc, vec4(0.2, 0.2, 0.2, 1.0))

  # Create one light
  discard CreateLight(LIGHT_DIRECTIONAL.ord, vec3(50.0, 50.0, 0.0), Vector3Zero(), WHITE, shader)

  # NOTE: We are assigning the intancing shader to material.shader
  # to be used on mesh drawing with DrawMeshInstanced()
  # NOTE: rayndl's Material stores shaderId instead of a Shader object
  var matInstances = LoadMaterialDefault()
  matInstances.shaderId = shader.id.int
  matInstances.maps[MATERIAL_MAP_DIFFUSE.ord].color = RED

  # Load default material (using raylib intenral default shader) for non-instanced mesh drawing
  # WARNING: Default shader enables vertex color attribute BUT GenMeshCube() does not generate vertex colors, so,
  # when drawing the color attribute is disabled and a default color value is provided as input for thevertex attribute
  var matDefault = LoadMaterialDefault()
  matDefault.maps[MATERIAL_MAP_DIFFUSE.ord].color = BLUE

  SetTargetFPS(60)                   # Set our game to run at 60 frames-per-second
  #--------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():     # Detect window close button or ESC key
    # Update
    #----------------------------------------------------------------------------------
    UpdateCamera(camera, CAMERA_ORBITAL.ord)

    # Update the light shader with the camera view position
    SetShaderValue(shader, shader.locs[SHADER_LOC_VECTOR_VIEW.ord], camera.position)
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    BeginMode3D(camera)

    # Draw cube mesh with default material (BLUE)
    DrawMesh(cube, matDefault, MatrixTranslate(-10.0, 0.0, 0.0))

    # Draw meshes instanced using material containing instancing shader (RED + lighting),
    # transforms[] for the instances should be provided, they are dynamically
    # updated in GPU every frame, so we can animate the different mesh instances
    DrawMeshInstanced(cube, matInstances, transforms, MAX_INSTANCES)

    # Draw cube mesh with default material (BLUE)
    DrawMesh(cube, matDefault, MatrixTranslate(10.0, 0.0, 0.0))

    EndMode3D()

    DrawFPS(10, 10)

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  # transforms is GC-managed in Nim (RL_FREE in the C original)

  CloseWindow()                      # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
