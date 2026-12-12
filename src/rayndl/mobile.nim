## mobile.nim — rayndl extension (NOT part of the raylib API):
## mobile device features that SDL3 exposes and raylib does not:
## on-screen keyboard control, accelerometer/gyroscope, display
## orientation, battery, window safe area, keep-screen-awake and
## device vibration (haptics). Everything is prefixed `Mobile`.
##
## Until the coordinator re-exports it from rayndl.nim, import it
## directly:
##
## ```nim
## import rayndl
## import rayndl/mobile
## ```
##
## Honest behaviour off mobile: nothing here crashes on desktop or
## before InitWindow(). Unavailable features report so (false /
## zero vector / UNKNOWN / -1) instead of pretending; battery,
## orientation, safe area and keep-screen-awake simply forward to
## SDL, which answers for desktops too (a plugged-in desktop
## typically reports NO_BATTERY / percent -1, orientation
## LANDSCAPE, safe area = whole window).
##
## The on-screen keyboard never opens by itself: InitWindow()
## starts SDL text input with SDL_HINT_ENABLE_SCREEN_KEYBOARD="0"
## (see backend.nim), so GetCharPressed() works with a physical
## keyboard everywhere and the virtual keyboard only appears when
## the app calls ShowMobileKeyboard().

import std/math
import sdl3 except Color, GamepadButton, GamepadAxis, Texture,
  BlendMode, PixelFormat
import ./types
import ./backend

type
  MobileOrientation* = enum
    ## Current display orientation (SDL_DisplayOrientation).
    MOBILE_ORIENTATION_UNKNOWN
    MOBILE_ORIENTATION_LANDSCAPE
    MOBILE_ORIENTATION_LANDSCAPE_FLIPPED
    MOBILE_ORIENTATION_PORTRAIT
    MOBILE_ORIENTATION_PORTRAIT_FLIPPED

  MobilePowerState* = enum
    ## Battery/power state (SDL_PowerState; SDL's ERROR folds into
    ## UNKNOWN here).
    MOBILE_POWER_UNKNOWN     ## cannot determine
    MOBILE_POWER_ON_BATTERY  ## unplugged, running on battery
    MOBILE_POWER_NO_BATTERY  ## plugged in, no battery (desktop)
    MOBILE_POWER_CHARGING    ## plugged in, charging
    MOBILE_POWER_CHARGED     ## plugged in, battery full

  MobileBatteryInfo* = object
    state*: MobilePowerState
    percent*: int     ## 0..100, or -1 when unknown/no battery
    secondsLeft*: int ## estimated seconds of battery left, -1 unknown

# ------------------------------------------------------------ platform
proc IsMobilePlatform*(): bool =
  ## True when compiled for Android or iOS. Compile-time fact, so
  ## it is also correct before InitWindow().
  when defined(android) or defined(ios): true
  else: false

proc GetMobilePlatformName*(): string =
  ## SDL's platform name ("Android", "iOS", "Linux", "Windows",
  ## "Mac OS X", ...). Works before InitWindow().
  let name = getPlatform()
  if name == nil: "" else: $name

# ---------------------------------------------------- on-screen keyboard
proc HasMobileKeyboard*(): bool =
  ## True when the platform has an on-screen (virtual) keyboard,
  ## e.g. Android/iOS. False on desktop and before InitWindow().
  ready and hasScreenKeyboardSupport()

proc ShowMobileKeyboard*(): bool =
  ## Show the on-screen keyboard and keep text input running, so
  ## typed characters arrive through GetCharPressed() as usual.
  ## This is the ONLY way the virtual keyboard appears; it never
  ## opens by itself at startup. Returns true when the request was
  ## accepted (window ready); on desktop there is no virtual
  ## keyboard, so it is an accepted no-op and
  ## IsMobileKeyboardShown() stays false. On Android showing is
  ## asynchronous: IsMobileKeyboardShown() may lag a frame.
  if not ready or sdlWindow == nil: return false
  # Explicit app demand beats any environment hint. SDL reads the
  # hint inside SDL_StartTextInput, and re-calling it while text
  # input is already active still shows the keyboard.
  discard setHintWithPriority(HINT_ENABLE_SCREEN_KEYBOARD, "1",
                              HINT_OVERRIDE)
  startTextInput(sdlWindow)

proc HideMobileKeyboard*(): bool =
  ## Hide the on-screen keyboard. Text input stays active (with
  ## the hint back at "0"), so GetCharPressed() keeps working with
  ## a physical keyboard and the virtual one does not reappear.
  ## Returns true when the request was accepted (window ready);
  ## a no-op visually on desktop.
  if not ready or sdlWindow == nil: return false
  # SDL_StopTextInput only hides the keyboard when the hint allows
  # auto-showing, so flip it on for the stop, then off again
  # before restarting text input.
  discard setHintWithPriority(HINT_ENABLE_SCREEN_KEYBOARD, "1",
                              HINT_OVERRIDE)
  discard stopTextInput(sdlWindow)
  discard setHintWithPriority(HINT_ENABLE_SCREEN_KEYBOARD, "0",
                              HINT_OVERRIDE)
  startTextInput(sdlWindow)

