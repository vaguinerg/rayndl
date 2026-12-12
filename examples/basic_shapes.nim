## basic_shapes — equivalente ao shapes_basic_shapes do raylib.
import rayndl

proc run() =
  InitWindow(800, 450, "rayndl [shapes] example - basic shapes")
  var rotation = 0.0'f32
  SetTargetFPS(60)
  while not WindowShouldClose():
    rotation += 0.2'f32
    BeginDrawing()
    ClearBackground(RAYWHITE)
    DrawText("Algumas formas basicas do raylib, via SDL_GPU", 20, 20, 20,
             DARKGRAY)
    DrawCircleGradient(200, 220, 80, SKYBLUE, DARKBLUE)
    DrawCircleLines(200, 220, 80, DARKBLUE)
    DrawRectangleGradientV(340, 140, 120, 160, MAROON, GOLD)
    DrawRectangleLinesEx(rect(340, 140, 120, 160), 3, MAROON)
    DrawPoly(vec2(580, 220), 6, 80, rotation, VIOLET)
    DrawPolyLinesEx(vec2(580, 220), 6, 80, rotation, 3, DARKPURPLE)
    DrawRing(vec2(720, 110), 30, 50, 0, 270, 36, ORANGE)
    DrawTriangle(vec2(660, 320), vec2(760, 320), vec2(710, 240), LIME)
    DrawFPS(10, 420)
    EndDrawing()
  CloseWindow()

rayndlMain: run()
