## gestures.nim — touch/mouse gesture detection with the raylib API
## (module: rgestures). This is a faithful port of raylib 5.5's
## rgestures.h state machine, including its thresholds and quirks:
##
## * Positions fed to the machine are normalized to the screen size
##   (0..1 on each axis), as in raylib's platform layers, so drag and
##   pinch vectors are in normalized units, not pixels.
## * A touch/mouse press is reported as GESTURE_TAP (or
##   GESTURE_DOUBLETAP) for one frame; on the next frame update it
##   becomes GESTURE_HOLD while the point stays down. Moving after
##   holding for more than 0.3 s turns it into GESTURE_DRAG.
## * A fast release (drag intensity above 0.2 normalized units per
##   second) that is not already a drag becomes a swipe in one of
##   four directions; swipes are cleared on the next frame update.
## * Two points down start as GESTURE_HOLD; moving either point at
##   least 0.005 normalized units from where it went down reports
##   GESTURE_PINCH_IN / GESTURE_PINCH_OUT depending on whether the
##   points got closer or farther apart. (Like rgestures.h, the
##   comparison is always against the down positions, not the
##   previous frame.)
##
## The event loop (input.nim) feeds mouse button/motion events as a
## single touch point and real touches as one or two points, and
## calls `updateGestures` once per poll, before processing new
## events, mirroring raylib's PollInputEvents.
##
## `simulateGestureEventForTest`, `simulateGestureUpdateForTest` and
## `resetGesturesForTest` are rayndl extras (not in raylib) that let
## tests drive the machine with synthetic points and a synthetic
## clock, without a window.

import std/[math, monotimes]
import ./types

type Gesture* = enum
  ## Gesture flags (raylib.h Gesture). Provided as bit-wise flags to
  ## enable only desired gestures with SetGesturesEnabled.
  GESTURE_NONE = 0
  GESTURE_TAP = 1
  GESTURE_DOUBLETAP = 2
  GESTURE_HOLD = 4
  GESTURE_DRAG = 8
  GESTURE_SWIPE_RIGHT = 16
  GESTURE_SWIPE_LEFT = 32
  GESTURE_SWIPE_UP = 64
  GESTURE_SWIPE_DOWN = 128
  GESTURE_PINCH_IN = 256
  GESTURE_PINCH_OUT = 512

type TouchAction* = enum
  ## Internal touch actions fed to the gesture machine (rgestures.h
  ## TouchAction). Not part of the raylib public API.
  TOUCH_ACTION_UP = 0
  TOUCH_ACTION_DOWN = 1
  TOUCH_ACTION_MOVE = 2
  TOUCH_ACTION_CANCEL = 3

const
  ForceToSwipe = 0.2'f32      ## normalized units per second
  DragTimeout = 0.3           ## seconds of hold before drag
  MinimumPinch = 0.005'f32    ## normalized units
  TapTimeout = 0.3            ## seconds between taps for doubletap
  DoubleTapRange = 0.03'f32   ## normalized units

type GesturesData = object
  current: int                ## current detected gesture (Gesture)
  enabledFlags: int
  pointCount: int
  eventTime: float64
  upPosition: Vector2
  downPositionA: Vector2
  downPositionB: Vector2
  downDragPosition: Vector2
  moveDownPositionA: Vector2
  moveDownPositionB: Vector2
  previousPositionA: Vector2
  previousPositionB: Vector2
  tapCounter: int
  holdResetRequired: bool
  holdStartTime: float64
  dragVector: Vector2
  dragAngle: float32
  dragDistance: float32
  dragIntensity: float32
  swipeStartTime: float64
  pinchVector: Vector2
  pinchAngle: float32
  pinchDistance: float32

var gestures = GesturesData(enabledFlags: 0b0000001111111111)
  ## All gestures enabled by default, as in rgestures.h.

var gestureClockOverride = -1.0
  ## >= 0 while a test drives the machine with a synthetic clock.

proc gestureTime(): float64 =
  if gestureClockOverride >= 0:
    gestureClockOverride
  else:
    getMonoTime().ticks.float64 / 1.0e9

proc vectorAngle(v1, v2: Vector2): float32 =
  ## Angle of v1->v2 against the x-axis, degrees in [0, 360).
  result = arctan2(v2.y - v1.y, v2.x - v1.x) * RAD2DEG
  if result < 0: result += 360

proc vectorDistance(v1, v2: Vector2): float32 =
  let dx = v2.x - v1.x
  let dy = v2.y - v1.y
  sqrt(dx * dx + dy * dy)

# ------------------------------------------------------------- public API
proc SetGesturesEnabled*(flags: uint32) =
  ## Enable a set of gestures using flags (Gesture values combined
  ## with `or`). Disabled gestures are still tracked internally but
  ## are not reported by IsGestureDetected/GetGestureDetected.
  gestures.enabledFlags = flags.int
proc SetGesturesEnabled*(flags: int) =
  SetGesturesEnabled(flags.uint32)
proc SetGesturesEnabled*(gesture: Gesture) =
  SetGesturesEnabled(gesture.ord.uint32)

