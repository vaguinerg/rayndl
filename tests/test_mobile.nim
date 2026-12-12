## test_mobile — rayndl/mobile extension: on-screen keyboard
## control (never auto-shown at InitWindow), sensors, orientation,
## battery, safe area, keep-screen-awake and vibration.
## Desktop expectations: unavailable features report false/zero,
## toggles do not crash, battery answers are sane.
## Run headless like test_rayndl (Xvfb + SwiftShader Vulkan):
##   nim c -r tests/test_mobile.nim

import std/[math, strformat]
import rayndl
import rayndl/mobile

var failures = 0
var checks = 0
proc check(cond: bool, name: string) =
  inc checks
  if cond:
    echo "  ok: ", name
  else:
    inc failures
    echo "  FAILED: ", name

proc finite(v: Vector3): bool =
  v.x.classify notin {fcNan, fcInf, fcNegInf} and
  v.y.classify notin {fcNan, fcInf, fcNegInf} and
  v.z.classify notin {fcNan, fcInf, fcNegInf}

proc saneBattery(info: MobileBatteryInfo): bool =
  (info.percent == -1 or (info.percent >= 0 and
                          info.percent <= 100)) and
  info.secondsLeft >= -1

# ------------------------------------------------------- before window
echo "== mobile (before InitWindow) =="
when defined(android) or defined(ios):
  check(IsMobilePlatform(), "IsMobilePlatform on mobile build")
else:
  check(not IsMobilePlatform(), "not IsMobilePlatform on desktop")
check(GetMobilePlatformName().len > 0,
      "platform name: " & GetMobilePlatformName())
check(not HasMobileKeyboard(), "no virtual keyboard before window")
check(not IsMobileKeyboardShown(), "keyboard not shown before window")
check(not IsMobileTextInputActive(), "text input inactive before window")
check(not ShowMobileKeyboard(), "ShowMobileKeyboard false before window")
check(not HideMobileKeyboard(), "HideMobileKeyboard false before window")
check(not MobileAccelerometerAvailable(),
      "accelerometer unavailable before window")
check(GetMobileAccelerometer() == vec3(0, 0, 0),
      "accelerometer zero before window")
check(not MobileGyroscopeAvailable(),
      "gyroscope unavailable before window")
check(GetMobileGyroscope() == vec3(0, 0, 0),
      "gyroscope zero before window")
check(GetMobileOrientation() == MOBILE_ORIENTATION_UNKNOWN,
      "orientation UNKNOWN before window")
let safeBefore = GetMobileSafeArea()
check(safeBefore.width == 0 and safeBefore.height == 0,
      "safe area zero before window")
check(not IsMobileKeepScreenAwakeEnabled(),
      "keep-awake off before window")
check(not SetMobileKeepScreenAwake(true),
      "SetMobileKeepScreenAwake false before window")
check(not MobileVibrationAvailable(),
      "vibration unavailable before window")
check(not VibrateMobile(100), "VibrateMobile false before window")
check(not StopMobileVibration(), "StopMobileVibration false before window")
let batteryBefore = GetMobileBatteryInfo()
check(saneBattery(batteryBefore),
      fmt"battery sane before window: {batteryBefore}")

# ------------------------------------------------------------ with window
echo "== mobile (window open) =="
InitWindow(320, 240, "rayndl test_mobile")
check(IsWindowReady(), "window ready")

# The regression: the virtual keyboard must not open by itself,
# while text input (GetCharPressed) is active from the start.
check(not IsMobileKeyboardShown(),
      "virtual keyboard NOT auto-shown at InitWindow")
check(IsMobileTextInputActive(),
      "text input active at InitWindow (GetCharPressed path)")
if not IsMobilePlatform():
  check(not HasMobileKeyboard(), "no virtual keyboard on desktop")

check(ShowMobileKeyboard(), "ShowMobileKeyboard accepted")
if not IsMobilePlatform():
  check(not IsMobileKeyboardShown(),
        "desktop: nothing shown after ShowMobileKeyboard")
check(IsMobileTextInputActive(), "text input active after show")
check(HideMobileKeyboard(), "HideMobileKeyboard accepted")
check(not IsMobileKeyboardShown(), "keyboard hidden after hide")
check(IsMobileTextInputActive(),
      "text input still active after hide (physical keyboard)")
check(GetCharPressed() == 0, "GetCharPressed empty, no crash")

let accel = GetMobileAccelerometer()
check(finite(accel), fmt"accelerometer finite: {accel}")
if not MobileAccelerometerAvailable():
  check(accel == vec3(0, 0, 0),
        "unavailable accelerometer reads zero")
let gyro = GetMobileGyroscope()
check(finite(gyro), fmt"gyroscope finite: {gyro}")
if not MobileGyroscopeAvailable():
  check(gyro == vec3(0, 0, 0), "unavailable gyroscope reads zero")
if not IsMobilePlatform():
  echo "  note: desktop sensors accel=", MobileAccelerometerAvailable(),
       " gyro=", MobileGyroscopeAvailable()

let orientation = GetMobileOrientation()
check(orientation.ord >= MOBILE_ORIENTATION_UNKNOWN.ord and
      orientation.ord <= MOBILE_ORIENTATION_PORTRAIT_FLIPPED.ord,
      fmt"orientation valid: {orientation}")

let battery = GetMobileBatteryInfo()
check(saneBattery(battery), fmt"battery sane: {battery}")
check(GetMobileBatteryPercent() == battery.percent,
      "battery percent getter matches info")
check(IsMobileCharging() ==
      (battery.state == MOBILE_POWER_CHARGING),
      "IsMobileCharging consistent with state")

let safe = GetMobileSafeArea()
check(safe.width > 0 and safe.height > 0,
      fmt"safe area positive: {safe}")
check(safe.x >= 0 and safe.y >= 0 and
      safe.x + safe.width <= GetScreenWidth().float32 + 1 and
      safe.y + safe.height <= GetScreenHeight().float32 + 1,
      "safe area inside window")

check(SetMobileKeepScreenAwake(true), "keep-awake on accepted")
check(IsMobileKeepScreenAwakeEnabled(), "keep-awake reported on")
check(SetMobileKeepScreenAwake(false), "keep-awake off accepted")
check(not IsMobileKeepScreenAwakeEnabled(), "keep-awake reported off")
check(SetMobileKeepScreenAwake(true), "keep-awake back on accepted")
check(IsMobileKeepScreenAwakeEnabled(), "keep-awake reported on again")

check(not VibrateMobile(0), "VibrateMobile(0) false")
check(not VibrateMobile(-50), "VibrateMobile(negative) false")
if MobileVibrationAvailable():
  check(VibrateMobile(10, 0.5), "VibrateMobile accepted with device")
  check(StopMobileVibration(), "StopMobileVibration accepted")
else:
  check(not VibrateMobile(100),
        "VibrateMobile false without haptic device")
  check(not StopMobileVibration(),
        "StopMobileVibration false without haptic device")

for i in 0 ..< 3:
  BeginDrawing()
  ClearBackground(RAYWHITE)
  DrawText("mobile test", 10, 10, 20, BLACK)
  EndDrawing()
check(not IsMobileKeyboardShown(),
      "keyboard still hidden after frames")

CloseWindow()
check(not IsMobileKeyboardShown(), "keyboard not shown after close")
check(not ShowMobileKeyboard(), "ShowMobileKeyboard false after close")

echo fmt"result: {checks - failures}/{checks} checks passed"
quit(if failures == 0: 0 else: 1)
