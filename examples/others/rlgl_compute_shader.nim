## *******************************************************************************************
## *
## *   raylib [rlgl] example - compute shader - Conway's Game of Life
## *
## *   NOTE: This example requires raylib OpenGL 4.3 versions for compute shaders support,
## *         shaders used in this example are #version 430 (OpenGL 4.3)
## *
## *   Example originally created with raylib 4.0, last time updated with raylib 2.5
## *
## *   Example contributed by Teddy Astie (@tsnake41) and reviewed by Ramon Santamaria (@raysan5)
## *
## *   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
## *   BSD-like license that allows static linking with closed source software
## *
## *   Copyright (c) 2021-2024 Teddy Astie (@tsnake41)
## *
## *   Translated to Nim/rayndl from raylib 5.5 examples/others/rlgl_compute_shader.c
## *
## *   NOTE (rayndl): there is no OpenGL; rlgl compute shaders run on
## *   SDL_GPU (Vulkan/Metal/D3D12). GLSL compute/fragment source is
## *   compiled with an external glslc/glslangValidator on Vulkan when
## *   one is found (see README, "Known limitations"), and binding an
## *   SSBO for a graphics shader is recorded but not visible to it,
## *   so the Game-of-Life fragment-shader SSBO read below does not
## *   render the grid on rayndl yet (the compute passes do run).
## *   BUG (rayndl, verified 2026-12-12 headless Xvfb + SwiftShader
## *   Vulkan, glslc from the Android NDK): drawing with the
## *   gol_render shader (SSBO block in the fragment shader)
## *   segfaults inside the first EndDrawing() ("SIGSEGV: Illegal
## *   storage access"), instead of merely not seeing the SSBO as
## *   the README describes. Removing BeginShaderMode/EndShaderMode
## *   (keeping the compute dispatches) runs fine; removing only
## *   the compute dispatch still segfaults.
## *
## ********************************************************************************************

import rayndl   # rlgl functions (rlCompileShader, rlLoadShaderBuffer, ...) included

# IMPORTANT: This must match gol*.glsl GOL_WIDTH constant.
# This must be a multiple of 16 (check golLogic compute dispatch).
const GOL_WIDTH = 768

# Maximum amount of queued draw commands (squares draw from mouse down events).
const MAX_BUFFERED_TRANSFERTS = 48

# Game Of Life Update Command
type GolUpdateCmd = object
  x: uint32         # x coordinate of the gol command
  y: uint32         # y coordinate of the gol command
  w: uint32         # width of the filled zone
  enabled: uint32   # whether to enable or disable zone

# Game Of Life Update Commands SSBO
type GolUpdateSSBO = object
  count: uint32
  commands: array[MAX_BUFFERED_TRANSFERTS, GolUpdateCmd]

