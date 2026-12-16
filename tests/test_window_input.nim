## test_window_input — window/input/gestures commands: simulated
## gestures (tap/doubletap/hold/drag/swipe/pinch), file callbacks,
## camera matrices, image font + ExportFontAsCode, and (with a
## GPU) window icon, clipboard image, dropped files, automation
## recording/playback, event waiting, gamepad mappings/vibration
## and analog triggers as buttons.
## Run headless like test_rayndl (Xvfb + SwiftShader Vulkan):
##   nim c -r tests/test_window_input.nim

import std/[math, os, strformat, strutils]
import rayndl
import sdl3 except Color, GamepadButton, GamepadAxis, Texture,
  BlendMode, PixelFormat

var failures = 0
var checks = 0
proc check(cond: bool, name: string) =
  inc checks
  if cond:
    echo "  ok: ", name
  else:
    inc failures
    echo "  FAILED: ", name

proc approx(a, b, eps: float32): bool = abs(a - b) <= eps

# ------------------------------------------------------------ gestures
echo "== gestures (simulated) =="
resetGesturesForTest()
simulateGestureEventForTest(TOUCH_ACTION_DOWN, [vec2(0.5, 0.5)], 0.0)
check(IsGestureDetected(GESTURE_TAP), "tap on press")
check(GetGestureDetected() == GESTURE_TAP.ord, "GetGestureDetected tap")
simulateGestureUpdateForTest(0.016)
check(IsGestureDetected(GESTURE_HOLD), "tap becomes hold next frame")
simulateGestureUpdateForTest(0.516)
check(approx(GetGestureHoldDuration(), 0.5, 0.01),
      "hold duration 0.5s: " & $GetGestureHoldDuration())
simulateGestureEventForTest(TOUCH_ACTION_UP, [vec2(0.5, 0.5)], 0.6)
check(GetGestureDetected() == GESTURE_NONE.ord, "release clears hold")
check(GetGestureHoldDuration() == 0, "hold duration 0 after release")

resetGesturesForTest()
simulateGestureEventForTest(TOUCH_ACTION_DOWN, [vec2(0.5, 0.5)], 0.0)
simulateGestureEventForTest(TOUCH_ACTION_UP, [vec2(0.5, 0.5)], 0.05)
simulateGestureEventForTest(TOUCH_ACTION_DOWN, [vec2(0.5, 0.5)], 0.15)
check(IsGestureDetected(GESTURE_DOUBLETAP), "doubletap")
simulateGestureEventForTest(TOUCH_ACTION_UP, [vec2(0.5, 0.5)], 0.2)

resetGesturesForTest()
simulateGestureEventForTest(TOUCH_ACTION_DOWN, [vec2(0.2, 0.5)], 0.0)
simulateGestureUpdateForTest(0.016)
simulateGestureEventForTest(TOUCH_ACTION_MOVE, [vec2(0.35, 0.5)], 0.5)
check(IsGestureDetected(GESTURE_DRAG), "drag after holding 0.5s")
simulateGestureEventForTest(TOUCH_ACTION_MOVE, [vec2(0.4, 0.45)], 0.6)
let dragVector = GetGestureDragVector()
check(approx(dragVector.x, 0.2, 0.001) and
      approx(dragVector.y, -0.05, 0.001),
      "drag vector: " & $dragVector)
simulateGestureEventForTest(TOUCH_ACTION_UP, [vec2(0.4, 0.45)], 0.7)
check(GetGestureDetected() == GESTURE_NONE.ord,
      "drag release is not a swipe")

proc simulateSwipe(fromPos, toPos: Vector2): int =
  resetGesturesForTest()
  simulateGestureEventForTest(TOUCH_ACTION_DOWN, [fromPos], 0.0)
  simulateGestureUpdateForTest(0.016) # TAP -> HOLD
  simulateGestureEventForTest(TOUCH_ACTION_MOVE,
    [vec2((fromPos.x + toPos.x) / 2, (fromPos.y + toPos.y) / 2)], 0.05)
  simulateGestureEventForTest(TOUCH_ACTION_UP, [toPos], 0.1)
  GetGestureDetected()

check(simulateSwipe(vec2(0.2, 0.5), vec2(0.5, 0.5)) ==
      GESTURE_SWIPE_RIGHT.ord, "swipe right")
check(approx(GetGestureDragAngle(), 360, 0.1),
      "swipe right drag angle 360 (rgestures convention)")
