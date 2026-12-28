# /*******************************************************************************************
# *
# *   raylib [core] example - Input Gestures for Web
# *
# *   Example originally created with raylib 4.6-dev, last time updated with raylib 4.6-dev
# *
# *   Example contributed by ubkp (@ubkp) and reviewed by Ramon Santamaria (@raysan5)
# *
# *   Example licensed under an unmodified zlib/libpng license, which is an OSI-certified,
# *   BSD-like license that allows static linking with closed source software
# *
# *   Copyright (c) 2023 ubkp (@ubkp)
# *
# ********************************************************************************************/
#
# Translated to Nim for rayndl (raylib API on SDL_GPU).

import rayndl
import std/math       # Required for the protractor angle graphic drawing

#if defined(PLATFORM_WEB)
#    #include <emscripten/emscripten.h> // Required for the Web/HTML5
#endif
# NOTE: rayndl's web target is WebGPU via SDL_GPU with Asyncify
# (see WEB.md), so the normal main loop runs unchanged in the
# browser; the original PLATFORM_WEB branch stays as comments.

#--------------------------------------------------------------------------------------
# Global definitions and declarations
#--------------------------------------------------------------------------------------

# Common variables definitions
#--------------------------------------------------------------------------------------
var screenWidth = 800                  # Update depending on web canvas
const screenHeight = 450
var messagePosition = vec2(160, 7)

# Last gesture variables definitions
#--------------------------------------------------------------------------------------
var lastGesture = 0
var lastGesturePosition = vec2(165, 130)

# Gesture log variables definitions and functions declarations
#--------------------------------------------------------------------------------------
const GESTURE_LOG_SIZE = 20
var gestureLog: array[GESTURE_LOG_SIZE, string] # The gesture log uses an array (as an inverted circular queue) to store the performed gestures
var gestureLogIndex = GESTURE_LOG_SIZE         # The index for the inverted circular queue (moving from last to first direction, then looping around)
var previousGesture = 0

proc GetGestureName(i: int): string =
  case i
  of 0: "None"
  of 1: "Tap"
  of 2: "Double Tap"
  of 4: "Hold"
  of 8: "Drag"
  of 16: "Swipe Right"
  of 32: "Swipe Left"
  of 64: "Swipe Up"
  of 128: "Swipe Down"
  of 256: "Pinch In"
  of 512: "Pinch Out"
  else: "Unknown"

proc GetGestureColor(i: int): Color =
  case i
  of 0: BLACK
  of 1: BLUE
  of 2: SKYBLUE
  of 4: BLACK
  of 8: LIME
  of 16: RED
  of 32: RED
  of 64: RED
  of 128: RED
  of 256: VIOLET
  of 512: ORANGE
  else: BLACK

var logMode = 1 # Log mode values: 0 shows repeated events; 1 hides repeated events; 2 shows repeated events but hide hold events; 3 hides repeated events and hide hold events

var gestureColor = color(0, 0, 0, 255)
var logButton1 = rect(53, 7, 48, 26)
var logButton2 = rect(108, 7, 36, 26)
var gestureLogPosition = vec2(10, 10)

# Protractor variables definitions
#--------------------------------------------------------------------------------------
var angleLength = 90.0'f32
var currentAngleDegrees = 0.0'f32
var finalVector = vec2(0.0'f32, 0.0'f32)
var currentAngleStr = ""
var protractorPosition = vec2(266.0'f32, 315.0'f32)

