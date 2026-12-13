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

## Performance vs. raylib (mobile GPUs)

raylib renders with OpenGL, where the driver hides framebuffer traffic.
rayndl renders through SDL_GPU (Vulkan/Metal), so it controls that
traffic explicitly — which matters on tile-based mobile GPUs, where
memory bandwidth, not shading, is usually the bottleneck. Two
optimizations came out of profiling on a Galaxy A17 (Mali-G68,
2340x1080), where a simple 3D maze scene went from ~100 to ~200 FPS:

- **Hybrid blit (`FLAG_DIRECT_SWAPCHAIN_HINT`)**: by default rayndl
  renders to an offscreen texture and blits it to the swapchain every
  frame (~20-30 MB/frame of traffic at 2340x1080), which keeps
  screenshots and pixel readback working at any time. With the flag
  set (and MSAA off), the scene renders **directly to the swapchain**
  and the blit disappears. Trade-off: `TakeScreenshot` /
  `LoadImageFromScreen` called *outside* the frame no longer see the
  last frame (the offscreen texture stays empty); screenshots taken
  *inside* the frame still work — that frame is retargeted to the
  offscreen path automatically. Recommended for Android/mobile games,
  which rarely read the screen back outside the frame:

  ```nim
  SetConfigFlags(FLAG_FULLSCREEN_MODE.ord.uint32 or
                 FLAG_DIRECT_SWAPCHAIN_HINT.ord.uint32)
  ```

- **Screen depth is never stored**: the screen depth buffer uses
  `STOREOP_DONT_CARE` on the last screen segment of the frame. Screen
  depth is never sampled afterwards, so writing it to memory
  (~10 MB/frame at 2340x1080) was pure waste. Always on, no flag, no
  trade-off; render textures keep their own depth behavior.

