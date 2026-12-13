## mobile_sensors — rayndl extension example (not a raylib example):
## the rayndl/mobile module — on-screen keyboard on demand,
## accelerometer/gyroscope, battery, display orientation, safe
## area and device vibration.
##
## The virtual keyboard does NOT open at startup; tap/click the
## button (or press K) to show/hide it and type — characters come
## through GetCharPressed() as usual. Press V to vibrate.
##
## The cube in the panel tilts and slides with the accelerometer
## (gravity): tilt the device and the cube follows. On desktop,
## where there is no accelerometer, it follows the mouse instead
## (and sways gently when the mouse has not moved).
##
## Test hook: RAYNDL_MOBILE_SHOT=/path/shot.png runs a few frames,
## saves a screenshot and exits (headless verification).

import std/[math, os, strformat]
import rayndl
import rayndl/mobile

proc clampf(v, lo, hi: float32): float32 = min(max(v, lo), hi)

proc run() =
  InitWindow(800, 600, "rayndl [mobile] example - sensors")
  SetTargetFPS(60)

  var typed = ""
  # What the user asked for, tracked here because showing/hiding
  # the virtual keyboard is asynchronous on Android:
  # IsMobileKeyboardShown() can lag the tap by a frame or more,
  # so toggling off the reported state could re-show instead of
  # hiding (or the reverse) on a fast second tap.
  var keyboardWanted = false

  # 3D scene: a cube on a grid, tilted/slid by gravity.
  var cube = LoadModelFromMesh(GenMeshCube(1.6, 1.6, 1.6))
  let camera = Camera3D(position: vec3(5.5, 4.5, 8),
                        target: vec3(0, 0.4, 0),
                        up: vec3(0, 1, 0), fovy: 45,
                        projection: CAMERA_PERSPECTIVE.ord)
  var tilt = vec2(0, 0)   # smoothed pitch/roll, radians
  var slide = vec2(0, 0)  # smoothed x/z offset on the grid
  var frames = 0
  let shotPath = getEnv("RAYNDL_MOBILE_SHOT")
  # The 3D panel renders into its own texture so the camera
  # aspect matches the panel, not the whole window (a scissor
  # alone would clip a full-screen projection). Recreated when
  # the panel size changes (rotation, keyboard resize).
  var panelTex: RenderTexture2D
  var panelTexW, panelTexH = 0

  while not WindowShouldClose():
    inc frames
    let screenW = GetScreenWidth()
    let screenH = GetScreenHeight()
    # Scale the UI up on phone-sized windows so the button stays
    # an easy tap target (the window is the whole 2340x1080
    # display on a phone, not the requested 800x600).
    let s = clampf(min(screenW, screenH).float32 / 600, 1, 2.5)
    let button = Rectangle(x: 40 * s, y: 40 * s,
                           width: 340 * s, height: 64 * s)

    # Toggle the virtual keyboard: button tap/click or K key.
    # NOTE: the tap position must come from GetTouchPosition():
    # touch does not move the mouse cursor (the backend sets
    # SDL_HINT_TOUCH_MOUSE_EVENTS=0 so touches and mouse stay
    # separate), so hit-testing a tap against GetMousePosition()
    # never lands on the button on Android.
    let touchTap = GetTouchPointCount() > 0 and
                   IsGestureDetected(GESTURE_TAP)
    let mouseClick = IsMouseButtonPressed(MOUSE_BUTTON_LEFT)
    let pointer = if touchTap: GetTouchPosition(0)
                  else: GetMousePosition()
    if IsKeyPressed(KEY_K) or
       ((touchTap or mouseClick) and
        CheckCollisionPointRec(pointer, button)):
      keyboardWanted = not keyboardWanted
      if keyboardWanted:
        discard ShowMobileKeyboard()
      else:
        discard HideMobileKeyboard()
    if IsKeyPressed(KEY_V):
      discard VibrateMobile(200)

    var ch = GetCharPressed()
    while ch != 0:
      if ch >= 32 and typed.len < 40:
        typed.add char(ch)
      ch = GetCharPressed()
    if IsKeyPressed(KEY_BACKSPACE) and typed.len > 0:
      typed.setLen(typed.len - 1)

    let accel = GetMobileAccelerometer()
    let gyro = GetMobileGyroscope()
    let battery = GetMobileBatteryInfo()
    let safe = GetMobileSafeArea()

    # Gravity in screen axes. The accelerometer reports in the
    # device's natural (portrait) axes, so rotate by the display
    # orientation: `right`/`up` are the proper-acceleration
    # components along the screen's right and up directions.
    var right, up, outOfScreen: float32
    if MobileAccelerometerAvailable():
      case GetMobileOrientation()
      of MOBILE_ORIENTATION_LANDSCAPE:
        right = accel.y; up = -accel.x
      of MOBILE_ORIENTATION_LANDSCAPE_FLIPPED:
        right = -accel.y; up = accel.x
      of MOBILE_ORIENTATION_PORTRAIT_FLIPPED:
        right = -accel.x; up = -accel.y
      else:
        right = accel.x; up = accel.y
      outOfScreen = accel.z
    else:
      # Desktop fallback: mouse offset from the window centre
      # acts as the tilt; sway gently until the mouse moves.
      let mouse = GetMousePosition()
      if mouse.x > 0 or mouse.y > 0:
        right = -clampf((mouse.x / max(screenW, 1).float32 - 0.5) * 2,
                        -1, 1) * 9.81
        outOfScreen = clampf((mouse.y / max(screenH, 1).float32 - 0.5) * 2,
                             -1, 1) * 9.81
        up = 9.81
      else:
        let t = GetTime().float32
        right = sin(t * 0.9) * 6
        outOfScreen = cos(t * 0.7) * 5
        up = 9.81

    # Roll from the sideways gravity component, pitch from how
    # much gravity points out of the screen; the cube also slides
    # downhill on the grid. Smoothed so sensor noise and jitter
    # do not shake the cube.
    let targetTilt = vec2(
      clampf(arctan2(outOfScreen, max(up, 0.1'f32)), -1, 1) * 0.8,
      clampf(arctan2(right, max(up, 0.1'f32)), -1, 1) * 0.8)
    let targetSlide = vec2(clampf(-right / 9.81, -1, 1) * 1.4,
                           clampf(outOfScreen / 9.81, -1, 1) * 1.4)
    let k = 1 - exp(-max(GetFrameTime(), 0.001'f32) * 8)
    tilt.x += (targetTilt.x - tilt.x) * k
    tilt.y += (targetTilt.y - tilt.y) * k
    slide.x += (targetSlide.x - slide.x) * k
    slide.y += (targetSlide.y - slide.y) * k
    cube.transform = MatrixRotateXYZ(vec3(tilt.x, 0, tilt.y))

    # 3D panel: right side on wide windows, bottom on narrow.
    let panel =
      if screenW >= screenH:
        Rectangle(x: screenW.float32 * 0.58, y: 140 * s,
                  width: screenW.float32 * 0.40,
                  height: screenH.float32 - 180 * s)
      else:
        Rectangle(x: 40 * s, y: screenH.float32 * 0.55,
                  width: screenW.float32 - 80 * s,
                  height: screenH.float32 * 0.42)

    if panel.width.int != panelTexW or
       panel.height.int != panelTexH:
      if panelTexW > 0: UnloadRenderTexture(panelTex)
      panelTexW = max(panel.width.int, 16)
      panelTexH = max(panel.height.int, 16)
      panelTex = LoadRenderTexture(panelTexW, panelTexH)
    BeginTextureMode(panelTex)
    ClearBackground(Color(r: 225, g: 235, b: 245, a: 255))
    BeginMode3D(camera)
    DrawGrid(10, 1)
    DrawModel(cube, vec3(slide.x, 0.85, slide.y), 1, ORANGE)
    DrawModelWires(cube, vec3(slide.x, 0.85, slide.y), 1, MAROON)
    EndMode3D()
    EndTextureMode()

    BeginDrawing()
    ClearBackground(RAYWHITE)
    DrawRectangleLinesEx(safe, 2, GREEN) # safe area outline

    # 3D panel first, HUD text over it.
    DrawTextureRec(panelTex.texture,
                   Rectangle(x: 0, y: 0,
                             width: panelTexW.float32,
                             height: panelTexH.float32),
                   vec2(panel.x, panel.y), WHITE)
    DrawRectangleLinesEx(panel, 2, SKYBLUE)
    DrawText(if MobileAccelerometerAvailable():
               "Tilt the device!"
             else:
               "Mouse tilts the cube",
             panel.x.int + int(12 * s), panel.y.int + int(10 * s),
             int(20 * s), DARKGRAY)

    DrawRectangleRec(button, if keyboardWanted: SKYBLUE
                             else: LIGHTGRAY)
    DrawText(if keyboardWanted: "Hide keyboard"
             else: "Show keyboard (K)",
             button.x.int + int(16 * s), button.y.int + int(18 * s),
             int(26 * s), DARKGRAY)
    DrawText("Typed: " & typed, int(40 * s), int(128 * s),
             int(24 * s), BLACK)

    var y = int(180 * s)
    proc line(text: string) =
      DrawText(text, int(40 * s), y, int(20 * s), DARKGRAY)
      y += int(30 * s)

    line(&"Platform: {GetMobilePlatformName()} " &
         &"(mobile: {IsMobilePlatform()})")
    line(&"Keyboard: support={HasMobileKeyboard()} " &
         &"shown={IsMobileKeyboardShown()}")
    line(&"  wanted={keyboardWanted} " &
         &"textInput={IsMobileTextInputActive()}")
    if MobileAccelerometerAvailable():
      line(&"Accelerometer m/s^2: {accel.x:.2f} {accel.y:.2f} " &
           &"{accel.z:.2f}")
    else:
      line("Accelerometer: unavailable")
    if MobileGyroscopeAvailable():
      line(&"Gyroscope rad/s: {gyro.x:.2f} {gyro.y:.2f} {gyro.z:.2f}")
    else:
      line("Gyroscope: unavailable")
    line(&"Orientation: {GetMobileOrientation()}")
    line(&"Battery: {battery.state} percent={battery.percent}")
    line(&"  secondsLeft={battery.secondsLeft}")
    line(&"Safe area: {safe.x:.0f},{safe.y:.0f} " &
         &"{safe.width:.0f}x{safe.height:.0f}")
    line(&"Keep screen awake: " &
         &"{IsMobileKeepScreenAwakeEnabled()}")
    line(&"Vibration: available={MobileVibrationAvailable()} (V)")
    if shotPath.len > 0 and frames >= 40:
      TakeScreenshot(shotPath)
    EndDrawing()
    if shotPath.len > 0 and frames >= 40:
      break

  if panelTexW > 0: UnloadRenderTexture(panelTex)
  UnloadModel(cube)
  CloseWindow()

rayndlMain: run()