# Update
#--------------------------------------------------------------------------------------
proc Update() =
  # Handle common
  #--------------------------------------------------------------------------------------
  let currentGesture = GetGestureDetected()
  let currentDragDegrees = GetGestureDragAngle()
  let currentPitchDegrees = GetGesturePinchAngle()
  let touchCount = GetTouchPointCount()

  # Handle last gesture
  #--------------------------------------------------------------------------------------
  if (currentGesture != 0) and (currentGesture != 4) and (currentGesture != previousGesture): lastGesture = currentGesture # Filter the meaningful gestures (1, 2, 8 to 512) for the display

  # Handle gesture log
  #--------------------------------------------------------------------------------------
  if IsMouseButtonReleased(MOUSE_BUTTON_LEFT):
    if CheckCollisionPointRec(GetMousePosition(), logButton1):
      case logMode
      of 3: logMode = 2
      of 2: logMode = 3
      of 1: logMode = 0
      else: logMode = 1
    elif CheckCollisionPointRec(GetMousePosition(), logButton2):
      case logMode
      of 3: logMode = 1
      of 2: logMode = 0
      of 1: logMode = 3
      else: logMode = 2

  var fillLog = 0 # Gate variable to be used to allow or not the gesture log to be filled
  if currentGesture != 0:
    if logMode == 3: # 3 hides repeated events and hide hold events
      if ((currentGesture != 4) and (currentGesture != previousGesture)) or (currentGesture < 3): fillLog = 1
    elif logMode == 2: # 2 shows repeated events but hide hold events
      if currentGesture != 4: fillLog = 1
    elif logMode == 1: # 1 hides repeated events
      if currentGesture != previousGesture: fillLog = 1
    else:  # 0 shows repeated events
      fillLog = 1

  if fillLog != 0: # If one of the conditions from logMode was met, fill the gesture log
    previousGesture = currentGesture
    gestureColor = GetGestureColor(currentGesture)
    if gestureLogIndex <= 0: gestureLogIndex = GESTURE_LOG_SIZE
    gestureLogIndex -= 1

    # Copy the gesture respective name to the gesture log array
    gestureLog[gestureLogIndex] = GetGestureName(currentGesture)

  # Handle protractor
  #--------------------------------------------------------------------------------------
  if currentGesture > 255: # aka Pinch In and Pinch Out
    currentAngleDegrees = currentPitchDegrees
  elif currentGesture > 15: # aka Swipe Right, Swipe Left, Swipe Up and Swipe Down
    currentAngleDegrees = currentDragDegrees
  elif currentGesture > 0: # aka Tap, Doubletap, Hold and Grab
    currentAngleDegrees = 0.0'f32

  let currentAngleRadians = ((currentAngleDegrees + 90.0'f32) * PI_F / 180) # Convert the current angle to Radians
  finalVector = vec2((angleLength * sin(currentAngleRadians)) + protractorPosition.x, (angleLength * cos(currentAngleRadians)) + protractorPosition.y) # Calculate the final vector for display

  # Handle touch and mouse pointer points
  #--------------------------------------------------------------------------------------
  const MAX_TOUCH_COUNT = 32

  var touchPosition: array[MAX_TOUCH_COUNT, Vector2]
  var mousePosition = vec2(0, 0)
  if currentGesture != GESTURE_NONE.ord:
    if touchCount != 0:
      for i in 0 ..< touchCount: touchPosition[i] = GetTouchPosition(i) # Fill the touch positions
    else: mousePosition = GetMousePosition()

  # Draw
  #--------------------------------------------------------------------------------------
  BeginDrawing()

  ClearBackground(RAYWHITE)

  # Draw common
  #--------------------------------------------------------------------------------------
  DrawText("*", (messagePosition.x + 5).int, (messagePosition.y + 5).int, 10, BLACK)
  DrawText("Example optimized for Web/HTML5\non Smartphones with Touch Screen.", (messagePosition.x + 15).int, (messagePosition.y + 5).int, 10, BLACK)
  DrawText("*", (messagePosition.x + 5).int, (messagePosition.y + 35).int, 10, BLACK)
  DrawText("While running on Desktop Web Browsers,\ninspect and turn on Touch Emulation.", (messagePosition.x + 15).int, (messagePosition.y + 35).int, 10, BLACK)

  # Draw last gesture
  #--------------------------------------------------------------------------------------
  DrawText("Last gesture", (lastGesturePosition.x + 33).int, (lastGesturePosition.y - 47).int, 20, BLACK)
  DrawText("Swipe         Tap       Pinch  Touch", (lastGesturePosition.x + 17).int, (lastGesturePosition.y - 18).int, 10, BLACK)
  DrawRectangle((lastGesturePosition.x + 20).int, lastGesturePosition.y.int, 20, 20, if lastGesture == GESTURE_SWIPE_UP.ord: RED else: LIGHTGRAY)
  DrawRectangle(lastGesturePosition.x.int, (lastGesturePosition.y + 20).int, 20, 20, if lastGesture == GESTURE_SWIPE_LEFT.ord: RED else: LIGHTGRAY)
  DrawRectangle((lastGesturePosition.x + 40).int, (lastGesturePosition.y + 20).int, 20, 20, if lastGesture == GESTURE_SWIPE_RIGHT.ord: RED else: LIGHTGRAY)
  DrawRectangle((lastGesturePosition.x + 20).int, (lastGesturePosition.y + 40).int, 20, 20, if lastGesture == GESTURE_SWIPE_DOWN.ord: RED else: LIGHTGRAY)
  DrawCircle((lastGesturePosition.x + 80).int, (lastGesturePosition.y + 16).int, 10, if lastGesture == GESTURE_TAP.ord: BLUE else: LIGHTGRAY)
  DrawRing(vec2(lastGesturePosition.x + 103, lastGesturePosition.y + 16), 6.0'f32, 11.0'f32, 0.0'f32, 360.0'f32, 0, if lastGesture == GESTURE_DRAG.ord: LIME else: LIGHTGRAY)
  DrawCircle((lastGesturePosition.x + 80).int, (lastGesturePosition.y + 43).int, 10, if lastGesture == GESTURE_DOUBLETAP.ord: SKYBLUE else: LIGHTGRAY)
  DrawCircle((lastGesturePosition.x + 103).int, (lastGesturePosition.y + 43).int, 10, if lastGesture == GESTURE_DOUBLETAP.ord: SKYBLUE else: LIGHTGRAY)
  DrawTriangle(vec2(lastGesturePosition.x + 122, lastGesturePosition.y + 16), vec2(lastGesturePosition.x + 137, lastGesturePosition.y + 26), vec2(lastGesturePosition.x + 137, lastGesturePosition.y + 6), if lastGesture == GESTURE_PINCH_OUT.ord: ORANGE else: LIGHTGRAY)
  DrawTriangle(vec2(lastGesturePosition.x + 147, lastGesturePosition.y + 6), vec2(lastGesturePosition.x + 147, lastGesturePosition.y + 26), vec2(lastGesturePosition.x + 162, lastGesturePosition.y + 16), if lastGesture == GESTURE_PINCH_OUT.ord: ORANGE else: LIGHTGRAY)
  DrawTriangle(vec2(lastGesturePosition.x + 125, lastGesturePosition.y + 33), vec2(lastGesturePosition.x + 125, lastGesturePosition.y + 53), vec2(lastGesturePosition.x + 140, lastGesturePosition.y + 43), if lastGesture == GESTURE_PINCH_IN.ord: VIOLET else: LIGHTGRAY)
  DrawTriangle(vec2(lastGesturePosition.x + 144, lastGesturePosition.y + 43), vec2(lastGesturePosition.x + 159, lastGesturePosition.y + 53), vec2(lastGesturePosition.x + 159, lastGesturePosition.y + 33), if lastGesture == GESTURE_PINCH_IN.ord: VIOLET else: LIGHTGRAY)
  for i in 0 ..< 4: DrawCircle((lastGesturePosition.x + 180).int, (lastGesturePosition.y + 7 + (i * 15).float32).int, 5, if touchCount <= i: LIGHTGRAY else: gestureColor)

  # Draw gesture log
  #--------------------------------------------------------------------------------------
  DrawText("Log", gestureLogPosition.x.int, gestureLogPosition.y.int, 20, BLACK)

  # Loop in both directions to print the gesture log array in the inverted order (and looping around if the index started somewhere in the middle)
  var ii = gestureLogIndex mod GESTURE_LOG_SIZE # gestureLogIndex starts at GESTURE_LOG_SIZE
  for i in 0 ..< GESTURE_LOG_SIZE:
    DrawText(gestureLog[ii], gestureLogPosition.x.int, (gestureLogPosition.y + 410 - (i * 20).float32).int, 20, if i == 0: gestureColor else: LIGHTGRAY)
    ii = (ii + 1) mod GESTURE_LOG_SIZE
  var logButton1Color, logButton2Color: Color
  case logMode
  of 3: logButton1Color = MAROON; logButton2Color = MAROON
  of 2: logButton1Color = GRAY; logButton2Color = MAROON
  of 1: logButton1Color = MAROON; logButton2Color = GRAY
  else: logButton1Color = GRAY; logButton2Color = GRAY
  DrawRectangleRec(logButton1, logButton1Color)
  DrawText("Hide", (logButton1.x + 7).int, (logButton1.y + 3).int, 10, WHITE)
  DrawText("Repeat", (logButton1.x + 7).int, (logButton1.y + 13).int, 10, WHITE)
  DrawRectangleRec(logButton2, logButton2Color)
  DrawText("Hide", (logButton1.x + 62).int, (logButton1.y + 3).int, 10, WHITE)
  DrawText("Hold", (logButton1.x + 62).int, (logButton1.y + 13).int, 10, WHITE)

  # Draw protractor
  #--------------------------------------------------------------------------------------
  DrawText("Angle", (protractorPosition.x + 55).int, (protractorPosition.y + 76).int, 10, BLACK)
  let angleString = TextFormat("%f", currentAngleDegrees)
  let angleStringDot = TextFindIndex(angleString, ".")
  let angleStringTrim = TextSubtext(angleString, 0, angleStringDot + 3)
  DrawText(angleStringTrim, (protractorPosition.x + 55).int, (protractorPosition.y + 92).int, 20, gestureColor)
  DrawCircle(protractorPosition.x.int, protractorPosition.y.int, 80.0'f32, WHITE)
  DrawLineEx(vec2(protractorPosition.x - 90, protractorPosition.y), vec2(protractorPosition.x + 90, protractorPosition.y), 3.0'f32, LIGHTGRAY)
  DrawLineEx(vec2(protractorPosition.x, protractorPosition.y - 90), vec2(protractorPosition.x, protractorPosition.y + 90), 3.0'f32, LIGHTGRAY)
  DrawLineEx(vec2(protractorPosition.x - 80, protractorPosition.y - 45), vec2(protractorPosition.x + 80, protractorPosition.y + 45), 3.0'f32, GREEN)
  DrawLineEx(vec2(protractorPosition.x - 80, protractorPosition.y + 45), vec2(protractorPosition.x + 80, protractorPosition.y - 45), 3.0'f32, GREEN)
  DrawText("0", (protractorPosition.x + 96).int, (protractorPosition.y - 9).int, 20, BLACK)
  DrawText("30", (protractorPosition.x + 74).int, (protractorPosition.y - 68).int, 20, BLACK)
  DrawText("90", (protractorPosition.x - 11).int, (protractorPosition.y - 110).int, 20, BLACK)
  DrawText("150", (protractorPosition.x - 100).int, (protractorPosition.y - 68).int, 20, BLACK)
  DrawText("180", (protractorPosition.x - 124).int, (protractorPosition.y - 9).int, 20, BLACK)
  DrawText("210", (protractorPosition.x - 100).int, (protractorPosition.y + 50).int, 20, BLACK)
  DrawText("270", (protractorPosition.x - 18).int, (protractorPosition.y + 92).int, 20, BLACK)
  DrawText("330", (protractorPosition.x + 72).int, (protractorPosition.y + 50).int, 20, BLACK)
  if currentAngleDegrees != 0.0'f32: DrawLineEx(protractorPosition, finalVector, 3.0'f32, gestureColor)

  # Draw touch and mouse pointer points
  #--------------------------------------------------------------------------------------
  if currentGesture != GESTURE_NONE.ord:
    if touchCount != 0:
      for i in 0 ..< touchCount:
        DrawCircleV(touchPosition[i], 50.0'f32, Fade(gestureColor, 0.5'f32))
        DrawCircleV(touchPosition[i], 5.0'f32, gestureColor)

      if touchCount == 2: DrawLineEx(touchPosition[0], touchPosition[1], if currentGesture == 512: 8.0'f32 else: 12.0'f32, gestureColor)
    else:
      DrawCircleV(mousePosition, 35.0'f32, Fade(gestureColor, 0.5'f32))
      DrawCircleV(mousePosition, 5.0'f32, gestureColor)

  EndDrawing()
  #--------------------------------------------------------------------------------------

#------------------------------------------------------------------------------------
# Program main entry point
#------------------------------------------------------------------------------------
proc run() =
  # Initialization
  #--------------------------------------------------------------------------------------
  InitWindow(screenWidth, screenHeight, "raylib [core] example - input gestures web")
  #--------------------------------------------------------------------------------------

  # Main game loop
  #--------------------------------------------------------------------------------------
  #if defined(PLATFORM_WEB)
  #    emscripten_set_main_loop(Update, 0, 1);
  #else
  SetTargetFPS(60)
  while not WindowShouldClose(): Update() # Detect window close button or ESC key
  #endif
  #--------------------------------------------------------------------------------------

  # De-Initialization
  #--------------------------------------------------------------------------------------
  CloseWindow() # Close window and OpenGL context
  #--------------------------------------------------------------------------------------

rayndlMain: run()
