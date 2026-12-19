## tilemap.nim — Tiled and LDtk tilemaps
## (rayndl extension, not raylib API).
##
## One normalized runtime model for both editors: worlds,
## levels, layers, cells, objects/entities, typed
## properties, tilesets and collision. The common case is
## four lines and the same code works for either editor:
##
## ```nim
## import rayndl
## let map = LoadTilemap("levels/world.ldtk")  # or .tmx
## let level = GetTilemapLevel(map, "Level_0")
## for spawn in tilemapObjects(level, "PlayerStart"):
##   player.position = spawn.position
## # per frame, inside BeginMode2D(camera):
## UpdateTilemap(map, GetFrameTime())
## DrawTilemap(map, level, camera)
## ```
##
## Design notes, learned from cute_tiled (load in one call,
## direct data access) and its issue tracker: this module
## keeps that ease but not the limits — TMX and TMJ, TSX/TSJ
## external tilesets resolved automatically, templates,
## `.world` files, CSV/base64 tile data with zlib, gzip and
## zstd compression, infinite maps, all four orientations,
## animated tiles, custom classes, and the full LDtk model
## (multi-worlds, external levels, IntGrid, AutoLayer,
## entities with typed fields and IID references). Parsing
## is bounds-checked with allocation caps: a malformed file
## returns an invalid map and logs, never crashes, and
## unknown fields from newer editor versions are ignored.
## Drawing culls to the visible region, honours parallax,
## opacity, tint and tile animation; collision is queried
## by cell, rectangle, circle or area. Automapping and
## LDtk auto-layer rules are not re-executed at runtime —
## both editors save the resolved tiles, and those are what
## load. Full documentation: TILEMAP.md in the repository
## root.

import std/[base64, json, math, os, strutils,
            tables, xmlparser, xmltree]
import types, window, textures, images, shapes, text,
       coreutils

# ------------------------------------------------------------ types

type
  TilemapSourceKind* = enum
    tskTiled, tskLDtk

  TilemapOrientation* = enum
    toOrthogonal, toIsometric, toStaggered, toHexagonal

  TilemapLayerKind* = enum
    tlkTiles, tlkIntGrid, tlkObjects, tlkImage, tlkGroup

  TilemapObjectKind* = enum
    tokRectangle, tokEllipse, tokCapsule, tokPoint,
    tokPolygon, tokPolyline, tokText, tokTile, tokEntity

  TilemapValueKind* = enum
    tvkNone, tvkBool, tvkInt, tvkFloat, tvkString,
    tvkColor, tvkPoint, tvkTile, tvkObjectRef, tvkList,
    tvkClass

  TilemapValue* = object
    ## One typed property/field value. Tiled custom classes
    ## and LDtk entity fields land here without loss:
    ## nested members in `members`, lists in `items`,
    ## entity/object references as stable id strings.
    case kind*: TilemapValueKind
    of tvkNone: discard
    of tvkBool: boolValue*: bool
    of tvkInt: intValue*: int64
    of tvkFloat: floatValue*: float64
    of tvkString, tvkObjectRef: stringValue*: string
    of tvkColor: colorValue*: Color
    of tvkPoint: pointValue*: Vector2
    of tvkTile:
      tileTileset*: int   ## tileset index in the map, -1
      tileId*: int
      tileRect*: Rectangle ## source rect in the tileset
    of tvkList: items*: seq[TilemapValue]
    of tvkClass:
      className*: string
      members*: Table[string, TilemapValue]

  TilemapFileResolver* =
    proc(path: string): seq[uint8] {.closure.}
    ## Optional external-file source for packed assets:
    ## given a normalized path (tileset, template, image,
    ## external level), return its bytes or an empty seq.

  TilemapOptions* = object
    loadTextures*: bool = true
      ## Upload tileset/image textures lazily on first draw
    resolveExternalFiles*: bool = true
      ## Follow external tilesets, templates and levels
    collisionProperty*: string = "solid"
      ## Property / class / IntGrid identifier name that
      ## marks cells and objects as solid
    solidIntGridValues*: seq[int]
      ## LDtk IntGrid values treated as solid
    drawEntityTiles*: bool = false
      ## Draw LDtk entity tile representations / Tiled
      ## object shapes in DrawTilemap (tile objects and
      ## text always draw)
    pixelPerfect*: bool = true
      ## Round tile destinations to whole pixels
    fileResolver*: TilemapFileResolver

  TilemapCell* = object
    ## One grid cell. `tileId` is -1 when empty; `gid` is
    ## the raw Tiled global id (0 for LDtk cells).
    gid*: uint32
    tileset*: int       ## tileset index, -1 when empty
    tileId*: int        ## tile id inside the tileset
    flipH*, flipV*, flipD*: bool
    intValue*: int      ## IntGrid value, 0 when none
    alpha*: float32     ## LDtk per-tile alpha, else 1

  TilemapObject* = object
    ## A Tiled object or LDtk entity instance. Positions
    ## are level pixel coordinates (top-left, pivot applied
    ## for entities: `position` is the pivot point).
    id*: int            ## Tiled numeric id, 0 for LDtk
    iid*: string        ## LDtk IID, "" for Tiled
    name*: string
    className*: string  ## Tiled class/type, LDtk identifier
    kind*: TilemapObjectKind
    position*: Vector2
    size*: Vector2
    rotation*: float32  ## degrees
    visible*: bool
    opacity*: float32
    pivot*: Vector2     ## 0..1 inside size (LDtk)
    gridPosition*: Vector2 ## cell coordinates (LDtk)
    tags*: seq[string]
    gid*: uint32        ## tile objects, raw Tiled gid
    tileset*: int       ## tile representation, -1 none
    tileId*: int
    tileRect*: Rectangle
    points*: seq[Vector2] ## polygon/polyline, level coords
    text*: string
    color*: Color       ## LDtk smart color, else WHITE
    properties*: Table[string, TilemapValue]
    layerIndex*: int

  TilemapNeighbor* = object
    levelIndex*: int    ## index in the map, -1 unresolved
    iid*: string
    direction*: string  ## "n","s","e","w","ne",... (LDtk)

  TilemapShapeKind* = enum
    tskRect, tskEllipse, tskCapsule, tskPolygon,
    tskPolyline, tskPoint

  TilemapShape* = object
    ## One collision shape in level pixel coordinates.
    kind*: TilemapShapeKind
    rect*: Rectangle    ## bounds (exact for tskRect)
    points*: seq[Vector2]
    rotation*: float32
    category*: string   ## "solid" or a game-named category

  TilemapTilesetInfo* = object
    name*: string
    firstGid*: int
    tileWidth*, tileHeight*: int
    tileCount*, columns*: int
    imagePath*: string
    imageWidth*, imageHeight*: int

# ------------------------------------------------------- internal

const
  MaxFileBytes = 128 * 1024 * 1024
  MaxCellsPerLayer = 16_000_000
  MaxLevels = 10_000
  MaxLayersPerLevel = 10_000
  MaxObjectsPerLevel = 1_000_000
  MaxJsonDepth = 256
  GidFlipH = 0x8000_0000'u32
  GidFlipV = 0x4000_0000'u32
  GidFlipD = 0x2000_0000'u32
  GidHex120 = 0x1000_0000'u32
  GidMask = 0x0FFF_FFFF'u32

type
  TileInfo = object
    className: string
    properties: Table[string, TilemapValue]
    animation: seq[tuple[tileId, durationMs: int]]
    collision: seq[TilemapShape]  ## tile-local coordinates
    imagePath: string             ## image-collection tiles
    imageBytes: seq[uint8]
    imageWidth, imageHeight: int
    texture: Texture2D
    textureTried: bool
    enumTags: seq[string]
    customData: string

  TilesetData = ref object
    name: string
    uid: int              ## LDtk def uid, -1 Tiled
    firstGid: int
    tileWidth, tileHeight: int
    tileCount, columns: int
    margin, spacing: int
    imagePath: string
    imageBytes: seq[uint8]
    imageWidth, imageHeight: int
    tileOffset: Vector2
    objectAlignment: string
    fillMode: string
    renderSize: string    ## "tile" (default) or "grid"
    gridOrientation: string
    gridWidth, gridHeight: int
    properties: Table[string, TilemapValue]
    tiles: Table[int, TileInfo]
    wangSetNames: seq[string]
    texture: Texture2D
    textureTried: bool
    overrideTexture: Texture2D
    hasOverride: bool

  LayerData = ref object
    name: string
    iid: string
    kind: TilemapLayerKind
    visible: bool
    opacity: float32
    tint: Color
    offset: Vector2
    parallax: Vector2
    parallaxOrigin: Vector2
    parent: int           ## group layer index, -1 root
    children: seq[int]
    className: string
    properties: Table[string, TilemapValue]
    # grid layers (tiles / intgrid), dense with an origin
    originX, originY: int
    gridWidth, gridHeight: int
    tileWidth, tileHeight: int
    cells: seq[TilemapCell]
    chunkVersion: int     ## bumped on cell edits (chunk cache)
    chunkCacheVersion: int
    chunkCache: Table[(int, int),
      seq[tuple[tx, ty: int, cell: TilemapCell]]]
      ## 16x16 chunk -> non-empty cells, built lazily on draw
      ## and dropped wholesale when chunkVersion moves
    tilesetHint: int      ## LDtk layer tileset, -1 none
    intGridNames: Table[int, string]
    # object layers
    objects: seq[TilemapObject]
    # image layers
    imagePath: string
    imageBytes: seq[uint8]
    imageWidth, imageHeight: int
    repeatX, repeatY: bool
    texture: Texture2D
    textureTried: bool

  LevelData = ref object
    name: string
    iid: string
    worldIndex: int
    bounds: Rectangle     ## position/size in world pixels
    gridWidth, gridHeight: int
    tileWidth, tileHeight: int
    orientation: TilemapOrientation
    renderOrder: string
    hexSideLength: int
    staggerAxis: string   ## "x" or "y"
    staggerIndex: string  ## "odd" or "even"
    backgroundColor: Color
    hasBackgroundColor: bool
    bgImagePath: string
    bgImageBytes: seq[uint8]
    bgCrop: Rectangle
    bgOffset: Vector2
    bgParallax: Vector2
    bgTexture: Texture2D
    bgTextureTried: bool
    className: string
    properties: Table[string, TilemapValue]
    layers: seq[LayerData]
    neighbors: seq[TilemapNeighbor]

  WorldData = object
    name: string
    iid: string
    levelIndices: seq[int]

  TilemapData = ref object
    source: TilemapSourceKind
    options: TilemapOptions
    baseDir: string
    worlds: seq[WorldData]
    levels: seq[LevelData]
    tilesets: seq[TilesetData]
    properties: Table[string, TilemapValue]
    tocIdentifiers: seq[string]
    time: float32
    valid: bool

  Tilemap* = object
    ## A loaded tilemap. Cheap to copy (shared data);
    ## unload once through the owning handle.
    internalData: TilemapData

  TilemapLevel* = object
    ## Handle to one level of a tilemap.
    internalData: TilemapData
    internalIndex: int

  TilemapLayer* = object
    ## Handle to one layer of a level.
    internalData: TilemapData
    internalLevel: int
    internalIndex: int

proc fail(msg: string) {.noreturn.} =
  raise newException(ValueError, msg)

proc checkCount(n, cap: int, what: string) =
  if n < 0 or n > cap:
    fail(what & " count out of range: " & $n)

# ---------------------------------------------------------- helpers

proc parseColor(s: string): Color =
  ## "#RGB", "#RRGGBB", "#AARRGGBB" (Tiled) or "#RRGGBBAA".
  result = WHITE
  var hex = s.strip()
  if hex.startsWith("#"): hex = hex[1 .. ^1]
  if hex.len == 0: return
  try:
    let v = parseHexInt(hex)
    case hex.len
    of 3:
      result = Color(r: uint8(((v shr 8) and 0xF) * 17),
                     g: uint8(((v shr 4) and 0xF) * 17),
                     b: uint8((v and 0xF) * 17), a: 255)
    of 6:
      result = Color(r: uint8(v shr 16), g: uint8(v shr 8),
                     b: uint8(v), a: 255)
    of 8:
      # Tiled writes #AARRGGBB.
      result = Color(a: uint8(v shr 24), r: uint8(v shr 16),
                     g: uint8(v shr 8), b: uint8(v))
    else: discard
  except ValueError:
    discard

proc tintMultiply(a, b: Color, alpha: float32): Color =
  Color(r: uint8(a.r.int * b.r.int div 255),
        g: uint8(a.g.int * b.g.int div 255),
        b: uint8(a.b.int * b.b.int div 255),
        a: uint8(clamp(a.a.float32 * b.a.float32 / 255.0 *
                       alpha, 0, 255)))

proc normalizeRelPath(baseDir, rel: string): string =
  ## Lexical join with forward slashes; keeps ".." resolved
  ## without touching the filesystem (resolver-friendly).
  if rel.len == 0: return baseDir
  if rel.startsWith("/") or (rel.len > 2 and rel[1] == ':'):
    return rel.replace('\\', '/')
  var parts: seq[string]
  for part in (baseDir & "/" & rel).replace('\\', '/').split('/'):
    if part == "" or part == ".":
      if parts.len == 0 and baseDir.startsWith("/"):
        parts.add ""
      continue
    elif part == "..":
      if parts.len > 0 and parts[^1] != ".." and
          parts[^1] != "":
        discard parts.pop()
      elif not baseDir.startsWith("/"):
        parts.add part
    else:
      parts.add part
  result = parts.join("/")
  if baseDir.startsWith("/") and not result.startsWith("/"):
    result = "/" & result

proc dirOf(path: string): string =
  let p = path.replace('\\', '/')
  let i = p.rfind('/')
  if i < 0: "" else: p[0 ..< i]

proc readExternal(data: TilemapData,
                  path: string): seq[uint8] =
  ## Resolver first when set, else the filesystem.
  if data.options.fileResolver != nil:
    result = data.options.fileResolver(path)
    if result.len > MaxFileBytes:
      fail("external file too large: " & path)
    return
  if not data.options.resolveExternalFiles:
    return @[]
  if fileExists(path):
    let size = getFileSize(path)
    if size > MaxFileBytes:
      fail("external file too large: " & path)
    let text = readFile(path)
    result = newSeq[uint8](text.len)
    for i, c in text: result[i] = uint8(c)

proc bytesToString(data: openArray[uint8]): string =
  result = newString(data.len)
  for i, b in data: result[i] = char(b)

proc stripBom(s: string): string =
  if s.startsWith("\xEF\xBB\xBF"): s[3 .. ^1] else: s

proc checkJsonDepth(text: string) =
  var depth = 0
  var inString = false
  var escaped = false
  for c in text:
    if inString:
      if escaped: escaped = false
      elif c == '\\': escaped = true
      elif c == '"': inString = false
    else:
      case c
      of '"': inString = true
      of '{', '[':
        inc depth
        if depth > MaxJsonDepth:
          fail("JSON nesting too deep")
      of '}', ']': dec depth
      else: discard

proc parseJsonSafe(text: string): JsonNode =
  checkJsonDepth(text)
  result = parseJson(stripBom(text))

# JSON accessors that never raise on shape mismatch.
proc jget(n: JsonNode, key: string): JsonNode =
  if n != nil and n.kind == JObject and n.hasKey(key):
    n[key]
  else:
    nil

proc jstr(n: JsonNode, key: string, default = ""): string =
  let v = n.jget(key)
  if v != nil and v.kind == JString: v.getStr() else: default

proc jint(n: JsonNode, key: string, default = 0): int =
  let v = n.jget(key)
  if v == nil: return default
  case v.kind
  of JInt: int(v.getInt())
  of JFloat: int(v.getFloat())
  of JString:
    try: parseInt(v.getStr()) except ValueError: default
  else: default

proc jfloat(n: JsonNode, key: string,
            default = 0.0): float64 =
  let v = n.jget(key)
  if v == nil: return default
  case v.kind
  of JInt: v.getInt().float64
  of JFloat: v.getFloat()
  of JString:
    try: parseFloat(v.getStr()) except ValueError: default
  else: default

proc jbool(n: JsonNode, key: string,
           default = false): bool =
  let v = n.jget(key)
  if v != nil and v.kind == JBool: v.getBool() else: default

proc jarr(n: JsonNode, key: string): seq[JsonNode] =
  let v = n.jget(key)
  if v != nil and v.kind == JArray: v.getElems() else: @[]

proc jnum(v: JsonNode, default = 0.0): float64 =
  if v == nil: return default
  case v.kind
  of JInt: v.getInt().float64
  of JFloat: v.getFloat()
  else: default

proc jstrVal(v: JsonNode): string =
  if v != nil and v.kind == JString: v.getStr() else: ""

# ------------------------------------------------------- decompress

