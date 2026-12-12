## *******************************************************************************************
## *
## *   raylib [shaders] example - OpenGL point particle system
## *
## *   Example originally created with raylib 3.8, last time updated with raylib 2.5
## *
## *   Example contributed by Stephan Soller (@arkanis) and reviewed by Ramon Santamaria (@raysan5)
## *
## *   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
## *   BSD-like license that allows static linking with closed source software
## *
## *   Copyright (c) 2021-2024 Stephan Soller (@arkanis) and Ramon Santamaria (@raysan5)
## *
## ********************************************************************************************
## *
## *   Mixes raylib and plain OpenGL code to draw a GL_POINTS based particle system. The
## *   primary point is to demonstrate raylib and OpenGL interop.
## *
## *   rlgl batched draw operations internally so we have to flush the current batch before
## *   doing our own OpenGL work (rlDrawRenderBatchActive()).
## *
## *   The example also demonstrates how to get the current model view projection matrix of
## *   raylib. That way raylib cameras and so on work as expected.
## *
## ********************************************************************************************
## *
## *   Translated to Nim/rayndl from raylib 5.5 examples/others/raylib_opengl_interop.c
## *
## *   NOTE (rayndl): there is no OpenGL to interop with (SDL_GPU:
## *   Vulkan/Metal/D3D12), so each plain-OpenGL call below is mapped
## *   to its rlgl equivalent, which is the interop layer rayndl
## *   offers: glGenVertexArrays/glBindVertexArray ->
## *   rlLoadVertexArray/rlEnableVertexArray, glGenBuffers/
## *   glBindBuffer/glBufferData -> rlLoadVertexBuffer/
## *   rlEnableVertexBuffer, glVertexAttribPointer ->
## *   rlSetVertexAttribute, glEnableVertexAttribArray ->
## *   rlEnableVertexAttribute, glUseProgram -> rlEnableShader/
## *   rlDisableShader, glUniform* -> SetShaderValue/
## *   SetShaderValueMatrix, glDrawArrays -> rlDrawVertexArray,
## *   glDeleteBuffers/glDeleteVertexArrays -> rlUnloadVertexBuffer/
## *   rlUnloadVertexArray. The GLSL 330 shader files are loaded as
## *   in the original (on Vulkan they need an external
## *   glslc/glslangValidator, on Metal they are transpiled to MSL;
## *   see README, "Known limitations").
## *
## *   Known visual difference: SDL_GPU pipelines here have no
## *   GL_POINTS/gl_PointSize/gl_PointCoord equivalent, and
## *   rlDrawVertexArray emits triangles interpreting attribute 0 as
## *   the vertex position, so the particles do not render as round
## *   points like in the OpenGL original.
## *
## ********************************************************************************************

import rayndl   # rlgl and raymath (MatrixMultiply, MatrixToFloat, ...) included

const GLSL_VERSION = 330

const MAX_PARTICLES = 1000

# Particle type
type Particle = object
  x: float32
  y: float32
  period: float32

# ------------------------------------------------------------------------------------
# Program main entry point
# ------------------------------------------------------------------------------------
proc run() =
  # Initialization
  # --------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  InitWindow(screenWidth, screenHeight, "raylib - point particles")

  let shader = LoadShader(
      TextFormat("resources/shaders/glsl%i/point_particle.vs", GLSL_VERSION),
      TextFormat("resources/shaders/glsl%i/point_particle.fs", GLSL_VERSION))

  let currentTimeLoc = GetShaderLocation(shader, "currentTime")
  let colorLoc = GetShaderLocation(shader, "color")

  # Initialize the vertex buffer for the particles and assign each particle random values
  var particles: array[MAX_PARTICLES, Particle]

  for i in 0 ..< MAX_PARTICLES:
    particles[i].x = GetRandomValue(20, screenWidth - 20).float32
    particles[i].y = GetRandomValue(50, screenHeight - 20).float32

    # Give each particle a slightly different period. But don't spread it to much.
    # This way the particles line up every so often and you get a glimps of what is going on.
    particles[i].period = GetRandomValue(10, 30).float32 / 10.0'f32

  # Create a plain OpenGL vertex buffer with the data and an vertex array object
  # that feeds the data from the buffer into the vertexPosition shader attribute.
  # NOTE (rayndl): rlgl vertex array/buffer instead of OpenGL VAO/VBO.
  let vao = rlLoadVertexArray()
  discard rlEnableVertexArray(vao)
  let vbo = rlLoadVertexBuffer(addr particles[0],
                               MAX_PARTICLES * sizeof(Particle), false)
  rlEnableVertexBuffer(vbo)
  # Note: LoadShader() automatically fetches the attribute index of "vertexPosition" and saves it in shader.locs[SHADER_LOC_VERTEX_POSITION]
  # NOTE (rayndl): shader.locs is empty when the shader failed to
  # load (e.g. no glslc on Vulkan); the position attribute is 0 then.
  let vertexPositionLoc =
    if IsShaderValid(shader): shader.locs[SHADER_LOC_VERTEX_POSITION.ord]
    else: 0
  rlSetVertexAttribute(vertexPositionLoc.uint32, 3, RL_FLOAT, false, 0, 0)
  rlEnableVertexAttribute(0)
  rlDisableVertexBuffer()
  rlDisableVertexArray()

  # Allows the vertex shader to set the point size of each particle individually
  # glEnable(GL_PROGRAM_POINT_SIZE)   # NOTE (rayndl): no equivalent on SDL_GPU

  SetTargetFPS(60)
  # --------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():    # Detect window close button or ESC key
    # Draw
    # ----------------------------------------------------------------------------------
    BeginDrawing()
    ClearBackground(WHITE)

    DrawRectangle(10, 10, 210, 30, MAROON)
    DrawText(TextFormat("%zu particles in one vertex buffer", MAX_PARTICLES),
             20, 20, 10, RAYWHITE)

    rlDrawRenderBatchActive()      # Draw iternal buffers data (previous draw calls)

    # Switch to plain OpenGL
    # ------------------------------------------------------------------------------
    # NOTE (rayndl): rlgl shader/vertex-array interop instead.
    rlEnableShader(shader.id)

    SetShaderValue(shader, currentTimeLoc, GetTime().float32)

    let color = ColorNormalize(Color(r: 255, g: 0, b: 0, a: 128))
    SetShaderValue(shader, colorLoc, color)

    # Get the current modelview and projection matrix so the particle system is displayed and transformed
    let modelViewProjection = MatrixMultiply(rlGetMatrixModelview(),
                                             rlGetMatrixProjection())

    if IsShaderValid(shader):
      SetShaderValueMatrix(shader,
                           shader.locs[SHADER_LOC_MATRIX_MVP.ord],
                           modelViewProjection)

    discard rlEnableVertexArray(vao)
    rlDrawVertexArray(0, MAX_PARTICLES)   # glDrawArrays(GL_POINTS, 0, MAX_PARTICLES)
    rlDisableVertexArray()

    rlDisableShader()
    # ------------------------------------------------------------------------------

    DrawFPS(screenWidth - 100, 10)

    EndDrawing()
    # ----------------------------------------------------------------------------------

  # De-Initialization
  # --------------------------------------------------------------------------------------
  rlUnloadVertexBuffer(vbo)
  rlUnloadVertexArray(vao)

  UnloadShader(shader)   # Unload shader

  CloseWindow()          # Close window and OpenGL context
  # --------------------------------------------------------------------------------------

rayndlMain: run()
