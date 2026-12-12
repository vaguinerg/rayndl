## raylib [shaders] example - Depth buffer writing
##
## Example originally created with raylib 4.2, last time updated with raylib 4.2
##
## Example contributed by Buğra Alptekin Sarı (@BugraAlptekinSari) and reviewed by Ramon Santamaria (@raysan5)
##
## Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
## BSD-like license that allows static linking with closed source software
##
## Copyright (c) 2022-2024 Buğra Alptekin Sarı (@BugraAlptekinSari)
import rayndl

const GLSL_VERSION = 330  # PLATFORM_DESKTOP (100 on Android/Web in the C original)

#------------------------------------------------------------------------------------
# Declare custom functions required for the example
#------------------------------------------------------------------------------------
# Load custom render texture, create a writable depth texture buffer
proc LoadRenderTextureDepthTex(width, height: int): RenderTexture2D =
  result.id = rlLoadFramebuffer() # Load an empty framebuffer

  if result.id > 0:
    rlEnableFramebuffer(result.id)

    # Create color texture (default to RGBA)
    result.texture.id = rlLoadTexture(nil, width, height, PIXELFORMAT_UNCOMPRESSED_R8G8B8A8.ord, 1)
    result.texture.width = width
    result.texture.height = height
    result.texture.format = PIXELFORMAT_UNCOMPRESSED_R8G8B8A8.ord
    result.texture.mipmaps = 1

    # Create depth texture buffer (instead of raylib default renderbuffer)
    result.depth.id = rlLoadTextureDepth(width, height, false)
    result.depth.width = width
    result.depth.height = height
    result.depth.format = 19       #DEPTH_COMPONENT_24BIT?
    result.depth.mipmaps = 1

    # Attach color texture and depth texture to FBO
    rlFramebufferAttach(result.id, result.texture.id, RL_ATTACHMENT_COLOR_CHANNEL0.ord, RL_ATTACHMENT_TEXTURE2D.ord, 0)
    rlFramebufferAttach(result.id, result.depth.id, RL_ATTACHMENT_DEPTH.ord, RL_ATTACHMENT_TEXTURE2D.ord, 0)

    # Check if fbo is complete with attachments (valid)
    if rlFramebufferComplete(result.id):
      TraceLog(LOG_INFO, "FBO: [ID %i] Framebuffer object created successfully", result.id)

    rlDisableFramebuffer()
  else:
    TraceLog(LOG_WARNING, "FBO: Framebuffer object can not be created")

# Unload render texture from GPU memory (VRAM)
proc UnloadRenderTextureDepthTex(target: RenderTexture2D) =
  if target.id > 0:
    # Color texture attached to FBO is deleted
    rlUnloadTexture(target.texture.id)
    rlUnloadTexture(target.depth.id)

    # NOTE: Depth texture is automatically
    # queried and deleted before deleting framebuffer
    rlUnloadFramebuffer(target.id)

proc run() =
  # Initialization
  #--------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  InitWindow(screenWidth, screenHeight, "raylib [shaders] example - write depth buffer")

  # The shader inverts the depth buffer by writing into it by `gl_FragDepth = 1 - gl_FragCoord.z;`
  var shader = LoadShader("", TextFormat("resources/shaders/glsl%i/write_depth.fs", GLSL_VERSION))

  # Use Customized function to create writable depth texture buffer
  var target = LoadRenderTextureDepthTex(screenWidth, screenHeight)

  # Define the camera to look into our 3d world
  var camera = Camera3D(position: vec3(2.0, 2.0, 3.0),   # Camera position
                        target: vec3(0.0, 0.5, 0.0),     # Camera looking at point
                        up: vec3(0.0, 1.0, 0.0),         # Camera up vector (rotation towards target)
                        fovy: 45.0,                      # Camera field-of-view Y
                        projection: CAMERA_PERSPECTIVE.ord)  # Camera projection type

  SetTargetFPS(60)                   # Set our game to run at 60 frames-per-second
  #--------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():     # Detect window close button or ESC key
    # Update
    #----------------------------------------------------------------------------------
    UpdateCamera(camera, CAMERA_ORBITAL.ord)
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------

    # Draw into our custom render texture (framebuffer)
    BeginTextureMode(target)
    ClearBackground(WHITE)

    BeginMode3D(camera)
    BeginShaderMode(shader)
    DrawCubeWiresV(vec3(0.0, 0.5, 1.0), vec3(1.0, 1.0, 1.0), RED)
    DrawCubeV(vec3(0.0, 0.5, 1.0), vec3(1.0, 1.0, 1.0), PURPLE)
    DrawCubeWiresV(vec3(0.0, 0.5, -1.0), vec3(1.0, 1.0, 1.0), DARKGREEN)
    DrawCubeV(vec3(0.0, 0.5, -1.0), vec3(1.0, 1.0, 1.0), YELLOW)
    DrawGrid(10, 1.0)
    EndShaderMode()
    EndMode3D()
    EndTextureMode()

    # Draw into screen our custom render texture
    BeginDrawing()
    ClearBackground(RAYWHITE)

    DrawTextureRec(target.texture, rect(0, 0, screenWidth.float32, -screenHeight.float32), vec2(0, 0), WHITE)
    DrawFPS(10, 10)
    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  UnloadRenderTextureDepthTex(target)
  UnloadShader(shader)

  CloseWindow()        # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
