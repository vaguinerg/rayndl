## input.nim — teclado, mouse, toque e gamepad com a API do raylib.
## O estado e atualizado uma vez por frame (pollEvents, chamado no
## EndDrawing, como no raylib): IsKeyPressed vale para o frame seguinte.

import std/[math, tables, unicode]
import ./types
import sdl3 except Color, GamepadButton, GamepadAxis, Texture, BlendMode, PixelFormat
import ./backend

const MaxKeys = 512
var
  keysDown: array[MaxKeys, bool]
  keysPressed: array[MaxKeys, bool]
  keysReleased: array[MaxKeys, bool]
  keysRepeat: array[MaxKeys, bool]
  keyQueue: seq[int]
  charQueue: seq[int]
  mouseDown: array[8, bool]
  mousePressed: array[8, bool]
  mouseReleased: array[8, bool]
  mousePos: Vector2
  mouseDelta: Vector2
  mouseWheel: Vector2
  mouseOffset: Vector2
  mouseScale: Vector2 = vec2(1, 1)
  cursorOnScreen = true
  cursorHiddenState: bool
  touches: seq[tuple[id: int64, pos: Vector2]]
  gamepads: seq[tuple[id: uint32, pad: Gamepad]]
  gpPrev: Table[uint32, array[32, bool]]
  gpCur: Table[uint32, array[32, bool]]
  cursors: Table[int, Cursor]

