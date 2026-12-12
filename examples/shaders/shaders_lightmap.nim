## raylib [shaders] example - lightmap
##
## NOTE: This example requires raylib OpenGL 3.3 or ES2 versions for shaders support,
##         OpenGL 1.1 does not support shaders, recompile raylib to OpenGL 3.3 version.
##
## NOTE: Shaders used in this example are #version 330 (OpenGL 3.3).
##
## Example contributed by Jussi Viitala (@nullstare) and reviewed by Ramon Santamaria (@raysan5)
##
## Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
## BSD-like license that allows static linking with closed source software
##
## Copyright (c) 2019-2024 Jussi Viitala (@nullstare) and Ramon Santamaria (@raysan5)
import rayndl

const GLSL_VERSION = 330  # PLATFORM_DESKTOP (100 on Android/Web in the C original)

const MAP_SIZE = 10

proc run() =
  # Initialization
  #--------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  SetConfigFlags(FLAG_MSAA_4X_HINT)  # Enable Multi Sampling Anti Aliasing 4x (if available)
  InitWindow(screenWidth, screenHeight, "raylib [shaders] example - lightmap")

  # Define the camera to look into our 3d world
  var camera = Camera3D(position: vec3(4.0, 6.0, 8.0),   # Camera position
                        target: vec3(0.0, 0.0, 0.0),     # Camera looking at point
                        up: vec3(0.0, 1.0, 0.0),         # Camera up vector (rotation towards target)
                        fovy: 45.0,                      # Camera field-of-view Y
                        projection: CAMERA_PERSPECTIVE.ord)  # Camera projection type

  var mesh = GenMeshPlane(MAP_SIZE.float32, MAP_SIZE.float32, 1, 1)

  # GenMeshPlane doesn't generate texcoords2 so we will upload them separately
  mesh.texcoords2 = newSeq[float32](mesh.vertexCount * 2)

  # X                          # Y
  mesh.texcoords2[0] = 0.0'f32; mesh.texcoords2[1] = 0.0'f32
  mesh.texcoords2[2] = 1.0'f32; mesh.texcoords2[3] = 0.0'f32
  mesh.texcoords2[4] = 0.0'f32; mesh.texcoords2[5] = 1.0'f32
  mesh.texcoords2[6] = 1.0'f32; mesh.texcoords2[7] = 1.0'f32

  # Load a new texcoords2 attributes buffer
  mesh.vboId[SHADER_LOC_VERTEX_TEXCOORD02.ord] =
    rlLoadVertexBuffer(addr mesh.texcoords2[0], mesh.vertexCount * 2 * sizeof(float32), false)
  discard rlEnableVertexArray(mesh.vaoId)

  # Index 5 is for texcoords2
  rlSetVertexAttribute(5, 2, RL_FLOAT, false, 0, 0)
  rlEnableVertexAttribute(5)
  rlDisableVertexArray()

  # Load lightmap shader
  var shader = LoadShader(TextFormat("resources/shaders/glsl%i/lightmap.vs", GLSL_VERSION),
                          TextFormat("resources/shaders/glsl%i/lightmap.fs", GLSL_VERSION))

  var texture = LoadTexture("resources/cubicmap_atlas.png")
  var light = LoadTexture("resources/spark_flame.png")

  GenTextureMipmaps(texture)
  SetTextureFilter(texture, TEXTURE_FILTER_TRILINEAR)

  var lightmap = LoadRenderTexture(MAP_SIZE, MAP_SIZE)

  SetTextureFilter(lightmap.texture, TEXTURE_FILTER_TRILINEAR)

  var material = LoadMaterialDefault()
  material.shaderId = shader.id.int  # rayndl: Material stores shaderId, not a Shader
  material.maps[MATERIAL_MAP_ALBEDO.ord].texture = texture
  material.maps[MATERIAL_MAP_METALNESS.ord].texture = lightmap.texture

  # Drawing to lightmap
  BeginTextureMode(lightmap)
  ClearBackground(BLACK)

  BeginBlendMode(BLEND_ADDITIVE)
  DrawTexturePro(light,
                 rect(0, 0, light.width.float32, light.height.float32),
                 rect(0, 0, 20, 20),
                 vec2(10.0, 10.0),
                 0.0,
                 RED)
  DrawTexturePro(light,
                 rect(0, 0, light.width.float32, light.height.float32),
                 rect(8, 4, 20, 20),
                 vec2(10.0, 10.0),
                 0.0,
                 BLUE)
  DrawTexturePro(light,
                 rect(0, 0, light.width.float32, light.height.float32),
                 rect(8, 8, 10, 10),
                 vec2(5.0, 5.0),
                 0.0,
                 GREEN)
  BeginBlendMode(BLEND_ALPHA)
  EndTextureMode()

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
    BeginDrawing()
    ClearBackground(RAYWHITE)

    BeginMode3D(camera)
    DrawMesh(mesh, material, MatrixIdentity())
    EndMode3D()

    DrawFPS(10, 10)

    DrawTexturePro(lightmap.texture,
                   rect(0, 0, -MAP_SIZE.float32, -MAP_SIZE.float32),
                   rect((GetRenderWidth() - MAP_SIZE * 8 - 10).float32, 10, (MAP_SIZE * 8).float32, (MAP_SIZE * 8).float32),
                   vec2(0.0, 0.0),
                   0.0,
                   WHITE)

    DrawText("lightmap", GetRenderWidth() - 66, 16 + MAP_SIZE * 8, 10, GRAY)
    DrawText("10x10 pixels", GetRenderWidth() - 76, 30 + MAP_SIZE * 8, 10, GRAY)

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  UnloadMesh(mesh)       # Unload the mesh
  UnloadShader(shader)   # Unload shader
  UnloadTexture(texture) # Unload texture
  UnloadTexture(light)   # Unload texture

  CloseWindow()          # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
