## basic_window — equivalent to raylib's core_basic_window example.
import rayndl

proc run() =
  InitWindow(800, 450, "rayndl [core] example - basic window")
  SetTargetFPS(60)
  while not WindowShouldClose():
    BeginDrawing()
    ClearBackground(RAYWHITE)
    DrawText("Congrats! You created your first window!", 190, 200, 20,
             LIGHTGRAY)
    DrawText("Backend SDL_GPU: " & GetGPUDriverName(), 190, 230, 20, GRAY)
    EndDrawing()
  CloseWindow()

rayndlMain: run()
