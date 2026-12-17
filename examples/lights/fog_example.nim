## rayndl example - lights fog + fog culling, endless walk.
## The camera moves forward forever; pillar rows recycle
## from behind the camera to a fixed spawn limit ahead, so
## the scene is endless with a bounded draw count. Fog
## culling (automatic while fog is on) skips pillars fully
## hidden by fog in the lit pass; the HUD shows drawn vs
## culled. Tap, click or SPACE cycles fog off /
## exponential / linear: with fog off every spawned pillar
## draws, with fog on only the visible stretch does.
## Hemisphere ambient (sky = fog color, warm ground) gives
## the pillars volume. Frustum culling is on too, so
## nothing behind the camera
## draws. The background clears with the fog color so the
## horizon matches.

import std/os
import rayndl

const
  RowSpacing = 8.0'f32
  Rows = 24 # spawn limit: rows ahead of the camera
  Speed = 9.0'f32 # meters per second

proc run() =
  InitWindow(1280, 720, "rayndl [lights] fog")
  SetTargetFPS(60)
  InitLights()
  let fogColor = Color(r: 150, g: 180, b: 210, a: 255)
  # Hemisphere ambient: sky matches the fog color, warm
  # ground bounce from below.
  SetAmbientLight(fogColor, Color(r: 120, g: 85, b: 55,
                                  a: 255), 0.4)
  discard AddLight(SunLight(vec3(-0.45, -1, -0.3), WHITE, 1.0))
  rlEnableFrustumCulling() # nothing behind the camera draws

  var mode = 2 # 0 off, 1 exponential, 2 linear
  proc applyFog() =
    case mode
    of 1: SetFog(fogColor, 0.05) # 99.5% cutoff ~106 m
    of 2: SetFog(fogColor, 15, 70)
    else: ClearFog()
  applyFog()

  let colors = [RED, GOLD, GREEN, BLUE, VIOLET]
  var rows: seq[float32] # z of each pillar row, recycled
  for i in 0 ..< Rows:
    rows.add -float32(i) * RowSpacing
  var camZ = 10.0'f32
  var frame = 0

  while not WindowShouldClose():
    if IsKeyPressed(KEY_SPACE) or
       IsGestureDetected(GESTURE_TAP):
      mode = (mode + 1) mod 3
      applyFog()

    camZ -= Speed * min(GetFrameTime(), 1.0'f32 / 30)
    # Recycle rows left behind the camera to the spawn
    # limit ahead: endless walk, bounded pillars.
    for i in 0 ..< rows.len:
      if rows[i] > camZ + RowSpacing:
        rows[i] -= float32(Rows) * RowSpacing
    SetShadowArea(35, vec3(0, 0, camZ - 25))

    let camera = Camera3D(position: vec3(0, 4, camZ),
                          target: vec3(0, 2, camZ - 30),
                          up: vec3(0, 1, 0), fovy: 55,
                          projection: CAMERA_PERSPECTIVE.ord)
    BeginDrawing()
    ClearBackground(fogColor)
    DrawWithLights(camera):
      DrawPlane(vec3(0, 0, camZ - 90), vec2(60, 220),
                LIGHTGRAY)
      for i, z in rows:
        for side in [-6.0'f32, 6.0'f32]:
          DrawCube(vec3(side, 3, z), 2, 6, 2,
                   colors[i mod colors.len])
    DrawText("fog: " & ["off", "exponential 0.05",
                        "linear 15-70 m"][mode],
             16, 14, 28, DARKGRAY)
    DrawText("drawn " & $GetFogDrawnCount() &
             "  fog-culled " & $GetFogCulledCount() &
             "  walked " & $int(10 - camZ) & " m",
             16, 48, 24, DARKGRAY)
    DrawText("SPACE / tap: cycle fog", 16, 80, 20, DARKGRAY)
    inc frame
    let shot = getEnv("RAYNDL_FOG_SCREENSHOT")
    if shot.len > 0 and frame == 90:
      TakeScreenshot(shot)
      EndDrawing()
      break
    EndDrawing()

  CloseLights()
  CloseWindow()

rayndlMain: run()
