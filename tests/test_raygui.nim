## test_raygui — raygui module (style, state, icons, .rgs/.rgi
## loading, controls with simulated input, pixel checks).
## Run headless like test_rayndl (Xvfb + SwiftShader Vulkan):
##   nim c -r tests/test_raygui.nim
## The API checks run without a GPU; the visual/input checks
## print SKIP when there is no GPU/Vulkan driver. Simulated
## input goes through PlayAutomationEvent, so controls observe
## real mouse/keyboard state.

import std/[math, os, strformat]
import rayndl

var failures = 0
var checks = 0
proc check(cond: bool, name: string) =
  inc checks
  if cond:
    echo "  ok: ", name
  else:
    inc failures
    echo "  FAILED: ", name

proc near(a, b: float32, eps: float32 = 0.01): bool =
  abs(a - b) <= eps

echo "== API (no GPU) =="
check(RAYGUI_VERSION == "4.5-dev" and RAYGUI_VERSION_MAJOR == 4 and
      RAYGUI_VERSION_MINOR == 5, "raygui version 4.5-dev")
check(ICON_NONE.ord == 0 and ICON_FILE_SAVE.ord == 6 and
      ICON_OK_TICK.ord == 112 and ICON_255.ord == 255,
      "icon enum ordinals")
check(STATE_DISABLED.ord == 3 and STATUSBAR.ord == 15 and
      TEXT_WRAP_MODE.ord == 22 and HUEBAR_SELECTOR_OVERFLOW.ord == 20,
      "enum ordinals")

# Default style (lazily loaded on first access).
check(GuiGetStyle(DEFAULT, TEXT_SIZE) == 10, "default TEXT_SIZE 10")
check(GuiGetStyle(DEFAULT, TEXT_SPACING) == 1, "default TEXT_SPACING 1")
check(GuiGetStyle(DEFAULT, BORDER_COLOR_NORMAL) == 0x838383ff,
      "default BORDER_COLOR_NORMAL")
check(GuiGetStyle(DEFAULT, BASE_COLOR_PRESSED) == 0x97e8ffff,
      "default BASE_COLOR_PRESSED")
check(GuiGetStyle(DEFAULT, BACKGROUND_COLOR) == 0xf5f5f5ff,
      "default BACKGROUND_COLOR")
check(GuiGetStyle(BUTTON, BORDER_WIDTH) == 2, "BUTTON border width 2")
check(GuiGetStyle(LABEL, TEXT_ALIGNMENT) == TEXT_ALIGN_LEFT.ord,
      "LABEL alignment left")
check(GuiGetStyle(CHECKBOX, TEXT_ALIGNMENT) == TEXT_ALIGN_RIGHT.ord,
      "CHECKBOX alignment right")
check(GuiGetStyle(LISTVIEW, LIST_ITEMS_HEIGHT) == 28,
      "LISTVIEW items height 28")
check(GuiGetStyle(COLORPICKER, HUEBAR_WIDTH) == 16,
      "COLORPICKER huebar width 16")
check(GuiGetStyle(SCROLLBAR, SCROLL_SPEED) == 12,
      "SCROLLBAR scroll speed 12")

# Style set/get + DEFAULT propagation to all controls.
GuiSetStyle(DEFAULT, TEXT_PADDING, 7)
check(GuiGetStyle(BUTTON, TEXT_PADDING) == 7 and
      GuiGetStyle(SLIDER, TEXT_PADDING) == 7,
      "DEFAULT base property propagates")
GuiSetStyle(BUTTON, TEXT_PADDING, 3)
check(GuiGetStyle(BUTTON, TEXT_PADDING) == 3 and
      GuiGetStyle(DEFAULT, TEXT_PADDING) == 7,
      "per-control property overrides")
