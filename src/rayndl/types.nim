## types.nim — rayndl public types, with the same names and fields as
## raylib 5.5 (raylib.h). Fields prefixed with `internal` are
## implementation details (SDL_GPU pointers etc.); do not use them.

import std/math

type
  Vector2* = object
    x*, y*: float32
  Vector3* = object
    x*, y*, z*: float32
  Vector4* = object
    x*, y*, z*, w*: float32
  Quaternion* = Vector4
  Matrix* = object ## column-major, OpenGL-style (as in raylib)
    m0*, m4*, m8*, m12*: float32
    m1*, m5*, m9*, m13*: float32
    m2*, m6*, m10*, m14*: float32
    m3*, m7*, m11*, m15*: float32
  Color* = object
    r*, g*, b*, a*: uint8
  Rectangle* = object
    x*, y*, width*, height*: float32

  Image* = object
    ## RGBA8 pixels on the CPU (rows top to bottom).
    data*: seq[uint8]
    width*, height*: int
    mipmaps*: int
    format*: int ## PixelFormat

  Texture2D* = object
    id*: uint32
    width*, height*: int
    mipmaps*: int
    format*: int ## PixelFormat
    internalTex*: pointer      ## SDL_GPUTexture*
    internalSampler*: pointer  ## SDL_GPUSampler* (cached per filter/wrap)
    internalFilter*: int
    internalWrap*: int
    internalFlipY*: bool       ## RenderTexture: SDL_GPU already delivers it right;
                               ## kept for API compatibility
    internalOpaque*: bool      ## alpha proven 1 everywhere (set by
                               ## LoadTextureFromImage; cleared by
                               ## UpdateTexture*; unknown = false).
                               ## Used only by FLAG_OPAQUE_NO_BLEND_HINT
  Texture* = Texture2D

  RenderTexture2D* = object
    id*: uint32
    texture*: Texture2D
    depth*: Texture2D
    internalDepthTex*: pointer
  RenderTexture* = RenderTexture2D

  GlyphInfo* = object
    value*: int
    offsetX*, offsetY*: int
    advanceX*: int
    internalRec*: Rectangle  ## rectangle in the atlas
    internalAdvance*: float32

  Font* = object
    baseSize*: int
    glyphCount*: int
    glyphPadding*: int
    texture*: Texture2D
    glyphs*: seq[GlyphInfo]
    internalIsDefault*: bool
    internalAscent*: float32 ## top->baseline distance at baseSize
    internalAlphaTex*: bool ## R8 atlas (alpha shader)
    internalKerning*: seq[tuple[first, second, amount: int]]
      ## BMFont kerning pairs, sorted by (first, second); amount is
      ## added to the advance between the two codepoints at baseSize

  Camera3D* = object
    position*, target*, up*: Vector3
    fovy*: float32
    projection*: int ## CameraProjection
  Camera* = Camera3D

  Camera2D* = object
    offset*, target*: Vector2
    rotation*: float32 ## degrees
    zoom*: float32

  Ray* = object
    position*, direction*: Vector3
  RayCollision* = object
    hit*: bool
    distance*: float32
    point*, normal*: Vector3
  BoundingBox* = object
    min*, max*: Vector3

  NPatchInfo* = object
    source*: Rectangle
    left*, top*, right*, bottom*: int
    layout*: int

# ---------------------------------------------------------------- enums
# Values identical to raylib.h.