# ------------------------------------------------------------------------------------
# Program main entry point
# ------------------------------------------------------------------------------------
proc run() =
  # Initialization
  # --------------------------------------------------------------------------------------
  InitWindow(GOL_WIDTH, GOL_WIDTH,
             "raylib [rlgl] example - compute shader - game of life")

  var resolution = vec2(GOL_WIDTH.float32, GOL_WIDTH.float32)
  var brushSize = 8'u32

  # Game of Life logic compute shader
  var golLogicCode = LoadFileText("resources/shaders/glsl430/gol.glsl")
  let golLogicShader = rlCompileShader(golLogicCode, RL_COMPUTE_SHADER)
  let golLogicProgram = rlLoadComputeShaderProgram(golLogicShader)
  UnloadFileText(golLogicCode)

  # Game of Life logic render shader
  let golRenderShader = LoadShader("",
                                   "resources/shaders/glsl430/gol_render.glsl")
  let resUniformLoc = GetShaderLocation(golRenderShader, "resolution")

  # Game of Life transfert shader (CPU<->GPU download and upload)
  var golTransfertCode = LoadFileText(
      "resources/shaders/glsl430/gol_transfert.glsl")
  let golTransfertShader = rlCompileShader(golTransfertCode, RL_COMPUTE_SHADER)
  let golTransfertProgram = rlLoadComputeShaderProgram(golTransfertShader)
  UnloadFileText(golTransfertCode)

  # Load shader storage buffer object (SSBO), id returned
  var ssboA = rlLoadShaderBuffer(GOL_WIDTH * GOL_WIDTH * sizeof(uint32), nil,
                                 RL_DYNAMIC_COPY)
  var ssboB = rlLoadShaderBuffer(GOL_WIDTH * GOL_WIDTH * sizeof(uint32), nil,
                                 RL_DYNAMIC_COPY)
  let ssboTransfert = rlLoadShaderBuffer(sizeof(GolUpdateSSBO), nil,
                                         RL_DYNAMIC_COPY)

  var transfertBuffer: GolUpdateSSBO

  # Create a white texture of the size of the window to update
  # each pixel of the window using the fragment shader: golRenderShader
  var whiteImage = GenImageColor(GOL_WIDTH, GOL_WIDTH, WHITE)
  let whiteTex = LoadTextureFromImage(whiteImage)
  UnloadImage(whiteImage)
  # --------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():
    # Update
    # ----------------------------------------------------------------------------------
    brushSize = cast[uint32](brushSize.int32 + int32(GetMouseWheelMove()))

    if (IsMouseButtonDown(MOUSE_BUTTON_LEFT) or
        IsMouseButtonDown(MOUSE_BUTTON_RIGHT)) and
        (transfertBuffer.count < MAX_BUFFERED_TRANSFERTS.uint32):
      # Buffer a new command
      transfertBuffer.commands[transfertBuffer.count.int].x =
          cast[uint32](GetMouseX() - brushSize.int div 2)
      transfertBuffer.commands[transfertBuffer.count.int].y =
          cast[uint32](GetMouseY() - brushSize.int div 2)
      transfertBuffer.commands[transfertBuffer.count.int].w = brushSize
      transfertBuffer.commands[transfertBuffer.count.int].enabled =
          if IsMouseButtonDown(MOUSE_BUTTON_LEFT): 1'u32 else: 0'u32
      inc transfertBuffer.count
    elif transfertBuffer.count > 0:  # Process transfert buffer
      # Send SSBO buffer to GPU
      rlUpdateShaderBuffer(ssboTransfert, addr transfertBuffer,
                           sizeof(GolUpdateSSBO), 0)

      # Process SSBO commands on GPU
      rlEnableShader(golTransfertProgram)
      rlBindShaderBuffer(ssboA, 1)
      rlBindShaderBuffer(ssboTransfert, 3)
      rlComputeShaderDispatch(transfertBuffer.count.int, 1, 1) # Each GPU unit will process a command!
      rlDisableShader()

      transfertBuffer.count = 0
    else:
      # Process game of life logic
      rlEnableShader(golLogicProgram)
      rlBindShaderBuffer(ssboA, 1)
      rlBindShaderBuffer(ssboB, 2)
      rlComputeShaderDispatch(GOL_WIDTH div 16, GOL_WIDTH div 16, 1)
      rlDisableShader()

      # ssboA <-> ssboB
      let temp = ssboA
      ssboA = ssboB
      ssboB = temp

    rlBindShaderBuffer(ssboA, 1)
    SetShaderValue(golRenderShader, resUniformLoc, addr resolution,
                   SHADER_UNIFORM_VEC2)
    # ----------------------------------------------------------------------------------

    # Draw
    # ----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(BLANK)

    BeginShaderMode(golRenderShader)
    DrawTexture(whiteTex, 0, 0, WHITE)
    EndShaderMode()

    DrawRectangleLines(GetMouseX() - brushSize.int div 2,
                       GetMouseY() - brushSize.int div 2,
                       brushSize.int, brushSize.int, RED)

    DrawText("Use Mouse wheel to increase/decrease brush size", 10, 10, 20,
             WHITE)
    DrawFPS(GetScreenWidth() - 100, 10)

    EndDrawing()
    # ----------------------------------------------------------------------------------

  # De-Initialization
  # --------------------------------------------------------------------------------------
  # Unload shader buffers objects.
  rlUnloadShaderBuffer(ssboA)
  rlUnloadShaderBuffer(ssboB)
  rlUnloadShaderBuffer(ssboTransfert)

  # Unload compute shader programs
  rlUnloadShaderProgram(golTransfertProgram)
  rlUnloadShaderProgram(golLogicProgram)

  UnloadTexture(whiteTex)            # Unload white texture
  UnloadShader(golRenderShader)      # Unload rendering fragment shader

  CloseWindow()                      # Close window and OpenGL context
  # --------------------------------------------------------------------------------------

rayndlMain: run()
