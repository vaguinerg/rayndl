## aseprite.nim — Aseprite sprite and animation support
## (rayndl extension, not raylib API).
##
## Complete and easy: load a binary `.aseprite` file or an
## exported JSON+PNG packed spritesheet into the same model,
## then animate by tag. Four lines for the common case:
##
## ```nim
## import rayndl
## let hero = LoadAseprite("hero.aseprite")
## var anim = NewAsepriteAnimation(hero, "run")
## # per frame:
## UpdateAsepriteAnimation(anim, GetFrameTime())
## DrawAsepriteAnimation(anim, position)
## ```
##
## Overloads pick the path: `LoadAseprite(file)` is the
## binary file (or a `.json` whose PNG sits next to it),
## `LoadAseprite(json, png)` is the packed export.
##
## Design notes, learned from cute_aseprite (parser),
## raylib-aseprite (API shape) and nayanim (Nim + packed
## JSON) and their issue trackers: the binary parser here is
## written from the format specification with bounds checks
## on every read (a malformed file returns an invalid
## sprite and logs, never crashes), there are no fixed
## limits, all 19 blend modes composite, tag repeat counts
## and the four directions (including ping-pong reverse)
## are honoured, frames are trimmed and shelf-packed into
## atlas pages instead of one wide strip, layers / slices /
## palette / user data / property maps are exposed, tilemap
## layers and tilesets parse and render, and playback takes
## an explicit `dt` so it is deterministic and testable.
## Full documentation: ASEPRITE.md in the repository root.

import std/[algorithm, json, math, os, strutils, tables]
import types, window, textures, images, coreutils, backend

# ------------------------------------------------------------ types

type
  AsepriteDirection* = enum
    adForward, adReverse, adPingPong, adPingPongReverse

  AsepriteBlendMode* = enum
    abNormal, abMultiply, abScreen, abOverlay, abDarken,
    abLighten, abColorDodge, abColorBurn, abHardLight,
    abSoftLight, abDifference, abExclusion, abHue,
    abSaturation, abColor, abLuminosity, abAddition,
    abSubtract, abDivide

  AsepritePropertyKind* = enum
    apkNull, apkBool, apkInt, apkUInt, apkFloat, apkString,
    apkPoint, apkSize, apkRect, apkVector, apkMap, apkUuid

  AsepriteProperty* = object
    ## One user-data property value (Aseprite 1.3 property
    ## maps). Signed integers land in `intValue`, unsigned
    ## 64-bit in `uintValue` (no overflow), fixed/float/
    ## double in `floatValue`.
    case kind*: AsepritePropertyKind
    of apkNull: discard
    of apkBool: boolValue*: bool
    of apkInt: intValue*: int64
    of apkUInt: uintValue*: uint64
    of apkFloat: floatValue*: float64
    of apkString, apkUuid: stringValue*: string
    of apkPoint, apkSize: pointValue*: tuple[x, y: int]
    of apkRect: rectValue*: Rectangle
    of apkVector: vectorValue*: seq[AsepriteProperty]
    of apkMap: mapValue*: Table[string, AsepriteProperty]

  AsepriteUserData* = object
    text*: string
    color*: Color
    hasColor*: bool
    properties*: Table[string, AsepriteProperty]
      ## user properties (extension id 0)
    extensionProperties*:
      Table[int, Table[string, AsepriteProperty]]
      ## property maps owned by extensions, by extension id

  AsepriteTag* = object
    name*: string
    fromFrame*, toFrame*: int
    direction*: AsepriteDirection
    repeat*: int        ## 0 = repeat forever, as in the file
    color*: Color
    userData*: AsepriteUserData

  AsepriteSlice* = object
    name*: string
    frame*: int         ## frame this key applies from
    bounds*: Rectangle  ## in sprite coordinates
    center*: Rectangle  ## 9-patch center, zero size if none
    pivot*: Vector2
    hasPivot*: bool
    userData*: AsepriteUserData

  AsepriteLayerKind* = enum alkImage, alkGroup, alkTilemap,
    alkUnknown

  AsepriteLayer* = object
    name*: string
    kind*: AsepriteLayerKind
    parent*: int        ## layer index, -1 = root
    childLevel*: int
    visible*, background*, reference*, editable*: bool
    locked*, preferLinkedCels*, collapsed*: bool
    opacity*: float32   ## 0..1
    blendMode*: AsepriteBlendMode
    tilesetIndex*: int  ## tilemap layers, -1 otherwise
    uuid*: string
    userData*: AsepriteUserData

  AsepriteTileset* = object
    id*: int
    name*: string
    tileWidth*, tileHeight*: int
    tileCount*: int
    baseIndex*: int
    flags*: int
    externalFileId*: int  ## -1 = internal tileset
    externalTilesetId*: int
    userData*: AsepriteUserData
    tileUserData*: seq[AsepriteUserData]  ## one per tile
    internalPixels: seq[uint8]  ## RGBA8, tileWidth x
                                ## tileHeight*tileCount

  AsepriteFrameInfo* = object
    duration*: int      ## milliseconds
    page*: int          ## atlas page
    rect*: Rectangle    ## trimmed rect inside the page
    offset*: Vector2    ## trim offset in sprite coordinates
    sourceWidth*, sourceHeight*: int
    rotated*: bool      ## packed export rotated 90 degrees

  AsepriteExternalFile* = object
    id*: int
    kind*: int  ## 0 palette, 1 tileset, 2 extension,
                ## 3 tile management
    name*: string

  AsepriteData = ref object
    width, height: int
    colorDepth: int     ## 32 RGBA, 16 grayscale, 8 indexed
    transparentIndex: int
    pixelWidth, pixelHeight: int
    gridX, gridY, gridWidth, gridHeight: int
    colorProfileType: int
    colorProfileGamma: float32
    iccProfile: seq[uint8]
    frames: seq[AsepriteFrameInfo]
    framePixels: seq[seq[uint8]]  ## composed RGBA8 per frame
    tags: seq[AsepriteTag]
    layers: seq[AsepriteLayer]
    slices: seq[AsepriteSlice]
    palette: seq[Color]
    paletteNames: seq[string]
    tilesets: seq[AsepriteTileset]
    externalFiles: seq[AsepriteExternalFile]
    groupBlending: bool
    colorProfileFlags: int
    userData: AsepriteUserData
    pageImages: seq[Image]
    pages: seq[Texture2D]
    pagesUploaded: bool
    sliceTextures: Table[string, Texture2D]

  Aseprite* = object
    ## A loaded sprite. Cheap to copy (shared data); unload
    ## once through the owning handle.
    internalData: AsepriteData

  AsepriteAnimation* = object
    ## Playback state for one tag (or the whole sprite when
    ## the tag name is empty).
    sprite*: Aseprite
    tag*: AsepriteTag
    frame*: int         ## current absolute frame
    timer*: float32     ## seconds inside the current frame
    speed*: float32     ## playback speed multiplier
    paused*: bool
    finished*: bool
    flipX*, flipY*: bool
    loop*: int          ## -1 = tag repeat, 0 = forever,
                        ## >0 = play that many times
    internalStep: int   ## index into the direction sequence
    internalRepeatsLeft: int
    internalDirection: int

proc IsAsepriteValid*(aseprite: Aseprite): bool =
  ## Check whether a sprite loaded successfully
  aseprite.internalData != nil and
    aseprite.internalData.frames.len > 0

proc IsAsepriteReady*(aseprite: Aseprite): bool =
  ## Check whether a sprite loaded successfully
  IsAsepriteValid(aseprite)

# ------------------------------------------------- safe byte reader

type Reader = object
  data: seq[uint8]
  pos: int
  limit: int

proc fail(msg: string) {.noreturn.} =
  raise newException(ValueError, msg)

proc need(r: Reader, n: int) =
  if n < 0 or r.pos + n > r.limit or r.pos + n > r.data.len:
    fail("unexpected end of data")

proc u8(r: var Reader): int =
  r.need(1); result = r.data[r.pos].int; inc r.pos
proc u16(r: var Reader): int =
  r.need(2)
  result = r.data[r.pos].int or (r.data[r.pos + 1].int shl 8)
  r.pos += 2
proc i16(r: var Reader): int =
  let v = r.u16()
  if v >= 0x8000: v - 0x10000 else: v
proc u32(r: var Reader): uint32 =
  r.need(4)
  result = r.data[r.pos].uint32 or
    (r.data[r.pos + 1].uint32 shl 8) or
    (r.data[r.pos + 2].uint32 shl 16) or
    (r.data[r.pos + 3].uint32 shl 24)
  r.pos += 4
proc i32(r: var Reader): int = cast[int32](r.u32()).int
proc f32(r: var Reader): float32 = cast[float32](r.u32())
proc bytes(r: var Reader, n: int): seq[uint8] =
  r.need(n)
  result = r.data[r.pos ..< r.pos + n]
  r.pos += n
proc skip(r: var Reader, n: int) =
  r.need(n); r.pos += n
proc str(r: var Reader): string =
  let n = r.u16()
  r.need(n)
  result = newString(n)
  for i in 0 ..< n: result[i] = char(r.data[r.pos + i])
  r.pos += n
proc fixed(r: var Reader): float32 = r.i32().float32 / 65536.0'f32

proc mzUncompress(dest: ptr uint8, destLen: ptr culong,
                  source: ptr uint8, sourceLen: culong): cint
  {.importc: "mz_uncompress", cdecl.}

proc decompressExact(comp: seq[uint8],
                     expected: int): seq[uint8] =
  ## Zlib-decompress into exactly `expected` bytes. Bounded:
  ## a zip bomb cannot allocate past the declared size.
  if expected < 0: fail("negative decompressed size")
  result = newSeq[uint8](expected)
  if expected == 0:
    if comp.len > 0: fail("compressed data for empty image")
    return
  if comp.len == 0: fail("missing compressed data")
  var destLen = expected.culong
  let status = mzUncompress(addr result[0], addr destLen,
                            unsafeAddr comp[0], comp.len.culong)
  if status != 0 or destLen.int != expected:
    fail("compressed data size mismatch")

# ------------------------------------------------------- blending
# Integer pipeline matching Aseprite's own compositing
# (behaviour studied from its documentation and issue
# tracker; formulas are the standard PDF/W3C blend math):
# opacity = mulUn8(cel, layer); Normal is source-over;
# a non-normal mode over a backdrop merges Normal(src)
# toward Normal(blended) by the backdrop alpha (the
# current "new blend"); over transparency the mode has
# no effect. Indexed sprites copy the palette entry
# verbatim (native flatten semantics).

type Px = array[4, uint8]

proc mulUn8(a, b: int): int =
  let t = a * b + 128
  ((t shr 8) + t) shr 8
proc divUn8(a, b: int): int = (a * 255 + b div 2) div b

proc normalPx(b, s: Px, opacity: int): Px =
  let sa = mulUn8(s[3].int, opacity)
  if b[3] == 0:
    return [s[0], s[1], s[2], uint8(sa)]
  if sa == 0:
    return b
  let ra = sa + b[3].int - mulUn8(b[3].int, sa)
  for i in 0 .. 2:
    result[i] = uint8(b[i].int +
      (s[i].int - b[i].int) * sa div ra)
  result[3] = uint8(ra)