type ConfigFlags* = enum
  FLAG_VSYNC_HINT = 0x00000040
  FLAG_FULLSCREEN_MODE = 0x00000002
  FLAG_WINDOW_RESIZABLE = 0x00000004
  FLAG_WINDOW_UNDECORATED = 0x00000008
  FLAG_WINDOW_HIDDEN = 0x00000080
  FLAG_WINDOW_MINIMIZED = 0x00000200
  FLAG_WINDOW_MAXIMIZED = 0x00000400
  FLAG_WINDOW_UNFOCUSED = 0x00000800
  FLAG_WINDOW_TOPMOST = 0x00001000
  FLAG_WINDOW_ALWAYS_RUN = 0x00000100
  FLAG_WINDOW_TRANSPARENT = 0x00000010
  FLAG_WINDOW_HIGHDPI = 0x00002000
  FLAG_WINDOW_MOUSE_PASSTHROUGH = 0x00004000
  FLAG_BORDERLESS_WINDOWED_MODE = 0x00008000
  FLAG_MSAA_4X_HINT = 0x00000020
  FLAG_INTERLACED_HINT = 0x00010000
  FLAG_OPAQUE_NO_BLEND_HINT = 0x00040000 ## rayndl extra: opt-in;
    ## DrawMesh/DrawModel draws proven fully opaque (default shader,
    ## BLEND_ALPHA, material/tint/vertex-color/texture alpha all 1)
    ## use a pipeline with blending disabled. Anything unproven
    ## keeps the normal blended pipeline. See README Performance.
  FLAG_OFFSCREEN_HINT = 0x00020000 ## rayndl extra: opt out of
    ## the default direct-to-swapchain rendering. By default the
    ## screen renders straight into the swapchain (no offscreen +
    ## fullscreen blit; much cheaper on tile-based mobile GPUs),
    ## MSAA and in-frame screenshots/blits divert automatically,
    ## and LoadImageFromScreen/TakeScreenshot must be called
    ## inside the frame. Set this flag only if the app needs
    ## pixel readback outside the frame (rlReadScreenPixels,
    ## LoadImageFromScreen after EndDrawing): the screen then
    ## renders to an offscreen texture blitted every frame.

type KeyboardKey* = enum
  KEY_NULL = 0
  KEY_APOSTROPHE = 39
  KEY_COMMA = 44
  KEY_MINUS = 45
  KEY_PERIOD = 46
  KEY_SLASH = 47
  KEY_ZERO = 48
  KEY_ONE = 49
  KEY_TWO = 50
  KEY_THREE = 51
  KEY_FOUR = 52
  KEY_FIVE = 53
  KEY_SIX = 54
  KEY_SEVEN = 55
  KEY_EIGHT = 56
  KEY_NINE = 57
  KEY_SEMICOLON = 59
  KEY_EQUAL = 61
  KEY_A = 65
  KEY_B = 66
  KEY_C = 67
  KEY_D = 68
  KEY_E = 69
  KEY_F = 70
  KEY_G = 71
  KEY_H = 72
  KEY_I = 73
  KEY_J = 74
  KEY_K = 75
  KEY_L = 76
  KEY_M = 77
  KEY_N = 78
  KEY_O = 79
  KEY_P = 80
  KEY_Q = 81
  KEY_R = 82
  KEY_S = 83
  KEY_T = 84
  KEY_U = 85
  KEY_V = 86
  KEY_W = 87
  KEY_X = 88
  KEY_Y = 89
  KEY_Z = 90
  KEY_LEFT_BRACKET = 91
  KEY_BACKSLASH = 92
  KEY_RIGHT_BRACKET = 93
  KEY_GRAVE = 96
  KEY_SPACE = 32
  KEY_ESCAPE = 256
  KEY_ENTER = 257
  KEY_TAB = 258
  KEY_BACKSPACE = 259
  KEY_INSERT = 260
  KEY_DELETE = 261
  KEY_RIGHT = 262
  KEY_LEFT = 263
  KEY_DOWN = 264
  KEY_UP = 265
  KEY_PAGE_UP = 266
  KEY_PAGE_DOWN = 267
  KEY_HOME = 268
  KEY_END = 269
  KEY_CAPS_LOCK = 280
  KEY_SCROLL_LOCK = 281
  KEY_NUM_LOCK = 282
  KEY_PRINT_SCREEN = 283
  KEY_PAUSE = 284
  KEY_F1 = 290
  KEY_F2 = 291
  KEY_F3 = 292
  KEY_F4 = 293
  KEY_F5 = 294
  KEY_F6 = 295
  KEY_F7 = 296
  KEY_F8 = 297
  KEY_F9 = 298
  KEY_F10 = 299
  KEY_F11 = 300
  KEY_F12 = 301
  KEY_LEFT_SHIFT = 340
  KEY_LEFT_CONTROL = 341
  KEY_LEFT_ALT = 342
  KEY_LEFT_SUPER = 343
  KEY_RIGHT_SHIFT = 344
  KEY_RIGHT_CONTROL = 345
  KEY_RIGHT_ALT = 346
  KEY_RIGHT_SUPER = 347
  KEY_KB_MENU = 348
  KEY_KP_0 = 320
  KEY_KP_1 = 321
  KEY_KP_2 = 322
  KEY_KP_3 = 323
  KEY_KP_4 = 324
  KEY_KP_5 = 325
  KEY_KP_6 = 326
  KEY_KP_7 = 327
  KEY_KP_8 = 328
  KEY_KP_9 = 329
  KEY_KP_DECIMAL = 330
  KEY_KP_DIVIDE = 331
  KEY_KP_MULTIPLY = 332
  KEY_KP_SUBTRACT = 333
  KEY_KP_ADD = 334
  KEY_KP_ENTER = 335
  KEY_KP_EQUAL = 336
  KEY_BACK = 4
  KEY_MENU = 5
  KEY_VOLUME_UP = 24
  KEY_VOLUME_DOWN = 25

