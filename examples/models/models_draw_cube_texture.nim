## *******************************************************************************************
## *
## *   raylib [models] example - Draw textured cube
## *
## *   Example originally created with raylib 4.5, last time updated with raylib 4.5
## *
## *   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
## *   BSD-like license that allows static linking with closed source software
## *
## *   Copyright (c) 2022-2024 Ramon Santamaria (@raysan5)
## *
## ********************************************************************************************
import rayndl
# NOTE: rlgl is included in rayndl (required to define vertex data, immediate-mode style)

# ------------------------------------------------------------------------------------
# Custom Functions Declaration
# ------------------------------------------------------------------------------------
proc DrawCubeTexture(texture: Texture2D, position: Vector3, width, height, length: float32, color: Color) # Draw cube textured
proc DrawCubeTextureRec(texture: Texture2D, source: Rectangle, position: Vector3, width, height, length: float32, color: Color) # Draw cube with a region of a texture
# (defined below, after the main entry point, as in the C example)

# ------------------------------------------------------------------------------------
# Program main entry point
# ------------------------------------------------------------------------------------
proc run() =
  # Initialization
  # --------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  InitWindow(screenWidth, screenHeight, "raylib [models] example - draw cube texture")

  # Define the camera to look into our 3d world
  var camera = Camera3D()
  camera.position = vec3(0.0, 10.0, 10.0)
  camera.target = vec3(0.0, 0.0, 0.0)
  camera.up = vec3(0.0, 1.0, 0.0)
  camera.fovy = 45.0
  camera.projection = CAMERA_PERSPECTIVE.ord

  # Load texture to be applied to the cubes sides
  var texture = LoadTexture("resources/cubicmap_atlas.png")

  SetTargetFPS(60)               # Set our game to run at 60 frames-per-second
  # --------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():    # Detect window close button or ESC key
  # Update
  # ----------------------------------------------------------------------------------
  # TODO: Update your variables here
  # ----------------------------------------------------------------------------------

  # Draw
  # ----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(RAYWHITE)

    BeginMode3D(camera)

  # Draw cube with an applied texture
    DrawCubeTexture(texture, vec3(-2.0, 2.0, 0.0), 2.0, 4.0, 2.0, WHITE)

  # Draw cube with an applied texture, but only a defined rectangle piece of the texture
    DrawCubeTextureRec(texture, rect(0.0, texture.height.float32 / 2.0, texture.width.float32 / 2.0, texture.height.float32 / 2.0),
        vec3(2.0, 1.0, 0.0), 2.0, 2.0, 2.0, WHITE)

    DrawGrid(10, 1.0)        # Draw a grid

    EndMode3D()

    DrawFPS(10, 10)

    EndDrawing()
  # ----------------------------------------------------------------------------------

  # De-Initialization
  # --------------------------------------------------------------------------------------
  UnloadTexture(texture) # Unload texture

  CloseWindow()          # Close window and OpenGL context
  # --------------------------------------------------------------------------------------

