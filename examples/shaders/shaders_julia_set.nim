## raylib [shaders] example - Julia sets
##
## NOTE: This example requires raylib OpenGL 3.3 or ES2 versions for shaders support,
##         OpenGL 1.1 does not support shaders, recompile raylib to OpenGL 3.3 version.
##
## NOTE: Shaders used in this example are #version 330 (OpenGL 3.3).
##
## Example originally created with raylib 2.5, last time updated with raylib 4.0
##
## Example contributed by Josh Colclough (@joshcol9232) and reviewed by Ramon Santamaria (@raysan5)
##
## Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
## BSD-like license that allows static linking with closed source software
##
## Copyright (c) 2019-2024 Josh Colclough (@joshcol9232) and Ramon Santamaria (@raysan5)
import rayndl

const GLSL_VERSION = 330  # PLATFORM_DESKTOP (100 on Android/Web in the C original)

# A few good julia sets
const pointsOfInterest: array[6, array[2, float32]] = [
  [-0.348827'f32, 0.607167'f32],
  [-0.786268'f32, 0.169728'f32],
  [-0.8'f32, 0.156'f32],
  [0.285'f32, 0.0'f32],
  [-0.835'f32, -0.2321'f32],
  [-0.70176'f32, -0.3842'f32],
]

const screenWidth = 800
const screenHeight = 450
const zoomSpeed = 1.01'f32
const offsetSpeedMul = 2.0'f32

const startingZoom = 0.75'f32

