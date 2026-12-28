# Lights

`lights` is rayndl's own light and shadow module (a rayndl
extension, not raylib API). It is deliberately simplified and
kept small: hemisphere ambient light plus **one unified
light type**.
A single `Light` value behaves as a point light, a spot light
(cone), or a directional "sun" depending on its `kind`, and
any directional or spot light can cast shadows — up to
`MaxShadowLights` (4) at once.

There is exactly one lights API. There are no separate sun /
point / spot command families and no compatibility wrappers:
every light is created the same way, stored in the same list,
uploaded in the same buffer, and evaluated in the same shader
loop.

The shading model is Lambert diffuse plus a small Blinn
specular term, with the material diffuse texture respected.
No PBR, no normal maps, no deferred pass. It does not try to
be a full lighting system; it is the simple version that works
correctly on a phone (developed and verified on a Galaxy A17,
Mali-G57 MC2, Android Vulkan).

## Quick start

```nim
import rayndl

InitWindow(1280, 720, "lights")
InitLights()                       # once, after InitWindow
SetAmbientLight(WHITE, 0.25)

let sun   = AddLight(SunLight(vec3(-0.45, -1, -0.3), WHITE, 1.0))
let lamp  = AddLight(PointLight(vec3(3, 2, 0), ORANGE, 1.5, 12))
let flash = AddLight(SpotLight(camera.position, forward, WHITE,
                     2.4, 32, 16, 27, shadows = true))

while not WindowShouldClose():
  # Move lights by replacing them (cheap, per frame is fine):
  SetLight(lamp, PointLight(vec3(3, 2, 0), ORANGE, 1.5, 12))

  BeginDrawing()
  ClearBackground(SKYBLUE)
  DrawWithLights(camera):          # shadow passes + lit pass
    DrawModel(ground, vec3(0, 0, 0), 1, WHITE)
    DrawModel(cube, vec3(0, 1, 0), 1, RED)
    DrawCube(vec3(-2, 1, 2), 2, 2, 2, GREEN)  # primitives work too
  EndDrawing()

CloseLights()
CloseWindow()
```

That is the whole shape of the API:

1. `InitLights()` once after `InitWindow`.
2. `AddLight(...)` for each light; keep the returned index.
3. `SetLight(index, ...)` whenever a light moves or changes.
4. Draw the lit scene inside `DrawWithLights(camera): ...`.
5. `CloseLights()` at the end (optional but tidy).

## The unified light

### Presets

Three preset constructors build a `Light` in one line. They
are plain functions returning a value; nothing is registered
until you pass the value to `AddLight`.

```nim
proc PointLight(position: Vector3, color: Color,
                intensity: float32, range: float32): Light

proc SpotLight(position: Vector3, direction: Vector3,
               color: Color, intensity: float32,
               range: float32, innerAngleDeg: float32,
               outerAngleDeg: float32,
               shadows: bool = false): Light

proc SunLight(direction: Vector3, color: Color,
              intensity: float32,
              shadows: bool = true): Light
```

- **Point light** — shines in every direction from `position`,
  fading to zero at `range` meters. Point lights never cast
  shadows (omni shadows need 6 passes; not worth it on a
  phone — see Limitations).
- **Spot light** — like a point light, but only inside a cone
  along `direction`. Full brightness inside `innerAngleDeg`
  (a half-angle, measured from the cone axis), smooth falloff
  to zero at `outerAngleDeg`. Pass `shadows = true` for a
  shadow-casting spot (a flashlight that shadows the room).
- **Sun light** — directional: `direction` is the way the
  light shines (from the sun toward the scene), the same for
  every pixel, with no distance attenuation. Shadows are on
  by default. A second sun, a moon, or a fill light is just
  another directional light:

  ```nim
  let sun  = AddLight(SunLight(vec3(-0.45, -1, -0.3), WHITE, 1.0))
  let sun2 = AddLight(SunLight(vec3(0.5, -1, 0.3), SKYBLUE, 0.7))
  let moon = AddLight(SunLight(moonDir, paleBlue, 0.3,
                               shadows = false))
  ```