- **Static meshes live on the GPU, in a slim indexed format**:
  `UploadMesh(mesh, false)` (also done automatically by `GenMesh*`,
  `LoadModel` and `LoadModelFromMesh`, as in raylib) creates
  persistent GPU buffers holding 32-byte vertices (float3 position,
  snorm8x4 packed normal, float2 uv, unorm8x4 color, 4 bytes of
  padding) plus a uint16 index buffer (uint32 above 65536
  vertices). `DrawMesh`/`DrawModel` then draw indexed straight
  from them with an MVP uniform — no per-frame CPU vertex
  expansion or upload (a 63x63-cell maze scene dropped from
  ~16.5 MB/frame of vertex upload to ~30 KB, just the HUD), and
  far less GPU memory/bandwidth than the old triangle-expanded
  192-byte format: an 80k-triangle plane (40,401 vertices) takes
  1,772,832 bytes of buffers instead of 46,080,000 (26x less).
  Indexed meshes keep their vertices as-is; unindexed meshes are
  deduplicated by exact packed vertex at upload time (a one-time
  CPU cost) instead of getting sequential indices. Missing
  colors default to white, missing uvs to (0,0), missing normals
  to +Y, and a zero normal shades ambient-only, matching the CPU
  path; normals are stored normalized in 1/127 steps, which is
  invisible in the fixed-light shading.
  Custom/material shaders (`BeginShaderMode`, `material.shaderId`,
  including rlights' model and shadow-depth shaders) draw from
  the same buffers: a fragment-only shader uses a passthrough
  static vertex shader (raw vertex color, no CPU lighting), a
  GLSL vertex shader gets a generated static variant (same body
  and uniforms; the `gl_Position` preset becomes
  `mvp * vertexPosition`, `instanceTransform` reads as the draw
  transform, built lazily on the first static mesh draw), and a
  precompiled SPIR-V/MSL vertex shader whose inputs fit the
  static layouts is used as-is (rlights registers dedicated
  static variants of its embedded shaders through the
  `attachStaticVertexShaderVariant` extension, so nothing needs
  glslc on the device). Shaders inputting tangent, second UV set
  or bone data use a full 48-byte layout (plus snorm8x4 tangent,
  float2 uv2, unorm8x4 bone ids/weights) uploaded lazily on
  first need; GPU skinning (`boneMatrices`) works from it. A
  20k-triangle plane under a custom shader or rlights (shadow
  cast included) went from 11,520,000 bytes of vertex upload per
  frame to 0. Wires/points, VR, `dynamic=true` meshes, animated
  meshes beyond the GPU bone capacity, and shaders that do not
  qualify (DXIL binaries, clip-position inputs in precompiled
  stages) keep the CPU batch path (full 192-byte vertices with
  every raylib attribute). Triangles with out-of-range indices
  are dropped whole on the static path (the CPU path skips the
  offending vertices). Editing a
  mesh's CPU arrays after `UploadMesh` does not change what is
  drawn until `UpdateMeshBuffer`, which repacks and re-uploads
  both layouts; `UnloadMesh` frees them. On the static path
  `vertexNormal`/`vertexTangent` arrive normalized in snorm8
  steps and bone weights in 1/255 steps (the CPU path passes
  them raw); bone ids are exact.

- **Slim indexed 2D batch**: default-shader 2D drawing (shapes,
  sprites/`DrawTexture*`, text, raygui, HUD) no longer expands
  into 192-byte vertices. It accumulates 20-byte indexed vertices
  (clip-space xy as float2 — 2D clip z is always 0 and w always
  1, restored by a dedicated embedded vertex shader — uv float2,
  unorm8x4 color) plus uint32 indices; a quad is 4 vertices + 6
  indices = 104 bytes uploaded instead of 6 x 192 = 1152 (11x
  less). A HUD frame of 100 text glyphs + 10 rectangles uploads
  11,440 bytes instead of 126,720. Colors are stored as the exact
  `uint8/255` values the full batch computed from a `Color`, and
  positions/uvs keep full float32 precision, so output is
  identical. Merging only happens within the same format and
  state (texture, blend, scissor, ...), so drawing order —
  transparency and HUD layering included — is preserved exactly;
  `BeginShaderMode` in the middle of a HUD switches to the full
  batch for those draws and back afterwards. The full 192-byte
  batch remains for custom shaders, rlgl, 3D immediate geometry
  (`DrawCube`/`DrawGrid`/3D lines/billboards), wires/points and
  VR. Indices are uint32, so there is no 64k-vertex flush
  boundary: the slim vertex/index buffers simply grow to the
  largest frame and cycle per frame like the full batch.
  `DrawText`/`DrawTextEx`/`DrawFPS`/`MeasureText` also scan
  UTF-8 inline with an ASCII fast path — no codepoint sequence
  (or, for `DrawFPS`, string) is allocated per call; codepoints
  outside the font and invalid UTF-8 keep the exact `'?'`
  fallback behavior.

- **Real GPU instancing and GPU skinning**: `DrawMeshInstanced`
  on an uploaded mesh is one indexed instanced draw call from the
  static buffers; the only per-frame upload is the instance
  matrices (64 bytes each — 1,000 instances = 64,000 bytes and 1
  draw call, `gl_InstanceID` is the real instance index).
  Animated meshes skin in the vertex shader from the full layout:
  custom shaders declaring `boneMatrices` skin themselves with
  the auto-fed matrices, while the default material, fragment-only
  shaders and rlights use internal skinning variants (128 bones
  max, bone matrices pushed per draw). `UpdateModelAnimation`
  therefore only computes bone matrices; `animVertices`/
  `animNormals` are CPU-deformed lazily by the library readers
  that need them (CPU fallback draws, wires/points,
  `GetRayCollisionMesh`), so reading them directly right after
  `UpdateModelAnimation` may return the previous pose. Bone
  weights pack in 1/255 steps on the GPU path. Dynamic meshes,
  VR, shaders without an instanced/skinned variant and meshes
  over the bone capacity keep the per-instance / CPU-skinning
  paths with identical semantics.

- **Opt-in frustum culling** (`rlEnableFrustumCulling()`, off by
  default): `BeginMode3D` stores the current frustum (nested
  blocks save/restore it, so the rlights shadow cast tests
  against the light frustum) and `DrawMesh`/`DrawModel` skip
  draws whose cached bind-pose bounding sphere (computed at
  `UploadMesh`, recomputed by `UpdateMeshBuffer` index 0) is
  fully outside it — before any vertex work. Instanced draws,
  VR, animated meshes, billboards, 3D primitives and rlgl draws
  are never culled. Enabling it must not change the image
  (verified pixel-identical, shadow scene included); the one
  exception is a custom vertex shader that displaces vertices
  beyond the bounding sphere (wind, explosions) — add slack with
  `rlSetFrustumCullingMargin(worldUnits)` or leave culling off
  for that content. `frustumCullingStats()` reports
  tested/culled counts for on-device verification. There is no
  mesh LOD; culling plus mipmaps are the distance tools.

- **Opt-in opaque no-blend** (`FLAG_OPAQUE_NO_BLEND_HINT`, off by
  default): a `DrawMesh`/`DrawModel` draw whose fragment alpha
  is *proven* 1 — default shader only, `BLEND_ALPHA`, material
  diffuse color and tint alpha 255, vertex colors proven opaque
  at upload, diffuse texture proven opaque at load (or none) —
  uses a pipeline with blending disabled, skipping the
  destination read on tile GPUs. At alpha 1, alpha blending is
  `src*1 + dst*0`, so this is pixel-identical (verified);
  anything unproven (custom shader, other blend modes,
  translucent tint/texture, instancing, VR, dynamic/CPU path)
  keeps the normal blended pipeline. `UpdateTexture` drops a
  texture's opaque proof. Without the flag, behavior is exactly
  as before.

- **Opt-in render scale** (`SetRenderScale(scale)`,
  `SetDynamicRenderScale(targetFps, minScale = 0.5)`): the 3D
  scene inside `BeginMode3D` blocks on the screen target renders
  into a reduced target (scale clamped 0.5..1.0, so shading cost
  drops with scale² — 0.5 is quarter pixels) and composites back
  upscaled with linear filtering and premultiplied alpha, so
  the `ClearBackground` color/2D backdrop shows through and
  HUD/2D drawn outside the block stays at full resolution. The
  dynamic governor adjusts the scale every 30 frames from the
  frame-time EMA with a hysteresis dead band (down 15% when
  \>10% over budget, up 10% when <75% of budget; frame time
  includes vsync/target-FPS waiting, so the scale only rises
  when frames finish early). Trade-offs: scene sharpness, and
  one fullscreen composite pass — with
  `FLAG_DIRECT_SWAPCHAIN_HINT` the composite quad reintroduces
  a fullscreen pass into the swapchain (sampling the reduced
  target); with MSAA the scene renders MSAA at the reduced size,
  resolves, and composites into the MSAA screen target. Render
  textures (shadow maps) and VR are not scaled. Screenshots are
  the full-resolution composited image (inside the frame, or
  outside it without the direct-swapchain flag). Translucent 3D
  content composites premultiplied — exact for one layer over
  the backdrop, approximate for stacked translucency — and depth
  resets between separate `BeginMode3D` blocks of a frame.

- **Compressed textures and real mipmaps**: ASTC (every 2D
  footprint) and BC/DXT textures upload raw, mip chain included,
  from `.astc`/`.ktx`/`.ktx2` files when the GPU supports the
  format (`LoadTexture`/`LoadTextureFromImage`, helpers
  `astcBlockSize`/`astcFormatForBlockSize`); `GenTextureMipmaps`
  generates the full chain on the GPU for uncompressed textures.
  Samplers now set `maxLod` correctly (32 for
  trilinear/anisotropic and mipmapped rlgl filters, 0 for
  point/bilinear) in every sampler cache — SDL_GPU's default
  `maxLod` 0 clamped sampling to the base level, so mip chains
  used to be dead weight; minified textures now actually sample
  them, which can change (improve) the look of minified
  textured surfaces. Limits: no general ASTC software decoder
  (only constant-color void-extent blocks decode on the CPU as a
  fallback), no ASTC encoding at load time (bake offline), KTX2
  supercompression (zstd/zlib/Basis) is not supported, and
  `GenTextureMipmaps` cannot generate into block-compressed
  textures — bake their chains into the file.

- **Cheap CPU draw state**: pipeline and sampler caches are keyed
  by packed integers (no string built per draw) with a 1-entry
  front cache, view/projection matrices are cached per camera and
  target instead of being rebuilt per mesh, the `matNormal`
  inverse is only computed when the active shader declares that
  uniform, mesh drawing reuses scratch buffers instead of
  allocating per draw, and shader uniform blocks are snapshotted
  once and shared by consecutive draws until a `SetShaderValue*`
  call changes them (a version counter forces a fresh snapshot,
  so mid-frame value changes still affect only later draws).

Behavior changes from this performance work, in one place:
normals/tangents on the static path are normalized snorm8
(1/127 steps); out-of-range-index triangles drop whole on the
static path; `animVertices`/`animNormals` deform lazily (see
GPU skinning above); GPU skinning caps at 128 bones with weights
in 1/255 steps; `gl_InstanceID` is the real instance index;
frustum culling, opaque no-blend and render scale are opt-in
and off by default (culling needs margin for vertex-displacing
shaders, render scale trades scene sharpness and composites
premultiplied); ASTC has no general decoder/encoder and KTX2
supercompression is unsupported; and mipmaps are now actually
sampled (`maxLod` fix), so minified textures can look different
— better — than before.

## API coverage: 100% of the raylib cheat sheet

The complete API reference is **[CHEATSHEET.md](CHEATSHEET.md)**:
every exported function (raylib/rlgl/raymath, rlights, raygui,
reasings, mobile and rayndl's own extensions), type, enum and
constant, with Nim signatures, grouped like the raylib cheatsheet.
It is generated from the sources by
`tools/generate_cheatsheet.py` — rerun that script after any API
change.

rayndl implements **every function in raylib 5.5's `raylib.h`,
`rlgl.h` and `raymath.h`** — the full cheat sheet, not a subset:

```
$ python3 tools/check_api_coverage.py
raylib+rlgl+raymath functions: 880
implemented in rayndl: 880
missing: 0
raylib+rlgl+raymath types/enums: 83 (1 Nim builtin: bool)
implemented in rayndl: 82
missing types: 0
enum values: 415
missing enum values: 0
```

That is 581 raylib + 156 rlgl + 143 raymath functions (880 total), all 82 public types/enums (plus Nim's builtin
`bool`) and all 415 enum values. The script compares the C headers
(expected at `~/workspace/raylib-5.5/src`) against rayndl's exported
Nim names and exits non-zero if anything is missing. C-to-Nim
adaptations keep the same names with Nim types: `seq[...]`/`string`
instead of malloc'd pointers and static buffers (so the `Unload*`
commands simply clear the value), `var` parameters instead of
out-pointers, and `bool` where C returns `int` 0/1. Each module's
header comment documents its adaptations and any platform difference
precisely; the real remaining limitations are listed at the end of
this README.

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
| Android (arm64) | Vulkan | example APK built (3.3 MB, full library included); on-device test pending |

## Modules

Everything is reachable through `import rayndl`; the modules below are
also importable individually as `rayndl/<module>`.

| Module | Contents |
|---|---|
| `types` | raylib types, enums and default colors (`Color`, `Vector2/3/4`, `Camera2D/3D`, `KEY_*`, `FLAG_*`, ...) |
| `window` | window/core, timing, monitors, clipboard, cursor, drawing modes (`BeginDrawing`, `BeginMode2D/3D`, texture/scissor/blend/shader modes), screenshot |
| `input` | keyboard, mouse, touch, gamepad; re-exports `gestures` |
| `gestures` | touch/mouse gesture detection (`GESTURE_TAP`, pinch, swipe, ...), faithful port of rgestures |
| `shapes` | 2D shapes (lines, circles, rectangles, splines, polygons, NPatch via textures) and 2D collisions |
| `images` | CPU images and colors: load/export, generation, manipulation, drawing into images, all uncompressed pixel formats |
| `textures` | GPU textures, render textures, cubemaps, `DrawTexture*`, `DrawBillboard*` |
| `text` | fonts and text (`DrawText*`, `MeasureText*`, `LoadFont*`, glyph atlases) |
| `textutils` | the `Text*` string-management family (exact, no static-buffer truncation) |
| `camera3d` | 3D primitives (`DrawCube`, `DrawSphere`, `DrawGrid`, ...), camera update, world/screen conversion |
| `models` | meshes, materials, models, animations, 3D collisions; `GenMesh*`, `LoadModel`, `DrawModel*` |
| `customshaders` | custom shaders (`LoadShader*`, `BeginShaderMode`, uniforms) and the rlgl blend-factor commands |
| `audio` | audio device, sounds, music streaming, audio streams and processors |
| `coreutils` | file system/paths, compression and encoding, hashes, random, `TraceLog`, dropped files, automation events |
| `raymath` | the complete raymath API: scalar, Vector2/3/4, Matrix and Quaternion math |
| `rlgl` | the complete rlgl API: immediate mode, render batches, vertex buffers/VAOs, textures, framebuffers, shaders and compute (SSBOs) on SDL_GPU |
| `vr` | VR stereo simulator (`VrDeviceInfo`, `VrStereoConfig`, lens distortion pass) |
| `rlights` | lean rlights lighting system (API inspired by Bigfoot71's rlights, MIT): `RLG_*` lights, normal/emission/occlusion maps, shadow mapping, skyboxes — see the rlights section below |
| `raygui` | complete raygui 4.5-dev GUI (`Gui*` controls, styles, icons), ported from raylib's bundled header |
| `reasings` | complete reasings easing functions (`Ease*`, Robert Penner equations) |
| `mobile` | rayndl extension (not raylib API): virtual keyboard on demand, accelerometer/gyroscope, orientation, battery, safe area, keep-screen-awake, vibration — see the mobile section below |
| `backend` | internal SDL_GPU layer: device, batching, pipelines, frame |
| `shaders` | embedded shader blobs (generated) |

### Supported file formats

- **Models** (`LoadModel`, own parsers, no external libraries): OBJ
  (+MTL), glTF 2.0 / GLB (JSON + binary buffers, skins and
  animations), IQM (Inter-Quake Model v2), VOX (MagicaVoxel, incl.
  scene graph) and M3D (Model3D ASCII and binary, incl.
  zlib-compressed). Mesh generation (`GenMeshCube`, `GenMeshSphere`,
  heightmaps, ...) and model animations are included.
- **Audio** (`LoadSound`, `LoadMusicStream`, `LoadWave`): WAV, MP3,
  OGG Vorbis, FLAC, XM and MOD, via the same vendored single-header
  decoders raudio uses (dr_wav/dr_mp3/dr_flac, stb_vorbis, jar_xm,
  jar_mod). Music is decoded incrementally into a ring buffer; sounds,
  music and custom audio streams are mixed by rayndl's own software
  mixer (float32 stereo at 48 kHz) on one SDL audio device stream,
  with per-voice volume/pan/pitch and stream/mix processors.
- **Images/textures**: PNG/JPG/BMP/TGA/GIF/HDR and more via stb_image;
  export to PNG/BMP/TGA/JPG and as C code. Compressed textures
  (DXT/BC, ASTC) upload raw when the GPU supports them (see
  limitations for ETC/PVRT).
- **Fonts**: TTF/OTF via stb_truetype (default, bitmap and SDF
  generation), plus raylib's image/font-atlas formats. The default
  font comes from the system (per-platform search); with no system
  font it falls back to a built-in 8x8 bitmap font (printable ASCII).
- **Shaders** (`LoadShader`/`LoadShaderFromMemory`): raylib-style GLSL
  (see limitations), SPIR-V binary (`.spv`, uniforms reflected),
  MSL source (macOS), DXIL binary and HLSL source via an external
  `dxc`. rlgl compute shaders accept the same formats.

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
(Mesa/RADV/ANV, NVIDIA, or Lavapipe/SwiftShader for GPU-less testing).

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
from the embedded source, and raylib-style GLSL shaders are transpiled
to MSL at runtime.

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
The full library (including the audio decoders) is compiled into
`libmain.so`; the APK is about 3.3 MB, most of it `libSDL3.so`.

## Examples

**All 153 raylib 5.5 examples**, translated to Nim/rayndl with the same
names, logic and comments, in `examples/<category>/`:
core (36), shapes (18), textures (26), text (12), models (22),
shaders (26), audio (7) and others (6) — plus the **8 rlights
examples** in `examples/rlights/` (see the rlights section below), for
153 + 8 translated examples in total, plus rayndl's own
`examples/mobile/mobile_sensors.nim` for the mobile extension. Verify with
`python3 tools/check_examples_coverage.py <raylib-checkout>
<rlights-checkout>` (153/153 raylib and 8/8 rlights, missing 0; the
rlights check is skipped when no rlights checkout is given/found). The
original license headers are preserved in each file.

The example resources (about 39 MB of raylib models, textures, fonts,
sounds and shaders, plus about 49 MB of rlights textures) are not
stored in this repository; fetch them from the official raylib 5.5 tag
and the pinned rlights commit:

```bash
tools/fetch_example_resources.sh
tools/build_examples.sh            # builds everything into build/examples/
cd examples/core && ../../build/examples/core_basic_window
```

Run each example from its category directory so the relative
`resources/...` paths resolve, exactly as with the C originals. On
Windows, download the raylib 5.5 release archive from
https://github.com/raysan5/raylib/releases and copy each
`examples/<category>/resources/` folder into place.

rayndl's own introductory examples live directly in `examples/`:
`basic_window`, `input_keys`, `input_mouse`, `basic_shapes`, `basic_3d`
(cube + grid + orbital camera), `textures`, `audio_sound`,
`models_basic` and `shaders_basic`. `nimble examples` builds those.

**Tech demo** (`examples/others/tech_demo.nim`): a rotating showcase
of the performance work above — one scene per technique, 15 seconds
each, looping: an instanced forest, rlights with moving
shadow-casting lights, transparent smoke billboards, a
frustum-culled city with drawn/culled counters, GPU-skinned
procedural creatures, a heavy 2D HUD, and mipmapped checker
spheres. It is a benchmark **by quantity with a fixed ceiling per
scene** (15,000 trees = 30,000 instances, 8 spot shadow lights
(512 shadow maps; omni lights cost six cast passes each), 5,000
smoke billboards, 5,000 buildings, 250 creatures, 4,000 2D
elements, 150 spheres): each scene starts at 8% of its ceiling
and ramps the quantity up every 0.75 s while the FPS stays at or
above 58, stepping back (x0.8) whenever the FPS drops below 55.
The HUD shows current count, ceiling, maximum reached (the
benchmark result) and FPS; quantity is the only variable (no
quality levels, no render scale, no MSAA — MSAA forced a
full-screen multisample offscreen on mobile and an earlier
full-blast version reset the Android GUI on a Galaxy A17, likely
GPU memory/watchdog; starting low avoids allocating/drawing
everything on the first frame, and the rlights shadow atlas is
created lazily when its scene is first entered). Scene changes,
ramp steps and a 5-second heartbeat go through `TraceLog`, which
is also appended to rayndl's `log.txt` (on Android:
`Android/data/<package>/files/log.txt`).
SPACE/RIGHT/tap/click skips a scene. Everything is procedural, no
external assets. Build and run it like any example
(`nim c -d:release -o:build/examples/tech_demo
examples/others/tech_demo.nim`), or as an Android APK with
`EXAMPLE_MAIN=examples/others/tech_demo.nim
OUTPUT_APK=rayndl-tech-demo.apk VERSION_CODE=2 VERSION_NAME=1.1
android/build.sh`.

## Lighting with rlights

rayndl includes **rlights**, a lean lighting system whose public
API is inspired by **Le Juez Victor's
([Bigfoot71](https://github.com/Bigfoot71/rlights))** `rlights.h`
(MIT license). It is a from-scratch reimplementation for the
SDL_GPU backend, validated on a Galaxy A17 (Mali-G68): the
original's heavy PBR shader (13 samplers, parallax, irradiance
convolution) does not run well on tile-based mobile GPUs, and its
GLSL cannot load on Android (no `glslc` on the device). The
`RLG_*` names/signatures are kept, so existing code keeps working;
the internals are the approach that runs fast on a phone:

- **Three small shaders** (model, depth, skybox) in GLSL 450
  (`src/rayndl/rlights_shaders/`), embedded as **precompiled
  SPIR-V** (`src/rayndl/rlightsshaders.nim`, regenerated by
  `tools/build_rlights_shaders.sh`). No shader compiler is needed
  on the device. On Metal (macOS) SPIR-V cannot load, so
  `RLG_DrawModel` falls back to rayndl's CPU-lit `DrawModel`
  (known limitation).
- **Directional, omni-directional (point) and spotlight** lights
  (`RLG_DIRLIGHT`, `RLG_OMNILIGHT`, `RLG_SPOTLIGHT`), up to
  `RLG_MAX_LIGHTS_PER_MATERIAL` (8) per material, with position,
  direction/target, color, energy, specular, size, inner/outer
  cutoff, distance and attenuation properties (`RLG_LIGHT_*`).
  Lighting is diffuse + Blinn specular + ambient.
- **Material maps**: albedo, normal, occlusion and emission are
  sampled (5 fragment samplers total, including the shadow
  atlas); metalness/roughness *values* modulate the specular.
  Enable maps with `RLG_UseMap`, or set scene-wide defaults with
  `RLG_UseDefaultMap` / `RLG_SetDefaultMap`. Parallax, height,
  cubemap/irradiance/prefilter/BRDF maps and parallax layers are
  kept as stored state / documented no-ops.
- **Shadow mapping** per light (`RLG_EnableShadow`,
  `RLG_UpdateShadowMap` with a cast callback, `RLG_CastModel`):
  one atlas render texture, depth in the R channel, PCF 3x3,
  tight directional ortho frustum (`RLG_LIGHT_SIZE` = half-extent
  in meters, default 10), spot perspective and omni 3x2 face
  blocks. Update every shadow light each frame; the first update
  of a frame clears the atlas.
- **Skyboxes** (`RLG_LoadSkybox`, `RLG_LoadSkyboxHDR`,
  `RLG_DrawSkybox`): cubemap-layout images sample a real cubemap,
  panoramas sample equirectangularly in the shader; there is no
  irradiance convolution (`irradiance` aliases `cubemap`).
- **Custom shader code** (`RLG_SetCustomShaderCode` with
  `RLG_SHADER_MODEL`, `RLG_SHADER_DEPTH`, `RLG_SHADER_SKYBOX`)
  must follow the lean uniform/sampler layout documented in
  `src/rayndl/rlights_shaders/` (see
  `examples/rlights/shaders/lean/`).

Usage mirrors the C library: create a context, make it current,
configure lights/maps, then draw models with `RLG_DrawModel` instead of
`DrawModel`, telling rlights where the camera is each frame:

```nim
import rayndl

proc run() =
  InitWindow(800, 600, "basic lighting")
  var camera = Camera3D(position: vec3(2, 2, 2), target: vec3(0, 0, 0),
                        up: vec3(0, 1, 0), fovy: 45,
                        projection: CAMERA_PERSPECTIVE.ord)

  let rlgCtx = RLG_CreateContext()
  RLG_SetContext(rlgCtx)

  RLG_UseLight(0, true)
  RLG_SetLightType(0, RLG_OMNILIGHT)
  RLG_SetLightXYZ(0, RLG_LIGHT_POSITION, 2, 2, 2)
  RLG_SetLightXYZ(0, RLG_LIGHT_COLOR, 0.5, 0.0, 1.0)

  var cube = LoadModelFromMesh(GenMeshCube(1, 1, 1))
  SetTargetFPS(60)
  while not WindowShouldClose():
    UpdateCamera(camera, CAMERA_ORBITAL.ord)
    RLG_SetViewPositionV(camera.position)
    BeginDrawing()
    ClearBackground(BLACK)
    BeginMode3D(camera)
    RLG_DrawModel(cube, Vector3Zero(), 1, WHITE)
    EndMode3D()
    EndDrawing()
  UnloadModel(cube)
  RLG_DestroyContext(rlgCtx)
  CloseWindow()

rayndlMain: run()
```

API summary (same names as `rlights.h`): context —
`RLG_CreateContext`, `RLG_DestroyContext`, `RLG_SetContext`,
`RLG_GetContext`; view/ambient — `RLG_SetViewPosition(V)`,
`RLG_GetViewPosition`, `RLG_SetAmbientColor`, `RLG_GetAmbientColor`,
`RLG_SetParallaxLayers`, `RLG_GetParallaxLayers`; maps — `RLG_UseMap`,
`RLG_IsMapUsed`, `RLG_UseDefaultMap`, `RLG_SetDefaultMap`,
`RLG_GetDefaultMap`, `RLG_IsDefaultMapUsed`; lights — `RLG_UseLight`,
`RLG_IsLightUsed`, `RLG_ToggleLight`, `RLG_SetLightType`,
`RLG_GetLightType`, `RLG_SetLightValue`, `RLG_SetLightXYZ`,
`RLG_SetLightVec3`, `RLG_SetLightColor`, `RLG_GetLightValue`,
`RLG_GetLightVec3`, `RLG_GetLightColor`, `RLG_LightTranslate(V)`,
`RLG_LightRotateX/Y/Z`, `RLG_LightRotate`, `RLG_SetLightTarget(V)`,
`RLG_GetLightTarget`; shadows — `RLG_EnableShadow`,
`RLG_DisableShadow`, `RLG_IsShadowEnabled`, `RLG_SetShadowBias`,
`RLG_GetShadowBias`, `RLG_UpdateShadowMap`, `RLG_GetShadowMap`,
`RLG_CastMesh`, `RLG_CastModel`, `RLG_CastModelEx`; drawing —
`RLG_DrawMesh`, `RLG_DrawModel`, `RLG_DrawModelEx`; skybox —
`RLG_LoadSkybox`, `RLG_LoadSkyboxHDR`, `RLG_UnloadSkybox`,
`RLG_DrawSkybox`; shaders — `RLG_SetCustomShaderCode`, `RLG_GetShader`.
Types/enums: `RLG_Context`, `RLG_Skybox`, `RLG_LightType`,
`RLG_Shader`, `RLG_LightProperty`, `RLG_ShaderLocationIndex`.

All **8 rlights examples** live in `examples/rlights/` with the
same names and intent: `basic`, `bump` (normal mapping),
`emission`, `external` (lean custom shader code loaded from
`shaders/lean/`), `lights` (multiple lights, metalness/roughness
keys), `pbr` (map preview; metalness/roughness textures are not
sampled by the lean shader), `shadow` and `skybox`. Their
resources are fetched by `tools/fetch_example_resources.sh` into
`examples/rlights/resources/`; build with
`tools/build_examples.sh rlights` and run from `examples/rlights/`
so the relative paths resolve:

```bash
tools/build_examples.sh rlights
cd examples/rlights && ../../build/examples/basic
```

Two adaptations versus the C originals, documented in the files:
`RLG_MAX_LIGHTS_PER_MATERIAL` is fixed at 8 in rayndl, so `lights`
(4) and `shadow` (2), which `#define` it smaller, simply use that
many of the lights; and `external` loads the lean shader pair from
`shaders/lean/` instead of the original PBR shader.

The rlights API is inspired by rlights.h, Copyright (c) 2024
Le Juez Victor (Bigfoot71), MIT license — see
https://github.com/Bigfoot71/rlights. The examples keep the
original copyright/license header.

## Mobile extension

raylib has no mobile API, so rayndl adds one small extension module,
`mobile` (prefix `Mobile*`, not part of the raylib API), for the
things a phone game needs and SDL3 already exposes:

- **Virtual keyboard on demand**: the on-screen keyboard never opens
  by itself at startup (text input stays active for physical
  keyboards, so `GetCharPressed` works everywhere);
  `ShowMobileKeyboard()` / `HideMobileKeyboard()` /
  `IsMobileKeyboardShown()` control it explicitly.
- **Sensors**: `GetMobileAccelerometer()` (m/s², gravity included)
  and `GetMobileGyroscope()` (rad/s), with availability checks.
- **Device**: `GetMobileOrientation()`, `GetMobileBatteryInfo()`
  (state/percent/seconds), `GetMobileSafeArea()` (notch and rounded
  corners), `SetMobileKeepScreenAwake(bool)` and
  `VibrateMobile(ms, strength)` (Android vibrator via SDL haptics;
  the example APK declares the `VIBRATE` permission).
- `IsMobilePlatform()` / `GetMobilePlatformName()`.

On desktop every function reports unavailable honestly
(false / zero vector / unknown / -1) instead of crashing, so the
same code runs everywhere. See `examples/mobile/mobile_sensors.nim`.

## Tests and coverage

```bash
python3 tools/check_api_coverage.py   # 880/880 functions, types, enum values
nim c -r tests/test_rayndl.nim        # one test file
```

The suite is eighteen files in `tests/` (the original eleven plus
`test_rlights`, `test_raygui`, `test_reasings`, `test_mobile`,
`test_culling`, `test_astc_mipmap` and `test_perf_final`),
1,625 checks in total at the time of writing. Coverage scripts:
`tools/check_raygui_coverage.py` (57/57), `check_reasings_coverage.py`
(28/28) and `check_rlights_coverage.py` (58/58).
Math/CPU asserts always run; with a GPU available (Vulkan/Metal) the
tests also draw 2D/3D scenes and check pixels (depth, scissor, render
texture, text, screenshot, custom shaders, rlgl compute, ...).
Headless, for example with SwiftShader:

```bash
export LD_LIBRARY_PATH=$PWD/build/sdl-linux   # a local SDL3 build
export VK_ICD_FILENAMES=/opt/meta-chromium/vk_swiftshader_icd.json
export SDL_AUDIODRIVER=dummy                  # audio tests, no device
for t in tests/test_*.nim; do
  n=$(basename $t .nim)
  nim c --hints:off -o:build/tests/$n $t && xvfb-run -a ./build/tests/$n
done
```

Without a GPU the visual parts print `SKIP` instead of pretending they
tested. CI (`.github/workflows/ci.yml`) builds examples and tests on
Linux, Windows and macOS, and produces the APK in the Android job.

## Known limitations

These are platform limits of SDL_GPU/Vulkan/Metal, not missing API:
every command exists and does the closest real equivalent, logging a
clear error where no equivalent exists. Each module's header comment
has the precise details.

- **GLSL shaders on Vulkan need an external compiler.** SDL_GPU has no
  GLSL compiler (Vulkan wants SPIR-V, Metal wants MSL, D3D12 wants
  DXIL) and vendoring glslang would add several MB. rayndl transpiles
  the documented raylib-style GLSL subset: on Metal to MSL source
  (works everywhere the Metal backend runs), on D3D12 to HLSL plus an
  external `dxc`, and on Vulkan to GLSL 450 compiled with an external
  `glslc`/`glslangValidator` when one is found (`$RAYNDL_GLSLC`, PATH,
  or the Android NDK shader-tools). That covers development machines;
  on a device without a compiler (an Android phone) GLSL loading
  fails with a logged error telling you to precompile to `.spv` at
  build time and ship the binary — SPIR-V (and MSL/DXIL) shaders load
  everywhere with no compiler. Unsupported GLSL constructs
  (textureSize/texelFetch, sampler arrays, struct uniforms, dynamic
  loop indexing of uniforms, vertex texture fetch; on Metal, helper
  functions referencing uniforms/samplers) also fail with a clear
  error instead of silently misrendering. The same policy applies to
  rlgl GLSL compute shaders.
- **ETC1/ETC2/PVRT compressed textures** have no SDL_GPU format and
  fail with a logged error (id 0). DXT1/3/5 and ASTC upload raw as
  BC1/2/3 / ASTC when the GPU supports them. CPU manipulation of
  compressed image data is not supported (same as raylib).
- **Anisotropic filtering degrades to trilinear** while the device is
  created with the optional anisotropy feature disabled (for GPUs
  like Mali-G68; SDL asserts if a sampler asks for anisotropy the
  device was created without). `SetTextureFilter` and
  `rlTextureParameters` probe the device and degrade gracefully.
  Mirror-clamp wrap maps to mirrored repeat (SDL_GPU has no
  mirror-clamp).
- **rlgl multiple render targets and stencil**: framebuffers are
  attachment sets rendered through the backend (color channel 0 +
  depth; cubemap faces and mip levels are real render targets), but
  `rlActiveDrawBuffers > 1` is recorded with only channel 0 rendered
  (the backend pipeline has a single color target, so deferred
  shaders writing several outputs do not work), and stencil
  attachments are recorded but not rendered into (the depth format
  has no stencil and rlgl exposes no stencil state). Binding an SSBO
  for a *graphics* shader is likewise recorded but not visible to it
  (compute passes work; the raylib Game-of-Life fragment-SSBO read
  does not). Smooth lines have no SDL_GPU equivalent (state tracked;
  MSAA is the available antialiasing) and wireframe/point mode is
  emulated on the CPU, because Vulkan line fill needs the
  `fillModeNonSolid` feature that some target devices lack.
- **Model lighting is on the CPU.** The batch carries clip position +
  color + uv (no normals in the shader), so meshes are lit per vertex
  (`ambient + diffuse * max(dot(normal, lightDir), 0)`, fixed light
  direction) and multiplied by material diffuse color, vertex color,
  tint and diffuse texture. Specular/normal/roughness maps are stored
  in the material but do not affect the default rendering; use a
  custom shader for real lighting. `UploadMesh` validates and assigns
  ids but creates no GPU buffers (vertices are batched on the CPU
  every frame, so drawing works with or without it).
- **SDF fonts need an SDF shader to look right** (as in raylib):
  `FONT_SDF` glyphs are generated correctly, but rayndl's text shader
  samples the atlas as alpha, so an SDF font drawn directly looks
  bloated; draw it through a custom SDF shader.
- **Vertex shader inputs**: positions are transformed on the CPU, so
  custom vertex shaders receive clip-space `vertexPosition` and `mvp`
  (and `matModel`/`matView`/`matProjection`/`matNormal`) default to
  identity — set them with `SetShaderValueMatrix` if needed.
  `vertexNormal`/`vertexTangent` read as zero (the batcher has no such
  attribute). DXIL shaders have no name reflection, so
  `GetShaderLocation` returns -1 there (the shader still runs;
  Windows forces Vulkan anyway, so SPIR-V is the practical path).
- **VR is a simulator** (as in raylib): side-by-side stereo with lens
  distortion, no headset runtime. rayndl's `BeginVrStereoMode` /
  `EndVrStereoMode` pair already includes the distortion pass (raylib
  leaves it to the user); scissor rectangles are not eye-aware inside
  VR mode, and only one VR mode can be active at a time.
- Projection happens on the CPU and vertices go in clip space;
  colors/UVs are interpolated with perspective correction by the GPU.
  3D solids use simple per-face shading (as raylib does without
  lighting). `ClearBackground` after something was already drawn in
  the same segment clears the color with a fullscreen quad, but does
  not clear depth in that case.
- `GetMonitorPhysicalWidth/Height` are estimates (~96 dpi adjusted by
  the display scale): SDL3 does not expose the monitor's physical
  size directly.
- The fallback bitmap font (no system font) covers printable ASCII
  only.
- Audio callbacks run on the audio thread under the mixer lock: they
  must not call rayndl audio functions or allocate Nim GC memory
  unsafely. `LoadWave` normalizes to 16-bit samples (as raudio does
  for mp3/ogg/flac; a wav's original bit depth is not preserved).

## Layout

```
src/rayndl.nim            public API (re-exports every module)
src/rayndl/types.nim      raylib types, enums and colors
src/rayndl/backend.nim    SDL_GPU: device, batching, pipelines, frame
src/rayndl/window.nim     window, timing, drawing modes, screenshot
src/rayndl/input.nim      keyboard, mouse, touch, gamepad
src/rayndl/gestures.nim   gesture detection (re-exported via input)
src/rayndl/shapes.nim     2D shapes and collisions
src/rayndl/images.nim     CPU images and colors (stb_image)
src/rayndl/textures.nim   GPU textures, render textures, billboards
src/rayndl/text.nim       fonts and text (stb_truetype)
src/rayndl/textutils.nim  Text* string management
src/rayndl/camera3d.nim   3D primitives and camera
src/rayndl/models.nim     meshes, materials, models, animations
src/rayndl/customshaders.nim  custom shaders (GLSL/SPIR-V/MSL/DXIL)
src/rayndl/audio.nim      sounds, music, audio streams (own mixer)
src/rayndl/coreutils.nim  files, compression, hashes, automation
src/rayndl/raymath.nim    complete raymath API
src/rayndl/rlgl.nim       complete rlgl API on SDL_GPU
src/rayndl/vr.nim         VR stereo simulator
src/rayndl/rlights.nim    rlights lighting (RLG_* API, Bigfoot71 MIT)
src/rayndl/raygui.nim     complete raygui GUI (Gui* API)
src/rayndl/reasings.nim   complete reasings easing functions (Ease*)
src/rayndl/mobile.nim     mobile extension (keyboard, sensors, battery)
src/rayndl/shaders.nim    embedded shader blobs (generated)
src/rayndl/vendor/        stb_*, dr_libs, jar_xm/mod, miniz (see below)
shaders/                  GLSL/MSL/HLSL shader sources
tools/build_shaders.sh    regenerates the blobs (glslc + dxc)
tools/check_api_coverage.py  880/880 API coverage check
examples/  tests/  android/
```

## License

MIT — see [LICENSE](LICENSE). The vendored libraries keep their own
licenses (in the files themselves): stb_image, stb_image_write,
stb_truetype and stb_vorbis are public domain; dr_wav, dr_mp3 and
dr_flac are public domain / MIT-0; jar_mod is public domain (CC0),
jar_xm is WTFPL; miniz is MIT (see `src/rayndl/vendor/miniz_LICENSE.txt`).
raylib is by Ramon Santamaria and contributors (zlib); rayndl is an
independent reimplementation of the API. The `raygui` and `reasings`
modules are ports of raylib's bundled raygui (Ramon Santamaria,
zlib/libpng) and reasings (Robert Penner easing equations) headers,
with credits preserved in the module headers. rlights
(the `rlights` module and the `examples/rlights/` examples) is
Copyright (c) 2024 Le Juez Victor (Bigfoot71),
https://github.com/Bigfoot71/rlights, MIT license.