GuiSetStyle(0, 16, 12) # int form: DEFAULT, TEXT_SIZE
check(GuiGetStyle(DEFAULT, TEXT_SIZE) == 12, "int form set/get")
GuiLoadStyleDefault()
check(GuiGetStyle(DEFAULT, TEXT_SIZE) == 10 and
      GuiGetStyle(BUTTON, TEXT_PADDING) == 0 and
      GuiGetStyle(SLIDER, TEXT_PADDING) == 4,
      "GuiLoadStyleDefault restores defaults")

# Global state: enable/disable/lock/alpha.
check(GuiGetState() == STATE_NORMAL, "state starts NORMAL")
GuiDisable()
check(GuiGetState() == STATE_DISABLED, "GuiDisable")
GuiEnable()
check(GuiGetState() == STATE_NORMAL, "GuiEnable")
GuiSetState(STATE_FOCUSED)
GuiDisable() # no-op unless NORMAL, as in the original
check(GuiGetState() == STATE_FOCUSED, "GuiDisable no-op when FOCUSED")
GuiSetState(0)
check(GuiGetState() == STATE_NORMAL, "GuiSetState(int)")
check(not GuiIsLocked(), "not locked at start")
GuiLock()
check(GuiIsLocked(), "GuiLock/GuiIsLocked")
GuiUnlock()
check(not GuiIsLocked(), "GuiUnlock")
GuiSetAlpha(2.0)  # clamped, no getter in the original API
GuiSetAlpha(1.0)
GuiEnableTooltip()
GuiSetTooltip("tip")
GuiDisableTooltip()

# Font before InitWindow: empty default, empty set is a no-op.
check(GuiGetFont().glyphCount == 0, "no font before InitWindow")
GuiSetFont(Font())
check(GuiGetFont().glyphCount == 0, "GuiSetFont(empty) is a no-op")

# Icons.
check(GuiIconText(ICON_FILE_SAVE, "Save") == "#006#Save",
      "GuiIconText with text")
check(GuiIconText(ICON_CROSS_SMALL) == "#128#", "GuiIconText icon only")
check(GuiIconText(5, "") == "#005#", "GuiIconText int form")
let icons = GuiGetIcons()
check(icons != nil, "GuiGetIcons pointer")
var noneEmpty = true
for i in 0 ..< RAYGUI_ICON_DATA_ELEMENTS:
  if icons[ICON_NONE.ord * RAYGUI_ICON_DATA_ELEMENTS + i] != 0:
    noneEmpty = false
check(noneEmpty, "ICON_NONE data is empty")
var tickSet = false
for i in 0 ..< RAYGUI_ICON_DATA_ELEMENTS:
  if icons[ICON_OK_TICK.ord * RAYGUI_ICON_DATA_ELEMENTS + i] != 0:
    tickSet = true
check(tickSet, "ICON_OK_TICK data is embedded")
GuiSetIconScale(2)
GuiSetIconScale(1)
GuiSetIconScale(0) # ignored, as in the original

# .rgs text style loading.
createDir("build")
writeFile("build/test_raygui_style.rgs",
          "# raygui style\n" &
          "p 0 16 14 TEXT_SIZE\n" &
          "p 2 12 5 BORDER_WIDTH\n" &
          "p 0 2 0x11223344 TEXT_COLOR_NORMAL\n")
GuiLoadStyle("build/test_raygui_style.rgs")
check(GuiGetStyle(DEFAULT, TEXT_SIZE) == 14, ".rgs text TEXT_SIZE")
check(GuiGetStyle(BUTTON, BORDER_WIDTH) == 5, ".rgs text BUTTON border")
check(GuiGetStyle(LABEL, TEXT_COLOR_NORMAL) == 0x11223344,
      ".rgs text color propagates")
GuiLoadStyleDefault()
check(GuiGetStyle(DEFAULT, TEXT_SIZE) == 10, "style restored after .rgs")

# .rgs binary style loading (no embedded font).
proc put16(s: var string, v: int) =
  s.add char(v and 0xff); s.add char((v shr 8) and 0xff)