proc gzipInflate(data: seq[uint8]): seq[uint8] =
  ## gzip wrapper around raw DEFLATE (RFC 1952), CRC and
  ## size verified.
  if data.len < 18 or data[0] != 0x1F or data[1] != 0x8B or
      data[2] != 8:
    fail("bad gzip header")
  let flags = data[3]
  var pos = 10
  if (flags and 0x04) != 0:  # FEXTRA
    if pos + 2 > data.len: fail("truncated gzip")
    let xlen = data[pos].int or (data[pos + 1].int shl 8)
    pos += 2 + xlen
  if (flags and 0x08) != 0:  # FNAME
    while pos < data.len and data[pos] != 0: inc pos
    inc pos
  if (flags and 0x10) != 0:  # FCOMMENT
    while pos < data.len and data[pos] != 0: inc pos
    inc pos
  if (flags and 0x02) != 0: pos += 2  # FHCRC
  if pos > data.len - 8: fail("truncated gzip")
  let payload = data[pos ..< data.len - 8]
  result = DecompressData(payload)  # raw DEFLATE
  if result.len == 0 and payload.len > 0:
    fail("gzip inflate failed")
  var crc = 0'u32
  for i in 0 ..< 4:
    crc = crc or (data[data.len - 8 + i].uint32 shl (8 * i))
  var isize = 0'u32
  for i in 0 ..< 4:
    isize = isize or
      (data[data.len - 4 + i].uint32 shl (8 * i))
  if isize != uint32(result.len mod 4294967296):
    fail("gzip size mismatch")
  if ComputeCRC32(result) != crc:
    fail("gzip CRC mismatch")

when defined(windows):
  const ZstdLibNames = ["libzstd.dll", "zstd.dll"]
elif defined(macosx):
  const ZstdLibNames = ["libzstd.1.dylib", "libzstd.dylib"]
else:
  const ZstdLibNames = ["libzstd.so.1", "libzstd.so"]

import std/dynlib

proc zstdDecompress(data: seq[uint8],
                    expectedSize: int): seq[uint8] =
  ## zstd through the system library when present (Tiled
  ## offers zstd layer compression); honest failure with a
  ## clear message when no libzstd is reachable.
  type
    GetSize = proc(src: pointer, srcSize: csize_t): uint64
      {.cdecl.}
    Decompress = proc(dst: pointer, dstCapacity: csize_t,
                      src: pointer,
                      srcSize: csize_t): csize_t {.cdecl.}
    IsError = proc(code: csize_t): cuint {.cdecl.}
  var lib: LibHandle = nil
  for name in ZstdLibNames:
    lib = loadLib(name)
    if lib != nil: break
  if lib == nil:
    fail("zstd-compressed tile data needs libzstd, " &
         "which was not found on this system")
  defer: unloadLib(lib)
  let getSize = cast[GetSize](
    lib.symAddr("ZSTD_getFrameContentSize"))
  let decompress = cast[Decompress](
    lib.symAddr("ZSTD_decompress"))
  let isError = cast[IsError](lib.symAddr("ZSTD_isError"))
  if getSize == nil or decompress == nil or isError == nil:
    fail("libzstd is missing required symbols")
  var capacity = expectedSize
  let frameSize = getSize(unsafeAddr data[0],
                          data.len.csize_t)
  if frameSize != high(uint64) and
      frameSize != high(uint64) - 1:
    if frameSize > uint64(MaxCellsPerLayer * 4):
      fail("zstd frame too large")
    capacity = int(frameSize)
  if capacity <= 0:
    fail("zstd frame has no declared size")
  result = newSeq[uint8](capacity)
  let written = decompress(addr result[0],
                           capacity.csize_t,
                           unsafeAddr data[0],
                           data.len.csize_t)
  if isError(written) != 0 or written.int > capacity:
    fail("zstd decompression failed")
  result.setLen(written.int)

proc decompressLayer(data: seq[uint8], compression: string,
                     expectedSize: int): seq[uint8] =
  case compression.toLowerAscii()
  of "", "none":
    result = data
  of "zlib":
    result = DecompressData(data)
    if result.len == 0 and data.len > 0:
      fail("zlib decompression failed")
  of "gzip":
    result = gzipInflate(data)
  of "zstd":
    result = zstdDecompress(data, expectedSize)
  else:
    fail("unknown tile data compression: " & compression)
  if result.len > MaxCellsPerLayer * 4:
    fail("decompressed tile data too large")

proc decodeBase64Safe(text: string): seq[uint8] =
  var clean = newStringOfCap(text.len)
  for c in text:
    if c notin {' ', '\t', '\r', '\n'}: clean.add c
  if clean.len > MaxCellsPerLayer * 6:
    fail("base64 tile data too large")
  try:
    let decoded = decode(clean)
    result = newSeq[uint8](decoded.len)
    for i, c in decoded: result[i] = uint8(c)
  except ValueError:
    fail("invalid base64 tile data")

proc gidsFromBytes(bytes: seq[uint8]): seq[uint32] =
  if bytes.len mod 4 != 0:
    fail("tile data byte count is not a multiple of 4")
  result = newSeq[uint32](bytes.len div 4)
  for i in 0 ..< result.len:
    result[i] = bytes[i * 4].uint32 or
      (bytes[i * 4 + 1].uint32 shl 8) or
      (bytes[i * 4 + 2].uint32 shl 16) or
      (bytes[i * 4 + 3].uint32 shl 24)

# --------------------------------------------------- property values

proc valueFromJson(v: JsonNode): TilemapValue =
  if v == nil: return TilemapValue(kind: tvkNone)
  case v.kind
  of JNull: TilemapValue(kind: tvkNone)
  of JBool: TilemapValue(kind: tvkBool, boolValue: v.getBool())
  of JInt: TilemapValue(kind: tvkInt, intValue: v.getInt())
  of JFloat:
    TilemapValue(kind: tvkFloat, floatValue: v.getFloat())
  of JString:
    TilemapValue(kind: tvkString, stringValue: v.getStr())
  of JArray:
    var items: seq[TilemapValue]
    for item in v.getElems(): items.add valueFromJson(item)
    TilemapValue(kind: tvkList, items: items)
  of JObject:
    var members = initTable[string, TilemapValue]()
    for key, val in v.getFields():
      members[key] = valueFromJson(val)
    TilemapValue(kind: tvkClass, className: "",
                 members: members)

proc tiledPropertyValue(prop: JsonNode): TilemapValue =
  ## Tiled JSON property: {name, type, propertytype, value}.
  let kind = prop.jstr("type", "string")
  let value = prop.jget("value")
  case kind
  of "bool":
    result = TilemapValue(kind: tvkBool,
                 boolValue: value != nil and
                   value.kind == JBool and value.getBool())
  of "int":
    result = TilemapValue(kind: tvkInt,
                 intValue: int64(jnum(value)))
  of "float":
    result = TilemapValue(kind: tvkFloat, floatValue: jnum(value))
  of "color":
    result = TilemapValue(kind: tvkColor,
                 colorValue: parseColor(jstrVal(value)))
  of "object":
    result = TilemapValue(kind: tvkObjectRef,
                 stringValue: $int(jnum(value)))
  of "class":
    result = valueFromJson(value)
    if result.kind == tvkClass:
      result.className = prop.jstr("propertytype")
    elif result.kind == tvkNone:
      result = TilemapValue(
        kind: tvkClass,
        className: prop.jstr("propertytype"),
        members: initTable[string, TilemapValue]())
  of "list":
    result = valueFromJson(value)
    if result.kind != tvkList:
      result = TilemapValue(kind: tvkList, items: @[])
  else:  # string, file, enum value
    result = TilemapValue(kind: tvkString,
                 stringValue: jstrVal(value))

proc tiledPropertiesJson(
    node: JsonNode): Table[string, TilemapValue] =
  result = initTable[string, TilemapValue]()
  for prop in node.jarr("properties"):
    let name = prop.jstr("name")
    if name.len > 0:
      result[name] = tiledPropertyValue(prop)

proc ldtkFieldValue(field: JsonNode,
                    data: TilemapData): TilemapValue

proc ldtkTypedValue(typeName: string, value: JsonNode,
                    data: TilemapData): TilemapValue =
  if value == nil or value.kind == JNull:
    return TilemapValue(kind: tvkNone)
  if typeName.startsWith("Array<") and
      typeName.endsWith(">"):
    let inner = typeName[6 ..< typeName.len - 1]
    var items: seq[TilemapValue]
    if value.kind == JArray:
      for item in value.getElems():
        items.add ldtkTypedValue(inner, item, data)
    return TilemapValue(kind: tvkList, items: items)
  case typeName
  of "Int":
    TilemapValue(kind: tvkInt, intValue: int64(jnum(value)))
  of "Float":
    TilemapValue(kind: tvkFloat, floatValue: jnum(value))
  of "Bool":
    TilemapValue(kind: tvkBool,
                 boolValue: value.kind == JBool and
                   value.getBool())
  of "Color":
    TilemapValue(kind: tvkColor,
                 colorValue: parseColor(jstrVal(value)))
  of "Point":
    TilemapValue(kind: tvkPoint,
                 pointValue: vec2(
                   value.jint("cx").float32,
                   value.jint("cy").float32))
  of "EntityRef":
    TilemapValue(kind: tvkObjectRef,
                 stringValue: value.jstr("entityIid"))
  of "Tile":
    var tsIndex = -1
    let uid = value.jint("tilesetUid", -1)
    for i, ts in data.tilesets:
      if ts.uid == uid: tsIndex = i; break
    TilemapValue(
      kind: tvkTile, tileTileset: tsIndex, tileId: -1,
      tileRect: rect(value.jint("x").float32,
                     value.jint("y").float32,
                     value.jint("w").float32,
                     value.jint("h").float32))
  else:  # String, Multiline, FilePath, Enum.*
    if value.kind == JString:
      TilemapValue(kind: tvkString,
                   stringValue: value.getStr())
    else:
      valueFromJson(value)

proc ldtkFieldValue(field: JsonNode,
                    data: TilemapData): TilemapValue =
  ldtkTypedValue(field.jstr("__type", "String"),
                 field.jget("__value"), data)

proc ldtkFields(node: JsonNode, key: string,
                data: TilemapData):
    Table[string, TilemapValue] =
  result = initTable[string, TilemapValue]()
  for field in node.jarr(key):
    let name = field.jstr("__identifier")
    if name.len > 0:
      result[name] = ldtkFieldValue(field, data)

# ------------------------------------------------------- cell making

proc resolveGid(data: TilemapData, gid: uint32,
                cell: var TilemapCell) =
  cell.gid = gid
  cell.flipH = (gid and GidFlipH) != 0
  cell.flipV = (gid and GidFlipV) != 0
  cell.flipD = (gid and (GidFlipD or GidHex120)) != 0
  let id = int(gid and GidMask)
  cell.tileset = -1
  cell.tileId = -1
  if id == 0: return
  var best = -1
  var bestFirst = -1
  for i, ts in data.tilesets:
    if ts.firstGid > 0 and ts.firstGid <= id and
        ts.firstGid > bestFirst:
      best = i
      bestFirst = ts.firstGid
  if best >= 0:
    cell.tileset = best
    cell.tileId = id - bestFirst

proc makeCell(data: TilemapData, gid: uint32): TilemapCell =
  result.alpha = 1
  result.tileset = -1
  result.tileId = -1
  resolveGid(data, gid, result)

proc allocGrid(layer: LayerData, originX, originY,
               width, height: int) =
  if width < 0 or height < 0 or
      width * height > MaxCellsPerLayer:
    fail("layer grid too large: " & $width & "x" & $height)
  layer.originX = originX
  layer.originY = originY
  layer.gridWidth = width
  layer.gridHeight = height
  layer.cells = newSeq[TilemapCell](width * height)
  for i in 0 ..< layer.cells.len:
    layer.cells[i].tileset = -1
    layer.cells[i].tileId = -1
    layer.cells[i].alpha = 1

proc cellIndex(layer: LayerData, x, y: int): int =
  let lx = x - layer.originX
  let ly = y - layer.originY
  if lx < 0 or ly < 0 or lx >= layer.gridWidth or
      ly >= layer.gridHeight:
    -1
  else:
    ly * layer.gridWidth + lx

proc expandGrid(layer: LayerData, x, y: int) =
  ## Grow the dense grid to include (x, y) — SetTilemapCell
  ## on infinite maps.
  if layer.gridWidth == 0:
    allocGrid(layer, x, y, 1, 1)
    return
  let minX = min(layer.originX, x)
  let minY = min(layer.originY, y)
  let maxX = max(layer.originX + layer.gridWidth - 1, x)
  let maxY = max(layer.originY + layer.gridHeight - 1, y)
  let newW = maxX - minX + 1
  let newH = maxY - minY + 1
  if newW * newH > MaxCellsPerLayer:
    fail("layer grid too large after expansion")
  var cells = newSeq[TilemapCell](newW * newH)
  for i in 0 ..< cells.len:
    cells[i].tileset = -1
    cells[i].tileId = -1
    cells[i].alpha = 1
  for ly in 0 ..< layer.gridHeight:
    for lx in 0 ..< layer.gridWidth:
      cells[(layer.originY + ly - minY) * newW +
            (layer.originX + lx - minX)] =
        layer.cells[ly * layer.gridWidth + lx]
  layer.originX = minX
  layer.originY = minY
  layer.gridWidth = newW
  layer.gridHeight = newH
  layer.cells = cells

# ------------------------------------------------------ image source

proc splitImageSource(source, baseDir: string):
    tuple[path: string, bytes: seq[uint8]] =
  ## Embedded data URIs (Tiled can embed images) decode to
  ## bytes; plain paths resolve against the referencing file.
  if source.startsWith("data:"):
    let comma = source.find(',')
    if comma > 0 and source[0 ..< comma].contains("base64"):
      return ("", decodeBase64Safe(source[comma + 1 .. ^1]))
    return ("", @[])
  (normalizeRelPath(baseDir, source), @[])

proc ensureTexture(data: TilemapData, path: string,
                   bytes: seq[uint8],
                   texture: var Texture2D,
                   tried: var bool) =
  if texture.internalTex != nil or tried: return
  if not data.options.loadTextures: return
  if not IsWindowReady(): return  # retry once a window exists
  tried = true
  var image: Image
  if bytes.len > 0:
    let ext = if path.len > 0: "." & path.splitFile().ext
              else: ".png"
    image = LoadImageFromMemory(ext, bytes)
  elif data.options.fileResolver != nil:
    let raw = data.readExternal(path)
    if raw.len > 0:
      image = LoadImageFromMemory(
        "." & path.splitFile().ext, raw)
  elif path.len > 0:
    image = LoadImage(path)
  if IsImageValid(image):
    texture = LoadTextureFromImage(image)
    UnloadImage(image)
  else:
    TraceLog(LOG_WARNING,
             "TILEMAP: Failed to load image: %s", path)

proc tilesetTexture(data: TilemapData,
                    ts: TilesetData): Texture2D =
  if ts.hasOverride: return ts.overrideTexture
  ensureTexture(data, ts.imagePath, ts.imageBytes,
                ts.texture, ts.textureTried)
  ts.texture

proc tileSourceRect(ts: TilesetData, tileId: int): Rectangle =
  let cols = max(ts.columns, 1)
  let col = tileId mod cols
  let row = tileId div cols
  rect((ts.margin + col * (ts.tileWidth + ts.spacing)).float32,
       (ts.margin + row * (ts.tileHeight + ts.spacing)).float32,
       ts.tileWidth.float32, ts.tileHeight.float32)

# ---------------------------------------------------------- Tiled JSON

proc parseTiledTilesetXml(data: TilemapData, text: string,
                          baseDir: string,
                          firstGid: int): TilesetData

proc parseTiledObject(data: TilemapData, node: JsonNode,
                      baseDir: string, depth: int):
    TilemapObject

proc applyTemplate(data: TilemapData, obj: var TilemapObject,
                   node: JsonNode, baseDir: string,
                   depth: int) =
  let source = node.jstr("template")
  if source.len == 0 or depth > 8: return
  if not data.options.resolveExternalFiles and
      data.options.fileResolver == nil:
    return
  let path = normalizeRelPath(baseDir, source)
  let raw = data.readExternal(path)
  if raw.len == 0:
    TraceLog(LOG_WARNING,
             "TILEMAP: Template not found: %s", path)
    return
  let text = bytesToString(raw)
  var tmplObj: TilemapObject
  var found = false
  if path.toLowerAscii().endsWith(".tx") or
      text.strip().startsWith("<"):
    discard  # XML templates handled by the XML parser path
    return
  else:
    let root = parseJsonSafe(text)
    let inner = root.jget("object")
    if inner != nil:
      tmplObj = parseTiledObject(data, inner, dirOf(path),
                                 depth + 1)
      found = true
  if not found: return
  # Template supplies defaults; instance values already set
  # win when they differ from the zero value, properties
  # merge by name with the instance winning.
  if obj.name.len == 0: obj.name = tmplObj.name
  if obj.className.len == 0: obj.className = tmplObj.className
  if obj.size.x == 0 and obj.size.y == 0:
    obj.size = tmplObj.size
  if obj.gid == 0:
    obj.gid = tmplObj.gid
    obj.tileset = tmplObj.tileset
    obj.tileId = tmplObj.tileId
  if obj.points.len == 0: obj.points = tmplObj.points
  if obj.text.len == 0: obj.text = tmplObj.text
  if obj.kind == tokRectangle and
      tmplObj.kind != tokRectangle:
    obj.kind = tmplObj.kind
  for key, val in tmplObj.properties:
    if not obj.properties.hasKey(key):
      obj.properties[key] = val

