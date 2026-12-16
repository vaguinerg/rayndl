## rayndl example - spotlight flashlight, first person
## Direct swapchain, a block yard at dusk, and one spot light
## glued to the camera shining where you look. Drag to look,
## WASD/arrows or the on-screen buttons to move.

import std/math
import rayndl

proc run() =
  SetConfigFlags(FLAG_DIRECT_SWAPCHAIN_HINT)
  InitWindow(1280, 720, "rayndl [lights] spotlight flashlight")
  SetTargetFPS(0) # uncapped: FPS readout is the benchmark

  InitLights()
  SetAmbientLight(Color(r: 70, g: 90, b: 140, a: 255), 0.35)
  discard AddLight(SunLight(normalize(vec3(-0.4, -1, -0.25)),
              Color(r: 255, g: 190, b: 140, a: 255), 0.35))
  SetShadowArea(22)
  # Two colored point lights for reference; the spot is the star.
  discard AddLight(PointLight(vec3(-9, 3, -9), BLUE, 1.2, 14))
  discard AddLight(PointLight(vec3(9, 3, 9), MAGENTA, 1.2, 14))
  let flash = AddLight(SpotLight(vec3(0, 1.7, 10), vec3(0, 0, -1),
                           Color(r: 255, g: 240, b: 210, a: 255),
                           2.4, 32, 16, 27))

  var pos = vec3(0, 1.7, 11)   # eye position
  var yaw = 0.0'f32            # 0 = looking toward -z
  var pitch = -0.05'f32
  var prevTouch: array[8, Vector2]
  var prevTouchCount = 0

  while not WindowShouldClose():
    let dt = min(GetFrameTime(), 0.05'f32)
    let sw = GetScreenWidth().float32
    let sh = GetScreenHeight().float32
    # On-screen move buttons (bottom-left cross).
    let bs = sh * 0.13'f32
    let bx = bs * 0.4'f32
    let by = sh - bs * 2.6'f32
    let btnF = Rectangle(x: bx + bs, y: by, width: bs, height: bs)
    let btnB = Rectangle(x: bx + bs, y: by + bs * 1.1'f32,
                         width: bs, height: bs)
    let btnL = Rectangle(x: bx, y: by + bs * 1.1'f32,
                         width: bs, height: bs)
    let btnR = Rectangle(x: bx + bs * 2, y: by + bs * 1.1'f32,
                         width: bs, height: bs)
    proc inBtn(p: Vector2, r: Rectangle): bool =
      p.x >= r.x and p.x <= r.x + r.width and
      p.y >= r.y and p.y <= r.y + r.height
    var moveF = 0.0'f32
    var moveS = 0.0'f32
    if IsKeyDown(KEY_W) or IsKeyDown(KEY_UP): moveF += 1
    if IsKeyDown(KEY_S) or IsKeyDown(KEY_DOWN): moveF -= 1
    if IsKeyDown(KEY_A) or IsKeyDown(KEY_LEFT): moveS -= 1
    if IsKeyDown(KEY_D) or IsKeyDown(KEY_RIGHT): moveS += 1

    # Touch: buttons move, dragging anywhere else looks.
    let tc = GetTouchPointCount()
    for i in 0 ..< tc:
      let p = GetTouchPosition(i)
      if inBtn(p, btnF): moveF += 1
      elif inBtn(p, btnB): moveF -= 1
      elif inBtn(p, btnL): moveS -= 1
      elif inBtn(p, btnR): moveS += 1
      elif i < prevTouch.len and i < prevTouchCount:
        yaw -= (p.x - prevTouch[i].x) * 0.004'f32
        pitch -= (p.y - prevTouch[i].y) * 0.004'f32
      if i < prevTouch.len: prevTouch[i] = p
    prevTouchCount = tc
    # Desktop: drag with the mouse to look.
    if tc == 0 and IsMouseButtonDown(MOUSE_BUTTON_LEFT):
      let d = GetMouseDelta()
      yaw -= d.x * 0.004'f32
      pitch -= d.y * 0.004'f32
    pitch = clamp(pitch, -1.3'f32, 1.3'f32)

    let fwd = vec3(-sin(yaw) * cos(pitch), sin(pitch),
                   -cos(yaw) * cos(pitch))
    let flatFwd = normalize(vec3(fwd.x, 0, fwd.z))
    let flatRight = vec3(-flatFwd.z, 0, flatFwd.x)
    pos = pos + (flatFwd * moveF + flatRight * moveS) *
          (6.0'f32 * dt)
    pos.x = clamp(pos.x, -16.0'f32, 16.0'f32)
    pos.z = clamp(pos.z, -16.0'f32, 16.0'f32)
    pos.y = 1.7'f32

    let camera = Camera3D(position: pos, target: pos + fwd,
                          up: vec3(0, 1, 0), fovy: 60,
                          projection: CAMERA_PERSPECTIVE.ord)
    # The flashlight: at the eye, shining where we look.
    SetLight(flash, SpotLight(pos, fwd,
                 Color(r: 255, g: 240, b: 210, a: 255),
                 2.4, 32, 16, 27))

    BeginDrawing()
    ClearBackground(Color(r: 24, g: 32, b: 52, a: 255))
    DrawWithLights(camera):
      DrawPlane(vec3(0, 0, 0), vec2(36, 36),
                Color(r: 120, g: 125, b: 135, a: 255))
      # Block yard: pillars and crates to catch the cone.
      let palette = [RED, GOLD, GREEN, BLUE, VIOLET, ORANGE]
      var n = 0
      for gx in -2 .. 2:
        for gz in -2 .. 2:
          if gx == 0 and gz == 0: continue
          let h = 1.5'f32 + ((gx * 7 + gz * 13) mod 4).float32
          DrawCube(vec3(gx.float32 * 6, h / 2, gz.float32 * 6),
                   2.2, h, 2.2, palette[n mod palette.len])
          inc n
      DrawCube(vec3(-3, 0.6, 5), 1.2, 1.2, 1.2, LIGHTGRAY)
      DrawCube(vec3(4, 0.6, 2), 1.2, 1.2, 1.2, BROWN)
      DrawSphere(vec3(0, 1.2, -6), 1.2, SKYBLUE)
      DrawCylinder(vec3(-6, 0, -2), 0.9, 0.9, 3.4, 16, MAROON)

    # HUD: FPS big, help, move buttons.
    DrawText("rayndl spotlight: drag to look, buttons/WASD move",
             16, 14, 24, WHITE)
    DrawFPS(16, 46)
    let btnColor = Color(r: 255, g: 255, b: 255, a: 70)
    for (r, label) in [(btnF, "^"), (btnB, "v"),
                       (btnL, "<"), (btnR, ">")]:
      DrawRectangleRec(r, btnColor)
      DrawText(label, (r.x + r.width * 0.38'f32).int,
               (r.y + r.height * 0.3'f32).int, 36, WHITE)
    # Crosshair.
    DrawRectangle((sw / 2 - 8).int, (sh / 2 - 1).int, 16, 2, WHITE)
    DrawRectangle((sw / 2 - 1).int, (sh / 2 - 8).int, 2, 16, WHITE)
    EndDrawing()

  CloseLights()
  CloseWindow()

rayndlMain: run()
