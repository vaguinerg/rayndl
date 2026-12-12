## raylib [shaders] example - Basic PBR
##
## Example originally created with raylib 5.0, last time updated with raylib 5.1-dev
##
## Example contributed by Afan OLOVCIC (@_DevDad) and reviewed by Ramon Santamaria (@raysan5)
##
## Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
## BSD-like license that allows static linking with closed source software
##
## Copyright (c) 2023-2024 Afan OLOVCIC (@_DevDad)
##
## Model: "Old Rusty Car" (https://skfb.ly/LxRy) by Renafox,
## licensed under Creative Commons Attribution-NonCommercial
## (http://creativecommons.org/licenses/by-nc/4.0/)
import rayndl

const GLSL_VERSION = 330  # PLATFORM_DESKTOP (120 on Android/Web in the C original)

const MAX_LIGHTS = 4           # Max dynamic lights supported by shader

#----------------------------------------------------------------------------------
# Types and Structures Definition
#----------------------------------------------------------------------------------

type
  LightType = enum             # Light type
    LIGHT_DIRECTIONAL = 0
    LIGHT_POINT
    LIGHT_SPOT

  Light = object               # Light data
    `type`: int
    enabled: int
    position: Vector3
    target: Vector3
    color: array[4, float32]
    intensity: float32
    # Shader light parameters locations
    typeLoc: int
    enabledLoc: int
    positionLoc: int
    targetLoc: int
    colorLoc: int
    intensityLoc: int

#----------------------------------------------------------------------------------
# Global Variables Definition
#----------------------------------------------------------------------------------
var lightCount = 0     # Current number of dynamic lights that have been created

#----------------------------------------------------------------------------------
# Module specific Functions Declaration
#----------------------------------------------------------------------------------
# Update light properties on shader
# NOTE: Light shader locations should be available
proc UpdateLight(shader: Shader, light: Light) =
  SetShaderValue(shader, light.enabledLoc, light.enabled.int32)
  SetShaderValue(shader, light.typeLoc, light.`type`.int32)

  # Send to shader light position values
  SetShaderValue(shader, light.positionLoc, light.position)

  # Send to shader light target position values
  SetShaderValue(shader, light.targetLoc, light.target)
  SetShaderValue(shader, light.colorLoc,
                 vec4(light.color[0], light.color[1], light.color[2], light.color[3]))
  SetShaderValue(shader, light.intensityLoc, light.intensity)

# Create a light and get shader locations
proc CreateLight(`type`: int, position, target: Vector3, color: Color,
                 intensity: float32, shader: Shader): Light =
  # Create light with provided data
  # NOTE: It updated the global lightCount and it's limited to MAX_LIGHTS
  if lightCount < MAX_LIGHTS:
    result.enabled = 1
    result.`type` = `type`
    result.position = position
    result.target = target
    result.color[0] = color.r.float32 / 255.0'f32
    result.color[1] = color.g.float32 / 255.0'f32
    result.color[2] = color.b.float32 / 255.0'f32
    result.color[3] = color.a.float32 / 255.0'f32
    result.intensity = intensity

    # NOTE: Shader parameters names for lights must match the requested ones
    result.enabledLoc = GetShaderLocation(shader, TextFormat("lights[%i].enabled", lightCount))
    result.typeLoc = GetShaderLocation(shader, TextFormat("lights[%i].type", lightCount))
    result.positionLoc = GetShaderLocation(shader, TextFormat("lights[%i].position", lightCount))
    result.targetLoc = GetShaderLocation(shader, TextFormat("lights[%i].target", lightCount))
    result.colorLoc = GetShaderLocation(shader, TextFormat("lights[%i].color", lightCount))
    result.intensityLoc = GetShaderLocation(shader, TextFormat("lights[%i].intensity", lightCount))

    UpdateLight(shader, result)

    inc lightCount

