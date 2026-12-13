## raylib [shaders] example - basic lighting
##
## NOTE: This example requires raylib OpenGL 3.3 or ES2 versions for shaders support,
##       OpenGL 1.1 does not support shaders, recompile raylib to OpenGL 3.3 version.
##
## NOTE: Shaders used in this example are #version 330 (OpenGL 3.3).
##
## Example originally created with raylib 3.0, last time updated with raylib 4.2
##
## Example contributed by Chris Camacho (@codifies) and reviewed by Ramon Santamaria (@raysan5)
##
## Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
## BSD-like license that allows static linking with closed source software
##
## Copyright (c) 2019-2024 Chris Camacho (@codifies) and Ramon Santamaria (@raysan5)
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
  InitWindow(screenWidth, screenHeight, "raylib [shaders] example - basic lighting")

  # Define the camera to look into our 3d world
  var camera = Camera3D(position: vec3(2.0, 4.0, 6.0),   # Camera position
                        target: vec3(0.0, 0.5, 0.0),     # Camera looking at point
                        up: vec3(0.0, 1.0, 0.0),         # Camera up vector (rotation towards target)
                        fovy: 45.0,                      # Camera field-of-view Y
                        projection: CAMERA_PERSPECTIVE.ord)  # Camera projection type

  # Load basic lighting shader
  var shader = LoadShader(
      TextFormat("resources/shaders/glsl%i/lighting.vs", GLSL_VERSION),
      TextFormat("resources/shaders/glsl%i/lighting.fs", GLSL_VERSION))
  # Get some required shader locations
  # NOTE: in C, Shader.locs is a fixed array; in Nim it is a seq and a
  # failed LoadShader leaves it empty, so size it before indexing.
  shader.locs.setLen(RL_MAX_SHADER_LOCATIONS)
  shader.locs[SHADER_LOC_VECTOR_VIEW.ord] = GetShaderLocation(shader, "viewPos")
  # NOTE: "matModel" location name is automatically assigned on shader loading,
  # no need to get the location again if using that uniform name
  #shader.locs[SHADER_LOC_MATRIX_MODEL.ord] = GetShaderLocation(shader, "matModel")

  # Ambient light level (some basic lighting)
  let ambientLoc = GetShaderLocation(shader, "ambient")
  SetShaderValue(shader, ambientLoc, vec4(0.1, 0.1, 0.1, 1.0))

  # Create lights
  var lights: array[MAX_LIGHTS, Light]
  lights[0] = CreateLight(LIGHT_POINT, vec3(-2, 1, -2), Vector3Zero(), YELLOW, shader)
  lights[1] = CreateLight(LIGHT_POINT, vec3(2, 1, 2), Vector3Zero(), RED, shader)
  lights[2] = CreateLight(LIGHT_POINT, vec3(-2, 1, 2), Vector3Zero(), GREEN, shader)
  lights[3] = CreateLight(LIGHT_POINT, vec3(2, 1, -2), Vector3Zero(), BLUE, shader)

  SetTargetFPS(60)                   # Set our game to run at 60 frames-per-second
  #--------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():     # Detect window close button or ESC key
    # Update
    #----------------------------------------------------------------------------------
    UpdateCamera(camera, CAMERA_ORBITAL.ord)

    # Update the shader with the camera view vector (points towards { 0.0, 0.0, 0.0 })
    SetShaderValue(shader, shader.locs[SHADER_LOC_VECTOR_VIEW.ord], camera.position)

    # Check key inputs to enable/disable lights
    if IsKeyPressed(KEY_Y): lights[0].enabled = not lights[0].enabled
    if IsKeyPressed(KEY_R): lights[1].enabled = not lights[1].enabled
    if IsKeyPressed(KEY_G): lights[2].enabled = not lights[2].enabled
    if IsKeyPressed(KEY_B): lights[3].enabled = not lights[3].enabled

    # Update light values (actually, only enable/disable them)
    for i in 0 ..< MAX_LIGHTS: UpdateLightValues(shader, lights[i])
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    BeginMode3D(camera)

    BeginShaderMode(shader)

    DrawPlane(Vector3Zero(), vec2(10.0, 10.0), WHITE)
    DrawCube(Vector3Zero(), 2.0, 4.0, 2.0, WHITE)

    EndShaderMode()

    # Draw spheres to show where the lights are
    for i in 0 ..< MAX_LIGHTS:
      if lights[i].enabled:
        DrawSphereEx(lights[i].position, 0.2, 8, 8, lights[i].color)
      else:
        DrawSphereWires(lights[i].position, 0.2, 8, 8,
                        ColorAlpha(lights[i].color, 0.3))

    DrawGrid(10, 1.0)

    EndMode3D()

    DrawFPS(10, 10)

    DrawText("Use keys [Y][R][G][B] to toggle lights", 10, 40, 20, DARKGRAY)

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  UnloadShader(shader)   # Unload shader

  CloseWindow()          # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
