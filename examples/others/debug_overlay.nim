## rayndl example - debug overlay: performance panel
##
## DrawDebugOverlay() is a rayndl extension (not in raylib):
## one call per frame draws measured frame time with a
## 120-frame history graph, CPU record/submit time, draw
## calls, triangles, uploads, live GPU resources and the
## rendering setup. This scene mixes instanced 3D, immediate
## 3D and a 2D HUD so the counters have something to count.
##
## Controls: F3 / SPACE / tap / click toggles the panel.
##
## Test hooks (environment, desktop): RAYNDL_DEBUG_FRAMES
## (exit after N frames), RAYNDL_DEBUG_SCREENSHOT (PNG path,
## taken on the last frame).

import std/[math, os, strutils]
import rayndl

proc run() =
  SetConfigFlags(FLAG_DIRECT_SWAPCHAIN_HINT)
  InitWindow(1280, 720, "rayndl [debug] example - debug overlay")
  SetTargetFPS(60)

  let ground = LoadModelFromMesh(GenMeshPlane(40, 40, 1, 1))
  let cubeMesh = GenMeshCube(1, 1, 1)
  let cubeMat = LoadMaterialDefault()
  var transforms: seq[Matrix]
  for i in 0 ..< 400:
    let a = i.float32 * 2.399963'f32 # golden angle spiral
    let r = 2 + sqrt(i.float32) * 0.75'f32
    transforms.add MatrixTranslate(cos(a) * r,
      0.5 + (i mod 7).float32 * 0.35'f32, sin(a) * r)
  let sphere = LoadModelFromMesh(GenMeshSphere(1.2, 24, 32))
  let checker = LoadTextureFromImage(
    GenImageChecked(128, 128, 8, 8, WHITE, LIGHTGRAY))

  let framesLimit = parseInt(getEnv("RAYNDL_DEBUG_FRAMES", "0"))
  let shotPath = getEnv("RAYNDL_DEBUG_SCREENSHOT", "")
  var frame = 0
  var wasTouched = false

  while not WindowShouldClose():
    inc frame
    let t = GetTime().float32
    let touched = GetTouchPointCount() > 0
    if IsKeyPressed(KEY_F3) or IsKeyPressed(KEY_SPACE) or
       IsMouseButtonPressed(MOUSE_BUTTON_LEFT) or
       (touched and not wasTouched):
      ToggleDebugOverlay()
    wasTouched = touched

    let camera = Camera3D(
      position: vec3(cos(t * 0.25'f32) * 18, 9,
                     sin(t * 0.25'f32) * 18),
      target: vec3(0, 1, 0), up: vec3(0, 1, 0),
      fovy: 55, projection: CAMERA_PERSPECTIVE.ord)
    BeginDrawing()
    ClearBackground(Color(r: 24, g: 28, b: 40, a: 255))
    BeginMode3D(camera)
    DrawModel(ground, vec3(0, 0, 0), 1, DARKGREEN)
    DrawMeshInstanced(cubeMesh, cubeMat, transforms,
                      transforms.len)
    DrawModel(sphere, vec3(0, 2.5, 0), 1, ORANGE)
    DrawGrid(20, 2)
    EndMode3D()
    DrawTexture(checker, GetScreenWidth() - 148, 20, WHITE)
    DrawText("debug overlay example", 20,
             GetScreenHeight() - 40, 20, RAYWHITE)
    DrawDebugOverlay()
    if framesLimit > 0 and frame >= framesLimit:
      if shotPath.len > 0:
        TakeScreenshot(shotPath)
      EndDrawing()
      break
    EndDrawing()
  CloseWindow()

rayndlMain: run()
