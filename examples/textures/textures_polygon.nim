#[/*******************************************************************************************
*
*   raylib [shapes] example - Draw Textured Polygon
*
*   Example originally created with raylib 3.7, last time updated with raylib 3.7
*
*   Example contributed by Chris Camacho (@codifies) and reviewed by Ramon Santamaria (@raysan5)
*
*   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
*   BSD-like license that allows static linking with closed source software
*
*   Copyright (c) 2021-2024 Chris Camacho (@codifies) and Ramon Santamaria (@raysan5)
*
********************************************************************************************/]#

import rayndl

const MAX_POINTS = 11      # 10 points and back to the start

# Draw textured polygon, defined by vertex and texture coordinates
proc DrawTexturePoly(texture: Texture2D, center: Vector2, points: openArray[Vector2], texcoords: openArray[Vector2], pointCount: int, tint: Color)

#------------------------------------------------------------------------------------
# Program main entry point
#------------------------------------------------------------------------------------
proc run() =
  # Initialization
  #--------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  InitWindow(screenWidth, screenHeight, "raylib [textures] example - textured polygon")

  # Define texture coordinates to map our texture to poly
  var texcoords: array[MAX_POINTS, Vector2] = [
      vec2(0.75'f32, 0.0'f32),
      vec2(0.25'f32, 0.0'f32),
      vec2(0.0'f32, 0.5'f32),
      vec2(0.0'f32, 0.75'f32),
      vec2(0.25'f32, 1.0'f32),
      vec2(0.375'f32, 0.875'f32),
      vec2(0.625'f32, 0.875'f32),
      vec2(0.75'f32, 1.0'f32),
      vec2(1.0'f32, 0.75'f32),
      vec2(1.0'f32, 0.5'f32),
      vec2(0.75'f32, 0.0'f32)  # Close the poly
  ]

  # Define the base poly vertices from the UV's
  # NOTE: They can be specified in any other way
  var points: array[MAX_POINTS, Vector2]
  for i in 0 ..< MAX_POINTS:
    points[i].x = (texcoords[i].x - 0.5'f32) * 256.0'f32
    points[i].y = (texcoords[i].y - 0.5'f32) * 256.0'f32

  # Define the vertices drawing position
  # NOTE: Initially same as points but updated every frame
  var positions: array[MAX_POINTS, Vector2]
  for i in 0 ..< MAX_POINTS: positions[i] = points[i]

  # Load texture to be mapped to poly
  var texture = LoadTexture("resources/cat.png")

  var angle = 0.0'f32             # Rotation angle (in degrees)

  SetTargetFPS(60)               # Set our game to run at 60 frames-per-second
  #--------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():    # Detect window close button or ESC key
    # Update
    #----------------------------------------------------------------------------------
    # Update points rotation with an angle transform
    # NOTE: Base points position are not modified
    angle += 1
    for i in 0 ..< MAX_POINTS: positions[i] = Vector2Rotate(points[i], angle * DEG2RAD)
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    DrawText("textured polygon", 20, 20, 20, DARKGRAY)

    DrawTexturePoly(texture, vec2(float32(GetScreenWidth()) / 2.0'f32, float32(GetScreenHeight()) / 2.0'f32),
                    positions, texcoords, MAX_POINTS, WHITE)

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  UnloadTexture(texture) # Unload texture

  CloseWindow()          # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

# Draw textured polygon, defined by vertex and texture coordinates
# NOTE: Polygon center must have straight line path to all points
# without crossing perimeter, points must be in anticlockwise order
proc DrawTexturePoly(texture: Texture2D, center: Vector2, points: openArray[Vector2], texcoords: openArray[Vector2], pointCount: int, tint: Color) =
  rlSetTexture(texture.id)

  # Texturing is only supported on RL_QUADS
  rlBegin(RL_QUADS)

  rlColor4ub(tint.r, tint.g, tint.b, tint.a)

  for i in 0 ..< pointCount - 1:
    rlTexCoord2f(0.5'f32, 0.5'f32)
    rlVertex2f(center.x, center.y)

    rlTexCoord2f(texcoords[i].x, texcoords[i].y)
    rlVertex2f(points[i].x + center.x, points[i].y + center.y)

    rlTexCoord2f(texcoords[i + 1].x, texcoords[i + 1].y)
    rlVertex2f(points[i + 1].x + center.x, points[i + 1].y + center.y)

    rlTexCoord2f(texcoords[i + 1].x, texcoords[i + 1].y)
    rlVertex2f(points[i + 1].x + center.x, points[i + 1].y + center.y)
  rlEnd()

  rlSetTexture(0)

rayndlMain: run()
