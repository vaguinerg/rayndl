## raylib [shaders] example - fog
##
## NOTE: This example requires raylib OpenGL 3.3 or ES2 versions for shaders support,
##         OpenGL 1.1 does not support shaders, recompile raylib to OpenGL 3.3 version.
##
## NOTE: Shaders used in this example are #version 330 (OpenGL 3.3).
##
## Example originally created with raylib 2.5, last time updated with raylib 3.7
##
## Example contributed by Chris Camacho (@chriscamacho) and reviewed by Ramon Santamaria (@raysan5)
##
## Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
## BSD-like license that allows static linking with closed source software
##
## Copyright (c) 2019-2024 Chris Camacho (@chriscamacho) and Ramon Santamaria (@raysan5)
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

#------------------------------------------------------------------------------------
# Program main entry point
#------------------------------------------------------------------------------------
proc run() =
  # Initialization
  #--------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  SetConfigFlags(FLAG_MSAA_4X_HINT)  # Enable Multi Sampling Anti Aliasing 4x (if available)
  InitWindow(screenWidth, screenHeight, "raylib [shaders] example - fog")

  # Define the camera to look into our 3d world
  var camera = Camera3D(position: vec3(2.0, 2.0, 6.0),   # Camera position
                        target: vec3(0.0, 0.5, 0.0),     # Camera looking at point
                        up: vec3(0.0, 1.0, 0.0),         # Camera up vector (rotation towards target)
                        fovy: 45.0,                      # Camera field-of-view Y
                        projection: CAMERA_PERSPECTIVE.ord)  # Camera projection type

  # Load models and texture
  var modelA = LoadModelFromMesh(GenMeshTorus(0.4, 1.0, 16, 32))
  var modelB = LoadModelFromMesh(GenMeshCube(1.0, 1.0, 1.0))
  var modelC = LoadModelFromMesh(GenMeshSphere(0.5, 32, 32))
  var texture = LoadTexture("resources/texel_checker.png")

  # Assign texture to default model material
  modelA.materials[0].maps[MATERIAL_MAP_DIFFUSE.ord].texture = texture
  modelB.materials[0].maps[MATERIAL_MAP_DIFFUSE.ord].texture = texture
  modelC.materials[0].maps[MATERIAL_MAP_DIFFUSE.ord].texture = texture

  # Load shader and set up some uniforms
  var shader = LoadShader(
      TextFormat("resources/shaders/glsl%i/lighting.vs", GLSL_VERSION),
      TextFormat("resources/shaders/glsl%i/fog.fs", GLSL_VERSION))
  # NOTE: in C, Shader.locs is a fixed array; in Nim it is a seq and a
  # failed LoadShader leaves it empty, so size it before indexing.
  shader.locs.setLen(RL_MAX_SHADER_LOCATIONS)
  shader.locs[SHADER_LOC_MATRIX_MODEL.ord] = GetShaderLocation(shader, "matModel")
  shader.locs[SHADER_LOC_VECTOR_VIEW.ord] = GetShaderLocation(shader, "viewPos")

  # Ambient light level
  let ambientLoc = GetShaderLocation(shader, "ambient")
  SetShaderValue(shader, ambientLoc, vec4(0.2, 0.2, 0.2, 1.0))

  var fogDensity = 0.15'f32
  let fogDensityLoc = GetShaderLocation(shader, "fogDensity")
  SetShaderValue(shader, fogDensityLoc, fogDensity)

  # NOTE: All models share the same shader
  # NOTE: rayndl's Material stores shaderId instead of a Shader object
  modelA.materials[0].shaderId = shader.id.int
  modelB.materials[0].shaderId = shader.id.int
  modelC.materials[0].shaderId = shader.id.int

  # Using just 1 point light
  discard CreateLight(LIGHT_POINT, vec3(0, 2, 6), Vector3Zero(), WHITE, shader)

  SetTargetFPS(60)                   # Set our game to run at 60 frames-per-second
  #--------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():     # Detect window close button or ESC key
    # Update
    #----------------------------------------------------------------------------------
    UpdateCamera(camera, CAMERA_ORBITAL.ord)

    if IsKeyDown(KEY_UP):
      fogDensity += 0.001'f32
      if fogDensity > 1.0'f32: fogDensity = 1.0'f32

    if IsKeyDown(KEY_DOWN):
      fogDensity -= 0.001'f32
      if fogDensity < 0.0'f32: fogDensity = 0.0'f32

    SetShaderValue(shader, fogDensityLoc, fogDensity)

    # Rotate the torus
    modelA.transform = MatrixMultiply(modelA.transform, MatrixRotateX(-0.025))
    modelA.transform = MatrixMultiply(modelA.transform, MatrixRotateZ(0.012))

    # Update the light shader with the camera view position
    SetShaderValue(shader, shader.locs[SHADER_LOC_VECTOR_VIEW.ord], camera.position)
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(GRAY)

    BeginMode3D(camera)

    # Draw the three models
    DrawModel(modelA, Vector3Zero(), 1.0, WHITE)
    DrawModel(modelB, vec3(-2.6, 0, 0), 1.0, WHITE)
    DrawModel(modelC, vec3(2.6, 0, 0), 1.0, WHITE)

    for i in countup(-20, 18, 2):
      DrawModel(modelA, vec3(i.float32, 0, 2), 1.0, WHITE)

    EndMode3D()

    DrawText(TextFormat("Use KEY_UP/KEY_DOWN to change fog density [%.2f]", fogDensity), 10, 10, 20, RAYWHITE)

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  UnloadModel(modelA)        # Unload the model A
  UnloadModel(modelB)        # Unload the model B
  UnloadModel(modelC)        # Unload the model C
  UnloadTexture(texture)     # Unload the texture
  UnloadShader(shader)       # Unload shader

  CloseWindow()              # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
