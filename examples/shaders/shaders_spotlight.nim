## raylib [shaders] example - Simple shader mask
##
## Example originally created with raylib 2.5, last time updated with raylib 3.7
##
## Example contributed by Chris Camacho (@chriscamacho) and reviewed by Ramon Santamaria (@raysan5)
##
## Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
## BSD-like license that allows static linking with closed source software
##
## Copyright (c) 2019-2024 Chris Camacho (@chriscamacho) and Ramon Santamaria (@raysan5)
##
##
## The shader makes alpha holes in the forground to give the appearance of a top
## down look at a spotlight casting a pool of light...
##
## The right hand side of the screen there is just enough light to see whats
## going on without the spot light, great for a stealth type game where you
## have to avoid the spotlights.
##
## The left hand side of the screen is in pitch dark except for where the spotlights are.
##
## Although this example doesn't scale like the letterbox example, you could integrate
## the two techniques, but by scaling the actual colour of the render texture rather
## than using alpha as a mask.
import std/math
import rayndl

const GLSL_VERSION = 330  # PLATFORM_DESKTOP (100 on Android/Web in the C original)

const MAX_SPOTS = 3        # NOTE: It must be the same as define in shader
const MAX_STARS = 400

type
  Spot = object            # Spot data
    position: Vector2
    speed: Vector2
    inner: float32
    radius: float32
    # Shader locations
    positionLoc: int
    innerLoc: int
    radiusLoc: int

  Star = object            # Stars in the star field have a position and velocity
    position: Vector2
    speed: Vector2