type MouseButton* = enum
  MOUSE_BUTTON_LEFT = 0
  MOUSE_BUTTON_RIGHT = 1
  MOUSE_BUTTON_MIDDLE = 2
  MOUSE_BUTTON_SIDE = 3
  MOUSE_BUTTON_EXTRA = 4
  MOUSE_BUTTON_FORWARD = 5
  MOUSE_BUTTON_BACK = 6

const MOUSE_LEFT_BUTTON* = MOUSE_BUTTON_LEFT
const MOUSE_RIGHT_BUTTON* = MOUSE_BUTTON_RIGHT
const MOUSE_MIDDLE_BUTTON* = MOUSE_BUTTON_MIDDLE

type MouseCursor* = enum
  MOUSE_CURSOR_DEFAULT = 0
  MOUSE_CURSOR_ARROW = 1
  MOUSE_CURSOR_IBEAM = 2
  MOUSE_CURSOR_CROSSHAIR = 3
  MOUSE_CURSOR_POINTING_HAND = 4
  MOUSE_CURSOR_RESIZE_EW = 5
  MOUSE_CURSOR_RESIZE_NS = 6
  MOUSE_CURSOR_RESIZE_NWSE = 7
  MOUSE_CURSOR_RESIZE_NESW = 8
  MOUSE_CURSOR_RESIZE_ALL = 9
  MOUSE_CURSOR_NOT_ALLOWED = 10

type GamepadButton* = enum
  GAMEPAD_BUTTON_UNKNOWN = 0
  GAMEPAD_BUTTON_LEFT_FACE_UP = 1
  GAMEPAD_BUTTON_LEFT_FACE_RIGHT = 2
  GAMEPAD_BUTTON_LEFT_FACE_DOWN = 3
  GAMEPAD_BUTTON_LEFT_FACE_LEFT = 4
  GAMEPAD_BUTTON_RIGHT_FACE_UP = 5
  GAMEPAD_BUTTON_RIGHT_FACE_RIGHT = 6
  GAMEPAD_BUTTON_RIGHT_FACE_DOWN = 7
  GAMEPAD_BUTTON_RIGHT_FACE_LEFT = 8
  GAMEPAD_BUTTON_LEFT_TRIGGER_1 = 9
  GAMEPAD_BUTTON_LEFT_TRIGGER_2 = 10
  GAMEPAD_BUTTON_RIGHT_TRIGGER_1 = 11
  GAMEPAD_BUTTON_RIGHT_TRIGGER_2 = 12
  GAMEPAD_BUTTON_MIDDLE_LEFT = 13
  GAMEPAD_BUTTON_MIDDLE = 14
  GAMEPAD_BUTTON_MIDDLE_RIGHT = 15
  GAMEPAD_BUTTON_LEFT_THUMB = 16
  GAMEPAD_BUTTON_RIGHT_THUMB = 17