proc raylibKeyToScancode(key: int): Scancode =
  case key
  of KEY_APOSTROPHE.ord: SCANCODE_APOSTROPHE
  of KEY_COMMA.ord: SCANCODE_COMMA
  of KEY_MINUS.ord: SCANCODE_MINUS
  of KEY_PERIOD.ord: SCANCODE_PERIOD
  of KEY_SLASH.ord: SCANCODE_SLASH
  of KEY_ZERO.ord: SCANCODE_0
  of KEY_ONE.ord: SCANCODE_1
  of KEY_TWO.ord: SCANCODE_2
  of KEY_THREE.ord: SCANCODE_3
  of KEY_FOUR.ord: SCANCODE_4
  of KEY_FIVE.ord: SCANCODE_5
  of KEY_SIX.ord: SCANCODE_6
  of KEY_SEVEN.ord: SCANCODE_7
  of KEY_EIGHT.ord: SCANCODE_8
  of KEY_NINE.ord: SCANCODE_9
  of KEY_SEMICOLON.ord: SCANCODE_SEMICOLON
  of KEY_EQUAL.ord: SCANCODE_EQUALS
  of KEY_LEFT_BRACKET.ord: SCANCODE_LEFTBRACKET
  of KEY_BACKSLASH.ord: SCANCODE_BACKSLASH
  of KEY_RIGHT_BRACKET.ord: SCANCODE_RIGHTBRACKET
  of KEY_GRAVE.ord: SCANCODE_GRAVE
  of KEY_SPACE.ord: SCANCODE_SPACE
  of KEY_ESCAPE.ord: SCANCODE_ESCAPE
  of KEY_ENTER.ord: SCANCODE_RETURN
  of KEY_TAB.ord: SCANCODE_TAB
  of KEY_BACKSPACE.ord: SCANCODE_BACKSPACE
  of KEY_INSERT.ord: SCANCODE_INSERT
  of KEY_DELETE.ord: SCANCODE_DELETE
  of KEY_RIGHT.ord: SCANCODE_RIGHT
  of KEY_LEFT.ord: SCANCODE_LEFT
  of KEY_DOWN.ord: SCANCODE_DOWN
  of KEY_UP.ord: SCANCODE_UP
  of KEY_PAGE_UP.ord: SCANCODE_PAGEUP
  of KEY_PAGE_DOWN.ord: SCANCODE_PAGEDOWN
  of KEY_HOME.ord: SCANCODE_HOME
  of KEY_END.ord: SCANCODE_END
  of KEY_CAPS_LOCK.ord: SCANCODE_CAPSLOCK
  of KEY_SCROLL_LOCK.ord: SCANCODE_SCROLLLOCK
  of KEY_NUM_LOCK.ord: SCANCODE_NUMLOCKCLEAR
  of KEY_PRINT_SCREEN.ord: SCANCODE_PRINTSCREEN
  of KEY_PAUSE.ord: SCANCODE_PAUSE
  of KEY_LEFT_SHIFT.ord: SCANCODE_LSHIFT
  of KEY_LEFT_CONTROL.ord: SCANCODE_LCTRL
  of KEY_LEFT_ALT.ord: SCANCODE_LALT
  of KEY_LEFT_SUPER.ord: SCANCODE_LGUI
  of KEY_RIGHT_SHIFT.ord: SCANCODE_RSHIFT
  of KEY_RIGHT_CONTROL.ord: SCANCODE_RCTRL
  of KEY_RIGHT_ALT.ord: SCANCODE_RALT
  of KEY_RIGHT_SUPER.ord: SCANCODE_RGUI
  of KEY_KB_MENU.ord: SCANCODE_MENU
  of KEY_KP_0.ord: SCANCODE_KP_0
  of KEY_KP_1.ord: SCANCODE_KP_1
  of KEY_KP_2.ord: SCANCODE_KP_2
  of KEY_KP_3.ord: SCANCODE_KP_3
  of KEY_KP_4.ord: SCANCODE_KP_4
  of KEY_KP_5.ord: SCANCODE_KP_5
  of KEY_KP_6.ord: SCANCODE_KP_6
  of KEY_KP_7.ord: SCANCODE_KP_7
  of KEY_KP_8.ord: SCANCODE_KP_8
  of KEY_KP_9.ord: SCANCODE_KP_9
  of KEY_KP_DECIMAL.ord: SCANCODE_KP_PERIOD
  of KEY_KP_DIVIDE.ord: SCANCODE_KP_DIVIDE
  of KEY_KP_MULTIPLY.ord: SCANCODE_KP_MULTIPLY
  of KEY_KP_SUBTRACT.ord: SCANCODE_KP_MINUS
  of KEY_KP_ADD.ord: SCANCODE_KP_PLUS
  of KEY_KP_ENTER.ord: SCANCODE_KP_ENTER
  of KEY_KP_EQUAL.ord: SCANCODE_KP_EQUALS
  of KEY_BACK.ord: SCANCODE_AC_BACK
  of KEY_MENU.ord: SCANCODE_MENU
  of KEY_VOLUME_UP.ord: SCANCODE_VOLUMEUP
  of KEY_VOLUME_DOWN.ord: SCANCODE_VOLUMEDOWN
  else:
    if key >= KEY_A.ord and key <= KEY_Z.ord:
      Scancode(SCANCODE_A.ord + key - KEY_A.ord)
    elif key >= KEY_F1.ord and key <= KEY_F12.ord:
      Scancode(SCANCODE_F1.ord + key - KEY_F1.ord)
    else:
      SCANCODE_UNKNOWN