Directions are normalized for you. `intensity` is a plain
multiplier on the color; values around 1.0 are a sane start,
ambient around 0.15–0.35.

### The full object

When a preset is not enough, fill the `Light` object directly.
Every field the presets set is public:

```nim
type LightKind = enum
  lkPoint        # position + range, shines everywhere
  lkSpot         # position + range + cone along direction
  lkDirectional  # direction only, no attenuation (a "sun")

type Light = object
  kind: LightKind
  position: Vector3      # point/spot position
  direction: Vector3     # way it shines (spot/directional)
  color: Color
  intensity: float32
  range: float32         # point/spot reach; <= 0 turns it off
  innerAngleDeg: float32 # spot cone full-brightness half-angle
  outerAngleDeg: float32 # spot cone zero half-angle
  shadows: bool          # cast shadows (spot/directional only)
```

For example, a spot that later becomes a point light is a
`SetLight` with a different `kind` — indices and identity do
not change:

```nim
var torch = SpotLight(pos, dir, ORANGE, 2.0, 18, 20, 35)
let i = AddLight(torch)
# ... later, the torch is dropped and glows in all directions:
torch.kind = lkPoint
SetLight(i, torch)
```

### Managing lights

```nim
proc AddLight(light: Light): int
proc SetLight(index: int, light: Light)
proc RemoveLight(index: int)
proc ClearLights()
proc GetLightCount(): int
proc GetActiveLightCount(): int
proc GetCulledLightCount(): int
proc SetLightCullingDistance(maxDistance: float32)
proc SetLightFadeDistance(fadeDistance: float32)
```

- `AddLight` returns a stable index. There is **no cap** and
  no capacity to declare: lights live in a dynamic SSBO (see
  How it works) that grows by doubling as needed. Add lights
  whenever you want, as many as you want — but see Cost.
- `SetLight` replaces a light wholesale: move it, recolor it,
  change its kind, toggle its shadows. Calling it every frame
  for moving lights is the intended pattern. It also revives
  a removed index.
- `RemoveLight` removes one light; every other index stays
  valid (removed slots are tombstones internally).
- `ClearLights` removes all of them.
- Turning a point/spot light off without removing it: give it
  `range <= 0`. It is not uploaded at all.
- `GetLightCount` counts the currently registered lights.
- **CPU light culling is automatic.** Each `DrawWithLights`
  tests every local light's reach (sphere, or the spot cone's
  bounding sphere) against the camera frustum and uploads
  only the survivors to the SSBO — a culled light costs zero
  per pixel, not one rejected shader iteration. Directional
  and shadow-casting lights always upload (a caster outside
  the camera can still shadow into view).
  `GetActiveLightCount` / `GetCulledLightCount` report the
  last pass, e.g. for a HUD. `SetLightCullingDistance(m)`
  optionally also culls local lights whose reach starts
  farther than `m` from the camera (0 = off, the default).
- **Light LOD fade is opt-in.** `SetLightFadeDistance(m)`
  fades local lights out (intensity and effective range
  shrink together, starting at 60% of `m`) and culls them
  beyond `m`, so distant torches stop costing per pixel
  without popping. Directional/shadow lights are exempt.
- In the shader, directional and local lights run in
  separate loops (directionals lead the SSBO), shadow PCF
  is skipped where the diffuse term is negligible, and the
  specular term is gated the same way.

### Ambient light

```nim
proc SetAmbientLight(color: Color, intensity: float32)
proc SetAmbientLight(skyColor, groundColor: Color,
                     intensity: float32)
```

Ambient light, so shadowed and back-facing surfaces are not
pure black. The three-argument form is a hemisphere ambient:
up-facing surfaces take `skyColor`, down-facing ones
`groundColor`, and sides mix by the normal's Y — cheap
outdoor ambience with volume, one mix per lit pixel and no
extra pass. The two-argument form is the flat special case
(sky and ground the same color). Default is flat white at
0.25.

### Fog