simulateGestureUpdateForTest(0.116)
check(GetGestureDetected() == GESTURE_NONE.ord,
      "swipe cleared on next frame update")
check(simulateSwipe(vec2(0.8, 0.5), vec2(0.5, 0.5)) ==
      GESTURE_SWIPE_LEFT.ord, "swipe left")
check(simulateSwipe(vec2(0.5, 0.8), vec2(0.5, 0.5)) ==
      GESTURE_SWIPE_UP.ord, "swipe up")
check(simulateSwipe(vec2(0.5, 0.2), vec2(0.5, 0.5)) ==
      GESTURE_SWIPE_DOWN.ord, "swipe down")

resetGesturesForTest()
simulateGestureEventForTest(TOUCH_ACTION_DOWN,
  [vec2(0.4, 0.5), vec2(0.6, 0.5)], 0.0)
check(IsGestureDetected(GESTURE_HOLD), "two points down is hold")
simulateGestureEventForTest(TOUCH_ACTION_MOVE,
  [vec2(0.35, 0.5), vec2(0.65, 0.5)], 0.1)
check(IsGestureDetected(GESTURE_PINCH_OUT), "pinch out")
let pinchVector = GetGesturePinchVector()
check(approx(pinchVector.x, 0.3, 0.001) and
      approx(pinchVector.y, 0, 0.001),
      "pinch vector: " & $pinchVector)
check(approx(GetGesturePinchAngle(), 360, 0.1),
      "pinch angle horizontal (360, rgestures convention)")
simulateGestureEventForTest(TOUCH_ACTION_MOVE,
  [vec2(0.45, 0.5), vec2(0.55, 0.5)], 0.2)
check(IsGestureDetected(GESTURE_PINCH_IN), "pinch in")
simulateGestureEventForTest(TOUCH_ACTION_UP,
  [vec2(0.45, 0.5), vec2(0.55, 0.5)], 0.3)
check(GetGestureDetected() == GESTURE_NONE.ord, "pinch release clears")

resetGesturesForTest()
SetGesturesEnabled(GESTURE_DRAG)
simulateGestureEventForTest(TOUCH_ACTION_DOWN, [vec2(0.5, 0.5)], 0.0)
check(not IsGestureDetected(GESTURE_TAP) and
      GetGestureDetected() == GESTURE_NONE.ord,
      "disabled gesture is not reported")
SetGesturesEnabled(0x3FF)
check(IsGestureDetected(GESTURE_TAP),
      "re-enabled gesture is reported again")
resetGesturesForTest()

