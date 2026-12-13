## raylib [shaders] example - deferred rendering
##
## NOTE: This example requires raylib OpenGL 3.3 or OpenGL ES 3.0
##
## Example originally created with raylib 4.5, last time updated with raylib 4.5
##
## Example contributed by Justin Andreas Lacoste (@27justin) and reviewed by Ramon Santamaria (@raysan5)
##
## Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
## BSD-like license that allows static linking with closed source software
##
## Copyright (c) 2023 Justin Andreas Lacoste (@27justin)
import std/random  # rand() in the C original
import rayndl

const GLSL_VERSION = 330  # PLATFORM_DESKTOP (100 on Android/Web in the C original)

const MAX_CUBES = 30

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

type
  GBuffer = object  # GBuffer data
    framebuffer: uint32
    positionTexture: uint32
    normalTexture: uint32
    albedoSpecTexture: uint32
    depthRenderbuffer: uint32

  DeferredMode = enum  # Deferred mode passes
    DEFERRED_POSITION
    DEFERRED_NORMAL
    DEFERRED_ALBEDO
    DEFERRED_SHADING

proc run() =
  # Initialization
  # -------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  InitWindow(screenWidth, screenHeight, "raylib [shaders] example - deferred render")

  var camera = Camera3D(position: vec3(5.0, 4.0, 5.0),   # Camera position
                        target: vec3(0.0, 1.0, 0.0),     # Camera looking at point
                        up: vec3(0.0, 1.0, 0.0),         # Camera up vector (rotation towards target)
                        fovy: 60.0,                      # Camera field-of-view Y
                        projection: CAMERA_PERSPECTIVE.ord)  # Camera projection type

  # Load plane model from a generated mesh
  var model = LoadModelFromMesh(GenMeshPlane(10.0, 10.0, 3, 3))
  var cube = LoadModelFromMesh(GenMeshCube(2.0, 2.0, 2.0))

  # Load geometry buffer (G-buffer) shader and deferred shader
  var gbufferShader = LoadShader("resources/shaders/glsl330/gbuffer.vs",
                                 "resources/shaders/glsl330/gbuffer.fs")

  var deferredShader = LoadShader("resources/shaders/glsl330/deferred_shading.vs",
                                  "resources/shaders/glsl330/deferred_shading.fs")
  # NOTE: in C, Shader.locs is a fixed array; in Nim it is a seq and a
  # failed LoadShader leaves it empty, so size it before indexing.
  deferredShader.locs.setLen(RL_MAX_SHADER_LOCATIONS)
  deferredShader.locs[SHADER_LOC_VECTOR_VIEW.ord] =
    GetShaderLocation(deferredShader, "viewPosition")

  # Initialize the G-buffer
  var gBuffer: GBuffer
  gBuffer.framebuffer = rlLoadFramebuffer()

  if gBuffer.framebuffer == 0:
    TraceLog(LOG_WARNING, "Failed to create framebuffer")
    quit(1)

  rlEnableFramebuffer(gBuffer.framebuffer)

  # Since we are storing position and normal data in these textures,
  # we need to use a floating point format.
  gBuffer.positionTexture = rlLoadTexture(nil, screenWidth, screenHeight,
      RL_PIXELFORMAT_UNCOMPRESSED_R32G32B32.ord, 1)

  gBuffer.normalTexture = rlLoadTexture(nil, screenWidth, screenHeight,
      RL_PIXELFORMAT_UNCOMPRESSED_R32G32B32.ord, 1)
  # Albedo (diffuse color) and specular strength can be combined into one texture.
  # The color in RGB, and the specular strength in the alpha channel.
  gBuffer.albedoSpecTexture = rlLoadTexture(nil, screenWidth, screenHeight,
      RL_PIXELFORMAT_UNCOMPRESSED_R8G8B8A8.ord, 1)

  # Activate the draw buffers for our framebuffer
  rlActiveDrawBuffers(3)

  # Now we attach our textures to the framebuffer.
  rlFramebufferAttach(gBuffer.framebuffer, gBuffer.positionTexture,
      RL_ATTACHMENT_COLOR_CHANNEL0.ord, RL_ATTACHMENT_TEXTURE2D.ord, 0)
  rlFramebufferAttach(gBuffer.framebuffer, gBuffer.normalTexture,
      RL_ATTACHMENT_COLOR_CHANNEL1.ord, RL_ATTACHMENT_TEXTURE2D.ord, 0)
  rlFramebufferAttach(gBuffer.framebuffer, gBuffer.albedoSpecTexture,
      RL_ATTACHMENT_COLOR_CHANNEL2.ord, RL_ATTACHMENT_TEXTURE2D.ord, 0)

  # Finally we attach the depth buffer.
  gBuffer.depthRenderbuffer = rlLoadTextureDepth(screenWidth, screenHeight, true)
  rlFramebufferAttach(gBuffer.framebuffer, gBuffer.depthRenderbuffer,
      RL_ATTACHMENT_DEPTH.ord, RL_ATTACHMENT_RENDERBUFFER.ord, 0)

  # Make sure our framebuffer is complete.
  # NOTE: rlFramebufferComplete() automatically unbinds the framebuffer, so we don't have
  # to rlDisableFramebuffer() here.
  if not rlFramebufferComplete(gBuffer.framebuffer):
    TraceLog(LOG_WARNING, "Framebuffer is not complete")
    quit(1)

  # Now we initialize the sampler2D uniform's in the deferred shader.
  # We do this by setting the uniform's value to the color channel slot we earlier
  # bound our textures to.
  rlEnableShader(deferredShader.id)

  rlSetUniformSampler(rlGetLocationUniform(deferredShader.id, "gPosition"), 0)
  rlSetUniformSampler(rlGetLocationUniform(deferredShader.id, "gNormal"), 1)
  rlSetUniformSampler(rlGetLocationUniform(deferredShader.id, "gAlbedoSpec"), 2)

  rlDisableShader()

  # Assign out lighting shader to model
  # NOTE: rayndl's Material stores shaderId instead of a Shader object
  model.materials[0].shaderId = gbufferShader.id.int
  cube.materials[0].shaderId = gbufferShader.id.int

  # Create lights
  #--------------------------------------------------------------------------------------
  var lights: array[MAX_LIGHTS, Light]
  lights[0] = CreateLight(LIGHT_POINT, vec3(-2, 1, -2), Vector3Zero(),
                          YELLOW, deferredShader)
  lights[1] = CreateLight(LIGHT_POINT, vec3(2, 1, 2), Vector3Zero(),
                          RED, deferredShader)
  lights[2] = CreateLight(LIGHT_POINT, vec3(-2, 1, 2), Vector3Zero(),
                          GREEN, deferredShader)
  lights[3] = CreateLight(LIGHT_POINT, vec3(2, 1, -2), Vector3Zero(),
                          BLUE, deferredShader)

  const CUBE_SCALE = 0.25'f32
  var cubePositions: array[MAX_CUBES, Vector3]
  var cubeRotations: array[MAX_CUBES, float32]

  for i in 0 ..< MAX_CUBES:
    cubePositions[i] = vec3(rand(9).float32 - 5, rand(4).float32,
                            rand(9).float32 - 5)
    cubeRotations[i] = rand(359).float32

  var mode = DEFERRED_SHADING

  rlEnableDepthTest()

  SetTargetFPS(60)                   # Set our game to run at 60 frames-per-second
  #---------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():
    # Update
    #----------------------------------------------------------------------------------
    UpdateCamera(camera, CAMERA_ORBITAL.ord)

    # Update the shader with the camera view vector (points towards { 0.0f, 0.0f, 0.0f })
    SetShaderValue(deferredShader,
                   deferredShader.locs[SHADER_LOC_VECTOR_VIEW.ord], camera.position)

    # Check key inputs to enable/disable lights
    if IsKeyPressed(KEY_Y): lights[0].enabled = not lights[0].enabled
    if IsKeyPressed(KEY_R): lights[1].enabled = not lights[1].enabled
    if IsKeyPressed(KEY_G): lights[2].enabled = not lights[2].enabled
    if IsKeyPressed(KEY_B): lights[3].enabled = not lights[3].enabled

    # Check key inputs to switch between G-buffer textures
    if IsKeyPressed(KEY_ONE): mode = DEFERRED_POSITION
    if IsKeyPressed(KEY_TWO): mode = DEFERRED_NORMAL
    if IsKeyPressed(KEY_THREE): mode = DEFERRED_ALBEDO
    if IsKeyPressed(KEY_FOUR): mode = DEFERRED_SHADING

    # Update light values (actually, only enable/disable them)
    for i in 0 ..< MAX_LIGHTS: UpdateLightValues(deferredShader, lights[i])
    #----------------------------------------------------------------------------------

    # Draw
    # ---------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    # Draw to the geometry buffer by first activating it
    rlEnableFramebuffer(gBuffer.framebuffer)
    rlClearScreenBuffers()  # Clear color and depth buffer

    rlDisableColorBlend()
    BeginMode3D(camera)
    # NOTE: We have to use rlEnableShader here. `BeginShaderMode` or thus `rlSetShader`
    # will not work, as they won't immediately load the shader program.
    rlEnableShader(gbufferShader.id)
    # When drawing a model here, make sure that the material's shaders
    # are set to the gbuffer shader!
    DrawModel(model, Vector3Zero(), 1.0, WHITE)
    DrawModel(cube, vec3(0.0, 1.0, 0.0), 1.0, WHITE)

    for i in 0 ..< MAX_CUBES:
      let position = cubePositions[i]
      DrawModelEx(cube, position, vec3(1, 1, 1), cubeRotations[i],
                  vec3(CUBE_SCALE, CUBE_SCALE, CUBE_SCALE), WHITE)

    rlDisableShader()
    EndMode3D()
    rlEnableColorBlend()

    # Go back to the default framebuffer (0) and draw our deferred shading.
    rlDisableFramebuffer()
    rlClearScreenBuffers() # Clear color & depth buffer

    case mode
    of DEFERRED_SHADING:
      BeginMode3D(camera)
      rlDisableColorBlend()
      rlEnableShader(deferredShader.id)
      # Activate our g-buffer textures
      # These will now be bound to the sampler2D uniforms `gPosition`, `gNormal`,
      # and `gAlbedoSpec`
      rlActiveTextureSlot(0)
      rlEnableTexture(gBuffer.positionTexture)
      rlActiveTextureSlot(1)
      rlEnableTexture(gBuffer.normalTexture)
      rlActiveTextureSlot(2)
      rlEnableTexture(gBuffer.albedoSpecTexture)

      # Finally, we draw a fullscreen quad to our default framebuffer
      # This will now be shaded using our deferred shader
      rlLoadDrawQuad()
      rlDisableShader()
      rlEnableColorBlend()
      EndMode3D()

      # As a last step, we now copy over the depth buffer from our g-buffer to the default framebuffer.
      rlBindFramebuffer(RL_READ_FRAMEBUFFER.uint32, gBuffer.framebuffer)
      rlBindFramebuffer(RL_DRAW_FRAMEBUFFER.uint32, 0)
      rlBlitFramebuffer(0, 0, screenWidth, screenHeight, 0, 0, screenWidth, screenHeight, 0x00000100)    # GL_DEPTH_BUFFER_BIT
      rlDisableFramebuffer()

      # Since our shader is now done and disabled, we can draw our lights in default
      # forward rendering
      BeginMode3D(camera)
      rlEnableShader(rlGetShaderIdDefault())
      for i in 0 ..< MAX_LIGHTS:
        if lights[i].enabled:
          DrawSphereEx(lights[i].position, 0.2, 8, 8, lights[i].color)
        else:
          DrawSphereWires(lights[i].position, 0.2, 8, 8,
                          ColorAlpha(lights[i].color, 0.3))
      rlDisableShader()
      EndMode3D()

      DrawText("FINAL RESULT", 10, screenHeight - 30, 20, DARKGREEN)
    of DEFERRED_POSITION:
      DrawTextureRec(Texture2D(id: gBuffer.positionTexture,
                               width: screenWidth, height: screenHeight),
                     rect(0, 0, screenWidth.float32, -screenHeight.float32),
                     Vector2Zero(), RAYWHITE)

      DrawText("POSITION TEXTURE", 10, screenHeight - 30, 20, DARKGREEN)
    of DEFERRED_NORMAL:
      DrawTextureRec(Texture2D(id: gBuffer.normalTexture,
                               width: screenWidth, height: screenHeight),
                     rect(0, 0, screenWidth.float32, -screenHeight.float32),
                     Vector2Zero(), RAYWHITE)

      DrawText("NORMAL TEXTURE", 10, screenHeight - 30, 20, DARKGREEN)
    of DEFERRED_ALBEDO:
      DrawTextureRec(Texture2D(id: gBuffer.albedoSpecTexture,
                               width: screenWidth, height: screenHeight),
                     rect(0, 0, screenWidth.float32, -screenHeight.float32),
                     Vector2Zero(), RAYWHITE)

      DrawText("ALBEDO TEXTURE", 10, screenHeight - 30, 20, DARKGREEN)

    DrawText("Toggle lights keys: [Y][R][G][B]", 10, 40, 20, DARKGRAY)
    DrawText("Switch G-buffer textures: [1][2][3][4]", 10, 70, 20, DARKGRAY)

    DrawFPS(10, 10)

    EndDrawing()
    # -----------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  UnloadModel(model)     # Unload the models
  UnloadModel(cube)

  UnloadShader(deferredShader) # Unload shaders
  UnloadShader(gbufferShader)

  # Unload geometry buffer and all attached textures
  rlUnloadFramebuffer(gBuffer.framebuffer)
  rlUnloadTexture(gBuffer.positionTexture)
  rlUnloadTexture(gBuffer.normalTexture)
  rlUnloadTexture(gBuffer.albedoSpecTexture)
  rlUnloadTexture(gBuffer.depthRenderbuffer)

  CloseWindow()          # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