proc scancodeToRaylibKey(sc: Scancode): int =
  ## Inverso aproximado (para GetKeyPressed / tecla de saida).
  let o = sc.ord
  if o >= SCANCODE_A.ord and o <= SCANCODE_Z.ord:
    return KEY_A.ord + o - SCANCODE_A.ord
  if o >= SCANCODE_F1.ord and o <= SCANCODE_F12.ord:
    return KEY_F1.ord + o - SCANCODE_F1.ord
  case sc
  of SCANCODE_1: KEY_ONE.ord
  of SCANCODE_2: KEY_TWO.ord
  of SCANCODE_3: KEY_THREE.ord
  of SCANCODE_4: KEY_FOUR.ord
  of SCANCODE_5: KEY_FIVE.ord
  of SCANCODE_6: KEY_SIX.ord
  of SCANCODE_7: KEY_SEVEN.ord
  of SCANCODE_8: KEY_EIGHT.ord
  of SCANCODE_9: KEY_NINE.ord
  of SCANCODE_0: KEY_ZERO.ord
  of SCANCODE_RETURN: KEY_ENTER.ord
  of SCANCODE_ESCAPE: KEY_ESCAPE.ord
  of SCANCODE_BACKSPACE: KEY_BACKSPACE.ord
  of SCANCODE_TAB: KEY_TAB.ord
  of SCANCODE_SPACE: KEY_SPACE.ord
  of SCANCODE_MINUS: KEY_MINUS.ord
  of SCANCODE_EQUALS: KEY_EQUAL.ord
  of SCANCODE_LEFTBRACKET: KEY_LEFT_BRACKET.ord
  of SCANCODE_RIGHTBRACKET: KEY_RIGHT_BRACKET.ord
  of SCANCODE_BACKSLASH: KEY_BACKSLASH.ord
  of SCANCODE_SEMICOLON: KEY_SEMICOLON.ord
  of SCANCODE_APOSTROPHE: KEY_APOSTROPHE.ord
  of SCANCODE_GRAVE: KEY_GRAVE.ord
  of SCANCODE_COMMA: KEY_COMMA.ord
  of SCANCODE_PERIOD: KEY_PERIOD.ord
  of SCANCODE_SLASH: KEY_SLASH.ord
  of SCANCODE_CAPSLOCK: KEY_CAPS_LOCK.ord
  of SCANCODE_PRINTSCREEN: KEY_PRINT_SCREEN.ord
  of SCANCODE_SCROLLLOCK: KEY_SCROLL_LOCK.ord
  of SCANCODE_PAUSE: KEY_PAUSE.ord
  of SCANCODE_INSERT: KEY_INSERT.ord
  of SCANCODE_HOME: KEY_HOME.ord
  of SCANCODE_PAGEUP: KEY_PAGE_UP.ord
  of SCANCODE_DELETE: KEY_DELETE.ord
  of SCANCODE_END: KEY_END.ord
  of SCANCODE_PAGEDOWN: KEY_PAGE_DOWN.ord
  of SCANCODE_RIGHT: KEY_RIGHT.ord
  of SCANCODE_LEFT: KEY_LEFT.ord
  of SCANCODE_DOWN: KEY_DOWN.ord
  of SCANCODE_UP: KEY_UP.ord
  of SCANCODE_NUMLOCKCLEAR: KEY_NUM_LOCK.ord
  of SCANCODE_KP_DIVIDE: KEY_KP_DIVIDE.ord
  of SCANCODE_KP_MULTIPLY: KEY_KP_MULTIPLY.ord
  of SCANCODE_KP_MINUS: KEY_KP_SUBTRACT.ord
  of SCANCODE_KP_PLUS: KEY_KP_ADD.ord
  of SCANCODE_KP_ENTER: KEY_KP_ENTER.ord
  of SCANCODE_KP_1: KEY_KP_1.ord
  of SCANCODE_KP_2: KEY_KP_2.ord
  of SCANCODE_KP_3: KEY_KP_3.ord
  of SCANCODE_KP_4: KEY_KP_4.ord
  of SCANCODE_KP_5: KEY_KP_5.ord
  of SCANCODE_KP_6: KEY_KP_6.ord
  of SCANCODE_KP_7: KEY_KP_7.ord
  of SCANCODE_KP_8: KEY_KP_8.ord
  of SCANCODE_KP_9: KEY_KP_9.ord
  of SCANCODE_KP_0: KEY_KP_0.ord
  of SCANCODE_KP_PERIOD: KEY_KP_DECIMAL.ord
  of SCANCODE_LCTRL: KEY_LEFT_CONTROL.ord
  of SCANCODE_LSHIFT: KEY_LEFT_SHIFT.ord
  of SCANCODE_LALT: KEY_LEFT_ALT.ord
  of SCANCODE_LGUI: KEY_LEFT_SUPER.ord
  of SCANCODE_RCTRL: KEY_RIGHT_CONTROL.ord
  of SCANCODE_RSHIFT: KEY_RIGHT_SHIFT.ord
  of SCANCODE_RALT: KEY_RIGHT_ALT.ord
  of SCANCODE_RGUI: KEY_RIGHT_SUPER.ord
  of SCANCODE_MENU: KEY_KB_MENU.ord
  of SCANCODE_AC_BACK: KEY_BACK.ord
  of SCANCODE_VOLUMEUP: KEY_VOLUME_UP.ord
  of SCANCODE_VOLUMEDOWN: KEY_VOLUME_DOWN.ord
  else: KEY_NULL.ord