type GamepadAxis* = enum
  GAMEPAD_AXIS_LEFT_X = 0
  GAMEPAD_AXIS_LEFT_Y = 1
  GAMEPAD_AXIS_RIGHT_X = 2
  GAMEPAD_AXIS_RIGHT_Y = 3
  GAMEPAD_AXIS_LEFT_TRIGGER = 4
  GAMEPAD_AXIS_RIGHT_TRIGGER = 5

type CameraMode* = enum
  CAMERA_CUSTOM = 0
  CAMERA_FREE = 1
  CAMERA_ORBITAL = 2
  CAMERA_FIRST_PERSON = 3
  CAMERA_THIRD_PERSON = 4

type CameraProjection* = enum
  CAMERA_PERSPECTIVE = 0
  CAMERA_ORTHOGRAPHIC = 1

type PixelFormat* = enum
  PIXELFORMAT_UNCOMPRESSED_GRAYSCALE = 1
  PIXELFORMAT_UNCOMPRESSED_GRAY_ALPHA = 2
  PIXELFORMAT_UNCOMPRESSED_R5G6B5 = 3
  PIXELFORMAT_UNCOMPRESSED_R8G8B8 = 4
  PIXELFORMAT_UNCOMPRESSED_R5G5B5A1 = 5
  PIXELFORMAT_UNCOMPRESSED_R4G4B4A4 = 6
  PIXELFORMAT_UNCOMPRESSED_R8G8B8A8 = 7
  PIXELFORMAT_UNCOMPRESSED_R32 = 8
  PIXELFORMAT_UNCOMPRESSED_R32G32B32 = 9
  PIXELFORMAT_UNCOMPRESSED_R32G32B32A32 = 10
  PIXELFORMAT_UNCOMPRESSED_R16 = 11
  PIXELFORMAT_UNCOMPRESSED_R16G16B16 = 12
  PIXELFORMAT_UNCOMPRESSED_R16G16B16A16 = 13

type TextureFilter* = enum
  TEXTURE_FILTER_POINT = 0
  TEXTURE_FILTER_BILINEAR = 1
  TEXTURE_FILTER_TRILINEAR = 2
  TEXTURE_FILTER_ANISOTROPIC_4X = 3
  TEXTURE_FILTER_ANISOTROPIC_8X = 4
  TEXTURE_FILTER_ANISOTROPIC_16X = 5

type TextureWrap* = enum
  TEXTURE_WRAP_REPEAT = 0
  TEXTURE_WRAP_CLAMP = 1
  TEXTURE_WRAP_MIRROR_REPEAT = 2
  TEXTURE_WRAP_MIRROR_CLAMP = 3

type BlendMode* = enum
  BLEND_ALPHA = 0
  BLEND_ADDITIVE = 1
  BLEND_MULTIPLIED = 2
  BLEND_ADD_COLORS = 3
  BLEND_SUBTRACT_COLORS = 4
  BLEND_ALPHA_PREMULTIPLY = 5
  BLEND_CUSTOM = 6
  BLEND_CUSTOM_SEPARATE = 7

# ---------------------------------------------------------------- colors
proc color*(r, g, b, a: int): Color {.inline.} =
  ## Create a Color from red, green, blue and alpha components (0-255)
  Color(r: r.uint8, g: g.uint8, b: b.uint8, a: a.uint8)

