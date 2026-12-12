## raylib [shaders] example - Shadowmap
##
## Example originally created with raylib 5.0, last time updated with raylib 5.0
##
## Example contributed by @TheManTheMythTheGameDev and reviewed by Ramon Santamaria (@raysan5)
##
## Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
## BSD-like license that allows static linking with closed source software
import rayndl

const GLSL_VERSION = 330  # PLATFORM_DESKTOP (120 on Android/Web in the C original)

const SHADOWMAP_RESOLUTION = 1024

proc LoadShadowmapRenderTexture(width, height: int): RenderTexture2D =
  result.id = rlLoadFramebuffer() # Load an empty framebuffer
  result.texture.width = width
  result.texture.height = height

  if result.id > 0:
    rlEnableFramebuffer(result.id)

    # Create depth texture
    # We don't need a color texture for the shadowmap
    result.depth.id = rlLoadTextureDepth(width, height, false)
    result.depth.width = width
    result.depth.height = height
    result.depth.format = 19       #DEPTH_COMPONENT_24BIT?
    result.depth.mipmaps = 1

    # Attach depth texture to FBO
    rlFramebufferAttach(result.id, result.depth.id, RL_ATTACHMENT_DEPTH.ord, RL_ATTACHMENT_TEXTURE2D.ord, 0)

    # Check if fbo is complete with attachments (valid)
    if rlFramebufferComplete(result.id):
      TraceLog(LOG_INFO, "FBO: [ID %i] Framebuffer object created successfully", result.id)

    rlDisableFramebuffer()
  else:
    TraceLog(LOG_WARNING, "FBO: Framebuffer object can not be created")

# Unload shadowmap render texture from GPU memory (VRAM)
proc UnloadShadowmapRenderTexture(target: RenderTexture2D) =
  if target.id > 0:
    # NOTE: Depth texture/renderbuffer is automatically
    # queried and deleted before deleting framebuffer
    rlUnloadFramebuffer(target.id)

proc DrawScene(cube, robot: Model) =
  DrawModelEx(cube, Vector3Zero(), vec3(0.0, 1.0, 0.0), 0.0, vec3(10.0, 1.0, 10.0), BLUE)
  DrawModelEx(cube, vec3(1.5, 1.0, -1.5), vec3(0.0, 1.0, 0.0), 0.0, Vector3One(), WHITE)
  DrawModelEx(robot, vec3(0.0, 0.5, 0.0), vec3(0.0, 1.0, 0.0), 0.0, vec3(1.0, 1.0, 1.0), RED)

