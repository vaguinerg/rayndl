## rayndl — a lean Nim library with the raylib API on top of SDL_GPU.
##
## ```nim
## import rayndl
## InitWindow(800, 450, "rayndl")
## SetTargetFPS(60)
## while not WindowShouldClose():
##   BeginDrawing()
##   ClearBackground(RAYWHITE)
##   DrawText("Hello, rayndl!", 190, 200, 20, LIGHTGRAY)
##   EndDrawing()
## CloseWindow()
## ```
##
## Backend: SDL_GPU (Vulkan on Linux/Android/Windows, Metal on macOS),
## with no mandatory OpenGL. See README.md for platforms and limitations.

import std/math
import rayndl/types
import rayndl/window
import rayndl/input
import rayndl/shapes
import rayndl/textures
import rayndl/text
import rayndl/camera3d
import rayndl/raymath
import rayndl/coreutils
import rayndl/audio
import rayndl/images
import rayndl/textutils
import rayndl/models
import rayndl/customshaders
import rayndl/vr
import rayndl/rlgl
import rayndl/raygui
import rayndl/reasings
import rayndl/mobile
import rayndl/culling
import rayndl/lights
import rayndl/debugoverlay
import rayndl/aseprite
import rayndl/tilemap

export types, window, input, shapes, textures, text, camera3d
export raymath, coreutils, audio, images, textutils, models
export customshaders, vr, rlgl, raygui, reasings, mobile
export culling, lights, debugoverlay, aseprite, tilemap
# gestures is re-exported through input (export gestures there)

# ---------------------------------------------------------- colors (raylib)
proc Fade*(color: Color, alpha: float32): Color =
  Color(r: color.r, g: color.g, b: color.b,
        a: uint8(clamp(alpha, 0, 1) * 255))
proc ColorAlpha*(color: Color, alpha: float32): Color = Fade(color, alpha)
proc ColorToInt*(color: Color): int =
  (color.r.int shl 24) or (color.g.int shl 16) or (color.b.int shl 8) or
    color.a.int
proc GetColor*(hexValue: uint32): Color =
  Color(r: uint8(hexValue shr 24), g: uint8(hexValue shr 16),
        b: uint8(hexValue shr 8), a: uint8(hexValue))
proc ColorNormalize*(color: Color): Vector4 =
  vec4(color.r.float32 / 255, color.g.float32 / 255,
       color.b.float32 / 255, color.a.float32 / 255)
proc ColorFromNormalized*(normalized: Vector4): Color =
  Color(r: uint8(clamp(normalized.x, 0, 1) * 255),
        g: uint8(clamp(normalized.y, 0, 1) * 255),
        b: uint8(clamp(normalized.z, 0, 1) * 255),
        a: uint8(clamp(normalized.w, 0, 1) * 255))
proc ColorTint*(color, tint: Color): Color =
  Color(r: uint8(color.r.int * tint.r.int div 255),
        g: uint8(color.g.int * tint.g.int div 255),
        b: uint8(color.b.int * tint.b.int div 255),
        a: uint8(color.a.int * tint.a.int div 255))
proc ColorIsEqual*(col1, col2: Color): bool = col1 == col2
proc ColorLerp*(color1, color2: Color, factor: float32): Color =
  let t = clamp(factor, 0, 1)
  proc mix(a, b: uint8): uint8 =
    uint8(a.float32 + (b.float32 - a.float32) * t)
  Color(r: mix(color1.r, color2.r), g: mix(color1.g, color2.g),
        b: mix(color1.b, color2.b), a: mix(color1.a, color2.a))

template rayndlMain*(body: untyped) =
  ## Cross-platform entry point: on Android it exports SDL_main
  ## (calling NimMain first); on desktop it becomes a plain main.
  ## Usage: `rayndlMain: run()` where run() is a proc with no return value.
  when defined(android):
    proc NimMain() {.importc: "NimMain", cdecl.}
    proc SDL_main(argc: cint, argv: ptr cstring): cint
        {.exportc: "SDL_main", cdecl, dynlib.} =
      NimMain()
      body
      0
  else:
    body
