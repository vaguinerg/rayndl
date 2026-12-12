## *******************************************************************************************
## *
## *   raylib [rlgl] example - Using rlgl module as standalone module
## *
## *   rlgl library is an abstraction layer for multiple OpenGL versions (1.1, 2.1, 3.3 Core, ES 2.0)
## *   that provides a pseudo-OpenGL 1.1 immediate-mode style API (rlVertex, rlTranslate, rlRotate...)
## *
## *   WARNING: This example is intended only for PLATFORM_DESKTOP and OpenGL 3.3 Core profile.
## *       It could work on other platforms if redesigned for those platforms (out-of-scope)
## *
## *   DEPENDENCIES:
## *       glfw3     - Windows and context initialization library
## *       rlgl.h    - OpenGL abstraction layer to OpenGL 1.1, 3.3 or ES2
## *       glad.h    - OpenGL extensions initialization library (required by rlgl)
## *       raymath.h - 3D math library
## *
## *   WINDOWS COMPILATION:
## *       gcc -o rlgl_standalone.exe rlgl_standalone.c -s -Iexternal\include -I..\..\src  \
## *           -L. -Lexternal\lib -lglfw3 -lopengl32 -lgdi32 -Wall -std=c99 -DGRAPHICS_API_OPENGL_33
## *
## *   APPLE COMPILATION:
## *       gcc -o rlgl_standalone rlgl_standalone.c -I../../src -Iexternal/include -Lexternal/lib \
## *           -lglfw3 -framework CoreVideo -framework OpenGL -framework IOKit -framework Cocoa
## *           -Wno-deprecated-declarations -std=c99 -DGRAPHICS_API_OPENGL_33
## *
## *   LICENSE: zlib/libpng
## *
## *   This example is licensed under an unmodified zlib/libpng license, which is an OSI-certified,
## *   BSD-like license that allows static linking with closed source software:
## *
## *   Copyright (c) 2014-2024 Ramon Santamaria (@raysan5)
## *
## *   This software is provided "as-is", without any express or implied warranty. In no event
## *   will the authors be held liable for any damages arising from the use of this software.
## *
## *   Permission is granted to anyone to use this software for any purpose, including commercial
## *   applications, and to alter it and redistribute it freely, subject to the following restrictions:
## *
## *     1. The origin of this software must not be misrepresented; you must not claim that you
## *     wrote the original software. If you use this software in a product, an acknowledgment
## *     in the product documentation would be appreciated but is not required.
## *
## *     2. Altered source versions must be plainly marked as such, and must not be misrepresented
## *     as being the original software.
## *
## *     3. This notice may not be removed or altered from any source distribution.
## *
## ********************************************************************************************
## *
## *   Translated to Nim/rayndl from raylib 5.5 examples/others/rlgl_standalone.c
## *
## *   NOTE (rayndl): there is no GLFW and no OpenGL context to create:
## *   rayndl's InitWindow() (SDL3 window + SDL_GPU device) replaces
## *   the whole GLFW initialization block, BeginDrawing()/EndDrawing()
## *   replace glfwSwapBuffers()/glfwPollEvents(), WindowShouldClose()
## *   replaces glfwWindowShouldClose() (ESC closes, as in the GLFW
## *   key callback), and CloseWindow() replaces
## *   glfwDestroyWindow()/glfwTerminate(). Everything rlgl/raymath
## *   below is the original code; the local drawing helpers keep
## *   their bodies but are renamed with an "Rlgl" suffix because
## *   rayndl already exports DrawGrid/DrawCube/DrawCubeWires/
## *   DrawRectangleV with the same signatures.
## *
## ********************************************************************************************

# NOTE: rlgl can be configured just re-defining the following values:
# RL_DEFAULT_BATCH_BUFFER_ELEMENTS   8192    // Default internal render batch elements limits
# RL_DEFAULT_BATCH_BUFFERS              1    // Default number of batch buffers (multi-buffering)
# RL_DEFAULT_BATCH_DRAWCALLS          256    // Default number of batch draw calls (by state changes: mode, texture)
# RL_DEFAULT_BATCH_MAX_TEXTURE_UNITS    4    // Maximum number of textures units that can be activated on batch drawing (SetShaderValueTexture())
# RL_MAX_MATRIX_STACK_SIZE             32    // Maximum size of internal Matrix stack
# RL_MAX_SHADER_LOCATIONS              32    // Maximum number of shader locations supported
# RL_CULL_DISTANCE_NEAR              0.01    // Default projection matrix near cull distance
# RL_CULL_DISTANCE_FAR             1000.0    // Default projection matrix far cull distance

