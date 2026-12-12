## input_mouse — equivalent to raylib's core_input_mouse example.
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
    DrawText("Move the ball with the mouse and click to change color",
             10, 10, 20, DARKGRAY)
    EndDrawing()
  CloseWindow()

rayndlMain: run()