proc parseTiledObject(data: TilemapData, node: JsonNode,
                      baseDir: string, depth: int):
    TilemapObject =
  result.id = node.jint("id")
  result.name = node.jstr("name")
  result.className = node.jstr("class", node.jstr("type"))
  result.position = vec2(node.jfloat("x").float32,
                         node.jfloat("y").float32)
  result.size = vec2(node.jfloat("width").float32,
                     node.jfloat("height").float32)
  result.rotation = node.jfloat("rotation").float32
  result.visible = node.jbool("visible", true)
  result.opacity = node.jfloat("opacity", 1).float32
  result.pivot = vec2(0, 0)
  result.color = WHITE
  result.tileset = -1
  result.tileId = -1
  result.properties = tiledPropertiesJson(node)
  result.kind = tokRectangle
  if node.jbool("ellipse"):
    result.kind = tokEllipse
  elif node.jbool("capsule"):
    result.kind = tokCapsule
  elif node.jbool("point"):
    result.kind = tokPoint
  elif node.jget("polygon") != nil:
    result.kind = tokPolygon
    for p in node.jarr("polygon"):
      result.points.add vec2(
        result.position.x + p.jfloat("x").float32,
        result.position.y + p.jfloat("y").float32)
  elif node.jget("polyline") != nil:
    result.kind = tokPolyline
    for p in node.jarr("polyline"):
      result.points.add vec2(
        result.position.x + p.jfloat("x").float32,
        result.position.y + p.jfloat("y").float32)
  elif node.jget("text") != nil:
    result.kind = tokText
    result.text = node.jget("text").jstr("text")
  let gid = uint32(node.jint("gid"))
  if gid != 0:
    result.kind = tokTile
    result.gid = gid
    var cell = makeCell(data, gid)
    result.tileset = cell.tileset
    result.tileId = cell.tileId
    if cell.tileset >= 0:
      result.tileRect = tileSourceRect(
        data.tilesets[cell.tileset], cell.tileId)
  applyTemplate(data, result, node, baseDir, depth)

proc parseTiledTilesetJson(data: TilemapData, node: JsonNode,
                           baseDir: string,
                           firstGid: int): TilesetData =
  result = TilesetData(uid: -1, firstGid: firstGid,
                       renderSize: "tile")
  result.name = node.jstr("name")
  result.tileWidth = node.jint("tilewidth")
  result.tileHeight = node.jint("tileheight")
  result.tileCount = node.jint("tilecount")
  result.columns = node.jint("columns")
  result.margin = node.jint("margin")
  result.spacing = node.jint("spacing")
  result.objectAlignment = node.jstr("objectalignment")
  result.fillMode = node.jstr("fillmode")
  result.renderSize = node.jstr("tilerendersize", "tile")
  let offset = node.jget("tileoffset")
  if offset != nil:
    result.tileOffset = vec2(offset.jfloat("x").float32,
                             offset.jfloat("y").float32)
  let grid = node.jget("grid")
  if grid != nil:
    result.gridOrientation = grid.jstr("orientation")
    result.gridWidth = grid.jint("width")
    result.gridHeight = grid.jint("height")
  let image = node.jstr("image")
  if image.len > 0:
    let (path, bytes) = splitImageSource(image, baseDir)
    result.imagePath = path
    result.imageBytes = bytes
  result.imageWidth = node.jint("imagewidth")
  result.imageHeight = node.jint("imageheight")
  if result.columns == 0 and result.imageWidth > 0 and
      result.tileWidth > 0:
    result.columns = max(1, (result.imageWidth -
      2 * result.margin + result.spacing) div
      (result.tileWidth + result.spacing))
  result.properties = tiledPropertiesJson(node)
  result.tiles = initTable[int, TileInfo]()
  for tile in node.jarr("tiles"):
    var info: TileInfo
    info.className = tile.jstr("class", tile.jstr("type"))
    info.properties = tiledPropertiesJson(tile)
    for frame in tile.jarr("animation"):
      info.animation.add (frame.jint("tileid"),
                          frame.jint("duration"))
    let group = tile.jget("objectgroup")
    if group != nil:
      for objNode in group.jarr("objects"):
        let obj = parseTiledObject(data, objNode, baseDir, 0)
        var shape = TilemapShape(
          rect: rect(obj.position.x, obj.position.y,
                     obj.size.x, obj.size.y),
          points: obj.points, rotation: obj.rotation,
          category: data.options.collisionProperty)
        shape.kind = case obj.kind
          of tokEllipse: tskEllipse
          of tokCapsule: tskCapsule
          of tokPolygon: tskPolygon
          of tokPolyline: tskPolyline
          of tokPoint: tskPoint
          else: tskRect
        info.collision.add shape
    let tileImage = tile.jstr("image")
    if tileImage.len > 0:
      let (path, bytes) = splitImageSource(tileImage, baseDir)
      info.imagePath = path
      info.imageBytes = bytes
      info.imageWidth = tile.jint("imagewidth")
      info.imageHeight = tile.jint("imageheight")
    result.tiles[tile.jint("id")] = info
  for wang in node.jarr("wangsets"):
    result.wangSetNames.add wang.jstr("name")

proc loadTiledTileset(data: TilemapData, node: JsonNode,
                      baseDir: string) =
  let firstGid = node.jint("firstgid", 1)
  let source = node.jstr("source")
  if source.len == 0:
    data.tilesets.add parseTiledTilesetJson(
      data, node, baseDir, firstGid)
    return
  if not data.options.resolveExternalFiles and
      data.options.fileResolver == nil:
    TraceLog(LOG_WARNING,
             "TILEMAP: External tileset skipped: %s", source)
    return
  let path = normalizeRelPath(baseDir, source)
  let raw = data.readExternal(path)
  if raw.len == 0:
    TraceLog(LOG_WARNING,
             "TILEMAP: Tileset not found: %s", path)
    # Keep a placeholder so gid resolution stays aligned.
    data.tilesets.add TilesetData(
      uid: -1, firstGid: firstGid, name: source,
      tileWidth: 0, tileHeight: 0, renderSize: "tile",
      tiles: initTable[int, TileInfo](),
      properties: initTable[string, TilemapValue]())
    return
  let text = bytesToString(raw)
  if path.toLowerAscii().endsWith(".tsx") or
      text.strip().startsWith("<"):
    data.tilesets.add parseTiledTilesetXml(
      data, text, dirOf(path), firstGid)
  else:
    data.tilesets.add parseTiledTilesetJson(
      data, parseJsonSafe(text), dirOf(path), firstGid)

proc fillCellsFromGids(data: TilemapData, layer: LayerData,
                       gids: seq[uint32], originX, originY,
                       width, height: int) =
  if gids.len < width * height:
    fail("tile layer data shorter than its dimensions")
  for y in 0 ..< height:
    for x in 0 ..< width:
      let idx = layer.cellIndex(originX + x, originY + y)
      if idx >= 0:
        layer.cells[idx] =
          makeCell(data, gids[y * width + x])

proc parseTiledLayerJson(data: TilemapData, level: LevelData,
                         node: JsonNode, baseDir: string,
                         parent: int) =
  if level.layers.len >= MaxLayersPerLevel:
    fail("too many layers")
  let layer = LayerData(parent: parent, tint: WHITE,
                        parallax: vec2(1, 1), tilesetHint: -1)
  layer.name = node.jstr("name")
  layer.visible = node.jbool("visible", true)
  layer.opacity = node.jfloat("opacity", 1).float32
  let tint = node.jstr("tintcolor")
  if tint.len > 0: layer.tint = parseColor(tint)
  layer.offset = vec2(node.jfloat("offsetx").float32,
                      node.jfloat("offsety").float32)
  layer.parallax = vec2(
    node.jfloat("parallaxfactorx", 1).float32,
    node.jfloat("parallaxfactory", 1).float32)
  layer.className = node.jstr("class")
  layer.properties = tiledPropertiesJson(node)
  layer.intGridNames = initTable[int, string]()
  let kind = node.jstr("type")
  let index = level.layers.len
  level.layers.add layer
  if parent >= 0:
    level.layers[parent].children.add index
  case kind
  of "group":
    layer.kind = tlkGroup
    for child in node.jarr("layers"):
      parseTiledLayerJson(data, level, child, baseDir, index)
  of "objectgroup":
    layer.kind = tlkObjects
    for objNode in node.jarr("objects"):
      if layer.objects.len >= MaxObjectsPerLevel:
        fail("too many objects")
      var obj = parseTiledObject(data, objNode, baseDir, 0)
      obj.layerIndex = index
      layer.objects.add obj
  of "imagelayer":
    layer.kind = tlkImage
    let image = node.jstr("image")
    if image.len > 0:
      let (path, bytes) = splitImageSource(image, baseDir)
      layer.imagePath = path
      layer.imageBytes = bytes
    layer.imageWidth = node.jint("imagewidth")
    layer.imageHeight = node.jint("imageheight")
    layer.repeatX = node.jbool("repeatx")
    layer.repeatY = node.jbool("repeaty")
  else:  # tilelayer
    layer.kind = tlkTiles
    layer.tileWidth = level.tileWidth
    layer.tileHeight = level.tileHeight
    let encoding = node.jstr("encoding")
    let compression = node.jstr("compression")
    let chunks = node.jarr("chunks")
    if chunks.len > 0:
      var minX = high(int); var minY = high(int)
      var maxX = low(int); var maxY = low(int)
      for chunk in chunks:
        minX = min(minX, chunk.jint("x"))
        minY = min(minY, chunk.jint("y"))
        maxX = max(maxX, chunk.jint("x") +
                   chunk.jint("width"))
        maxY = max(maxY, chunk.jint("y") +
                   chunk.jint("height"))
      allocGrid(layer, minX, minY, maxX - minX, maxY - minY)
      for chunk in chunks:
        let w = chunk.jint("width")
        let h = chunk.jint("height")
        var gids: seq[uint32]
        let chunkData = chunk.jget("data")
        if chunkData != nil and chunkData.kind == JArray:
          for v in chunkData.getElems():
            gids.add uint32(int64(jnum(v)))
        elif chunkData != nil and
            chunkData.kind == JString:
          let raw = decodeBase64Safe(chunkData.getStr())
          gids = gidsFromBytes(decompressLayer(
            raw, compression, w * h * 4))
        fillCellsFromGids(data, layer, gids,
                          chunk.jint("x"), chunk.jint("y"),
                          w, h)
    else:
      let w = node.jint("width", level.gridWidth)
      let h = node.jint("height", level.gridHeight)
      allocGrid(layer, 0, 0, w, h)
      let layerData = node.jget("data")
      var gids: seq[uint32]
      if layerData != nil and layerData.kind == JArray:
        checkCount(layerData.len, MaxCellsPerLayer, "cell")
        for v in layerData.getElems():
          gids.add uint32(int64(jnum(v)))
      elif layerData != nil and layerData.kind == JString:
        if encoding == "base64":
          let raw = decodeBase64Safe(layerData.getStr())
          gids = gidsFromBytes(decompressLayer(
            raw, compression, w * h * 4))
        else:  # CSV in a string (older exports)
          for part in layerData.getStr().split(','):
            let trimmed = part.strip()
            if trimmed.len > 0:
              gids.add uint32(parseBiggestInt(trimmed))
      fillCellsFromGids(data, layer, gids, 0, 0, w, h)

proc orientationFromName(name: string): TilemapOrientation =
  case name.toLowerAscii()
  of "isometric": toIsometric
  of "staggered": toStaggered
  of "hexagonal": toHexagonal
  else: toOrthogonal

proc parseTiledMapJson(data: TilemapData, root: JsonNode,
                       baseDir: string,
                       worldOffset: Vector2): LevelData =
  result = LevelData(bgParallax: vec2(1, 1))
  result.name = root.jstr("name", "Level")
  result.gridWidth = root.jint("width")
  result.gridHeight = root.jint("height")
  result.tileWidth = root.jint("tilewidth")
  result.tileHeight = root.jint("tileheight")
  if result.tileWidth <= 0 or result.tileHeight <= 0:
    fail("Tiled map has no tile size")
  result.orientation =
    orientationFromName(root.jstr("orientation"))
  result.renderOrder = root.jstr("renderorder", "right-down")
  result.hexSideLength = root.jint("hexsidelength")
  result.staggerAxis = root.jstr("staggeraxis", "y")
  result.staggerIndex = root.jstr("staggerindex", "odd")
  result.className = root.jstr("class", root.jstr("type"))
  let bg = root.jstr("backgroundcolor")
  if bg.len > 0:
    result.backgroundColor = parseColor(bg)
    result.hasBackgroundColor = true
  result.properties = tiledPropertiesJson(root)
  result.bounds = rect(worldOffset.x, worldOffset.y,
    (result.gridWidth * result.tileWidth).float32,
    (result.gridHeight * result.tileHeight).float32)
  for tsNode in root.jarr("tilesets"):
    loadTiledTileset(data, tsNode, baseDir)
  for layerNode in root.jarr("layers"):
    parseTiledLayerJson(data, result, layerNode, baseDir, -1)
  # Infinite maps: bounds from the union of layer grids.
  if root.jbool("infinite"):
    var minX = high(int); var minY = high(int)
    var maxX = low(int); var maxY = low(int)
    for layer in result.layers:
      if layer.gridWidth > 0:
        minX = min(minX, layer.originX)
        minY = min(minY, layer.originY)
        maxX = max(maxX, layer.originX + layer.gridWidth)
        maxY = max(maxY, layer.originY + layer.gridHeight)
    if maxX > minX:
      result.gridWidth = maxX - minX
      result.gridHeight = maxY - minY
      result.bounds = rect(
        worldOffset.x + (minX * result.tileWidth).float32,
        worldOffset.y + (minY * result.tileHeight).float32,
        (result.gridWidth * result.tileWidth).float32,
        (result.gridHeight * result.tileHeight).float32)

# ----------------------------------------------------------- Tiled XML

proc xmlAttr(node: XmlNode, name: string,
             default = ""): string =
  if node == nil: return default
  let v = node.attr(name)
  if v.len == 0: default else: v

proc xmlInt(node: XmlNode, name: string,
            default = 0): int =
  let v = node.xmlAttr(name)
  if v.len == 0: return default
  try: parseInt(v) except ValueError: default

proc xmlFloat(node: XmlNode, name: string,
              default = 0.0): float64 =
  let v = node.xmlAttr(name)
  if v.len == 0: return default
  try: parseFloat(v) except ValueError: default

proc xmlBool(node: XmlNode, name: string,
             default = false): bool =
  let v = node.xmlAttr(name)
  if v.len == 0: return default
  v == "1" or v.toLowerAscii() == "true"

proc xmlChild(node: XmlNode, tag: string): XmlNode =
  if node == nil: return nil
  for child in node:
    if child.kind == xnElement and child.tag == tag:
      return child
  nil

proc xmlChildren(node: XmlNode, tag: string): seq[XmlNode] =
  if node == nil: return @[]
  for child in node:
    if child.kind == xnElement and child.tag == tag:
      result.add child

proc checkXmlSafe(text: string) =
  if text.contains("<!ENTITY"):
    fail("XML entity declarations are not accepted")
  var depth = 0
  var i = 0
  while i < text.len:
    if text[i] == '<' and i + 1 < text.len:
      if text[i + 1] == '/':
        dec depth
      elif text[i + 1] notin {'!', '?'}:
        # self-closing tags do not nest; approximate by
        # looking for "/>" before the next '>'
        let close = text.find('>', i)
        if close > i and text[close - 1] != '/':
          inc depth
          if depth > 512:
            fail("XML nesting too deep")
    inc i

proc parseXmlSafe(text: string): XmlNode =
  checkXmlSafe(text)
  result = parseXml(stripBom(text))
  if result == nil:
    fail("empty XML document")

