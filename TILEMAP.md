# tilemap — Tiled and LDtk tilemaps for rayndl

`tilemap` is a rayndl extension (not raylib API): one
normalized runtime model for the two dominant 2D level
editors, [Tiled](https://www.mapeditor.org) and
[LDtk](https://ldtk.io). Load either format with the same
call, draw with culling and parallax, query collision,
and iterate objects/entities with typed properties.

```nim
import rayndl

let map = LoadTilemap("levels/world.ldtk")  # or .tmx/.tmj
let level = GetTilemapLevel(map, "Level_0")

for spawn in tilemapObjects(level, "PlayerStart"):
  player.position = spawn.position

# per frame, inside BeginMode2D(camera):
UpdateTilemap(map, GetFrameTime())
DrawTilemap(map, level, camera)
```

The same code works for `LoadTilemap("levels/level1.tmx")`.

## What loads

### Tiled

- `.tmx` (XML) and `.tmj` (JSON) maps; `.world` files
  with several maps at world offsets.
- External tilesets `.tsx`/`.tsj` resolved automatically,
  relative to the referencing file; embedded tilesets;
  multiple tilesets resolved by `firstgid`.
- Object templates `.tx`/`.tj` with inheritance: template
  values are defaults, instance values and properties win.
- Finite and infinite maps (chunks, negative coordinates).
- Orientations: orthogonal, isometric, staggered,
  hexagonal (including `hexsidelength`, `staggeraxis`,
  `staggerindex` and render order).
- Layers: tile, object, image (with repeat), and nested
  groups; visibility, opacity, tint, offset, parallax
  factor/origin, class and properties per layer.
- Tile data as JSON array, CSV, or base64 with zlib,
  gzip or zstd compression; XML `<tile gid>` elements.
  zstd uses the system `libzstd` when present (see
  limitations).
- GID flip flags (horizontal, vertical, diagonal, hex
  120°), animated tiles, tile classes and properties,
  Tile Collision Editor shapes, image-collection
  tilesets, margin/spacing/`tileoffset`, object
  alignment, fill mode, grid info, Wang set names.
- Objects: rectangle, ellipse, capsule, point, polygon,
  polyline, text and tile objects, with rotation,
  visibility and opacity.
- Typed properties everywhere (map, layer, tileset,
  tile, object): string, int, float, bool, color, file,
  object reference, enum, custom class (nested members)
  and list.
- Embedded images (data URIs in JSON, base64 `<image>`
  data in XML).

### LDtk

- `.ldtk` projects and external levels `.ldtkl`;
  single world and multi-worlds; Free, GridVania and
  linear layouts (level world positions and neighbours
  resolved by IID).
- Layers: IntGrid (values, identifiers), Tiles,
  AutoLayer (resolved tiles plus the originating
  IntGrid) and Entities; opacity, offsets, parallax
  (converted to the Tiled convention), visibility.
- Entities: identifier, IID, tags, pixel and grid
  position, pivot, size, smart color, tile
  representation, and typed fields — int, float, bool,
  string, multiline, enum, color, point, file path,
  entity reference (IID), tile, arrays and nulls.
- Level fields, background color/image with crop and
  offset, tileset definitions with padding/spacing,
  per-tile custom data and enum tags, and the table of
  contents identifiers.

Automapping (Tiled) and auto-layer rules (LDtk) are not
re-executed at runtime: both editors save the resolved
tiles, and those are what load. Wang/terrain metadata is
kept as names; the painted result is already in the map.

## Options

```nim
var options = TilemapOptions()
options.solidIntGridValues = @[1]      # LDtk solids
options.collisionProperty = "solid"    # default
let map = LoadTilemap("game.ldtk", options)
```

| Option | Default | Meaning |
|---|---|---|
| `loadTextures` | `true` | Upload tileset/image textures lazily on first draw |
| `resolveExternalFiles` | `true` | Follow external tilesets, templates, levels |
| `collisionProperty` | `"solid"` | Property/class/IntGrid identifier that marks solids |
| `solidIntGridValues` | `@[]` | LDtk IntGrid values treated as solid |
| `drawEntityTiles` | `false` | Draw LDtk entity tile representations and object outlines |
| `pixelPerfect` | `true` | Round tile destinations to whole pixels |
| `fileResolver` | `nil` | Closure returning bytes for a normalized path (packed assets/APK) |

With `fileResolver` set, every external file (tileset,
template, image, external level, world map) is fetched
through it with a normalized forward-slash path, so maps
can live inside a package or virtual filesystem:

```nim
options.fileResolver = proc(path: string): seq[uint8] =
  readFromMyPackage(path)
```

`LoadTilemapFromMemory(data, basePath, options)` loads
from bytes or a string; `basePath` hints the format by
extension and anchors relative resolution.

## Drawing

```nim
UpdateTilemap(map, GetFrameTime())     # tile animation
BeginMode2D(camera)
DrawTilemap(map, level, camera)        # whole level
EndMode2D()
```

- Only the visible region draws (culled by tile range);
  isometric maps draw in painter order, render order is
  honoured otherwise.
- Parallax, layer offset/opacity/tint, group opacity,
  tile flips, animated tiles and per-tile alpha (LDtk)
  are applied.
- Draw layer ranges to place characters between
  background and foreground, and Y-sort by position:

```nim
DrawTilemapLayers(map, level, 0, 1, camera)  # background
DrawAsepriteAnimation(anim, player.position)
DrawTilemapLayers(map, level, 2, 3, camera)  # foreground
```

- `DrawTilemap(map, level, viewRect)` draws for an
  explicit world-space rectangle instead of a camera.
- `DrawTilemapLayer(map, layer, camera)` draws one layer.
- `DrawTilemapDebug(map, level, camera)` overlays the
  grid, solid cells, collision shapes and object bounds.
- Tile objects and text objects always draw; LDtk entity
  tile representations draw when
  `options.drawEntityTiles` is set. IntGrid layers are
  logical and never draw (see the debug overlay).
- Textures upload lazily on first draw, so maps can load
  before `InitWindow`. A missing texture draws a
  deterministic colored placeholder per tile id instead
  of failing. `SetTilemapTilesetTexture` overrides a
  tileset texture (atlas/Aseprite sharing; the caller
  keeps ownership).

## Collision

Collision sources, in order of the file's own data:

- Tiled Tile Collision Editor shapes (kept as geometry).
- Tile class or boolean/string property named by
  `options.collisionProperty` (default `"solid"`), and
  LDtk enum tags of the same name.
- LDtk IntGrid values in `options.solidIntGridValues`,
  or whose identifier equals the collision property.
- Objects/entities whose class, tag or property matches
  the collision property.

```nim
if IsTilemapCellSolid(level, tx, ty): ...
if IsTilemapCellCategory(level, tx, ty, "hazard"): ...
if CheckTilemapCollisionRec(level, playerRect): ...
if CheckTilemapCollisionCircle(level, center, radius): ...
let shapes = GetTilemapCollisionShapes(level, area)
```

Grid runs merge into single rectangles; custom tile
shapes and solid objects keep their geometry (polygon
tests are exact, ellipse/capsule use bounds/circle
approximations). Categories such as `oneWay`, `hazard`
or `ladder` are names the game defines — IntGrid
identifiers, tile classes/properties or enum tags — not
built-in behaviour. The module reports where solids are;
resolving movement (sliding, jumping, one-way platforms)
stays with the game or a future `physics2d`.

## Objects, entities and properties

```nim
for enemy in tilemapObjects(level, "Enemy"):
  let health = GetTilemapProperty(enemy, "health", 3)
  let patrol = GetTilemapProperty(enemy, "patrol", true)
  spawnEnemy(enemy.position, health, patrol)
```

`tilemapObjects(level)` iterates everything;
`tilemapObjects(level, className)` filters by Tiled
class or LDtk identifier. `FindTilemapObject` returns
the first match by name or class. Property getters come
in typed overloads with defaults (`int`, `float32`,
`bool`, `string`, `Color`) for objects, levels and
layers; the raw `TilemapValue` exposes nested custom
classes (`members`), lists (`items`), points, tiles and
entity/object references (`tvkObjectRef`).

Entity `position` is the pivot point; `pivot` and `size`
give the bounds. Tiled tile objects anchor at
bottom-left, as in the editor.

## Runtime editing

```nim
SetTilemapCell(layer, x, y, gid)          # raw Tiled gid
SetTilemapCellTile(layer, x, y, tileset, tileId)
SetTilemapIntGridValue(layer, x, y, 1)
SetTilemapLayerVisible(layer, false)
SetTilemapLayerOpacity(layer, 0.5)
```

Writing outside the current grid grows it (infinite
maps, destructible blocks, doors). This is not a full
editor: automapping/auto-layer rules do not re-run.

## Coordinates

`TilemapTileToWorld(level, tx, ty)` returns a tile's
anchor in level pixels; `TilemapWorldToTile(level, pos)`
returns floored tile coordinates. Orthogonal and
isometric conversions are exact; staggered/hexagonal
picking uses nearest-anchor search.

## Robustness

Parsing is bounds-checked with caps on file size, cells
per layer, levels, layers, objects, JSON/XML nesting and
decompressed size. Unknown fields from newer editor
versions are ignored. A malformed file returns an
invalid map (`IsTilemapValid` is false) and logs the
reason; it never crashes. XML entity declarations are
rejected. `UnloadTilemap` is idempotent and releases the
textures the module uploaded.

## Aseprite integration

- A tileset drawn in Aseprite and exported as PNG works
  in both editors with nothing special.
- Objects/entities mark spawns and data; the animated
  sprite comes from the `aseprite` module, drawn between
  layer ranges.
- A small tilemap inside a `.aseprite` file stays with
  the `aseprite` module; this module is for Tiled/LDtk
  levels.
- `SetTilemapTilesetTexture` can point a tileset at a
  texture the game already loaded.

## Limitations

- No saving/exporting TMX, TMJ or LDtk; no editor,
  brushes, automapping or auto-layer rule execution;
  no LDtk custom commands or Tiled scripts/extensions.
- zstd-compressed tile data needs the system `libzstd`
  at runtime (loaded dynamically); without it the map
  fails to load with a clear log message. Prefer zlib or
  gzip for Android builds, where libzstd is not part of
  the public system libraries.
- Diagonal tile flips draw as a 90° rotation with
  swapped axes (a transpose approximation).
- Ellipse/capsule collision uses bounds/circle
  approximations; polygons and rectangles are exact.
- LDtk layer PNG exports are not a load format; the JSON
  is the source. Editor-only settings without runtime
  meaning are not preserved.
- Physics resolution, pathfinding and AI are out of
  scope; the module delivers geometry and queries.
