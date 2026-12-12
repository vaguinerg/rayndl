## basic_window — equivalente ao exemplo core_basic_window do raylib.
import rayndl

proc run() =
  InitWindow(800, 450, "rayndl [core] example - basic window")
  SetTargetFPS(60)
  while not WindowShouldClose():
    BeginDrawing()
    ClearBackground(RAYWHITE)
    DrawText("Parabens! Voce criou sua primeira janela!", 190, 200, 20,
             LIGHTGRAY)
    DrawText("Backend SDL_GPU: " & GetGPUDriverName(), 190, 230, 20, GRAY)
    EndDrawing()
  CloseWindow()

rayndlMain: run()