proc xmlPropertyValue(prop: XmlNode): TilemapValue =
  let kind = prop.xmlAttr("type", "string")
  var raw = prop.xmlAttr("value")
  if raw.len == 0 and prop.len > 0:
    raw = prop.innerText.strip()
  case kind
  of "bool":
    TilemapValue(kind: tvkBool,
                 boolValue: raw == "true" or raw == "1")
  of "int":
    TilemapValue(kind: tvkInt,
                 intValue: try: parseBiggestInt(raw)
                           except ValueError: 0)
  of "float":
    TilemapValue(kind: tvkFloat,
                 floatValue: try: parseFloat(raw)
                             except ValueError: 0.0)
  of "color":
    TilemapValue(kind: tvkColor, colorValue: parseColor(raw))
  of "object":
    TilemapValue(kind: tvkObjectRef, stringValue: raw)
  of "class":
    var members = initTable[string, TilemapValue]()
    let nested = prop.xmlChild("properties")
    if nested != nil:
      for member in nested.xmlChildren("property"):
        members[member.xmlAttr("name")] =
          xmlPropertyValue(member)
    TilemapValue(kind: tvkClass,
                 className: prop.xmlAttr("propertytype"),
                 members: members)
  of "list":
    var items: seq[TilemapValue]
    for item in prop.xmlChildren("property"):
      items.add xmlPropertyValue(item)
    TilemapValue(kind: tvkList, items: items)
  else:
    TilemapValue(kind: tvkString, stringValue: raw)

proc xmlProperties(node: XmlNode):
    Table[string, TilemapValue] =
  result = initTable[string, TilemapValue]()
  let props = node.xmlChild("properties")
  if props == nil: return
  for prop in props.xmlChildren("property"):
    let name = prop.xmlAttr("name")
    if name.len > 0:
      result[name] = xmlPropertyValue(prop)

proc parsePointsAttr(text: string,
                     origin: Vector2): seq[Vector2] =
  for pair in text.strip().splitWhitespace():
    let xy = pair.split(',')
    if xy.len == 2:
      try:
        result.add vec2(origin.x + parseFloat(xy[0]).float32,
                        origin.y + parseFloat(xy[1]).float32)
      except ValueError:
        discard

proc parseTiledObjectXml(data: TilemapData, node: XmlNode,
                         baseDir: string,
                         depth: int): TilemapObject =
  result.id = node.xmlInt("id")
  result.name = node.xmlAttr("name")
  result.className = node.xmlAttr("class",
                                  node.xmlAttr("type"))
  result.position = vec2(node.xmlFloat("x").float32,
                         node.xmlFloat("y").float32)
  result.size = vec2(node.xmlFloat("width").float32,
                     node.xmlFloat("height").float32)
  result.rotation = node.xmlFloat("rotation").float32
  result.visible = node.xmlBool("visible", true)
  result.opacity = node.xmlFloat("opacity", 1).float32
  result.color = WHITE
  result.tileset = -1
  result.tileId = -1
  result.properties = xmlProperties(node)
  result.kind = tokRectangle
  if node.xmlChild("ellipse") != nil:
    result.kind = tokEllipse
  elif node.xmlChild("capsule") != nil:
    result.kind = tokCapsule
  elif node.xmlChild("point") != nil:
    result.kind = tokPoint
  elif node.xmlChild("polygon") != nil:
    result.kind = tokPolygon
    result.points = parsePointsAttr(
      node.xmlChild("polygon").xmlAttr("points"),
      result.position)
  elif node.xmlChild("polyline") != nil:
    result.kind = tokPolyline
    result.points = parsePointsAttr(
      node.xmlChild("polyline").xmlAttr("points"),
      result.position)
  elif node.xmlChild("text") != nil:
    result.kind = tokText
    result.text = node.xmlChild("text").innerText
  let gid = uint32(node.xmlInt("gid"))
  if gid != 0:
    result.kind = tokTile
    result.gid = gid
    var cell = makeCell(data, gid)
    result.tileset = cell.tileset
    result.tileId = cell.tileId
    if cell.tileset >= 0:
      result.tileRect = tileSourceRect(
        data.tilesets[cell.tileset], cell.tileId)
  # XML template reference
  let tmpl = node.xmlAttr("template")
  if tmpl.len > 0 and depth <= 8 and
      (data.options.resolveExternalFiles or
       data.options.fileResolver != nil):
    let path = normalizeRelPath(baseDir, tmpl)
    let raw = data.readExternal(path)
    if raw.len > 0:
      let text = bytesToString(raw)
      var tmplObj: TilemapObject
      var found = false
      if text.strip().startsWith("<"):
        let root = parseXmlSafe(text)
        let inner = root.xmlChild("object")
        if inner != nil:
          tmplObj = parseTiledObjectXml(
            data, inner, dirOf(path), depth + 1)
          found = true
      else:
        let root = parseJsonSafe(text)
        let inner = root.jget("object")
        if inner != nil:
          tmplObj = parseTiledObject(
            data, inner, dirOf(path), depth + 1)
          found = true
      if found:
        if result.name.len == 0: result.name = tmplObj.name
        if result.className.len == 0:
          result.className = tmplObj.className
        if result.size.x == 0 and result.size.y == 0:
          result.size = tmplObj.size
        if result.gid == 0:
          result.gid = tmplObj.gid
          result.tileset = tmplObj.tileset
          result.tileId = tmplObj.tileId
        if result.points.len == 0:
          result.points = tmplObj.points
        if result.text.len == 0: result.text = tmplObj.text
        for key, val in tmplObj.properties:
          if not result.properties.hasKey(key):
            result.properties[key] = val

proc parseTiledTilesetXml(data: TilemapData, text: string,
                          baseDir: string,
                          firstGid: int): TilesetData =
  let root = parseXmlSafe(text)
  result = TilesetData(uid: -1, firstGid: firstGid,
                       renderSize: "tile")
  result.name = root.xmlAttr("name")
  result.tileWidth = root.xmlInt("tilewidth")
  result.tileHeight = root.xmlInt("tileheight")
  if result.tileWidth <= 0 or result.tileHeight <= 0:
    fail("TMX map has no tile size")
  result.tileCount = root.xmlInt("tilecount")
  result.columns = root.xmlInt("columns")
  result.margin = root.xmlInt("margin")
  result.spacing = root.xmlInt("spacing")
  result.objectAlignment = root.xmlAttr("objectalignment")
  result.fillMode = root.xmlAttr("fillmode")
  result.renderSize = root.xmlAttr("tilerendersize", "tile")
  let offset = root.xmlChild("tileoffset")
  if offset != nil:
    result.tileOffset = vec2(offset.xmlFloat("x").float32,
                             offset.xmlFloat("y").float32)
  let grid = root.xmlChild("grid")
  if grid != nil:
    result.gridOrientation = grid.xmlAttr("orientation")
    result.gridWidth = grid.xmlInt("width")
    result.gridHeight = grid.xmlInt("height")
  let image = root.xmlChild("image")
  if image != nil:
    let source = image.xmlAttr("source")
    if source.len > 0:
      let (path, bytes) = splitImageSource(source, baseDir)
      result.imagePath = path
      result.imageBytes = bytes
    else:
      # Embedded image data (format + base64 text).
      let rawText = image.innerText.strip()
      if rawText.len > 0:
        result.imageBytes = decodeBase64Safe(rawText)
    result.imageWidth = image.xmlInt("width")
    result.imageHeight = image.xmlInt("height")
  if result.columns == 0 and result.imageWidth > 0 and
      result.tileWidth > 0:
    result.columns = max(1, (result.imageWidth -
      2 * result.margin + result.spacing) div
      (result.tileWidth + result.spacing))
  result.properties = xmlProperties(root)
  result.tiles = initTable[int, TileInfo]()
  for tile in root.xmlChildren("tile"):
    var info: TileInfo
    info.className = tile.xmlAttr("class",
                                  tile.xmlAttr("type"))
    info.properties = xmlProperties(tile)
    let animation = tile.xmlChild("animation")
    if animation != nil:
      for frame in animation.xmlChildren("frame"):
        info.animation.add (frame.xmlInt("tileid"),
                            frame.xmlInt("duration"))
    let group = tile.xmlChild("objectgroup")
    if group != nil:
      for objNode in group.xmlChildren("object"):
        let obj = parseTiledObjectXml(data, objNode,
                                      baseDir, 0)
        var shape = TilemapShape(
          rect: rect(obj.position.x, obj.position.y,
                     obj.size.x, obj.size.y),
          points: obj.points, rotation: obj.rotation,
          category: data.options.collisionProperty)
        shape.kind = case obj.kind
          of tokEllipse: tskEllipse
          of tokCapsule: tskCapsule
          of tokPolygon: tskPolygon
          of tokPolyline: tskPolyline
          of tokPoint: tskPoint
          else: tskRect
        info.collision.add shape
    let tileImage = tile.xmlChild("image")
    if tileImage != nil:
      let source = tileImage.xmlAttr("source")
      if source.len > 0:
        let (path, bytes) = splitImageSource(source, baseDir)
        info.imagePath = path
        info.imageBytes = bytes
      info.imageWidth = tileImage.xmlInt("width")
      info.imageHeight = tileImage.xmlInt("height")
    result.tiles[tile.xmlInt("id")] = info
  let wangsets = root.xmlChild("wangsets")
  if wangsets != nil:
    for wang in wangsets.xmlChildren("wangset"):
      result.wangSetNames.add wang.xmlAttr("name")

proc xmlDataGids(data: TilemapData, dataNode: XmlNode,
                 width, height: int): seq[uint32] =
  if dataNode == nil: return @[]
  let encoding = dataNode.xmlAttr("encoding")
  let compression = dataNode.xmlAttr("compression")
  case encoding
  of "base64":
    let raw = decodeBase64Safe(dataNode.innerText)
    result = gidsFromBytes(decompressLayer(
      raw, compression, width * height * 4))
  of "csv":
    for part in dataNode.innerText.split(','):
      let trimmed = part.strip()
      if trimmed.len > 0:
        result.add uint32(parseBiggestInt(trimmed))
        if result.len > MaxCellsPerLayer:
          fail("tile layer data too large")
  else:
    # <tile gid=".."/> elements
    for tile in dataNode.xmlChildren("tile"):
      result.add uint32(tile.xmlInt("gid"))
      if result.len > MaxCellsPerLayer:
        fail("tile layer data too large")

proc parseTiledLayerXml(data: TilemapData, level: LevelData,
                        node: XmlNode, baseDir: string,
                        parent: int) =
  if level.layers.len >= MaxLayersPerLevel:
    fail("too many layers")
  let layer = LayerData(parent: parent, tint: WHITE,
                        parallax: vec2(1, 1), tilesetHint: -1)
  layer.name = node.xmlAttr("name")
  layer.visible = node.xmlBool("visible", true)
  layer.opacity = node.xmlFloat("opacity", 1).float32
  let tint = node.xmlAttr("tintcolor")
  if tint.len > 0: layer.tint = parseColor(tint)
  layer.offset = vec2(node.xmlFloat("offsetx").float32,
                      node.xmlFloat("offsety").float32)
  layer.parallax = vec2(
    node.xmlFloat("parallaxfactorx", 1).float32,
    node.xmlFloat("parallaxfactory", 1).float32)
  layer.className = node.xmlAttr("class")
  layer.properties = xmlProperties(node)
  layer.intGridNames = initTable[int, string]()
  let index = level.layers.len
  level.layers.add layer
  if parent >= 0:
    level.layers[parent].children.add index
  case node.tag
  of "group":
    layer.kind = tlkGroup
    for child in node:
      if child.kind == xnElement and
          child.tag in ["layer", "objectgroup",
                        "imagelayer", "group"]:
        parseTiledLayerXml(data, level, child, baseDir, index)
  of "objectgroup":
    layer.kind = tlkObjects
    for objNode in node.xmlChildren("object"):
      if layer.objects.len >= MaxObjectsPerLevel:
        fail("too many objects")
      var obj = parseTiledObjectXml(data, objNode,
                                    baseDir, 0)
      obj.layerIndex = index
      layer.objects.add obj
  of "imagelayer":
    layer.kind = tlkImage
    layer.repeatX = node.xmlBool("repeatx")
    layer.repeatY = node.xmlBool("repeaty")
    let image = node.xmlChild("image")
    if image != nil:
      let source = image.xmlAttr("source")
      if source.len > 0:
        let (path, bytes) = splitImageSource(source, baseDir)
        layer.imagePath = path
        layer.imageBytes = bytes
      elif image.innerText.strip().len > 0:
        layer.imageBytes =
          decodeBase64Safe(image.innerText)
      layer.imageWidth = image.xmlInt("width")
      layer.imageHeight = image.xmlInt("height")
  else:  # layer
    layer.kind = tlkTiles
    layer.tileWidth = level.tileWidth
    layer.tileHeight = level.tileHeight
    let dataNode = node.xmlChild("data")
    let chunks = if dataNode == nil: @[]
                 else: dataNode.xmlChildren("chunk")
    if chunks.len > 0:
      var minX = high(int); var minY = high(int)
      var maxX = low(int); var maxY = low(int)
      for chunk in chunks:
        minX = min(minX, chunk.xmlInt("x"))
        minY = min(minY, chunk.xmlInt("y"))
        maxX = max(maxX, chunk.xmlInt("x") +
                   chunk.xmlInt("width"))
        maxY = max(maxY, chunk.xmlInt("y") +
                   chunk.xmlInt("height"))
      allocGrid(layer, minX, minY, maxX - minX, maxY - minY)
      let encoding = dataNode.xmlAttr("encoding")
      let compression = dataNode.xmlAttr("compression")
      for chunk in chunks:
        let w = chunk.xmlInt("width")
        let h = chunk.xmlInt("height")
        var gids: seq[uint32]
        if encoding == "base64":
          let raw = decodeBase64Safe(chunk.innerText)
          gids = gidsFromBytes(decompressLayer(
            raw, compression, w * h * 4))
        elif encoding == "csv":
          for part in chunk.innerText.split(','):
            let trimmed = part.strip()
            if trimmed.len > 0:
              gids.add uint32(parseBiggestInt(trimmed))
        else:
          for tile in chunk.xmlChildren("tile"):
            gids.add uint32(tile.xmlInt("gid"))
        fillCellsFromGids(data, layer, gids,
                          chunk.xmlInt("x"),
                          chunk.xmlInt("y"), w, h)
    else:
      let w = node.xmlInt("width", level.gridWidth)
      let h = node.xmlInt("height", level.gridHeight)
      allocGrid(layer, 0, 0, w, h)
      let gids = xmlDataGids(data, dataNode, w, h)
      fillCellsFromGids(data, layer, gids, 0, 0, w, h)

proc parseTiledMapXml(data: TilemapData, text: string,
                      baseDir: string,
                      worldOffset: Vector2): LevelData =
  let root = parseXmlSafe(text)
  if root.tag != "map":
    fail("TMX root element is not <map>")
  result = LevelData(bgParallax: vec2(1, 1))
  result.name = "Level"
  result.gridWidth = root.xmlInt("width")
  result.gridHeight = root.xmlInt("height")
  result.tileWidth = root.xmlInt("tilewidth")
  result.tileHeight = root.xmlInt("tileheight")
  result.orientation =
    orientationFromName(root.xmlAttr("orientation"))
  result.renderOrder = root.xmlAttr("renderorder",
                                    "right-down")
  result.hexSideLength = root.xmlInt("hexsidelength")
  result.staggerAxis = root.xmlAttr("staggeraxis", "y")
  result.staggerIndex = root.xmlAttr("staggerindex", "odd")
  result.className = root.xmlAttr("class")
  let bg = root.xmlAttr("backgroundcolor")
  if bg.len > 0:
    result.backgroundColor = parseColor(bg)
    result.hasBackgroundColor = true
  result.properties = xmlProperties(root)
  result.bounds = rect(worldOffset.x, worldOffset.y,
    (result.gridWidth * result.tileWidth).float32,
    (result.gridHeight * result.tileHeight).float32)
  for tsNode in root.xmlChildren("tileset"):
    let firstGid = tsNode.xmlInt("firstgid", 1)
    let source = tsNode.xmlAttr("source")
    if source.len == 0:
      # Embedded tileset: serialize back through the same
      # parser by wrapping the node text.
      data.tilesets.add parseTiledTilesetXml(
        data, $tsNode, baseDir, firstGid)
    elif data.options.resolveExternalFiles or
        data.options.fileResolver != nil:
      let path = normalizeRelPath(baseDir, source)
      let raw = data.readExternal(path)
      if raw.len == 0:
        TraceLog(LOG_WARNING,
                 "TILEMAP: Tileset not found: %s", path)
        data.tilesets.add TilesetData(
          uid: -1, firstGid: firstGid, name: source,
          renderSize: "tile",
          tiles: initTable[int, TileInfo](),
          properties: initTable[string, TilemapValue]())
      else:
        let tsText = bytesToString(raw)
        if path.toLowerAscii().endsWith(".tsj") or
            tsText.strip().startsWith("{"):
          data.tilesets.add parseTiledTilesetJson(
            data, parseJsonSafe(tsText), dirOf(path),
            firstGid)
        else:
          data.tilesets.add parseTiledTilesetXml(
            data, tsText, dirOf(path), firstGid)
    else:
      TraceLog(LOG_WARNING,
               "TILEMAP: External tileset skipped: %s",
               source)
  for child in root:
    if child.kind == xnElement and
        child.tag in ["layer", "objectgroup",
                      "imagelayer", "group"]:
      parseTiledLayerXml(data, result, child, baseDir, -1)
  if root.xmlBool("infinite"):
    var minX = high(int); var minY = high(int)
    var maxX = low(int); var maxY = low(int)
    for layer in result.layers:
      if layer.gridWidth > 0:
        minX = min(minX, layer.originX)
        minY = min(minY, layer.originY)
        maxX = max(maxX, layer.originX + layer.gridWidth)
        maxY = max(maxY, layer.originY + layer.gridHeight)
    if maxX > minX:
      result.gridWidth = maxX - minX
      result.gridHeight = maxY - minY
      result.bounds = rect(
        worldOffset.x + (minX * result.tileWidth).float32,
        worldOffset.y + (minY * result.tileHeight).float32,
        (result.gridWidth * result.tileWidth).float32,
        (result.gridHeight * result.tileHeight).float32)