proc sdlButtonToRaylib(b: uint8): int =
  case b.int
  of BUTTON_LEFT: MOUSE_BUTTON_LEFT.ord
  of BUTTON_RIGHT: MOUSE_BUTTON_RIGHT.ord
  of BUTTON_MIDDLE: MOUSE_BUTTON_MIDDLE.ord
  of BUTTON_X1: MOUSE_BUTTON_SIDE.ord
  of BUTTON_X2: MOUSE_BUTTON_EXTRA.ord
  else: -1

proc refreshGamepads() =
  var count: cint
  let ids = getGamepads(count)
  var seen: seq[uint32]
  if ids != nil:
    for i in 0 ..< count:
      let id = ids[i].uint32
      seen.add id
      var found = false
      for g in gamepads:
        if g.id == id: found = true
      if not found:
        let pad = openGamepad(ids[i])
        if pad != nil:
          gamepads.add (id, pad)
          logMsg("gamepad conectado: " & $getGamepadName(pad))
    sdlFree(ids)
  var i = 0
  while i < gamepads.len:
    if gamepads[i].id notin seen:
      closeGamepad(gamepads[i].pad)
      gamepads.delete(i)
    else:
      inc i
  for g in gamepads:
    gpPrev[g.id] = gpCur.getOrDefault(g.id)
    var cur: array[32, bool]
    for b in 0 ..< GAMEPAD_BUTTON_COUNT.ord:
      cur[b] = getGamepadButton(g.pad, sdl3.GamepadButton(b))
    gpCur[g.id] = cur

proc pollEvents*() =
  for i in 0 ..< MaxKeys:
    keysPressed[i] = false
    keysReleased[i] = false
    keysRepeat[i] = false
  for i in 0 ..< 8:
    mousePressed[i] = false
    mouseReleased[i] = false
  mouseDelta = vec2(0, 0)
  mouseWheel = vec2(0, 0)
  resizedFlag = false
  var e: Event
  while pollEvent(e):
    case e.type
    of EVENT_QUIT, EVENT_WINDOW_CLOSE_REQUESTED:
      shouldClose = true
    of EVENT_DID_ENTER_BACKGROUND:
      foreground = false
    of EVENT_DID_ENTER_FOREGROUND:
      foreground = true
    of EVENT_WINDOW_RESIZED, EVENT_WINDOW_PIXEL_SIZE_CHANGED:
      resizedFlag = true
    of EVENT_WINDOW_MOUSE_ENTER:
      cursorOnScreen = true
    of EVENT_WINDOW_MOUSE_LEAVE:
      cursorOnScreen = false
    of EVENT_KEY_DOWN:
      let k = scancodeToRaylibKey(e.key.scancode)
      if k > 0 and k < MaxKeys:
        if e.key.repeat:
          keysRepeat[k] = true
        elif not keysDown[k]:
          keysPressed[k] = true
          keyQueue.add k
        keysDown[k] = true
        if k == exitKey:
          shouldClose = true
    of EVENT_KEY_UP:
      let k = scancodeToRaylibKey(e.key.scancode)
      if k > 0 and k < MaxKeys:
        keysDown[k] = false
        keysReleased[k] = true
    of EVENT_TEXT_INPUT:
      if e.text.text != nil:
        for rune in ($e.text.text).runes:
          charQueue.add rune.int
    of EVENT_MOUSE_MOTION:
      mousePos = vec2(e.motion.x, e.motion.y)
      mouseDelta.x += e.motion.xrel
      mouseDelta.y += e.motion.yrel
      cursorOnScreen = true
    of EVENT_MOUSE_BUTTON_DOWN:
      let b = sdlButtonToRaylib(e.button.button)
      mousePos = vec2(e.button.x, e.button.y)
      if b >= 0:
        if not mouseDown[b]: mousePressed[b] = true
        mouseDown[b] = true
    of EVENT_MOUSE_BUTTON_UP:
      let b = sdlButtonToRaylib(e.button.button)
      mousePos = vec2(e.button.x, e.button.y)
      if b >= 0:
        mouseDown[b] = false
        mouseReleased[b] = true
    of EVENT_MOUSE_WHEEL:
      mouseWheel.x += e.wheel.x
      mouseWheel.y += e.wheel.y
    of EVENT_FINGER_DOWN, EVENT_FINGER_MOTION:
      let pos = vec2(e.tfinger.x * screenW.float32,
                     e.tfinger.y * screenH.float32)
      var found = false
      for t in touches.mitems:
        if t.id == e.tfinger.fingerID.int64:
          t.pos = pos; found = true
      if not found:
        touches.add (e.tfinger.fingerID.int64, pos)
    of EVENT_FINGER_UP, EVENT_FINGER_CANCELED:
      var i = 0
      while i < touches.len:
        if touches[i].id == e.tfinger.fingerID.int64:
          touches.delete(i)
        else:
          inc i
    else:
      discard
  refreshGamepads()