proc run() =
  # Initialization
  #--------------------------------------------------------------------------------------
  InitWindow(screenWidth, screenHeight, "raylib [shaders] example - julia sets")

  # Load julia set shader
  # NOTE: Defining "" for vertex shader forces usage of internal default vertex shader
  var shader = LoadShader("", TextFormat("resources/shaders/glsl%i/julia_set.fs", GLSL_VERSION))

  # Create a RenderTexture2D to be used for render to texture
  var target = LoadRenderTexture(GetScreenWidth(), GetScreenHeight())

  # c constant to use in z^2 + c
  var c = vec2(pointsOfInterest[0][0], pointsOfInterest[0][1])

  # Offset and zoom to draw the julia set at. (centered on screen and default size)
  var offset = vec2(0.0, 0.0)
  var zoom = startingZoom

  # Get variable (uniform) locations on the shader to connect with the program
  # NOTE: If uniform variable could not be found in the shader, function returns -1
  let cLoc = GetShaderLocation(shader, "c")
  let zoomLoc = GetShaderLocation(shader, "zoom")
  let offsetLoc = GetShaderLocation(shader, "offset")

  # Upload the shader uniform values!
  SetShaderValue(shader, cLoc, c)
  SetShaderValue(shader, zoomLoc, zoom)
  SetShaderValue(shader, offsetLoc, offset)

  var incrementSpeed = 0             # Multiplier of speed to change c value
  var showControls = true            # Show controls

  SetTargetFPS(60)                   # Set our game to run at 60 frames-per-second
  #--------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose():     # Detect window close button or ESC key
    # Update
    #----------------------------------------------------------------------------------
    # Press [1 - 6] to reset c to a point of interest
    if IsKeyPressed(KEY_ONE) or IsKeyPressed(KEY_TWO) or
       IsKeyPressed(KEY_THREE) or IsKeyPressed(KEY_FOUR) or
       IsKeyPressed(KEY_FIVE) or IsKeyPressed(KEY_SIX):
      if IsKeyPressed(KEY_ONE): c = vec2(pointsOfInterest[0][0], pointsOfInterest[0][1])
      elif IsKeyPressed(KEY_TWO): c = vec2(pointsOfInterest[1][0], pointsOfInterest[1][1])
      elif IsKeyPressed(KEY_THREE): c = vec2(pointsOfInterest[2][0], pointsOfInterest[2][1])
      elif IsKeyPressed(KEY_FOUR): c = vec2(pointsOfInterest[3][0], pointsOfInterest[3][1])
      elif IsKeyPressed(KEY_FIVE): c = vec2(pointsOfInterest[4][0], pointsOfInterest[4][1])
      elif IsKeyPressed(KEY_SIX): c = vec2(pointsOfInterest[5][0], pointsOfInterest[5][1])

      SetShaderValue(shader, cLoc, c)

    # If "R" is pressed, reset zoom and offset.
    if IsKeyPressed(KEY_R):
      zoom = startingZoom
      offset.x = 0.0'f32
      offset.y = 0.0'f32
      SetShaderValue(shader, zoomLoc, zoom)
      SetShaderValue(shader, offsetLoc, offset)

    if IsKeyPressed(KEY_SPACE): incrementSpeed = 0         # Pause animation (c change)
    if IsKeyPressed(KEY_F1): showControls = not showControls  # Toggle whether or not to show controls

    if IsKeyPressed(KEY_RIGHT): inc incrementSpeed
    elif IsKeyPressed(KEY_LEFT): dec incrementSpeed

    # If either left or right button is pressed, zoom in/out.
    if IsMouseButtonDown(MOUSE_BUTTON_LEFT) or IsMouseButtonDown(MOUSE_BUTTON_RIGHT):
      # Change zoom. If Mouse left -> zoom in. Mouse right -> zoom out.
      zoom *= (if IsMouseButtonDown(MOUSE_BUTTON_LEFT): zoomSpeed else: 1.0'f32 / zoomSpeed)

      let mousePos = GetMousePosition()
      var offsetVelocity: Vector2
      # Find the velocity at which to change the camera. Take the distance of the mouse
      # from the center of the screen as the direction, and adjust magnitude based on
      # the current zoom.
      offsetVelocity.x = (mousePos.x / screenWidth.float32 - 0.5'f32) * offsetSpeedMul / zoom
      offsetVelocity.y = (mousePos.y / screenHeight.float32 - 0.5'f32) * offsetSpeedMul / zoom

      # Apply move velocity to camera
      offset.x += GetFrameTime() * offsetVelocity.x
      offset.y += GetFrameTime() * offsetVelocity.y

      # Update the shader uniform values!
      SetShaderValue(shader, zoomLoc, zoom)
      SetShaderValue(shader, offsetLoc, offset)

    # Increment c value with time
    let dc = GetFrameTime() * incrementSpeed.float32 * 0.0005'f32
    c.x += dc
    c.y += dc
    SetShaderValue(shader, cLoc, c)
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    # Using a render texture to draw Julia set
    BeginTextureMode(target)       # Enable drawing to texture
    ClearBackground(BLACK)         # Clear the render texture

    # Draw a rectangle in shader mode to be used as shader canvas
    # NOTE: Rectangle uses font white character texture coordinates,
    # so shader can not be applied here directly because input vertexTexCoord
    # do not represent full screen coordinates (space where want to apply shader)
    DrawRectangle(0, 0, GetScreenWidth(), GetScreenHeight(), BLACK)
    EndTextureMode()

    BeginDrawing()
    ClearBackground(BLACK)         # Clear screen background

    # Draw the saved texture and rendered julia set with shader
    # NOTE: We do not invert texture on Y, already considered inside shader
    BeginShaderMode(shader)
    # WARNING: If FLAG_WINDOW_HIGHDPI is enabled, HighDPI monitor scaling should be considered
    # when rendering the RenderTexture2D to fit in the HighDPI scaled Window
    DrawTextureEx(target.texture, vec2(0.0, 0.0), 0.0, 1.0, WHITE)
    EndShaderMode()

    if showControls:
      DrawText("Press Mouse buttons right/left to zoom in/out and move", 10, 15, 10, RAYWHITE)
      DrawText("Press KEY_F1 to toggle these controls", 10, 30, 10, RAYWHITE)
      DrawText("Press KEYS [1 - 6] to change point of interest", 10, 45, 10, RAYWHITE)
      DrawText("Press KEY_LEFT | KEY_RIGHT to change speed", 10, 60, 10, RAYWHITE)
      DrawText("Press KEY_SPACE to stop movement animation", 10, 75, 10, RAYWHITE)
      DrawText("Press KEY_R to recenter the camera", 10, 90, 10, RAYWHITE)
    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  UnloadShader(shader)               # Unload shader
  UnloadRenderTexture(target)        # Unload render texture

  CloseWindow()                      # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
