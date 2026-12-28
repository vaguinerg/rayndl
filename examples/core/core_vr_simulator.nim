# /*******************************************************************************************
# *
# *   raylib [core] example - VR Simulator (Oculus Rift CV1 parameters)
# *
# *   Example originally created with raylib 2.5, last time updated with raylib 4.0
# *
# *   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
# *   BSD-like license that allows static linking with closed source software
# *
# *   Copyright (c) 2017-2024 Ramon Santamaria (@raysan5)
# *
# ********************************************************************************************/
#
# Translated to Nim for rayndl (raylib API on SDL_GPU).

import rayndl

# NOTE: rayndl targets desktop/Android (Vulkan), macOS (Metal)
# and web (WebGPU via SDL_GPU, see WEB.md).
const GLSL_VERSION = 330

#------------------------------------------------------------------------------------
# Program main entry point
#------------------------------------------------------------------------------------
proc run() =
  # Initialization
  #--------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  # NOTE: screenWidth/screenHeight should match VR device aspect ratio
  InitWindow(screenWidth, screenHeight, "raylib [core] example - vr simulator")

  # VR device parameters definition
  var device = VrDeviceInfo(
    # Oculus Rift CV1 parameters for simulator
    hResolution: 2160,                 # Horizontal resolution in pixels
    vResolution: 1200,                 # Vertical resolution in pixels
    hScreenSize: 0.133793'f32,         # Horizontal size in meters
    vScreenSize: 0.0669'f32,           # Vertical size in meters
    eyeToScreenDistance: 0.041'f32,    # Distance between eye and display in meters
    lensSeparationDistance: 0.07'f32,  # Lens separation distance in meters
    interpupillaryDistance: 0.07'f32,  # IPD (distance between pupils) in meters

    # NOTE: CV1 uses fresnel-hybrid-asymmetric lenses with specific compute shaders
    # Following parameters are just an approximation to CV1 distortion stereo rendering
    lensDistortionValues: [1.0'f32, 0.22'f32, 0.24'f32, 0.0'f32], # Lens distortion constant parameters 0..3
    chromaAbCorrection: [0.996'f32, -0.004'f32, 1.014'f32, 0.0'f32] # Chromatic aberration correction parameters 0..3
  )

  # Load VR stereo config for VR device parameteres (Oculus Rift CV1 parameters)
  var config = LoadVrStereoConfig(device)

  # Distortion shader (uses device lens distortion and chroma)
  let distortion = LoadShader("", TextFormat("resources/distortion%i.fs", GLSL_VERSION))

  # Update distortion shader with lens and distortion-scale parameters
  SetShaderValue(distortion, GetShaderLocation(distortion, "leftLensCenter"),
                 addr config.leftLensCenter[0], SHADER_UNIFORM_VEC2)
  SetShaderValue(distortion, GetShaderLocation(distortion, "rightLensCenter"),
                 addr config.rightLensCenter[0], SHADER_UNIFORM_VEC2)
  SetShaderValue(distortion, GetShaderLocation(distortion, "leftScreenCenter"),
                 addr config.leftScreenCenter[0], SHADER_UNIFORM_VEC2)
  SetShaderValue(distortion, GetShaderLocation(distortion, "rightScreenCenter"),
                 addr config.rightScreenCenter[0], SHADER_UNIFORM_VEC2)

  SetShaderValue(distortion, GetShaderLocation(distortion, "scale"),
                 addr config.scale[0], SHADER_UNIFORM_VEC2)
  SetShaderValue(distortion, GetShaderLocation(distortion, "scaleIn"),
                 addr config.scaleIn[0], SHADER_UNIFORM_VEC2)
  SetShaderValue(distortion, GetShaderLocation(distortion, "deviceWarpParam"),
                 addr device.lensDistortionValues[0], SHADER_UNIFORM_VEC4)
  SetShaderValue(distortion, GetShaderLocation(distortion, "chromaAbParam"),
                 addr device.chromaAbCorrection[0], SHADER_UNIFORM_VEC4)

  # Initialize framebuffer for stereo rendering
  # NOTE: Screen size should match HMD aspect ratio
  let target = LoadRenderTexture(device.hResolution, device.vResolution)

  # The target's height is flipped (in the source Rectangle), due to OpenGL reasons
  let sourceRec = rect(0.0'f32, 0.0'f32, target.texture.width.float32, -target.texture.height.float32)
  let destRec = rect(0.0'f32, 0.0'f32, GetScreenWidth().float32, GetScreenHeight().float32)

  # Define the camera to look into our 3d world
  var camera = Camera3D()
  camera.position = vec3(5.0'f32, 2.0'f32, 5.0'f32)    # Camera position
  camera.target = vec3(0.0'f32, 2.0'f32, 0.0'f32)      # Camera looking at point
  camera.up = vec3(0.0'f32, 1.0'f32, 0.0'f32)          # Camera up vector
  camera.fovy = 60.0'f32                                # Camera field-of-view Y
  camera.projection = CAMERA_PERSPECTIVE.ord             # Camera projection type

  let cubePosition = vec3(0.0'f32, 0.0'f32, 0.0'f32)

  DisableCursor()                    # Limit cursor to relative movement inside the window

  SetTargetFPS(60)                   # Set our game to run at 60 frames-per-second
  #--------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():        # Detect window close button or ESC key
    # Update
    #----------------------------------------------------------------------------------
    UpdateCamera(camera, CAMERA_FIRST_PERSON.ord)
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    BeginTextureMode(target)
    ClearBackground(RAYWHITE)
    BeginVrStereoMode(config)
    BeginMode3D(camera)

    DrawCube(cubePosition, 2.0'f32, 2.0'f32, 2.0'f32, RED)
    DrawCubeWires(cubePosition, 2.0'f32, 2.0'f32, 2.0'f32, MAROON)
    DrawGrid(40, 1.0'f32)

    EndMode3D()
    EndVrStereoMode()
    EndTextureMode()

    BeginDrawing()
    ClearBackground(RAYWHITE)
    BeginShaderMode(distortion)
    DrawTexturePro(target.texture, sourceRec, destRec, vec2(0.0'f32, 0.0'f32), 0.0'f32, WHITE)
    EndShaderMode()
    DrawFPS(10, 10)
    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  UnloadVrStereoConfig(config)   # Unload stereo config

  UnloadRenderTexture(target)    # Unload stereo render fbo
  UnloadShader(distortion)       # Unload distortion shader

  CloseWindow()                  # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
