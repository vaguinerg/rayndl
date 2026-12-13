## *******************************************************************************************
## *
## *   raylib [models] example - Load models vox (MagicaVoxel)
## *
## *   Example originally created with raylib 4.0, last time updated with raylib 4.0
## *
## *   Example contributed by Johann Nadalutti (@procfxgen) and reviewed by Ramon Santamaria (@raysan5)
## *
## *   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
## *   BSD-like license that allows static linking with closed source software
## *
## *   Copyright (c) 2021-2024 Johann Nadalutti (@procfxgen) and Ramon Santamaria (@raysan5)
## *
## ********************************************************************************************
import rayndl
# NOTE: raymath is included in rayndl (required for: MatrixTranslate())

const MAX_VOX_FILES = 4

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

# ------------------------------------------------------------------------------------
# Program main entry point
# ------------------------------------------------------------------------------------
proc run() =
  # Initialization
  # --------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  let voxFileNames = [
    "resources/models/vox/chr_knight.vox",
    "resources/models/vox/chr_sword.vox",
    "resources/models/vox/monu9.vox",
    "resources/models/vox/fez.vox"
  ]

  InitWindow(screenWidth, screenHeight, "raylib [models] example - magicavoxel loading")

  # Define the camera to look into our 3d world
  var camera = Camera3D()
  camera.position = vec3(10.0, 10.0, 10.0) # Camera position
  camera.target = vec3(0.0, 0.0, 0.0)      # Camera looking at point
  camera.up = vec3(0.0, 1.0, 0.0)          # Camera up vector (rotation towards target)
  camera.fovy = 45.0                       # Camera field-of-view Y
  camera.projection = CAMERA_PERSPECTIVE.ord # Camera projection type

  # --------------------------------------------------------------------------------------
  # Load MagicaVoxel files
  var models: array[MAX_VOX_FILES, Model]

  for i in 0 ..< MAX_VOX_FILES:
    # Load VOX file and measure time
    let t0 = GetTime() * 1000.0
    models[i] = LoadModel(voxFileNames[i])
    let t1 = GetTime() * 1000.0

    TraceLog(LOG_WARNING, TextFormat("[%s] File loaded in %.3f ms", voxFileNames[i], t1 - t0))

    # Compute model translation matrix to center model on draw position (0, 0 , 0)
    let bb = GetModelBoundingBox(models[i])
    var center = Vector3()
    center.x = bb.min.x + (((bb.max.x - bb.min.x) / 2))
    center.z = bb.min.z + (((bb.max.z - bb.min.z) / 2))

    let matTranslate = MatrixTranslate(-center.x, 0, -center.z)
    models[i].transform = matTranslate

  var currentModel = 0

  # --------------------------------------------------------------------------------------
  # Load voxel shader
  var shader = LoadShader(
      TextFormat("resources/shaders/glsl%i/voxel_lighting.vs", GLSL_VERSION),
      TextFormat("resources/shaders/glsl%i/voxel_lighting.fs", GLSL_VERSION))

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

  # Assign our lighting shader to model
  # NOTE: rayndl's Material stores shaderId instead of a Shader object
  for i in 0 ..< MAX_VOX_FILES:
    for j in 0 ..< models[i].materialCount:
      models[i].materials[j].shaderId = shader.id.int

  # Create lights
  var lights: array[MAX_LIGHTS, Light]
  lights[0] = CreateLight(LIGHT_POINT, vec3(-20, 20, -20), Vector3Zero(), GRAY, shader)
  lights[1] = CreateLight(LIGHT_POINT, vec3(20, -20, 20), Vector3Zero(), GRAY, shader)
  lights[2] = CreateLight(LIGHT_POINT, vec3(-20, 20, 20), Vector3Zero(), GRAY, shader)
  lights[3] = CreateLight(LIGHT_POINT, vec3(20, -20, -20), Vector3Zero(), GRAY, shader)

  SetTargetFPS(60)               # Set our game to run at 60 frames-per-second

  # --------------------------------------------------------------------------------------
  var modelpos = Vector3()
  var camerarot = Vector3()

  # Main game loop
  while not WindowShouldClose():    # Detect window close button or ESC key
    # Update
    # ----------------------------------------------------------------------------------
    if IsMouseButtonDown(MOUSE_BUTTON_MIDDLE):
      let mouseDelta = GetMouseDelta()
      camerarot.x = mouseDelta.x * 0.05
      camerarot.y = mouseDelta.y * 0.05
    else:
      camerarot.x = 0
      camerarot.y = 0

    UpdateCameraPro(camera,
      vec3(
        (IsKeyDown(KEY_W) or IsKeyDown(KEY_UP)).float32 * 0.1 -      # Move forward-backward
          (IsKeyDown(KEY_S) or IsKeyDown(KEY_DOWN)).float32 * 0.1,
          (IsKeyDown(KEY_D) or IsKeyDown(KEY_RIGHT)).float32 * 0.1 -   # Move right-left
          (IsKeyDown(KEY_A) or IsKeyDown(KEY_LEFT)).float32 * 0.1,
          0.0                                                # Move up-down
      ),
      camerarot,
      GetMouseWheelMove() * -2.0)                              # Move to target (zoom)

    # Cycle between models on mouse click
    if IsMouseButtonPressed(MOUSE_BUTTON_LEFT): currentModel = (currentModel + 1) mod MAX_VOX_FILES

    # Update the shader with the camera view vector (points towards { 0.0, 0.0, 0.0 })
    SetShaderValue(shader, shader.locs[SHADER_LOC_VECTOR_VIEW.ord], camera.position)

    # Update light values (actually, only enable/disable them)
    for i in 0 ..< MAX_LIGHTS: UpdateLightValues(shader, lights[i])

    # ----------------------------------------------------------------------------------
    # Draw
    # ----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    # Draw 3D model
    BeginMode3D(camera)

    DrawModel(models[currentModel], modelpos, 1.0, WHITE)
    DrawGrid(10, 1.0)

    # Draw spheres to show where the lights are
    for i in 0 ..< MAX_LIGHTS:
      if lights[i].enabled:
        DrawSphereEx(lights[i].position, 0.2, 8, 8, lights[i].color)
      else:
        DrawSphereWires(lights[i].position, 0.2, 8, 8,
                        ColorAlpha(lights[i].color, 0.3))

    EndMode3D()

    # Display info
    DrawRectangle(10, 400, 340, 60, Fade(SKYBLUE, 0.5))
    DrawRectangleLines(10, 400, 340, 60, Fade(DARKBLUE, 0.5))
    DrawText("MOUSE LEFT BUTTON to CYCLE VOX MODELS", 40, 410, 10, BLUE)
    DrawText("MOUSE MIDDLE BUTTON to ZOOM OR ROTATE CAMERA", 40, 420, 10, BLUE)
    DrawText("UP-DOWN-LEFT-RIGHT KEYS to MOVE CAMERA", 40, 430, 10, BLUE)
    DrawText(TextFormat("File: %s", GetFileName(voxFileNames[currentModel])), 10, 10, 20, GRAY)

    EndDrawing()
    # ----------------------------------------------------------------------------------

  # De-Initialization
  # ----------------------------------------------------------------------------------
  # Unload models data (GPU VRAM)
  for i in 0 ..< MAX_VOX_FILES: UnloadModel(models[i])
  UnloadShader(shader)       # Unload shader

  CloseWindow()              # Close window and OpenGL context
  # ----------------------------------------------------------------------------------

rayndlMain: run()
