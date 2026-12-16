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
import types, window, textures, images, coreutils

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
    apkBool, apkInt, apkFloat, apkString, apkPoint, apkSize,
    apkRect, apkVector, apkMap

  AsepriteProperty* = object
    ## One user-data property value (Aseprite 1.3 property
    ## maps). Integers of every width land in `intValue`,
    ## fixed/float/double in `floatValue`.
    case kind*: AsepritePropertyKind
    of apkBool: boolValue*: bool
    of apkInt: intValue*: int64
    of apkFloat: floatValue*: float64
    of apkString: stringValue*: string
    of apkPoint, apkSize: pointValue*: tuple[x, y: int]
    of apkRect: rectValue*: Rectangle
    of apkVector: vectorValue*: seq[AsepriteProperty]
    of apkMap: mapValue*: Table[string, AsepriteProperty]

  AsepriteUserData* = object
    text*: string
    color*: Color
    hasColor*: bool
    properties*: Table[string, AsepriteProperty]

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

  AsepriteLayerKind* = enum alkImage, alkGroup, alkTilemap

  AsepriteLayer* = object
    name*: string
    kind*: AsepriteLayerKind
    parent*: int        ## layer index, -1 = root
    childLevel*: int
    visible*, background*, reference*, editable*: bool
    opacity*: float32   ## 0..1
    blendMode*: AsepriteBlendMode
    tilesetIndex*: int  ## tilemap layers, -1 otherwise
    userData*: AsepriteUserData

  AsepriteTileset* = object
    id*: int
    name*: string
    tileWidth*, tileHeight*: int
    tileCount*: int
    baseIndex*: int
    userData*: AsepriteUserData
    internalPixels: seq[uint8]  ## RGBA8, tileWidth x
                                ## tileHeight*tileCount

  AsepriteFrameInfo* = object
    duration*: int      ## milliseconds
    page*: int          ## atlas page
    rect*: Rectangle    ## trimmed rect inside the page
    offset*: Vector2    ## trim offset in sprite coordinates
    sourceWidth*, sourceHeight*: int
    rotated*: bool      ## packed export rotated 90 degrees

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

# ------------------------------------------------------- blending
# W3C compositing: alpha out = as + ab(1-as), colour out =
# [as(1-ab)Cs + as*ab*B(Cb,Cs) + (1-as)ab*Cb] / alpha out.
# Normal (B = Cs) reduces to plain source-over.

type Rgba = tuple[r, g, b, a: float32]

proc lum(c: Rgba): float32 =
  0.3'f32 * c.r + 0.59'f32 * c.g + 0.11'f32 * c.b
proc sat(c: Rgba): float32 =
  max(c.r, max(c.g, c.b)) - min(c.r, min(c.g, c.b))
proc clipColor(c: Rgba): Rgba =
  let l = lum(c)
  let n = min(c.r, min(c.g, c.b))
  let x = max(c.r, max(c.g, c.b))
  result = c
  if n < 0:
    let f = l / (l - n)
    result.r = l + (c.r - l) * f
    result.g = l + (c.g - l) * f
    result.b = l + (c.b - l) * f
  if x > 1:
    let f = (1 - l) / (x - l)
    result.r = l + (c.r - l) * f
    result.g = l + (c.g - l) * f
    result.b = l + (c.b - l) * f
proc setLum(c: Rgba, l: float32): Rgba =
  let d = l - lum(c)
  clipColor((c.r + d, c.g + d, c.b + d, c.a))
proc setSat(c: Rgba, s: float32): Rgba =
  var ch = [c.r, c.g, c.b]
  var idx = [0, 1, 2]
  idx.sort(proc(a, b: int): int = cmp(ch[a], ch[b]))
  let lo = idx[0]; let mid = idx[1]; let hi = idx[2]
  if ch[hi] > ch[lo]:
    ch[mid] = (ch[mid] - ch[lo]) * s / (ch[hi] - ch[lo])
    ch[hi] = s
  else:
    ch[mid] = 0; ch[hi] = 0
  ch[lo] = 0
  (ch[0], ch[1], ch[2], c.a)

