#[/*******************************************************************************************
*
*   raylib example - particles blending
*
*   Example originally created with raylib 1.7, last time updated with raylib 3.5
*
*   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
*   BSD-like license that allows static linking with closed source software
*
*   Copyright (c) 2017-2024 Ramon Santamaria (@raysan5)
*
********************************************************************************************/]#

import rayndl

const MAX_PARTICLES = 200

# Particle structure with basic data
type Particle = object
  position: Vector2
  color: Color
  alpha: float32
  size: float32
  rotation: float32
  active: bool        # NOTE: Use it to activate/deactive particle

#------------------------------------------------------------------------------------
# Program main entry point
#------------------------------------------------------------------------------------
proc run() =
  # Initialization
  #--------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  InitWindow(screenWidth, screenHeight, "raylib [textures] example - particles blending")

  # Particles pool, reuse them!
  var mouseTail: array[MAX_PARTICLES, Particle]

  # Initialize particles
  for i in 0 ..< MAX_PARTICLES:
    mouseTail[i].position = vec2(0, 0)
    mouseTail[i].color = color(GetRandomValue(0, 255), GetRandomValue(0, 255), GetRandomValue(0, 255), 255)
    mouseTail[i].alpha = 1.0'f32
    mouseTail[i].size = float32(GetRandomValue(1, 30)) / 20.0'f32
    mouseTail[i].rotation = float32(GetRandomValue(0, 360))
    mouseTail[i].active = false

  var gravity = 3.0'f32

  var smoke = LoadTexture("resources/spark_flame.png")

  var blending = BLEND_ALPHA

  SetTargetFPS(60)
  #--------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():    # Detect window close button or ESC key
    # Update
    #----------------------------------------------------------------------------------

    # Activate one particle every frame and Update active particles
    # NOTE: Particles initial position should be mouse position when activated
    # NOTE: Particles fall down with gravity and rotation... and disappear after 2 seconds (alpha = 0)
    # NOTE: When a particle disappears, active = false and it can be reused.
    for i in 0 ..< MAX_PARTICLES:
      if not mouseTail[i].active:
        mouseTail[i].active = true
        mouseTail[i].alpha = 1.0'f32
        mouseTail[i].position = GetMousePosition()
        break

    for i in 0 ..< MAX_PARTICLES:
      if mouseTail[i].active:
        mouseTail[i].position.y += gravity / 2
        mouseTail[i].alpha -= 0.005'f32

        if mouseTail[i].alpha <= 0.0'f32: mouseTail[i].active = false

        mouseTail[i].rotation += 2.0'f32

    if IsKeyPressed(KEY_SPACE):
      if blending == BLEND_ALPHA: blending = BLEND_ADDITIVE
      else: blending = BLEND_ALPHA
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(DARKGRAY)

    BeginBlendMode(blending)

    # Draw active particles
    for i in 0 ..< MAX_PARTICLES:
      if mouseTail[i].active:
        DrawTexturePro(smoke, rect(0.0'f32, 0.0'f32, float32(smoke.width), float32(smoke.height)),
                       rect(mouseTail[i].position.x, mouseTail[i].position.y, float32(smoke.width) * mouseTail[i].size, float32(smoke.height) * mouseTail[i].size),
                       vec2(float32(smoke.width) * mouseTail[i].size / 2.0'f32, float32(smoke.height) * mouseTail[i].size / 2.0'f32), mouseTail[i].rotation,
                       Fade(mouseTail[i].color, mouseTail[i].alpha))

    EndBlendMode()

    DrawText("PRESS SPACE to CHANGE BLENDING MODE", 180, 20, 20, BLACK)

    if blending == BLEND_ALPHA: DrawText("ALPHA BLENDING", 290, screenHeight - 40, 20, BLACK)
    else: DrawText("ADDITIVE BLENDING", 280, screenHeight - 40, 20, RAYWHITE)

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  UnloadTexture(smoke)

  CloseWindow()        # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
