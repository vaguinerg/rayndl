## textures — generated texture + render texture (equivalent to raylib's
## textures_* examples). No external files: the image is generated.
import rayndl

proc run() =
  InitWindow(800, 450, "rayndl [textures] example")
  var image = GenImageChecked(256, 256, 8, 8, RED, GOLD)
  var texture = LoadTextureFromImage(image)
  SetTextureFilter(texture, TEXTURE_FILTER_BILINEAR)
  UnloadImage(image)
  var target = LoadRenderTexture(400, 300)
  var rotation = 0.0'f32
  SetTargetFPS(60)
  while not WindowShouldClose():
    rotation += 0.5'f32
    BeginTextureMode(target)
    ClearBackground(SKYBLUE)
    DrawCircle(200, 150, 80, DARKBLUE)
    DrawText("RenderTexture", 130, 140, 20, RAYWHITE)
    EndTextureMode()
    BeginDrawing()
    ClearBackground(RAYWHITE)
    DrawTexturePro(texture, rect(0, 0, 256, 256),
                   rect(200, 225, 256, 256), vec2(128, 128), rotation,
                   WHITE)
    DrawTextureRec(target.texture, rect(0, 0, 400, 300),
                   vec2(380, 75), WHITE)
    DrawText("Rotating DrawTexturePro + RenderTexture", 10, 10, 20,
             DARKGRAY)
    EndDrawing()
  UnloadRenderTexture(target)
  UnloadTexture(texture)
  CloseWindow()

rayndlMain: run()
