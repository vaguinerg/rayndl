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

# NOTE (rayndl adaptation): the C original includes raylib's simple
# examples/shaders/rlights.h helper (CreateLight feeding a
# hand-written instancing+lighting shader). This translation uses
# rayndl's complete rlights module instead (the Bigfoot71 RLG_* API
# exported by `import rayndl`): the directional light lives in the
# RLG context and the instances are drawn with
# RLG_DrawMeshInstanced, the module's instanced counterpart of
# RLG_DrawMesh, so there is no instancing shader file to load.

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

  # Init light system
  let rlgCtx = RLG_CreateContext()
  RLG_SetContext(rlgCtx)

  # Ambient light level (0.2, as in the original)
  RLG_SetAmbientColor(color(51, 51, 51, 255))

  # Create one light (directional, from (50, 50, 0) towards origin)
  RLG_UseLight(0, true)
  RLG_SetLightType(0, RLG_DIRLIGHT)
  RLG_SetLightVec3(0, RLG_LIGHT_POSITION, vec3(50.0, 50.0, 0.0))
  RLG_SetLightTargetV(0, Vector3Zero())
  RLG_SetLightColor(0, WHITE)
  # The simple shader gamma-corrected its output; RLG's PBR
  # lighting needs more energy for a similar brightness.
  RLG_SetLightValue(0, RLG_LIGHT_ENERGY, 2.5)

  # Material for the instanced mesh drawing with
  # RLG_DrawMeshInstanced() (RED + lighting)
  var matInstances = LoadMaterialDefault()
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

    # Update the light system with the camera view position
    RLG_SetViewPositionV(camera.position)
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    BeginMode3D(camera)

    # Draw cube mesh with default material (BLUE)
    DrawMesh(cube, matDefault, MatrixTranslate(-10.0, 0.0, 0.0))

    # Draw meshes instanced with the RLG lighting shader (RED + lighting),
    # transforms[] for the instances should be provided, they are dynamically
    # updated in GPU every frame, so we can animate the different mesh instances
    RLG_DrawMeshInstanced(cube, matInstances, transforms)

    # Draw cube mesh with default material (BLUE)
    DrawMesh(cube, matDefault, MatrixTranslate(10.0, 0.0, 0.0))

    EndMode3D()

    DrawFPS(10, 10)

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  # transforms is GC-managed in Nim (RL_FREE in the C original)

  RLG_DestroyContext(rlgCtx)

  CloseWindow()                      # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
