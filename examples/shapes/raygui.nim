#[*******************************************************************************************
*
*   raygui v4.5-dev - A simple and easy-to-use immediate-mode gui library
*
*   NOTE: This is a minimal Nim port of only the raygui controls used by the
*   raylib [shapes] examples translated in this folder (GuiLabel, GuiCheckBox,
*   GuiSliderBar, GuiDropdownBox, GuiLock/GuiUnlock), following the original
*   raygui.h behaviour and default style colours. It is NOT the full raygui.
*
*   raygui is licensed under an unmodified zlib/libpng license, which is an
*   OSI-certified, BSD-like license that allows static linking with closed
*   source software.
*
*   Copyright (c) 2014-2024 Ramon Santamaria (@raysan5)
*
********************************************************************************************]#

import rayndl
import std/strutils

# Default raygui style colours (STATE_NORMAL / FOCUSED / PRESSED)
const
  borderNormal = color(0x83, 0x83, 0x83, 0xff)
  baseNormal = color(0xc9, 0xc9, 0xc9, 0xff)
  textNormal = color(0x68, 0x68, 0x68, 0xff)
  borderFocused = color(0x5b, 0xb2, 0xd9, 0xff)
  baseFocused = color(0xc9, 0xef, 0xfe, 0xff)
  textFocused = color(0x6c, 0x9b, 0xbc, 0xff)
  borderPressed = color(0x04, 0x92, 0xc7, 0xff)
  basePressed = color(0x97, 0xe8, 0xff, 0xff)
  textPressed = color(0x36, 0x8f, 0xbd, 0xff)
  textSize = 10

var guiLocked = false

proc GuiLock*() = guiLocked = true      # Lock gui controls (global state)
proc GuiUnlock*() = guiLocked = false   # Unlock gui controls (global state)

proc drawControl(bounds: Rectangle, focused, pressed: bool) =
  let base = if pressed: basePressed elif focused: baseFocused else: baseNormal
  let border = if pressed: borderPressed elif focused: borderFocused else: borderNormal
  DrawRectangleRec(bounds, base)
  DrawRectangleLinesEx(bounds, 1, border)

proc GuiLabel*(bounds: Rectangle, text: string): int {.discardable.} =
  # Label control
  DrawText(text, bounds.x.int, (bounds.y + bounds.height / 2 - textSize.float32 / 2).int,
           textSize, textNormal)
  0

proc GuiCheckBox*(bounds: Rectangle, text: string, checked: var bool): int {.discardable.} =
  # Check Box control, returns true when active
  let mousePoint = GetMousePosition()
  let focused = not guiLocked and CheckCollisionPointRec(mousePoint, bounds)
  if focused and IsMouseButtonPressed(MOUSE_BUTTON_LEFT): checked = not checked
  drawControl(bounds, focused, false)
  if checked:
    # CHECK_PADDING in the original style is scaled down for small boxes
    let pad = min(4.0'f32, bounds.width / 4)
    DrawRectangleRec(rect(bounds.x + pad, bounds.y + pad,
                          bounds.width - 2 * pad, bounds.height - 2 * pad),
                     textNormal)
  DrawText(text, (bounds.x + bounds.width + 8).int,
           (bounds.y + bounds.height / 2 - textSize.float32 / 2).int,
           textSize, if focused: textFocused else: textNormal)
  if checked: 1 else: 0

proc GuiSliderBar*(bounds: Rectangle, textLeft, textRight: string,
                   value: var float32, minValue, maxValue: float32): int {.discardable.} =
  # Slider Bar control
  let mousePoint = GetMousePosition()
  let focused = not guiLocked and CheckCollisionPointRec(mousePoint, bounds)
  var pressed = false
  if focused and IsMouseButtonDown(MOUSE_BUTTON_LEFT):
    pressed = true
    let ratio = clamp((mousePoint.x - bounds.x) / bounds.width, 0.0'f32, 1.0'f32)
    value = minValue + ratio * (maxValue - minValue)
  drawControl(bounds, focused, pressed)
  # Filled portion up to the current value
  if maxValue > minValue:
    let ratio = clamp((value - minValue) / (maxValue - minValue), 0.0'f32, 1.0'f32)
    DrawRectangleRec(rect(bounds.x + 1, bounds.y + 1,
                          (bounds.width - 2) * ratio, bounds.height - 2),
                     if pressed: borderPressed elif focused: borderFocused else: borderNormal)
  if textLeft.len > 0:
    DrawText(textLeft, (bounds.x - MeasureText(textLeft, textSize).float32 - 8).int,
             (bounds.y + bounds.height / 2 - textSize.float32 / 2).int,
             textSize, textNormal)
  if textRight.len > 0:
    DrawText(textRight, (bounds.x + bounds.width + 8).int,
             (bounds.y + bounds.height / 2 - textSize.float32 / 2).int,
             textSize, textNormal)
  if pressed: 1 else: 0

proc GuiDropdownBox*(bounds: Rectangle, text: string, active: var int,
                     editMode: bool): int {.discardable.} =
  # Dropdown Box control, returns true when clicked (open/close or item picked)
  let items = text.split(';')
  let mousePoint = GetMousePosition()
  result = 0
  if not editMode:
    let focused = not guiLocked and CheckCollisionPointRec(mousePoint, bounds)
    drawControl(bounds, focused, false)
    if active >= 0 and active < items.len:
      DrawText(items[active], (bounds.x + 8).int,
               (bounds.y + bounds.height / 2 - textSize.float32 / 2).int,
               textSize, if focused: textFocused else: textNormal)
    # Arrow down at the right side
    let ax = bounds.x + bounds.width - 16
    let ay = bounds.y + bounds.height / 2 - 3
    DrawTriangle(vec2(ax, ay), vec2(ax + 8, ay), vec2(ax + 4, ay + 6), textNormal)
    if focused and IsMouseButtonPressed(MOUSE_BUTTON_LEFT): result = 1
  else:
    # Open state: list all items below the control
    for i, item in items:
      let itemBounds = rect(bounds.x, bounds.y + (i.float32 + 1) * (bounds.height + 2),
                            bounds.width, bounds.height)
      let focused = not guiLocked and CheckCollisionPointRec(mousePoint, itemBounds)
      drawControl(itemBounds, focused or i == active, false)
      DrawText(item, (itemBounds.x + 8).int,
               (itemBounds.y + itemBounds.height / 2 - textSize.float32 / 2).int,
               textSize, if focused: textFocused else: textNormal)
      if focused and IsMouseButtonPressed(MOUSE_BUTTON_LEFT):
        active = i
        result = 1
    # Header row showing the active item
    drawControl(bounds, false, false)
    if active >= 0 and active < items.len:
      DrawText(items[active], (bounds.x + 8).int,
               (bounds.y + bounds.height / 2 - textSize.float32 / 2).int,
               textSize, textNormal)
    let ax = bounds.x + bounds.width - 16
    let ay = bounds.y + bounds.height / 2 + 3
    DrawTriangle(vec2(ax, ay), vec2(ax + 8, ay), vec2(ax + 4, ay - 6), textNormal)
    if not guiLocked and CheckCollisionPointRec(mousePoint, bounds) and
       IsMouseButtonPressed(MOUSE_BUTTON_LEFT):
      result = 1