proc mergePx(b, s: Px, t: int): Px =
  for i in 0 .. 3:
    result[i] = uint8(b[i].int + mulUn8(s[i].int - b[i].int, t))
  if result[3] == 0:
    result[0] = 0; result[1] = 0; result[2] = 0

proc lumD(r, g, b: float64): float64 =
  0.3 * r + 0.59 * g + 0.11 * b
proc satD(r, g, b: float64): float64 =
  max(r, max(g, b)) - min(r, min(g, b))
proc clipColorD(c: var array[3, float64]) =
  let l = lumD(c[0], c[1], c[2])
  let n = min(c[0], min(c[1], c[2]))
  let x = max(c[0], max(c[1], c[2]))
  if n < 0:
    let f = l / (l - n)
    for i in 0 .. 2: c[i] = l + (c[i] - l) * f
  if x > 1:
    let f = (1 - l) / (x - l)
    for i in 0 .. 2: c[i] = l + (c[i] - l) * f
proc setLumD(c: array[3, float64], l: float64):
    array[3, float64] =
  let d = l - lumD(c[0], c[1], c[2])
  result = [c[0] + d, c[1] + d, c[2] + d]
  clipColorD(result)
proc setSatD(c: array[3, float64], s: float64):
    array[3, float64] =
  var ch = c
  var idx = [0, 1, 2]
  idx.sort(proc(a, b: int): int = cmp(ch[a], ch[b]))
  let lo = idx[0]; let mid = idx[1]; let hi = idx[2]
  if ch[hi] > ch[lo]:
    ch[mid] = (ch[mid] - ch[lo]) * s / (ch[hi] - ch[lo])
    ch[hi] = s
  else:
    ch[mid] = 0; ch[hi] = 0
  ch[lo] = 0
  ch

proc blendChannelInt(mode: AsepriteBlendMode,
                     b, s: int): int =
  case mode
  of abNormal: s
  of abMultiply: mulUn8(b, s)
  of abScreen: b + s - mulUn8(b, s)
  of abOverlay:
    if b < 128: mulUn8(b, 2 * s)
    else: b + (2 * s - 255) - mulUn8(b, 2 * s - 255)
  of abDarken: min(b, s)
  of abLighten: max(b, s)
  of abColorDodge:
    if b == 0: 0
    elif b >= 255 - s: 255
    else: divUn8(b, 255 - s)
  of abColorBurn:
    if b == 255: 255
    elif 255 - b >= s: 0
    else: 255 - divUn8(255 - b, s)
  of abHardLight:
    if s < 128: mulUn8(b, 2 * s)
    else: b + (2 * s - 255) - mulUn8(b, 2 * s - 255)
  of abSoftLight:
    let cb = b.float64 / 255
    let cs = s.float64 / 255
    var v: float64
    if cs <= 0.5:
      v = cb - (1 - 2 * cs) * cb * (1 - cb)
    else:
      let d = if cb <= 0.25: ((16 * cb - 12) * cb + 4) * cb
              else: sqrt(cb)
      v = cb + (2 * cs - 1) * (d - cb)
    int(v * 255 + 0.5)
  of abDifference: abs(b - s)
  of abExclusion: b + s - 2 * mulUn8(b, s)
  of abAddition: min(255, b + s)
  of abSubtract: max(0, b - s)
  of abDivide:
    if b == 0: 0
    elif b >= s: 255
    else: divUn8(b, s)
  else: s

proc blendedPx(mode: AsepriteBlendMode, b, s: Px): Px =
  result[3] = s[3]
  if mode in [abHue, abSaturation, abColor, abLuminosity]:
    let bc = [b[0].float64 / 255, b[1].float64 / 255,
              b[2].float64 / 255]
    let sc = [s[0].float64 / 255, s[1].float64 / 255,
              s[2].float64 / 255]
    var v: array[3, float64]
    case mode
    of abHue:
      v = setLumD(setSatD(sc, satD(bc[0], bc[1], bc[2])),
                  lumD(bc[0], bc[1], bc[2]))
    of abSaturation:
      v = setLumD(setSatD(bc, satD(sc[0], sc[1], sc[2])),
                  lumD(bc[0], bc[1], bc[2]))
    of abColor:
      v = setLumD(sc, lumD(bc[0], bc[1], bc[2]))
    else:
      v = setLumD(bc, lumD(sc[0], sc[1], sc[2]))
    for i in 0 .. 2:
      result[i] = uint8(clamp(int(v[i] * 255), 0, 255))
  else:
    for i in 0 .. 2:
      result[i] = uint8(clamp(
        blendChannelInt(mode, b[i].int, s[i].int), 0, 255))

proc blendPixel(dst: var seq[uint8], di: int, src: Px,
                mode: AsepriteBlendMode, opacity: int) =
  let backdrop: Px = [dst[di], dst[di + 1], dst[di + 2],
                      dst[di + 3]]
  var outPx: Px
  if mode == abNormal or backdrop[3] == 0:
    outPx = normalPx(backdrop, src, opacity)
  else:
    outPx = mergePx(normalPx(backdrop, src, opacity),
                    normalPx(backdrop,
                             blendedPx(mode, backdrop, src),
                             opacity),
                    backdrop[3].int)
  for i in 0 .. 3: dst[di + i] = outPx[i]

# ------------------------------------------------- binary parser

type
  RawCel = object
    layer, x, y, z: int
    opacity: float32
    kind: int           ## 0 raw, 1 linked, 2 compressed,
                        ## 3 tilemap
    w, h: int           ## pixels, or tiles for tilemap
    pixels: seq[uint8]  ## decoded raw pixel data
    linkFrame: int
    tiles: seq[uint32]
    tileIdMask, tileFlipX, tileFlipY, tileFlipD: uint32
    preciseX, preciseY, preciseW, preciseH: float32
    hasPrecise: bool
    userData: AsepriteUserData
    order: int
  RawFrame = object
    duration: int
    cels: seq[RawCel]
    palette: seq[Color]
    paletteNames: seq[string]

proc readProperty(r: var Reader, depth: int): AsepriteProperty
proc readPropertyMap(r: var Reader, depth: int):
    Table[string, AsepriteProperty] =
  if depth > 128: fail("property maps nested too deep")
  let count = r.u32().int
  if count > 100000: fail("property count out of range")
  for _ in 0 ..< count:
    let name = r.str()
    result[name] = r.readProperty(depth)

proc readPropertyValue(r: var Reader, kind: int,
                       depth: int): AsepriteProperty =
  if depth > 128: fail("property values nested too deep")
  case kind
  of 0x0000: AsepriteProperty(kind: apkNull)
  of 0x0001: AsepriteProperty(kind: apkBool, boolValue: r.u8() != 0)
  of 0x0002: AsepriteProperty(kind: apkInt,
               intValue: int64(cast[int8](r.u8().uint8)))
  of 0x0003: AsepriteProperty(kind: apkInt, intValue: r.u8().int64)
  of 0x0004: AsepriteProperty(kind: apkInt, intValue: r.i16().int64)
  of 0x0005: AsepriteProperty(kind: apkInt, intValue: r.u16().int64)
  of 0x0006: AsepriteProperty(kind: apkInt, intValue: r.i32().int64)
  of 0x0007: AsepriteProperty(kind: apkInt,
               intValue: r.u32().int64)
  of 0x0008:
    let lo = r.u32().uint64; let hi = r.u32().uint64
    AsepriteProperty(kind: apkInt,
      intValue: cast[int64](lo or (hi shl 32)))
  of 0x0009:
    let lo = r.u32().uint64; let hi = r.u32().uint64
    AsepriteProperty(kind: apkUInt,
      uintValue: lo or (hi shl 32))
  of 0x000A: AsepriteProperty(kind: apkFloat,
               floatValue: r.fixed().float64)
  of 0x000B: AsepriteProperty(kind: apkFloat,
               floatValue: r.f32().float64)
  of 0x000C:
    let lo = r.u32().uint64; let hi = r.u32().uint64
    AsepriteProperty(kind: apkFloat,
      floatValue: cast[float64](lo or (hi shl 32)))
  of 0x000D: AsepriteProperty(kind: apkString, stringValue: r.str())
  of 0x000E:
    let x = r.i32(); let y = r.i32()
    AsepriteProperty(kind: apkPoint, pointValue: (x, y))
  of 0x000F:
    let x = r.i32(); let y = r.i32()
    AsepriteProperty(kind: apkSize, pointValue: (x, y))
  of 0x0010:
    let x = r.i32(); let y = r.i32()
    let w = r.i32(); let h = r.i32()
    AsepriteProperty(kind: apkRect,
      rectValue: rect(x.float32, y.float32, w.float32, h.float32))
  of 0x0011:
    let count = r.u32().int
    if count > 1000000: fail("property vector too large")
    let elemKind = r.u16()
    var values: seq[AsepriteProperty]
    for _ in 0 ..< count:
      # Element type 0 means each element carries its own type.
      if elemKind == 0:
        values.add r.readProperty(depth + 1)
      else:
        values.add r.readPropertyValue(elemKind, depth + 1)
    AsepriteProperty(kind: apkVector, vectorValue: values)
  of 0x0012:
    AsepriteProperty(kind: apkMap,
      mapValue: r.readPropertyMap(depth + 1))
  of 0x0013:
    var text = ""
    for i in 0 ..< 16:
      text.add toHex(r.u8(), 2).toLowerAscii()
      if i in [3, 5, 7, 9]: text.add "-"
    AsepriteProperty(kind: apkUuid, stringValue: text)
  else:
    fail("unknown property type " & $kind)

proc readProperty(r: var Reader, depth: int): AsepriteProperty =
  r.readPropertyValue(r.u16(), depth)

proc readUserData(r: var Reader): AsepriteUserData =
  let flags = r.u32()
  if (flags and 1) != 0: result.text = r.str()
  if (flags and 2) != 0:
    result.color = Color(r: r.u8().uint8, g: r.u8().uint8,
                         b: r.u8().uint8, a: r.u8().uint8)
    result.hasColor = true
  if (flags and 4) != 0:
    # A property error (e.g. a future unknown type, whose
    # size is unknowable) drops only the properties; text
    # and colour survive, as in Aseprite's decoder.
    try:
      let mapsSize = r.u32().int
      if mapsSize < 8 or r.pos - 4 + mapsSize > r.limit:
        fail("property maps size out of range")
      let maps = r.u32().int
      if maps > 10000: fail("property map count out of range")
      for _ in 0 ..< maps:
        let extensionId = cast[int32](r.u32()).int
        let map = r.readPropertyMap(0)
        if extensionId == 0:
          for k, v in map: result.properties[k] = v
        else:
          result.extensionProperties[extensionId] = map
    except ValueError:
      result.properties.clear()
      result.extensionProperties.clear()

type ParseTarget = enum
  ptNone, ptSprite, ptLayer, ptCel, ptTag, ptSlice, ptTileset