proc put32(s: var string, v: int64) =
  for i in 0 ..< 4: s.add char((v shr (8 * i)) and 0xff)
var rgs = "rGS "
rgs.put16(400); rgs.put16(0)      # version, reserved
rgs.put32(2)                      # property count
rgs.put16(0); rgs.put16(16); rgs.put32(18)       # DEFAULT TEXT_SIZE
rgs.put16(12); rgs.put16(16); rgs.put32(33)      # LISTVIEW height
rgs.put32(0)                      # no font data
writeFile("build/test_raygui_style_bin.rgs", rgs)
GuiLoadStyle("build/test_raygui_style_bin.rgs")
check(GuiGetStyle(DEFAULT, TEXT_SIZE) == 18, ".rgs binary TEXT_SIZE")
check(GuiGetStyle(LISTVIEW, LIST_ITEMS_HEIGHT) == 33,
      ".rgs binary LISTVIEW height")
GuiLoadStyleDefault()
GuiLoadStyle("build/does_not_exist.rgs") # must not crash
check(GuiGetStyle(DEFAULT, TEXT_SIZE) == 10, "missing .rgs is a no-op")

# .rgi icons loading (names + data), restoring the pack after.
var savedIcons: array[16, uint32]
for i in 0 ..< 16: savedIcons[i] = icons[i]
var rgi = "rGI "
rgi.put16(100); rgi.put16(0)      # version, reserved
rgi.put16(2); rgi.put16(16)       # icon count, icon size
for name in ["ICON_CUSTOM_A", "ICON_CUSTOM_B"]:
  var padded = name
  padded.setLen(RAYGUI_ICON_MAX_NAME_LENGTH)
  rgi.add padded
