# rayndl on the web (WebGPU)

rayndl runs in the browser through SDL_GPU's **WebGPU** backend
(SDL preview-3.5.2, the beta preview of SDL 3.6) compiled to
WebAssembly with Emscripten. There is **no WebGL/OpenGL/GLES path**:
the web SDL build is configured with `SDL_OPENGL=OFF`,
`SDL_OPENGLES=OFF` and `SDL_RENDER=OFF`, the GPU driver is forced to
`"webgpu"`, and every embedded shader has a WGSL variant. If the
browser has no WebGPU, `InitWindow` fails with a clear log instead
of silently falling back to WebGL.

## Quick start

```sh
tools/build_web.sh examples/others/tech_demo.nim build/web
python3 -m http.server -d build/web 8000
# open http://localhost:8000/tech_demo.html in a WebGPU browser
```

`tools/build_web.sh [example.nim] [output-dir]` does everything:

1. Ensures an Emscripten SDK. If `emcc` is on PATH or `$EMSDK`
   points at an SDK it uses that; otherwise it clones and installs
   emsdk under `$RAYNDL_WEB_HOME/emsdk`
   (default `~/.cache/rayndl-web/emsdk`).
2. Ensures SDL preview-3.5.2 built statically for wasm with the
   WebGPU backend (cached under `$RAYNDL_WEB_HOME`).
3. Compiles the Nim program (`-d:emscripten --cpu:wasm32
   --threads:off`, emcc/em++ as C compiler/linker) and links it
   against `libSDL3.a` with `--use-port=emdawnwebgpu`,
   `-sASYNCIFY=1`, `-sALLOW_MEMORY_GROWTH=1`,
   `-sMAXIMUM_MEMORY=1gb`, `-sSTACK_SIZE=1mb`.
4. Preloads `resources/` next to the source file into the
   Emscripten filesystem at `/resources` when that directory
   exists, so `LoadTexture("resources/...")` keeps working.

### The one-time cost

Steps 1–2 download and compile a toolchain plus SDL once: several
minutes and roughly 1–2 GB of cache. That is the price of the web
target and it is paid by whoever builds for web, once per machine
(or once per CI cache). After that, each program build is a normal
Nim compile. Nothing web-related is needed for desktop/Android
builds.

## Why Asyncify is mandatory

SDL's WebGPU backend refuses to create a device unless the program
was linked with Asyncify (`"SDL was not linked with Asyncify! The
SDLGPU WebGPU backend requires Asyncify."`). WebGPU device/adapter
requests are asynchronous in the browser; Asyncify lets SDL's
synchronous C API block on them. The upside: your normal raylib
loop works unchanged —

```nim
InitWindow(1280, 720, "game")
while not WindowShouldClose():
  BeginDrawing()
  # ...
  EndDrawing()
CloseWindow()
```

No callback inversion, no `emscripten_set_main_loop` in user code.
The downside is wasm size (Asyncify instruments the call graph)
and some performance overhead versus a callback loop.

## Shaders

- All embedded rayndl shaders (default 2D/3D, static/instanced/
  skinned variants, quad/SDF, VR distortion) and the lights module
  (lit/depth, instanced variants, dynamic light SSBO, shadow atlas,
  fog, hemisphere ambient, vertex wind) ship WGSL twins in
  `shaders/*.wgsl`, embedded by `tools/build_shaders.sh` /
  `tools/build_lights_shaders.sh`. Users need no shader compiler.
- Custom shaders: WGSL source (`.wgsl` or `@vertex`/`@fragment`
  markers) is accepted with reflection for uniforms, samplers,
  storage buffers and vertex attributes. Raylib-style GLSL is
  transpiled to WGSL for the documented subset (see the header of
  `src/rayndl/customshaders.nim`); unsupported constructs log a
  clear error and the shader fails to load instead of
  misrendering. SPIR-V/MSL/DXIL binaries do not run on WebGPU —
  ship GLSL or WGSL source for web.