```nim
proc SetFog(color: Color, density: float32)
proc SetFog(color: Color, startDistance, endDistance: float32)
proc ClearFog()
proc IsFogEnabled(): bool
proc SetFogCullingEnabled(enabled: bool) # default true
proc IsFogCullingEnabled(): bool
proc GetFogDrawnCount(): int
proc GetFogCulledCount(): int
```

Distance fog in the lit pass only: pixels mix toward `color`
by camera distance. The two-argument form is exponential
(`1 - exp(-density * distance)`; density 0.02 is ~63% fog at
50 m), the three-argument form is linear (none up to
`startDistance`, full color at `endDistance`). Clear the
background with the same color so the horizon matches. Fog
is off by default and costs one distance + mix per lit
pixel; shadow passes are unaffected.

**Fog culling is automatic while fog is on.** In the lit
pass, models, meshes, instances (per instance) and solid
primitives (`DrawCube`, `DrawSphere`, `DrawCylinder`,
`DrawPlane`, `DrawCapsule`) whose bounding sphere's nearest
point is past the fog cutoff — the linear `endDistance`,
or the 99.5% distance for exponential fog — are skipped:
they would render as pure fog color, so the image does not
change and the draw costs nothing. Shadow passes never
fog-cull (a far caster can still shadow into view), lights
keep their own CPU culling, and wires/points, billboards,
lines and animated meshes are not fog-culled.
`SetFogCullingEnabled(false)` opts out (debugging,
side-effect draws, custom shaders that replace the lights
shader and ignore fog). `GetFogDrawnCount` /
`GetFogCulledCount` report the gated draws of the last lit
pass; with fog off or culling opted out, everything gated
counts as drawn.

### Wind

```nim
proc SetWind(strength: float32 = 0.2, speed: float32 = 1.5,
             direction: Vector2 = vec2(1, 0),
             height: float32 = 4.0)
proc ClearWind()
proc IsWindEnabled(): bool
```

Vertex wind sway inside `DrawWithLights`: vertices displace
horizontally by a sine of time and world position, weighted
by world height — pinned at y = 0, full sway at `height`
meters, smoothstep between — so trunks and poles stay planted
while canopies, grass tips and flags move. `strength` is the
sway amplitude in meters at full height, `direction` the
world XZ direction it blows toward (normalized for you),
`speed` the sway rate. A slow gust breathes the amplitude, a
perpendicular flutter breaks the metronome, and phase varies
with world position so instances never sway in sync.

The shadow pass runs the identical displacement with the
identical frame time, so shadows sway with the geometry
(the opt-in shadow cache is bypassed while wind is on, since
casters move every frame). Cost is one sine per vertex in
passes that already run — no extra pass, no offscreen, direct
swapchain untouched. Off by default; `ClearWind()` turns it
back off. It lives in `lights` because the lit and shadow
vertex shaders are the ones that draw the scene; a separate
module could not reach them.

Notes: the weight is world height, so geometry whose base is
not near y = 0 sways more rigidly; normals are not recomputed
(sway is small); the model-space conversion is exact for
rotation + uniform scale and approximate otherwise.

## Drawing with lights

```nim
template DrawWithLights(camera: Camera3D, body: untyped)
```