proc ResetStar(s: var Star) =
  s.position = vec2(GetScreenWidth().float32 / 2.0'f32,
                    GetScreenHeight().float32 / 2.0'f32)

  while true:
    s.speed.x = GetRandomValue(-1000, 1000).float32 / 100.0'f32
    s.speed.y = GetRandomValue(-1000, 1000).float32 / 100.0'f32
    # while (!(fabs(s->speed.x) + (fabs(s->speed.y) > 1))) in the C original
    if abs(s.speed.x) + (if abs(s.speed.y) > 1: 1.0'f32 else: 0.0'f32) != 0:
      break

  s.position = Vector2Add(s.position, Vector2Multiply(s.speed, vec2(8.0, 8.0)))

proc UpdateStar(s: var Star) =
  s.position = Vector2Add(s.position, s.speed)

  if (s.position.x < 0) or (s.position.x > GetScreenWidth().float32) or
     (s.position.y < 0) or (s.position.y > GetScreenHeight().float32):
    ResetStar(s)

proc run() =
  # Initialization
  #--------------------------------------------------------------------------------------
  const screenWidth = 800
  const screenHeight = 450

  InitWindow(screenWidth, screenHeight, "raylib [shaders] example - shader spotlight")
  HideCursor()

  var texRay = LoadTexture("resources/raysan.png")

  var stars: array[MAX_STARS, Star]

  for n in 0 ..< MAX_STARS: ResetStar(stars[n])

  # Progress all the stars on, so they don't all start in the centre
  for m in 0 ..< int(screenWidth.float32 / 2.0'f32):
    for n in 0 ..< MAX_STARS: UpdateStar(stars[n])

  var frameCounter = 0

  # Use default vert shader
  var shdrSpot = LoadShader("", TextFormat("resources/shaders/glsl%i/spotlight.fs", GLSL_VERSION))

  # Get the locations of spots in the shader
  var spots: array[MAX_SPOTS, Spot]

  for i in 0 ..< MAX_SPOTS:
    # "spots[x].pos" with x replaced by i, in the C original
    spots[i].positionLoc = GetShaderLocation(shdrSpot, TextFormat("spots[%i].pos", i))
    spots[i].innerLoc = GetShaderLocation(shdrSpot, TextFormat("spots[%i].inner", i))
    spots[i].radiusLoc = GetShaderLocation(shdrSpot, TextFormat("spots[%i].radius", i))

  # Tell the shader how wide the screen is so we can have
  # a pitch black half and a dimly lit half.
  let wLoc = GetShaderLocation(shdrSpot, "screenWidth")
  let sw = GetScreenWidth().float32
  SetShaderValue(shdrSpot, wLoc, sw)

  # Randomize the locations and velocities of the spotlights
  # and initialize the shader locations
  for i in 0 ..< MAX_SPOTS:
    spots[i].position.x = GetRandomValue(64, screenWidth - 64).float32
    spots[i].position.y = GetRandomValue(64, screenHeight - 64).float32
    spots[i].speed = vec2(0, 0)

    while (abs(spots[i].speed.x) + abs(spots[i].speed.y)) < 2:
      spots[i].speed.x = GetRandomValue(-400, 40).float32 / 10.0'f32
      spots[i].speed.y = GetRandomValue(-400, 40).float32 / 10.0'f32

    spots[i].inner = 28.0'f32 * (i + 1).float32
    spots[i].radius = 48.0'f32 * (i + 1).float32

    SetShaderValue(shdrSpot, spots[i].positionLoc, spots[i].position)
    SetShaderValue(shdrSpot, spots[i].innerLoc, spots[i].inner)
    SetShaderValue(shdrSpot, spots[i].radiusLoc, spots[i].radius)

  SetTargetFPS(60)               # Set  to run at 60 frames-per-second
  #--------------------------------------------------------------------------------------

  # Main game loop
  while not WindowShouldClose(): # Detect window close button or ESC key
    # Update
    #----------------------------------------------------------------------------------
    inc frameCounter

    # Move the stars, resetting them if the go offscreen
    for n in 0 ..< MAX_STARS: UpdateStar(stars[n])

    # Update the spots, send them to the shader
    for i in 0 ..< MAX_SPOTS:
      if i == 0:
        let mp = GetMousePosition()
        spots[i].position.x = mp.x
        spots[i].position.y = screenHeight.float32 - mp.y
      else:
        spots[i].position.x += spots[i].speed.x
        spots[i].position.y += spots[i].speed.y

        if spots[i].position.x < 64: spots[i].speed.x = -spots[i].speed.x
        if spots[i].position.x > (screenWidth - 64).float32: spots[i].speed.x = -spots[i].speed.x
        if spots[i].position.y < 64: spots[i].speed.y = -spots[i].speed.y
        if spots[i].position.y > (screenHeight - 64).float32: spots[i].speed.y = -spots[i].speed.y

      SetShaderValue(shdrSpot, spots[i].positionLoc, spots[i].position)
    #----------------------------------------------------------------------------------

    # Draw
    #----------------------------------------------------------------------------------
    BeginDrawing()

    ClearBackground(DARKBLUE)

    # Draw stars and bobs
    for n in 0 ..< MAX_STARS:
      # Single pixel is just too small these days!
      DrawRectangle(int(stars[n].position.x), int(stars[n].position.y), 2, 2, WHITE)

    for i in 0 ..< 16:
      DrawTexture(texRay,
        int((screenWidth.float32 / 2.0'f32) +
            cos((frameCounter + i * 8).float32 / 51.45'f32) * (screenWidth.float32 / 2.2'f32) - 32),
        int((screenHeight.float32 / 2.0'f32) +
            sin((frameCounter + i * 8).float32 / 17.87'f32) * (screenHeight.float32 / 4.2'f32)), WHITE)

    # Draw spot lights
    BeginShaderMode(shdrSpot)
    # Instead of a blank rectangle you could render here
    # a render texture of the full screen used to do screen
    # scaling (slight adjustment to shader would be required
    # to actually pay attention to the colour!)
    DrawRectangle(0, 0, screenWidth, screenHeight, WHITE)
    EndShaderMode()

    DrawFPS(10, 10)

    DrawText("Move the mouse!", 10, 30, 20, GREEN)
    DrawText("Pitch Black", int(screenWidth.float32 * 0.2'f32), screenHeight div 2, 20, GREEN)
    DrawText("Dark", int(screenWidth.float32 * 0.66'f32), screenHeight div 2, 20, GREEN)

    EndDrawing()
    #----------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  UnloadTexture(texRay)
  UnloadShader(shdrSpot)

  CloseWindow()        # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