# ---------------------------------------------------------------- LDtk

type LdtkDefs = object
  layerDefs: Table[int, JsonNode]
  entityDefs: Table[string, JsonNode]
  tilesetDefs: Table[int, JsonNode]
  enumTiles: Table[int, Table[int, seq[string]]]

proc parseLdtkTilesets(data: TilemapData, defs: JsonNode,
                       baseDir: string): LdtkDefs =
  result.layerDefs = initTable[int, JsonNode]()
  result.entityDefs = initTable[string, JsonNode]()
  result.tilesetDefs = initTable[int, JsonNode]()
  result.enumTiles =
    initTable[int, Table[int, seq[string]]]()
  if defs == nil: return
  for layerDef in defs.jarr("layers"):
    result.layerDefs[layerDef.jint("uid")] = layerDef
  for entityDef in defs.jarr("entities"):
    result.entityDefs[entityDef.jstr("identifier")] =
      entityDef
  for tsDef in defs.jarr("tilesets"):
    result.tilesetDefs[tsDef.jint("uid")] = tsDef
    let ts = TilesetData(uid: tsDef.jint("uid"),
                         firstGid: 0, renderSize: "tile")
    ts.name = tsDef.jstr("identifier")
    ts.tileWidth = tsDef.jint("tileGridSize")
    ts.tileHeight = tsDef.jint("tileGridSize")
    ts.margin = tsDef.jint("padding")
    ts.spacing = tsDef.jint("spacing")
    ts.imageWidth = tsDef.jint("pxWid")
    ts.imageHeight = tsDef.jint("pxHei")
    let relPath = tsDef.jstr("relPath")
    if relPath.len > 0:
      let (path, bytes) = splitImageSource(relPath, baseDir)
      ts.imagePath = path
      ts.imageBytes = bytes
    if ts.tileWidth > 0:
      ts.columns = max(1, (ts.imageWidth - 2 * ts.margin +
        ts.spacing) div (ts.tileWidth + ts.spacing))
      let rows = max(1, (ts.imageHeight - 2 * ts.margin +
        ts.spacing) div (ts.tileHeight + ts.spacing))
      ts.tileCount = ts.columns * rows
    ts.properties = initTable[string, TilemapValue]()
    ts.tiles = initTable[int, TileInfo]()
    for custom in tsDef.jarr("customData"):
      let tileId = custom.jint("tileId")
      var info = ts.tiles.getOrDefault(tileId)
      info.customData = custom.jstr("data")
      ts.tiles[tileId] = info
    for enumTag in tsDef.jarr("enumTags"):
      let valueId = enumTag.jstr("enumValueId")
      for tileNode in enumTag.jarr("tileIds"):
        let tileId = int(jnum(tileNode))
        var info = ts.tiles.getOrDefault(tileId)
        info.enumTags.add valueId
        ts.tiles[tileId] = info
    data.tilesets.add ts

proc ldtkTilesetIndex(data: TilemapData, uid: int): int =
  result = -1
  for i, ts in data.tilesets:
    if ts.uid == uid: return i

proc parseLdtkLevel(data: TilemapData, node: JsonNode,
                    defs: LdtkDefs, baseDir: string,
                    worldIndex: int): LevelData =
  result = LevelData(bgParallax: vec2(1, 1),
                     worldIndex: worldIndex)
  result.name = node.jstr("identifier", "Level")
  result.iid = node.jstr("iid")
  result.orientation = toOrthogonal
  result.renderOrder = "right-down"
  result.staggerAxis = "y"
  result.staggerIndex = "odd"
  let pxW = node.jint("pxWid")
  let pxH = node.jint("pxHei")
  result.bounds = rect(node.jint("worldX").float32,
                       node.jint("worldY").float32,
                       pxW.float32, pxH.float32)
  let bgColor = node.jstr("__bgColor",
                          node.jstr("bgColor"))
  if bgColor.len > 0:
    result.backgroundColor = parseColor(bgColor)
    result.hasBackgroundColor = true
  let bgRel = node.jstr("bgRelPath")
  if bgRel.len > 0:
    let (path, bytes) = splitImageSource(bgRel, baseDir)
    result.bgImagePath = path
    result.bgImageBytes = bytes
  let bgPos = node.jget("bgPos")
  if bgPos != nil:
    let crop = bgPos.jarr("cropRect")
    if crop.len == 4:
      result.bgCrop = rect(jnum(crop[0]).float32,
                           jnum(crop[1]).float32,
                           jnum(crop[2]).float32,
                           jnum(crop[3]).float32)
    let topLeft = bgPos.jarr("topLeftPx")
    if topLeft.len == 2:
      result.bgOffset = vec2(jnum(topLeft[0]).float32,
                             jnum(topLeft[1]).float32)
  result.properties = ldtkFields(node, "fieldInstances",
                                 data)
  for neighbour in node.jarr("__neighbours"):
    result.neighbors.add TilemapNeighbor(
      levelIndex: -1, iid: neighbour.jstr("levelIid"),
      direction: neighbour.jstr("dir"))
  var firstGridSize = 0
  for layerNode in node.jarr("layerInstances"):
    if result.layers.len >= MaxLayersPerLevel:
      fail("too many layers")
    let layer = LayerData(parent: -1, tint: WHITE,
                          parallax: vec2(1, 1),
                          tilesetHint: -1)
    layer.name = layerNode.jstr("__identifier")
    layer.iid = layerNode.jstr("iid")
    layer.visible = layerNode.jbool("visible", true)
    layer.opacity = layerNode.jfloat("__opacity", 1).float32
    layer.offset = vec2(
      (layerNode.jint("__pxTotalOffsetX")).float32,
      (layerNode.jint("__pxTotalOffsetY")).float32)
    layer.properties = initTable[string, TilemapValue]()
    layer.intGridNames = initTable[int, string]()
    let layerDef = defs.layerDefs.getOrDefault(
      layerNode.jint("layerDefUid"))
    var gridSize = layerNode.jint("__gridSize")
    if layerDef != nil:
      if gridSize == 0:
        gridSize = layerDef.jint("gridSize")
      layer.parallax = vec2(
        layerDef.jfloat("parallaxFactorX").float32,
        layerDef.jfloat("parallaxFactorY").float32)
      # LDtk parallax 0 = locked to the level (normal);
      # convert to the Tiled convention where 1 = normal.
      layer.parallax = vec2(1 - layer.parallax.x,
                            1 - layer.parallax.y)
      for valueDef in layerDef.jarr("intGridValues"):
        let identifier = valueDef.jstr("identifier")
        if identifier.len > 0:
          layer.intGridNames[valueDef.jint("value")] =
            identifier
      let tsUid = layerDef.jint("tilesetDefUid", -1)
      if tsUid >= 0:
        layer.tilesetHint = ldtkTilesetIndex(data, tsUid)
    if gridSize <= 0: gridSize = 16
    if firstGridSize == 0: firstGridSize = gridSize
    layer.tileWidth = gridSize
    layer.tileHeight = gridSize
    let cWid = layerNode.jint("__cWid")
    let cHei = layerNode.jint("__cHei")
    let layerType = layerNode.jstr("__type")
    let layerIndex = result.layers.len
    result.layers.add layer
    case layerType
    of "Entities":
      layer.kind = tlkObjects
      for entity in layerNode.jarr("entityInstances"):
        if layer.objects.len >= MaxObjectsPerLevel:
          fail("too many entities")
        var obj: TilemapObject
        obj.iid = entity.jstr("iid")
        obj.name = entity.jstr("__identifier")
        obj.className = entity.jstr("__identifier")
        obj.kind = tokEntity
        obj.visible = true
        obj.opacity = 1
        obj.tileset = -1
        obj.tileId = -1
        obj.layerIndex = layerIndex
        let px = entity.jarr("px")
        if px.len == 2:
          obj.position = vec2(jnum(px[0]).float32,
                              jnum(px[1]).float32)
        let grid = entity.jarr("__grid")
        if grid.len == 2:
          obj.gridPosition = vec2(jnum(grid[0]).float32,
                                  jnum(grid[1]).float32)
        let pivot = entity.jarr("__pivot")
        if pivot.len == 2:
          obj.pivot = vec2(jnum(pivot[0]).float32,
                           jnum(pivot[1]).float32)
        obj.size = vec2(entity.jint("width").float32,
                        entity.jint("height").float32)
        for tag in entity.jarr("__tags"):
          obj.tags.add jstrVal(tag)
        let smartColor = entity.jstr("__smartColor")
        obj.color = if smartColor.len > 0:
                      parseColor(smartColor)
                    else: WHITE
        let tile = entity.jget("__tile")
        if tile != nil and tile.kind == JObject:
          obj.tileset = ldtkTilesetIndex(
            data, tile.jint("tilesetUid", -1))
          obj.tileRect = rect(tile.jint("x").float32,
                              tile.jint("y").float32,
                              tile.jint("w").float32,
                              tile.jint("h").float32)
        obj.properties = ldtkFields(
          entity, "fieldInstances", data)
        layer.objects.add obj
    of "IntGrid", "AutoLayer", "Tiles":
      layer.kind = if layerType == "IntGrid": tlkIntGrid
                   else: tlkTiles
      allocGrid(layer, 0, 0, cWid, cHei)
      let intGrid = layerNode.jarr("intGridCsv")
      checkCount(intGrid.len, MaxCellsPerLayer, "cell")
      for i, v in intGrid:
        if i < layer.cells.len:
          layer.cells[i].intValue = int(jnum(v))
      let tilesKey = if layerType == "AutoLayer":
                       "autoLayerTiles"
                     else: "gridTiles"
      let tsUid = layerNode.jint("__tilesetDefUid", -1)
      var tsIndex = layer.tilesetHint
      if tsUid >= 0:
        tsIndex = ldtkTilesetIndex(data, tsUid)
      if tsIndex >= 0:
        layer.tilesetHint = tsIndex
      for tile in layerNode.jarr(tilesKey):
        let px = tile.jarr("px")
        let src = tile.jarr("src")
        if px.len != 2 or src.len != 2: continue
        let cx = int(jnum(px[0])) div gridSize
        let cy = int(jnum(px[1])) div gridSize
        let idx = layer.cellIndex(cx, cy)
        if idx < 0: continue
        var cell = layer.cells[idx]
        cell.tileset = tsIndex
        cell.alpha = tile.jfloat("a", 1).float32
        let flips = tile.jint("f")
        cell.flipH = (flips and 1) != 0
        cell.flipV = (flips and 2) != 0
        if tsIndex >= 0:
          let ts = data.tilesets[tsIndex]
          if ts.tileWidth > 0:
            let col = (int(jnum(src[0])) - ts.margin) div
              (ts.tileWidth + ts.spacing)
            let row = (int(jnum(src[1])) - ts.margin) div
              (ts.tileHeight + ts.spacing)
            cell.tileId = row * max(ts.columns, 1) + col
        layer.cells[idx] = cell
    else:
      layer.kind = tlkTiles
  result.tileWidth = if firstGridSize > 0: firstGridSize
                     else: 16
  result.tileHeight = result.tileWidth
  result.gridWidth = if result.tileWidth > 0:
                       pxW div result.tileWidth else: 0
  result.gridHeight = if result.tileHeight > 0:
                        pxH div result.tileHeight else: 0

proc parseLdtkProject(data: TilemapData, root: JsonNode,
                      baseDir: string) =
  let defs = parseLdtkTilesets(data, root.jget("defs"),
                               baseDir)
  for toc in root.jarr("toc"):
    data.tocIdentifiers.add toc.jstr("identifier")
  proc addLevel(node: JsonNode, worldIndex: int) =
    if data.levels.len >= MaxLevels:
      fail("too many levels")
    var levelNode = node
    let external = node.jstr("externalRelPath")
    if external.len > 0 and
        (data.options.resolveExternalFiles or
         data.options.fileResolver != nil):
      let path = normalizeRelPath(baseDir, external)
      let raw = data.readExternal(path)
      if raw.len == 0:
        TraceLog(LOG_WARNING,
                 "TILEMAP: External level not found: %s",
                 path)
      else:
        levelNode = parseJsonSafe(bytesToString(raw))
    let level = parseLdtkLevel(data, levelNode, defs,
                               baseDir, worldIndex)
    data.worlds[worldIndex].levelIndices.add data.levels.len
    data.levels.add level
  let worlds = root.jarr("worlds")
  if worlds.len > 0:
    for world in worlds:
      let worldIndex = data.worlds.len
      data.worlds.add WorldData(
        name: world.jstr("identifier", "World"),
        iid: world.jstr("iid"))
      for level in world.jarr("levels"):
        addLevel(level, worldIndex)
  else:
    data.worlds.add WorldData(name: "World")
    for level in root.jarr("levels"):
      addLevel(level, 0)
  # Resolve neighbour IIDs to level indices.
  var byIid = initTable[string, int]()
  for i, level in data.levels:
    if level.iid.len > 0: byIid[level.iid] = i
  for level in data.levels:
    for i in 0 ..< level.neighbors.len:
      level.neighbors[i].levelIndex =
        byIid.getOrDefault(level.neighbors[i].iid, -1)

# ------------------------------------------------------------ loading

proc loadFromText(data: TilemapData, text, baseDir,
                  hintPath: string) =
  let trimmed = stripBom(text).strip()
  if trimmed.len == 0:
    fail("empty tilemap file")
  if trimmed.startsWith("<"):
    data.source = tskTiled
    data.worlds.add WorldData(name: "World")
    let level = parseTiledMapXml(data, text, baseDir,
                                 vec2(0, 0))
    level.worldIndex = 0
    data.worlds[0].levelIndices.add 0
    data.levels.add level
    return
  let root = parseJsonSafe(text)
  if root.kind != JObject:
    fail("tilemap JSON root is not an object")
  let lowerHint = hintPath.toLowerAscii()
  if root.jget("defs") != nil or
      root.jget("worlds") != nil or
      lowerHint.endsWith(".ldtk") or
      lowerHint.endsWith(".ldtkl"):
    data.source = tskLDtk
    if lowerHint.endsWith(".ldtkl") and
        root.jget("layerInstances") != nil:
      # A lone external level file.
      let defs = parseLdtkTilesets(data, nil, baseDir)
      data.worlds.add WorldData(name: "World")
      let level = parseLdtkLevel(data, root, defs,
                                 baseDir, 0)
      data.worlds[0].levelIndices.add 0
      data.levels.add level
    else:
      parseLdtkProject(data, root, baseDir)
  elif root.jarr("maps").len > 0 or
      lowerHint.endsWith(".world"):
    # Tiled world file: several maps at world offsets.
    data.source = tskTiled
    data.worlds.add WorldData(name: "World")
    for entry in root.jarr("maps"):
      if data.levels.len >= MaxLevels:
        fail("too many levels")
      let fileName = entry.jstr("fileName")
      let offset = vec2(entry.jfloat("x").float32,
                        entry.jfloat("y").float32)
      let path = normalizeRelPath(baseDir, fileName)
      let raw = data.readExternal(path)
      if raw.len == 0:
        TraceLog(LOG_WARNING,
                 "TILEMAP: World map not found: %s", path)
        continue
      let mapText = bytesToString(raw)
      var level: LevelData
      if stripBom(mapText).strip().startsWith("<"):
        level = parseTiledMapXml(data, mapText,
                                 dirOf(path), offset)
      else:
        level = parseTiledMapJson(
          data, parseJsonSafe(mapText), dirOf(path), offset)
      level.name = fileName.splitFile().name
      level.worldIndex = 0
      data.worlds[0].levelIndices.add data.levels.len
      data.levels.add level
  else:
    data.source = tskTiled
    data.worlds.add WorldData(name: "World")
    let level = parseTiledMapJson(data, root, baseDir,
                                  vec2(0, 0))
    level.worldIndex = 0
    data.worlds[0].levelIndices.add 0
    data.levels.add level
  if data.levels.len == 0:
    fail("tilemap contains no levels")

proc finishLoad(data: TilemapData): Tilemap =
  data.valid = data.levels.len > 0
  Tilemap(internalData: data)

