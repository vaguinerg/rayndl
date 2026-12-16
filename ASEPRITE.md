# aseprite — Aseprite sprites and animation in rayndl

The `aseprite` module loads [Aseprite](https://www.aseprite.org/)
sprites and animates them by tag. It is a rayndl extension, not
raylib API. Complete by design, easy by default: the common case
is four lines.

```nim
import rayndl

let hero = LoadAseprite("hero.aseprite")
var anim = NewAsepriteAnimation(hero, "run")

# per frame:
UpdateAsepriteAnimation(anim, GetFrameTime())
DrawAsepriteAnimation(anim, position)
```

## Two load paths, one model

Overloads pick the path. Both produce the same `Aseprite`, and
everything after loading is identical.

```nim
let a = LoadAseprite("hero.aseprite")          # binary file
let b = LoadAseprite("hero.json", "hero.png")  # packed export
let c = LoadAseprite("hero.json")              # PNG next to it
let d = LoadAsepriteFromMemory(bytes)          # binary in memory
let e = LoadAsepriteFromMemory(jsonText, sheetImage)
```

- **Binary `.aseprite`** — a parser written from the format
  specification. RGBA, grayscale and indexed sprites; layers
  and groups; raw, linked and compressed cels; tags; slices;
  palettes (including per-frame palette changes); user data and
  Aseprite 1.3 property maps; color profile; tilemap layers and
  tilesets. Every read is bounds-checked: a malformed file
  returns an invalid sprite (`IsAsepriteValid` is false) and
  logs the reason. It never crashes and has no fixed limits on
  layers, cels, tags or slices.
- **JSON + PNG packed** — the Aseprite spritesheet export
  (hash or array format). Frames are un-trimmed and un-rotated
  back into the same model, so tags, durations, layers and
  slices from the JSON metadata work the same way. VRAM is
  small because the editor already trimmed and packed.

Sprites can load before `InitWindow`: parsing and compositing
are CPU work, atlas pages upload lazily on first draw.

## Compositing

Frames are composed on the CPU at load time with the full
Aseprite model: all **19 blend modes** (normal, multiply,
screen, overlay, darken, lighten, color dodge, color burn,
hard light, soft light, difference, exclusion, hue,
saturation, color, luminosity, addition, subtract, divide),
cel × layer opacity, groups composed separately first when
the file's group-blending flag is set (flattened in old files
without it), z-index stacking by
(layer + z-index) with the spec tie-break, linked cels,
precise cel positions and sizes, reference layers excluded,
the transparent index honoured except on background layers,
and tilemap cels stamped from their tileset (resolved by ID)
with flip flags. The arithmetic is Aseprite's own integer
pipeline: a non-normal mode over a backdrop merges normal
toward blended by the backdrop alpha, and over transparency
the mode has no effect. Indexed sprites use native flatten
semantics: the topmost non-mask palette entry wins verbatim.

Composed frames are then **trimmed** of transparent borders and
**shelf-packed into atlas pages** of at most 4096×4096 — never
one wide strip. Trim offsets are kept, so drawing lands exactly
where the untrimmed sprite would.

## Animation

```nim
var anim = NewAsepriteAnimation(hero, "run")  # "" = whole sprite
anim.speed = 1.5
anim.flipX = true
UpdateAsepriteAnimation(anim, dt)   # explicit dt, deterministic
UpdateAsepriteAnimation(anim)       # or the frame time
DrawAsepriteAnimation(anim, position)
DrawAsepriteAnimationEx(anim, position, rotation, scale)
DrawAsepriteAnimationPro(anim, dest, origin, rotation, tint)
PlayAsepriteAnimation(anim, "idle")
```

- All four tag directions: forward, reverse, ping-pong and
  ping-pong reverse. The last frame is always shown for its
  full duration.
- Tag **repeat counts are honoured** with spec semantics:
  `repeat = 0` loops forever; for ping-pong, `repeat = 1`
  plays one direction and `repeat = 2` plays there and back.
  When the repeats end,
  `IsAsepriteAnimationFinished` is true and the animation
  stays on its last frame. `anim.loop` overrides per instance
  (-1 = tag, 0 = forever, >0 = that many plays).
