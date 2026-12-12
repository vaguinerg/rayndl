## *******************************************************************************************
## *
## *   raylib [models] example - Skybox loading and drawing
## *
## *   Example originally created with raylib 1.8, last time updated with raylib 4.0
## *
## *   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
## *   BSD-like license that allows static linking with closed source software
## *
## *   Copyright (c) 2017-2024 Ramon Santamaria (@raysan5)
## *
## ********************************************************************************************
import rayndl
# NOTE: rlgl and raymath are included in rayndl
# (raymath required for: MatrixPerspective(), MatrixLookAt())

when defined(android):
  const GLSL_VERSION = 100
else: # PLATFORM_DESKTOP
  const GLSL_VERSION = 330

# Generate cubemap (6 faces) from equirectangular (panorama) texture
proc GenTextureCubemap(shader: Shader, panorama: Texture2D, size, format: int): TextureCubemap

# ------------------------------------------------------------------------------------
# Program main entry point
# ------------------------------------------------------------------------------------
proc run() =
  # Initialization
  # --------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  InitWindow(screenWidth, screenHeight, "raylib [models] example - skybox loading and drawing")

  # Define the camera to look into our 3d world
  var camera = Camera3D()
  camera.position = vec3(1.0, 1.0, 1.0)    # Camera position
  camera.target = vec3(4.0, 1.0, 4.0)      # Camera looking at point
  camera.up = vec3(0.0, 1.0, 0.0)          # Camera up vector (rotation towards target)
  camera.fovy = 45.0                       # Camera field-of-view Y
  camera.projection = CAMERA_PERSPECTIVE.ord # Camera projection type

  # Load skybox model
  var cube = GenMeshCube(1.0, 1.0, 1.0)
  var skybox = LoadModelFromMesh(cube)

  # Set this to true to use an HDR Texture, Note that raylib must be built with HDR Support for this to work SUPPORT_FILEFORMAT_HDR
  let useHDR = false

  # Load skybox shader and set required locations
  # NOTE: Some locations are automatically set at shader loading
  # NOTE: rayndl's Material has shaderId instead of a Shader object,
  # so the shader is kept in a variable and its id assigned.
  var skyboxShader = LoadShader(TextFormat("resources/shaders/glsl%i/skybox.vs", GLSL_VERSION),
                                        TextFormat("resources/shaders/glsl%i/skybox.fs", GLSL_VERSION))
  skybox.materials[0].shaderId = skyboxShader.id.int

  SetShaderValue(skyboxShader, GetShaderLocation(skyboxShader, "environmentMap"), MATERIAL_MAP_CUBEMAP.ord.int32)
  SetShaderValue(skyboxShader, GetShaderLocation(skyboxShader, "doGamma"), (if useHDR: 1'i32 else: 0'i32))
  SetShaderValue(skyboxShader, GetShaderLocation(skyboxShader, "vflipped"), (if useHDR: 1'i32 else: 0'i32))

  # Load cubemap shader and setup required shader locations
  var shdrCubemap = LoadShader(TextFormat("resources/shaders/glsl%i/cubemap.vs", GLSL_VERSION),
                                TextFormat("resources/shaders/glsl%i/cubemap.fs", GLSL_VERSION))

  SetShaderValue(shdrCubemap, GetShaderLocation(shdrCubemap, "equirectangularMap"), 0'i32)

  var skyboxFileName = ""

  if useHDR:
    discard TextCopy(skyboxFileName, "resources/dresden_square_2k.hdr")

    # Load HDR panorama (sphere) texture
    var panorama = LoadTexture(skyboxFileName)

    # Generate cubemap (texture with 6 quads-cube-mapping) from panorama HDR texture
    # NOTE 1: New texture is generated rendering to texture, shader calculates the sphere->cube coordinates mapping
    # NOTE 2: It seems on some Android devices WebGL, fbo does not properly support a FLOAT-based attachment,
    # despite texture can be successfully created.. so using PIXELFORMAT_UNCOMPRESSED_R8G8B8A8 instead of PIXELFORMAT_UNCOMPRESSED_R32G32B32A32
    skybox.materials[0].maps[MATERIAL_MAP_CUBEMAP.ord].texture = GenTextureCubemap(shdrCubemap, panorama, 1024, PIXELFORMAT_UNCOMPRESSED_R8G8B8A8.ord)

    UnloadTexture(panorama)        # Texture not required anymore, cubemap already generated
  else:
    var img = LoadImage("resources/skybox.png")
    skybox.materials[0].maps[MATERIAL_MAP_CUBEMAP.ord].texture = LoadTextureCubemap(img, CUBEMAP_LAYOUT_AUTO_DETECT)    # CUBEMAP_LAYOUT_PANORAMA
    UnloadImage(img)

  DisableCursor()                    # Limit cursor to relative movement inside the window

  SetTargetFPS(60)                   # Set our game to run at 60 frames-per-second
  # --------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():        # Detect window close button or ESC key
    # Update
    # ----------------------------------------------------------------------------------
    UpdateCamera(camera, CAMERA_FIRST_PERSON.ord)

    # Load new cubemap texture on drag&drop
    if IsFileDropped():
      var droppedFiles = LoadDroppedFiles()

      if droppedFiles.count == 1:         # Only support one file dropped
        if IsFileExtension(droppedFiles.paths[0], ".png;.jpg;.hdr;.bmp;.tga"):
          # Unload current cubemap texture to load new one
          UnloadTexture(skybox.materials[0].maps[MATERIAL_MAP_CUBEMAP.ord].texture)

          if useHDR:
            # Load HDR panorama (sphere) texture
            var panorama = LoadTexture(droppedFiles.paths[0])

            # Generate cubemap from panorama texture
            skybox.materials[0].maps[MATERIAL_MAP_CUBEMAP.ord].texture = GenTextureCubemap(shdrCubemap, panorama, 1024, PIXELFORMAT_UNCOMPRESSED_R8G8B8A8.ord)

            UnloadTexture(panorama)    # Texture not required anymore, cubemap already generated
          else:
            var img = LoadImage(droppedFiles.paths[0])
            skybox.materials[0].maps[MATERIAL_MAP_CUBEMAP.ord].texture = LoadTextureCubemap(img, CUBEMAP_LAYOUT_AUTO_DETECT)
            UnloadImage(img)

          discard TextCopy(skyboxFileName, droppedFiles.paths[0])

      UnloadDroppedFiles(droppedFiles)    # Unload filepaths from memory
    # ----------------------------------------------------------------------------------

    # Draw
    # ----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    BeginMode3D(camera)

    # We are inside the cube, we need to disable backface culling!
    rlDisableBackfaceCulling()
    rlDisableDepthMask()
    DrawModel(skybox, vec3(0, 0, 0), 1.0, WHITE)
    rlEnableBackfaceCulling()
    rlEnableDepthMask()

    DrawGrid(10, 1.0)

    EndMode3D()

    if useHDR: DrawText(TextFormat("Panorama image from hdrihaven.com: %s", GetFileName(skyboxFileName)), 10, GetScreenHeight() - 20, 10, BLACK)
    else: DrawText(TextFormat(": %s", GetFileName(skyboxFileName)), 10, GetScreenHeight() - 20, 10, BLACK)

    DrawFPS(10, 10)

    EndDrawing()
    # ----------------------------------------------------------------------------------

  # De-Initialization
  # --------------------------------------------------------------------------------------
  UnloadShader(skyboxShader)
  UnloadTexture(skybox.materials[0].maps[MATERIAL_MAP_CUBEMAP.ord].texture)

  UnloadModel(skybox)        # Unload skybox model

  CloseWindow()              # Close window and OpenGL context
  # --------------------------------------------------------------------------------------

# Generate cubemap texture from HDR texture
proc GenTextureCubemap(shader: Shader, panorama: Texture2D, size, format: int): TextureCubemap =
  var cubemap = TextureCubemap()

  rlDisableBackfaceCulling()     # Disable backface culling to render inside the cube

  # STEP 1: Setup framebuffer
  # ------------------------------------------------------------------------------------------
  let rbo = rlLoadTextureDepth(size, size, true)
  cubemap.id = rlLoadTextureCubemap(nil, size, format, 1)

  let fbo = rlLoadFramebuffer()
  rlFramebufferAttach(fbo, rbo, RL_ATTACHMENT_DEPTH.ord, RL_ATTACHMENT_RENDERBUFFER.ord, 0)
  rlFramebufferAttach(fbo, cubemap.id, RL_ATTACHMENT_COLOR_CHANNEL0.ord, RL_ATTACHMENT_CUBEMAP_POSITIVE_X.ord, 0)

  # Check if framebuffer is complete with attachments (valid)
  if rlFramebufferComplete(fbo): TraceLog(LOG_INFO, "FBO: [ID %i] Framebuffer object created successfully", fbo)
  # ------------------------------------------------------------------------------------------

  # STEP 2: Draw to framebuffer
  # ------------------------------------------------------------------------------------------
  # NOTE: Shader is used to convert HDR equirectangular environment map to cubemap equivalent (6 faces)
  rlEnableShader(shader.id)

  # Define projection matrix and send it to shader
  let matFboProjection = MatrixPerspective(90.0 * DEG2RAD.float64, 1.0, rlGetCullDistanceNear(), rlGetCullDistanceFar())
  rlSetUniformMatrix(shader.locs[SHADER_LOC_MATRIX_PROJECTION.ord], matFboProjection)

  # Define view matrix for every side of the cubemap
  let fboViews: array[6, Matrix] = [
      MatrixLookAt(vec3(0.0, 0.0, 0.0), vec3( 1.0,  0.0,  0.0), vec3(0.0, -1.0,  0.0)),
      MatrixLookAt(vec3(0.0, 0.0, 0.0), vec3(-1.0,  0.0,  0.0), vec3(0.0, -1.0,  0.0)),
      MatrixLookAt(vec3(0.0, 0.0, 0.0), vec3( 0.0,  1.0,  0.0), vec3(0.0,  0.0,  1.0)),
      MatrixLookAt(vec3(0.0, 0.0, 0.0), vec3( 0.0, -1.0,  0.0), vec3(0.0,  0.0, -1.0)),
      MatrixLookAt(vec3(0.0, 0.0, 0.0), vec3( 0.0,  0.0,  1.0), vec3(0.0, -1.0,  0.0)),
      MatrixLookAt(vec3(0.0, 0.0, 0.0), vec3( 0.0,  0.0, -1.0), vec3(0.0, -1.0,  0.0))
  ]

  rlViewport(0, 0, size, size)   # Set viewport to current fbo dimensions

  # Activate and enable texture for drawing to cubemap faces
  rlActiveTextureSlot(0)
  rlEnableTexture(panorama.id)

  for i in 0 ..< 6:
    # Set the view matrix for the current cube face
    rlSetUniformMatrix(shader.locs[SHADER_LOC_MATRIX_VIEW.ord], fboViews[i])

    # Select the current cubemap face attachment for the fbo
    # WARNING: This function by default enables->attach->disables fbo!!!
    rlFramebufferAttach(fbo, cubemap.id, RL_ATTACHMENT_COLOR_CHANNEL0.ord, RL_ATTACHMENT_CUBEMAP_POSITIVE_X.ord + i, 0)
    rlEnableFramebuffer(fbo)

    # Load and draw a cube, it uses the current enabled texture
    rlClearScreenBuffers()
    rlLoadDrawCube()

    # ALTERNATIVE: Try to use internal batch system to draw the cube instead of rlLoadDrawCube
    # for some reason this method does not work, maybe due to cube triangles definition? normals pointing out?
    # TODO: Investigate this issue...
    #rlSetTexture(panorama.id) # WARNING: It must be called after enabling current framebuffer if using internal batch system!
    #rlClearScreenBuffers()
    #DrawCubeV(Vector3Zero(), Vector3One(), WHITE)
    #rlDrawRenderBatchActive()
  # ------------------------------------------------------------------------------------------

  # STEP 3: Unload framebuffer and reset state
  # ------------------------------------------------------------------------------------------
  rlDisableShader()          # Unbind shader
  rlDisableTexture()         # Unbind texture
  rlDisableFramebuffer()     # Unbind framebuffer
  rlUnloadFramebuffer(fbo)   # Unload framebuffer (and automatically attached depth texture/renderbuffer)

  # Reset viewport dimensions to default
  rlViewport(0, 0, rlGetFramebufferWidth(), rlGetFramebufferHeight())
  rlEnableBackfaceCulling()
  # ------------------------------------------------------------------------------------------

  cubemap.width = size
  cubemap.height = size
  cubemap.mipmaps = 1
  cubemap.format = format

  cubemap

rayndlMain: run()