proc LoadTilemap*(fileName: string,
                  options = TilemapOptions()): Tilemap =
  ## Load a Tiled (.tmx/.tmj/.world) or LDtk (.ldtk)
  ## tilemap. External tilesets, templates, images and
  ## levels resolve relative to the file. A malformed file
  ## returns an invalid map and logs; check IsTilemapValid.
  let data = TilemapData(options: options,
                         baseDir: dirOf(fileName),
                         properties: initTable[string,
                                               TilemapValue]())
  try:
    var raw: seq[uint8]
    if options.fileResolver != nil:
      raw = options.fileResolver(fileName)
    elif fileExists(fileName):
      if getFileSize(fileName) > MaxFileBytes:
        fail("tilemap file too large")
      let text = readFile(fileName)
      raw = newSeq[uint8](text.len)
      for i, c in text: raw[i] = uint8(c)
    if raw.len == 0:
      TraceLog(LOG_WARNING,
               "TILEMAP: Failed to open file: %s", fileName)
      return Tilemap(internalData: data)
    loadFromText(data, bytesToString(raw),
                 dirOf(fileName), fileName)
  except CatchableError as e:
    TraceLog(LOG_WARNING,
             "TILEMAP: Failed to load tilemap %s: %s",
             fileName, e.msg)
    data.levels = @[]
    data.valid = false
  finishLoad(data)

proc LoadTilemapFromMemory*(data: openArray[uint8],
                            basePath = "",
                            options = TilemapOptions()):
    Tilemap =
  ## Load a tilemap from memory; `basePath` is the virtual
  ## path used to resolve external files (and to hint the
  ## format by extension).
  let holder = TilemapData(
    options: options, baseDir: dirOf(basePath),
    properties: initTable[string, TilemapValue]())
  try:
    if data.len > MaxFileBytes:
      fail("tilemap data too large")
    loadFromText(holder, bytesToString(data),
                 dirOf(basePath), basePath)
  except CatchableError as e:
    TraceLog(LOG_WARNING,
             "TILEMAP: Failed to load tilemap: %s", e.msg)
    holder.levels = @[]
    holder.valid = false
  finishLoad(holder)

proc LoadTilemapFromMemory*(text: string, basePath = "",
                            options = TilemapOptions()):
    Tilemap =
  ## Load a tilemap from a JSON/XML string.
  var bytes = newSeq[uint8](text.len)
  for i, c in text: bytes[i] = uint8(c)
  LoadTilemapFromMemory(bytes, basePath, options)

proc IsTilemapValid*(map: Tilemap): bool =
  ## Check whether a tilemap loaded successfully
  map.internalData != nil and map.internalData.valid and
    map.internalData.levels.len > 0

proc IsTilemapReady*(map: Tilemap): bool =
  ## Check whether a tilemap loaded successfully
  IsTilemapValid(map)

proc UnloadTilemap*(map: var Tilemap) =
  ## Unload a tilemap and its textures (idempotent)
  if map.internalData == nil: return
  let data = map.internalData
  for ts in data.tilesets:
    if ts.texture.internalTex != nil:
      UnloadTexture(ts.texture)
    for _, info in ts.tiles.mpairs:
      if info.texture.internalTex != nil:
        UnloadTexture(info.texture)
  for level in data.levels:
    if level.bgTexture.internalTex != nil:
      UnloadTexture(level.bgTexture)
    for layer in level.layers:
      if layer.texture.internalTex != nil:
        UnloadTexture(layer.texture)
  map.internalData = nil

# ---------------------------------------------------------- accessors

proc levelData(level: TilemapLevel): LevelData =
  if level.internalData == nil or
      level.internalIndex < 0 or
      level.internalIndex >= level.internalData.levels.len:
    nil
  else:
    level.internalData.levels[level.internalIndex]

proc layerData(layer: TilemapLayer): LayerData =
  let level = TilemapLevel(
    internalData: layer.internalData,
    internalIndex: layer.internalLevel).levelData
  if level == nil or layer.internalIndex < 0 or
      layer.internalIndex >= level.layers.len:
    nil
  else:
    level.layers[layer.internalIndex]

proc GetTilemapSourceKind*(map: Tilemap): TilemapSourceKind =
  ## Which editor produced this tilemap
  if map.internalData == nil: tskTiled
  else: map.internalData.source

proc GetTilemapWorldCount*(map: Tilemap): int =
  ## Number of worlds (LDtk multi-worlds; 1 otherwise)
  if map.internalData == nil: 0
  else: map.internalData.worlds.len

proc GetTilemapLevelCount*(map: Tilemap): int =
  ## Total number of levels in the tilemap
  if map.internalData == nil: 0
  else: map.internalData.levels.len

proc GetTilemapLevelCount*(map: Tilemap,
                           world: int): int =
  ## Number of levels in one world
  if map.internalData == nil or world < 0 or
      world >= map.internalData.worlds.len:
    0
  else:
    map.internalData.worlds[world].levelIndices.len

proc GetTilemapLevel*(map: Tilemap,
                      index: int): TilemapLevel =
  ## Level handle by index
  TilemapLevel(internalData: map.internalData,
               internalIndex: index)

proc GetTilemapLevel*(map: Tilemap,
                      name: string): TilemapLevel =
  ## Level handle by name (first level when not found)
  result = TilemapLevel(internalData: map.internalData,
                        internalIndex: 0)
  if map.internalData == nil: return
  for i, level in map.internalData.levels:
    if level.name == name:
      result.internalIndex = i
      return
  TraceLog(LOG_WARNING,
           "TILEMAP: Level not found: %s", name)

proc GetTilemapLevelName*(level: TilemapLevel): string =
  ## Level name / identifier
  let data = level.levelData
  if data == nil: "" else: data.name

proc GetTilemapLevelBounds*(level: TilemapLevel): Rectangle =
  ## Level position and size in world pixels
  let data = level.levelData
  if data == nil: rect(0, 0, 0, 0) else: data.bounds

proc GetTilemapLevelGridWidth*(level: TilemapLevel): int =
  ## Level width in tiles
  let data = level.levelData
  if data == nil: 0 else: data.gridWidth

proc GetTilemapLevelGridHeight*(level: TilemapLevel): int =
  ## Level height in tiles
  let data = level.levelData
  if data == nil: 0 else: data.gridHeight

proc GetTilemapTileWidth*(level: TilemapLevel): int =
  ## Tile width in pixels
  let data = level.levelData
  if data == nil: 0 else: data.tileWidth

proc GetTilemapTileHeight*(level: TilemapLevel): int =
  ## Tile height in pixels
  let data = level.levelData
  if data == nil: 0 else: data.tileHeight

proc GetTilemapOrientation*(
    level: TilemapLevel): TilemapOrientation =
  ## Map orientation (orthogonal/isometric/staggered/hex)
  let data = level.levelData
  if data == nil: toOrthogonal else: data.orientation

proc GetTilemapBackgroundColor*(
    level: TilemapLevel): Color =
  ## Level background color (BLANK when unset)
  let data = level.levelData
  if data == nil or not data.hasBackgroundColor: BLANK
  else: data.backgroundColor

proc GetTilemapLevelNeighbors*(
    level: TilemapLevel): seq[TilemapNeighbor] =
  ## Neighbouring levels (LDtk world layout)
  let data = level.levelData
  if data == nil: @[] else: data.neighbors

proc GetTilemapLayerCount*(level: TilemapLevel): int =
  ## Number of layers in a level (groups included)
  let data = level.levelData
  if data == nil: 0 else: data.layers.len

proc GetTilemapLayer*(level: TilemapLevel,
                      index: int): TilemapLayer =
  ## Layer handle by index
  TilemapLayer(internalData: level.internalData,
               internalLevel: level.internalIndex,
               internalIndex: index)

proc GetTilemapLayer*(level: TilemapLevel,
                      name: string): TilemapLayer =
  ## Layer handle by name (index -1 when not found)
  result = TilemapLayer(internalData: level.internalData,
                        internalLevel: level.internalIndex,
                        internalIndex: -1)
  let data = level.levelData
  if data == nil: return
  for i, layer in data.layers:
    if layer.name == name:
      result.internalIndex = i
      return

proc GetTilemapLayerName*(layer: TilemapLayer): string =
  ## Layer name / identifier
  let data = layer.layerData
  if data == nil: "" else: data.name

proc GetTilemapLayerKind*(
    layer: TilemapLayer): TilemapLayerKind =
  ## Layer kind (tiles/intgrid/objects/image/group)
  let data = layer.layerData
  if data == nil: tlkTiles else: data.kind

proc IsTilemapLayerVisible*(layer: TilemapLayer): bool =
  ## Whether a layer is visible
  let data = layer.layerData
  data != nil and data.visible

proc SetTilemapLayerVisible*(layer: TilemapLayer,
                             visible: bool) =
  ## Show or hide a layer at runtime
  let data = layer.layerData
  if data != nil: data.visible = visible

proc GetTilemapLayerOpacity*(layer: TilemapLayer): float32 =
  ## Layer opacity, 0..1
  let data = layer.layerData
  if data == nil: 0 else: data.opacity

proc SetTilemapLayerOpacity*(layer: TilemapLayer,
                             opacity: float32) =
  ## Set layer opacity at runtime
  let data = layer.layerData
  if data != nil: data.opacity = clamp(opacity, 0, 1)

iterator tilemapLayers*(level: TilemapLevel): TilemapLayer =
  ## Iterate every layer of a level in draw order
  let data = level.levelData
  if data != nil:
    for i in 0 ..< data.layers.len:
      yield GetTilemapLayer(level, i)

proc GetTilemapCell*(layer: TilemapLayer,
                     x, y: int): TilemapCell =
  ## Cell at grid coordinates (empty outside the layer)
  result.tileset = -1
  result.tileId = -1
  result.alpha = 1
  let data = layer.layerData
  if data == nil: return
  let idx = data.cellIndex(x, y)
  if idx >= 0: result = data.cells[idx]

proc GetTilemapIntGridValue*(layer: TilemapLayer,
                             x, y: int): int =
  ## LDtk IntGrid value at grid coordinates
  GetTilemapCell(layer, x, y).intValue

proc SetTilemapCell*(layer: TilemapLayer, x, y: int,
                     gid: uint32) =
  ## Set a cell by raw Tiled gid (0 clears); the grid
  ## grows when writing outside an infinite map
  let data = layer.layerData
  if data == nil or layer.internalData == nil: return
  try:
    if data.cellIndex(x, y) < 0:
      expandGrid(data, x, y)
    let idx = data.cellIndex(x, y)
    let intValue = data.cells[idx].intValue
    data.cells[idx] = makeCell(layer.internalData, gid)
    data.cells[idx].intValue = intValue
    inc data.chunkVersion
  except CatchableError as e:
    TraceLog(LOG_WARNING, "TILEMAP: SetTilemapCell: %s",
             e.msg)

proc SetTilemapCellTile*(layer: TilemapLayer, x, y: int,
                         tileset, tileId: int) =
  ## Set a cell by tileset index and tile id (-1 clears)
  let data = layer.layerData
  if data == nil: return
  try:
    if data.cellIndex(x, y) < 0:
      expandGrid(data, x, y)
    let idx = data.cellIndex(x, y)
    data.cells[idx].tileset = tileset
    data.cells[idx].tileId = tileId
    data.cells[idx].gid = 0
    data.cells[idx].flipH = false
    data.cells[idx].flipV = false
    data.cells[idx].flipD = false
  except CatchableError as e:
    TraceLog(LOG_WARNING,
             "TILEMAP: SetTilemapCellTile: %s", e.msg)

proc SetTilemapIntGridValue*(layer: TilemapLayer,
                             x, y, value: int) =
  ## Set an IntGrid value at runtime
  let data = layer.layerData
  if data == nil: return
  try:
    if data.cellIndex(x, y) < 0:
      expandGrid(data, x, y)
    data.cells[data.cellIndex(x, y)].intValue = value
  except CatchableError as e:
    TraceLog(LOG_WARNING,
             "TILEMAP: SetTilemapIntGridValue: %s", e.msg)

proc GetTilemapObjectCount*(level: TilemapLevel): int =
  ## Total objects/entities in a level
  let data = level.levelData
  if data == nil: return 0
  for layer in data.layers:
    result += layer.objects.len

iterator tilemapObjects*(level: TilemapLevel):
    TilemapObject =
  ## Iterate every object/entity of a level
  let data = level.levelData
  if data != nil:
    for layer in data.layers:
      for obj in layer.objects:
        yield obj

iterator tilemapObjects*(level: TilemapLevel,
                         className: string):
    TilemapObject =
  ## Iterate objects/entities of one class/identifier
  for obj in tilemapObjects(level):
    if obj.className == className or obj.name == className:
      yield obj

proc FindTilemapObject*(level: TilemapLevel,
                        name: string): TilemapObject =
  ## First object/entity with this name or class
  for obj in tilemapObjects(level):
    if obj.name == name or obj.className == name:
      return obj
  result.tileset = -1
  result.tileId = -1
  result.layerIndex = -1

proc GetTilemapTilesetCount*(map: Tilemap): int =
  ## Number of tilesets in the tilemap
  if map.internalData == nil: 0
  else: map.internalData.tilesets.len

proc GetTilemapTilesetInfo*(map: Tilemap,
                            index: int): TilemapTilesetInfo =
  ## Tileset summary by index
  if map.internalData == nil or index < 0 or
      index >= map.internalData.tilesets.len:
    return
  let ts = map.internalData.tilesets[index]
  TilemapTilesetInfo(
    name: ts.name, firstGid: ts.firstGid,
    tileWidth: ts.tileWidth, tileHeight: ts.tileHeight,
    tileCount: ts.tileCount, columns: ts.columns,
    imagePath: ts.imagePath, imageWidth: ts.imageWidth,
    imageHeight: ts.imageHeight)

proc SetTilemapTilesetTexture*(map: Tilemap, index: int,
                               texture: Texture2D) =
  ## Override a tileset texture (atlas/Aseprite sharing);
  ## the caller keeps ownership of the texture
  if map.internalData == nil or index < 0 or
      index >= map.internalData.tilesets.len:
    return
  map.internalData.tilesets[index].overrideTexture = texture
  map.internalData.tilesets[index].hasOverride = true

proc GetTilemapTocIdentifiers*(map: Tilemap): seq[string] =
  ## LDtk table-of-contents entity identifiers
  if map.internalData == nil: @[]
  else: map.internalData.tocIdentifiers

# --------------------------------------------------------- properties

proc propertyTable(map: Tilemap):
    Table[string, TilemapValue] =
  if map.internalData == nil:
    initTable[string, TilemapValue]()
  else:
    map.internalData.properties

proc HasTilemapProperty*(obj: TilemapObject,
                         name: string): bool =
  ## Whether an object/entity has a property/field
  obj.properties.hasKey(name)

proc GetTilemapProperty*(obj: TilemapObject,
                         name: string): TilemapValue =
  ## Raw typed property/field value of an object/entity
  obj.properties.getOrDefault(
    name, TilemapValue(kind: tvkNone))

proc GetTilemapProperty*(level: TilemapLevel,
                         name: string): TilemapValue =
  ## Raw typed property/field value of a level
  let data = level.levelData
  if data == nil:
    TilemapValue(kind: tvkNone)
  else:
    data.properties.getOrDefault(
      name, TilemapValue(kind: tvkNone))

proc GetTilemapProperty*(layer: TilemapLayer,
                         name: string): TilemapValue =
  ## Raw typed property value of a layer
  let data = layer.layerData
  if data == nil:
    TilemapValue(kind: tvkNone)
  else:
    data.properties.getOrDefault(
      name, TilemapValue(kind: tvkNone))

template propertyOverloads(T: typedesc) =
  proc GetTilemapProperty*(owner: T, name: string,
                           default: int): int =
    ## Integer property/field with a default
    let value = GetTilemapProperty(owner, name)
    case value.kind
    of tvkInt: int(value.intValue)
    of tvkFloat: int(value.floatValue)
    of tvkBool: (if value.boolValue: 1 else: 0)
    of tvkString:
      try: parseInt(value.stringValue)
      except ValueError: default
    else: default
  proc GetTilemapProperty*(owner: T, name: string,
                           default: float32): float32 =
    ## Float property/field with a default
    let value = GetTilemapProperty(owner, name)
    case value.kind
    of tvkFloat: value.floatValue.float32
    of tvkInt: value.intValue.float32
    of tvkString:
      try: parseFloat(value.stringValue).float32
      except ValueError: default
    else: default
  proc GetTilemapProperty*(owner: T, name: string,
                           default: bool): bool =
    ## Boolean property/field with a default
    let value = GetTilemapProperty(owner, name)
    case value.kind
    of tvkBool: value.boolValue
    of tvkInt: value.intValue != 0
    of tvkString: value.stringValue.toLowerAscii() in
                    ["true", "1", "yes"]
    else: default
  proc GetTilemapProperty*(owner: T, name: string,
                           default: string): string =
    ## String property/field with a default
    let value = GetTilemapProperty(owner, name)
    case value.kind
    of tvkString, tvkObjectRef: value.stringValue
    of tvkInt: $value.intValue
    of tvkFloat: $value.floatValue
    of tvkBool: $value.boolValue
    else: default
  proc GetTilemapProperty*(owner: T, name: string,
                           default: Color): Color =
    ## Color property/field with a default
    let value = GetTilemapProperty(owner, name)
    if value.kind == tvkColor: value.colorValue
    elif value.kind == tvkString:
      parseColor(value.stringValue)
    else: default