# ------------------------------------------------------------------ teclado
proc IsKeyPressed*(key: int): bool =
  key >= 0 and key < MaxKeys and keysPressed[key]
proc IsKeyPressed*(key: KeyboardKey): bool = IsKeyPressed(key.ord)
proc IsKeyPressedRepeat*(key: int): bool =
  key >= 0 and key < MaxKeys and (keysPressed[key] or keysRepeat[key])
proc IsKeyPressedRepeat*(key: KeyboardKey): bool =
  IsKeyPressedRepeat(key.ord)
proc IsKeyDown*(key: int): bool =
  key >= 0 and key < MaxKeys and keysDown[key]
proc IsKeyDown*(key: KeyboardKey): bool = IsKeyDown(key.ord)
proc IsKeyReleased*(key: int): bool =
  key >= 0 and key < MaxKeys and keysReleased[key]
proc IsKeyReleased*(key: KeyboardKey): bool = IsKeyReleased(key.ord)
proc IsKeyUp*(key: int): bool = not IsKeyDown(key)
proc IsKeyUp*(key: KeyboardKey): bool = IsKeyUp(key.ord)
proc GetKeyPressed*(): int =
  if keyQueue.len > 0:
    result = keyQueue[0]
    keyQueue.delete(0)
proc GetCharPressed*(): int =
  if charQueue.len > 0:
    result = charQueue[0]
    charQueue.delete(0)
proc SetExitKey*(key: int) = exitKey = key
proc SetExitKey*(key: KeyboardKey) = exitKey = key.ord

# -------------------------------------------------------------------- mouse
proc IsMouseButtonPressed*(button: int): bool =
  button >= 0 and button < 8 and mousePressed[button]
proc IsMouseButtonPressed*(button: MouseButton): bool =
  IsMouseButtonPressed(button.ord)
proc IsMouseButtonDown*(button: int): bool =
  button >= 0 and button < 8 and mouseDown[button]
proc IsMouseButtonDown*(button: MouseButton): bool =
  IsMouseButtonDown(button.ord)
proc IsMouseButtonReleased*(button: int): bool =
  button >= 0 and button < 8 and mouseReleased[button]
proc IsMouseButtonReleased*(button: MouseButton): bool =
  IsMouseButtonReleased(button.ord)
proc IsMouseButtonUp*(button: int): bool = not IsMouseButtonDown(button)
proc IsMouseButtonUp*(button: MouseButton): bool =
  IsMouseButtonUp(button.ord)
proc GetMouseX*(): int =
  int((mousePos.x + mouseOffset.x) * mouseScale.x)
proc GetMouseY*(): int =
  int((mousePos.y + mouseOffset.y) * mouseScale.y)
proc GetMousePosition*(): Vector2 =
  vec2((mousePos.x + mouseOffset.x) * mouseScale.x,
       (mousePos.y + mouseOffset.y) * mouseScale.y)
proc GetMouseDelta*(): Vector2 =
  vec2(mouseDelta.x * mouseScale.x, mouseDelta.y * mouseScale.y)
proc SetMousePosition*(x, y: int) =
  warpMouseInWindow(sdlWindow, x.cfloat, y.cfloat)
  mousePos = vec2(x.float32, y.float32)
