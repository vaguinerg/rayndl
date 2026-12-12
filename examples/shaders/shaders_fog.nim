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
import std/strutils  # replace() for the fog shader patch below
import rayndl

# NOTE (rayndl adaptation): the C original includes raylib's simple
# examples/shaders/rlights.h helper (CreateLight feeding a
# hand-written lighting+fog shader, fog.fs). This translation uses
# rayndl's complete rlights module instead (the Bigfoot71 RLG_* API
# exported by `import rayndl`) for the lighting, and keeps the fog
# by patching the rlights model fragment shader with the original
# fog term through RLG_SetCustomShaderCode: a fogDensity uniform
# and the same exponential mix towards gray at the end of main().
# The model shader sources are the rlights ones fetched into
# examples/rlights/shaders/ (run this example from
# examples/shaders/, like the other shader examples).
proc LoadFogShaderCode(): tuple[vs, fs: string] =
  let tempVS = LoadFileText("../rlights/shaders/glsl330/model.vs")
  var tempFS = LoadFileText("../rlights/shaders/glsl330/model.fs")

  # The shader sources contain a single "%i" placeholder: the light
  # count (the context always syncs RLG_MAX_LIGHTS_PER_MATERIAL).
  result.vs = TextFormat(tempVS, RLG_MAX_LIGHTS_PER_MATERIAL)
  tempFS = TextFormat(tempFS, RLG_MAX_LIGHTS_PER_MATERIAL)

  # Add the fog uniform and the fog calculation from fog.fs.
  tempFS = tempFS.replace("uniform vec3 viewPos;",
                          "uniform vec3 viewPos;\nuniform float fogDensity;")
  tempFS = tempFS.replace(
    "outColor = vec4(diffuse + specLighting + emission, 1.0);",
    """outColor = vec4(diffuse + specLighting + emission, 1.0);

    // Fog calculation (from the original fog.fs)
    float fogDist = length(viewPos - fragPosition);
    const vec4 fogColor = vec4(0.5, 0.5, 0.5, 1.0);
    // Exponential fog
    float fogFactor = 1.0/exp((fogDist*fogDensity)*(fogDist*fogDensity));
    fogFactor = clamp(fogFactor, 0.0, 1.0);
    outColor = mix(fogColor, outColor, fogFactor);""")
  result.fs = tempFS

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

  # Init light system with the fog-patched model shader
  let (fogVS, fogFS) = LoadFogShaderCode()
  RLG_SetCustomShaderCode(RLG_SHADER_MODEL, fogVS, fogFS)

  let rlgCtx = RLG_CreateContext()
  RLG_SetContext(rlgCtx)

  # Ambient light level (0.2, as in the original)
  RLG_SetAmbientColor(color(51, 51, 51, 255))

  var fogDensity = 0.15'f32
  let modelShader = RLG_GetShader(RLG_SHADER_MODEL)
  let fogDensityLoc =
    if modelShader != nil:
      GetShaderLocation(modelShader[], "fogDensity")
    else:
      -1

  # Using just 1 point light (omni light here). The original shader
  # had no distance attenuation, so give it a long reach: the torus
  # row extends to x = -20 and should fade by fog, not by light range.
  RLG_UseLight(0, true)
  RLG_SetLightType(0, RLG_OMNILIGHT)
  RLG_SetLightVec3(0, RLG_LIGHT_POSITION, vec3(0, 2, 6))
  RLG_SetLightColor(0, WHITE)
  RLG_SetLightValue(0, RLG_LIGHT_DISTANCE, 40.0)
  # The simple shader gamma-corrected its output; RLG's PBR
  # lighting needs more energy for a similar brightness.
  RLG_SetLightValue(0, RLG_LIGHT_ENERGY, 2.0)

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

    if modelShader != nil:
      SetShaderValue(modelShader[], fogDensityLoc, fogDensity)

    # Rotate the torus
    modelA.transform = MatrixMultiply(modelA.transform, MatrixRotateX(-0.025))
    modelA.transform = MatrixMultiply(modelA.transform, MatrixRotateZ(0.012))

    # Update the light system with the camera view position
    RLG_SetViewPositionV(camera.position)
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(GRAY)

    BeginMode3D(camera)

    # Draw the three models
    RLG_DrawModel(modelA, Vector3Zero(), 1.0, WHITE)
    RLG_DrawModel(modelB, vec3(-2.6, 0, 0), 1.0, WHITE)
    RLG_DrawModel(modelC, vec3(2.6, 0, 0), 1.0, WHITE)

    for i in countup(-20, 18, 2):
      RLG_DrawModel(modelA, vec3(i.float32, 0, 2), 1.0, WHITE)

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

  RLG_DestroyContext(rlgCtx)

  CloseWindow()              # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