propertyOverloads(TilemapObject)
propertyOverloads(TilemapLevel)
propertyOverloads(TilemapLayer)

# -------------------------------------------------------- coordinates

proc tileToWorld(level: LevelData, tx, ty: int): Vector2 =
  ## Top-left (anchor) of a tile in level pixels.
  let tw = max(level.tileWidth, 1).float32
  let th = max(level.tileHeight, 1).float32
  case level.orientation
  of toOrthogonal:
    vec2(tx.float32 * tw, ty.float32 * th)
  of toIsometric:
    vec2((tx - ty).float32 * tw / 2,
         (tx + ty).float32 * th / 2)
  of toStaggered, toHexagonal:
    let hexH = if level.orientation == toHexagonal:
                 level.hexSideLength.float32 else: 0
    if level.staggerAxis == "x":
      let offset = if (tx mod 2 == 1) ==
                      (level.staggerIndex == "odd"):
                     th / 2 else: 0
      vec2(tx.float32 * (tw * 3 / 4 + hexH / 2),
           ty.float32 * th + offset)
    else:
      let offset = if (ty mod 2 == 1) ==
                      (level.staggerIndex == "odd"):
                     tw / 2 else: 0
      vec2(tx.float32 * tw + offset,
           ty.float32 * (th * 3 / 4 + hexH / 2))

proc TilemapTileToWorld*(level: TilemapLevel,
                         tileX, tileY: int): Vector2 =
  ## Level pixel position of a tile's top-left corner
  let data = level.levelData
  if data == nil: vec2(0, 0)
  else: tileToWorld(data, tileX, tileY)

proc TilemapWorldToTile*(level: TilemapLevel,
                         position: Vector2): Vector2 =
  ## Tile coordinates (floored) of a level pixel position
  let data = level.levelData
  if data == nil: return vec2(0, 0)
  let tw = max(data.tileWidth, 1).float32
  let th = max(data.tileHeight, 1).float32
  case data.orientation
  of toOrthogonal:
    vec2(floor(position.x / tw), floor(position.y / th))
  of toIsometric:
    let a = position.x / (tw / 2)
    let b = position.y / (th / 2)
    vec2(floor((a + b) / 2), floor((b - a) / 2))
  of toStaggered, toHexagonal:
    # Nearest-anchor search around the rough cell; exact
    # enough for picking and collision queries.
    let roughX = int(position.x / tw)
    let roughY = int(position.y / th)
    var best = vec2(roughX.float32, roughY.float32)
    var bestDist = high(float32)
    for ty in roughY - 2 .. roughY + 2:
      for tx in roughX - 2 .. roughX + 2:
        let anchor = tileToWorld(data, tx, ty)
        let center = vec2(anchor.x + tw / 2,
                          anchor.y + th / 2)
        let dx = center.x - position.x
        let dy = center.y - position.y
        let dist = dx * dx + dy * dy
        if dist < bestDist:
          bestDist = dist
          best = vec2(tx.float32, ty.float32)
    best

# ---------------------------------------------------------- collision

proc cellCategory(data: TilemapData, level: LevelData,
                  x, y: int, category: string): bool =
  let wanted = category.toLowerAscii()
  for layer in level.layers:
    if layer.kind notin {tlkTiles, tlkIntGrid}: continue
    let idx = layer.cellIndex(x, y)
    if idx < 0: continue
    let cell = layer.cells[idx]
    if cell.intValue != 0:
      if category == data.options.collisionProperty and
          cell.intValue in data.options.solidIntGridValues:
        return true
      let name = layer.intGridNames.getOrDefault(
        cell.intValue)
      if name.toLowerAscii() == wanted:
        return true
    if cell.tileset >= 0 and cell.tileId >= 0 and
        cell.tileset < data.tilesets.len:
      let ts = data.tilesets[cell.tileset]
      if ts.tiles.hasKey(cell.tileId):
        let info = ts.tiles[cell.tileId]
        if category == data.options.collisionProperty and
            info.collision.len > 0:
          return true
        if info.className.toLowerAscii() == wanted:
          return true
        if info.properties.hasKey(category):
          let value = info.properties[category]
          if value.kind == tvkBool and value.boolValue:
            return true
          if value.kind == tvkString and
              value.stringValue.len > 0:
            return true
        for tag in info.enumTags:
          if tag.toLowerAscii() == wanted:
            return true
  false

proc IsTilemapCellCategory*(level: TilemapLevel, x, y: int,
                            category: string): bool =
  ## Whether a cell belongs to a named category (IntGrid
  ## identifier, tile class/property or LDtk enum tag)
  let data = level.internalData
  let lvl = level.levelData
  if data == nil or lvl == nil: return false
  cellCategory(data, lvl, x, y, category)

proc IsTilemapCellSolid*(level: TilemapLevel,
                         x, y: int): bool =
  ## Whether a cell is solid (collision property, solid
  ## IntGrid value, tile collision shapes or enum tag)
  let data = level.internalData
  if data == nil: return false
  IsTilemapCellCategory(level, x, y,
                        data.options.collisionProperty)

proc objectShape(obj: TilemapObject,
                 category: string): TilemapShape =
  result.category = category
  result.rotation = obj.rotation
  result.points = obj.points
  case obj.kind
  of tokEllipse: result.kind = tskEllipse
  of tokCapsule: result.kind = tskCapsule
  of tokPolygon: result.kind = tskPolygon
  of tokPolyline: result.kind = tskPolyline
  of tokPoint: result.kind = tskPoint
  else: result.kind = tskRect
  if obj.kind == tokEntity:
    # Entity position is its pivot point.
    result.rect = rect(
      obj.position.x - obj.pivot.x * obj.size.x,
      obj.position.y - obj.pivot.y * obj.size.y,
      obj.size.x, obj.size.y)
  else:
    result.rect = rect(obj.position.x, obj.position.y,
                       obj.size.x, obj.size.y)
  if result.points.len > 0:
    var minX = high(float32); var minY = high(float32)
    var maxX = low(float32); var maxY = low(float32)
    for p in result.points:
      minX = min(minX, p.x); minY = min(minY, p.y)
      maxX = max(maxX, p.x); maxY = max(maxY, p.y)
    result.rect = rect(minX, minY, maxX - minX,
                       maxY - minY)

proc objectIsCategory(data: TilemapData, obj: TilemapObject,
                      category: string): bool =
  if obj.className.toLowerAscii() ==
      category.toLowerAscii():
    return true
  for tag in obj.tags:
    if tag.toLowerAscii() == category.toLowerAscii():
      return true
  if obj.properties.hasKey(category):
    let value = obj.properties[category]
    if value.kind == tvkBool: return value.boolValue
    if value.kind == tvkString:
      return value.stringValue.len > 0
  false

proc GetTilemapCollisionShapes*(level: TilemapLevel,
                                area: Rectangle):
    seq[TilemapShape] =
  ## Solid shapes intersecting an area; grid runs merge
  ## into single rectangles, custom tile shapes and solid
  ## objects keep their geometry
  let data = level.internalData
  let lvl = level.levelData
  if data == nil or lvl == nil: return @[]
  let category = data.options.collisionProperty
  let tw = max(lvl.tileWidth, 1)
  let th = max(lvl.tileHeight, 1)
  let minTile = TilemapWorldToTile(
    level, vec2(area.x, area.y))
  let maxTile = TilemapWorldToTile(
    level, vec2(area.x + area.width, area.y + area.height))
  var x0 = int(minTile.x) - 1
  var y0 = int(minTile.y) - 1
  var x1 = int(maxTile.x) + 1
  var y1 = int(maxTile.y) + 1
  if lvl.orientation != toOrthogonal:
    x0 -= 2; y0 -= 2; x1 += 2; y1 += 2
  # Custom tile collision shapes first; those cells are
  # excluded from run merging.
  var customCells: seq[tuple[x, y: int]]
  for layer in lvl.layers:
    if layer.kind != tlkTiles: continue
    for ty in y0 .. y1:
      for tx in x0 .. x1:
        let idx = layer.cellIndex(tx, ty)
        if idx < 0: continue
        let cell = layer.cells[idx]
        if cell.tileset < 0 or cell.tileId < 0 or
            cell.tileset >= data.tilesets.len:
          continue
        let ts = data.tilesets[cell.tileset]
        if not ts.tiles.hasKey(cell.tileId): continue
        let info = ts.tiles[cell.tileId]
        if info.collision.len == 0: continue
        customCells.add (tx, ty)
        let anchor = tileToWorld(lvl, tx, ty)
        for shape in info.collision:
          var placed = shape
          placed.rect.x += anchor.x
          placed.rect.y += anchor.y
          for i in 0 ..< placed.points.len:
            placed.points[i].x += anchor.x
            placed.points[i].y += anchor.y
          if CheckCollisionRecs(placed.rect, area):
            result.add placed
  # Merged solid runs (orthogonal fast path; other
  # orientations emit per-cell rects).
  for ty in y0 .. y1:
    var runStart = -1
    for tx in x0 .. x1 + 1:
      let solid = tx <= x1 and
        (tx, ty) notin customCells and
        cellCategory(data, lvl, tx, ty, category)
      if solid and runStart < 0:
        runStart = tx
      elif not solid and runStart >= 0:
        if lvl.orientation == toOrthogonal:
          result.add TilemapShape(
            kind: tskRect, category: category,
            rect: rect((runStart * tw).float32,
                       (ty * th).float32,
                       ((tx - runStart) * tw).float32,
                       th.float32))
        else:
          for rx in runStart ..< tx:
            let anchor = tileToWorld(lvl, rx, ty)
            result.add TilemapShape(
              kind: tskRect, category: category,
              rect: rect(anchor.x, anchor.y,
                         tw.float32, th.float32))
        runStart = -1
  # Solid objects/entities.
  for layer in lvl.layers:
    if layer.kind != tlkObjects: continue
    for obj in layer.objects:
      if not objectIsCategory(data, obj, category):
        continue
      let shape = objectShape(obj, category)
      if CheckCollisionRecs(shape.rect, area):
        result.add shape

proc pointInPolygon(point: Vector2,
                    points: seq[Vector2]): bool =
  if points.len < 3: return false
  var inside = false
  var j = points.len - 1
  for i in 0 ..< points.len:
    let a = points[i]
    let b = points[j]
    if (a.y > point.y) != (b.y > point.y) and
        point.x < (b.x - a.x) * (point.y - a.y) /
                  (b.y - a.y) + a.x:
      inside = not inside
    j = i
  inside

proc segmentsIntersect(a, b, c, d: Vector2): bool =
  proc orient(p, q, r: Vector2): float32 =
    (q.x - p.x) * (r.y - p.y) - (q.y - p.y) * (r.x - p.x)
  let o1 = orient(a, b, c)
  let o2 = orient(a, b, d)
  let o3 = orient(c, d, a)
  let o4 = orient(c, d, b)
  ((o1 > 0) != (o2 > 0)) and ((o3 > 0) != (o4 > 0))

proc shapeOverlapsRec(shape: TilemapShape,
                      rec: Rectangle): bool =
  if not CheckCollisionRecs(shape.rect, rec):
    return false
  case shape.kind
  of tskPolygon:
    if shape.points.len < 3: return true
    for p in shape.points:
      if CheckCollisionPointRec(p, rec): return true
    let corners = [vec2(rec.x, rec.y),
                   vec2(rec.x + rec.width, rec.y),
                   vec2(rec.x + rec.width,
                        rec.y + rec.height),
                   vec2(rec.x, rec.y + rec.height)]
    for corner in corners:
      if pointInPolygon(corner, shape.points):
        return true
    for i in 0 ..< shape.points.len:
      let a = shape.points[i]
      let b = shape.points[(i + 1) mod shape.points.len]
      for j in 0 ..< 4:
        if segmentsIntersect(a, b, corners[j],
                             corners[(j + 1) mod 4]):
          return true
    false
  of tskEllipse:
    let center = vec2(shape.rect.x + shape.rect.width / 2,
                      shape.rect.y + shape.rect.height / 2)
    CheckCollisionCircleRec(
      center, max(shape.rect.width, shape.rect.height) / 2,
      rec) and
      CheckCollisionRecs(shape.rect, rec)
  else:
    true

proc CheckTilemapCollisionRec*(level: TilemapLevel,
                               rec: Rectangle): bool =
  ## Whether a rectangle overlaps any solid shape
  for shape in GetTilemapCollisionShapes(level, rec):
    if shapeOverlapsRec(shape, rec):
      return true
  false

proc CheckTilemapCollisionCircle*(level: TilemapLevel,
                                  center: Vector2,
                                  radius: float32): bool =
  ## Whether a circle overlaps any solid shape
  let area = rect(center.x - radius, center.y - radius,
                  radius * 2, radius * 2)
  for shape in GetTilemapCollisionShapes(level, area):
    case shape.kind
    of tskPolygon:
      if pointInPolygon(center, shape.points):
        return true
      for i in 0 ..< shape.points.len:
        if CheckCollisionCircleLine(
            center, radius, shape.points[i],
            shape.points[(i + 1) mod shape.points.len]):
          return true
    of tskEllipse:
      let other = vec2(
        shape.rect.x + shape.rect.width / 2,
        shape.rect.y + shape.rect.height / 2)
      if CheckCollisionCircles(
          center, radius, other,
          max(shape.rect.width, shape.rect.height) / 2):
        return true
    else:
      if CheckCollisionCircleRec(center, radius,
                                 shape.rect):
        return true
  false

proc CheckTilemapCollisionPoint*(level: TilemapLevel,
                                 point: Vector2): bool =
  ## Whether a point is inside a solid shape
  CheckTilemapCollisionRec(
    level, rect(point.x, point.y, 0.01, 0.01))

# ------------------------------------------------------------- drawing

proc UpdateTilemap*(map: Tilemap, dt: float32) =
  ## Advance tile animation time
  if map.internalData != nil:
    map.internalData.time += dt

proc animatedTileId(data: TilemapData, ts: TilesetData,
                    tileId: int): int =
  result = tileId
  if not ts.tiles.hasKey(tileId): return
  let animation = ts.tiles[tileId].animation
  if animation.len == 0: return
  var total = 0
  for frame in animation: total += max(frame.durationMs, 1)
  if total <= 0: return
  var t = int(data.time * 1000) mod total
  if t < 0: t += total
  for frame in animation:
    t -= max(frame.durationMs, 1)
    if t < 0:
      return frame.tileId

proc drawCellTile(data: TilemapData, level: LevelData,
                  layer: LayerData, cell: TilemapCell,
                  anchor: Vector2, tint: Color) =
  if cell.tileset < 0 or cell.tileId < 0 or
      cell.tileset >= data.tilesets.len:
    return
  let ts = data.tilesets[cell.tileset]
  let tileId = animatedTileId(data, ts, cell.tileId)
  let cellTint = tintMultiply(tint, WHITE, cell.alpha)
  # Destination size: tileset tile size, or the map grid
  # size when the tileset asks for grid rendering.
  var destW = ts.tileWidth.float32
  var destH = ts.tileHeight.float32
  if ts.renderSize == "grid" or destW <= 0:
    destW = level.tileWidth.float32
  if ts.renderSize == "grid" or destH <= 0:
    destH = level.tileHeight.float32
  var destX = anchor.x + ts.tileOffset.x
  var destY = anchor.y + level.tileHeight.float32 - destH +
    ts.tileOffset.y
  if level.orientation == toIsometric:
    destX = anchor.x - destW / 2 + ts.tileOffset.x
    destY = anchor.y + level.tileHeight.float32 - destH +
      ts.tileOffset.y
  if data.options.pixelPerfect:
    destX = round(destX)
    destY = round(destY)
  let info = ts.tiles.getOrDefault(tileId)
  if info.imagePath.len > 0 or info.imageBytes.len > 0:
    # Image-collection tile: its own texture.
    var infoMut = info
    ensureTexture(data, infoMut.imagePath,
                  infoMut.imageBytes, infoMut.texture,
                  infoMut.textureTried)
    if infoMut.texture.internalTex != nil:
      var stored = ts.tiles[tileId]
      stored.texture = infoMut.texture
      stored.textureTried = infoMut.textureTried
      ts.tiles[tileId] = stored
      var source = rect(0, 0,
                        infoMut.texture.width.float32,
                        infoMut.texture.height.float32)
      if cell.flipH:
        source.x += source.width
        source.width = -source.width
      if cell.flipV:
        source.y += source.height
        source.height = -source.height
      DrawTexturePro(infoMut.texture, source,
                     rect(destX, destY, destW, destH),
                     vec2(0, 0), 0, cellTint)
      return
  let texture = tilesetTexture(data, ts)
  if texture.internalTex == nil:
    # No texture (headless, missing image, textures off):
    # a deterministic placeholder so maps still read.
    const palette = [
      Color(r: 90, g: 160, b: 90, a: 255),
      Color(r: 160, g: 120, b: 70, a: 255),
      Color(r: 80, g: 120, b: 190, a: 255),
      Color(r: 190, g: 90, b: 90, a: 255),
      Color(r: 150, g: 150, b: 160, a: 255),
      Color(r: 200, g: 180, b: 90, a: 255),
      Color(r: 120, g: 90, b: 170, a: 255),
      Color(r: 90, g: 180, b: 170, a: 255)]
    let color = palette[abs(tileId) mod palette.len]
    DrawRectangleRec(rect(destX, destY, destW, destH),
                     tintMultiply(color, cellTint, 1))
    return
  var source = tileSourceRect(ts, tileId)
  if cell.flipH:
    source.x += source.width
    source.width = -source.width
  if cell.flipV:
    source.y += source.height
    source.height = -source.height
  if cell.flipD:
    # Diagonal flip = transpose; drawn as a 90-degree
    # rotation with swapped destination axes.
    DrawTexturePro(texture, source,
                   rect(destX + destW / 2,
                        destY + destH / 2, destH, destW),
                   vec2(destH / 2, destW / 2), 90, cellTint)
  else:
    DrawTexturePro(texture, source,
                   rect(destX, destY, destW, destH),
                   vec2(0, 0), 0, cellTint)