proc composeFrame(data: AsepriteData, raw: RawFrame): seq[uint8]

proc parseBinary(data: seq[uint8]): AsepriteData =
  var r = Reader(data: data, pos: 0, limit: data.len)
  if data.len < 128: fail("file too small for an Aseprite header")
  discard r.u32()  # file size
  if r.u16() != 0xA5E0: fail("bad magic, not an .aseprite file")
  let frameCount = r.u16()
  result = AsepriteData()
  result.width = r.u16()
  result.height = r.u16()
  result.colorDepth = r.u16()
  if result.width <= 0 or result.height <= 0 or
     result.width > 65535 or result.height > 65535 or
     result.width * result.height > 268435456 or
     frameCount <= 0 or
     result.width * result.height * frameCount > 536870912:
    fail("sprite size out of range")
  if result.colorDepth notin [8, 16, 32]:
    fail("unsupported color depth " & $result.colorDepth)
  let headerFlags = r.u32()
  let headerSpeed = r.u16()
  r.skip(8)
  result.transparentIndex = r.u8()
  r.skip(3)
  var headerColors = r.u16()
  if headerColors == 0: headerColors = 256
  result.pixelWidth = r.u8()
  result.pixelHeight = r.u8()
  if result.pixelWidth == 0 or result.pixelHeight == 0:
    result.pixelWidth = 1; result.pixelHeight = 1
  result.groupBlending = (headerFlags and 2) != 0
  result.gridX = r.i16(); result.gridY = r.i16()
  result.gridWidth = r.u16(); result.gridHeight = r.u16()
  r.skip(84)
  let layerOpacityValid = (headerFlags and 1) != 0
  let bytesPerPixel = result.colorDepth div 8

  var rawFrames: seq[RawFrame]
  var palette: seq[Color]       ## new palette chunk 0x2019
  var paletteNames: seq[string]
  var oldPalette: seq[Color]    ## deprecated 0x0004/0x0011,
                                ## ignored when 0x2019 exists
  var externalFiles: seq[AsepriteExternalFile]
  var defaultPalette: seq[Color]
  for _ in 0 ..< headerColors:
    defaultPalette.add Color(a: 255)

  for frameIndex in 0 ..< frameCount:
    let frameStart = r.pos
    let frameBytes = r.u32().int
    if frameBytes < 16 or frameStart + frameBytes > data.len:
      fail("frame size out of range")
    if r.u16() != 0xF1FA: fail("bad frame magic")
    let oldChunks = r.u16()
    var raw = RawFrame(duration: r.u16())
    if raw.duration == 0: raw.duration = headerSpeed
    r.skip(2)
    var chunkCount = r.u32().int
    if chunkCount == 0: chunkCount = oldChunks
    if chunkCount > 1000000: fail("chunk count out of range")
    let frameEnd = frameStart + frameBytes
    var target = ptNone
    var targetIndex = -1
    var pendingTags: seq[int]
    var pendingTileset = -1  ## tileset awaiting user data
    var pendingTileData = -1 ## tiles left awaiting user data
    var sliceKeyStart = -1
    var celOrder = 0
    for _ in 0 ..< chunkCount:
      if r.pos + 6 > frameEnd: fail("chunk header out of range")
      let chunkStart = r.pos
      let chunkSize = r.u32().int
      let chunkType = r.u16()
      if chunkSize < 6 or chunkStart + chunkSize > frameEnd:
        fail("chunk size out of range")
      let chunkEnd = chunkStart + chunkSize
      var cr = Reader(data: data, pos: r.pos, limit: chunkEnd)
      if chunkType != 0x2020:
        # Tile/tag user data must follow directly.
        pendingTileset = -1; pendingTileData = -1
        pendingTags.setLen(0)
      case chunkType
      of 0x2004:  # layer
        let flags = cr.u16()
        let kind = cr.u16()
        var layer = AsepriteLayer(
          kind: if kind == 1: alkGroup
                elif kind == 2: alkTilemap
                elif kind == 0: alkImage else: alkUnknown,
          childLevel: cr.u16(),
          visible: (flags and 1) != 0,
          editable: (flags and 2) != 0,
          locked: (flags and 4) != 0,
          background: (flags and 8) != 0,
          preferLinkedCels: (flags and 16) != 0,
          collapsed: (flags and 32) != 0,
          reference: (flags and 64) != 0,
          tilesetIndex: -1, parent: -1)
        discard cr.u16(); discard cr.u16()  # default w/h
        let blend = cr.u16()
        layer.blendMode =
          if blend <= ord(high(AsepriteBlendMode)):
            AsepriteBlendMode(blend) else: abNormal
        let opacity = cr.u8()
        layer.opacity =
          if layerOpacityValid: opacity.float32 / 255 else: 1.0'f32
        cr.skip(3)
        layer.name = cr.str()
        if layer.kind == alkTilemap and cr.pos + 4 <= chunkEnd:
          layer.tilesetIndex = cr.u32().int
        if (headerFlags and 4) != 0 and cr.pos + 16 <= chunkEnd:
          for i in 0 ..< 16:
            layer.uuid.add toHex(cr.u8(), 2).toLowerAscii()
            if i in [3, 5, 7, 9]: layer.uuid.add "-"
        if layer.kind == alkGroup and (headerFlags and 2) == 0:
          layer.blendMode = abNormal
          layer.opacity = 1.0'f32
        # Parent: nearest previous layer one level up.
        if layer.childLevel > 0:
          for i in countdown(result.layers.len - 1, 0):
            if result.layers[i].childLevel ==
               layer.childLevel - 1 and
               result.layers[i].kind == alkGroup:
              layer.parent = i
              break
        result.layers.add layer
        target = ptLayer; targetIndex = result.layers.len - 1
      of 0x2005:  # cel
        var cel = RawCel(order: celOrder)
        inc celOrder
        cel.layer = cr.u16()
        cel.x = cr.i16(); cel.y = cr.i16()
        cel.opacity = cr.u8().float32 / 255
        cel.kind = cr.u16()
        cel.z = cr.i16()
        cr.skip(5)
        case cel.kind
        of 0, 2:
          cel.w = cr.u16(); cel.h = cr.u16()
          if cel.w < 0 or cel.h < 0 or
             cel.w * cel.h > 268435456:
            fail("cel size out of range")
          let rawLen = cel.w * cel.h * bytesPerPixel
          if cel.kind == 0:
            cel.pixels = cr.bytes(rawLen)
          else:
            let comp = cr.bytes(chunkEnd - cr.pos)
            cel.pixels = decompressExact(comp, rawLen)
        of 1:
          cel.linkFrame = cr.u16()
        of 3:  # tilemap
          cel.w = cr.u16(); cel.h = cr.u16()
          let bitsPerTile = cr.u16()
          if bitsPerTile != 32:
            fail("unsupported tile size " & $bitsPerTile)
          cel.tileIdMask = cr.u32()
          cel.tileFlipX = cr.u32()
          cel.tileFlipY = cr.u32()
          cel.tileFlipD = cr.u32()
          cr.skip(10)
          if cel.w * cel.h > 268435456:
            fail("tilemap cel size out of range")
          let comp = cr.bytes(chunkEnd - cr.pos)
          let rawTiles = decompressExact(comp, cel.w * cel.h * 4)
          cel.tiles = newSeq[uint32](cel.w * cel.h)
          for i in 0 ..< cel.tiles.len:
            cel.tiles[i] = rawTiles[i * 4].uint32 or
              (rawTiles[i * 4 + 1].uint32 shl 8) or
              (rawTiles[i * 4 + 2].uint32 shl 16) or
              (rawTiles[i * 4 + 3].uint32 shl 24)
        else:
          fail("unknown cel type " & $cel.kind)
        raw.cels.add cel
        target = ptCel; targetIndex = raw.cels.len - 1
      of 0x2006:  # cel extra
        let flags = cr.u32()
        let px = cr.fixed(); let py = cr.fixed()
        let pw = cr.fixed(); let ph = cr.fixed()
        if (flags and 1) != 0 and pw != 0 and ph != 0 and
           raw.cels.len > 0:
          raw.cels[^1].preciseX = px
          raw.cels[^1].preciseY = py
          raw.cels[^1].preciseW = pw
          raw.cels[^1].preciseH = ph
          raw.cels[^1].hasPrecise = true
      of 0x2007:  # color profile
        result.colorProfileType = cr.u16()
        result.colorProfileFlags = cr.u16()
        result.colorProfileGamma = cr.fixed()
        cr.skip(8)
        if result.colorProfileType == 2 and cr.pos + 4 <= chunkEnd:
          let iccLen = cr.u32().int
          result.iccProfile = cr.bytes(iccLen)
      of 0x2008:  # external files
        let count = cr.u32().int
        cr.skip(8)
        if count > 100000: fail("external file count range")
        for _ in 0 ..< count:
          let id = cr.u32().int
          let kind = cr.u8()
          cr.skip(7)
          let name = cr.str()
          externalFiles.add AsepriteExternalFile(
            id: id, kind: kind, name: name)
        result.externalFiles = externalFiles
      of 0x2018:  # tags
        let count = cr.u16()
        cr.skip(8)
        for _ in 0 ..< count:
          var tag = AsepriteTag(
            fromFrame: cr.u16(), toFrame: cr.u16())
          let dir = cr.u8()
          tag.direction =
            if dir <= ord(high(AsepriteDirection)):
              AsepriteDirection(dir) else: adForward
          tag.repeat = cr.u16()
          cr.skip(6)
          tag.color = Color(r: cr.u8().uint8, g: cr.u8().uint8,
                            b: cr.u8().uint8, a: 255)
          discard cr.u8()
          tag.name = cr.str()
          result.tags.add tag
        target = ptTag
        for i in result.tags.len - count ..< result.tags.len:
          pendingTags.add i
        targetIndex = if pendingTags.len > 0: pendingTags[0]
                      else: -1
      of 0x2019:  # palette
        let size = cr.u32().int
        let first = cr.u32().int
        let last = cr.u32().int
        cr.skip(8)
        if size < 0 or size > 65536 or first < 0 or
           last < first or last >= 65536:
          fail("palette range out of range")
        if last >= size: fail("palette range beyond size")
        palette.setLen(size)
        paletteNames.setLen(size)
        for i in first .. last:
          let flags = cr.u16()
          palette[i] = Color(r: cr.u8().uint8, g: cr.u8().uint8,
                             b: cr.u8().uint8, a: cr.u8().uint8)
          paletteNames[i] =
            if (flags and 1) != 0: cr.str() else: ""
        target = ptSprite  # sprite user data follows palette
      of 0x0004, 0x0011:  # old palettes (spec: ignore when
                          # the new palette chunk is present)
        if palette.len > 0:
          target = ptNone
          r.pos = chunkEnd
          continue
        let packets = cr.u16()
        var index = 0
        for _ in 0 ..< packets:
          index += cr.u8()
          var count = cr.u8()
          if count == 0: count = 256
          for _ in 0 ..< count:
            var rr = cr.u8(); var gg = cr.u8(); var bb = cr.u8()
            if chunkType == 0x0011:
              rr = (rr shl 2) or (rr shr 4)
              gg = (gg shl 2) or (gg shr 4)
              bb = (bb shl 2) or (bb shr 4)
            if index > 65535: fail("old palette index range")
            while oldPalette.len <= index:
              oldPalette.add Color(a: 255)
            oldPalette[index] = Color(r: rr.uint8, g: gg.uint8,
                                      b: bb.uint8, a: 255)
            inc index
      of 0x2020:  # user data, belongs to the previous chunk
        var ud: AsepriteUserData
        try:
          ud = cr.readUserData()
        except ValueError:
          # Unknown future property type: its size is
          # unknowable, so drop this user data chunk only;
          # the sprite itself still loads.
          target = ptNone
          pendingTileset = -1; pendingTileData = -1
          r.pos = chunkEnd
          continue
        if pendingTileData >= 0 and pendingTileset >= 0:
          # After a tileset chunk: first user data is the
          # tileset's, then one per tile (spec order).
          if pendingTileData == result.tilesets[
              pendingTileset].tileCount:
            result.tilesets[pendingTileset].userData = ud
          else:
            let tileIndex = result.tilesets[
              pendingTileset].tileCount - 1 - pendingTileData
            while result.tilesets[pendingTileset]
                .tileUserData.len <= tileIndex:
              result.tilesets[pendingTileset].tileUserData
                .add AsepriteUserData()
            result.tilesets[pendingTileset]
              .tileUserData[tileIndex] = ud
          dec pendingTileData
          if pendingTileData < 0:
            pendingTileset = -1
            target = ptNone
          r.pos = chunkEnd
          continue
        case target
        of ptLayer:
          if targetIndex in 0 ..< result.layers.len:
            result.layers[targetIndex].userData = ud
        of ptCel:
          if targetIndex in 0 ..< raw.cels.len:
            raw.cels[targetIndex].userData = ud
        of ptTag:
          if pendingTags.len > 0:
            result.tags[pendingTags[0]].userData = ud
            if ud.hasColor:
              # Spec: tag colour lives in the user data; the
              # RGB in the tags chunk is deprecated.
              result.tags[pendingTags[0]].color = ud.color
            pendingTags.delete(0)
            if pendingTags.len > 0:
              targetIndex = pendingTags[0]
              # keep target = ptTag for the next user data
              r.pos = chunkEnd
              continue
        of ptSlice:
          # One user data for the whole slice, all its keys.
          for i in max(sliceKeyStart, 0) ..< result.slices.len:
            result.slices[i].userData = ud
        of ptTileset:
          if targetIndex in 0 ..< result.tilesets.len:
            result.tilesets[targetIndex].userData = ud
        else:
          result.userData = ud
        target = ptNone
      of 0x2022:  # slice
        let keys = cr.u32().int
        let flags = cr.u32()
        cr.skip(4)
        let name = cr.str()
        if keys > 100000: fail("slice key count out of range")
        for _ in 0 ..< keys:
          var slice = AsepriteSlice(name: name,
                                    frame: cr.u32().int)
          let x = cr.i32(); let y = cr.i32()
          let w = cr.u32().int; let h = cr.u32().int
          slice.bounds = rect(x.float32, y.float32,
                              w.float32, h.float32)
          if (flags and 1) != 0:
            let cx = cr.i32(); let cy = cr.i32()
            let cw = cr.u32().int; let ch = cr.u32().int
            slice.center = rect(cx.float32, cy.float32,
                                cw.float32, ch.float32)
          if (flags and 2) != 0:
            slice.pivot = vec2(cr.i32().float32,
                               cr.i32().float32)
            slice.hasPivot = true
          result.slices.add slice
        target = ptSlice; targetIndex = result.slices.len - 1
        sliceKeyStart = result.slices.len - keys
      of 0x2023:  # tileset
        var ts = AsepriteTileset(id: cr.u32().int,
                                 externalFileId: -1,
                                 externalTilesetId: -1)
        let flags = cr.u32()
        ts.flags = flags.int
        ts.tileCount = cr.u32().int
        ts.tileWidth = cr.u16()
        ts.tileHeight = cr.u16()
        ts.baseIndex = cr.i16()
        cr.skip(14)
        ts.name = cr.str()
        if (flags and 1) != 0:
          ts.externalFileId = cr.u32().int
          ts.externalTilesetId = cr.u32().int
        if (flags and 2) != 0:
          let compLen = cr.u32().int
          let comp = cr.bytes(compLen)
          let expect = ts.tileWidth * ts.tileHeight *
                       ts.tileCount * bytesPerPixel
          if expect < 0 or expect > 1073741824:
            fail("tileset image size out of range")
          ts.internalPixels = decompressExact(comp, expect)
        result.tilesets.add ts
        target = ptTileset; targetIndex = result.tilesets.len - 1
        pendingTileset = result.tilesets.len - 1
        pendingTileData = ts.tileCount
      else:
        discard  # unknown chunk: skip by size
      r.pos = chunkEnd
    raw.palette = if palette.len > 0: palette
                  elif oldPalette.len > 0: oldPalette
                  else: defaultPalette
    raw.paletteNames = paletteNames
    rawFrames.add raw
    r.pos = frameEnd

  result.palette = if palette.len > 0: palette
                   elif oldPalette.len > 0: oldPalette
                   else: defaultPalette
  result.paletteNames = paletteNames

  # Resolve linked cels (image from the same layer in an
  # earlier frame, position/opacity stay the link's own).
  for fi in 0 ..< rawFrames.len:
    for ci in 0 ..< rawFrames[fi].cels.len:
      var cel = rawFrames[fi].cels[ci]
      var guard = 0
      while cel.kind == 1:
        inc guard
        if guard > rawFrames.len + 1:
          fail("linked cel cycle")
        if cel.linkFrame < 0 or cel.linkFrame >= rawFrames.len:
          fail("linked cel frame out of range")
        var found = false
        for other in rawFrames[cel.linkFrame].cels:
          if other.layer == cel.layer:
            cel.kind = other.kind
            cel.w = other.w; cel.h = other.h
            cel.pixels = other.pixels
            cel.tiles = other.tiles
            cel.tileIdMask = other.tileIdMask
            cel.tileFlipX = other.tileFlipX
            cel.tileFlipY = other.tileFlipY
            cel.tileFlipD = other.tileFlipD
            cel.linkFrame = other.linkFrame
            found = true
            break
        if not found:
          cel.kind = 0; cel.w = 0; cel.h = 0
          cel.pixels = @[]
      rawFrames[fi].cels[ci] = cel

  # Compose every frame on the CPU.
  for raw in rawFrames:
    result.framePixels.add composeFrame(result, raw)
    result.frames.add AsepriteFrameInfo(
      duration: raw.duration,
      sourceWidth: result.width, sourceHeight: result.height)