import rayndl   # rlgl (OpenGL abstraction layer) and raymath included

# Color, 4 components, R8G8B8A8 (32bit) and Camera are rayndl's
# Color/Camera3D types, with the same fields as the local structs
# defined by the C example; RED, RAYWHITE and DARKGRAY are rayndl's
# color constants, with the same values.

# ----------------------------------------------------------------------------------
# Module specific Functions Declaration
# ----------------------------------------------------------------------------------

# Drawing functions (uses rlgl functionality)
proc DrawGridRlgl(slices: int, spacing: float32)
proc DrawCubeRlgl(position: Vector3, width, height, length: float32,
                  color: Color)
proc DrawCubeWiresRlgl(position: Vector3, width, height, length: float32,
                       color: Color)
proc DrawRectangleVRlgl(position: Vector2, size: Vector2, color: Color)

# NOTE: We use raymath to get this functionality but it could be implemented in this module
#proc MatrixIdentity(): Matrix
#proc MatrixOrtho(left, right, bottom, top, near, far: float64): Matrix
#proc MatrixPerspective(fovy, aspect, near, far: float64): Matrix
#proc MatrixLookAt(eye, target, up: Vector3): Matrix

# ------------------------------------------------------------------------------------
# Program main entry point
# ------------------------------------------------------------------------------------
proc run() =
  # Initialization
  # --------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  # GLFW3 Initialization + OpenGL 3.3 Context + Extensions
  # --------------------------------------------------------
  # NOTE (rayndl): replaced by InitWindow() (see header note). The
  # original set an error callback, initialized GLFW, hinted 4x
  # samples, 16 depth bits and an OpenGL 3.3 core profile context,
  # created the "rlgl standalone" window at (200, 200), set the ESC
  # key callback, made the context current, disabled vsync
  # (glfwSwapInterval(0)) and loaded OpenGL extensions with
  # rlLoadExtensions(glfwGetProcAddress).
  InitWindow(screenWidth, screenHeight, "rlgl standalone")
  rlLoadExtensions(nil)   # No OpenGL extensions to load on SDL_GPU; ignored
  # --------------------------------------------------------

  # Initialize OpenGL context (states and resources)
  rlglInit(screenWidth, screenHeight)

  # Initialize viewport and internal projection/modelview matrices
  rlViewport(0, 0, screenWidth, screenHeight)
  rlMatrixMode(RL_PROJECTION)                        # Switch to PROJECTION matrix
  rlLoadIdentity()                                   # Reset current matrix (PROJECTION)
  rlOrtho(0, screenWidth.float64, screenHeight.float64, 0, 0.0, 1.0) # Orthographic projection with top-left corner at (0,0)
  rlMatrixMode(RL_MODELVIEW)                         # Switch back to MODELVIEW matrix
  rlLoadIdentity()                                   # Reset current matrix (MODELVIEW)

  rlClearColor(245, 245, 245, 255)                   # Define clear color
  rlEnableDepthTest()                                # Enable DEPTH_TEST for 3D

  var camera: Camera3D
  camera.position = vec3(5.0'f32, 5.0'f32, 5.0'f32)  # Camera position
  camera.target = vec3(0.0'f32, 0.0'f32, 0.0'f32)    # Camera looking at point
  camera.up = vec3(0.0'f32, 1.0'f32, 0.0'f32)        # Camera up vector (rotation towards target)
  camera.fovy = 45.0'f32                             # Camera field-of-view Y

  let cubePosition = vec3(0.0'f32, 0.0'f32, 0.0'f32) # Cube default position (center)
  # --------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():
    # Update
    # ----------------------------------------------------------------------------------
    #camera.position.x += 0.01f32
    # ----------------------------------------------------------------------------------

    # Draw
    # ----------------------------------------------------------------------------------
    BeginDrawing()          # NOTE (rayndl): begins the SDL_GPU frame
    rlClearScreenBuffers()  # Clear current framebuffer

    # Draw '3D' elements in the scene
    # -----------------------------------------------
    # Calculate projection matrix (from perspective) and view matrix from camera look at
    var matProj = MatrixPerspective((camera.fovy * DEG2RAD).float64,
                                    screenWidth.float64 / screenHeight.float64,
                                    0.01, 1000.0)
    var matView = MatrixLookAt(camera.position, camera.target, camera.up)

    rlSetMatrixModelview(matView)    # Set internal modelview matrix (default shader)
    rlSetMatrixProjection(matProj)   # Set internal projection matrix (default shader)

    DrawCubeRlgl(cubePosition, 2.0'f32, 2.0'f32, 2.0'f32, RED)
    DrawCubeWiresRlgl(cubePosition, 2.0'f32, 2.0'f32, 2.0'f32, RAYWHITE)
    DrawGridRlgl(10, 1.0'f32)

    # Draw internal render batch buffers (3D data)
    rlDrawRenderBatchActive()
    # -----------------------------------------------

    # Draw '2D' elements in the scene (GUI)
    # -----------------------------------------------
    # RLGL_SET_MATRIX_MANUALLY is defined in the C example:
    matProj = MatrixOrtho(0.0, screenWidth.float64, screenHeight.float64,
                          0.0, 0.0, 1.0)
    matView = MatrixIdentity()

    rlSetMatrixModelview(matView)    # Set internal modelview matrix (default shader)
    rlSetMatrixProjection(matProj)   # Set internal projection matrix (default shader)

    # else: Let rlgl generate and multiply matrix internally
    # rlMatrixMode(RL_PROJECTION)                            # Enable internal projection matrix
    # rlLoadIdentity()                                       # Reset internal projection matrix
    # rlOrtho(0.0, screenWidth, screenHeight, 0.0, 0.0, 1.0) # Recalculate internal projection matrix
    # rlMatrixMode(RL_MODELVIEW)                             # Enable internal modelview matrix
    # rlLoadIdentity()                                       # Reset internal modelview matrix

    DrawRectangleVRlgl(vec2(10.0'f32, 10.0'f32), vec2(780.0'f32, 20.0'f32),
                       DARKGRAY)

    # Draw internal render batch buffers (2D data)
    rlDrawRenderBatchActive()
    # -----------------------------------------------

    EndDrawing()            # NOTE (rayndl): glfwSwapBuffers() + glfwPollEvents()
    # ----------------------------------------------------------------------------------

  # De-Initialization
  # --------------------------------------------------------------------------------------
  rlglClose()                    # Unload rlgl internal buffers and default shader/texture

  CloseWindow()                  # Close window (glfwDestroyWindow + glfwTerminate)
  # --------------------------------------------------------------------------------------

# ----------------------------------------------------------------------------------
# Module specific Functions Definitions
# ----------------------------------------------------------------------------------

# GLFW3: Error callback and keyboard callback (ESC closes the window)
# have no rayndl equivalent to write: InitWindow/WindowShouldClose
# handle them (see header note).

# Draw rectangle using rlgl OpenGL 1.1 style coding (translated to OpenGL 3.3 internally)
proc DrawRectangleVRlgl(position: Vector2, size: Vector2, color: Color) =
  rlBegin(RL_TRIANGLES)
  rlColor4ub(color.r, color.g, color.b, color.a)

  rlVertex2f(position.x, position.y)
  rlVertex2f(position.x, position.y + size.y)
  rlVertex2f(position.x + size.x, position.y + size.y)

  rlVertex2f(position.x, position.y)
  rlVertex2f(position.x + size.x, position.y + size.y)
  rlVertex2f(position.x + size.x, position.y)
  rlEnd()

# Draw a grid centered at (0, 0, 0)
proc DrawGridRlgl(slices: int, spacing: float32) =
  let halfSlices = slices div 2

  rlBegin(RL_LINES)
  for i in -halfSlices .. halfSlices:
    if i == 0:
      rlColor3f(0.5'f32, 0.5'f32, 0.5'f32)
      rlColor3f(0.5'f32, 0.5'f32, 0.5'f32)
      rlColor3f(0.5'f32, 0.5'f32, 0.5'f32)
      rlColor3f(0.5'f32, 0.5'f32, 0.5'f32)
    else:
      rlColor3f(0.75'f32, 0.75'f32, 0.75'f32)
      rlColor3f(0.75'f32, 0.75'f32, 0.75'f32)
      rlColor3f(0.75'f32, 0.75'f32, 0.75'f32)
      rlColor3f(0.75'f32, 0.75'f32, 0.75'f32)

    rlVertex3f(i.float32 * spacing, 0.0'f32, -halfSlices.float32 * spacing)
    rlVertex3f(i.float32 * spacing, 0.0'f32, halfSlices.float32 * spacing)

    rlVertex3f(-halfSlices.float32 * spacing, 0.0'f32, i.float32 * spacing)
    rlVertex3f(halfSlices.float32 * spacing, 0.0'f32, i.float32 * spacing)
  rlEnd()

# Draw cube
# NOTE: Cube position is the center position
proc DrawCubeRlgl(position: Vector3, width, height, length: float32,
                  color: Color) =
  let x = 0.0'f32
  let y = 0.0'f32
  let z = 0.0'f32

  rlPushMatrix()

  # NOTE: Be careful! Function order matters (rotate -> scale -> translate)
  rlTranslatef(position.x, position.y, position.z)
  #rlScalef(2.0'f32, 2.0'f32, 2.0'f32)
  #rlRotatef(45, 0, 1, 0)

  rlBegin(RL_TRIANGLES)
  rlColor4ub(color.r, color.g, color.b, color.a)

  # Front Face -----------------------------------------------------
  rlVertex3f(x - width / 2, y - height / 2, z + length / 2)  # Bottom Left
  rlVertex3f(x + width / 2, y - height / 2, z + length / 2)  # Bottom Right
  rlVertex3f(x - width / 2, y + height / 2, z + length / 2)  # Top Left

  rlVertex3f(x + width / 2, y + height / 2, z + length / 2)  # Top Right
  rlVertex3f(x - width / 2, y + height / 2, z + length / 2)  # Top Left
  rlVertex3f(x + width / 2, y - height / 2, z + length / 2)  # Bottom Right

  # Back Face ------------------------------------------------------
  rlVertex3f(x - width / 2, y - height / 2, z - length / 2)  # Bottom Left
  rlVertex3f(x - width / 2, y + height / 2, z - length / 2)  # Top Left
  rlVertex3f(x + width / 2, y - height / 2, z - length / 2)  # Bottom Right

  rlVertex3f(x + width / 2, y + height / 2, z - length / 2)  # Top Right
  rlVertex3f(x + width / 2, y - height / 2, z - length / 2)  # Bottom Right
  rlVertex3f(x - width / 2, y + height / 2, z - length / 2)  # Top Left

  # Top Face -------------------------------------------------------
  rlVertex3f(x - width / 2, y + height / 2, z - length / 2)  # Top Left
  rlVertex3f(x - width / 2, y + height / 2, z + length / 2)  # Bottom Left
  rlVertex3f(x + width / 2, y + height / 2, z + length / 2)  # Bottom Right

  rlVertex3f(x + width / 2, y + height / 2, z - length / 2)  # Top Right
  rlVertex3f(x - width / 2, y + height / 2, z - length / 2)  # Top Left
  rlVertex3f(x + width / 2, y + height / 2, z + length / 2)  # Bottom Right

  # Bottom Face ----------------------------------------------------
  rlVertex3f(x - width / 2, y - height / 2, z - length / 2)  # Top Left
  rlVertex3f(x + width / 2, y - height / 2, z + length / 2)  # Bottom Right
  rlVertex3f(x - width / 2, y - height / 2, z + length / 2)  # Bottom Left

  rlVertex3f(x + width / 2, y - height / 2, z - length / 2)  # Top Right
  rlVertex3f(x + width / 2, y - height / 2, z + length / 2)  # Bottom Right
  rlVertex3f(x - width / 2, y - height / 2, z - length / 2)  # Top Left

  # Right face -----------------------------------------------------
  rlVertex3f(x + width / 2, y - height / 2, z - length / 2)  # Bottom Right
  rlVertex3f(x + width / 2, y + height / 2, z - length / 2)  # Top Right
  rlVertex3f(x + width / 2, y + height / 2, z + length / 2)  # Top Left

  rlVertex3f(x + width / 2, y - height / 2, z + length / 2)  # Bottom Left
  rlVertex3f(x + width / 2, y - height / 2, z - length / 2)  # Bottom Right
  rlVertex3f(x + width / 2, y + height / 2, z + length / 2)  # Top Left

  # Left Face ------------------------------------------------------
  rlVertex3f(x - width / 2, y - height / 2, z - length / 2)  # Bottom Right
  rlVertex3f(x - width / 2, y + height / 2, z + length / 2)  # Top Left
  rlVertex3f(x - width / 2, y + height / 2, z - length / 2)  # Top Right

  rlVertex3f(x - width / 2, y - height / 2, z + length / 2)  # Bottom Left
  rlVertex3f(x - width / 2, y + height / 2, z + length / 2)  # Top Left
  rlVertex3f(x - width / 2, y - height / 2, z - length / 2)  # Bottom Right
  rlEnd()
  rlPopMatrix()

# Draw cube wires
proc DrawCubeWiresRlgl(position: Vector3, width, height, length: float32,
                       color: Color) =
  let x = 0.0'f32
  let y = 0.0'f32
  let z = 0.0'f32

  rlPushMatrix()

  rlTranslatef(position.x, position.y, position.z)
  #rlRotatef(45, 0, 1, 0)

  rlBegin(RL_LINES)
  rlColor4ub(color.r, color.g, color.b, color.a)

  # Front Face -----------------------------------------------------
  # Bottom Line
  rlVertex3f(x - width / 2, y - height / 2, z + length / 2)  # Bottom Left
  rlVertex3f(x + width / 2, y - height / 2, z + length / 2)  # Bottom Right

  # Left Line
  rlVertex3f(x + width / 2, y - height / 2, z + length / 2)  # Bottom Right
  rlVertex3f(x + width / 2, y + height / 2, z + length / 2)  # Top Right

  # Top Line
  rlVertex3f(x + width / 2, y + height / 2, z + length / 2)  # Top Right
  rlVertex3f(x - width / 2, y + height / 2, z + length / 2)  # Top Left

  # Right Line
  rlVertex3f(x - width / 2, y + height / 2, z + length / 2)  # Top Left
  rlVertex3f(x - width / 2, y - height / 2, z + length / 2)  # Bottom Left

  # Back Face ------------------------------------------------------
  # Bottom Line
  rlVertex3f(x - width / 2, y - height / 2, z - length / 2)  # Bottom Left
  rlVertex3f(x + width / 2, y - height / 2, z - length / 2)  # Bottom Right

  # Left Line
  rlVertex3f(x + width / 2, y - height / 2, z - length / 2)  # Bottom Right
  rlVertex3f(x + width / 2, y + height / 2, z - length / 2)  # Top Right

  # Top Line
  rlVertex3f(x + width / 2, y + height / 2, z - length / 2)  # Top Right
  rlVertex3f(x - width / 2, y + height / 2, z - length / 2)  # Top Left

  # Right Line
  rlVertex3f(x - width / 2, y + height / 2, z - length / 2)  # Top Left
  rlVertex3f(x - width / 2, y - height / 2, z - length / 2)  # Bottom Left

  # Top Face -------------------------------------------------------
  # Left Line
  rlVertex3f(x - width / 2, y + height / 2, z + length / 2)  # Top Left Front
  rlVertex3f(x - width / 2, y + height / 2, z - length / 2)  # Top Left Back

  # Right Line
  rlVertex3f(x + width / 2, y + height / 2, z + length / 2)  # Top Right Front
  rlVertex3f(x + width / 2, y + height / 2, z - length / 2)  # Top Right Back

  # Bottom Face  ---------------------------------------------------
  # Left Line
  rlVertex3f(x - width / 2, y - height / 2, z + length / 2)  # Top Left Front
  rlVertex3f(x - width / 2, y - height / 2, z - length / 2)  # Top Left Back

  # Right Line
  rlVertex3f(x + width / 2, y - height / 2, z + length / 2)  # Top Right Front
  rlVertex3f(x + width / 2, y - height / 2, z - length / 2)  # Top Right Back
  rlEnd()
  rlPopMatrix()

rayndlMain: run()