- Catch-up: a large `dt` advances across as many frames as
  needed and keeps the residual time. Same dt sequence, same
  frames — playback is unit-testable.
- `anim.paused`, `SetAsepriteAnimationFrame`,
  `GetAsepriteAnimationFrame` and `GetAsepriteTagDuration`
  cover the rest.

## Drawing single frames and slices

```nim
DrawAseprite(hero, frame, position)
DrawAsepriteEx(hero, frame, position, rotation, scale)
DrawAsepritePro(hero, frame, dest, origin, rotation, tint,
                flipX = true)
let button = GetAsepriteSlice(hero, "button", frame)
DrawAsepriteSlice(hero, button, dest)  # 9-patch when present
```

`dest` is always the full sprite rectangle; trimming is
accounted for, including when flipped. Slices carry bounds,
9-patch center, pivot and user data; the key active at a frame
is the latest key at or before it.

## Metadata

Everything the file knows is reachable:

```nim
GetAsepriteWidth / GetAsepriteHeight / GetAsepriteFrameCount
GetAsepriteFrameDuration(hero, frame)      # milliseconds
GetAsepriteFrameInfo(hero, frame)          # page, rect, offset
GetAsepriteTagCount / GetAsepriteTag(hero, name)
GetAsepriteTagByIndex / HasAsepriteTag
GetAsepriteLayerCount / GetAsepriteLayer   # kind, parent,
                                           # blend, opacity...
GetAsepritePalette(hero)                   # seq[Color]
GetAsepriteSliceCount / GetAsepriteSlice
GetAsepriteUserData(hero)                  # text, color,
                                           # property maps
GetAsepriteTilesetCount / GetAsepriteTileset  # + per-tile data
GetAsepriteColorDepth / GetAsepritePixelRatio / GetAsepriteGrid
GetAsepriteColorProfile / GetAsepritePaletteNames
GetAsepriteExternalFiles
GetAsepriteTexture(hero, page)             # atlas page
GetAsepriteFrameImage(hero, frame)         # composed CPU copy
```

User data hangs off the sprite, layers, cels, tags, slices,
tilesets and individual tiles. Property maps (Aseprite 1.3)
parse into `Table[string, AsepriteProperty]` with bool, int,
uint64, float, string, point, size, rect, vector and nested
map values (up to the spec's 128 levels); extension-owned
maps are preserved separately in `extensionProperties`. A
future unknown property type drops only that user-data chunk,
never the sprite.

## Ownership

`Aseprite` is a cheap handle over shared data; copies are safe
to draw from. `UnloadAseprite(hero)` frees the atlas textures
and zeroes the handle, and is safe to call twice or on an
invalid sprite. Animations hold their own handle copy.

## Robustness

The parser is fuzz-tested in the test suite: every truncation
of a reference file, thousands of seeded mutations and random
garbage inputs all return a valid sprite or a clean invalid
one — never a crash. Decompression is bounded to the declared
image size, so a zip bomb cannot allocate past it. JSON input
is validated the same way: out-of-sheet rects, negative sizes
and out-of-range tags are rejected, not trusted.

## Limitations, honestly

- No saving or exporting `.aseprite` files; this is a loader.
- ICC color profiles are parsed and exposed, not applied during
  compositing (same as the reference parsers).
- External tilesets (tileset in another file) parse but render
  empty; embedded tilesets render fully.
- Composed frames stay in CPU memory next to the atlas, which
  costs RAM on huge sprites and buys `GetAsepriteFrameImage`
  and slice drawing. The atlas itself is trimmed and packed.
- `LoadAsepriteFromMemory(json, texture)` cannot read GPU
  pixels back; use the file overload or pass the sheet `Image`.

## References

Design informed by cute_aseprite (RandyGaul/cute_headers, the
format map), raylib-aseprite (robloach, the API shape) and
nayanim (VaguinerG, Nim ergonomics and the packed path), and by
their issue trackers: tag repeat, atlas packing, ping-pong
reverse, property maps, tilemaps and exposed metadata are all
handled here by design. The parser is original code written
from the Aseprite file specification.
