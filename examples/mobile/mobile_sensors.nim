## mobile_sensors — rayndl extension example (not a raylib example):
## the rayndl/mobile module — on-screen keyboard on demand,
## accelerometer/gyroscope, battery, display orientation, safe
## area and device vibration.
##
## The virtual keyboard does NOT open at startup; tap/click the
## button (or press K) to show/hide it and type — characters come
## through GetCharPressed() as usual. Press V (or tap the lower
## half) to vibrate. On desktop everything unavailable is shown
## as such instead of crashing.

import std/strformat
import rayndl
import rayndl/mobile

proc run() =
  InitWindow(800, 600, "rayndl [mobile] example - sensors")
  SetTargetFPS(60)

  var typed = ""
  let button = Rectangle(x: 40, y: 40, width: 320, height: 56)

  while not WindowShouldClose():
    # Toggle the virtual keyboard: button tap/click or K key.
    let tapped = IsMouseButtonPressed(MOUSE_BUTTON_LEFT) or
      (GetTouchPointCount() > 0 and IsGestureDetected(GESTURE_TAP))
    if IsKeyPressed(KEY_K) or
       (tapped and CheckCollisionPointRec(GetMousePosition(),
                                          button)):
      if IsMobileKeyboardShown():
        discard HideMobileKeyboard()
      else:
        discard ShowMobileKeyboard()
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

    BeginDrawing()
    ClearBackground(RAYWHITE)
    DrawRectangleLinesEx(safe, 2, GREEN) # safe area outline

    DrawRectangleRec(button, if IsMobileKeyboardShown(): SKYBLUE
                             else: LIGHTGRAY)
    DrawText(if IsMobileKeyboardShown(): "Hide keyboard"
             else: "Show keyboard (K)",
             button.x.int + 16, button.y.int + 16, 24, DARKGRAY)
    DrawText("Typed: " & typed, 40, 120, 24, BLACK)

    var y = 180
    proc line(text: string) =
      DrawText(text, 40, y, 20, DARKGRAY)
      y += 30

    line(&"Platform: {GetMobilePlatformName()} " &
         &"(mobile: {IsMobilePlatform()})")
    line(&"Virtual keyboard: support={HasMobileKeyboard()} " &
         &"shown={IsMobileKeyboardShown()} " &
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
    line(&"Battery: {battery.state} percent={battery.percent} " &
         &"secondsLeft={battery.secondsLeft}")
    line(&"Safe area: {safe.x:.0f},{safe.y:.0f} " &
         &"{safe.width:.0f}x{safe.height:.0f}")
    line(&"Keep screen awake: {IsMobileKeepScreenAwakeEnabled()}")
    line(&"Vibration: available={MobileVibrationAvailable()} (V)")
    EndDrawing()

  CloseWindow()

rayndlMain: run()
