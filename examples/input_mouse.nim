## input_mouse — equivalente ao core_input_mouse do raylib.
import rayndl

proc run() =
  InitWindow(800, 450, "rayndl [core] example - input mouse")
  var ballPosition = vec2(-100, -100)
  var ballColor = DARKBLUE
  SetTargetFPS(60)
  while not WindowShouldClose():
    ballPosition = GetMousePosition()
    if IsMouseButtonPressed(MOUSE_BUTTON_LEFT): ballColor = MAROON
    elif IsMouseButtonPressed(MOUSE_BUTTON_MIDDLE): ballColor = LIME
    elif IsMouseButtonPressed(MOUSE_BUTTON_RIGHT): ballColor = DARKBLUE
    BeginDrawing()
    ClearBackground(RAYWHITE)
    DrawCircleV(ballPosition, 40, ballColor)
    DrawText("Mova a bola com o mouse e clique para trocar a cor",
             10, 10, 20, DARKGRAY)
    EndDrawing()
  CloseWindow()

rayndlMain: run()