proc SetMouseOffset*(offsetX, offsetY: int) =
  mouseOffset = vec2(offsetX.float32, offsetY.float32)
proc SetMouseScale*(scaleX, scaleY: float32) =
  mouseScale = vec2(scaleX, scaleY)
proc GetMouseWheelMove*(): float32 = mouseWheel.y
proc GetMouseWheelMoveV*(): Vector2 = mouseWheel
proc SetMouseCursor*(cursor: int) =
  let sys = case cursor
    of MOUSE_CURSOR_IBEAM.ord: SYSTEM_CURSOR_TEXT
    of MOUSE_CURSOR_CROSSHAIR.ord: SYSTEM_CURSOR_CROSSHAIR
    of MOUSE_CURSOR_POINTING_HAND.ord: SYSTEM_CURSOR_POINTER
    of MOUSE_CURSOR_RESIZE_EW.ord: SYSTEM_CURSOR_EW_RESIZE
    of MOUSE_CURSOR_RESIZE_NS.ord: SYSTEM_CURSOR_NS_RESIZE
    of MOUSE_CURSOR_RESIZE_NWSE.ord: SYSTEM_CURSOR_NWSE_RESIZE
    of MOUSE_CURSOR_RESIZE_NESW.ord: SYSTEM_CURSOR_NESW_RESIZE
    of MOUSE_CURSOR_RESIZE_ALL.ord: SYSTEM_CURSOR_MOVE
    of MOUSE_CURSOR_NOT_ALLOWED.ord: SYSTEM_CURSOR_NOT_ALLOWED
    else: SYSTEM_CURSOR_DEFAULT
  if cursor notin cursors:
    cursors[cursor] = createSystemCursor(sys)
  discard setCursor(cursors[cursor])
proc SetMouseCursor*(cursor: MouseCursor) = SetMouseCursor(cursor.ord)

# ------------------------------------------------------------------- cursor
proc ShowCursor*() =
  discard sdl3.showCursor()
  cursorHiddenState = false
proc HideCursor*() =
  discard sdl3.hideCursor()
  cursorHiddenState = true
proc IsCursorHidden*(): bool = cursorHiddenState or not cursorVisible()
proc EnableCursor*() =
  discard setWindowRelativeMouseMode(sdlWindow, false)
  ShowCursor()
proc DisableCursor*() =
  discard setWindowRelativeMouseMode(sdlWindow, true)
  HideCursor()
proc IsCursorOnScreen*(): bool = cursorOnScreen

# -------------------------------------------------------------------- toque
proc GetTouchPointCount*(): int = touches.len
proc GetTouchPosition*(index: int): Vector2 =
  if index >= 0 and index < touches.len: touches[index].pos
  else: vec2(0, 0)
proc GetTouchX*(): int = GetTouchPosition(0).x.int
proc GetTouchY*(): int = GetTouchPosition(0).y.int
proc GetTouchPointId*(index: int): int =
  if index >= 0 and index < touches.len: touches[index].id.int else: -1