proc celPixel(data: AsepriteData, raw: RawFrame,
              pixels: seq[uint8], i: int,
              background: bool): tuple[px: Px, mask: bool] =
  case data.colorDepth
  of 32:
    result.px = [pixels[i * 4], pixels[i * 4 + 1],
                 pixels[i * 4 + 2], pixels[i * 4 + 3]]
  of 16:
    result.px = [pixels[i * 2], pixels[i * 2], pixels[i * 2],
                 pixels[i * 2 + 1]]
  else:
    let index = pixels[i].int
    if index == data.transparentIndex and not background:
      result.mask = true
    elif index < raw.palette.len:
      let c = raw.palette[index]
      result.px = [c.r, c.g, c.b, c.a]
    else:
      result.mask = true

proc drawCel(data: AsepriteData, raw: RawFrame,
             dst: var seq[uint8], cel: RawCel,
             layer: AsepriteLayer) =
  let layerOpacity = if layer.background: 255
                     else: int(round(layer.opacity * 255))
  let opacity = mulUn8(int(round(cel.opacity * 255)),
                       layerOpacity)
  var blendMode = layer.blendMode
  if data.colorDepth == 16 and blendMode in
      [abHue, abSaturation, abColor, abLuminosity]:
    blendMode = abNormal  # grayscale blender table
  if opacity <= 0 and data.colorDepth != 8: return
  proc applyPixel(dst: var seq[uint8], di: int,
                  src: tuple[px: Px, mask: bool]) =
    if src.mask: return
    if data.colorDepth == 8:
      # Indexed native flatten: palette entry verbatim,
      # blend mode and opacity ignored.
      for i in 0 .. 3: dst[di + i] = src.px[i]
    else:
      blendPixel(dst, di, src.px, blendMode, opacity)
  let ox = if cel.hasPrecise: int(round(cel.preciseX)) else: cel.x
  let oy = if cel.hasPrecise: int(round(cel.preciseY)) else: cel.y
  if cel.kind == 3:
    # Tilemap cel: stamp tiles from the layer tileset.
    var ts: AsepriteTileset
    var foundTileset = false
    for candidate in data.tilesets:
      if candidate.id == layer.tilesetIndex:
        ts = candidate; foundTileset = true; break
    if not foundTileset: return
    if ts.internalPixels.len == 0: return
    for ty in 0 ..< cel.h:
      for tx in 0 ..< cel.w:
        let value = cel.tiles[ty * cel.w + tx]
        if value == 0xFFFFFFFF'u32: continue  # empty tile
        var shift = 0
        while shift < 32 and
            (cel.tileIdMask and (1'u32 shl shift)) == 0:
          inc shift
        var tileId = int((value and cel.tileIdMask) shr shift)
        if (ts.flags and 4) == 0:
          inc tileId  # old format: tile 0 is a real tile,
                      # empty is 0xffffffff (handled above)
        if tileId <= 0: continue
        let srcTile = if (ts.flags and 4) != 0: tileId
                      else: tileId - 1
        let tilePixels = ts.tileWidth * ts.tileHeight
        if tilePixels <= 0 or srcTile < 0 or
           (srcTile + 1) * tilePixels >
             ts.internalPixels.len div
               max(1, data.colorDepth div 8):
          continue
        let flipX = cel.tileFlipX != 0 and
          (value and cel.tileFlipX) == cel.tileFlipX
        let flipY = cel.tileFlipY != 0 and
          (value and cel.tileFlipY) == cel.tileFlipY
        let flipD = cel.tileFlipD != 0 and
          (value and cel.tileFlipD) == cel.tileFlipD
        for py in 0 ..< ts.tileHeight:
          for px in 0 ..< ts.tileWidth:
            var sx = px; var sy = py
            if flipD: swap(sx, sy)
            if flipX: sx = ts.tileWidth - 1 - sx
            if flipY: sy = ts.tileHeight - 1 - sy
            if sx < 0 or sy < 0 or sx >= ts.tileWidth or
               sy >= ts.tileHeight: continue
            let dx = ox + tx * ts.tileWidth + px
            let dy = oy + ty * ts.tileHeight + py
            if dx < 0 or dy < 0 or dx >= data.width or
               dy >= data.height: continue
            let si = srcTile * ts.tileWidth * ts.tileHeight +
                     sy * ts.tileWidth + sx
            let src = data.celPixel(raw, ts.internalPixels, si,
                                    layer.background)
            applyPixel(dst, (dy * data.width + dx) * 4, src)
    return
  let destW = if cel.hasPrecise and cel.preciseW > 0:
                max(1, int(round(cel.preciseW))) else: cel.w
  let destH = if cel.hasPrecise and cel.preciseH > 0:
                max(1, int(round(cel.preciseH))) else: cel.h
  for y in 0 ..< destH:
    let dy = oy + y
    if dy < 0 or dy >= data.height: continue
    let sy = if destH == cel.h: y
             else: min(cel.h - 1, y * cel.h div destH)
    for x in 0 ..< destW:
      let dx = ox + x
      if dx < 0 or dx >= data.width: continue
      let sx = if destW == cel.w: x
               else: min(cel.w - 1, x * cel.w div destW)
      let src = data.celPixel(raw, cel.pixels, sy * cel.w + sx,
                              layer.background)
      applyPixel(dst, (dy * data.width + dx) * 4, src)

proc composeLevel(data: AsepriteData, raw: RawFrame,
                  dst: var seq[uint8], parent: int) =
  ## Stacking order follows NOTE.5 of the spec: a cel sorts
  ## by (layer index + z-index), ties broken by z-index,
  ## globally across pass-through groups. A group with a
  ## non-normal blend mode or opacity below 1 is isolated
  ## (composed offscreen, then blended as one unit), exactly
  ## like Aseprite; a normal opaque group is pass-through,
  ## so its children blend against everything below.
  type Item = object
    key, z, layer: int
    celIndex: int       ## -1 = isolated group unit
    groupIndex: int
  var items: seq[Item]
  proc collect(parentIndex: int) =
    for i, layer in data.layers:
      if layer.parent != parentIndex: continue
      if not layer.visible or layer.reference: continue
      if layer.kind == alkGroup:
        if data.colorDepth == 8 or not data.groupBlending:
          collect(i)  # flattened: children blend below
        else:
          items.add Item(key: i, z: 0, layer: i,
                         celIndex: -1, groupIndex: i)
      else:
        for ci, cel in raw.cels:
          if cel.layer == i:
            items.add Item(key: i + cel.z, z: cel.z, layer: i,
                           celIndex: ci, groupIndex: -1)
  collect(parent)
  items.sort(proc(a, b: Item): int =
    if a.key != b.key: cmp(a.key, b.key)
    elif a.z != b.z: cmp(a.z, b.z)
    else: cmp(a.layer, b.layer))
  for item in items:
    if item.celIndex >= 0:
      data.drawCel(raw, dst, raw.cels[item.celIndex],
                   data.layers[item.layer])
    else:
      let layer = data.layers[item.groupIndex]
      var temp = newSeq[uint8](data.width * data.height * 4)
      data.composeLevel(raw, temp, item.groupIndex)
      var groupMode = layer.blendMode
      if data.colorDepth == 16 and groupMode in
          [abHue, abSaturation, abColor, abLuminosity]:
        groupMode = abNormal
      for p in 0 ..< data.width * data.height:
        let src: Px = [temp[p * 4], temp[p * 4 + 1],
                       temp[p * 4 + 2], temp[p * 4 + 3]]
        blendPixel(dst, p * 4, src, groupMode,
                   int(round(layer.opacity * 255)))

proc composeFrame(data: AsepriteData, raw: RawFrame): seq[uint8] =
  result = newSeq[uint8](data.width * data.height * 4)
  data.composeLevel(raw, result, -1)

# --------------------------------------------------------- atlas

proc buildAtlas(data: AsepriteData) =
  ## Trim transparent borders and shelf-pack every frame
  ## into pages of at most 4096x4096.
  const maxPage = 4096
  const pad = 1
  type Item = object
    frame, x, y, w, h: int
  var items: seq[Item]
  for fi, pixels in data.framePixels:
    let w = data.frames[fi].sourceWidth
    let h = data.frames[fi].sourceHeight
    var minX = w; var minY = h; var maxX = -1; var maxY = -1
    for y in 0 ..< h:
      for x in 0 ..< w:
        if pixels[(y * w + x) * 4 + 3] > 0:
          minX = min(minX, x); minY = min(minY, y)
          maxX = max(maxX, x); maxY = max(maxY, y)
    if maxX < 0:
      data.frames[fi].rect = rect(0, 0, 0, 0)
      data.frames[fi].offset = vec2(0, 0)
      data.frames[fi].page = 0
    else:
      items.add Item(frame: fi, x: minX, y: minY,
                     w: maxX - minX + 1, h: maxY - minY + 1)
      data.frames[fi].offset = vec2(minX.float32, minY.float32)
  items.sort(proc(a, b: Item): int = cmp(b.h, a.h))
  var pages: seq[seq[uint8]]
  var pageW, pageH: seq[int]
  var shelfY, shelfH, cursorX: seq[int]
  proc newPage(): int =
    pages.add @[]
    pageW.add 0; pageH.add 0
    shelfY.add 0; shelfH.add 0; cursorX.add 0
    pages.len - 1
  for item in items:
    var placed = false
    for page in 0 ..< pages.len:
      if cursorX[page] + item.w + pad > maxPage:
        shelfY[page] += shelfH[page] + pad
        shelfH[page] = 0
        cursorX[page] = 0
      if shelfY[page] + item.h <= maxPage and
         cursorX[page] + item.w <= maxPage:
        let px = cursorX[page]; let py = shelfY[page]
        cursorX[page] += item.w + pad
        shelfH[page] = max(shelfH[page], item.h)
        pageW[page] = max(pageW[page], px + item.w)
        pageH[page] = max(pageH[page], py + item.h)
        data.frames[item.frame].page = page
        data.frames[item.frame].rect =
          rect(px.float32, py.float32,
               item.w.float32, item.h.float32)
        placed = true
        break
    if not placed:
      let page = newPage()
      data.frames[item.frame].page = page
      data.frames[item.frame].rect =
        rect(0, 0, item.w.float32, item.h.float32)
      cursorX[page] = item.w + pad
      shelfH[page] = item.h
      pageW[page] = item.w
      pageH[page] = item.h
  if pages.len == 0:
    discard newPage()
    pageW[0] = 1; pageH[0] = 1
  for page in 0 ..< pages.len:
    pages[page] = newSeq[uint8](pageW[page] * pageH[page] * 4)
  for item in items:
    let info = data.frames[item.frame]
    let src = data.framePixels[item.frame]
    let sw = info.sourceWidth
    for y in 0 ..< item.h:
      let srcOff = ((item.y + y) * sw + item.x) * 4
      let dstOff = ((info.rect.y.int + y) * pageW[info.page] +
                    info.rect.x.int) * 4
      copyMem(addr pages[info.page][dstOff],
              unsafeAddr src[srcOff], item.w * 4)
  data.pageImages = @[]
  for page in 0 ..< pages.len:
    data.pageImages.add rgba8ToImage(pages[page],
                                     pageW[page], pageH[page])

proc ensureUploaded(data: AsepriteData) =
  if data == nil or data.pagesUploaded: return
  if not IsWindowReady(): return
  data.pages = @[]
  for image in data.pageImages:
    var tex = LoadTextureFromImage(image)
    SetTextureFilter(tex, TEXTURE_FILTER_POINT)
    data.pages.add tex
  data.pagesUploaded = true

proc finishLoad(data: AsepriteData): Aseprite =
  buildAtlas(data)
  ensureUploaded(data)
  Aseprite(internalData: data)

# ---------------------------------------------------- JSON packed

proc jsonInt(node: JsonNode, key: string, fallback = 0): int =
  if node != nil and node.kind == JObject and key in node and
     node[key].kind == JInt:
    node[key].getInt(fallback)
  else: fallback

proc jsonArray(node: JsonNode, key: string): seq[JsonNode] =
  ## Missing section = empty; present but not an array is
  ## malformed (iterating it would raise a Defect).
  if node == nil or node.kind != JObject or key notin node:
    return @[]
  if node[key].kind != JArray:
    fail("packed JSON " & key & " is not an array")
  for item in node[key]: result.add item

proc jsonColor(text: string): tuple[color: Color, ok: bool] =
  if text.len in [7, 9] and text[0] == '#':
    try:
      result.color = Color(
        r: parseHexInt(text[1 .. 2]).uint8,
        g: parseHexInt(text[3 .. 4]).uint8,
        b: parseHexInt(text[5 .. 6]).uint8,
        a: if text.len == 9: parseHexInt(text[7 .. 8]).uint8
           else: 255)
      result.ok = true
    except ValueError:
      discard

proc jsonUserData(node: JsonNode): AsepriteUserData =
  result.text = node{"data"}.getStr("")
  let (color, ok) = jsonColor(node{"color"}.getStr(""))
  if ok:
    result.color = color
    result.hasColor = true

proc parseJsonPacked(jsonText: string,
                     sheet: Image): AsepriteData =
  if jsonText.len > 67108864:
    fail("packed JSON too large")
  var depth = 0
  for c in jsonText:
    if c in {'[', '{'}:
      inc depth
      if depth > 512: fail("packed JSON nested too deep")
    elif c in {']', '}'}:
      dec depth
  let text = if jsonText.startsWith("\xEF\xBB\xBF"):
               jsonText[3 .. ^1] else: jsonText
  let root = parseJson(text)
  if root.kind != JObject:
    fail("packed JSON root is not an object")
  result = AsepriteData(colorDepth: 32, pixelWidth: 1,
                        pixelHeight: 1)
  let framesNode = root{"frames"}
  if framesNode == nil:
    fail("packed JSON has no frames")
  type Entry = tuple[name: string, node: JsonNode]
  var entries: seq[Entry]
  if framesNode.kind == JObject:
    var names: seq[string]
    for name in framesNode.keys: names.add name
    # Aseprite writes hash keys in export order; preserve it.
    # Only reorder when the trailing number of every name
    # forms an exact permutation of 0..<n or 1..n (the
    # default "{title} {frame}" naming), which makes the
    # numeric order unambiguous even if a tool shuffled keys.
    proc trailingNumber(name: string): int =
      var i = name.len - 1
      while i >= 0 and not name[i].isDigit: dec i
      if i < 0: return -1
      var j = i
      while j >= 0 and name[j].isDigit: dec j
      if i - j > 9: return -1
      parseInt(name[j + 1 .. i])
    var numbers: seq[int]
    var seen = newSeq[bool](names.len + 1)
    var permutation = names.len > 0
    for name in names:
      let n = trailingNumber(name)
      numbers.add n
      if n < 0 or n > names.len or seen[n]:
        permutation = false
      else:
        seen[n] = true
    if permutation and
       not (seen[0] xor seen[names.len]):
      permutation = false
    if permutation:
      var order: seq[int]
      for i in 0 ..< names.len: order.add i
      order.sort(proc(a, b: int): int = cmp(numbers[a],
                                            numbers[b]))
      var sorted: seq[string]
      for i in order: sorted.add names[i]
      names = sorted
    for name in names:
      entries.add (name, framesNode[name])
  elif framesNode.kind == JArray:
    for node in framesNode:
      entries.add (node{"filename"}.getStr(""), node)
  else:
    fail("packed JSON frames is not an object or array")
  if entries.len == 0: fail("packed JSON has no frames")
  if entries.len > 100000: fail("packed JSON frame count")
  if sheet.width <= 0 or sheet.height <= 0 or
     sheet.width * sheet.height > 268435456:
    fail("packed sheet size out of range")
  let sheetPixels = imageToRgba8(sheet)
  if sheetPixels.len != sheet.width * sheet.height * 4:
    fail("packed sheet image is not readable RGBA")
  for (name, node) in entries:
    if node.kind != JObject:
      fail("packed JSON frame entry is not an object")
    let frame = node{"frame"}
    let source = node{"spriteSourceSize"}
    let sourceSize = node{"sourceSize"}
    let fx = jsonInt(frame, "x"); let fy = jsonInt(frame, "y")
    let fw = jsonInt(frame, "w"); let fh = jsonInt(frame, "h")
    let rotated = node{"rotated"}.getBool(false)
    let sw = jsonInt(sourceSize, "w", fw)
    let sh = jsonInt(sourceSize, "h", fh)
    if frame == nil or fw <= 0 or fh <= 0 or sw <= 0 or
       sh <= 0 or sw * sh > 268435456 or
       fx < 0 or fy < 0 or
       fx + (if rotated: fh else: fw) > sheet.width or
       fy + (if rotated: fw else: fh) > sheet.height:
      fail("packed JSON frame rect out of range: " & name)
    if jsonInt(node, "duration", 100) < 0:
      fail("packed JSON negative duration")
    if result.width == 0:
      result.width = sw; result.height = sh
    elif sw != result.width or sh != result.height:
      fail("packed JSON frames have varying sourceSize")
    var pixels = newSeq[uint8](sw * sh * 4)
    let ox = jsonInt(source, "x"); let oy = jsonInt(source, "y")
    if ox < 0 or oy < 0 or ox + fw > sw or oy + fh > sh:
      fail("packed JSON trim rect out of range: " & name)
    # Un-rotate and un-trim back into a full sprite frame so
    # the rest of the module sees one uniform model.
    let storedW = if rotated: fh else: fw
    for y in 0 ..< fh:
      for x in 0 ..< fw:
        let sx = if rotated: storedW - 1 - y else: x
        let sy = if rotated: x else: y
        let gx = fx + sx; let gy = fy + sy
        if gx < 0 or gy < 0 or gx >= sheet.width or
           gy >= sheet.height: continue
        let dx = ox + x; let dy = oy + y
        if dx < 0 or dy < 0 or dx >= sw or dy >= sh: continue
        copyMem(addr pixels[(dy * sw + dx) * 4],
                unsafeAddr sheetPixels[(gy * sheet.width + gx) * 4],
                4)
    result.framePixels.add pixels
    result.frames.add AsepriteFrameInfo(
      duration: max(jsonInt(node, "duration", 100), 1),
      sourceWidth: sw, sourceHeight: sh)
  let meta = root{"meta"}
  if meta != nil and meta.kind == JObject:
    let metaSize = meta{"size"}
    if metaSize != nil and
       (jsonInt(metaSize, "w") != sheet.width or
        jsonInt(metaSize, "h") != sheet.height):
      fail("packed JSON meta size does not match the sheet")
    for tagNode in jsonArray(meta, "frameTags"):
      if tagNode.kind != JObject:
        fail("packed JSON tag is not an object")
      var repeat = 0
      let repeatNode = tagNode{"repeat"}
      if repeatNode != nil:
        # Aseprite exports repeat as a string, only when > 0.
        if repeatNode.kind == JString:
          try: repeat = parseInt(repeatNode.getStr())
          except ValueError:
            fail("packed JSON tag repeat is not a number")
        else:
          repeat = repeatNode.getInt(0)
        if repeat < 0 or repeat > 100000:
          fail("packed JSON tag repeat out of range")
      var tag = AsepriteTag(
        name: tagNode{"name"}.getStr(""),
        fromFrame: jsonInt(tagNode, "from"),
        toFrame: jsonInt(tagNode, "to"),
        repeat: repeat,
        color: Color(a: 255),
        userData: jsonUserData(tagNode))
      case tagNode{"direction"}.getStr("forward")
      of "reverse": tag.direction = adReverse
      of "pingpong": tag.direction = adPingPong
      of "pingpong_reverse": tag.direction = adPingPongReverse
      else: tag.direction = adForward
      if tag.userData.hasColor:
        tag.color = tag.userData.color
      result.tags.add tag
    for tag in result.tags:
      if tag.fromFrame < 0 or tag.toFrame < tag.fromFrame or
         tag.toFrame >= result.frames.len or tag.repeat < 0:
        fail("packed JSON tag range out of range: " & tag.name)
    for layerNode in jsonArray(meta, "layers"):
      if layerNode.kind != JObject:
        fail("packed JSON layer is not an object")
      # A group entry carries only a name (no opacity or
      # blendMode); leaf layers carry both.
      let isGroup = "opacity" notin layerNode and
                    "blendMode" notin layerNode
      var layer = AsepriteLayer(
        name: layerNode{"name"}.getStr(""),
        kind: if isGroup: alkGroup else: alkImage,
        parent: -1, visible: true,
        opacity: clamp(jsonInt(layerNode, "opacity", 255),
                       0, 255).float32 / 255,
        tilesetIndex: -1,
        userData: jsonUserData(layerNode))
      let blendName = layerNode{"blendMode"}.getStr("normal")
      for mode in AsepriteBlendMode:
        if ($mode).toLowerAscii()[2 .. ^1] ==
           blendName.toLowerAscii().replace("_", ""):
          layer.blendMode = mode
      let groupName = layerNode{"group"}.getStr("")
      if groupName.len > 0:
        var parent = -1
        for i, existing in result.layers:
          if existing.name == groupName and
             existing.kind == alkGroup:
            parent = i; break
        if parent < 0:
          result.layers.add AsepriteLayer(name: groupName,
            kind: alkGroup, parent: -1, visible: true,
            opacity: 1, tilesetIndex: -1)
          parent = result.layers.len - 1
        layer.parent = parent
        layer.childLevel = 1
      result.layers.add layer
    for sliceNode in jsonArray(meta, "slices"):
      if sliceNode.kind != JObject:
        fail("packed JSON slice is not an object")
      let name = sliceNode{"name"}.getStr("")
      for key in jsonArray(sliceNode, "keys"):
        if key.kind != JObject or
           jsonInt(key, "frame") < 0 or
           jsonInt(key, "frame") >= result.frames.len:
          fail("packed JSON slice key out of range")
        var slice = AsepriteSlice(name: name,
          frame: jsonInt(key, "frame"))
        let bounds = key{"bounds"}
        let sliceData = sliceNode{"data"}.getStr("")
        if sliceData.len > 0:
          slice.userData.text = sliceData
        let sliceColor = sliceNode{"color"}.getStr("")
        if sliceColor.len == 9 and sliceColor[0] == '#':
          try:
            slice.userData.color = Color(
              r: parseHexInt(sliceColor[1 .. 2]).uint8,
              g: parseHexInt(sliceColor[3 .. 4]).uint8,
              b: parseHexInt(sliceColor[5 .. 6]).uint8,
              a: parseHexInt(sliceColor[7 .. 8]).uint8)
            slice.userData.hasColor = true
          except ValueError:
            discard
        slice.bounds = rect(jsonInt(bounds, "x").float32,
          jsonInt(bounds, "y").float32,
          jsonInt(bounds, "w").float32,
          jsonInt(bounds, "h").float32)
        let center = key{"center"}
        if center != nil:
          slice.center = rect(jsonInt(center, "x").float32,
            jsonInt(center, "y").float32,
            jsonInt(center, "w").float32,
            jsonInt(center, "h").float32)
        let pivot = key{"pivot"}
        if pivot != nil:
          slice.pivot = vec2(jsonInt(pivot, "x").float32,
                             jsonInt(pivot, "y").float32)
          slice.hasPivot = true
        result.slices.add slice

# --------------------------------------------------------- loading

proc LoadAsepriteFromMemory*(data: openArray[uint8]): Aseprite =
  ## Load a binary `.aseprite` sprite from memory. Invalid
  ## data returns an invalid sprite and logs the reason.
  try:
    result = finishLoad(parseBinary(@data))
  except CatchableError as e:
    TraceLog(LOG_WARNING, "ASEPRITE: Failed to load sprite: %s",
             e.msg)
    result = Aseprite()

proc LoadAsepriteFromMemory*(jsonText: string,
                             texture: Texture2D): Aseprite =
  ## Load a packed JSON spritesheet with an already loaded
  ## texture. The texture pixels are read back through an
  ## image, so prefer the file overload when possible.
  TraceLog(LOG_WARNING,
    "ASEPRITE: LoadAsepriteFromMemory(json, texture) cannot " &
    "read GPU pixels back; use LoadAseprite(json, png)")
  Aseprite()

proc LoadAsepriteFromMemory*(jsonText: string,
                             sheet: Image): Aseprite =
  ## Load a packed JSON spritesheet from JSON text and the
  ## sheet image.
  try:
    result = finishLoad(parseJsonPacked(jsonText, sheet))
  except CatchableError as e:
    TraceLog(LOG_WARNING, "ASEPRITE: Failed to load sprite: %s",
             e.msg)
    result = Aseprite()

proc LoadAseprite*(jsonFileName, textureFileName: string):
    Aseprite =
  ## Load a packed export: Aseprite JSON plus its PNG sheet.
  let jsonText = LoadFileText(jsonFileName)
  var sheet = LoadImage(textureFileName)
  if jsonText.len == 0 or not IsImageValid(sheet):
    TraceLog(LOG_WARNING,
      "ASEPRITE: Failed to load packed sprite: %s + %s",
      jsonFileName, textureFileName)
    UnloadImage(sheet)
    return Aseprite()
  result = LoadAsepriteFromMemory(jsonText, sheet)
  UnloadImage(sheet)

proc LoadAseprite*(fileName: string): Aseprite =
  ## Load a sprite from one file: a binary `.aseprite`, or
  ## a packed `.json` whose PNG sits next to it (the `image`
  ## named in the JSON metadata, else the same base name).
  if fileName.toLowerAscii().endsWith(".json"):
    var imageName = ""
    try:
      let root = parseJson(LoadFileText(fileName))
      imageName = root{"meta"}{"image"}.getStr("")
    except CatchableError:
      discard
    let dir = fileName.parentDir()
    imageName = imageName.replace('\\', '/')
    if imageName.len > 0 and not imageName.isAbsolute and
       ".." notin imageName.split('/'):
      return LoadAseprite(fileName, dir / imageName)
    return LoadAseprite(fileName,
                        fileName.changeFileExt("png"))
  let data = LoadFileData(fileName)
  if data.len == 0:
    TraceLog(LOG_WARNING, "ASEPRITE: Failed to open file: %s",
             fileName)
    return Aseprite()
  LoadAsepriteFromMemory(data)

proc UnloadAseprite*(aseprite: var Aseprite) =
  ## Unload a sprite and zero the handle. Safe to call
  ## twice, and on an invalid sprite.
  if aseprite.internalData != nil:
    for tex in aseprite.internalData.pages:
      UnloadTexture(tex)
    for _, tex in aseprite.internalData.sliceTextures:
      UnloadTexture(tex)
    aseprite.internalData = nil

# --------------------------------------------------------- getters

proc GetAsepriteWidth*(aseprite: Aseprite): int =
  ## Sprite width in pixels
  if aseprite.internalData == nil: 0
  else: aseprite.internalData.width
proc GetAsepriteHeight*(aseprite: Aseprite): int =
  ## Sprite height in pixels
  if aseprite.internalData == nil: 0
  else: aseprite.internalData.height
proc GetAsepriteFrameCount*(aseprite: Aseprite): int =
  ## Number of frames in the sprite
  if aseprite.internalData == nil: 0
  else: aseprite.internalData.frames.len
proc GetAsepriteFrameDuration*(aseprite: Aseprite,
                               frame: int): int =
  ## Frame duration in milliseconds
  if aseprite.internalData == nil or
     frame notin 0 ..< aseprite.internalData.frames.len: 0
  else: aseprite.internalData.frames[frame].duration
proc GetAsepriteFrameInfo*(aseprite: Aseprite,
                           frame: int): AsepriteFrameInfo =
  ## Atlas placement, trim offset and duration of a frame
  if aseprite.internalData == nil or
     frame notin 0 ..< aseprite.internalData.frames.len:
    AsepriteFrameInfo()
  else: aseprite.internalData.frames[frame]
proc GetAsepritePageCount*(aseprite: Aseprite): int =
  ## Number of atlas pages
  if aseprite.internalData == nil: 0
  else: aseprite.internalData.pageImages.len
proc GetAsepriteTexture*(aseprite: Aseprite,
                         page: int = 0): Texture2D =
  ## Atlas page texture (uploads on first use)
  if aseprite.internalData == nil: return Texture2D()
  ensureUploaded(aseprite.internalData)
  if page in 0 ..< aseprite.internalData.pages.len:
    aseprite.internalData.pages[page]
  else: Texture2D()
proc GetAsepriteTagCount*(aseprite: Aseprite): int =
  ## Number of animation tags
  if aseprite.internalData == nil: 0
  else: aseprite.internalData.tags.len
proc GetAsepriteTagByIndex*(aseprite: Aseprite,
                            index: int): AsepriteTag =
  ## Tag by index, empty tag when out of range
  if aseprite.internalData == nil or
     index notin 0 ..< aseprite.internalData.tags.len:
    AsepriteTag()
  else: aseprite.internalData.tags[index]
proc GetAsepriteTag*(aseprite: Aseprite,
                     name: string): AsepriteTag =
  ## Tag by name, empty tag when not found
  if aseprite.internalData != nil:
    for tag in aseprite.internalData.tags:
      if tag.name == name: return tag
  AsepriteTag()
proc HasAsepriteTag*(aseprite: Aseprite, name: string): bool =
  ## Check whether a tag exists
  if aseprite.internalData != nil:
    for tag in aseprite.internalData.tags:
      if tag.name == name: return true
  false
proc GetAsepriteTagDuration*(tag: AsepriteTag,
                             aseprite: Aseprite): float32 =
  ## Duration of the tag's repeats in seconds; repeat 0
  ## (forever) reports one full cycle.
  if aseprite.internalData == nil: return 0
  var ms = 0
  # tagSequence is defined with the animation code below;
  # recompute the same order here through frame ranges.
  let lo = min(tag.fromFrame, tag.toFrame)
  let hi = max(tag.fromFrame, tag.toFrame)
  let legs = if tag.repeat == 0: 1 else: tag.repeat
  case tag.direction
  of adForward, adReverse:
    for _ in 0 ..< legs:
      for frame in lo .. hi:
        ms += GetAsepriteFrameDuration(aseprite, frame)
  of adPingPong, adPingPongReverse:
    if tag.repeat == 0:
      for frame in lo .. hi:
        ms += GetAsepriteFrameDuration(aseprite, frame)
      for frame in lo + 1 ..< hi:
        ms += GetAsepriteFrameDuration(aseprite, frame)
    else:
      for leg in 0 ..< legs:
        for frame in lo .. hi:
          ms += GetAsepriteFrameDuration(aseprite, frame)
        if leg > 0:
          ms -= GetAsepriteFrameDuration(aseprite,
            if (tag.direction == adPingPong) xor
               (leg mod 2 == 1): lo else: hi)
  ms.float32 / 1000
proc GetAsepriteLayerCount*(aseprite: Aseprite): int =
  ## Number of layers, groups included
  if aseprite.internalData == nil: 0
  else: aseprite.internalData.layers.len
proc GetAsepriteLayer*(aseprite: Aseprite,
                       index: int): AsepriteLayer =
  ## Layer by index
  if aseprite.internalData == nil or
     index notin 0 ..< aseprite.internalData.layers.len:
    AsepriteLayer(parent: -1, tilesetIndex: -1)
  else: aseprite.internalData.layers[index]
proc GetAsepritePalette*(aseprite: Aseprite): seq[Color] =
  ## Final palette (indexed sprites)
  if aseprite.internalData == nil: @[]
  else: aseprite.internalData.palette
proc GetAsepriteSliceCount*(aseprite: Aseprite): int =
  ## Number of slice keys
  if aseprite.internalData == nil: 0
  else: aseprite.internalData.slices.len
proc GetAsepriteSlice*(aseprite: Aseprite, name: string,
                       frame: int = 0): AsepriteSlice =
  ## Slice key active at a frame (latest key at or before
  ## it), empty slice when not found
  if aseprite.internalData != nil:
    var best = -1
    for i, slice in aseprite.internalData.slices:
      if slice.name == name and slice.frame <= frame and
         (best < 0 or
          slice.frame >= aseprite.internalData.slices[best].frame):
        best = i
    if best >= 0:
      return aseprite.internalData.slices[best]
  AsepriteSlice()
proc GetAsepriteUserData*(aseprite: Aseprite): AsepriteUserData =
  ## Sprite-level user data
  if aseprite.internalData == nil: AsepriteUserData()
  else: aseprite.internalData.userData
proc GetAsepriteTilesetCount*(aseprite: Aseprite): int =
  ## Number of tilesets
  if aseprite.internalData == nil: 0
  else: aseprite.internalData.tilesets.len
proc GetAsepriteTileset*(aseprite: Aseprite,
                         index: int): AsepriteTileset =
  ## Tileset by index
  if aseprite.internalData == nil or
     index notin 0 ..< aseprite.internalData.tilesets.len:
    AsepriteTileset()
  else: aseprite.internalData.tilesets[index]
proc GetAsepriteColorDepth*(aseprite: Aseprite): int =
  ## 32 RGBA, 16 grayscale, 8 indexed (packed JSON: 32)
  if aseprite.internalData == nil: 0
  else: aseprite.internalData.colorDepth
proc GetAsepritePixelRatio*(aseprite: Aseprite):
    tuple[width, height: int] =
  ## Pixel aspect ratio from the header
  if aseprite.internalData == nil: (1, 1)
  else: (aseprite.internalData.pixelWidth,
         aseprite.internalData.pixelHeight)
proc GetAsepriteGrid*(aseprite: Aseprite): Rectangle =
  ## Grid rectangle from the header (x, y, width, height)
  if aseprite.internalData == nil: Rectangle()
  else: rect(aseprite.internalData.gridX.float32,
             aseprite.internalData.gridY.float32,
             aseprite.internalData.gridWidth.float32,
             aseprite.internalData.gridHeight.float32)
proc GetAsepriteColorProfile*(aseprite: Aseprite):
    tuple[kind: int, gamma: float32, iccProfile: seq[uint8]] =
  ## Color profile chunk: kind 0 none, 1 sRGB, 2 ICC.
  ## Parsed and exposed; not applied to composition.
  if aseprite.internalData == nil: (0, 0.0'f32, @[])
  else: (aseprite.internalData.colorProfileType,
         aseprite.internalData.colorProfileGamma,
         aseprite.internalData.iccProfile)
proc GetAsepritePaletteNames*(aseprite: Aseprite): seq[string] =
  ## Palette entry names (empty string when unnamed)
  if aseprite.internalData == nil: @[]
  else: aseprite.internalData.paletteNames
proc GetAsepriteExternalFiles*(aseprite: Aseprite):
    seq[AsepriteExternalFile] =
  ## External file table (id, kind, name)
  if aseprite.internalData == nil: @[]
  else: aseprite.internalData.externalFiles
proc GetAsepriteColorProfileFlags*(aseprite: Aseprite): int =
  ## Color profile flags (1 = fixed gamma present)
  if aseprite.internalData == nil: 0
  else: aseprite.internalData.colorProfileFlags
proc GetAsepriteFrameImage*(aseprite: Aseprite,
                            frame: int): Image =
  ## Composed RGBA8 image of one frame (CPU copy)
  if aseprite.internalData == nil or
     frame notin 0 ..< aseprite.internalData.frames.len:
    return Image()
  let info = aseprite.internalData.frames[frame]
  rgba8ToImage(aseprite.internalData.framePixels[frame],
               info.sourceWidth, info.sourceHeight)

# --------------------------------------------------------- drawing

proc DrawAsepritePro*(aseprite: Aseprite, frame: int,
                      dest: Rectangle, origin: Vector2,
                      rotation: float32, tint: Color,
                      flipX: bool = false,
                      flipY: bool = false) =
  ## Draw a frame into a destination rectangle (the full
  ## sprite rectangle; trimming is accounted for), with
  ## rotation around `origin` and optional flipping.
  if not IsAsepriteValid(aseprite): return
  let data = aseprite.internalData
  if frame notin 0 ..< data.frames.len: return
  let info = data.frames[frame]
  if info.rect.width <= 0 or info.rect.height <= 0: return
  block:
    # Gate on the full destination quad before any upload:
    # trimming only shrinks it, so this is conservative.
    let ga = rotation * PI.float32 / 180
    let gca = cos(ga); let gsa = sin(ga)
    proc grot(p: Vector2): Vector2 =
      let dx = p.x - origin.x
      let dy = p.y - origin.y
      vec2(dest.x + gca * dx - gsa * dy,
           dest.y + gsa * dx + gca * dy)
    if not begin2DCullingGateCorners(
        [grot(vec2(0, 0)), grot(vec2(dest.width, 0)),
         grot(vec2(dest.width, dest.height)),
         grot(vec2(0, dest.height))]): return
  defer: end2DCullingGate()
  ensureUploaded(data)
  if info.page notin 0 ..< data.pages.len: return
  let scaleX = dest.width / info.sourceWidth.float32
  let scaleY = dest.height / info.sourceHeight.float32
  var offX = info.offset.x * scaleX
  var offY = info.offset.y * scaleY
  if flipX:
    offX = dest.width - offX - info.rect.width * scaleX
  if flipY:
    offY = dest.height - offY - info.rect.height * scaleY
  var source = info.rect
  if flipX: source.width = -source.width
  if flipY: source.height = -source.height
  # Rotate the trim offset around the origin together with
  # the quad: express it through the origin parameter.
  let a = rotation * PI.float32 / 180
  let ca = cos(a); let sa = sin(a)
  let localOrigin = vec2(
    origin.x - (ca * offX - sa * offY),
    origin.y - (sa * offX + ca * offY))
  DrawTexturePro(data.pages[info.page], source,
    rect(dest.x, dest.y, info.rect.width * scaleX,
         info.rect.height * scaleY),
    localOrigin, rotation, tint)

proc DrawAseprite*(aseprite: Aseprite, frame: int,
                   position: Vector2, tint: Color = WHITE) =
  ## Draw a frame at a position, natural size
  if not IsAsepriteValid(aseprite): return
  let info = GetAsepriteFrameInfo(aseprite, frame)
  DrawAsepritePro(aseprite, frame,
    rect(position.x, position.y,
         info.sourceWidth.float32, info.sourceHeight.float32),
    vec2(0, 0), 0, tint)

proc DrawAsepriteEx*(aseprite: Aseprite, frame: int,
                     position: Vector2, rotation, scale: float32,
                     tint: Color = WHITE) =
  ## Draw a frame scaled and rotated
  if not IsAsepriteValid(aseprite): return
  let info = GetAsepriteFrameInfo(aseprite, frame)
  DrawAsepritePro(aseprite, frame,
    rect(position.x, position.y,
         info.sourceWidth.float32 * scale,
         info.sourceHeight.float32 * scale),
    vec2(0, 0), rotation, tint)

proc DrawAsepriteSlice*(aseprite: Aseprite,
                        slice: AsepriteSlice,
                        dest: Rectangle,
                        tint: Color = WHITE) =
  ## Draw a slice stretched into `dest`; with a 9-patch
  ## center the borders keep their size.
  if not IsAsepriteValid(aseprite): return
  let data = aseprite.internalData
  if slice.bounds.width <= 0 or slice.bounds.height <= 0: return
  if not begin2DCullingGate(dest): return
  defer: end2DCullingGate()
  let key = slice.name & "@" & $slice.frame
  if key notin data.sliceTextures:
    if not IsWindowReady(): return
    let frame = clamp(slice.frame, 0, data.frames.len - 1)
    let info = data.frames[frame]
    let bx = clamp(slice.bounds.x.int, 0, info.sourceWidth)
    let by = clamp(slice.bounds.y.int, 0, info.sourceHeight)
    let bw = clamp(slice.bounds.width.int, 0,
                   info.sourceWidth - bx)
    let bh = clamp(slice.bounds.height.int, 0,
                   info.sourceHeight - by)
    if bw <= 0 or bh <= 0: return
    var pixels = newSeq[uint8](bw * bh * 4)
    for y in 0 ..< bh:
      let srcOff = ((by + y) * info.sourceWidth + bx) * 4
      copyMem(addr pixels[y * bw * 4],
        unsafeAddr data.framePixels[frame][srcOff], bw * 4)
    var tex = LoadTextureFromImage(rgba8ToImage(pixels, bw, bh))
    SetTextureFilter(tex, TEXTURE_FILTER_POINT)
    data.sliceTextures[key] = tex
  let tex = data.sliceTextures[key]
  if slice.center.width > 0 and slice.center.height > 0:
    let info = NPatchInfo(
      source: rect(0, 0, tex.width.float32, tex.height.float32),
      left: slice.center.x.int,
      top: slice.center.y.int,
      right: tex.width - slice.center.x.int -
             slice.center.width.int,
      bottom: tex.height - slice.center.y.int -
              slice.center.height.int,
      layout: NPATCH_NINE_PATCH.ord)
    DrawTextureNPatch(tex, info, dest, vec2(0, 0), 0, tint)
  else:
    DrawTexturePro(tex,
      rect(0, 0, tex.width.float32, tex.height.float32),
      dest, vec2(0, 0), 0, tint)

# ------------------------------------------------------- animation

proc tagSequence(tag: AsepriteTag, repeats: int): seq[int] =
  ## Frame order for a whole play of a tag. Spec repeat
  ## semantics: for ping-pong, repeat 1 plays one direction,
  ## repeat 2 plays there and back, and so on. `repeats` 0
  ## means forever, returned as one seamless cycle.
  let lo = min(tag.fromFrame, tag.toFrame)
  let hi = max(tag.fromFrame, tag.toFrame)
  proc traversal(forward: bool): seq[int] =
    if forward:
      for f in lo .. hi: result.add f
    else:
      for f in countdown(hi, lo): result.add f
  case tag.direction
  of adForward, adReverse:
    let one = traversal(tag.direction == adForward)
    if repeats == 0:
      result = one
    else:
      for _ in 0 ..< repeats: result.add one
  of adPingPong, adPingPongReverse:
    let firstForward = tag.direction == adPingPong
    if repeats == 0:
      result = traversal(firstForward)
      let back = traversal(not firstForward)
      for i in 1 ..< back.len - 1: result.add back[i]
      if lo == hi: result = @[lo]
    else:
      for r in 0 ..< repeats:
        let leg = traversal(firstForward xor (r mod 2 == 1))
        if r == 0:
          result.add leg
        else:
          # Endpoint shared with the previous leg shows once.
          for i in 1 ..< leg.len: result.add leg[i]

proc effectiveRepeats(anim: AsepriteAnimation): int =
  if anim.loop >= 0: anim.loop else: anim.tag.repeat

proc restartAnimation(anim: var AsepriteAnimation) =
  let repeats = effectiveRepeats(anim)
  let sequence = tagSequence(anim.tag, repeats)
  anim.internalStep = 0
  anim.timer = 0
  anim.finished = false
  anim.internalRepeatsLeft = if repeats == 0: -1 else: 1
  if sequence.len > 0:
    anim.frame = sequence[0]

proc NewAsepriteAnimation*(aseprite: Aseprite,
                           tagName: string = ""):
    AsepriteAnimation =
  ## New playback state for a tag; empty name animates the
  ## whole sprite. Unknown tags fall back to the whole
  ## sprite and log.
  result = AsepriteAnimation(sprite: aseprite, speed: 1,
                             loop: -1)
  if tagName.len > 0 and HasAsepriteTag(aseprite, tagName):
    result.tag = GetAsepriteTag(aseprite, tagName)
  else:
    if tagName.len > 0:
      TraceLog(LOG_WARNING,
        "ASEPRITE: Tag not found, animating whole sprite: %s",
        tagName)
    result.tag = AsepriteTag(
      fromFrame: 0,
      toFrame: max(GetAsepriteFrameCount(aseprite) - 1, 0))
  restartAnimation(result)

proc PlayAsepriteAnimation*(anim: var AsepriteAnimation,
                            tagName: string,
                            restart: bool = true) =
  ## Switch the animation to another tag
  if HasAsepriteTag(anim.sprite, tagName):
    anim.tag = GetAsepriteTag(anim.sprite, tagName)
  else:
    TraceLog(LOG_WARNING, "ASEPRITE: Tag not found: %s", tagName)
    return
  if restart or anim.finished:
    restartAnimation(anim)

proc UpdateAsepriteAnimation*(anim: var AsepriteAnimation,
                              dt: float32) =
  ## Advance playback by `dt` seconds, catching up across
  ## as many frames as needed and honouring the tag repeat
  ## count. Deterministic: same dt sequence, same frames.
  if anim.paused or anim.finished: return
  if not IsAsepriteValid(anim.sprite): return
  let sequence = tagSequence(anim.tag,
                             effectiveRepeats(anim))
  if sequence.len == 0: return
  anim.timer += dt * anim.speed
  var guard = 0
  while true:
    let duration = max(
      GetAsepriteFrameDuration(anim.sprite, anim.frame), 1)
      .float32 / 1000
    if anim.timer < duration: break
    anim.timer -= duration
    inc guard
    if guard > 100000:
      anim.timer = 0
      break
    inc anim.internalStep
    if anim.internalStep >= sequence.len:
      if anim.internalRepeatsLeft > 0:
        dec anim.internalRepeatsLeft
      if anim.internalRepeatsLeft == 0:
        anim.internalStep = sequence.len - 1
        anim.frame = sequence[^1]
        anim.finished = true
        anim.timer = 0
        break
      anim.internalStep = 0
    anim.frame = sequence[anim.internalStep]

proc UpdateAsepriteAnimation*(anim: var AsepriteAnimation) =
  ## Advance playback by the frame time
  UpdateAsepriteAnimation(anim, GetFrameTime())

proc IsAsepriteAnimationFinished*(anim: AsepriteAnimation): bool =
  ## Check whether a finite animation played its repeats
  anim.finished

proc SetAsepriteAnimationFrame*(anim: var AsepriteAnimation,
                                frame: int) =
  ## Jump to an absolute frame inside the tag
  let sequence = tagSequence(anim.tag, effectiveRepeats(anim))
  for i, f in sequence:
    if f == frame:
      anim.internalStep = i
      anim.frame = frame
      anim.timer = 0
      anim.finished = false
      return

proc GetAsepriteAnimationFrame*(anim: AsepriteAnimation): int =
  ## Current absolute frame
  anim.frame

proc DrawAsepriteAnimationPro*(anim: AsepriteAnimation,
                               dest: Rectangle,
                               origin: Vector2,
                               rotation: float32,
                               tint: Color,
                               flipX: bool = false,
                               flipY: bool = false) =
  ## Draw the current animation frame into `dest`
  DrawAsepritePro(anim.sprite, anim.frame, dest, origin,
                  rotation, tint,
                  flipX xor anim.flipX, flipY xor anim.flipY)

proc DrawAsepriteAnimation*(anim: AsepriteAnimation,
                            position: Vector2,
                            tint: Color = WHITE) =
  ## Draw the current animation frame at a position
  if not IsAsepriteValid(anim.sprite): return
  let info = GetAsepriteFrameInfo(anim.sprite, anim.frame)
  DrawAsepriteAnimationPro(anim,
    rect(position.x, position.y,
         info.sourceWidth.float32, info.sourceHeight.float32),
    vec2(0, 0), 0, tint)

proc DrawAsepriteAnimationEx*(anim: AsepriteAnimation,
                              position: Vector2,
                              rotation, scale: float32,
                              tint: Color = WHITE) =
  ## Draw the current animation frame scaled and rotated
  if not IsAsepriteValid(anim.sprite): return
  let info = GetAsepriteFrameInfo(anim.sprite, anim.frame)
  DrawAsepriteAnimationPro(anim,
    rect(position.x, position.y,
         info.sourceWidth.float32 * scale,
         info.sourceHeight.float32 * scale),
    vec2(0, 0), rotation, tint)