proc IsMobileKeyboardShown*(): bool =
  ## True while the on-screen keyboard is visible. Always false on
  ## desktop and before InitWindow().
  ready and sdlWindow != nil and screenKeyboardShown(sdlWindow)

proc IsMobileTextInputActive*(): bool =
  ## True while SDL text input is active (it is, from InitWindow()
  ## on, whether or not the virtual keyboard is shown). This is
  ## what feeds GetCharPressed().
  ready and sdlWindow != nil and textInputActive(sdlWindow)

# --------------------------------------------------------------- sensors
# The SDL sensor subsystem is initialised lazily on first use, so
# apps that never ask pay nothing. Opened sensors are cached; a
# missing one is re-scanned on each query (hardware can appear).
var
  accelSensor: Sensor
  gyroSensor: Sensor

proc ensureSensorSubsystem(): bool =
  if not ready: return false
  if wasInit(INIT_SENSOR) == 0:
    if not initSubSystem(INIT_SENSOR): return false
  true

proc openSensorOfType(kind: SensorType): Sensor =
  if not ensureSensorSubsystem(): return nil
  var count: cint
  let ids = getSensors(count)
  if ids == nil: return nil
  defer: sdlFree(ids)
  for i in 0 ..< count.int:
    if getSensorTypeForID(ids[i]) == kind:
      return openSensor(ids[i])
  nil

proc sensorValue(sensor: var Sensor, kind: SensorType): Vector3 =
  if sensor == nil:
    sensor = openSensorOfType(kind)
  if sensor == nil:
    return vec3(0, 0, 0)
  updateSensors()
  var data: array[3, cfloat]
  if getSensorData(sensor, addr data[0], 3):
    vec3(data[0].float32, data[1].float32, data[2].float32)
  else:
    vec3(0, 0, 0)

proc MobileAccelerometerAvailable*(): bool =
  ## True when an accelerometer is present (typical phone/tablet).
  ## False on desktop without one and before InitWindow().
  if accelSensor == nil:
    accelSensor = openSensorOfType(SENSOR_ACCEL)
  accelSensor != nil

proc GetMobileAccelerometer*(): Vector3 =
  ## Acceleration in m/s^2 per axis, gravity included (a phone at
  ## rest reads about 9.81 on the axis pointing away from the
  ## ground). Zero vector when unavailable.
  sensorValue(accelSensor, SENSOR_ACCEL)

proc MobileGyroscopeAvailable*(): bool =
  ## True when a gyroscope is present. False on desktop without
  ## one and before InitWindow().
  if gyroSensor == nil:
    gyroSensor = openSensorOfType(SENSOR_GYRO)
  gyroSensor != nil

proc GetMobileGyroscope*(): Vector3 =
  ## Angular velocity in rad/s per axis. Zero vector when
  ## unavailable.
  sensorValue(gyroSensor, SENSOR_GYRO)

# ----------------------------------------------------------- orientation
proc GetMobileOrientation*(): MobileOrientation =
  ## Orientation of the display the window is on. On desktop SDL
  ## usually reports LANDSCAPE (or UNKNOWN headless); before
  ## InitWindow() it is UNKNOWN.
  if not ready or sdlWindow == nil:
    return MOBILE_ORIENTATION_UNKNOWN
  let display = getDisplayForWindow(sdlWindow)
  if display == 0:
    return MOBILE_ORIENTATION_UNKNOWN
  case getCurrentDisplayOrientation(display)
  of ORIENTATION_LANDSCAPE: MOBILE_ORIENTATION_LANDSCAPE
  of ORIENTATION_LANDSCAPE_FLIPPED:
    MOBILE_ORIENTATION_LANDSCAPE_FLIPPED
  of ORIENTATION_PORTRAIT: MOBILE_ORIENTATION_PORTRAIT
  of ORIENTATION_PORTRAIT_FLIPPED:
    MOBILE_ORIENTATION_PORTRAIT_FLIPPED
  else: MOBILE_ORIENTATION_UNKNOWN