# -------------------------------------------------------- file callbacks
echo "== file callbacks =="
var savedDataName = ""
var savedData: seq[uint8]
var savedTextName = ""
var savedText = ""
SetLoadFileDataCallback(proc (fileName: string): seq[uint8] =
  if fileName == "virtual.bin": @[1'u8, 2, 3, 4] else: @[])
SetSaveFileDataCallback(proc (fileName: string,
                              data: openArray[uint8]): bool =
  savedDataName = fileName
  savedData = @data
  true)
SetLoadFileTextCallback(proc (fileName: string): string =
  if fileName == "virtual.txt": "hello callbacks" else: "")
SetSaveFileTextCallback(proc (fileName, text: string): bool =
  savedTextName = fileName
  savedText = text
  true)
check(LoadFileData("virtual.bin") == @[1'u8, 2, 3, 4],
      "LoadFileData uses callback")
var dataSize = 0
discard LoadFileData("virtual.bin", dataSize)
check(dataSize == 4, "LoadFileData dataSize overload")
check(LoadFileData("missing.bin").len == 0,
      "LoadFileData callback failure is empty")
check(SaveFileData("out.bin", [9'u8, 8, 7]) and
      savedDataName == "out.bin" and savedData == @[9'u8, 8, 7],
      "SaveFileData uses callback")
check(LoadFileText("virtual.txt") == "hello callbacks",
      "LoadFileText uses callback")
check(SaveFileText("out.txt", "some text") and
      savedTextName == "out.txt" and savedText == "some text",
      "SaveFileText uses callback")
# Callers built on SaveFileText go through the callback too.
var exportList = LoadAutomationEventList("")
exportList.events.add AutomationEvent(frame: 3,
  `type`: INPUT_KEY_DOWN.ord, params: [KEY_A.ord, 0, 0, 0])
exportList.count = 1
check(ExportAutomationEventList(exportList, "virtual.rae") and
      savedTextName == "virtual.rae" and "c 1" in savedText,
      "ExportAutomationEventList uses save text callback")
SetLoadFileDataCallback(nil)
SetSaveFileDataCallback(nil)
SetLoadFileTextCallback(nil)
SetSaveFileTextCallback(nil)
createDir("build")
check(SaveFileText("build/test_window_input_cb.txt", "real file") and
      LoadFileText("build/test_window_input_cb.txt") == "real file",
      "nil callback restores real file IO")
check(SaveFileData("build/test_window_input_cb.bin", [5'u8, 6]) and
      LoadFileData("build/test_window_input_cb.bin") == @[5'u8, 6],
      "real binary file roundtrip")
removeFile("build/test_window_input_cb.txt")
removeFile("build/test_window_input_cb.bin")

# -------------------------------------------------------- camera matrices
echo "== camera matrices =="
let cam3d = Camera3D(position: vec3(0, 0, 10), target: vec3(0, 0, 0),
                     up: vec3(0, 1, 0), fovy: 45,
                     projection: CAMERA_PERSPECTIVE.ord)
let view = GetCameraMatrix(cam3d)
check(approx(view.m0, 1, 0.001) and approx(view.m5, 1, 0.001) and
      approx(view.m10, 1, 0.001) and approx(view.m14, -10, 0.001) and
      approx(view.m15, 1, 0.001),
      "GetCameraMatrix axis-aligned view")
let cam3dDiag = Camera3D(position: vec3(5, 5, 5),
                         target: vec3(0, 0, 0), up: vec3(0, 1, 0),
                         fovy: 45,
                         projection: CAMERA_PERSPECTIVE.ord)
let viewDiag = GetCameraMatrix(cam3dDiag)
# Target in view space must be (0, 0, -distance).
let tx = viewDiag.m12
let ty = viewDiag.m13
let tz = viewDiag.m14
check(approx(tx, 0, 0.001) and approx(ty, 0, 0.001) and
      approx(tz, -sqrt(75.0'f32), 0.001),
      "GetCameraMatrix target at (0,0,-dist)")

let cam2d = Camera2D(offset: vec2(400, 225), target: vec2(10, 20),
                     rotation: 30, zoom: 2)
let mat2d = GetCameraMatrix2D(cam2d)
var mat2dOk = true
for point in [vec2(10, 20), vec2(110, 20), vec2(10, 120),
              vec2(-50, -30)]:
  let viaMatrix = vec2(mat2d.m0 * point.x + mat2d.m4 * point.y +
                         mat2d.m12,
                       mat2d.m1 * point.x + mat2d.m5 * point.y +
                         mat2d.m13)
  let viaProc = GetWorldToScreen2D(point, cam2d)
  if not (approx(viaMatrix.x, viaProc.x, 0.01) and
          approx(viaMatrix.y, viaProc.y, 0.01)):
    mat2dOk = false
check(mat2dOk, "GetCameraMatrix2D matches GetWorldToScreen2D")
check(approx(mat2d.m10, 1, 0.001) and approx(mat2d.m15, 1, 0.001),
      "GetCameraMatrix2D z/w identity")

# ------------------------------------------------- image font (XNA style)
echo "== LoadFontFromImage / ExportFontAsCode =="
proc makeXnaFontImage(): Image =
  result = Image(width: 8, height: 13, mipmaps: 1,
    format: PIXELFORMAT_UNCOMPRESSED_R8G8B8A8.ord,
    data: newSeq[uint8](8 * 13 * 4))
  proc paint(img: var Image, x0, y0, x1, y1: int, color: Color) =
    for y in y0 .. y1:
      for x in x0 .. x1:
        let i = (y * img.width + x) * 4
        img.data[i] = color.r; img.data[i + 1] = color.g
        img.data[i + 2] = color.b; img.data[i + 3] = color.a
  result.paint(0, 0, 7, 12, MAGENTA)   # key background/spacing
  result.paint(1, 1, 3, 5, RED)        # 'A', 3x5
  result.paint(5, 1, 6, 5, GREEN)      # 'B', 2x5
  result.paint(1, 7, 4, 11, BLUE)      # 'C', 4x5, second row

var xnaFont = LoadFontFromImage(makeXnaFontImage(), MAGENTA, 65)
check(IsFontValid(xnaFont) and xnaFont.glyphCount == 3,
      "LoadFontFromImage glyph count")
check(xnaFont.baseSize == 5, "LoadFontFromImage baseSize = char height")
check(xnaFont.glyphs[0].value == 65 and
      xnaFont.glyphs[1].value == 66 and
      xnaFont.glyphs[2].value == 67,
      "LoadFontFromImage glyph values from firstChar")
check(xnaFont.glyphs[0].advanceX == 3 and
      xnaFont.glyphs[1].advanceX == 2 and
      xnaFont.glyphs[2].advanceX == 4,
      "LoadFontFromImage advances are glyph widths")
let recB = GetGlyphAtlasRec(xnaFont, 66)
check(recB.x == 5 and recB.y == 1 and recB.width == 2 and
      recB.height == 5, "LoadFontFromImage glyph rectangle")
check(approx(MeasureTextEx(xnaFont, "AB", 5, 0).x, 5, 0.01),
      "MeasureTextEx with image font")
var badFont = LoadFontFromImage(
  GenImageColor(8, 8, MAGENTA), MAGENTA, 32)
check(not IsFontValid(badFont),
      "LoadFontFromImage malformed image falls back (no window)")

createDir("build")
check(ExportFontAsCode(xnaFont, "build/test_window_input_font.h"),
      "ExportFontAsCode returns true")
let fontCode = readFile("build/test_window_input_font.h")
check("LoadFont_TestWindowInputFont" in fontCode and
      "fontRecs_TestWindowInputFont" in fontCode and
      "{ 65," in fontCode,
      "ExportFontAsCode header content")
# Roundtrip: extract the compressed bytes and decompress.
let dataStart = fontCode.find("= { ") + 4
let dataEnd = fontCode.find(" };", dataStart)
var compressed: seq[uint8]
for token in fontCode[dataStart ..< dataEnd].split(','):
  let hex = token.strip()
  if hex.len > 0:
    compressed.add uint8(parseHexInt(hex))
let atlasPixels = DecompressData(compressed)
check(atlasPixels.len == 8 * 13 * 4,
      "ExportFontAsCode atlas decompresses to full size")
check(atlasPixels.len >= 4 and atlasPixels[3] == 0,
      "ExportFontAsCode key pixels are transparent")
let aPixel = (1 * 8 + 1) * 4
check(atlasPixels.len > aPixel + 3 and
      atlasPixels[aPixel] == RED.r and atlasPixels[aPixel + 1] == RED.g and
      atlasPixels[aPixel + 3] == 255,
      "ExportFontAsCode glyph color preserved")
check(not ExportFontAsCode(Font(), "build/nope.h"),
      "ExportFontAsCode invalid font returns false")
UnloadFont(xnaFont)

# ------------------------------------------------------------------- GPU
echo "== window / input (GPU) =="
InitWindow(800, 450, "rayndl window/input test")
if not IsWindowReady():
  echo "  SKIP: no GPU/Vulkan driver on this machine; ",
       "window/input verification not run."
  echo fmt"result: {checks - failures}/{checks} checks (no GPU)"
  quit(if failures == 0: 0 else: 1)
echo "  driver SDL_GPU: ", GetGPUDriverName()

SetRandomSeed(42)
let randomA = [GetRandomValue(0, 1000000), GetRandomValue(0, 1000000)]
SetRandomSeed(42)
let randomB = [GetRandomValue(0, 1000000), GetRandomValue(0, 1000000)]
check(randomA == randomB, "SetRandomSeed deterministic sequence")

check(GetMonitorCount() >= 1, "GetMonitorCount >= 1")
let physW = GetMonitorPhysicalWidth(0)
let physH = GetMonitorPhysicalHeight(0)
check(physW > 0 and physH > 0,
      fmt"monitor physical size {physW}x{physH} mm")
let monW = GetMonitorWidth(0)
let monH = GetMonitorHeight(0)
check(monW > 0 and monH > 0 and
      abs(physW.float32 / physH.float32 -
          monW.float32 / monH.float32) < 0.02,
      "monitor physical aspect matches resolution")

SetWindowIcon(GenImageColor(16, 16, RED))
SetWindowIcons([GenImageColor(16, 16, RED),
                GenImageColor(32, 32, GREEN), Image()])
SetWindowIcon(Image())
SetWindowIcons([])
check(true, "SetWindowIcon/SetWindowIcons no crash (incl. invalid)")

discard clearClipboardData()
check(not IsImageValid(GetClipboardImage()),
      "GetClipboardImage empty clipboard")
SetClipboardText("hello clipboard")
check(GetClipboardText() == "hello clipboard", "clipboard text")
check(not IsImageValid(GetClipboardImage()),
      "GetClipboardImage text-only clipboard")

let hasPhysicalPad = IsGamepadAvailable(0)
if not hasPhysicalPad:
  check(not IsGamepadButtonDown(0, GAMEPAD_BUTTON_LEFT_TRIGGER_2) and
        IsGamepadButtonUp(0, GAMEPAD_BUTTON_LEFT_TRIGGER_2) and
        IsGamepadButtonUp(0, GAMEPAD_BUTTON_RIGHT_TRIGGER_2),
        "trigger buttons up without gamepad")
  # Axis 4 is GAMEPAD_AXIS_LEFT_TRIGGER (the name also exists in
  # the SDL bindings, so the test uses the index).
  check(approx(GetGamepadAxisMovement(0, 4), -1, 0.001),
        "trigger axis rests at -1 without gamepad")
else:
  echo "  note: physical gamepad present, skipping no-pad checks"
SetGamepadVibration(0, 0.5, 1.0, 0.25)
SetGamepadVibration(7, 2.0, -1.0, 10.0)
check(true, "SetGamepadVibration no crash without gamepad")
const XboxMapping = "030000005e0400008e02000014010000," &
  "Xbox 360 Controller,platform:Linux,a:b0,b:b1,x:b2,y:b3," &
  "leftshoulder:b4,rightshoulder:b5,back:b6,start:b7,guide:b8," &
  "leftstick:b9,rightstick:b10,leftx:a0,lefty:a1,rightx:a2," &
  "righty:a3,lefttrigger:a4,righttrigger:a5,dpup:h0.1," &
  "dpright:h0.2,dpdown:h0.4,dpleft:h0.8,"
const Ps4Mapping = "030000004c050000c405000011010000," &
  "PS4 Controller,platform:Linux,a:b0,b:b1,x:b2,y:b3," &
  "leftshoulder:b4,rightshoulder:b5,back:b6,start:b7,guide:b8," &
  "leftstick:b9,rightstick:b10,leftx:a0,lefty:a1,rightx:a2," &
  "righty:a3,lefttrigger:a4,righttrigger:a5,dpup:h0.1," &
  "dpright:h0.2,dpdown:h0.4,dpleft:h0.8,"
check(SetGamepadMappings(XboxMapping) >= 1,
      "SetGamepadMappings valid mapping")
check(SetGamepadMappings("# comment\n" & XboxMapping & "\n" &
      Ps4Mapping) == 2,
      "SetGamepadMappings multiline database")
check(SetGamepadMappings("not a mapping") == -1,
      "SetGamepadMappings invalid returns -1")
check(SetGamepadMappings("") == -1,
      "SetGamepadMappings empty returns -1")

# Image font drawing (color atlas, tint multiplies).
var gpuFont = LoadFontFromImage(makeXnaFontImage(), MAGENTA, 65)
BeginDrawing()
ClearBackground(WHITE)
DrawTextEx(gpuFont, "A", vec2(10, 10), 5, 0, WHITE)
discard LoadImageFromScreen()
EndDrawing()
var screen = GetScreenshotImage()
proc screenPixel(img: Image, x, y: int): Color =
  let sx = x * img.width div 800
  let sy = y * img.height div 450
  let i = (sy * img.width + sx) * 4
  Color(r: img.data[i], g: img.data[i + 1], b: img.data[i + 2],
        a: img.data[i + 3])
check(screen.width > 0 and screenPixel(screen, 11, 11).r > 200 and
      screenPixel(screen, 11, 11).g < 80,
      "DrawTextEx image font glyph is red")
UnloadFont(gpuFont)

# Custom frame control: SwapScreenBuffer + PollInputEvents.
BeginDrawing()
ClearBackground(GREEN)
discard LoadImageFromScreen()
SwapScreenBuffer()
PollInputEvents()
screen = GetScreenshotImage()
check(screen.width > 0 and screenPixel(screen, 400, 225).g > 150 and
      screenPixel(screen, 400, 225).r < 80,
      "SwapScreenBuffer presents the frame")
BeginDrawing()
ClearBackground(RAYWHITE)
EndDrawing()

# ------------------------------------------------------- event injection
proc pushEventOfType(kind: EventType): Event =
  result.type = kind

var dropPath1 = "/tmp/rayndl-drop-one.txt"
var dropPath2 = "/tmp/rayndl-drop-two.txt"
proc pushDrop() =
  var e = pushEventOfType(EVENT_DROP_BEGIN)
  discard pushEvent(e)
  e = pushEventOfType(EVENT_DROP_FILE)
  e.drop.data = dropPath1.cstring
  discard pushEvent(e)
  e = pushEventOfType(EVENT_DROP_FILE)
  e.drop.data = dropPath2.cstring
  discard pushEvent(e)
  e = pushEventOfType(EVENT_DROP_COMPLETE)
  discard pushEvent(e)

pushDrop()
PollInputEvents()
check(IsFileDropped(), "IsFileDropped after drop events")
var dropped = LoadDroppedFiles()
check(dropped.count == 2 and dropped.paths[0] == dropPath1 and
      dropped.paths[1] == dropPath2,
      "LoadDroppedFiles paths: " & $dropped.paths)
UnloadDroppedFiles(dropped)
check(not IsFileDropped(), "UnloadDroppedFiles clears")

proc pushKey(scancode: Scancode, down: bool) =
  var e = pushEventOfType(if down: EVENT_KEY_DOWN else: EVENT_KEY_UP)
  e.key.scancode = scancode
  e.key.down = down
  discard pushEvent(e)

proc pushMouseMotion(x, y: float32) =
  var e = pushEventOfType(EVENT_MOUSE_MOTION)
  e.motion.x = x
  e.motion.y = y
  discard pushEvent(e)

proc pushMouseButton(down: bool, x, y: float32) =
  var e = pushEventOfType(
    if down: EVENT_MOUSE_BUTTON_DOWN else: EVENT_MOUSE_BUTTON_UP)
  e.button.button = BUTTON_LEFT.uint8
  e.button.down = down
  e.button.x = x
  e.button.y = y
  discard pushEvent(e)

proc pushWheel(x, y: float32) =
  var e = pushEventOfType(EVENT_MOUSE_WHEEL)
  e.wheel.x = x
  e.wheel.y = y
  discard pushEvent(e)

proc pushFinger(kind: EventType, id: int64, x, y: float32) =
  var e = pushEventOfType(kind)
  e.tfinger.fingerID = id.FingerID
  e.tfinger.x = x
  e.tfinger.y = y
  discard pushEvent(e)

# Real mouse gestures through the poll.
pushMouseButton(true, 400, 225)
PollInputEvents()
check(IsGestureDetected(GESTURE_TAP), "mouse press is tap gesture")
PollInputEvents()
check(IsGestureDetected(GESTURE_HOLD), "mouse held is hold gesture")
pushMouseButton(false, 400, 225)
PollInputEvents()
check(GetGestureDetected() == GESTURE_NONE.ord,
      "mouse release clears gesture")

# ---------------------------------------------------- automation record
echo "== automation recording =="
while GetKeyPressed() != 0:
  discard
var recordList = LoadAutomationEventList("")
SetAutomationEventList(recordList)
SetAutomationEventBaseFrame(100)
StartAutomationEventRecording()
pushKey(SCANCODE_A, true)
pushMouseMotion(100, 120)
pushMouseButton(true, 100, 120)
pushWheel(0, 1)
pushFinger(EVENT_FINGER_DOWN, 7, 0.25, 0.5)
pushFinger(EVENT_FINGER_MOTION, 7, 0.3, 0.5)
pushFinger(EVENT_FINGER_UP, 7, 0.3, 0.5)
pushKey(SCANCODE_A, false)
pushMouseButton(false, 100, 120)
SetTargetFPS(60)
PollInputEvents()
StopAutomationEventRecording()
check(IsAutomationEventRecording() == false, "recording stopped")
proc recorded(eventType: AutomationEventType,
              p0 = int.low, p1 = int.low): bool =
  for event in recordList.events:
    if event.`type` == eventType.ord and
        (p0 == int.low or event.params[0] == p0) and
        (p1 == int.low or event.params[1] == p1):
      return true
  false
check(recorded(INPUT_KEY_DOWN, KEY_A.ord), "recorded key down")
check(recorded(INPUT_KEY_UP, KEY_A.ord), "recorded key up")
check(recorded(INPUT_MOUSE_POSITION, 100, 120),
      "recorded mouse position")
check(recorded(INPUT_MOUSE_BUTTON_DOWN, MOUSE_BUTTON_LEFT.ord),
      "recorded mouse button down")
check(recorded(INPUT_MOUSE_BUTTON_UP, MOUSE_BUTTON_LEFT.ord),
      "recorded mouse button up")
check(recorded(INPUT_MOUSE_WHEEL_MOTION, 0, 1), "recorded wheel")
check(recorded(INPUT_TOUCH_DOWN, 7), "recorded touch down")
check(recorded(INPUT_TOUCH_POSITION, 7), "recorded touch position")
check(recorded(INPUT_TOUCH_UP, 7), "recorded touch up")
check(recorded(ACTION_SETTARGETFPS, 60), "recorded SetTargetFPS")
check(recordList.events.len > 0 and
      recordList.events[0].frame >= 100,
      "recorded frames tick from base frame")
check(ExportAutomationEventList(recordList,
        "build/test_window_input.rae"),
      "ExportAutomationEventList")
var loadedList = LoadAutomationEventList(
  "build/test_window_input.rae")
check(loadedList.count == recordList.count,
      "automation list roundtrip count")
UnloadAutomationEventList(loadedList)
UnloadAutomationEventList(recordList)
SetTargetFPS(0)

# -------------------------------------------------- automation playback
echo "== automation playback =="
while GetKeyPressed() != 0:
  discard
proc play(eventType: AutomationEventType, p0 = 0, p1 = 0, p2 = 0) =
  PlayAutomationEvent(AutomationEvent(frame: 0,
    `type`: eventType.ord, params: [p0, p1, p2, 0]))

play(INPUT_KEY_DOWN, KEY_B.ord)
check(IsKeyPressed(KEY_B) and IsKeyDown(KEY_B),
      "playback key down pressed+down")
check(GetKeyPressed() == KEY_B.ord, "playback key in pressed queue")
PollInputEvents()
check(not IsKeyPressed(KEY_B) and IsKeyDown(KEY_B),
      "playback key stays down after poll")
play(INPUT_KEY_UP, KEY_B.ord)
check(IsKeyReleased(KEY_B) and IsKeyUp(KEY_B),
      "playback key up released")

play(INPUT_MOUSE_POSITION, 200, 150)
check(GetMousePosition() == vec2(200, 150),
      "playback mouse position")
play(INPUT_MOUSE_BUTTON_DOWN, MOUSE_BUTTON_LEFT.ord)
check(IsMouseButtonPressed(MOUSE_BUTTON_LEFT) and
      IsMouseButtonDown(MOUSE_BUTTON_LEFT),
      "playback mouse button down")
PollInputEvents()
check(not IsMouseButtonPressed(MOUSE_BUTTON_LEFT) and
      IsMouseButtonDown(MOUSE_BUTTON_LEFT),
      "playback mouse button stays down after poll")
play(INPUT_MOUSE_BUTTON_UP, MOUSE_BUTTON_LEFT.ord)
check(IsMouseButtonReleased(MOUSE_BUTTON_LEFT),
      "playback mouse button up")
play(INPUT_MOUSE_WHEEL_MOTION, 0, -2)
check(GetMouseWheelMove() == -2, "playback mouse wheel")
PollInputEvents()
check(GetMouseWheelMove() == 0, "wheel resets on poll")

play(INPUT_TOUCH_DOWN, 9)
play(INPUT_TOUCH_POSITION, 9, 300, 200)
check(GetTouchPointCount() == 1 and
      GetTouchPosition(0) == vec2(300, 200),
      "playback touch down+position")
play(INPUT_TOUCH_UP, 9)
check(GetTouchPointCount() == 0, "playback touch up")

play(INPUT_GAMEPAD_CONNECT, 0)
check(IsGamepadAvailable(0), "playback gamepad connect")
play(INPUT_GAMEPAD_BUTTON_DOWN, 0,
     GAMEPAD_BUTTON_LEFT_TRIGGER_2.ord)
check(IsGamepadButtonPressed(0, GAMEPAD_BUTTON_LEFT_TRIGGER_2) and
      IsGamepadButtonDown(0, GAMEPAD_BUTTON_LEFT_TRIGGER_2),
      "playback trigger button pressed+down")
check(GetGamepadButtonPressed() ==
      GAMEPAD_BUTTON_LEFT_TRIGGER_2.ord,
      "GetGamepadButtonPressed trigger")
PollInputEvents()
check(not IsGamepadButtonPressed(0,
        GAMEPAD_BUTTON_LEFT_TRIGGER_2) and
      IsGamepadButtonDown(0, GAMEPAD_BUTTON_LEFT_TRIGGER_2),
      "playback trigger stays down after poll")
play(INPUT_GAMEPAD_BUTTON_UP, 0, GAMEPAD_BUTTON_LEFT_TRIGGER_2.ord)
check(IsGamepadButtonReleased(0, GAMEPAD_BUTTON_LEFT_TRIGGER_2) and
      IsGamepadButtonUp(0, GAMEPAD_BUTTON_LEFT_TRIGGER_2),
      "playback trigger button released")
play(INPUT_GAMEPAD_AXIS_MOTION, 0, 4, 16384) # left trigger axis
check(approx(GetGamepadAxisMovement(0, 4),
             0.5, 0.01),
      "playback gamepad axis motion")
play(INPUT_GAMEPAD_DISCONNECT, 0)
if not hasPhysicalPad:
  check(not IsGamepadAvailable(0), "playback gamepad disconnect")

play(INPUT_GESTURE, GESTURE_SWIPE_RIGHT.ord)
check(IsGestureDetected(GESTURE_SWIPE_RIGHT),
      "playback gesture detected")
PollInputEvents()
check(GetGestureDetected() == GESTURE_NONE.ord,
      "playback swipe cleared on poll")

play(WINDOW_RESIZE, 640, 360)
check(GetScreenWidth() == 640 and GetScreenHeight() == 360 and
      IsWindowResized(),
      "playback window resize")
play(WINDOW_RESIZE, 800, 450)
check(GetScreenWidth() == 800, "playback window resize back")

play(ACTION_SETTARGETFPS, 5)
let slowStart = GetTime()
BeginDrawing()
ClearBackground(RAYWHITE)
EndDrawing()
check(GetTime() - slowStart >= 0.15,
      "playback SetTargetFPS(5) limits frame rate")
play(ACTION_SETTARGETFPS, 0)
let fastStart = GetTime()
BeginDrawing()
ClearBackground(RAYWHITE)
EndDrawing()
check(GetTime() - fastStart < 0.15,
      "playback SetTargetFPS(0) removes limit")

if fileExists("screenshot000.png"):
  removeFile("screenshot000.png")
play(ACTION_TAKE_SCREENSHOT)
check(fileExists("screenshot000.png"),
      "playback screenshot action writes file")
if fileExists("screenshot000.png"):
  removeFile("screenshot000.png")

# -------------------------------------------------------- event waiting
EnableEventWaiting()
pushKey(SCANCODE_C, true)
PollInputEvents() # blocks until the pushed event, then returns
check(IsKeyPressed(KEY_C), "EnableEventWaiting poll processes event")
DisableEventWaiting()
pushKey(SCANCODE_C, false)
PollInputEvents()
check(IsKeyReleased(KEY_C), "DisableEventWaiting poll processes event")

# ------------------------------------------------- clipboard image (set)
var clipboardPng = ExportImageToMemory(GenImageColor(4, 3, RED),
                                       ".png")
check(clipboardPng.len > 0, "PNG bytes for clipboard test")
proc clipboardDataCallback(userdata: pointer, mimeType: cstring,
                           size: ptr csize_t): pointer {.cdecl.} =
  size[] = clipboardPng.len.csize_t
  addr clipboardPng[0]
let mimeTypes = ["image/png".cstring]
if setClipboardData(clipboardDataCallback, nil, nil, mimeTypes):
  PollInputEvents()
  var clipImage = GetClipboardImage()
  check(IsImageValid(clipImage) and clipImage.width == 4 and
        clipImage.height == 3,
        "GetClipboardImage decodes clipboard PNG")
  if IsImageValid(clipImage):
    check(GetImageColor(clipImage, 0, 0).r > 200,
          "clipboard image pixel is red")
  UnloadImage(clipImage)
else:
  echo "  note: SDL_SetClipboardData unavailable here: ", getError()
discard clearClipboardData()

# Close playback last: it really closes.
check(not WindowShouldClose(), "window open before close playback")
play(WINDOW_CLOSE)
check(WindowShouldClose(), "playback window close")

CloseWindow()
echo fmt"result: {checks - failures}/{checks} checks passed"
quit(if failures == 0: 0 else: 1)