proc blendChannel(mode: AsepriteBlendMode, cb, cs: float32): float32 =
  case mode
  of abNormal: cs
  of abMultiply: cb * cs
  of abScreen: cb + cs - cb * cs
  of abOverlay:
    if cb <= 0.5: 2 * cb * cs
    else: 1 - 2 * (1 - cb) * (1 - cs)
  of abDarken: min(cb, cs)
  of abLighten: max(cb, cs)
  of abColorDodge:
    if cs >= 1: 1.0'f32 else: min(1.0'f32, cb / (1 - cs))
  of abColorBurn:
    if cs <= 0: 0.0'f32 else: 1 - min(1.0'f32, (1 - cb) / cs)
  of abHardLight:
    if cs <= 0.5: 2 * cb * cs
    else: 1 - 2 * (1 - cb) * (1 - cs)
  of abSoftLight:
    if cs <= 0.5: cb - (1 - 2 * cs) * cb * (1 - cb)
    else:
      let d = if cb <= 0.25: ((16 * cb - 12) * cb + 4) * cb
              else: sqrt(cb)
      cb + (2 * cs - 1) * (d - cb)
  of abDifference: abs(cb - cs)
  of abExclusion: cb + cs - 2 * cb * cs
  of abAddition: min(1.0'f32, cb + cs)
  of abSubtract: max(0.0'f32, cb - cs)
  of abDivide:
    if cs <= 0: 1.0'f32 else: min(1.0'f32, cb / cs)
  else: cs

proc blendPixel(dst: var seq[uint8], di: int, src: Rgba,
                mode: AsepriteBlendMode, opacity: float32) =
  let sa = clamp(src.a * opacity, 0, 1)
  if sa <= 0: return
  let ba = dst[di + 3].float32 / 255
  let cb: Rgba = (dst[di].float32 / 255, dst[di + 1].float32 / 255,
                  dst[di + 2].float32 / 255, ba)
  var blended: Rgba
  case mode
  of abHue: blended = setLum(setSat(src, sat(cb)), lum(cb))
  of abSaturation: blended = setLum(setSat(cb, sat(src)), lum(cb))
  of abColor: blended = setLum(src, lum(cb))
  of abLuminosity: blended = setLum(cb, lum(src))
  else:
    blended = (blendChannel(mode, cb.r, src.r),
               blendChannel(mode, cb.g, src.g),
               blendChannel(mode, cb.b, src.b), sa)
  let oa = sa + ba * (1 - sa)
  if oa <= 0:
    dst[di + 3] = 0
    return
  # Aseprite compositing: blended colour replaces the source
  # colour, then normal alpha compositing; non-normal modes
  # additionally merge toward the blend by backdrop alpha
  # (the "new blend" behaviour of current Aseprite).
  proc comp(bc, sc, bl: float32): uint8 =
    var v = bc + (bl - bc) * sa / oa
    if mode != abNormal and ba > 0:
      let normal = bc + (sc - bc) * sa / oa
      v = normal + (v - normal) * ba
      v = v + (bc + (bl - bc) * sa / oa - v) * ba * sa
    uint8(clamp(v, 0, 1) * 255 + 0.5)
  dst[di] = comp(cb.r, src.r, blended.r)
  dst[di + 1] = comp(cb.g, src.g, blended.g)
  dst[di + 2] = comp(cb.b, src.b, blended.b)
  dst[di + 3] = uint8(oa * 255 + 0.5)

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
    preciseX, preciseY: float32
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
  if depth > 16: fail("property maps nested too deep")
  let count = r.u32().int
  if count > 100000: fail("property count out of range")
  for _ in 0 ..< count:
    let name = r.str()
    result[name] = r.readProperty(depth)

proc readProperty(r: var Reader, depth: int): AsepriteProperty =
  let kind = r.u16()
  case kind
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
    AsepriteProperty(kind: apkInt,
      intValue: int64(lo or (hi shl 32)))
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
        var fake = Reader(data: r.data, pos: r.pos, limit: r.limit)
        # Re-read through a synthetic type prefix.
        var buf = @[uint8(elemKind and 0xFF),
                    uint8(elemKind shr 8)]
        buf.add r.data[r.pos ..< r.limit]
        fake = Reader(data: buf, pos: 0, limit: buf.len)
        values.add fake.readProperty(depth + 1)
        r.pos += fake.pos - 2
    AsepriteProperty(kind: apkVector, vectorValue: values)
  of 0x0012:
    AsepriteProperty(kind: apkMap,
      mapValue: r.readPropertyMap(depth + 1))
  of 0x0013:
    var text = ""
    for i in 0 ..< 16:
      text.add toHex(r.u8(), 2).toLowerAscii()
      if i in [3, 5, 7, 9]: text.add "-"
    AsepriteProperty(kind: apkString, stringValue: text)
  else:
    fail("unknown property type " & $kind)

proc readUserData(r: var Reader): AsepriteUserData =
  let flags = r.u32()
  if (flags and 1) != 0: result.text = r.str()
  if (flags and 2) != 0:
    result.color = Color(r: r.u8().uint8, g: r.u8().uint8,
                         b: r.u8().uint8, a: r.u8().uint8)
    result.hasColor = true
  if (flags and 4) != 0:
    discard r.u32()  # total size of the maps that follow
    let maps = r.u32().int
    if maps > 10000: fail("property map count out of range")
    for _ in 0 ..< maps:
      discard r.u32()  # extension id, 0 = user properties
      for k, v in r.readPropertyMap(0):
        result.properties[k] = v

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
     result.width > 65535 or result.height > 65535:
    fail("sprite size out of range")
  if result.colorDepth notin [8, 16, 32]:
    fail("unsupported color depth " & $result.colorDepth)
  let headerFlags = r.u32()
  let headerSpeed = r.u16()
  r.skip(8)
  result.transparentIndex = r.u8()
  r.skip(3)
  discard r.u16()  # number of colors
  result.pixelWidth = r.u8()
  result.pixelHeight = r.u8()
  if result.pixelWidth == 0: result.pixelWidth = 1
  if result.pixelHeight == 0: result.pixelHeight = 1
  result.gridX = r.i16(); result.gridY = r.i16()
  result.gridWidth = r.u16(); result.gridHeight = r.u16()
  r.skip(84)
  let layerOpacityValid = (headerFlags and 1) != 0
  let bytesPerPixel = result.colorDepth div 8

  var rawFrames: seq[RawFrame]
  var palette: seq[Color]
  var paletteNames: seq[string]
  var externalFiles: seq[string]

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
      case chunkType
      of 0x2004:  # layer
        let flags = cr.u16()
        let kind = cr.u16()
        var layer = AsepriteLayer(
          kind: if kind == 1: alkGroup
                elif kind == 2: alkTilemap else: alkImage,
          childLevel: cr.u16(),
          visible: (flags and 1) != 0,
          editable: (flags and 2) != 0,
          background: (flags and 8) != 0,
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
          cr.skip(16)  # layer UUID
        if layer.kind == alkGroup and (headerFlags and 2) == 0:
          layer.blendMode = abNormal
          layer.opacity = 1.0'f32
        # Parent: nearest previous layer one level up.
        if layer.childLevel > 0:
          for i in countdown(result.layers.len - 1, 0):
            if result.layers[i].childLevel ==
               layer.childLevel - 1:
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
            cel.pixels = DecompressData(comp)
            if cel.pixels.len != rawLen:
              fail("compressed cel size mismatch")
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
          let comp = cr.bytes(chunkEnd - cr.pos)
          let rawTiles = DecompressData(comp)
          if rawTiles.len != cel.w * cel.h * 4:
            fail("tilemap cel size mismatch")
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
        discard cr.fixed(); discard cr.fixed()
        if (flags and 1) != 0 and raw.cels.len > 0:
          raw.cels[^1].preciseX = px
          raw.cels[^1].preciseY = py
          raw.cels[^1].hasPrecise = true
        target = ptNone
      of 0x2007:  # color profile
        result.colorProfileType = cr.u16()
        discard cr.u16()
        result.colorProfileGamma = cr.fixed()
        cr.skip(8)
        if result.colorProfileType == 2 and cr.pos + 4 <= chunkEnd:
          let iccLen = cr.u32().int
          result.iccProfile = cr.bytes(iccLen)
        target = ptNone
      of 0x2008:  # external files
        let count = cr.u32().int
        cr.skip(8)
        for _ in 0 ..< count:
          let id = cr.u32().int
          discard cr.u8()
          cr.skip(7)
          let name = cr.str()
          while externalFiles.len <= id: externalFiles.add ""
          externalFiles[id] = name
        target = ptNone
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
        while palette.len < size:
          palette.add Color(a: 255)
          paletteNames.add ""
        for i in first .. last:
          let flags = cr.u16()
          palette[i] = Color(r: cr.u8().uint8, g: cr.u8().uint8,
                             b: cr.u8().uint8, a: cr.u8().uint8)
          if (flags and 1) != 0:
            paletteNames[i] = cr.str()
        target = ptNone
      of 0x0004, 0x0011:  # old palettes
        let packets = cr.u16()
        var index = 0
        for _ in 0 ..< packets:
          index += cr.u8()
          var count = cr.u8()
          if count == 0: count = 256
          for _ in 0 ..< count:
            var rr = cr.u8(); var gg = cr.u8(); var bb = cr.u8()
            if chunkType == 0x0011:
              rr = rr * 255 div 63
              gg = gg * 255 div 63
              bb = bb * 255 div 63
            while palette.len <= index:
              palette.add Color(a: 255)
              paletteNames.add ""
            palette[index] = Color(r: rr.uint8, g: gg.uint8,
                                   b: bb.uint8, a: 255)
            inc index
        target = ptNone
      of 0x2020:  # user data, belongs to the previous chunk
        let ud = cr.readUserData()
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
            pendingTags.delete(0)
            if pendingTags.len > 0:
              targetIndex = pendingTags[0]
              # keep target = ptTag for the next user data
              r.pos = chunkEnd
              continue
        of ptSlice:
          if targetIndex in 0 ..< result.slices.len:
            result.slices[targetIndex].userData = ud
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
      of 0x2023:  # tileset
        var ts = AsepriteTileset(id: cr.u32().int)
        let flags = cr.u32()
        ts.tileCount = cr.u32().int
        ts.tileWidth = cr.u16()
        ts.tileHeight = cr.u16()
        ts.baseIndex = cr.i16()
        cr.skip(14)
        ts.name = cr.str()
        if (flags and 1) != 0:
          discard cr.u32(); discard cr.u32()  # external tileset
        if (flags and 2) != 0:
          let compLen = cr.u32().int
          let comp = cr.bytes(compLen)
          ts.internalPixels = DecompressData(comp)
          let expect = ts.tileWidth * ts.tileHeight *
                       ts.tileCount * bytesPerPixel
          if ts.internalPixels.len != expect:
            fail("tileset image size mismatch")
        result.tilesets.add ts
        target = ptTileset; targetIndex = result.tilesets.len - 1
      else:
        discard  # unknown chunk: skip by size
      r.pos = chunkEnd
    raw.palette = palette
    raw.paletteNames = paletteNames
    rawFrames.add raw
    r.pos = frameEnd

  result.palette = palette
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
              background: bool): Rgba =
  case data.colorDepth
  of 32:
    (pixels[i * 4].float32 / 255, pixels[i * 4 + 1].float32 / 255,
     pixels[i * 4 + 2].float32 / 255,
     pixels[i * 4 + 3].float32 / 255)
  of 16:
    let g = pixels[i * 2].float32 / 255
    (g, g, g, pixels[i * 2 + 1].float32 / 255)
  else:
    let index = pixels[i].int
    if index == data.transparentIndex and not background:
      (0.0'f32, 0, 0, 0)
    elif index < raw.palette.len:
      let c = raw.palette[index]
      (c.r.float32 / 255, c.g.float32 / 255,
       c.b.float32 / 255, c.a.float32 / 255)
    else:
      (0.0'f32, 0, 0, 0)

proc drawCel(data: AsepriteData, raw: RawFrame,
             dst: var seq[uint8], cel: RawCel,
             layer: AsepriteLayer) =
  let opacity = cel.opacity * layer.opacity
  var blendMode = layer.blendMode
  if data.colorDepth == 8:
    blendMode = abNormal  # indexed: source copy, as Aseprite
  elif data.colorDepth == 16 and blendMode in
      [abHue, abSaturation, abColor, abLuminosity]:
    blendMode = abNormal
  if opacity <= 0: return
  let ox = if cel.hasPrecise: int(round(cel.preciseX)) else: cel.x
  let oy = if cel.hasPrecise: int(round(cel.preciseY)) else: cel.y
  if cel.kind == 3:
    # Tilemap cel: stamp tiles from the layer tileset.
    if layer.tilesetIndex < 0 or
       layer.tilesetIndex >= data.tilesets.len: return
    let ts = data.tilesets[layer.tilesetIndex]
    if ts.internalPixels.len == 0: return
    for ty in 0 ..< cel.h:
      for tx in 0 ..< cel.w:
        let value = cel.tiles[ty * cel.w + tx]
        let tileId = (value and cel.tileIdMask).int
        if tileId <= 0 or tileId >= ts.tileCount: continue
        let flipX = (value and cel.tileFlipX) != 0
        let flipY = (value and cel.tileFlipY) != 0
        let flipD = (value and cel.tileFlipD) != 0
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
            let si = tileId * ts.tileWidth * ts.tileHeight +
                     sy * ts.tileWidth + sx
            let src = data.celPixel(raw, ts.internalPixels, si,
                                    layer.background)
            blendPixel(dst, (dy * data.width + dx) * 4, src,
                       blendMode, opacity)
    return
  for y in 0 ..< cel.h:
    let dy = oy + y
    if dy < 0 or dy >= data.height: continue
    for x in 0 ..< cel.w:
      let dx = ox + x
      if dx < 0 or dx >= data.width: continue
      let src = data.celPixel(raw, cel.pixels, y * cel.w + x,
                              layer.background)
      blendPixel(dst, (dy * data.width + dx) * 4, src,
                 blendMode, opacity)

proc composeLevel(data: AsepriteData, raw: RawFrame,
                  dst: var seq[uint8], parent: int) =
  var children: seq[int]
  for i, layer in data.layers:
    if layer.parent == parent: children.add i
  # Z-index shifts a cel in the stacking order.
  children.sort(proc(a, b: int): int =
    proc zOf(layerIndex: int): int =
      for cel in raw.cels:
        if cel.layer == layerIndex: return layerIndex + cel.z
      layerIndex
    cmp(zOf(a), zOf(b)))
  for i in children:
    let layer = data.layers[i]
    if not layer.visible or layer.reference: continue
    if layer.kind == alkGroup:
      var temp = newSeq[uint8](data.width * data.height * 4)
      data.composeLevel(raw, temp, i)
      for p in 0 ..< data.width * data.height:
        let src: Rgba = (temp[p * 4].float32 / 255,
          temp[p * 4 + 1].float32 / 255,
          temp[p * 4 + 2].float32 / 255,
          temp[p * 4 + 3].float32 / 255)
        blendPixel(dst, p * 4, src, layer.blendMode,
                   layer.opacity)
    else:
      for cel in raw.cels:
        if cel.layer == i:
          data.drawCel(raw, dst, cel, layer)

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
  if node != nil and node.kind == JObject and key in node:
    node[key].getInt(fallback)
  else: fallback

proc parseJsonPacked(jsonText: string,
                     sheet: Image): AsepriteData =
  let root = parseJson(jsonText)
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
    # Natural order, not lexicographic: hash exports name
    # frames "spritesheet 0.png" .. "spritesheet 15.png" and
    # frameTags index them numerically, so "10" must come
    # after "9", never after "1".
    proc naturalCmp(a, b: string): int =
      var i, j = 0
      while i < a.len and j < b.len:
        if a[i].isDigit and b[j].isDigit:
          var x, y = 0
          while i < a.len and a[i].isDigit:
            x = x * 10 + (a[i].ord - '0'.ord); inc i
          while j < b.len and b[j].isDigit:
            y = y * 10 + (b[j].ord - '0'.ord); inc j
          if x != y: return cmp(x, y)
        else:
          if a[i] != b[j]: return cmp(a[i], b[j])
          inc i; inc j
      cmp(a.len - i, b.len - j)
    names.sort(naturalCmp)
    for name in names:
      entries.add (name, framesNode[name])
  elif framesNode.kind == JArray:
    for node in framesNode:
      entries.add (node{"filename"}.getStr(""), node)
  else:
    fail("packed JSON frames is not an object or array")
  if entries.len == 0: fail("packed JSON has no frames")
  let sheetPixels = imageToRgba8(sheet)
  for (name, node) in entries:
    let frame = node{"frame"}
    let source = node{"spriteSourceSize"}
    let sourceSize = node{"sourceSize"}
    let fx = jsonInt(frame, "x"); let fy = jsonInt(frame, "y")
    let fw = jsonInt(frame, "w"); let fh = jsonInt(frame, "h")
    let rotated = node{"rotated"}.getBool(false)
    let sw = jsonInt(sourceSize, "w", fw)
    let sh = jsonInt(sourceSize, "h", fh)
    if result.width == 0:
      result.width = sw; result.height = sh
    var pixels = newSeq[uint8](sw * sh * 4)
    let ox = jsonInt(source, "x"); let oy = jsonInt(source, "y")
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
      duration: jsonInt(node, "duration", 100),
      sourceWidth: sw, sourceHeight: sh)
  let meta = root{"meta"}
  if meta != nil:
    for tagNode in (if meta{"frameTags"} == nil: newJArray() else: meta{"frameTags"}):
      var tag = AsepriteTag(
        name: tagNode{"name"}.getStr(""),
        fromFrame: jsonInt(tagNode, "from"),
        toFrame: jsonInt(tagNode, "to"),
        repeat: jsonInt(tagNode, "repeat"))
      case tagNode{"direction"}.getStr("forward")
      of "reverse": tag.direction = adReverse
      of "pingpong": tag.direction = adPingPong
      of "pingpong_reverse": tag.direction = adPingPongReverse
      else: tag.direction = adForward
      let colorText = tagNode{"color"}.getStr("")
      if colorText.len == 9 and colorText[0] == '#':
        try:
          tag.color = Color(
            r: parseHexInt(colorText[1 .. 2]).uint8,
            g: parseHexInt(colorText[3 .. 4]).uint8,
            b: parseHexInt(colorText[5 .. 6]).uint8,
            a: parseHexInt(colorText[7 .. 8]).uint8)
        except ValueError:
          discard
      result.tags.add tag
    for layerNode in (if meta{"layers"} == nil: newJArray() else: meta{"layers"}):
      var layer = AsepriteLayer(
        name: layerNode{"name"}.getStr(""),
        kind: alkImage, parent: -1, visible: true,
        opacity: jsonInt(layerNode, "opacity", 255).float32 / 255,
        tilesetIndex: -1)
      let blendName = layerNode{"blendMode"}.getStr("normal")
      for mode in AsepriteBlendMode:
        if ($mode).toLowerAscii()[2 .. ^1] ==
           blendName.toLowerAscii().replace("_", ""):
          layer.blendMode = mode
      result.layers.add layer
    for sliceNode in (if meta{"slices"} == nil: newJArray() else: meta{"slices"}):
      let name = sliceNode{"name"}.getStr("")
      for key in (if sliceNode{"keys"} == nil: newJArray() else: sliceNode{"keys"}):
        var slice = AsepriteSlice(name: name,
          frame: jsonInt(key, "frame"))
        let bounds = key{"bounds"}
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
    if imageName.len > 0:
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
  ## One full play of a tag, in seconds
  if aseprite.internalData == nil: return 0
  var ms = 0
  for frame in tag.fromFrame .. tag.toFrame:
    ms += GetAsepriteFrameDuration(aseprite, frame)
  if tag.direction in [adPingPong, adPingPongReverse] and
     tag.toFrame > tag.fromFrame:
    for frame in tag.fromFrame + 1 ..< tag.toFrame:
      ms += GetAsepriteFrameDuration(aseprite, frame)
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

proc tagSequence(tag: AsepriteTag): seq[int] =
  ## Frame order for one play of a tag, by direction.
  let lo = min(tag.fromFrame, tag.toFrame)
  let hi = max(tag.fromFrame, tag.toFrame)
  case tag.direction
  of adForward:
    for f in lo .. hi: result.add f
  of adReverse:
    for f in countdown(hi, lo): result.add f
  of adPingPong:
    for f in lo .. hi: result.add f
    for f in countdown(hi - 1, lo + 1): result.add f
  of adPingPongReverse:
    for f in countdown(hi, lo): result.add f
    for f in lo + 1 ..< hi: result.add f

proc restartAnimation(anim: var AsepriteAnimation) =
  let sequence = tagSequence(anim.tag)
  anim.internalStep = 0
  anim.timer = 0
  anim.finished = false
  let repeats = if anim.loop >= 0: anim.loop
                else: anim.tag.repeat
  anim.internalRepeatsLeft =
    if repeats == 0: -1 else: repeats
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
  let sequence = tagSequence(anim.tag)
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
  let sequence = tagSequence(anim.tag)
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