# --------------------------------------------------------------- battery
proc GetMobileBatteryInfo*(): MobileBatteryInfo =
  ## Battery state via SDL_GetPowerInfo. Works before InitWindow()
  ## too. percent/secondsLeft are -1 when SDL cannot tell (typical
  ## for a desktop with no battery).
  var seconds, percent: cint
  let state = getPowerInfo(seconds, percent)
  result.percent = percent.int
  result.secondsLeft = seconds.int
  result.state = case state
    of POWERSTATE_ON_BATTERY: MOBILE_POWER_ON_BATTERY
    of POWERSTATE_NO_BATTERY: MOBILE_POWER_NO_BATTERY
    of POWERSTATE_CHARGING: MOBILE_POWER_CHARGING
    of POWERSTATE_CHARGED: MOBILE_POWER_CHARGED
    else: MOBILE_POWER_UNKNOWN

proc GetMobileBatteryPercent*(): int =
  ## Battery charge 0..100, or -1 when unknown/no battery.
  GetMobileBatteryInfo().percent

proc IsMobileCharging*(): bool =
  ## True while plugged in and charging (not when already full).
  GetMobileBatteryInfo().state == MOBILE_POWER_CHARGING

# ------------------------------------------------------------- safe area
proc GetMobileSafeArea*(): Rectangle =
  ## The part of the window not covered by notches, rounded
  ## corners or system bars, in window coordinates
  ## (SDL_GetWindowSafeArea). Falls back to the whole window when
  ## SDL has no safe-area information (typical desktop); a zero
  ## rectangle before InitWindow().
  if not ready or sdlWindow == nil:
    return Rectangle(x: 0, y: 0, width: 0, height: 0)
  var rect: Rect
  if getWindowSafeArea(sdlWindow, rect) and rect.w > 0 and
     rect.h > 0:
    Rectangle(x: rect.x.float32, y: rect.y.float32,
              width: rect.w.float32, height: rect.h.float32)
  else:
    Rectangle(x: 0, y: 0, width: screenW.float32,
              height: screenH.float32)

# -------------------------------------------------------- keep awake
proc IsMobileKeepScreenAwakeEnabled*(): bool =
  ## True while the screensaver/display sleep is disabled.
  ## False before InitWindow().
  ready and not screenSaverEnabled()

proc SetMobileKeepScreenAwake*(enable: bool): bool =
  ## Keep the screen awake (disable the screensaver / display
  ## sleep) or allow it again. Note SDL already disables the
  ## screensaver by default when the video subsystem starts, so
  ## IsMobileKeepScreenAwakeEnabled() is usually true right after
  ## InitWindow(); call this with false to let the display sleep.
  ## Returns true when the resulting state matches the request
  ## (some drivers report "unsupported" for the actual OS call
  ## while SDL still tracks the state); false before InitWindow().
  if not ready: return false
  if enable: discard disableScreenSaver()
  else: discard enableScreenSaver()
  IsMobileKeepScreenAwakeEnabled() == enable

# ------------------------------------------------------------- vibration
# Real path on Android: SDL's haptic driver exposes the device
# vibrator as a haptic device supporting the LEFTRIGHT effect,
# which SDL's rumble API (SDL_InitHapticRumble/SDL_PlayHapticRumble)
# drives. It needs the android.permission.VIBRATE permission in
# the app manifest. On desktop this finds a haptic device only if
# one is attached (some gamepads/joysticks); gamepad rumble proper
# is SetGamepadVibration() in input.nim.
var
  hapticDevice: Haptic
  hapticSearched: bool

proc ensureHaptic(): Haptic =
  if hapticDevice != nil or hapticSearched or not ready:
    return hapticDevice
  hapticSearched = true
  if wasInit(INIT_HAPTIC) == 0:
    if not initSubSystem(INIT_HAPTIC): return nil
  var count: cint
  let ids = getHaptics(count)
  if ids == nil: return nil
  defer: sdlFree(ids)
  for i in 0 ..< count.int:
    let device = openHaptic(ids[i])
    if device != nil and hapticRumbleSupported(device) and
       initHapticRumble(device):
      hapticDevice = device
      return hapticDevice
    if device != nil: closeHaptic(device)
  nil

proc MobileVibrationAvailable*(): bool =
  ## True when a rumble-capable haptic device was found (the
  ## phone's vibrator on Android). False on a plain desktop and
  ## before InitWindow().
  ensureHaptic() != nil

proc VibrateMobile*(durationMs: int, strength: float32 = 1.0): bool =
  ## Vibrate the device for `durationMs` milliseconds at
  ## `strength` 0..1. Returns false (and does nothing) when no
  ## haptic device is available, before InitWindow(), or for a
  ## non-positive duration.
  if durationMs <= 0: return false
  let device = ensureHaptic()
  if device == nil: return false
  playHapticRumble(device, clamp(strength, 0.0'f32, 1.0'f32).cfloat,
                   durationMs.uint32)

proc StopMobileVibration*(): bool =
  ## Stop any ongoing device vibration. False when unavailable.
  let device = ensureHaptic()
  if device == nil: return false
  stopHapticRumble(device)
