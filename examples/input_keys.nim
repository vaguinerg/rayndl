## input_keys — equivalente ao core_input_keys do raylib.
import rayndl

proc run() =
  InitWindow(800, 450, "rayndl [core] example - input keys")
  var ballPosition = vec2(400, 225)
  SetTargetFPS(60)
  while not WindowShouldClose():
    if IsKeyDown(KEY_RIGHT): ballPosition.x += 2.0
    if IsKeyDown(KEY_LEFT): ballPosition.x -= 2.0
    if IsKeyDown(KEY_UP): ballPosition.y -= 2.0
    if IsKeyDown(KEY_DOWN): ballPosition.y += 2.0
    BeginDrawing()
    ClearBackground(RAYWHITE)
    DrawText("Mova a bola com as setas do teclado", 10, 10, 20, DARKGRAY)
    DrawCircleV(ballPosition, 50, MAROON)
    EndDrawing()
  CloseWindow()

rayndlMain: run()