# ------------------------------------------------------------------------------------
# Custom Functions Definition
# ------------------------------------------------------------------------------------
# Draw cube textured
# NOTE: Cube position is the center position
proc DrawCubeTexture(texture: Texture2D, position: Vector3, width, height, length: float32, color: Color) =
  let x = position.x
  let y = position.y
  let z = position.z

  # Set desired texture to be enabled while drawing following vertex data
  rlSetTexture(texture.id)

  # Vertex data transformation can be defined with the commented lines,
  # but in this example we calculate the transformed vertex data directly when calling rlVertex3f()
  #rlPushMatrix()
  # NOTE: Transformation is applied in inverse order (scale -> rotate -> translate)
  #rlTranslatef(2.0, 0.0, 0.0)
  #rlRotatef(45, 0, 1, 0)
  #rlScalef(2.0, 2.0, 2.0)

  rlBegin(RL_QUADS)
  rlColor4ub(color.r, color.g, color.b, color.a)
  # Front Face
  rlNormal3f(0.0, 0.0, 1.0) # Normal Pointing Towards Viewer
  rlTexCoord2f(0.0, 0.0)
  rlVertex3f(x - width / 2, y - height / 2, z + length / 2) # Bottom Left Of The Texture and Quad
  rlTexCoord2f(1.0, 0.0)
  rlVertex3f(x + width / 2, y - height / 2, z + length / 2) # Bottom Right Of The Texture and Quad
  rlTexCoord2f(1.0, 1.0)
  rlVertex3f(x + width / 2, y + height / 2, z + length / 2) # Top Right Of The Texture and Quad
  rlTexCoord2f(0.0, 1.0)
  rlVertex3f(x - width / 2, y + height / 2, z + length / 2) # Top Left Of The Texture and Quad
  # Back Face
  rlNormal3f(0.0, 0.0, -1.0) # Normal Pointing Away From Viewer
  rlTexCoord2f(1.0, 0.0)
  rlVertex3f(x - width / 2, y - height / 2, z - length / 2) # Bottom Right Of The Texture and Quad
  rlTexCoord2f(1.0, 1.0)
  rlVertex3f(x - width / 2, y + height / 2, z - length / 2) # Top Right Of The Texture and Quad
  rlTexCoord2f(0.0, 1.0)
  rlVertex3f(x + width / 2, y + height / 2, z - length / 2) # Top Left Of The Texture and Quad
  rlTexCoord2f(0.0, 0.0)
  rlVertex3f(x + width / 2, y - height / 2, z - length / 2) # Bottom Left Of The Texture and Quad
  # Top Face
  rlNormal3f(0.0, 1.0, 0.0) # Normal Pointing Up
  rlTexCoord2f(0.0, 1.0)
  rlVertex3f(x - width / 2, y + height / 2, z - length / 2) # Top Left Of The Texture and Quad
  rlTexCoord2f(0.0, 0.0)
  rlVertex3f(x - width / 2, y + height / 2, z + length / 2) # Bottom Left Of The Texture and Quad
  rlTexCoord2f(1.0, 0.0)
  rlVertex3f(x + width / 2, y + height / 2, z + length / 2) # Bottom Right Of The Texture and Quad
  rlTexCoord2f(1.0, 1.0)
  rlVertex3f(x + width / 2, y + height / 2, z - length / 2) # Top Right Of The Texture and Quad
  # Bottom Face
  rlNormal3f(0.0, -1.0, 0.0) # Normal Pointing Down
  rlTexCoord2f(1.0, 1.0)
  rlVertex3f(x - width / 2, y - height / 2, z - length / 2) # Top Right Of The Texture and Quad
  rlTexCoord2f(0.0, 1.0)
  rlVertex3f(x + width / 2, y - height / 2, z - length / 2) # Top Left Of The Texture and Quad
  rlTexCoord2f(0.0, 0.0)
  rlVertex3f(x + width / 2, y - height / 2, z + length / 2) # Bottom Left Of The Texture and Quad
  rlTexCoord2f(1.0, 0.0)
  rlVertex3f(x - width / 2, y - height / 2, z + length / 2) # Bottom Right Of The Texture and Quad
  # Right face
  rlNormal3f(1.0, 0.0, 0.0) # Normal Pointing Right
  rlTexCoord2f(1.0, 0.0)
  rlVertex3f(x + width / 2, y - height / 2, z - length / 2) # Bottom Right Of The Texture and Quad
  rlTexCoord2f(1.0, 1.0)
  rlVertex3f(x + width / 2, y + height / 2, z - length / 2) # Top Right Of The Texture and Quad
  rlTexCoord2f(0.0, 1.0)
  rlVertex3f(x + width / 2, y + height / 2, z + length / 2) # Top Left Of The Texture and Quad
  rlTexCoord2f(0.0, 0.0)
  rlVertex3f(x + width / 2, y - height / 2, z + length / 2) # Bottom Left Of The Texture and Quad
  # Left Face
  rlNormal3f( -1.0, 0.0, 0.0) # Normal Pointing Left
  rlTexCoord2f(0.0, 0.0)
  rlVertex3f(x - width / 2, y - height / 2, z - length / 2) # Bottom Left Of The Texture and Quad
  rlTexCoord2f(1.0, 0.0)
  rlVertex3f(x - width / 2, y - height / 2, z + length / 2) # Bottom Right Of The Texture and Quad
  rlTexCoord2f(1.0, 1.0)
  rlVertex3f(x - width / 2, y + height / 2, z + length / 2) # Top Right Of The Texture and Quad
  rlTexCoord2f(0.0, 1.0)
  rlVertex3f(x - width / 2, y + height / 2, z - length / 2) # Top Left Of The Texture and Quad
  rlEnd()
  #rlPopMatrix()

  rlSetTexture(0)