proc run() =
  # Initialization
  #--------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  SetConfigFlags(FLAG_MSAA_4X_HINT)
  # Shadows are a HUGE topic, and this example shows an extremely simple implementation of the shadowmapping algorithm,
  # which is the industry standard for shadows. This algorithm can be extended in a ridiculous number of ways to improve
  # realism and also adapt it for different scenes. This is pretty much the simplest possible implementation.
  InitWindow(screenWidth, screenHeight, "raylib [shaders] example - shadowmap")

  var cam = Camera3D(position: vec3(10.0, 10.0, 10.0),
                     target: Vector3Zero(),
                     up: vec3(0.0, 1.0, 0.0),
                     fovy: 45.0,
                     projection: CAMERA_PERSPECTIVE.ord)

  var shadowShader = LoadShader(TextFormat("resources/shaders/glsl%i/shadowmap.vs", GLSL_VERSION),
                                TextFormat("resources/shaders/glsl%i/shadowmap.fs", GLSL_VERSION))
  # NOTE: in C, Shader.locs is a fixed array; in Nim it is a seq and a
  # failed LoadShader leaves it empty, so size it before indexing.
  shadowShader.locs.setLen(RL_MAX_SHADER_LOCATIONS)
  shadowShader.locs[SHADER_LOC_VECTOR_VIEW.ord] = GetShaderLocation(shadowShader, "viewPos")
  var lightDir = Vector3Normalize(vec3(0.35, -1.0, -0.35))
  let lightColor = WHITE
  let lightColorNormalized = ColorNormalize(lightColor)
  let lightDirLoc = GetShaderLocation(shadowShader, "lightDir")
  let lightColLoc = GetShaderLocation(shadowShader, "lightColor")
  SetShaderValue(shadowShader, lightDirLoc, lightDir)
  SetShaderValue(shadowShader, lightColLoc, lightColorNormalized)
  let ambientLoc = GetShaderLocation(shadowShader, "ambient")
  SetShaderValue(shadowShader, ambientLoc, vec4(0.1, 0.1, 0.1, 1.0))
  let lightVPLoc = GetShaderLocation(shadowShader, "lightVP")
  let shadowMapLoc = GetShaderLocation(shadowShader, "shadowMap")
  let shadowMapResolution = SHADOWMAP_RESOLUTION.int32
  SetShaderValue(shadowShader, GetShaderLocation(shadowShader, "shadowMapResolution"), shadowMapResolution)

  var cube = LoadModelFromMesh(GenMeshCube(1.0, 1.0, 1.0))
  cube.materials[0].shaderId = shadowShader.id.int  # rayndl: Material stores shaderId
  var robot = LoadModel("resources/models/robot.glb")
  for i in 0 ..< robot.materialCount:
    robot.materials[i].shaderId = shadowShader.id.int
  var animCount = 0
  var robotAnimations = LoadModelAnimations("resources/models/robot.glb", animCount)

  var shadowMap = LoadShadowmapRenderTexture(SHADOWMAP_RESOLUTION, SHADOWMAP_RESOLUTION)
  # For the shadowmapping algorithm, we will be rendering everything from the light's point of view
  var lightCam = Camera3D(position: Vector3Scale(lightDir, -15.0),
                          target: Vector3Zero(),
                          # Use an orthographic projection for directional lights
                          up: vec3(0.0, 1.0, 0.0),
                          fovy: 20.0,
                          projection: CAMERA_ORTHOGRAPHIC.ord)

  SetTargetFPS(60)
  #--------------------------------------------------------------------------------------
  var fc = 0

  # Main game loop
  while not WindowShouldClose():    # Detect window close button or ESC key
    # Update
    #----------------------------------------------------------------------------------
    let dt = GetFrameTime()

    let cameraPos = cam.position
    SetShaderValue(shadowShader, shadowShader.locs[SHADER_LOC_VECTOR_VIEW.ord], cameraPos)
    UpdateCamera(cam, CAMERA_ORBITAL.ord)

    inc fc
    fc = fc mod robotAnimations[0].frameCount
    UpdateModelAnimation(robot, robotAnimations[0], fc)

    const cameraSpeed = 0.05'f32
    if IsKeyDown(KEY_LEFT):
      if lightDir.x < 0.6'f32:
        lightDir.x += cameraSpeed * 60.0'f32 * dt
    if IsKeyDown(KEY_RIGHT):
      if lightDir.x > -0.6'f32:
        lightDir.x -= cameraSpeed * 60.0'f32 * dt
    if IsKeyDown(KEY_UP):
      if lightDir.z < 0.6'f32:
        lightDir.z += cameraSpeed * 60.0'f32 * dt
    if IsKeyDown(KEY_DOWN):
      if lightDir.z > -0.6'f32:
        lightDir.z -= cameraSpeed * 60.0'f32 * dt
    lightDir = Vector3Normalize(lightDir)
    lightCam.position = Vector3Scale(lightDir, -15.0)
    SetShaderValue(shadowShader, lightDirLoc, lightDir)

    # Draw
    #----------------------------------------------------------------------------------
    BeginDrawing()

    # First, render all objects into the shadowmap
    # The idea is, we record all the objects' depths (as rendered from the light source's point of view) in a buffer
    # Anything that is "visible" to the light is in light, anything that isn't is in shadow
    # We can later use the depth buffer when rendering everything from the player's point of view
    # to determine whether a given point is "visible" to the light

    # Record the light matrices for future use!
    var lightView: Matrix
    var lightProj: Matrix
    BeginTextureMode(shadowMap)
    ClearBackground(WHITE)
    BeginMode3D(lightCam)
    lightView = rlGetMatrixModelview()
    lightProj = rlGetMatrixProjection()
    DrawScene(cube, robot)
    EndMode3D()
    EndTextureMode()
    let lightViewProj = MatrixMultiply(lightView, lightProj)

    ClearBackground(RAYWHITE)

    SetShaderValueMatrix(shadowShader, lightVPLoc, lightViewProj)

    rlEnableShader(shadowShader.id)
    var slot = 10'i32 # Can be anything 0 to 15, but 0 will probably be taken up
    rlActiveTextureSlot(10)
    rlEnableTexture(shadowMap.depth.id)
    rlSetUniform(shadowMapLoc, addr slot, SHADER_UNIFORM_INT.ord, 1)

    BeginMode3D(cam)

    # Draw the same exact things as we drew in the shadowmap!
    DrawScene(cube, robot)

    EndMode3D()

    DrawText("Shadows in raylib using the shadowmapping algorithm!", screenWidth - 320, screenHeight - 20, 10, GRAY)
    DrawText("Use the arrow keys to rotate the light!", 10, 10, 30, RED)

    EndDrawing()

    if IsKeyPressed(KEY_F):
      TakeScreenshot("shaders_shadowmap.png")
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------

  UnloadShader(shadowShader)
  UnloadModel(cube)
  UnloadModel(robot)
  UnloadModelAnimations(robotAnimations, animCount)
  UnloadShadowmapRenderTexture(shadowMap)

  CloseWindow()        # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