proc layerShift(layer: LayerData, view: Rectangle): Vector2 =
  ## Parallax + offset translation for a layer.
  let centerX = view.x + view.width / 2
  let centerY = view.y + view.height / 2
  vec2(layer.offset.x +
         (centerX - layer.parallaxOrigin.x) *
           (1 - layer.parallax.x),
       layer.offset.y +
         (centerY - layer.parallaxOrigin.y) *
           (1 - layer.parallax.y))

proc drawLayer(data: TilemapData, level: LevelData,
               layer: LayerData, view: Rectangle,
               tint: Color, opacity: float32)

proc drawObject(data: TilemapData, level: LevelData,
                obj: TilemapObject, shift: Vector2,
                tint: Color) =
  let objTint = tintMultiply(tint, WHITE, obj.opacity)
  case obj.kind
  of tokTile, tokEntity:
    if obj.tileset >= 0 and
        obj.tileset < data.tilesets.len and
        (obj.kind == tokTile or
         data.options.drawEntityTiles):
      let ts = data.tilesets[obj.tileset]
      let texture = tilesetTexture(data, ts)
      if texture.internalTex != nil:
        var source = obj.tileRect
        if source.width == 0 and obj.tileId >= 0:
          source = tileSourceRect(ts, obj.tileId)
        var dest: Rectangle
        if obj.kind == tokTile:
          # Tiled tile objects anchor at bottom-left.
          dest = rect(obj.position.x + shift.x,
                      obj.position.y + shift.y -
                        obj.size.y,
                      obj.size.x, obj.size.y)
        else:
          dest = rect(
            obj.position.x + shift.x -
              obj.pivot.x * obj.size.x,
            obj.position.y + shift.y -
              obj.pivot.y * obj.size.y,
            obj.size.x, obj.size.y)
        DrawTexturePro(texture, source, dest, vec2(0, 0),
                       obj.rotation, objTint)
  of tokText:
    if obj.text.len > 0:
      DrawText(obj.text,
               int32(obj.position.x + shift.x),
               int32(obj.position.y + shift.y),
               16, objTint)
  else:
    if data.options.drawEntityTiles:
      let shape = objectShape(obj, "")
      DrawRectangleLinesEx(
        rect(shape.rect.x + shift.x,
             shape.rect.y + shift.y,
             shape.rect.width, shape.rect.height),
        1, objTint)

proc drawLayer(data: TilemapData, level: LevelData,
               layer: LayerData, view: Rectangle,
               tint: Color, opacity: float32) =
  if not layer.visible or opacity <= 0: return
  let layerTint = tintMultiply(tint, layer.tint,
                               opacity * layer.opacity)
  let shift = layerShift(layer, view)
  case layer.kind
  of tlkGroup:
    for childIndex in layer.children:
      if childIndex >= 0 and
          childIndex < level.layers.len:
        drawLayer(data, level, level.layers[childIndex],
                  view, tint, opacity * layer.opacity)
  of tlkIntGrid:
    discard  # logical layer; see DrawTilemapDebug
  of tlkImage:
    ensureTexture(data, layer.imagePath, layer.imageBytes,
                  layer.texture, layer.textureTried)
    if layer.texture.internalTex == nil: return
    let iw = layer.texture.width.float32
    let ih = layer.texture.height.float32
    if iw <= 0 or ih <= 0: return
    var startX = shift.x
    var startY = shift.y
    if layer.repeatX:
      startX = shift.x - floor((shift.x - view.x) / iw) * iw
      if startX > view.x: startX -= iw
    if layer.repeatY:
      startY = shift.y - floor((shift.y - view.y) / ih) * ih
      if startY > view.y: startY -= ih
    var y = startY
    while y < view.y + view.height:
      var x = startX
      while x < view.x + view.width:
        DrawTexturePro(layer.texture,
                       rect(0, 0, iw, ih),
                       rect(x, y, iw, ih), vec2(0, 0), 0,
                       layerTint)
        if not layer.repeatX: break
        x += iw
      if not layer.repeatY: break
      y += ih
  of tlkObjects:
    for obj in layer.objects:
      if obj.visible:
        drawObject(data, level, obj, shift, layerTint)
  of tlkTiles:
    # Visible tile range, expanded for non-orthogonal
    # orientations and oversized tiles.
    let localView = rect(view.x - shift.x, view.y - shift.y,
                         view.width, view.height)
    let tw = max(level.tileWidth, 1)
    let th = max(level.tileHeight, 1)
    var minTx, minTy, maxTx, maxTy: int
    if level.orientation == toOrthogonal:
      minTx = int(floor(localView.x / tw.float32)) - 1
      minTy = int(floor(localView.y / th.float32)) - 1
      maxTx = int(floor((localView.x + localView.width) /
                        tw.float32)) + 1
      maxTy = int(floor((localView.y + localView.height) /
                        th.float32)) + 1
    else:
      let corners = [
        TilemapWorldToTile(
          TilemapLevel(internalData: data,
                       internalIndex: 0),
          vec2(localView.x, localView.y)),
        TilemapWorldToTile(
          TilemapLevel(internalData: data,
                       internalIndex: 0),
          vec2(localView.x + localView.width,
               localView.y)),
        TilemapWorldToTile(
          TilemapLevel(internalData: data,
                       internalIndex: 0),
          vec2(localView.x,
               localView.y + localView.height)),
        TilemapWorldToTile(
          TilemapLevel(internalData: data,
                       internalIndex: 0),
          vec2(localView.x + localView.width,
               localView.y + localView.height))]
      minTx = high(int); minTy = high(int)
      maxTx = low(int); maxTy = low(int)
      for corner in corners:
        minTx = min(minTx, int(corner.x))
        minTy = min(minTy, int(corner.y))
        maxTx = max(maxTx, int(corner.x))
        maxTy = max(maxTy, int(corner.y))
      minTx -= 3; minTy -= 3; maxTx += 3; maxTy += 3
    minTx = max(minTx, layer.originX)
    minTy = max(minTy, layer.originY)
    maxTx = min(maxTx, layer.originX + layer.gridWidth - 1)
    maxTy = min(maxTy, layer.originY + layer.gridHeight - 1)
    if maxTx < minTx or maxTy < minTy: return
    if level.orientation == toIsometric:
      # Painter order by x+y.
      for sum in (minTx + minTy) .. (maxTx + maxTy):
        for tx in minTx .. maxTx:
          let ty = sum - tx
          if ty < minTy or ty > maxTy: continue
          let idx = layer.cellIndex(tx, ty)
          if idx < 0: continue
          let cell = layer.cells[idx]
          if cell.tileId < 0: continue
          var anchor = tileToWorld(level, tx, ty)
          anchor.x += shift.x
          anchor.y += shift.y
          drawCellTile(data, level, layer, cell, anchor,
                       layerTint)
    else:
      # Chunk cache: 16x16 chunks of non-empty cells, built
      # once and reused until a cell edit bumps chunkVersion.
      # Animated tiles still resolve per frame in drawCellTile
      # (the cache stores the cell, not the resolved frame).
      if layer.chunkCacheVersion != layer.chunkVersion:
        layer.chunkCache.clear()
        layer.chunkCacheVersion = layer.chunkVersion
      let reverseX = level.renderOrder.contains("left")
      let reverseY = level.renderOrder.contains("up")
      proc chunkTiles(cx, cy: int):
          seq[tuple[tx, ty: int, cell: TilemapCell]] =
        if (cx, cy) in layer.chunkCache:
          return layer.chunkCache[(cx, cy)]
        for ty in cy * 16 ..< cy * 16 + 16:
          for tx in cx * 16 ..< cx * 16 + 16:
            let idx = layer.cellIndex(tx, ty)
            if idx >= 0 and layer.cells[idx].tileId >= 0:
              result.add (tx, ty, layer.cells[idx])
        layer.chunkCache[(cx, cy)] = result
      let minCx = floorDiv(minTx, 16)
      let maxCx = floorDiv(maxTx, 16)
      let minCy = floorDiv(minTy, 16)
      let maxCy = floorDiv(maxTy, 16)
      var cy = if reverseY: maxCy else: minCy
      while cy >= minCy and cy <= maxCy:
        var cx = if reverseX: maxCx else: minCx
        while cx >= minCx and cx <= maxCx:
          let tiles = chunkTiles(cx, cy)
          let n = tiles.len
          for k in 0 ..< n:
            let entry = if reverseX xor reverseY:
                          tiles[n - 1 - k] else: tiles[k]
            if entry.tx < minTx or entry.tx > maxTx or
               entry.ty < minTy or entry.ty > maxTy:
              continue
            var anchor = tileToWorld(level, entry.tx, entry.ty)
            anchor.x += shift.x
            anchor.y += shift.y
            drawCellTile(data, level, layer, entry.cell,
                         anchor, layerTint)
          cx += (if reverseX: -1 else: 1)
        cy += (if reverseY: -1 else: 1)

proc drawLevelBackground(data: TilemapData,
                         level: LevelData,
                         view: Rectangle, tint: Color) =
  if level.hasBackgroundColor:
    DrawRectangleRec(view, tintMultiply(
      level.backgroundColor, tint, 1))
  if level.bgImagePath.len > 0 or
      level.bgImageBytes.len > 0:
    ensureTexture(data, level.bgImagePath,
                  level.bgImageBytes, level.bgTexture,
                  level.bgTextureTried)
    if level.bgTexture.internalTex != nil:
      var source = level.bgCrop
      if source.width <= 0:
        source = rect(0, 0,
                      level.bgTexture.width.float32,
                      level.bgTexture.height.float32)
      DrawTexturePro(
        level.bgTexture, source,
        rect(view.x + level.bgOffset.x,
             view.y + level.bgOffset.y,
             source.width, source.height),
        vec2(0, 0), 0, tint)

proc DrawTilemapLayers*(map: Tilemap, level: TilemapLevel,
                        firstLayer, lastLayer: int,
                        view: Rectangle,
                        tint = WHITE) =
  ## Draw a range of top-level layers (insert characters
  ## between background and foreground ranges)
  let data = map.internalData
  let lvl = level.levelData
  if data == nil or lvl == nil: return
  var topLevel: seq[int]
  for i, layer in lvl.layers:
    if layer.parent < 0: topLevel.add i
  let first = clamp(firstLayer, 0, max(topLevel.len - 1, 0))
  let last = clamp(lastLayer, first,
                   max(topLevel.len - 1, 0))
  for i in first .. last:
    if i < topLevel.len:
      drawLayer(data, lvl, lvl.layers[topLevel[i]], view,
                tint, 1)

proc DrawTilemap*(map: Tilemap, level: TilemapLevel,
                  view: Rectangle, tint = WHITE) =
  ## Draw a whole level inside a world-space view rect
  let data = map.internalData
  let lvl = level.levelData
  if data == nil or lvl == nil: return
  drawLevelBackground(data, lvl, view, tint)
  DrawTilemapLayers(map, level, 0, high(int), view, tint)

proc cameraView(camera: Camera2D): Rectangle =
  let screenW = GetScreenWidth()
  let screenH = GetScreenHeight()
  if screenW <= 0 or screenH <= 0:
    return rect(0, 0, 0, 0)
  let corners = [
    GetScreenToWorld2D(vec2(0, 0), camera),
    GetScreenToWorld2D(vec2(screenW.float32, 0), camera),
    GetScreenToWorld2D(vec2(0, screenH.float32), camera),
    GetScreenToWorld2D(vec2(screenW.float32,
                            screenH.float32), camera)]
  var minX = high(float32); var minY = high(float32)
  var maxX = low(float32); var maxY = low(float32)
  for corner in corners:
    minX = min(minX, corner.x)
    minY = min(minY, corner.y)
    maxX = max(maxX, corner.x)
    maxY = max(maxY, corner.y)
  rect(minX, minY, maxX - minX, maxY - minY)

proc DrawTilemap*(map: Tilemap, level: TilemapLevel,
                  camera: Camera2D, tint = WHITE) =
  ## Draw a whole level for a 2D camera (call inside
  ## BeginMode2D with the same camera)
  var view = cameraView(camera)
  let lvl = level.levelData
  if view.width <= 0 and lvl != nil:
    view = lvl.bounds
  DrawTilemap(map, level, view, tint)

proc DrawTilemapLayers*(map: Tilemap, level: TilemapLevel,
                        firstLayer, lastLayer: int,
                        camera: Camera2D, tint = WHITE) =
  ## Draw a layer range for a 2D camera
  var view = cameraView(camera)
  let lvl = level.levelData
  if view.width <= 0 and lvl != nil:
    view = lvl.bounds
  DrawTilemapLayers(map, level, firstLayer, lastLayer,
                    view, tint)

proc DrawTilemapLayer*(map: Tilemap, layer: TilemapLayer,
                       camera: Camera2D, tint = WHITE) =
  ## Draw one layer for a 2D camera
  let data = map.internalData
  let lvl = TilemapLevel(
    internalData: layer.internalData,
    internalIndex: layer.internalLevel).levelData
  let layerData = layer.layerData
  if data == nil or lvl == nil or layerData == nil: return
  var view = cameraView(camera)
  if view.width <= 0: view = lvl.bounds
  drawLayer(data, lvl, layerData, view, tint, 1)

proc DrawTilemapDebug*(map: Tilemap, level: TilemapLevel,
                       camera: Camera2D) =
  ## Debug overlay: grid, solid cells, object bounds and
  ## level bounds (call inside BeginMode2D)
  let data = map.internalData
  let lvl = level.levelData
  if data == nil or lvl == nil: return
  var view = cameraView(camera)
  if view.width <= 0: view = lvl.bounds
  let tw = max(lvl.tileWidth, 1).float32
  let th = max(lvl.tileHeight, 1).float32
  let minTile = TilemapWorldToTile(
    level, vec2(view.x, view.y))
  let maxTile = TilemapWorldToTile(
    level, vec2(view.x + view.width, view.y + view.height))
  let gridColor = Color(r: 255, g: 255, b: 255, a: 60)
  for ty in int(minTile.y) - 1 .. int(maxTile.y) + 1:
    for tx in int(minTile.x) - 1 .. int(maxTile.x) + 1:
      let anchor = tileToWorld(lvl, tx, ty)
      DrawRectangleLinesEx(
        rect(anchor.x, anchor.y, tw, th), 1, gridColor)
      if IsTilemapCellSolid(level, tx, ty):
        DrawRectangleRec(
          rect(anchor.x, anchor.y, tw, th),
          Color(r: 255, g: 0, b: 0, a: 90))
  for shape in GetTilemapCollisionShapes(level, view):
    DrawRectangleLinesEx(shape.rect, 2,
                         Color(r: 255, g: 80, b: 80,
                               a: 255))
  for obj in tilemapObjects(level):
    let shape = objectShape(obj, "")
    DrawRectangleLinesEx(
      shape.rect, 1, Color(r: 80, g: 255, b: 120, a: 255))
    DrawCircleV(obj.position, 3,
                Color(r: 80, g: 255, b: 120, a: 255))
  DrawRectangleLinesEx(
    rect(0, 0, lvl.bounds.width, lvl.bounds.height), 2,
    Color(r: 255, g: 220, b: 80, a: 255))
