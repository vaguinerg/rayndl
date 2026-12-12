# rayndl

> **Created and developed with Muse, Meta's personal AI agent, in
> collaboration with Carlos ([vaguinerg](https://github.com/vaguinerg)).**

**rayndl** = **ray**lib + **n**im + s**dl**. A lean, simple
[Nim](https://nim-lang.org) library with the same command names and the
same API as [raylib](https://www.raylib.com) (`InitWindow`,
`BeginDrawing`, `DrawText`, `DrawCircle`, `DrawCube`...), but processing
everything through [SDL3](https://www.libsdl.org) with the **SDL_GPU**
backend — to break free from OpenGL, which is mandatory in raylib.

```nim
import rayndl

proc run() =
  InitWindow(800, 450, "rayndl")
  SetTargetFPS(60)
  while not WindowShouldClose():
    BeginDrawing()
    ClearBackground(RAYWHITE)
    DrawText("Hello, rayndl!", 190, 200, 20, LIGHTGRAY)
    DrawCircle(400, 300, 50, MAROON)
    EndDrawing()
  CloseWindow()

rayndlMain: run()
```

## Why SDL_GPU instead of OpenGL?

- raylib requires OpenGL on every platform. On modern Android and macOS
  that means legacy OpenGL ES or a deprecated compatibility layer.
- SDL_GPU talks directly to each platform's modern graphics API:
  **Vulkan** on Linux, Android and Windows; **Metal** on macOS. If the
  forced driver fails, rayndl tries SDL's default (which on Windows may
  be Direct3D 12) and logs which one was used. `GetGPUDriverName()` (an
  extra beyond raylib) returns the active driver.
- The window, input (keyboard, mouse, touch, gamepad) and monitors also
  come from SDL3, via the official
  [nim-lang/sdl3](https://github.com/nim-lang/sdl3) bindings.

Backend details:

- Optional Vulkan features **disabled** at device creation
  (`shaderClipDistance`, `depthClamp`, `samplerAnisotropy`,
  `drawIndirectFirstInstance`) — some mobile GPUs (e.g. Mali-G68) do not
  support `shaderClipDistance`, which SDL requires by default.
- Trivial shaders (per-vertex color + texture) with sources in
  `shaders/` (GLSL, MSL and HLSL) and precompiled blobs embedded in the
  code (SPIR-V, DXIL and MSL source), no runtime shader compiler.
  `tools/build_shaders.sh` regenerates the blobs.
- Custom vertex batching, 2D/3D projection on the CPU and a **real
  depth buffer** in 3D mode.
- MSAA 4x when `FLAG_MSAA_4X_HINT` is requested and the format supports
  it; MAILBOX present mode when supported, otherwise VSYNC.
- The screen is rendered to an offscreen texture and blitted to the
  swapchain (one blit per frame) so `TakeScreenshot` and
  `LoadImageFromScreen` work reliably on any driver.

## Platforms

| Platform | Backend | Status |
|---|---|---|
| Linux (X11 and Wayland) | Vulkan | verified locally (X11 + Vulkan via SwiftShader, pixel tests); Wayland via SDL; CI |
| Windows | Vulkan (D3D12 fallback) | CI |
| macOS | Metal | CI |
| Android (arm64) | Vulkan | example APK built; on-device test pending |

## What is implemented (v0.1)

Scope: the commands needed for raylib's basic examples, but every
implemented command is **complete**, with all equivalent options (e.g.
`DrawTexturePro` with source/dest/origin/rotation/tint,
`DrawCircleSector` with angles and segments, `DrawRectanglePro` with
origin/rotation). That is **228 public commands**, including:

- **Types and enums**: `Color`, `Vector2/3/4`, `Rectangle`, `Camera2D`,
  `Camera3D`, `Texture2D`, `RenderTexture2D`, `Image`, `Font`, `Ray`,
  `BoundingBox`, `KEY_*`, `MOUSE_BUTTON_*`, `FLAG_*`, default colors
  (`RAYWHITE`, `MAROON`, ...).
- **Window/core**: `InitWindow`, `CloseWindow`, `WindowShouldClose`,
  window states, fullscreen/borderless, monitors, clipboard, cursor,
  `SetTargetFPS`, `GetFrameTime`, `GetTime`, `GetFPS`,
  `TakeScreenshot`.
- **Core drawing**: `ClearBackground`, `BeginDrawing`/`EndDrawing`,
  `BeginMode2D`, `BeginMode3D`, `BeginTextureMode`, `BeginScissorMode`,
  `BeginBlendMode`.
- **Input**: keyboard (pressed/down/released/repeat, `GetKeyPressed`,
  `GetCharPressed`), mouse (buttons, position, delta, wheel, cursor),
  touch and basic gamepad.
- **2D shapes**: pixel, lines (including Bezier), circle/sector/ring/
  ellipse, rectangle (gradients, rounded, Pro), triangle/fan/strip,
  polygon — and the 2D collisions (`CheckCollision*`,
  `GetCollisionRec`).
- **Text**: `DrawText`, `DrawTextEx`, `DrawTextPro`, `MeasureText`,
  `MeasureTextEx`, `LoadFont`, `LoadFontEx`, `GetFontDefault`, `DrawFPS`.
  The default font comes from the system (per-platform search)
  rasterized with stb_truetype; with no system font, it uses a built-in
  3x5 bitmap font.
- **Textures/images**: `LoadImage` (PNG/JPG/BMP/... via stb_image),
  `GenImageColor`/`GenImageChecked`/`GenImageGradientLinear`,
  `LoadTexture`, `DrawTexture`/`V`/`Ex`/`Rec`/`Pro`,
  `SetTextureFilter`/`Wrap`, `LoadRenderTexture`.
- **Basic 3D**: `DrawLine3D`, `DrawPoint3D`, `DrawCircle3D`,
  `DrawTriangle3D`, `DrawCube`, `DrawSphere`, `DrawCylinder`,
  `DrawPlane`, `DrawRay`, `DrawGrid` (and Wires/Ex variants),
  `UpdateCamera`, `UpdateCameraPro`, `GetWorldToScreen`,
  `GetScreenToWorldRay`, plus the rlgl clip-plane commands
  `rlSetClipPlanes`, `rlGetCullDistanceNear`, `rlGetCullDistanceFar`
  (added for the 3D Nim SDL Vulkan Test project, which needed tighter
  near/far planes to avoid z-fighting on its 80 m ground plane).

### Not implemented yet

Custom shaders (`BeginShaderMode`), 3D models
(`LoadModel`/`DrawModel`, meshes, materials, animations), audio
(`InitAudioDevice`, sounds, music), splines, gestures, `DrawBillboard`,
`DrawTextureNPatch`, image manipulation (`ImageResize`, `ImageDraw*`
etc.), file/text utilities and VR. The plan is to grow command by
command, always complete.

## Building

Requirements: **Nim ≥ 2.2**, the
[nim-lang/sdl3](https://github.com/nim-lang/sdl3) bindings and the native
**SDL3** library (≥ 3.2, with SDL_GPU) reachable at runtime — the
bindings load `libSDL3.so` / `SDL3.dll` / `libSDL3.dylib` dynamically.

```bash
nimble install https://github.com/nim-lang/sdl3   # bindings
nimble install https://github.com/vaguinerg/rayndl
```

To develop from this repository, clone the bindings as a sibling of the
repo (`../nim-sdl3`) — the `config.nims` files already point there — and
build the examples:

```bash
nim c -d:release -o:build/examples/basic_window examples/basic_window.nim
```

### Linux (X11 and Wayland)

Install SDL3 from your distribution (e.g. `libsdl3-dev` on recent
distros) or build it from source:

```bash
git clone --depth 1 https://github.com/libsdl-org/SDL SDL3
cmake -S SDL3 -B SDL3/build -DCMAKE_BUILD_TYPE=Release \
  -DSDL_SHARED=ON -DSDL_STATIC=OFF -DSDL_VULKAN=ON -DSDL_GPU=ON
cmake --build SDL3/build -j4
LD_LIBRARY_PATH=$PWD/SDL3/build ./build/examples/basic_window
```

SDL picks X11 or Wayland according to the session (`SDL_VIDEODRIVER=x11`
or `wayland` forces one). A Vulkan driver must be installed
(Mesa/RADV/ANV, NVIDIA, or Lavapipe for GPU-less testing).

### Windows

Build SDL3 with MinGW (or download the official development package) and
put `SDL3.dll` next to the executable:

```bash
cmake -S SDL3 -B SDL3/build -G "MinGW Makefiles" \
  -DCMAKE_BUILD_TYPE=Release -DSDL_SHARED=ON -DSDL_STATIC=OFF \
  -DSDL_VULKAN=ON -DSDL_GPU=ON
cmake --build SDL3/build -j4
nim c -d:release -o:build/examples/basic_window.exe examples/basic_window.nim
cp SDL3/build/SDL3.dll build/examples/
```

### macOS

```bash
brew install nim sdl3
nim c -d:release -o:build/examples/basic_window examples/basic_window.nim
./build/examples/basic_window
```

The backend is Metal; the MSL shaders are compiled by SDL at runtime
from the embedded source.

### Android

Example APK (arm64, no Gradle) via `android/build.sh`. Requires JDK 17,
Android SDK (platform 34, build-tools 34.0.0), NDK r27c, Nim, the
bindings at `../nim-sdl3` and the SDL3 source at `~/workspace/SDL3` (or
`$SDL3_SRC`):

```bash
android/build.sh            # produces build/android/rayndl-example.apk
```

The example (`android/main.nim`) shows the 3D scene with an automatic
orbital camera; dragging a finger orbits manually. Fatal errors show in
an on-screen dialog and in the log
(`Android/data/com.carlos.rayndl/files/log.txt`), never closing silently.

## Examples

In `examples/`, clean and in the style of raylib's C examples:
`basic_window`, `input_keys`, `input_mouse`, `basic_shapes`, `basic_3d`
(cube + grid + orbital camera) and `textures` (rotating generated
texture + render texture).

## Tests

```bash
nim c -r tests/test_rayndl.nim
```

Math/collision asserts always run. If a GPU is available
(Vulkan/Metal), the test also draws 2D/3D scenes and checks pixels (red
circle center, `RAYWHITE` background, scissor, render texture, 3D cube
depth) and saves `build/test_screenshot.png`. Without a GPU it prints
`SKIP` for the visual part instead of pretending it tested.

CI (`.github/workflows/ci.yml`) builds examples and tests on Linux,
Windows and macOS, and produces the APK in the Android job.

## Known limitations

- No custom shaders, 3D models or audio at this stage (see above).
- Projection happens on the CPU and vertices go in clip space;
  colors/UVs are interpolated with perspective correction by the GPU,
  but there is no lighting — 3D solids use simple per-face shading.
- `ClearBackground` after something was already drawn in the same
  segment clears the color with a fullscreen quad, but does not clear
  depth in that case.
- `GetMonitorPhysicalWidth/Height` are estimates (~96 dpi): SDL3 does
  not expose the monitor's physical size directly.
- Analog gamepad triggers (`GAMEPAD_BUTTON_LEFT_TRIGGER_2` etc.) are
  not buttons in SDL; use `GetGamepadAxisMovement` with
  `GAMEPAD_AXIS_LEFT_TRIGGER`/`RIGHT_TRIGGER`.
- The fallback bitmap font (no system font) only has uppercase, digits
  and basic punctuation.

## Layout

```
src/rayndl.nim          public API (re-exports the modules)
src/rayndl/types.nim    raylib types, enums and colors
src/rayndl/backend.nim  SDL_GPU: device, batching, pipelines, frame
src/rayndl/window.nim   window, timing, drawing modes, screenshot
src/rayndl/input.nim    keyboard, mouse, touch, gamepad
src/rayndl/shapes.nim   2D shapes and collisions
src/rayndl/textures.nim images and textures (stb_image)
src/rayndl/text.nim     fonts and text (stb_truetype)
src/rayndl/camera3d.nim 3D primitives and camera
src/rayndl/shaders.nim  embedded shader blobs (generated)
src/rayndl/vendor/      stb_image, stb_image_write, stb_truetype (public domain)
shaders/                GLSL/MSL/HLSL shader sources
tools/build_shaders.sh  regenerates the blobs (glslc + dxc)
examples/  tests/  android/
```

## License

MIT — see [LICENSE](LICENSE). The vendored stb libraries are public
domain (licenses in the files themselves). raylib is by Ramon
Santamaria and contributors (zlib); rayndl is an independent
reimplementation of the API, with no raylib code.