# Draw cube with texture piece applied to all faces
proc DrawCubeTextureRec(texture: Texture2D, source: Rectangle, position: Vector3, width, height, length: float32, color: Color) =
  let x = position.x
  let y = position.y
  let z = position.z
  let texWidth = texture.width.float32
  let texHeight = texture.height.float32

  # Set desired texture to be enabled while drawing following vertex data
  rlSetTexture(texture.id)

  # We calculate the normalized texture coordinates for the desired texture-source-rectangle
  # It means converting from (tex.width, tex.height) coordinates to [0.0, 1.0] equivalent
  rlBegin(RL_QUADS)
  rlColor4ub(color.r, color.g, color.b, color.a)
  # Front face
  rlNormal3f(0.0, 0.0, 1.0)
  rlTexCoord2f(source.x / texWidth, (source.y + source.height) / texHeight)
  rlVertex3f(x - width / 2, y - height / 2, z + length / 2)
  rlTexCoord2f((source.x + source.width) / texWidth, (source.y + source.height) / texHeight)
  rlVertex3f(x + width / 2, y - height / 2, z + length / 2)
  rlTexCoord2f((source.x + source.width) / texWidth, source.y / texHeight)
  rlVertex3f(x + width / 2, y + height / 2, z + length / 2)
  rlTexCoord2f(source.x / texWidth, source.y / texHeight)
  rlVertex3f(x - width / 2, y + height / 2, z + length / 2)
  # Back face
  rlNormal3f(0.0, 0.0, -1.0)
  rlTexCoord2f((source.x + source.width) / texWidth, (source.y + source.height) / texHeight)
  rlVertex3f(x - width / 2, y - height / 2, z - length / 2)
  rlTexCoord2f((source.x + source.width) / texWidth, source.y / texHeight)
  rlVertex3f(x - width / 2, y + height / 2, z - length / 2)
  rlTexCoord2f(source.x / texWidth, source.y / texHeight)
  rlVertex3f(x + width / 2, y + height / 2, z - length / 2)
  rlTexCoord2f(source.x / texWidth, (source.y + source.height) / texHeight)
  rlVertex3f(x + width / 2, y - height / 2, z - length / 2)
  # Top face
  rlNormal3f(0.0, 1.0, 0.0)
  rlTexCoord2f(source.x / texWidth, source.y / texHeight)
  rlVertex3f(x - width / 2, y + height / 2, z - length / 2)
  rlTexCoord2f(source.x / texWidth, (source.y + source.height) / texHeight)
  rlVertex3f(x - width / 2, y + height / 2, z + length / 2)
  rlTexCoord2f((source.x + source.width) / texWidth, (source.y + source.height) / texHeight)
  rlVertex3f(x + width / 2, y + height / 2, z + length / 2)
  rlTexCoord2f((source.x + source.width) / texWidth, source.y / texHeight)
  rlVertex3f(x + width / 2, y + height / 2, z - length / 2)
  # Bottom face
  rlNormal3f(0.0, -1.0, 0.0)
  rlTexCoord2f((source.x + source.width) / texWidth, source.y / texHeight)
  rlVertex3f(x - width / 2, y - height / 2, z - length / 2)
  rlTexCoord2f(source.x / texWidth, source.y / texHeight)
  rlVertex3f(x + width / 2, y - height / 2, z - length / 2)
  rlTexCoord2f(source.x / texWidth, (source.y + source.height) / texHeight)
  rlVertex3f(x + width / 2, y - height / 2, z + length / 2)
  rlTexCoord2f((source.x + source.width) / texWidth, (source.y + source.height) / texHeight)
  rlVertex3f(x - width / 2, y - height / 2, z + length / 2)
  # Right face
  rlNormal3f(1.0, 0.0, 0.0)
  rlTexCoord2f((source.x + source.width) / texWidth, (source.y + source.height) / texHeight)
  rlVertex3f(x + width / 2, y - height / 2, z - length / 2)
  rlTexCoord2f((source.x + source.width) / texWidth, source.y / texHeight)
  rlVertex3f(x + width / 2, y + height / 2, z - length / 2)
  rlTexCoord2f(source.x / texWidth, source.y / texHeight)
  rlVertex3f(x + width / 2, y + height / 2, z + length / 2)
  rlTexCoord2f(source.x / texWidth, (source.y + source.height) / texHeight)
  rlVertex3f(x + width / 2, y - height / 2, z + length / 2)
  # Left face
  rlNormal3f( -1.0, 0.0, 0.0)
  rlTexCoord2f(source.x / texWidth, (source.y + source.height) / texHeight)
  rlVertex3f(x - width / 2, y - height / 2, z - length / 2)
  rlTexCoord2f((source.x + source.width) / texWidth, (source.y + source.height) / texHeight)
  rlVertex3f(x - width / 2, y - height / 2, z + length / 2)
  rlTexCoord2f((source.x + source.width) / texWidth, source.y / texHeight)
  rlVertex3f(x - width / 2, y + height / 2, z + length / 2)
  rlTexCoord2f(source.x / texWidth, source.y / texHeight)
  rlVertex3f(x - width / 2, y + height / 2, z - length / 2)
  rlEnd()

  rlSetTexture(0)

rayndlMain: run()