proc IsGestureDetected*(gesture: uint32): bool =
  ## Check if a gesture has been detected.
  (gestures.enabledFlags and gestures.current) == gesture.int
proc IsGestureDetected*(gesture: int): bool =
  IsGestureDetected(gesture.uint32)
proc IsGestureDetected*(gesture: Gesture): bool =
  IsGestureDetected(gesture.ord.uint32)

proc GetGestureDetected*(): int =
  ## Get latest detected gesture (a Gesture value, GESTURE_NONE if
  ## none or if the current gesture is disabled).
  gestures.enabledFlags and gestures.current

proc GetGestureHoldDuration*(): float32 =
  ## Get gesture hold time in seconds (0 unless currently holding).
  if gestures.current == GESTURE_HOLD.ord:
    float32(gestureTime() - gestures.holdStartTime)
  else:
    0

proc GetGestureDragVector*(): Vector2 =
  ## Get gesture drag vector (normalized units, from the drag start
  ## point to the current point).
  gestures.dragVector

proc GetGestureDragAngle*(): float32 =
  ## Get gesture drag angle in degrees (horizontal-right is 0,
  ## counterclockwise). Calculated on release (swipe detection).
  gestures.dragAngle

proc GetGesturePinchVector*(): Vector2 =
  ## Get gesture pinch delta (normalized vector between the two
  ## pinch points).
  gestures.pinchVector

proc GetGesturePinchAngle*(): float32 =
  ## Get gesture pinch angle in degrees (horizontal-right is 0,
  ## counterclockwise).
  gestures.pinchAngle

# --------------------------------------------------------- state machine
proc processGestureEvent*(action: TouchAction,
                          positions: openArray[Vector2]) =
  ## Internal: feed one touch/mouse event into the machine.
  ## `positions` holds the current point positions normalized to
  ## the screen size; its length is the point count.
  gestures.pointCount = positions.len

  if gestures.pointCount == 1:
    if action == TOUCH_ACTION_DOWN:
      inc gestures.tapCounter
      # Detect GESTURE_DOUBLETAP
      if gestures.current == GESTURE_NONE.ord and
          gestures.tapCounter >= 2 and
          (gestureTime() - gestures.eventTime) < TapTimeout and
          vectorDistance(gestures.downPositionA, positions[0]) <
            DoubleTapRange:
        gestures.current = GESTURE_DOUBLETAP.ord
        gestures.tapCounter = 0
      else: # Detect GESTURE_TAP
        gestures.tapCounter = 1
        gestures.current = GESTURE_TAP.ord
      gestures.downPositionA = positions[0]
      gestures.downDragPosition = positions[0]
      gestures.upPosition = gestures.downPositionA
      gestures.eventTime = gestureTime()
      gestures.swipeStartTime = gestureTime()
      gestures.dragVector = vec2(0, 0)
    elif action == TOUCH_ACTION_UP or action == TOUCH_ACTION_CANCEL:
      # A swipe can happen while the current gesture is drag, but
      # also hold, so set upPosition for both cases.
      if gestures.current == GESTURE_DRAG.ord or
          gestures.current == GESTURE_HOLD.ord:
        gestures.upPosition = positions[0]
      gestures.dragDistance = vectorDistance(gestures.downPositionA,
                                             gestures.upPosition)
      let elapsed = gestureTime() - gestures.swipeStartTime
      gestures.dragIntensity =
        if elapsed > 0: gestures.dragDistance / elapsed.float32
        elif gestures.dragDistance > 0: Inf.float32
        else: 0
      # Detect GESTURE_SWIPE (not while already dragging)
      if gestures.dragIntensity > ForceToSwipe and
          gestures.current != GESTURE_DRAG.ord:
        # NOTE: angle is inverted in Y (screen coordinates)
        gestures.dragAngle = 360.0'f32 -
          vectorAngle(gestures.downPositionA, gestures.upPosition)
        if gestures.dragAngle < 30 or gestures.dragAngle > 330:
          gestures.current = GESTURE_SWIPE_RIGHT.ord
        elif gestures.dragAngle >= 30 and gestures.dragAngle <= 150:
          gestures.current = GESTURE_SWIPE_UP.ord
        elif gestures.dragAngle > 150 and gestures.dragAngle < 210:
          gestures.current = GESTURE_SWIPE_LEFT.ord
        elif gestures.dragAngle >= 210 and gestures.dragAngle <= 330:
          gestures.current = GESTURE_SWIPE_DOWN.ord
        else:
          gestures.current = GESTURE_NONE.ord
      else:
        gestures.dragDistance = 0
        gestures.dragIntensity = 0
        gestures.dragAngle = 0
        gestures.current = GESTURE_NONE.ord
      gestures.downDragPosition = vec2(0, 0)
      gestures.pointCount = 0
    elif action == TOUCH_ACTION_MOVE:
      gestures.moveDownPositionA = positions[0]
      if gestures.current == GESTURE_HOLD.ord:
        if gestures.holdResetRequired:
          gestures.downPositionA = positions[0]
        gestures.holdResetRequired = false
        # Detect GESTURE_DRAG
        if (gestureTime() - gestures.eventTime) > DragTimeout:
          gestures.eventTime = gestureTime()
          gestures.current = GESTURE_DRAG.ord
      gestures.dragVector = vec2(
        gestures.moveDownPositionA.x - gestures.downDragPosition.x,
        gestures.moveDownPositionA.y - gestures.downDragPosition.y)

  elif gestures.pointCount == 2:
    if action == TOUCH_ACTION_DOWN:
      gestures.downPositionA = positions[0]
      gestures.downPositionB = positions[1]
      gestures.previousPositionA = gestures.downPositionA
      gestures.previousPositionB = gestures.downPositionB
      gestures.moveDownPositionA = positions[0]
      gestures.moveDownPositionB = positions[1]
      gestures.pinchVector = vec2(
        gestures.downPositionB.x - gestures.downPositionA.x,
        gestures.downPositionB.y - gestures.downPositionA.y)
      gestures.current = GESTURE_HOLD.ord
      gestures.holdStartTime = gestureTime()
    elif action == TOUCH_ACTION_MOVE:
      gestures.pinchDistance = vectorDistance(
        gestures.moveDownPositionA, gestures.moveDownPositionB)
      gestures.moveDownPositionA = positions[0]
      gestures.moveDownPositionB = positions[1]
      gestures.pinchVector = vec2(
        gestures.moveDownPositionB.x - gestures.moveDownPositionA.x,
        gestures.moveDownPositionB.y - gestures.moveDownPositionA.y)
      if vectorDistance(gestures.previousPositionA,
                        gestures.moveDownPositionA) >= MinimumPinch or
          vectorDistance(gestures.previousPositionB,
                         gestures.moveDownPositionB) >= MinimumPinch:
        if vectorDistance(gestures.previousPositionA,
                          gestures.previousPositionB) >
            vectorDistance(gestures.moveDownPositionA,
                           gestures.moveDownPositionB):
          gestures.current = GESTURE_PINCH_IN.ord
        else:
          gestures.current = GESTURE_PINCH_OUT.ord
      else:
        gestures.current = GESTURE_HOLD.ord
        gestures.holdStartTime = gestureTime()
      # NOTE: angle is inverted in Y (screen coordinates)
      gestures.pinchAngle = 360.0'f32 - vectorAngle(
        gestures.moveDownPositionA, gestures.moveDownPositionB)
    elif action == TOUCH_ACTION_UP or action == TOUCH_ACTION_CANCEL:
      gestures.pinchDistance = 0
      gestures.pinchAngle = 0
      gestures.pinchVector = vec2(0, 0)
      gestures.pointCount = 0
      gestures.current = GESTURE_NONE.ord
  # More than two points: not processed, as in rgestures.h.