proc run() =
  # Initialization
  #--------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  SetConfigFlags(FLAG_MSAA_4X_HINT)
  InitWindow(screenWidth, screenHeight, "raylib [shaders] example - basic pbr")

  # Define the camera to look into our 3d world
  var camera = Camera3D(position: vec3(2.0, 2.0, 6.0),   # Camera position
                        target: vec3(0.0, 0.5, 0.0),     # Camera looking at point
                        up: vec3(0.0, 1.0, 0.0),         # Camera up vector (rotation towards target)
                        fovy: 45.0,                      # Camera field-of-view Y
                        projection: CAMERA_PERSPECTIVE.ord)  # Camera projection type

  # Load PBR shader and setup all required locations
  var shader = LoadShader(TextFormat("resources/shaders/glsl%i/pbr.vs", GLSL_VERSION),
                          TextFormat("resources/shaders/glsl%i/pbr.fs", GLSL_VERSION))
  # NOTE: in C, Shader.locs is a fixed array; in Nim it is a seq and a
  # failed LoadShader leaves it empty, so size it before indexing.
  shader.locs.setLen(RL_MAX_SHADER_LOCATIONS)
  shader.locs[SHADER_LOC_MAP_ALBEDO.ord] = GetShaderLocation(shader, "albedoMap")
  # WARNING: Metalness, roughness, and ambient occlusion are all packed into a MRA texture
  # They are passed as to the SHADER_LOC_MAP_METALNESS location for convenience,
  # shader already takes care of it accordingly
  shader.locs[SHADER_LOC_MAP_METALNESS.ord] = GetShaderLocation(shader, "mraMap")
  shader.locs[SHADER_LOC_MAP_NORMAL.ord] = GetShaderLocation(shader, "normalMap")
  # WARNING: Similar to the MRA map, the emissive map packs different information
  # into a single texture: it stores height and emission data
  # It is binded to SHADER_LOC_MAP_EMISSION location an properly processed on shader
  shader.locs[SHADER_LOC_MAP_EMISSION.ord] = GetShaderLocation(shader, "emissiveMap")
  shader.locs[SHADER_LOC_COLOR_DIFFUSE.ord] = GetShaderLocation(shader, "albedoColor")

  # Setup additional required shader locations, including lights data
  shader.locs[SHADER_LOC_VECTOR_VIEW.ord] = GetShaderLocation(shader, "viewPos")
  let lightCountLoc = GetShaderLocation(shader, "numOfLights")
  let maxLightCount = MAX_LIGHTS.int32
  SetShaderValue(shader, lightCountLoc, maxLightCount)

  # Setup ambient color and intensity parameters
  let ambientIntensity = 0.02'f32
  let ambientColor = color(26, 32, 135, 255)
  let ambientColorNormalized = vec3(ambientColor.r.float32 / 255.0'f32,
                                    ambientColor.g.float32 / 255.0'f32,
                                    ambientColor.b.float32 / 255.0'f32)
  SetShaderValue(shader, GetShaderLocation(shader, "ambientColor"), ambientColorNormalized)
  SetShaderValue(shader, GetShaderLocation(shader, "ambient"), ambientIntensity)

  # Get location for shader parameters that can be modified in real time
  let emissiveIntensityLoc = GetShaderLocation(shader, "emissivePower")
  let emissiveColorLoc = GetShaderLocation(shader, "emissiveColor")
  let textureTilingLoc = GetShaderLocation(shader, "tiling")

  # Load old car model using PBR maps and shader
  # WARNING: We know this model consists of a single model.meshes[0] and
  # that model.materials[0] is by default assigned to that mesh
  # There could be more complex models consisting of multiple meshes and
  # multiple materials defined for those meshes... but always 1 mesh = 1 material
  var car = LoadModel("resources/models/old_car_new.glb")

  # Assign already setup PBR shader to model.materials[0], used by models.meshes[0]
  # NOTE: rayndl's Material stores shaderId instead of a Shader object
  car.materials[0].shaderId = shader.id.int

  # Setup materials[0].maps default parameters
  car.materials[0].maps[MATERIAL_MAP_ALBEDO.ord].color = WHITE
  car.materials[0].maps[MATERIAL_MAP_METALNESS.ord].value = 0.0'f32
  car.materials[0].maps[MATERIAL_MAP_ROUGHNESS.ord].value = 0.0'f32
  car.materials[0].maps[MATERIAL_MAP_OCCLUSION.ord].value = 1.0'f32
  car.materials[0].maps[MATERIAL_MAP_EMISSION.ord].color = color(255, 162, 0, 255)

  # Setup materials[0].maps default textures
  car.materials[0].maps[MATERIAL_MAP_ALBEDO.ord].texture = LoadTexture("resources/old_car_d.png")
  car.materials[0].maps[MATERIAL_MAP_METALNESS.ord].texture = LoadTexture("resources/old_car_mra.png")
  car.materials[0].maps[MATERIAL_MAP_NORMAL.ord].texture = LoadTexture("resources/old_car_n.png")
  car.materials[0].maps[MATERIAL_MAP_EMISSION.ord].texture = LoadTexture("resources/old_car_e.png")

  # Load floor model mesh and assign material parameters
  # NOTE: A basic plane shape can be generated instead of being loaded from a model file
  var floor = LoadModel("resources/models/plane.glb")
  #var floorMesh = GenMeshPlane(10, 10, 10, 10)
  #GenMeshTangents(floorMesh)      # TODO: Review tangents generation
  #var floor = LoadModelFromMesh(floorMesh)

  # Assign material shader for our floor model, same PBR shader
  floor.materials[0].shaderId = shader.id.int

  floor.materials[0].maps[MATERIAL_MAP_ALBEDO.ord].color = WHITE
  floor.materials[0].maps[MATERIAL_MAP_METALNESS.ord].value = 0.0'f32
  floor.materials[0].maps[MATERIAL_MAP_ROUGHNESS.ord].value = 0.0'f32
  floor.materials[0].maps[MATERIAL_MAP_OCCLUSION.ord].value = 1.0'f32
  floor.materials[0].maps[MATERIAL_MAP_EMISSION.ord].color = BLACK

  floor.materials[0].maps[MATERIAL_MAP_ALBEDO.ord].texture = LoadTexture("resources/road_a.png")
  floor.materials[0].maps[MATERIAL_MAP_METALNESS.ord].texture = LoadTexture("resources/road_mra.png")
  floor.materials[0].maps[MATERIAL_MAP_NORMAL.ord].texture = LoadTexture("resources/road_n.png")

  # Models texture tiling parameter can be stored in the Material struct if required (CURRENTLY NOT USED)
  # NOTE: Material.params[4] are available for generic parameters storage (float)
  let carTextureTiling = vec2(0.5, 0.5)
  let floorTextureTiling = vec2(0.5, 0.5)

  # Create some lights
  var lights: array[MAX_LIGHTS, Light]
  lights[0] = CreateLight(LIGHT_POINT.ord, vec3(-1.0, 1.0, -2.0), vec3(0.0, 0.0, 0.0), YELLOW, 4.0, shader)
  lights[1] = CreateLight(LIGHT_POINT.ord, vec3(2.0, 1.0, 1.0), vec3(0.0, 0.0, 0.0), GREEN, 3.3, shader)
  lights[2] = CreateLight(LIGHT_POINT.ord, vec3(-2.0, 1.0, 1.0), vec3(0.0, 0.0, 0.0), RED, 8.3, shader)
  lights[3] = CreateLight(LIGHT_POINT.ord, vec3(1.0, 1.0, -2.0), vec3(0.0, 0.0, 0.0), BLUE, 2.0, shader)

  # Setup material texture maps usage in shader
  # NOTE: By default, the texture maps are always used
  let usage = 1'i32
  SetShaderValue(shader, GetShaderLocation(shader, "useTexAlbedo"), usage)
  SetShaderValue(shader, GetShaderLocation(shader, "useTexNormal"), usage)
  SetShaderValue(shader, GetShaderLocation(shader, "useTexMRA"), usage)
  SetShaderValue(shader, GetShaderLocation(shader, "useTexEmissive"), usage)

  SetTargetFPS(60)                   # Set our game to run at 60 frames-per-second
  #---------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():
    # Update
    #----------------------------------------------------------------------------------
    UpdateCamera(camera, CAMERA_ORBITAL.ord)

    # Update the shader with the camera view vector (points towards { 0.0f, 0.0f, 0.0f })
    SetShaderValue(shader, shader.locs[SHADER_LOC_VECTOR_VIEW.ord], camera.position)

    # Check key inputs to enable/disable lights
    if IsKeyPressed(KEY_ONE): lights[2].enabled = if lights[2].enabled != 0: 0 else: 1
    if IsKeyPressed(KEY_TWO): lights[1].enabled = if lights[1].enabled != 0: 0 else: 1
    if IsKeyPressed(KEY_THREE): lights[3].enabled = if lights[3].enabled != 0: 0 else: 1
    if IsKeyPressed(KEY_FOUR): lights[0].enabled = if lights[0].enabled != 0: 0 else: 1

    # Update light values on shader (actually, only enable/disable them)
    for i in 0 ..< MAX_LIGHTS: UpdateLight(shader, lights[i])
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(BLACK)

    BeginMode3D(camera)

    # Set floor model texture tiling and emissive color parameters on shader
    SetShaderValue(shader, textureTilingLoc, floorTextureTiling)
    let floorEmissiveColor = ColorNormalize(floor.materials[0].maps[MATERIAL_MAP_EMISSION.ord].color)
    SetShaderValue(shader, emissiveColorLoc, floorEmissiveColor)

    DrawModel(floor, vec3(0.0, 0.0, 0.0), 5.0, WHITE)   # Draw floor model

    # Set old car model texture tiling, emissive color and emissive intensity parameters on shader
    SetShaderValue(shader, textureTilingLoc, carTextureTiling)
    let carEmissiveColor = ColorNormalize(car.materials[0].maps[MATERIAL_MAP_EMISSION.ord].color)
    SetShaderValue(shader, emissiveColorLoc, carEmissiveColor)
    let emissiveIntensity = 0.01'f32
    SetShaderValue(shader, emissiveIntensityLoc, emissiveIntensity)

    DrawModel(car, vec3(0.0, 0.0, 0.0), 0.25, WHITE)   # Draw car model

    # Draw spheres to show the lights positions
    for i in 0 ..< MAX_LIGHTS:
      let lightColor = color(int(lights[i].color[0] * 255), int(lights[i].color[1] * 255),
                             int(lights[i].color[2] * 255), int(lights[i].color[3] * 255))

      if lights[i].enabled != 0:
        DrawSphereEx(lights[i].position, 0.2, 8, 8, lightColor)
      else:
        DrawSphereWires(lights[i].position, 0.2, 8, 8, ColorAlpha(lightColor, 0.3))

    EndMode3D()

    DrawText("Toggle lights: [1][2][3][4]", 10, 40, 20, LIGHTGRAY)

    DrawText("(c) Old Rusty Car model by Renafox (https://skfb.ly/LxRy)", screenWidth - 320, screenHeight - 20, 10, LIGHTGRAY)

    DrawFPS(10, 10)

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  # Unbind (disconnect) shader from car.material[0]
  # to avoid UnloadMaterial() trying to unload it automatically
  car.materials[0].shaderId = 0
  UnloadMaterial(car.materials[0])
  car.materials[0].maps.setLen(0)  # NULL in the C original
  UnloadModel(car)

  floor.materials[0].shaderId = 0
  UnloadMaterial(floor.materials[0])
  floor.materials[0].maps.setLen(0)
  UnloadModel(floor)

  UnloadShader(shader)       # Unload Shader

  CloseWindow()              # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