for i in 0 ..< 16: rgi.put32(0xA5A5A5A5'i64)
writeFile("build/test_raygui_icons.rgi", rgi)
let iconNames = GuiLoadIcons("build/test_raygui_icons.rgi", true)
check(iconNames == @["ICON_CUSTOM_A", "ICON_CUSTOM_B"],
      ".rgi icon names")
check(icons[0] == 0xA5A5A5A5'u32 and icons[15] == 0xA5A5A5A5'u32,
      ".rgi icon data loaded")
check(GuiLoadIcons("build/does_not_exist.rgi", true).len == 0,
      "missing .rgi returns no names")
for i in 0 ..< 16: icons[i] = savedIcons[i]

echo "== GPU =="
InitWindow(800, 450, "rayndl raygui test")
if not IsWindowReady():
  echo "  SKIP: no GPU/Vulkan driver on this machine; ",
       "visual/input verification not run."
  echo fmt"result: {checks - failures}/{checks} checks (API only)"
  quit(if failures == 0: 0 else: 1)
echo "  driver SDL_GPU: ", GetGPUDriverName()

check(GuiGetFont().glyphCount > 0, "default font after InitWindow")
GuiSetFont(GetFontDefault())
check(GuiGetFont().glyphCount > 0, "GuiSetFont/GuiGetFont")

proc play(eventType: AutomationEventType, p0 = 0, p1 = 0) =
  PlayAutomationEvent(AutomationEvent(frame: 0,
    `type`: eventType.ord, params: [p0, p1, 0, 0]))
proc mouseTo(x, y: int) = play(INPUT_MOUSE_POSITION, x, y)
proc mouseDown() = play(INPUT_MOUSE_BUTTON_DOWN, MOUSE_BUTTON_LEFT.ord)
proc mouseUp() = play(INPUT_MOUSE_BUTTON_UP, MOUSE_BUTTON_LEFT.ord)

template frame(body: untyped) =
  BeginDrawing()
  ClearBackground(RAYWHITE)
  body
  EndDrawing()

proc pixelAt(img: Image, x, y: int): Color =
  let sx = x * img.width div 800
  let sy = y * img.height div 450
  let i = (sy * img.width + sx) * 4
  Color(r: img.data[i], g: img.data[i + 1], b: img.data[i + 2],
        a: img.data[i + 3])
proc nearColor(c, expected: Color, tol: int): bool =
  abs(c.r.int - expected.r.int) <= tol and
  abs(c.g.int - expected.g.int) <= tol and
  abs(c.b.int - expected.b.int) <= tol
proc countPixels(img: Image, x0, y0, x1, y1: int,
                 pred: proc(c: Color): bool {.closure.}): int =
  for y in y0 ..< y1:
    for x in x0 ..< x1:
      if pred(pixelAt(img, x, y)): inc result

# ------------------------------------------------------------ pixels
var checkedBox = true
var sliderValue = 0.5'f32
var progressValue = 0.5'f32
var hsv = vec3(0, 1, 1)
mouseTo(790, 440)
for f in 0 ..< 3:
  frame:
    discard GuiPanel(rect(50, 50, 300, 200), "Panel")
    discard GuiButton(rect(400, 50, 120, 30), "Button")
    discard GuiLabel(rect(400, 100, 200, 20), "Label text")
    discard GuiCheckBox(rect(400, 140, 20, 20), "Checked", checkedBox)
    discard GuiSliderBar(rect(400, 180, 200, 20), "", "",
                         sliderValue, 0, 1)
    discard GuiProgressBar(rect(400, 220, 200, 20), "", "",
                           progressValue, 0, 1)
    GuiDrawIcon(ICON_OK_TICK, 50, 300, 2, RED)
    discard GuiColorPanelHSV(rect(600, 50, 100, 100), "", hsv)
    var hue = 0.0'f32
    discard GuiColorBarHue(rect(720, 50, 16, 100), "", hue)
    discard GuiStatusBar(rect(50, 400, 300, 24), "Status")
    discard GuiWindowBox(rect(400, 270, 200, 110), "Window")
    discard GuiGroupBox(rect(50, 340, 200, 50), "Group")
    discard GuiLine(rect(600, 200, 150, 20), "Line")
    discard GuiDummyRec(rect(600, 240, 100, 24), "Dummy")
    discard LoadImageFromScreen()
var img = GetScreenshotImage()
check(img.width > 0, "LoadImageFromScreen")
if img.width > 0:
  check(nearColor(pixelAt(img, 340, 60),
                  Color(r: 0xc9, g: 0xc9, b: 0xc9, a: 255), 12),
        "panel header base color")
  check(nearColor(pixelAt(img, 200, 200),
                  Color(r: 0xf5, g: 0xf5, b: 0xf5, a: 255), 12),
        "panel body background color")
  check(nearColor(pixelAt(img, 410, 65),
                  Color(r: 0xc9, g: 0xc9, b: 0xc9, a: 255), 12),
        "button base color")
  check(nearColor(pixelAt(img, 400, 50),
                  Color(r: 0x83, g: 0x83, b: 0x83, a: 255), 12),
        "button border color")
  check(countPixels(img, 400, 100, 520, 120,
                    proc(c: Color): bool = c.r.int < 160 and
                                           c.g.int < 160) > 10,
        "label text drawn")
  check(nearColor(pixelAt(img, 410, 150),
                  Color(r: 0x68, g: 0x68, b: 0x68, a: 255), 16),
        "checkbox check drawn")
  check(nearColor(pixelAt(img, 450, 190),
                  Color(r: 0x97, g: 0xe8, b: 0xff, a: 255), 16),
        "sliderbar filled part")
  check(nearColor(pixelAt(img, 550, 190),
                  Color(r: 0xc9, g: 0xc9, b: 0xc9, a: 255), 12),
        "sliderbar empty part")
  check(nearColor(pixelAt(img, 450, 230),
                  Color(r: 0x97, g: 0xe8, b: 0xff, a: 255), 16),
        "progressbar filled part")
  check(countPixels(img, 50, 300, 82, 332,
                    proc(c: Color): bool = c.r.int > 180 and
                                           c.g.int < 80) > 10,
        "GuiDrawIcon draws red pixels")
  let topRight = pixelAt(img, 695, 55)
  check(topRight.r.int > 180 and topRight.g.int < 100,
        "color panel top-right is hue color: " & $topRight)
  let topLeft = pixelAt(img, 605, 55)
  check(topLeft.r.int > 200 and topLeft.g.int > 200,
        "color panel top-left is white: " & $topLeft)
  let hueMid = pixelAt(img, 728, 75)
  check(hueMid.g.int > 180, "hue bar greenish at 90 degrees: " &
        $hueMid)

# --------------------------------------------------- simulated input
echo "== simulated input =="
# Button: click = press + release inside.
var buttonResult = -1
mouseTo(460, 65); mouseDown()
frame: buttonResult = GuiButton(rect(400, 50, 120, 30), "Button")
check(buttonResult == 0, "button no result while pressed")
mouseUp()
frame: buttonResult = GuiButton(rect(400, 50, 120, 30), "Button")
check(buttonResult == 1, "button returns 1 on release inside")
mouseTo(10, 10)
frame: buttonResult = GuiButton(rect(400, 50, 120, 30), "Button")
check(buttonResult == 0, "button no result outside")

# Disabled / locked controls ignore input.
GuiDisable()
mouseTo(460, 65); mouseDown()
frame: discard GuiButton(rect(400, 50, 120, 30), "Button")
mouseUp()
frame: buttonResult = GuiButton(rect(400, 50, 120, 30), "Button")
check(buttonResult == 0, "disabled button ignores click")
GuiEnable()

var lockedChecked = false
GuiLock()
mouseTo(410, 150); mouseDown()
frame: discard GuiCheckBox(rect(400, 140, 20, 20), "L", lockedChecked)
mouseUp()
frame: discard GuiCheckBox(rect(400, 140, 20, 20), "L", lockedChecked)
check(not lockedChecked, "locked checkbox ignores click")
GuiUnlock()
mouseDown()
frame: discard GuiCheckBox(rect(400, 140, 20, 20), "L", lockedChecked)
mouseUp()
var checkResult = 0
frame:
  checkResult = GuiCheckBox(rect(400, 140, 20, 20), "L", lockedChecked)
check(lockedChecked and checkResult == 1,
      "checkbox toggles on release, returns 1")

# Slider drag with exclusive mode (keeps dragging outside).
var dragValue = 0.0'f32
mouseTo(500, 190); mouseDown()
frame:
  discard GuiSliderBar(rect(400, 180, 200, 20), "", "", dragValue,
                       0, 100)
check(near(dragValue, 50, 1), "sliderbar drag to middle: " & $dragValue)
mouseTo(700, 190) # outside bounds, still dragging
frame:
  discard GuiSliderBar(rect(400, 180, 200, 20), "", "", dragValue,
                       0, 100)
check(near(dragValue, 100, 1), "sliderbar exclusive drag clamps: " &
      $dragValue)
mouseUp()
frame:
  discard GuiSliderBar(rect(400, 180, 200, 20), "", "", dragValue,
                       0, 100)

# ComboBox cycles on click.
var comboActive = 0
mouseTo(460, 65); mouseDown()
frame: discard GuiComboBox(rect(400, 50, 160, 30), "One;Two;Three",
                           comboActive)
check(comboActive == 1, "combobox click cycles")
mouseUp()
frame: discard GuiComboBox(rect(400, 50, 160, 30), "One;Two;Three",
                           comboActive)

# DropdownBox open + pick.
var dropActive = 0
var dropEdit = false
var dropResult = 0
mouseTo(460, 65); mouseDown()
frame:
  dropResult = GuiDropdownBox(rect(400, 50, 160, 30), "One;Two;Three",
                              dropActive, dropEdit)
check(dropResult == 1, "dropdown click opens")
dropEdit = true
mouseUp()
frame:
  discard GuiDropdownBox(rect(400, 50, 160, 30), "One;Two;Three",
                         dropActive, dropEdit)
mouseTo(460, 50 + 2 * 32 + 15); mouseDown() # item 1 (Two)
frame:
  discard GuiDropdownBox(rect(400, 50, 160, 30), "One;Two;Three",
                         dropActive, dropEdit)
mouseUp()
frame:
  dropResult = GuiDropdownBox(rect(400, 50, 160, 30), "One;Two;Three",
                              dropActive, dropEdit)
check(dropResult == 1 and dropActive == 1,
      "dropdown item picked: active=" & $dropActive)

# Toggle / ToggleGroup / ToggleSlider.
var toggleActive = false
mouseTo(460, 65); mouseDown()
frame: discard GuiToggle(rect(400, 50, 120, 30), "Toggle", toggleActive)
mouseUp()
frame: discard GuiToggle(rect(400, 50, 120, 30), "Toggle", toggleActive)
check(toggleActive, "toggle switches on release")

var groupActive = 0
mouseTo(400 + 102 + 50, 65); mouseDown() # second toggle
frame:
  discard GuiToggleGroup(rect(400, 50, 100, 30), "A;B;C", groupActive)
mouseUp()
frame:
  discard GuiToggleGroup(rect(400, 50, 100, 30), "A;B;C", groupActive)
check(groupActive == 1, "togglegroup selects clicked item")

var sliderToggle = 0
mouseTo(460, 65); mouseDown()
frame:
  discard GuiToggleSlider(rect(400, 50, 160, 30), "Off;On",
                          sliderToggle)
mouseUp()
var toggleSliderResult = 0
frame:
  toggleSliderResult = GuiToggleSlider(rect(400, 50, 160, 30),
                                       "Off;On", sliderToggle)
check(sliderToggle == 1 and toggleSliderResult == 1,
      "toggleslider cycles on release")

# TextBox: click to edit, backspace, ENTER to finish.
var text = "abc"
var textEdit = false
var textResult = 0
mouseTo(460, 65); mouseDown()
frame:
  textResult = GuiTextBox(rect(400, 50, 160, 30), text, 32, textEdit)
check(textResult == 1, "textbox click starts editing")
textEdit = true
mouseUp()
frame: discard GuiTextBox(rect(400, 50, 160, 30), text, 32, textEdit)
play(INPUT_KEY_DOWN, KEY_BACKSPACE.ord)
frame: discard GuiTextBox(rect(400, 50, 160, 30), text, 32, textEdit)
check(text == "ab", "textbox backspace deletes: " & text)
play(INPUT_KEY_UP, KEY_BACKSPACE.ord)
play(INPUT_KEY_DOWN, KEY_ENTER.ord)
frame:
  textResult = GuiTextBox(rect(400, 50, 160, 30), text, 32, textEdit)
check(textResult == 1, "textbox ENTER finishes editing")
play(INPUT_KEY_UP, KEY_ENTER.ord)

# ValueBox / ValueBoxFloat / Spinner.
var intValue = 5
play(INPUT_KEY_DOWN, KEY_BACKSPACE.ord)
frame:
  discard GuiValueBox(rect(400, 50, 100, 30), "", intValue, 0, 100,
                      true)
check(intValue == 0, "valuebox backspace: " & $intValue)
play(INPUT_KEY_UP, KEY_BACKSPACE.ord)

var floatText = "1.5"
var floatValue = 1.5'f32
play(INPUT_KEY_DOWN, KEY_BACKSPACE.ord)
frame:
  discard GuiValueBoxFloat(rect(400, 50, 100, 30), "", floatText,
                           floatValue, true)
check(floatText == "1." and near(floatValue, 1.0),
      "valueboxfloat backspace: " & floatText)
play(INPUT_KEY_UP, KEY_BACKSPACE.ord)

var spinValue = 10
mouseTo(400 + 160 - 12, 65); mouseDown() # right spin button
frame:
  discard GuiSpinner(rect(400, 50, 160, 30), "", spinValue, 0, 100,
                     false)
mouseUp()
frame:
  discard GuiSpinner(rect(400, 50, 160, 30), "", spinValue, 0, 100,
                     false)
check(spinValue == 11, "spinner right button increments")

# ListView click selects, click again deselects.
var listScroll = 0
var listActive = -1
mouseTo(450, 50 + 32 + 14); mouseDown() # second item
frame:
  discard GuiListView(rect(400, 50, 160, 100), "One;Two;Three",
                      listScroll, listActive)
check(listActive == 1, "listview click selects")
mouseUp()
frame:
  discard GuiListView(rect(400, 50, 160, 100), "One;Two;Three",
                      listScroll, listActive)
mouseDown()
frame:
  discard GuiListView(rect(400, 50, 160, 100), "One;Two;Three",
                      listScroll, listActive)
check(listActive == -1, "listview click again deselects")
mouseUp()
frame:
  discard GuiListView(rect(400, 50, 160, 100), "One;Two;Three",
                      listScroll, listActive)

# TabBar select + close, WindowBox close, MessageBox button.
var tabActive = 0
mouseTo(50 + 164 + 60, 65); mouseDown() # second tab
frame:
  discard GuiTabBar(rect(50, 50, 500, 30), ["One", "Two", "Three"],
                    tabActive)
mouseUp()
frame:
  discard GuiTabBar(rect(50, 50, 500, 30), ["One", "Two", "Three"],
                    tabActive)
check(tabActive == 1, "tabbar selects clicked tab")
var tabClose = -2
mouseTo(50 + 164 + 160 - 12, 50 + 12); mouseDown() # tab 1 close btn
frame:
  tabClose = GuiTabBar(rect(50, 50, 500, 30), ["One", "Two", "Three"],
                       tabActive)
mouseUp()
frame:
  tabClose = GuiTabBar(rect(50, 50, 500, 30), ["One", "Two", "Three"],
                       tabActive)
check(tabClose == 1, "tabbar close button returns tab: " & $tabClose)

var windowResult = 0
mouseTo(400 + 200 - 11, 50 + 12); mouseDown()
frame: discard GuiWindowBox(rect(400, 50, 200, 120), "Win")
mouseUp()
frame: windowResult = GuiWindowBox(rect(400, 50, 200, 120), "Win")
check(windowResult == 1, "windowbox close button")

var messageResult = -2
# OK button: bounds(200,100,300,160), buttons at y=100+160-24-12=224,
# first button x=212 width=(300-36)/2=132, center (278,236).
mouseTo(278, 236); mouseDown()
frame:
  discard GuiMessageBox(rect(200, 100, 300, 160), "Title", "Message?",
                        "OK;Cancel")
mouseUp()
frame:
  messageResult = GuiMessageBox(rect(200, 100, 300, 160), "Title",
                                "Message?", "OK;Cancel")
check(messageResult == 1, "messagebox OK returns 1")

# TextInputBox draws and its button works (secret variant).
var inputText = "secret"
var secretView = false
var inputResult = -2
mouseTo(278, 236); mouseDown()
frame:
  discard GuiTextInputBox(rect(200, 100, 300, 160), "Title", "Name:",
                          "OK;Cancel", inputText, 32, secretView)
mouseUp()
frame:
  inputResult = GuiTextInputBox(rect(200, 100, 300, 160), "Title",
                                "Name:", "OK;Cancel", inputText, 32,
                                secretView)
check(inputResult == 1 and inputText == "secret",
      "textinputbox OK returns 1, text kept")

# ScrollPanel wheel + view, Grid mouse cell.
var scroll = vec2(0, 0)
var view = rect(0, 0, 0, 0)
mouseTo(150, 150)
play(INPUT_MOUSE_WHEEL_MOTION, 0, -1)
frame:
  discard GuiScrollPanel(rect(50, 50, 200, 200), "",
                         rect(0, 0, 400, 400), scroll, view)
check(scroll.y < 0, "scrollpanel wheel scrolls: " & $scroll.y)
check(view.width > 0 and view.width < 200 and view.height > 0,
      "scrollpanel view area: " & $view)

var mouseCell = vec2(-9, -9)
mouseTo(50 + 25, 50 + 35)
frame:
  discard GuiGrid(rect(50, 50, 200, 200), "", 20, 4, mouseCell)
check(mouseCell == vec2(1, 1), "grid mouse cell: " & $mouseCell)

# Color controls drag.
var hueValue = 0.0'f32
mouseTo(728, 100); mouseDown()
frame:
  discard GuiColorBarHue(rect(720, 50, 16, 100), "", hueValue)
check(near(hueValue, 180, 2), "colorbarhue drag: " & $hueValue)
mouseUp()
frame: discard GuiColorBarHue(rect(720, 50, 16, 100), "", hueValue)

var alphaValue = 0.0'f32
mouseTo(500, 65); mouseDown()
frame:
  discard GuiColorBarAlpha(rect(400, 50, 200, 30), "", alphaValue)
check(near(alphaValue, 0.5, 0.02), "colorbaralpha drag: " &
      $alphaValue)
mouseUp()
frame: discard GuiColorBarAlpha(rect(400, 50, 200, 30), "", alphaValue)

var panelHsv = vec3(240, 0, 0)
mouseTo(650, 100); mouseDown()
frame:
  discard GuiColorPanelHSV(rect(600, 50, 100, 100), "", panelHsv)
check(near(panelHsv.y, 0.5, 0.02) and near(panelHsv.z, 0.5, 0.02),
      "colorpanelhsv drag: " & $panelHsv)
mouseUp()
frame: discard GuiColorPanelHSV(rect(600, 50, 100, 100), "", panelHsv)

var pickerColor = Color(r: 255, g: 0, b: 0, a: 255)
frame:
  discard GuiColorPicker(rect(600, 50, 100, 100), "", pickerColor)
  discard GuiColorPanel(rect(600, 200, 100, 100), "", pickerColor)
  discard GuiColorPickerHSV(rect(400, 200, 100, 100), "", panelHsv)
check(pickerColor.r > 200 and pickerColor.g < 60,
      "colorpicker keeps red without input")

# Tooltip + alpha + wrap modes draw without crashing.
GuiEnableTooltip()
GuiSetTooltip("A tooltip")
GuiSetAlpha(0.5)
mouseTo(460, 65)
frame: discard GuiButton(rect(400, 50, 120, 30), "Hover")
GuiSetAlpha(1.0)
GuiDisableTooltip()
GuiSetStyle(DEFAULT, TEXT_WRAP_MODE, TEXT_WRAP_WORD.ord)
frame:
  discard GuiLabel(rect(50, 50, 120, 80),
                   "A longer label that should wrap by words")
GuiSetStyle(DEFAULT, TEXT_WRAP_MODE, TEXT_WRAP_CHAR.ord)
frame:
  discard GuiLabel(rect(50, 50, 120, 80),
                   "A longer label that should wrap by chars")
GuiSetStyle(DEFAULT, TEXT_WRAP_MODE, TEXT_WRAP_NONE.ord)
frame:
  discard GuiLabel(rect(50, 50, 60, 20), "Overflow ellipsis text")
check(true, "tooltip/alpha/wrap draw")

CloseWindow()
echo fmt"result: {checks - failures}/{checks} checks passed"
quit(if failures == 0: 0 else: 1)