proc updateGestures*() =
  ## Internal: per-frame gesture update (called by the event loop
  ## before polling new events, as raylib's PollInputEvents does).
  # Detect GESTURE_HOLD: a tap still down next frame is a hold.
  if (gestures.current == GESTURE_TAP.ord or
      gestures.current == GESTURE_DOUBLETAP.ord) and
      gestures.pointCount < 2:
    gestures.current = GESTURE_HOLD.ord
    gestures.holdStartTime = gestureTime()
  # Swipes last one frame.
  if gestures.current in [GESTURE_SWIPE_RIGHT.ord,
                          GESTURE_SWIPE_LEFT.ord,
                          GESTURE_SWIPE_UP.ord,
                          GESTURE_SWIPE_DOWN.ord]:
    gestures.current = GESTURE_NONE.ord

proc setGestureCurrent*(gesture: int) =
  ## Internal: set the current gesture directly (automation event
  ## playback, INPUT_GESTURE).
  gestures.current = gesture
  if gesture == GESTURE_HOLD.ord:
    gestures.holdStartTime = gestureTime()

proc currentGesture*(): int =
  ## Internal: current gesture before the enabled-flags filter
  ## (automation event recording).
  gestures.current

# ------------------------------------------------------------ test hooks
proc simulateGestureEventForTest*(action: TouchAction,
                                  positions: openArray[Vector2],
                                  now: float64) =
  ## rayndl extra (not in raylib): drive the gesture machine with a
  ## synthetic event at synthetic time `now` (seconds). Positions
  ## are normalized to the screen size, as the event loop feeds
  ## them. Pair with simulateGestureUpdateForTest to advance frames
  ## and resetGesturesForTest to restore the real clock/state.
  gestureClockOverride = now
  processGestureEvent(action, positions)

proc simulateGestureUpdateForTest*(now: float64) =
  ## rayndl extra (not in raylib): run the per-frame gesture update
  ## at synthetic time `now` (seconds).
  gestureClockOverride = now
  updateGestures()

proc resetGesturesForTest*() =
  ## rayndl extra (not in raylib): reset the gesture machine to its
  ## initial state (all gestures enabled) and restore the real
  ## clock.
  gestures = GesturesData(enabledFlags: 0b0000001111111111)
  gestureClockOverride = -1.0