- SDL_GPU WGSL binding convention: vertex group 0 = samplers/
  storage, group 1 = uniforms; fragment group 2 = samplers/
  storage, group 3 = uniforms. Sampled textures come first in
  binding order, followed by their samplers.
- rlgl compute: WGSL compute source (`@compute`) is accepted;
  GLSL compute needs a SPIR-V device and logs a clear error on web.

## Input, audio, filesystem, fonts

- Keyboard, mouse, touch and gamepad come through SDL's Emscripten
  drivers; rayndl's input API is unchanged. Browsers require a
  user gesture for pointer lock and fullscreen — call
  `ToggleFullscreen()` / cursor capture from an input handler,
  not at startup.
- Audio uses SDL's Emscripten audio driver. Browsers block audio
  until the first user gesture; start playback after a click/key.
- The filesystem is Emscripten's in-memory FS. Assets arrive via
  `--preload-file` (the build script does this for `resources/`);
  files written at runtime do not persist across reloads unless
  you mount IDBFS yourself. Save data should use
  `LoadFileData`/`SaveFileData` on preloaded paths or your own JS
  bridge.
- The default font is the embedded "Rayndl Default Sans" (a 23 KB
  Latin subset of Liberation Sans, SIL OFL 1.1), the same as on
  every other platform — no system fonts are needed or consulted,
  which suits the browser sandbox. `LoadFont` from preloaded
  assets works as usual for your own text.
- Window resize follows the canvas; `FLAG_WINDOW_RESIZABLE` maps
  to SDL's resizable canvas behavior. The generated HTML shell is
  Emscripten's default — replace it with your own page that loads
  the `.js`/`.wasm` (and `.data` when assets are preloaded) for a
  real site. Serve over HTTP(S): `file://` will not work, and
  WebGPU requires a secure context (HTTPS or localhost).

## Browser support

WebGPU ships in Chrome/Edge and is rolling out in Firefox/Safari;
coverage and feature levels vary. rayndl logs the SDL_GPU driver
(`webgpu`) and swapchain format at startup — check the browser
console first when something does not draw. Headless/software
WebGPU (SwiftShader) is useful for smoke tests but is not proof of
real-GPU behavior.

## Examples on web

Verified building for web: tech demo, basic window/shapes/3D,
lights example, audio sound, shaders basic, textures. Examples
that depend on desktop-only behavior (drag-and-drop files,
clipboard, VR, mobile sensors, OpenGL interop) are excluded from
the web CI job; most other examples build unchanged once their
`resources/` are fetched (`tools/fetch_example_resources.sh`) and
preloaded by the build script.

## CI

The `web` job builds the examples above compile-only and uploads
`rayndl-examples-web.zip` (html/js/wasm). Runners have no WebGPU
GPU, so CI does not run them.

## Troubleshooting

- **Black page, console says no WebGPU**: use a current
  Chrome/Edge, enable WebGPU if your browser gates it, and serve
  over HTTPS/localhost.
- **`SDL was not linked with Asyncify`**: link with
  `-sASYNCIFY=1` (the build script does).
- **Undefined `wgpu*` symbols**: link with
  `--use-port=emdawnwebgpu` and use `em++` as the linker.
- **`--shared-memory is disallowed`**: do not build with threads;
  rayndl web builds use `--threads:off`.
- **Assets not found**: check the preload log line from the build
  script and that paths start with `resources/`.
- **Canvas freezes on the previous frame after a storage buffer
  was bound** (e.g. entering a `DrawWithLights` scene after other
  scenes): SDL 3.5.2's WebGPU backend does not clear storage
  buffer bindings on pipeline bind, so the lights SSBO leaked
  into later draws, the inferred bind group layout changed shape
  under already-created pipelines, and every command buffer of
  that scene was invalid. rayndl works around it by binding a
  dummy storage buffer in both stages for every draw that has no
  real one, so every pipeline layout includes the storage entry
  from birth. No action needed; do not remove the dummy binds
  until SDL clears storage buffers like its compute path does.
