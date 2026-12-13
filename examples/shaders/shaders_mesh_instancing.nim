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
# NOTE: raymath is included in rayndl

const GLSL_VERSION = 330  # PLATFORM_DESKTOP (100 on Android/Web in the C original)

#----------------------------------------------------------------------------------
# Simple lights helper (the C original includes a small header with
# this code; it is inlined here so the example stays self-contained)
#----------------------------------------------------------------------------------

const MAX_LIGHTS = 4  # Max dynamic lights supported by shader

#----------------------------------------------------------------------------------
# Types and Structures Definition
#----------------------------------------------------------------------------------

type
  LightType = enum  # Light type
    LIGHT_DIRECTIONAL = 0
    LIGHT_POINT

  Light = object  # Light data
    `type`: int
    enabled: bool
    position: Vector3
    target: Vector3
    color: Color
    attenuation: float32

    # Shader locations
    enabledLoc: int
    typeLoc: int
    positionLoc: int
    targetLoc: int
    colorLoc: int
    attenuationLoc: int

#----------------------------------------------------------------------------------
# Global Variables Definition
#----------------------------------------------------------------------------------
var lightsCount = 0  # Current amount of created lights

#----------------------------------------------------------------------------------
# Module Functions Definition
#----------------------------------------------------------------------------------

# Send light properties to shader
# NOTE: Light shader locations should be available
proc UpdateLightValues(shader: Shader, light: Light) =
  # Send to shader light enabled state and type
  SetShaderValue(shader, light.enabledLoc, light.enabled.int32)
  SetShaderValue(shader, light.typeLoc, light.`type`.int32)

  # Send to shader light position values
  SetShaderValue(shader, light.positionLoc, light.position)

  # Send to shader light target position values
  SetShaderValue(shader, light.targetLoc, light.target)

  # Send to shader light color values
  SetShaderValue(shader, light.colorLoc,
                 vec4(light.color.r.float32 / 255, light.color.g.float32 / 255,
                      light.color.b.float32 / 255, light.color.a.float32 / 255))

# Create a light and get shader locations
proc CreateLight(lightType: LightType, position, target: Vector3,
                 color: Color, shader: Shader): Light =
  if lightsCount < MAX_LIGHTS:
    result.enabled = true
    result.`type` = lightType.ord
    result.position = position
    result.target = target
    result.color = color

    # NOTE: Lighting shader naming must be the provided ones
    result.enabledLoc = GetShaderLocation(shader,
        TextFormat("lights[%i].enabled", lightsCount))
    result.typeLoc = GetShaderLocation(shader,
        TextFormat("lights[%i].type", lightsCount))
    result.positionLoc = GetShaderLocation(shader,
        TextFormat("lights[%i].position", lightsCount))
    result.targetLoc = GetShaderLocation(shader,
        TextFormat("lights[%i].target", lightsCount))
    result.colorLoc = GetShaderLocation(shader,
        TextFormat("lights[%i].color", lightsCount))

    UpdateLightValues(shader, result)

    inc lightsCount

const MAX_INSTANCES = 10000

#------------------------------------------------------------------------------------
# Program main entry point
#------------------------------------------------------------------------------------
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
  var shader = LoadShader(
      TextFormat("resources/shaders/glsl%i/lighting_instancing.vs", GLSL_VERSION),
      TextFormat("resources/shaders/glsl%i/lighting.fs", GLSL_VERSION))
  # Get shader locations
  # NOTE: in C, Shader.locs is a fixed array; in Nim it is a seq and a
  # failed LoadShader leaves it empty, so size it before indexing.
  shader.locs.setLen(RL_MAX_SHADER_LOCATIONS)
  shader.locs[SHADER_LOC_MATRIX_MVP.ord] = GetShaderLocation(shader, "mvp")
  shader.locs[SHADER_LOC_VECTOR_VIEW.ord] = GetShaderLocation(shader, "viewPos")
  shader.locs[SHADER_LOC_MATRIX_MODEL.ord] =
    GetShaderLocationAttrib(shader, "instanceTransform")

  # Set shader value: ambient light level
  let ambientLoc = GetShaderLocation(shader, "ambient")
  SetShaderValue(shader, ambientLoc, vec4(0.2, 0.2, 0.2, 1.0))

  # Create one light
  discard CreateLight(LIGHT_DIRECTIONAL, vec3(50.0, 50.0, 0.0),
                      Vector3Zero(), WHITE, shader)

  # NOTE: We are assigning the instancing shader to material.shader
  # to be used on mesh drawing with DrawMeshInstanced()
  # NOTE: rayndl's Material stores shaderId instead of a Shader object
  var matInstances = LoadMaterialDefault()
  matInstances.shaderId = shader.id.int
  matInstances.maps[MATERIAL_MAP_DIFFUSE.ord].color = RED

  # Load default material (using raylib internal default shader) for non-instanced mesh drawing
  # WARNING: Default shader enables vertex color attribute BUT GenMeshCube() does not generate vertex colors, so,
  # when drawing the color attribute is disabled and a default color value is provided as input for the vertex attribute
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
    DrawMeshInstanced(cube, matInstances, transforms)

    # Draw cube mesh with default material (BLUE)
    DrawMesh(cube, matDefault, MatrixTranslate(10.0, 0.0, 0.0))

    EndMode3D()

    DrawFPS(10, 10)

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  # transforms is GC-managed in Nim (RL_FREE in the C original)
  UnloadShader(shader)       # Unload shader

  CloseWindow()              # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