`DrawWithLights` replaces `BeginMode3D`/`EndMode3D` for the
lit block. It runs its body **once per shadow-casting light**
(into that light's quadrant of the shadow atlas) and **once
lit** from your camera. With one shadow light the body runs
twice; with four, five times. Keep the body to drawing calls:

- `DrawModel`, `DrawMesh`, `DrawMeshInstanced` — lit, cast
  shadows, drawn from the persistent static GPU buffers.
- Immediate 3D primitives — `DrawCube`, `DrawPlane`,
  `DrawSphere`, `DrawCylinder`, `DrawCapsule`,
  `DrawTriangle3D`, ... — carry face normals and light and
  shadow exactly like meshes. No models are required.
- A custom shader set inside the body replaces the lights
  shader for those draws (they are then not lit by this
  module), as with any `BeginShaderMode`.

Draw anything unlit — sky, light orbs, direction lines, HUD —
outside the block with the usual `BeginMode3D` / 2D calls. To
draw a visible orb where a sun "is", place it opposite the
shine direction: `sunDir * -distance` (the examples do this).

State hygiene is handled for you: the light buffer is bound
only for the lit pass and unbound the moment it ends, and
blend/scissor state is saved and restored around the block,
so nothing leaks into later draws or scenes.

## Shadows

- Up to **`MaxShadowLights` (4)** lights cast shadows at once,
  chosen in registration order among the directional/spot
  lights with `shadows = true`. Extra shadow lights still
  shine; they just cast none (logged once).
- All shadow maps live in one **atlas**, rendered in a
  single pass with viewport + scissor per cell. The atlas
  adapts: a single shadow light gets a single-cell atlas
  (4x less clear/fill than 2x2), an atlas serving only
  short-range spots (range <= 16) drops to 512 texels per
  slot, and depth stays R16 (R8 reintroduces striped acne).
  PCF is 4 rotated taps over the bilinear-filtered atlas,
  clamped inside each cell, so shadows
  never bleed between lights.
- **Caster culling is automatic** in shadow passes:
  `DrawModel`/`DrawMesh` and solid primitives outside a
  shadow light's frustum are skipped for that light, even
  when general frustum culling is off (it is restored after
  the pass).
- `SetShadowCacheEnabled(true)` (opt-in) reuses the atlas
  while every shadow light is unchanged, skipping the
  shadow passes entirely. Only safe with static casters;
  call `InvalidateShadowCache()` when geometry moves.
- **Directional** shadows are orthographic over a box:
  `SetShadowArea(halfExtent, center)` covers `halfExtent`
  meters to each side of `center` (default 16 m around the
  origin). Smaller area = sharper shadows. Outside the box
  there is light but no shadow; move `center` with the player
  for larger worlds.
- **Spot** shadows are perspective from the light position,
  with the cone's outer angle as the field of view and
  `range` as the far plane.
- **Point** lights never cast (see Limitations). Setting
  `shadows = true` on one is ignored and logged once.
- `InitLights(shadowMapSize)` sets the square shadow map
  resolution **per shadow light** (default 1024; the atlas is
  twice that in each dimension). `InitLights(2048)` is sharper
  and costs four times the shadow fill; `InitLights(512)` is
  the cheap option.
- `SetShadowsEnabled(false)` turns all shadow passes off
  (lights still shine). Useful as a quality setting.
- Shadow quality details: normal-offset plus slope bias hide
  acne and 8-bit depth quantization; near/far planes are kept
  tight around the shadow area.

```nim
proc InitLights(shadowMapSize: int = 1024)
proc CloseLights()
proc SetShadowsEnabled(enabled: bool)
proc SetShadowArea(halfExtent: float32,
                   center: Vector3 = vec3(0, 0, 0))
proc SetShadowCacheEnabled(enabled: bool)
proc InvalidateShadowCache()
const MaxShadowLights = 4
```

## Cost

- **Lights are per-pixel, but only uploaded ones.** CPU
  culling keeps off-frustum lights out of the SSBO entirely;
  uploaded lights still test per pixel with early-outs
  (out-of-range and out-of-cone dismissed after one or two
  buffer reads). A light inside the frustum but behind a
  wall still costs and still leaks (no occlusion); keep
  ranges tight. Dozens of visible lights are fine; hundreds
  of overlapping lights are a fill-rate decision.
- **Shadow lights are the main knob.** Each one re-draws the
  `DrawWithLights` body once. Four shadow lights over a heavy
  scene cost roughly five scene draws. Prefer one shadowed
  sun (plus maybe a shadowed flashlight) and unshadowed fill.
- **Shadow map size** trades fill and bandwidth for sharpness;
  1024 per light is the balanced default on a phone.

## How it works

All lights live in one readonly **SSBO** (storage buffer,
std430, dynamic count) and one fragment-shader loop. That is
why `InitLights()` takes no light count, there is no macro,
and compiling a game that uses `lights` needs no glslc
anywhere: the lit shader is embedded precompiled (SPIR-V for
Vulkan on Linux/Android/Windows, MSL source for Metal on
macOS, picked by the actual SDL_GPU driver in `InitLights`).
Cone cosines, `1/range`, and shadow matrices are precomputed
on the CPU and packed into the buffer, so the fragment shader
never divides and rejected lights cost almost nothing.

The module is built Android-first. The differences between
desktop SwiftShader (always fp32, very forgiving) and a real
Mali GPU that shaped the implementation:

- **Selective precision.** On Mali, `mediump` /
  `RelaxedPrecision` really runs in fp16, which breaks world
  positions, shadow matrices, and depth bias. So world
  position and shadow clip stay `highp`, while color, uv,
  normal, and light accumulation are `mediump` for roughly
  double ALU and interpolation throughput. Nothing unbounded
  can silently drop to fp16.
- **SPIR-V 1.0 buffer blocks.** SPIR-V 1.0 (what the glslc
  bundled in NDK r27c emits) represents an SSBO as Uniform
  storage class + `BufferBlock` decoration; rayndl's shader
  reflection counts that as a storage buffer, so
  `SDL_CreateGPUShader` is told the truth about the shader.
  (Missing this made the block read as zeros on the A17 while
  desktop passed.)
- **Hazard-free upload.** The SSBO upload is queued in the
  frame's own command buffer, before the shadow pass, with
  `cycle=true`, so it never overwrites memory a previous
  frame may still read — and no copy pass splits the lit
  render pass. There is no upload at `InitLights` time; the
  first upload rides the first frame like every other.
- **Binding discipline.** The buffer is bound only for the
  lit pass (fragment set 2, binding 2, after the two
  samplers, no gaps — the SDL_GPU convention) and unbound
  right after, so it cannot leak into later scenes. A missing
  bind logs loudly instead of silently reading zeros.
- **Tile-based passes.** A lit frame is the shadow atlas pass
  plus the lit pass and nothing else: clear-only and empty
  backend segments are folded, the atlas is cleared for real
  every frame (so SDL_GPU cycles it instead of load/storing a
  stale attachment), and proven-opaque draws in the shadow
  and lit passes cull back faces and skip blending, keeping
  the Mali forward pixel kill working.
- **Shadow atlas format.** One R16 render texture (depth in
  the red channel; R8/RGBA8 fallback) — filterable on Mali,
  half the bytes of RGBA8. 16 bits are required: spot
  shadows are perspective depth, and in R8 a flashlight's
  3-10 m band collapses into a few levels, showing as
  striped acne lines in the cone. Its depth attachment is
  stored with
  `DONT_CARE`: it is never sampled.
- **Divergent sampling.** Shadow taps use `textureLod(..., 0)`;
  implicit derivatives inside divergent control flow broke
  shadows on Mali before.
- **No runtime compilation on the device.** Shaders are
  embedded as escaped strings; sources live in
  `shaders/lights_*.{vert,frag,metal}` and are regenerated by
  `tools/build_lights_shaders.sh` (glslc from NDK r27c,
  shaderc v2022.3, no optimization flags so reflection names
  survive). Only regenerating the embedded shaders needs
  glslc — using the module does not.

If the embedded shaders fail to load, `DrawWithLights` falls
back to plain unlit drawing with a log line, rather than
crashing.

## Examples

- `examples/lights/lights_example.nim` — immediate `DrawCube`
  primitives, one orbiting sun with shadows and one orbiting
  point light, direct swapchain. The smallest complete tour.
- `examples/lights/spotlight_example.nim` — first-person
  flashlight: a spot light glued to the camera over a block
  yard at dusk, drag to look, on-screen buttons / WASD to
  move.
- `examples/lights/two_suns_example.nim` — two orbiting suns
  (warm and cool) with crossing shadows, plus a point light.
- `examples/lights/fog_example.nim` — endless walk: the
  camera moves forward forever, pillar rows recycle from
  behind the camera to a spawn limit ahead, and the HUD
  shows drawn vs fog-culled counts; tap/SPACE cycles fog
  off / exponential / linear.
- `examples/lights/wind_example.nim` — vertex wind sway:
  instanced pine trees and grass plus a segmented flag on a
  pole, shadows swaying with the geometry; tap/SPACE cycles
  wind off / gentle / strong.
- `examples/lights/lights_bench.nim` — deterministic heavy
  scene (144 cubes, 36 spheres, 32 point lights, shadowed
  sun, uncapped FPS) for before/after comparisons.
- The tech demo's lights scene
  (`examples/others/tech_demo.nim`) scales instanced
  lit/shadowed objects against a quantity ramp.

All of them build as Android APKs with the usual route, e.g.
`EXAMPLE_MAIN=examples/lights/two_suns_example.nim`
OUTPUT_APK=rayndl-two-suns.apk android/build.sh`.

## Limitations

Honest list, by design:

- **Simplified shading.** Lambert + fixed Blinn specular. No
  PBR, no normal maps, no emissive term. Materials
  differ by diffuse color/texture only.
- **No point-light (omni) shadows.** Six passes per light is
  not worth it on a phone. Use a spot with shadows where a
  shadow-casting local light matters.
- **At most 4 shadow-casting lights**, sharing one atlas.
  Extra shadow lights shine without casting.
- **One orthographic shadow box** shared by all directional
  lights (`SetShadowArea`). Very large worlds need the center
  moved with the player; there are no cascades.
- **The body runs 1 + N times** (N = shadow lights). Put only
  drawing calls inside `DrawWithLights`; game logic there
  would run repeatedly.
- **GPU-skinned animated models** are not lit correctly by
  this module yet; static and instanced models are.
- **A custom shader replaces** the lights shader for its
  draws instead of combining with it.
- **Metal is unverified.** The macOS path runs the same
  shaders as embedded MSL with the same SSBO, and compiles in
  CI, but has not run on a real Mac yet.
- **Lines and wireframes** inside the block are drawn through
  the lit path; for crisp unlit lines, draw them outside the
  block.

## API summary

```nim
# Lifecycle
proc InitLights(shadowMapSize: int = 1024)
proc CloseLights()

# Ambient, fog and wind
proc SetAmbientLight(color: Color, intensity: float32)
proc SetAmbientLight(skyColor, groundColor: Color,
                     intensity: float32)
proc SetFog(color: Color, density: float32)
proc SetFog(color: Color, startDistance, endDistance: float32)
proc ClearFog()
proc IsFogEnabled(): bool
proc SetFogCullingEnabled(enabled: bool)
proc IsFogCullingEnabled(): bool
proc GetFogDrawnCount(): int
proc GetFogCulledCount(): int
proc SetWind(strength: float32 = 0.2, speed: float32 = 1.5,
             direction: Vector2 = vec2(1, 0),
             height: float32 = 4.0)
proc ClearWind()
proc IsWindEnabled(): bool

# The unified light
type LightKind = enum lkPoint, lkSpot, lkDirectional
type Light = object
  kind: LightKind
  position, direction: Vector3
  color: Color
  intensity, range: float32
  innerAngleDeg, outerAngleDeg: float32
  shadows: bool

proc PointLight(position: Vector3, color: Color,
                intensity: float32, range: float32): Light
proc SpotLight(position: Vector3, direction: Vector3,
               color: Color, intensity: float32,
               range: float32, innerAngleDeg: float32,
               outerAngleDeg: float32,
               shadows: bool = false): Light
proc SunLight(direction: Vector3, color: Color,
              intensity: float32,
              shadows: bool = true): Light

proc AddLight(light: Light): int
proc SetLight(index: int, light: Light)
proc RemoveLight(index: int)
proc ClearLights()
proc GetLightCount(): int

# Shadows
const MaxShadowLights = 4
proc SetShadowsEnabled(enabled: bool)
proc SetShadowArea(halfExtent: float32,
                   center: Vector3 = vec3(0, 0, 0))

# Drawing
template DrawWithLights(camera: Camera3D, body: untyped)
```