# ------------------------------------------------------------------ gamepad
proc padAt(gamepad: int): tuple[id: uint32, pad: Gamepad] =
  if gamepad >= 0 and gamepad < gamepads.len: gamepads[gamepad]
  else: (0'u32, nil)

proc sdlGamepadButton(button: int): int =
  ## raylib GamepadButton -> SDL_GamepadButton (-1 = sem equivalente).
  case button
  of GAMEPAD_BUTTON_LEFT_FACE_UP.ord: GAMEPAD_BUTTON_DPAD_UP.ord
  of GAMEPAD_BUTTON_LEFT_FACE_RIGHT.ord: GAMEPAD_BUTTON_DPAD_RIGHT.ord
  of GAMEPAD_BUTTON_LEFT_FACE_DOWN.ord: GAMEPAD_BUTTON_DPAD_DOWN.ord
  of GAMEPAD_BUTTON_LEFT_FACE_LEFT.ord: GAMEPAD_BUTTON_DPAD_LEFT.ord
  of GAMEPAD_BUTTON_RIGHT_FACE_UP.ord: GAMEPAD_BUTTON_NORTH.ord
  of GAMEPAD_BUTTON_RIGHT_FACE_RIGHT.ord: GAMEPAD_BUTTON_EAST.ord
  of GAMEPAD_BUTTON_RIGHT_FACE_DOWN.ord: GAMEPAD_BUTTON_SOUTH.ord
  of GAMEPAD_BUTTON_RIGHT_FACE_LEFT.ord: GAMEPAD_BUTTON_WEST.ord
  of GAMEPAD_BUTTON_LEFT_TRIGGER_1.ord: GAMEPAD_BUTTON_LEFT_SHOULDER.ord
  of GAMEPAD_BUTTON_RIGHT_TRIGGER_1.ord: GAMEPAD_BUTTON_RIGHT_SHOULDER.ord
  of GAMEPAD_BUTTON_MIDDLE_LEFT.ord: GAMEPAD_BUTTON_BACK.ord
  of GAMEPAD_BUTTON_MIDDLE.ord: GAMEPAD_BUTTON_GUIDE.ord
  of GAMEPAD_BUTTON_MIDDLE_RIGHT.ord: GAMEPAD_BUTTON_START.ord
  of GAMEPAD_BUTTON_LEFT_THUMB.ord: GAMEPAD_BUTTON_LEFT_STICK.ord
  of GAMEPAD_BUTTON_RIGHT_THUMB.ord: GAMEPAD_BUTTON_RIGHT_STICK.ord
  else: -1 # triggers analogicos (LT2/RT2) nao sao botoes no SDL

proc IsGamepadAvailable*(gamepad: int): bool = padAt(gamepad).pad != nil
proc GetGamepadName*(gamepad: int): string =
  let p = padAt(gamepad).pad
  if p != nil: result = $getGamepadName(p)
proc IsGamepadButtonPressed*(gamepad, button: int): bool =
  let (id, pad) = padAt(gamepad)
  let b = sdlGamepadButton(button)
  pad != nil and b >= 0 and gpCur.getOrDefault(id)[b] and
    not gpPrev.getOrDefault(id)[b]
proc IsGamepadButtonDown*(gamepad, button: int): bool =
  let (id, pad) = padAt(gamepad)
  let b = sdlGamepadButton(button)
  pad != nil and b >= 0 and gpCur.getOrDefault(id)[b]
proc IsGamepadButtonReleased*(gamepad, button: int): bool =
  let (id, pad) = padAt(gamepad)
  let b = sdlGamepadButton(button)
  pad != nil and b >= 0 and not gpCur.getOrDefault(id)[b] and
    gpPrev.getOrDefault(id)[b]
proc IsGamepadButtonUp*(gamepad, button: int): bool =
  not IsGamepadButtonDown(gamepad, button)
proc GetGamepadButtonPressed*(): int =
  for i in 0 ..< gamepads.len:
    for b in 1 .. GAMEPAD_BUTTON_RIGHT_THUMB.ord:
      if IsGamepadButtonPressed(i, b): return b
  GAMEPAD_BUTTON_UNKNOWN.ord
proc GetGamepadAxisCount*(gamepad: int): int =
  if padAt(gamepad).pad == nil: 0 else: 6
proc GetGamepadAxisMovement*(gamepad, axis: int): float32 =
  let pad = padAt(gamepad).pad
  if pad == nil: return 0
  let sdlAxis = case axis
    of 0: sdl3.GAMEPAD_AXIS_LEFTX
    of 1: sdl3.GAMEPAD_AXIS_LEFTY
    of 2: sdl3.GAMEPAD_AXIS_RIGHTX
    of 3: sdl3.GAMEPAD_AXIS_RIGHTY
    of 4: sdl3.GAMEPAD_AXIS_LEFT_TRIGGER
    of 5: sdl3.GAMEPAD_AXIS_RIGHT_TRIGGER
    else: return 0
  let v = getGamepadAxisNormalized(pad, sdlAxis)
  if axis >= 4:
    # raylib: trigger em [-1..1] (repouso = -1); SDL: [0..1].
    v * 2 - 1
  else:
    v