const
  LIGHTGRAY* = Color(r: 200, g: 200, b: 200, a: 255)
  GRAY* = Color(r: 130, g: 130, b: 130, a: 255)
  DARKGRAY* = Color(r: 80, g: 80, b: 80, a: 255)
  YELLOW* = Color(r: 253, g: 249, b: 0, a: 255)
  GOLD* = Color(r: 255, g: 203, b: 0, a: 255)
  ORANGE* = Color(r: 255, g: 161, b: 0, a: 255)
  PINK* = Color(r: 255, g: 109, b: 194, a: 255)
  RED* = Color(r: 230, g: 41, b: 55, a: 255)
  MAROON* = Color(r: 190, g: 33, b: 55, a: 255)
  GREEN* = Color(r: 0, g: 228, b: 48, a: 255)
  LIME* = Color(r: 0, g: 158, b: 47, a: 255)
  DARKGREEN* = Color(r: 0, g: 117, b: 44, a: 255)
  SKYBLUE* = Color(r: 102, g: 191, b: 255, a: 255)
  BLUE* = Color(r: 0, g: 121, b: 241, a: 255)
  DARKBLUE* = Color(r: 0, g: 82, b: 172, a: 255)
  PURPLE* = Color(r: 200, g: 122, b: 255, a: 255)
  VIOLET* = Color(r: 135, g: 60, b: 190, a: 255)
  DARKPURPLE* = Color(r: 112, g: 31, b: 126, a: 255)
  BEIGE* = Color(r: 211, g: 176, b: 131, a: 255)
  BROWN* = Color(r: 127, g: 106, b: 79, a: 255)
  DARKBROWN* = Color(r: 76, g: 63, b: 47, a: 255)
  WHITE* = Color(r: 255, g: 255, b: 255, a: 255)
  BLACK* = Color(r: 0, g: 0, b: 0, a: 255)
  BLANK* = Color(r: 0, g: 0, b: 0, a: 0)
  MAGENTA* = Color(r: 255, g: 0, b: 255, a: 255)
  RAYWHITE* = Color(r: 245, g: 245, b: 245, a: 255)

const
  PI_F* = PI.float32
  DEG2RAD* = PI_F / 180.0'f32
  RAD2DEG* = 180.0'f32 / PI_F

# ----------------------------------------------------- handy constructors
proc vec2*(x, y: float32): Vector2 {.inline.} =
  ## Create a Vector2 from its components
  Vector2(x: x, y: y)
proc vec3*(x, y, z: float32): Vector3 {.inline.} =
  ## Create a Vector3 from its components
  Vector3(x: x, y: y, z: z)
proc vec4*(x, y, z, w: float32): Vector4 {.inline.} =
  ## Create a Vector4 from its components
  Vector4(x: x, y: y, z: z, w: w)
proc rect*(x, y, w, h: float32): Rectangle {.inline.} =
  ## Create a Rectangle from position and size
  Rectangle(x: x, y: y, width: w, height: h)

# Basic operators (raymath equivalents, a subset).
proc `+`*(a, b: Vector2): Vector2 {.inline.} = vec2(a.x + b.x, a.y + b.y)
proc `-`*(a, b: Vector2): Vector2 {.inline.} = vec2(a.x - b.x, a.y - b.y)
proc `*`*(a: Vector2, s: float32): Vector2 {.inline.} = vec2(a.x * s, a.y * s)
proc `+`*(a, b: Vector3): Vector3 {.inline.} =
  vec3(a.x + b.x, a.y + b.y, a.z + b.z)
proc `-`*(a, b: Vector3): Vector3 {.inline.} =
  vec3(a.x - b.x, a.y - b.y, a.z - b.z)
proc `*`*(a: Vector3, s: float32): Vector3 {.inline.} =
  vec3(a.x * s, a.y * s, a.z * s)
proc length*(a: Vector3): float32 {.inline.} =
  ## Length (magnitude) of a vector
  sqrt(a.x * a.x + a.y * a.y + a.z * a.z)
proc length*(a: Vector2): float32 {.inline.} = sqrt(a.x * a.x + a.y * a.y)
proc normalize*(a: Vector3): Vector3 =
  ## Normalize a vector to unit length (zero vector is returned unchanged)
  let l = a.length
  if l == 0: a else: a * (1.0'f32 / l)
proc normalize*(a: Vector2): Vector2 =
  let l = a.length
  if l == 0: a else: a * (1.0'f32 / l)
proc cross*(a, b: Vector3): Vector3 {.inline.} =
  ## Cross product of two Vector3 values
  vec3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
proc dot*(a, b: Vector3): float32 {.inline.} =
  ## Dot product of two vectors
  a.x * b.x + a.y * b.y + a.z * b.z
proc dot*(a, b: Vector2): float32 {.inline.} = a.x * b.x + a.y * b.y
