## text.nim — fonts and text, raylib API (module: text).
##
## Default font: looks for a system font per platform and rasterizes
## an atlas with vendored stb_truetype (public domain). With no system
## font, it falls back to a built-in 8x8 bitmap font covering the
## full printable ASCII range (32..126, distinct lowercase and
## punctuation) so text never disappears entirely.
##
## C-to-Nim adaptations (same names, Nim types): codepoint arrays are
## `openArray[int]` / `seq[int]`, UTF-8 text is `string`, font file
## data is `string` or `openArray[uint8]`, and the `Unload*`
## functions take `var` so they can actually clear the value.
## `GlyphInfo` has no per-glyph `image` field in rayndl's types, so
## the bitmaps produced by `LoadFontData` are kept in a module-side
## registry keyed by the glyph set and consumed by
## `GenImageFontAtlas`; `UnloadFontData` releases them.
##
## `LoadFont` / `LoadFontEx` dispatch by extension, as in raylib:
## `.ttf` / `.otf` (and `.ttc`) go through stb_truetype, `.fnt`
## loads an AngelCode BMFont (text, XML or binary v3, with its page
## textures and kerning pairs), and anything else is loaded as an
## image sprite font (`LoadFontFromImage` with the magenta key,
## first char 32). `fontSize` / `codepoints` only apply to the
## TrueType path; BMFont and sprite fonts carry their own metrics.

import std/[algorithm, hashes, math, os, sequtils, strutils, tables]
when defined(emscripten):
  import ./defaultfontdata
import ./types
import sdl3 except Color, GamepadButton, GamepadAxis, Texture, BlendMode, PixelFormat
import ./backend
import ./coreutils

{.compile: "vendor/stb_truetype_impl.c".}
# stb_image_impl.c is compiled by backend.nim; only declare here.
# Used to load BMFont page textures and image sprite fonts without
# importing images.nim (which imports this module).
proc stbiLoad(filename: cstring, x, y, comp: ptr cint,
              reqComp: cint): ptr uint8 {.importc: "stbi_load", cdecl.}
proc stbiImageFree(p: pointer) {.importc: "stbi_image_free", cdecl.}

type FontType* = enum
  ## Font type, defines generation method (raylib.h FontType).
  FONT_DEFAULT = 0 ## Default font generation, anti-aliased
  FONT_BITMAP = 1  ## Bitmap font generation, no anti-aliasing
  FONT_SDF = 2     ## SDF font generation, requires external shader

type
  PackedChar {.bycopy.} = object
    x0, y0, x1, y1: uint16
    xoff, yoff, xadvance, xoff2, yoff2: cfloat
  PackContext {.bycopy.} = object
    userAllocatorContext: pointer
    packInfo: pointer
    width, height, strideInBytes, padding, skipMissing: cint
    hOversample, vOversample: uint32
    pixels: ptr uint8
    nodes: pointer
  PackRange {.bycopy.} = object
    fontSize: cfloat
    firstCodepoint: cint
    codepoints: ptr cint
    numChars: cint
    chardata: ptr PackedChar
    hOversample, vOversample: uint8
  StbBuf {.bycopy.} = object
    data: pointer
    cursor, size: cint
  FontInfo {.bycopy.} = object ## stbtt_fontinfo (opaque, mirrored size)
    userdata: pointer
    data: ptr uint8
    fontstart, numGlyphs: cint
    loca, head, glyf, hhea, hmtx, vhea, vmtx, kern, gpos, svg: cint
    indexMap, indexToLocFormat: cint
    cff, charstrings, gsubrs, subrs, fontdicts, fdselect: StbBuf

proc packBegin(spc: ptr PackContext, pixels: ptr uint8, w, h, stride,
               padding: cint, alloc: pointer): cint
  {.importc: "stbtt_PackBegin", cdecl.}
proc packEnd(spc: ptr PackContext) {.importc: "stbtt_PackEnd", cdecl.}
proc packFontRanges(spc: ptr PackContext, data: ptr uint8, index: cint,
                    ranges: ptr PackRange, numRanges: cint): cint
  {.importc: "stbtt_PackFontRanges", cdecl.}
proc getScaledFontVMetrics(data: ptr uint8, index: cint, size: cfloat,
                           ascent, descent, lineGap: ptr cfloat)
  {.importc: "stbtt_GetScaledFontVMetrics", cdecl.}
proc initFont(info: ptr FontInfo, data: ptr uint8, offset: cint): cint
  {.importc: "stbtt_InitFont", cdecl.}
proc getFontOffsetForIndex(data: ptr uint8, index: cint): cint
  {.importc: "stbtt_GetFontOffsetForIndex", cdecl.}
proc scaleForPixelHeight(info: ptr FontInfo, pixels: cfloat): cfloat
  {.importc: "stbtt_ScaleForPixelHeight", cdecl.}
proc getCodepointHMetrics(info: ptr FontInfo, codepoint: cint,
                          advance, lsb: ptr cint)
  {.importc: "stbtt_GetCodepointHMetrics", cdecl.}
proc getCodepointBitmap(info: ptr FontInfo, scaleX, scaleY: cfloat,
                        codepoint: cint, w, h, xoff, yoff: ptr cint):
                        ptr uint8
  {.importc: "stbtt_GetCodepointBitmap", cdecl.}
proc getCodepointSDF(info: ptr FontInfo, scale: cfloat, codepoint,
                     padding: cint, onEdge: uint8, pixelDistScale: cfloat,
                     w, h, xoff, yoff: ptr cint): ptr uint8
  {.importc: "stbtt_GetCodepointSDF", cdecl.}
proc freeBitmap(bitmap: ptr uint8, userdata: pointer)
  {.importc: "stbtt_FreeBitmap", cdecl.}
proc freeSDF(bitmap: ptr uint8, userdata: pointer)
  {.importc: "stbtt_FreeSDF", cdecl.}

# ------------------------------------------------- UTF-8 codepoints
# Strict RFC 3629 decoding, mirroring raylib's GetCodepoint: any
# invalid sequence yields '?' (0x3f) and consumes the bytes raylib
# would consume, so scanning never stalls or reads out of bounds.

proc decodeUtf8(text: openArray[char], start: int,
                size: var int): int =
  ## Decode the codepoint at byte offset `start`.
  size = 1
  if start < 0 or start >= text.len: return 0x3f
  let octet = text[start].uint8
  if octet <= 0x7f:
    return octet.int
  template tailAt(pos: int): int =
    if pos >= text.len: -1 else: text[pos].uint8.int
  if (octet and 0xe0) == 0xc0:
    let o1 = tailAt(start + 1)
    if o1 < 0 or (o1 shr 6) != 2:
      size = 2
      return 0x3f
    if octet >= 0xc2 and octet <= 0xdf:
      size = 2
      return ((octet.int and 0x1f) shl 6) or (o1 and 0x3f)
    return 0x3f
  if (octet and 0xf0) == 0xe0:
    let o1 = tailAt(start + 1)
    if o1 < 0 or (o1 shr 6) != 2:
      size = 2
      return 0x3f
    let o2 = tailAt(start + 2)
    if o2 < 0 or (o2 shr 6) != 2:
      size = 3
      return 0x3f
    if (octet == 0xe0 and not (o1 >= 0xa0 and o1 <= 0xbf)) or
       (octet == 0xed and not (o1 >= 0x80 and o1 <= 0x9f)):
      size = 2
      return 0x3f
    size = 3
    return ((octet.int and 0x0f) shl 12) or ((o1 and 0x3f) shl 6) or
           (o2 and 0x3f)
  if (octet and 0xf8) == 0xf0:
    if octet > 0xf4: return 0x3f
    let o1 = tailAt(start + 1)
    if o1 < 0 or (o1 shr 6) != 2:
      size = 2
      return 0x3f
    let o2 = tailAt(start + 2)
    if o2 < 0 or (o2 shr 6) != 2:
      size = 3
      return 0x3f
    let o3 = tailAt(start + 3)
    if o3 < 0 or (o3 shr 6) != 2:
      size = 4
      return 0x3f
    if (octet == 0xf0 and not (o1 >= 0x90 and o1 <= 0xbf)) or
       (octet == 0xf4 and not (o1 >= 0x80 and o1 <= 0x8f)):
      size = 2
      return 0x3f
    size = 4
    result = ((octet.int and 0x07) shl 18) or ((o1 and 0x3f) shl 12) or
             ((o2 and 0x3f) shl 6) or (o3 and 0x3f)
    if result > 0x10ffff: result = 0x3f
    return result
  0x3f

iterator codepointsOf(text: openArray[char]): int {.inline.} =
  ## Inline UTF-8 scan with an ASCII fast path: no codepoint seq
  ## is allocated (DrawText/MeasureText run per frame). Decoding
  ## is exactly decodeUtf8's, invalid sequences included.
  var i = 0
  while i < text.len:
    let octet = text[i].uint8
    if octet <= 0x7f:
      yield octet.int
      inc i
    else:
      var size = 1
      let cp = decodeUtf8(text, i, size)
      yield cp
      i += max(size, 1)

proc encodeUtf8(codepoint: int, into: var string) =
  ## Append one codepoint as UTF-8; invalid values become '?'.
  var cp = codepoint
  if cp < 0 or cp > 0x10ffff or (cp >= 0xd800 and cp <= 0xdfff):
    cp = 0x3f
  if cp < 0x80:
    into.add char(cp)
  elif cp < 0x800:
    into.add char(0xc0 or (cp shr 6))
    into.add char(0x80 or (cp and 0x3f))
  elif cp < 0x10000:
    into.add char(0xe0 or (cp shr 12))
    into.add char(0x80 or ((cp shr 6) and 0x3f))
    into.add char(0x80 or (cp and 0x3f))
  else:
    into.add char(0xf0 or (cp shr 18))
    into.add char(0x80 or ((cp shr 12) and 0x3f))
    into.add char(0x80 or ((cp shr 6) and 0x3f))
    into.add char(0x80 or (cp and 0x3f))

proc LoadUTF8*(codepoints: openArray[int]): string =
  ## Load UTF-8 text encoded from codepoints array.
  result = newStringOfCap(codepoints.len)
  for cp in codepoints: encodeUtf8(cp, result)

proc UnloadUTF8*(text: var string) =
  ## Unload UTF-8 text encoded from codepoints array.
  text = ""

proc LoadCodepoints*(text: string): seq[int] =
  ## Load all codepoints from a UTF-8 text string.
  var i = 0
  while i < text.len:
    var size = 1
    result.add decodeUtf8(text, i, size)
    i += max(size, 1)

proc LoadCodepoints*(text: string, count: var int): seq[int] =
  ## Load all codepoints from a UTF-8 text string, codepoints
  ## count returned by parameter (raylib signature).
  result = LoadCodepoints(text)
  count = result.len

proc UnloadCodepoints*(codepoints: var seq[int]) =
  ## Unload codepoints data from memory.
  codepoints = @[]

proc GetCodepointCount*(text: string): int =
  ## Get total number of codepoints in a UTF-8 encoded string.
  var i = 0
  while i < text.len:
    var size = 1
    discard decodeUtf8(text, i, size)
    i += max(size, 1)
    inc result

proc GetCodepoint*(text: string, codepointSize: var int): int =
  ## Get next codepoint in a UTF-8 encoded string, 0x3f('?') is
  ## returned on failure; bytes consumed in `codepointSize`.
  decodeUtf8(text, 0, codepointSize)

proc GetCodepoint*(text: string): int =
  ## Get the first codepoint in a UTF-8 encoded string.
  var size = 1
  decodeUtf8(text, 0, size)

proc GetCodepointNext*(text: string, codepointSize: var int): int =
  ## Get next codepoint in a UTF-8 encoded string, 0x3f('?') is
  ## returned on failure; bytes consumed in `codepointSize`.
  ## (In C the caller advances the pointer; in Nim pass a slice
  ## such as `text[i .. ^1]`, or use LoadCodepoints.)
  decodeUtf8(text, 0, codepointSize)

proc GetCodepointPrevious*(text: string, codepointSize: var int): int =
  ## Get previous codepoint in a UTF-8 encoded string: the last
  ## codepoint of `text` (in C, the one before the pointer), with
  ## its byte size in `codepointSize`. 0x3f('?') on failure/empty.
  codepointSize = 0
  if text.len == 0: return 0x3f
  var start = text.len - 1
  while start > 0 and (text[start].uint8 and 0xc0) == 0x80:
    dec start
  var size = 1
  result = decodeUtf8(text, start, size)
  # Only report the size if the sequence really ends at the end.
  if start + size == text.len:
    codepointSize = size
  else:
    codepointSize = text.len - start
    if start + size > text.len: result = 0x3f

proc CodepointToUTF8*(codepoint: int, utf8Size: var int): string =
  ## Encode one codepoint into UTF-8 (byte length returned as
  ## parameter). Invalid codepoints encode as '?'.
  result = ""
  encodeUtf8(codepoint, result)
  utf8Size = result.len

proc CodepointToUTF8*(codepoint: int): string =
  ## Encode one codepoint into UTF-8.
  var size = 0
  CodepointToUTF8(codepoint, size)

# ------------------------------------------------------------ fonts

proc findSystemFont(): string =
  let dirs = when defined(android):
      @["/system/fonts", "/product/fonts", "/system_ext/fonts"]
    elif defined(macosx):
      @["/System/Library/Fonts", "/Library/Fonts",
        getHomeDir() / "Library/Fonts"]
    elif defined(windows):
      @[getEnv("WINDIR", r"C:\Windows") / "Fonts"]
    else:
      @["/usr/share/fonts", "/usr/local/share/fonts",
        getHomeDir() / ".fonts", getHomeDir() / ".local/share/fonts"]
  let preferred = ["Roboto-Regular.ttf", "RobotoStatic-Regular.ttf",
    "NotoSans-Regular.ttf", "DroidSans.ttf", "DejaVuSans.ttf",
    "LiberationSans-Regular.ttf", "SFNS.ttf", "Helvetica.ttc",
    "segoeui.ttf", "arial.ttf", "Arial.ttf"]
  for dir in dirs:
    for name in preferred:
      if fileExists(dir / name): return dir / name
  # Recursive scan. Follow symlinks for both files and directories:
  # some systems (TinyCore extensions) install fonts only as symlinks
  # under /usr/local/share/fonts, and walkDirRec's default filter
  # silently skips pcLinkToFile/pcLinkToDir. Track visited canonical
  # directories so a symlink cycle cannot loop forever.
  proc collect(dir: string): seq[string] =
    var visited: seq[string]
    var stack = @[(dir, 0)]
    while stack.len > 0:
      let (current, depth) = stack.pop()
      if depth > 16 or not dirExists(current): continue
      var canonical = current
      try: canonical = expandFilename(current)
      except OSError: discard
      if canonical in visited: continue
      visited.add canonical
      for kind, path in walkDir(current):
        case kind
        of pcDir, pcLinkToDir:
          stack.add (path, depth + 1)
        of pcFile, pcLinkToFile:
          let lower = path.toLowerAscii
          if (lower.endsWith(".ttf") or lower.endsWith(".otf") or
              lower.endsWith(".ttc")) and fileExists(path):
            result.add path
    result.sort()
  var perDir: seq[seq[string]]
  for dir in dirs:
    perDir.add collect(dir)
  # Exact preferred regular names, recursively, before any hint match
  # (so DejaVuSans.ttf beats DejaVuSansMono/Oblique in the same tree).
  for candidates in perDir:
    for name in preferred:
      for path in candidates:
        if extractFilename(path) == name: return path
  # Hint match on the file name, skipping non-regular variants.
  for candidates in perDir:
    for hint in ["roboto", "notosans", "droidsans", "dejavusans",
                 "liberationsans", "segoeui", "arial", "helvetica"]:
      for path in candidates:
        let lower = extractFilename(path).toLowerAscii
        if hint in lower and "bold" notin lower and
           "italic" notin lower and "condensed" notin lower and
           "mono" notin lower and "oblique" notin lower and
           "light" notin lower:
          return path
  # Any font at all, in folder order.
  for candidates in perDir:
    if candidates.len > 0: return candidates[0]
  ""

proc uploadAtlas(pixels: seq[uint8], w, h: int): Texture2D =
  let tex = createGpuTexture(w, h, GPU_TEXTUREFORMAT_R8_UNORM,
                             GPU_TEXTUREUSAGE_SAMPLER.uint32)
  result = Texture2D(id: nextTexId, width: w, height: h, mipmaps: 1,
    format: PIXELFORMAT_UNCOMPRESSED_GRAYSCALE.ord,
    internalTex: cast[pointer](tex),
    internalFilter: TEXTURE_FILTER_BILINEAR.ord,
    internalWrap: TEXTURE_WRAP_CLAMP.ord)
  inc nextTexId
  result.internalSampler = samplerFor(result.internalFilter,
                                      result.internalWrap)
  registerTextureId(result.id, result.internalTex,
                    result.internalSampler, w, h,
                    GPU_TEXTUREFORMAT_R8_UNORM)
  if tex != nil and pixels.len > 0:
    uploadPixels(tex, unsafeAddr pixels[0], w, h, 1)

proc defaultCodepoints(codepoints: openArray[int]): seq[int] =
  if codepoints.len > 0:
    @codepoints
  else:
    var cps: seq[int]
    for cp in 32 .. 126: cps.add cp
    cps

# Per-glyph bitmaps from LoadFontData, kept module-side because
# rayndl's GlyphInfo carries no image field (see module doc).
type
  GlyphBitmap = object
    width, height: int
    pixels: seq[uint8] ## grayscale, row-major, width*height bytes
  GlyphSet = object
    glyphs: seq[GlyphInfo] ## snapshot used as the registry key
    bitmaps: seq[GlyphBitmap]

var glyphRegistry: seq[GlyphSet]

proc sameGlyphs(a, b: openArray[GlyphInfo]): bool =
  if a.len != b.len: return false
  for i in 0 ..< a.len:
    if a[i].value != b[i].value or a[i].offsetX != b[i].offsetX or
       a[i].offsetY != b[i].offsetY or a[i].advanceX != b[i].advanceX or
       a[i].internalRec.width != b[i].internalRec.width or
       a[i].internalRec.height != b[i].internalRec.height:
      return false
  true

proc findGlyphSet(glyphs: openArray[GlyphInfo]): int =
  for i, entry in glyphRegistry:
    if sameGlyphs(entry.glyphs, glyphs): return i
  -1

proc loadFontDataImpl(data: string, fontSize: int,
                      codepoints: openArray[int],
                      fontType: FontType): seq[GlyphInfo] =
  if data.len == 0 or fontSize <= 0:
    logMsg("LoadFontData: empty data or invalid font size")
    return @[]
  let cps = defaultCodepoints(codepoints)
  var info: FontInfo
  let offset = getFontOffsetForIndex(
    cast[ptr uint8](unsafeAddr data[0]), 0)
  if offset < 0 or initFont(addr info,
      cast[ptr uint8](unsafeAddr data[0]), offset) == 0:
    logMsg("LoadFontData: stb_truetype could not parse the font data")
    return @[]
  let scale = scaleForPixelHeight(addr info, fontSize.cfloat)
  var bitmaps: seq[GlyphBitmap]
  for cp in cps:
    var advance, lsb: cint
    getCodepointHMetrics(addr info, cp.cint, addr advance, addr lsb)
    var w, h, xoff, yoff: cint
    var bitmap: ptr uint8 = nil
    if fontType == FONT_SDF:
      if cp != 32:
        bitmap = getCodepointSDF(addr info, scale, cp.cint, 4, 128,
                                 64.0'f32, addr w, addr h, addr xoff,
                                 addr yoff)
    else:
      bitmap = getCodepointBitmap(addr info, scale, scale, cp.cint,
                                  addr w, addr h, addr xoff, addr yoff)
    var glyph = GlyphInfo(value: cp, offsetX: xoff.int,
      offsetY: yoff.int,
      advanceX: int(advance.float32 * scale),
      internalAdvance: advance.float32 * scale)
    var bmp = GlyphBitmap(width: max(w.int, 0), height: max(h.int, 0))
    if bitmap != nil and w > 0 and h > 0:
      bmp.pixels = newSeq[uint8](w * h)
      copyMem(addr bmp.pixels[0], bitmap, w * h)
      if fontType == FONT_BITMAP:
        # Aliased black & white, raylib's alpha threshold is 80.
        for p in bmp.pixels.mitems:
          p = if p < 80: 0'u8 else: 255'u8
    if bitmap != nil:
      if fontType == FONT_SDF: freeSDF(bitmap, nil)
      else: freeBitmap(bitmap, nil)
    glyph.internalRec = rect(0, 0, bmp.width.float32, bmp.height.float32)
    result.add glyph
    bitmaps.add bmp
  glyphRegistry.add GlyphSet(glyphs: result, bitmaps: bitmaps)

proc LoadFontData*(fileData: string, fontSize: int,
                   codepoints: openArray[int],
                   fontType: FontType): seq[GlyphInfo] =
  ## Load font data for further use (e.g. GenImageFontAtlas).
  ## `fileData` is the raw TTF/OTF file content; empty
  ## `codepoints` loads the default printable ASCII set (32..126).
  loadFontDataImpl(fileData, fontSize, codepoints, fontType)

proc LoadFontData*(fileData: openArray[uint8], fontSize: int,
                   codepoints: openArray[int],
                   fontType: FontType): seq[GlyphInfo] =
  ## Load font data for further use, from a byte buffer.
  var data = newString(fileData.len)
  if fileData.len > 0:
    copyMem(addr data[0], unsafeAddr fileData[0], fileData.len)
  loadFontDataImpl(data, fontSize, codepoints, fontType)

proc LoadFontData*(fileData: string, fontSize: int,
                   codepoints: openArray[int], fontType: int):
                   seq[GlyphInfo] =
  ## Load font data for further use (`type` as int, raylib order).
  loadFontDataImpl(fileData, fontSize, codepoints,
                   FontType(clamp(fontType, 0, 2)))

proc UnloadFontData*(glyphs: var seq[GlyphInfo]) =
  ## Unload font chars info data (RAM), including the per-glyph
  ## bitmaps kept for GenImageFontAtlas.
  let idx = findGlyphSet(glyphs)
  if idx >= 0: glyphRegistry.delete(idx)
  glyphs = @[]

proc UnloadFontData*(glyphs: seq[GlyphInfo], glyphCount: int) =
  ## Unload font chars info data (RAM), raylib signature. Releases
  ## the registered bitmaps; the caller's seq itself is a copy, so
  ## prefer the `var` overload to also clear it.
  let n = clamp(glyphCount, 0, glyphs.len)
  if n == 0: return
  let idx = findGlyphSet(glyphs.toOpenArray(0, n - 1))
  if idx >= 0: glyphRegistry.delete(idx)

proc GenImageFontAtlas*(glyphs: openArray[GlyphInfo],
                        glyphRecs: var seq[Rectangle], fontSize,
                        padding, packMethod: int): Image =
  ## Generate image font atlas using chars info. The atlas is a
  ## grayscale (PIXELFORMAT_UNCOMPRESSED_GRAYSCALE) image, one byte
  ## per pixel; `glyphRecs` receives each glyph's rectangle in it.
  ## packMethod 0: basic shelf packing (raylib); 1: skyline
  ## best-fit packing. Glyph bitmaps come from LoadFontData's
  ## registry; glyphs without registered bitmaps (e.g. built by
  ## hand) are packed as blank boxes of their internalRec size.
  glyphRecs = newSeq[Rectangle](glyphs.len)
  if glyphs.len == 0:
    return Image(width: 0, height: 0, mipmaps: 1,
                 format: PIXELFORMAT_UNCOMPRESSED_GRAYSCALE.ord)
  let setIdx = findGlyphSet(glyphs)
  var glyphWs = newSeq[int](glyphs.len)
  var glyphHs = newSeq[int](glyphs.len)
  for i in 0 ..< glyphs.len:
    if setIdx >= 0:
      glyphWs[i] = glyphRegistry[setIdx].bitmaps[i].width
      glyphHs[i] = glyphRegistry[setIdx].bitmaps[i].height
    else:
      glyphWs[i] = int(glyphs[i].internalRec.width)
      glyphHs[i] = int(glyphs[i].internalRec.height)
  template glyphW(i: int): int = glyphWs[i]
  template glyphH(i: int): int = glyphHs[i]
  let pad = max(padding, 0)
  var totalWidth = 0
  var maxGlyphH = max(fontSize, 1)
  for i in 0 ..< glyphs.len:
    totalWidth += glyphW(i) + 2 * pad
    maxGlyphH = max(maxGlyphH, glyphH(i))
  # Power-of-two atlas, sized from total area like raylib, then
  # grown until every glyph fits (raylib drops the overflow).
  let totalArea = float(totalWidth * (maxGlyphH + 2 * pad)) * 1.2
  var atlasW = 16
  while float(atlasW * atlasW) < totalArea: atlasW *= 2
  var atlasH = if totalArea < float(atlasW * atlasW) / 2: atlasW div 2
               else: atlasW
  atlasH = max(atlasH, 16)
  var placed: seq[tuple[x, y: int]]
  while true:
    placed = newSeq[tuple[x, y: int]](glyphs.len)
    var fits = true
    if packMethod == 1:
      # Skyline best-fit: track the top profile per column.
      var skyline = newSeq[int](atlasW)
      for i in 0 ..< glyphs.len:
        let w = glyphW(i) + 2 * pad
        let h = glyphH(i) + 2 * pad
        var bestX = -1
        var bestY = int.high
        var x = 0
        while x + w <= atlasW:
          var y = 0
          for cx in x ..< x + w: y = max(y, skyline[cx])
          if y < bestY:
            bestY = y
            bestX = x
          inc x
        if bestX < 0 or bestY + h > atlasH:
          fits = false
          break
        placed[i] = (bestX + pad, bestY + pad)
        for cx in bestX ..< bestX + w:
          skyline[cx] = bestY + h
    else:
      var offsetX = pad
      var offsetY = pad
      var rowH = 0
      for i in 0 ..< glyphs.len:
        let w = glyphW(i)
        let h = glyphH(i)
        if offsetX + w + pad > atlasW:
          offsetX = pad
          offsetY += rowH + 2 * pad
          rowH = 0
        if offsetY + h + pad > atlasH or w + 2 * pad > atlasW:
          fits = false
          break
        placed[i] = (offsetX, offsetY)
        offsetX += w + 2 * pad
        rowH = max(rowH, h)
    if fits: break
    if atlasW <= atlasH: atlasW *= 2
    else: atlasH *= 2
    if atlasW > 8192 or atlasH > 8192:
      logMsg("GenImageFontAtlas: glyphs do not fit in 8192x8192")
      return Image(width: 0, height: 0, mipmaps: 1,
                   format: PIXELFORMAT_UNCOMPRESSED_GRAYSCALE.ord)
  result = Image(data: newSeq[uint8](atlasW * atlasH), width: atlasW,
                 height: atlasH, mipmaps: 1,
                 format: PIXELFORMAT_UNCOMPRESSED_GRAYSCALE.ord)
  for i in 0 ..< glyphs.len:
    let w = glyphW(i)
    let h = glyphH(i)
    glyphRecs[i] = rect(placed[i].x.float32, placed[i].y.float32,
                        w.float32, h.float32)
    if setIdx >= 0:
      let bmp = glyphRegistry[setIdx].bitmaps[i]
      for y in 0 ..< h:
        for x in 0 ..< w:
          result.data[(placed[i].y + y) * atlasW + placed[i].x + x] =
            bmp.pixels[y * w + x]

proc GenImageFontAtlas*(glyphs: openArray[GlyphInfo], fontSize,
                        padding, packMethod: int):
                        tuple[image: Image, glyphRecs: seq[Rectangle]] =
  ## Generate image font atlas, returning image and glyph
  ## rectangles together.
  var recs: seq[Rectangle]
  let image = GenImageFontAtlas(glyphs, recs, fontSize, padding,
                                packMethod)
  (image, recs)


proc fontFromGlyphs(glyphs: seq[GlyphInfo], fontSize, padding: int,
                    ascent: float32): Font =
  ## Build a GPU Font from LoadFontData glyphs via the atlas image.
  var recs: seq[Rectangle]
  let atlas = GenImageFontAtlas(glyphs, recs, fontSize, padding, 0)
  if atlas.width == 0: return Font()
  result = Font(baseSize: fontSize, glyphCount: glyphs.len,
                glyphPadding: padding, internalAscent: ascent,
                internalAlphaTex: true)
  result.texture = uploadAtlas(atlas.data, atlas.width, atlas.height)
  result.glyphs = glyphs
  for i in 0 ..< result.glyphs.len:
    result.glyphs[i].internalRec = recs[i]

proc loadFontFromData(data: string, fontSize: int,
                      codepoints: openArray[int],
                      fontType: FontType = FONT_DEFAULT): Font =
  if data.len == 0 or fontSize <= 0: return Font()
  var probe: FontInfo
  let probeOffset = getFontOffsetForIndex(
    cast[ptr uint8](unsafeAddr data[0]), 0)
  if probeOffset < 0 or initFont(addr probe,
      cast[ptr uint8](unsafeAddr data[0]), probeOffset) == 0:
    logMsg("LoadFont: stb_truetype could not parse the font data")
    return Font()
  var ascent, descent, lineGap: cfloat
  getScaledFontVMetrics(cast[ptr uint8](unsafeAddr data[0]), 0,
                        fontSize.cfloat, addr ascent, addr descent,
                        addr lineGap)
  if fontType == FONT_SDF:
    # SDF glyphs carry their own padding; pack them via the atlas.
    var glyphs = loadFontDataImpl(data, fontSize, codepoints, fontType)
    if glyphs.len == 0: return Font()
    result = fontFromGlyphs(glyphs, fontSize, 4, ascent)
    UnloadFontData(glyphs)
    return result
  let cps = defaultCodepoints(codepoints)
  var packed = newSeq[PackedChar](cps.len)
  var cpInts = newSeq[cint](cps.len)
  for i, cp in cps: cpInts[i] = cp.cint
  var atlasW = 512
  var atlasH = 512
  var pixels: seq[uint8]
  var ok = false
  while atlasW <= 4096 and not ok:
    pixels = newSeq[uint8](atlasW * atlasH)
    var ctx: PackContext
    if packBegin(addr ctx, addr pixels[0], atlasW.cint, atlasH.cint, 0, 1,
                 nil) == 0:
      break
    var range = PackRange(fontSize: fontSize.cfloat, firstCodepoint: 0,
      codepoints: addr cpInts[0], numChars: cps.len.cint,
      chardata: addr packed[0])
    ok = packFontRanges(addr ctx, cast[ptr uint8](unsafeAddr data[0]), 0,
                        addr range, 1) != 0
    packEnd(addr ctx)
    if not ok:
      atlasW *= 2
      atlasH *= 2
  if not ok:
    logMsg("LoadFont: did not fit in the atlas")
    return Font()
  if fontType == FONT_BITMAP:
    for p in pixels.mitems:
      p = if p < 80: 0'u8 else: 255'u8
  result = Font(baseSize: fontSize, glyphCount: cps.len, glyphPadding: 1,
                internalAscent: ascent, internalAlphaTex: true)
  result.texture = uploadAtlas(pixels, atlasW, atlasH)
  for i, cp in cps:
    let pc = packed[i]
    result.glyphs.add GlyphInfo(value: cp, offsetX: int(pc.xoff),
      offsetY: int(pc.yoff), advanceX: int(pc.xadvance),
      internalRec: rect(pc.x0.float32, pc.y0.float32,
                        (pc.x1 - pc.x0).float32, (pc.y1 - pc.y0).float32),
      internalAdvance: pc.xadvance)

# ------------------------------------------------- 8x8 bitmap fallback
# Full printable ASCII (32..126): distinct lowercase, digits and
# punctuation, descenders included. One byte per row, MSB = leftmost
# pixel. Glyphs were rasterized from DejaVu Sans Mono (free license,
# Bitstream Vera / DejaVu) at 8px and thresholded; the '[' glyph was
# hand-adjusted so it differs from 'l'. Cell is 8x8, advance 8,
# baseline at row 6 (ascent 6, descenders use rows 6..7).

const Glyph8x8: array[95, array[8, uint8]] = [
    [0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8], #  
    [0x10'u8, 0x10'u8, 0x10'u8, 0x10'u8, 0x00'u8, 0x10'u8, 0x00'u8, 0x00'u8], # !
    [0x28'u8, 0x28'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8], # "
    [0x18'u8, 0x7C'u8, 0x28'u8, 0x7C'u8, 0x30'u8, 0x70'u8, 0x00'u8, 0x00'u8], # hash
    [0x10'u8, 0x38'u8, 0x30'u8, 0x38'u8, 0x1C'u8, 0x38'u8, 0x10'u8, 0x00'u8], # $
    [0x60'u8, 0x50'u8, 0x78'u8, 0x7C'u8, 0x14'u8, 0x1C'u8, 0x00'u8, 0x00'u8], # %
    [0x38'u8, 0x20'u8, 0x20'u8, 0x54'u8, 0x4C'u8, 0x3C'u8, 0x00'u8, 0x00'u8], # &
    [0x10'u8, 0x10'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8], # '
    [0x10'u8, 0x10'u8, 0x30'u8, 0x10'u8, 0x10'u8, 0x10'u8, 0x00'u8, 0x00'u8], # (
    [0x10'u8, 0x10'u8, 0x10'u8, 0x10'u8, 0x10'u8, 0x20'u8, 0x00'u8, 0x00'u8], # )
    [0x38'u8, 0x38'u8, 0x38'u8, 0x38'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8], # *
    [0x00'u8, 0x10'u8, 0x10'u8, 0x7C'u8, 0x10'u8, 0x10'u8, 0x00'u8, 0x00'u8], # +
    [0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x10'u8, 0x10'u8, 0x00'u8], # ,
    [0x00'u8, 0x00'u8, 0x00'u8, 0x38'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8], # -
    [0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x10'u8, 0x00'u8, 0x00'u8], # .
    [0x08'u8, 0x08'u8, 0x10'u8, 0x10'u8, 0x20'u8, 0x20'u8, 0x60'u8, 0x00'u8], # /
    [0x38'u8, 0x68'u8, 0x78'u8, 0x68'u8, 0x68'u8, 0x38'u8, 0x00'u8, 0x00'u8], # 0
    [0x30'u8, 0x10'u8, 0x10'u8, 0x10'u8, 0x10'u8, 0x3C'u8, 0x00'u8, 0x00'u8], # 1
    [0x78'u8, 0x08'u8, 0x08'u8, 0x10'u8, 0x20'u8, 0x78'u8, 0x00'u8, 0x00'u8], # 2
    [0x78'u8, 0x08'u8, 0x08'u8, 0x38'u8, 0x08'u8, 0x78'u8, 0x00'u8, 0x00'u8], # 3
    [0x18'u8, 0x18'u8, 0x28'u8, 0x28'u8, 0x7C'u8, 0x08'u8, 0x00'u8, 0x00'u8], # 4
    [0x38'u8, 0x20'u8, 0x38'u8, 0x08'u8, 0x08'u8, 0x78'u8, 0x00'u8, 0x00'u8], # 5
    [0x38'u8, 0x20'u8, 0x60'u8, 0x78'u8, 0x68'u8, 0x38'u8, 0x00'u8, 0x00'u8], # 6
    [0x78'u8, 0x08'u8, 0x08'u8, 0x10'u8, 0x10'u8, 0x30'u8, 0x00'u8, 0x00'u8], # 7
    [0x38'u8, 0x68'u8, 0x28'u8, 0x38'u8, 0x68'u8, 0x38'u8, 0x00'u8, 0x00'u8], # 8
    [0x38'u8, 0x68'u8, 0x38'u8, 0x08'u8, 0x08'u8, 0x38'u8, 0x00'u8, 0x00'u8], # 9
    [0x00'u8, 0x00'u8, 0x10'u8, 0x00'u8, 0x00'u8, 0x10'u8, 0x00'u8, 0x00'u8], # :
    [0x00'u8, 0x00'u8, 0x10'u8, 0x00'u8, 0x00'u8, 0x10'u8, 0x10'u8, 0x00'u8], # ;
    [0x00'u8, 0x00'u8, 0x0C'u8, 0x70'u8, 0x70'u8, 0x0C'u8, 0x00'u8, 0x00'u8], # <
    [0x00'u8, 0x00'u8, 0x7C'u8, 0x00'u8, 0x7C'u8, 0x00'u8, 0x00'u8, 0x00'u8], # =
    [0x00'u8, 0x00'u8, 0x60'u8, 0x18'u8, 0x18'u8, 0x60'u8, 0x00'u8, 0x00'u8], # >
    [0x38'u8, 0x08'u8, 0x10'u8, 0x10'u8, 0x00'u8, 0x10'u8, 0x00'u8, 0x00'u8], # ?
    [0x00'u8, 0x38'u8, 0x6C'u8, 0x5C'u8, 0x5C'u8, 0x60'u8, 0x38'u8, 0x00'u8], # @
    [0x10'u8, 0x38'u8, 0x28'u8, 0x28'u8, 0x78'u8, 0x4C'u8, 0x00'u8, 0x00'u8], # A
    [0x78'u8, 0x68'u8, 0x68'u8, 0x78'u8, 0x6C'u8, 0x78'u8, 0x00'u8, 0x00'u8], # B
    [0x38'u8, 0x20'u8, 0x60'u8, 0x60'u8, 0x20'u8, 0x38'u8, 0x00'u8, 0x00'u8], # C
    [0x78'u8, 0x68'u8, 0x68'u8, 0x68'u8, 0x68'u8, 0x78'u8, 0x00'u8, 0x00'u8], # D
    [0x38'u8, 0x20'u8, 0x20'u8, 0x38'u8, 0x20'u8, 0x3C'u8, 0x00'u8, 0x00'u8], # E
    [0x3C'u8, 0x20'u8, 0x20'u8, 0x38'u8, 0x20'u8, 0x20'u8, 0x00'u8, 0x00'u8], # F
    [0x38'u8, 0x60'u8, 0x40'u8, 0x5C'u8, 0x6C'u8, 0x38'u8, 0x00'u8, 0x00'u8], # G
    [0x6C'u8, 0x6C'u8, 0x6C'u8, 0x7C'u8, 0x6C'u8, 0x6C'u8, 0x00'u8, 0x00'u8], # H
    [0x38'u8, 0x10'u8, 0x10'u8, 0x10'u8, 0x10'u8, 0x38'u8, 0x00'u8, 0x00'u8], # I
    [0x38'u8, 0x08'u8, 0x08'u8, 0x08'u8, 0x08'u8, 0x78'u8, 0x00'u8, 0x00'u8], # J
    [0x6C'u8, 0x78'u8, 0x70'u8, 0x70'u8, 0x68'u8, 0x6C'u8, 0x00'u8, 0x00'u8], # K
    [0x20'u8, 0x20'u8, 0x20'u8, 0x20'u8, 0x20'u8, 0x3C'u8, 0x00'u8, 0x00'u8], # L
    [0x6C'u8, 0x6C'u8, 0x7C'u8, 0x54'u8, 0x44'u8, 0x44'u8, 0x00'u8, 0x00'u8], # M
    [0x6C'u8, 0x6C'u8, 0x7C'u8, 0x7C'u8, 0x7C'u8, 0x6C'u8, 0x00'u8, 0x00'u8], # N
    [0x38'u8, 0x68'u8, 0x6C'u8, 0x6C'u8, 0x68'u8, 0x38'u8, 0x00'u8, 0x00'u8], # O
    [0x38'u8, 0x2C'u8, 0x38'u8, 0x20'u8, 0x20'u8, 0x20'u8, 0x00'u8, 0x00'u8], # P
    [0x38'u8, 0x68'u8, 0x6C'u8, 0x6C'u8, 0x68'u8, 0x38'u8, 0x08'u8, 0x00'u8], # Q
    [0x78'u8, 0x68'u8, 0x78'u8, 0x68'u8, 0x68'u8, 0x64'u8, 0x00'u8, 0x00'u8], # R
    [0x38'u8, 0x60'u8, 0x30'u8, 0x18'u8, 0x08'u8, 0x78'u8, 0x00'u8, 0x00'u8], # S
    [0x7C'u8, 0x10'u8, 0x10'u8, 0x10'u8, 0x10'u8, 0x10'u8, 0x00'u8, 0x00'u8], # T
    [0x68'u8, 0x68'u8, 0x68'u8, 0x68'u8, 0x68'u8, 0x38'u8, 0x00'u8, 0x00'u8], # U
    [0x4C'u8, 0x68'u8, 0x28'u8, 0x28'u8, 0x38'u8, 0x10'u8, 0x00'u8, 0x00'u8], # V
    [0x44'u8, 0x44'u8, 0x54'u8, 0x7C'u8, 0x68'u8, 0x28'u8, 0x00'u8, 0x00'u8], # W
    [0x6C'u8, 0x28'u8, 0x10'u8, 0x30'u8, 0x28'u8, 0x4C'u8, 0x00'u8, 0x00'u8], # X
    [0x4C'u8, 0x28'u8, 0x30'u8, 0x10'u8, 0x10'u8, 0x10'u8, 0x00'u8, 0x00'u8], # Y
    [0x7C'u8, 0x08'u8, 0x10'u8, 0x10'u8, 0x20'u8, 0x7C'u8, 0x00'u8, 0x00'u8], # Z
    [0x1C'u8, 0x10'u8, 0x10'u8, 0x10'u8, 0x10'u8, 0x10'u8, 0x1C'u8, 0x00'u8], # [
    [0x60'u8, 0x20'u8, 0x20'u8, 0x10'u8, 0x10'u8, 0x08'u8, 0x08'u8, 0x00'u8], # backslash
    [0x10'u8, 0x10'u8, 0x10'u8, 0x10'u8, 0x10'u8, 0x30'u8, 0x00'u8, 0x00'u8], # ]
    [0x30'u8, 0x68'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8], # ^
    [0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x7C'u8], # _
    [0x30'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8], # `
    [0x00'u8, 0x00'u8, 0x38'u8, 0x38'u8, 0x68'u8, 0x38'u8, 0x00'u8, 0x00'u8], # a
    [0x20'u8, 0x20'u8, 0x38'u8, 0x28'u8, 0x28'u8, 0x38'u8, 0x00'u8, 0x00'u8], # b
    [0x00'u8, 0x00'u8, 0x38'u8, 0x20'u8, 0x20'u8, 0x38'u8, 0x00'u8, 0x00'u8], # c
    [0x08'u8, 0x08'u8, 0x38'u8, 0x68'u8, 0x68'u8, 0x38'u8, 0x00'u8, 0x00'u8], # d
    [0x00'u8, 0x00'u8, 0x38'u8, 0x7C'u8, 0x60'u8, 0x38'u8, 0x00'u8, 0x00'u8], # e
    [0x10'u8, 0x10'u8, 0x38'u8, 0x10'u8, 0x10'u8, 0x10'u8, 0x00'u8, 0x00'u8], # f
    [0x00'u8, 0x00'u8, 0x38'u8, 0x68'u8, 0x68'u8, 0x38'u8, 0x08'u8, 0x38'u8], # g
    [0x20'u8, 0x20'u8, 0x38'u8, 0x28'u8, 0x28'u8, 0x28'u8, 0x00'u8, 0x00'u8], # h
    [0x00'u8, 0x00'u8, 0x30'u8, 0x10'u8, 0x10'u8, 0x78'u8, 0x00'u8, 0x00'u8], # i
    [0x00'u8, 0x00'u8, 0x30'u8, 0x10'u8, 0x10'u8, 0x10'u8, 0x10'u8, 0x30'u8], # j
    [0x20'u8, 0x20'u8, 0x28'u8, 0x30'u8, 0x38'u8, 0x2C'u8, 0x00'u8, 0x00'u8], # k
    [0x10'u8, 0x10'u8, 0x10'u8, 0x10'u8, 0x10'u8, 0x18'u8, 0x00'u8, 0x00'u8], # l
    [0x00'u8, 0x00'u8, 0x78'u8, 0x5C'u8, 0x54'u8, 0x54'u8, 0x00'u8, 0x00'u8], # m
    [0x00'u8, 0x00'u8, 0x38'u8, 0x28'u8, 0x28'u8, 0x28'u8, 0x00'u8, 0x00'u8], # n
    [0x00'u8, 0x00'u8, 0x38'u8, 0x68'u8, 0x68'u8, 0x38'u8, 0x00'u8, 0x00'u8], # o
    [0x00'u8, 0x00'u8, 0x38'u8, 0x28'u8, 0x28'u8, 0x38'u8, 0x20'u8, 0x20'u8], # p
    [0x00'u8, 0x00'u8, 0x38'u8, 0x68'u8, 0x68'u8, 0x38'u8, 0x08'u8, 0x08'u8], # q
    [0x00'u8, 0x00'u8, 0x3C'u8, 0x30'u8, 0x20'u8, 0x20'u8, 0x00'u8, 0x00'u8], # r
    [0x00'u8, 0x00'u8, 0x38'u8, 0x20'u8, 0x18'u8, 0x38'u8, 0x00'u8, 0x00'u8], # s
    [0x00'u8, 0x30'u8, 0x78'u8, 0x30'u8, 0x30'u8, 0x18'u8, 0x00'u8, 0x00'u8], # t
    [0x00'u8, 0x00'u8, 0x28'u8, 0x28'u8, 0x28'u8, 0x38'u8, 0x00'u8, 0x00'u8], # u
    [0x00'u8, 0x00'u8, 0x68'u8, 0x28'u8, 0x38'u8, 0x10'u8, 0x00'u8, 0x00'u8], # v
    [0x00'u8, 0x00'u8, 0x44'u8, 0x54'u8, 0x78'u8, 0x28'u8, 0x00'u8, 0x00'u8], # w
    [0x00'u8, 0x00'u8, 0x28'u8, 0x30'u8, 0x38'u8, 0x68'u8, 0x00'u8, 0x00'u8], # x
    [0x00'u8, 0x00'u8, 0x6C'u8, 0x28'u8, 0x38'u8, 0x10'u8, 0x10'u8, 0x60'u8], # y
    [0x00'u8, 0x00'u8, 0x38'u8, 0x00'u8, 0x00'u8, 0x38'u8, 0x00'u8, 0x00'u8], # z
    [0x10'u8, 0x10'u8, 0x30'u8, 0x10'u8, 0x10'u8, 0x18'u8, 0x00'u8, 0x00'u8], # {
    [0x10'u8, 0x10'u8, 0x10'u8, 0x10'u8, 0x10'u8, 0x10'u8, 0x10'u8, 0x00'u8], # |
    [0x10'u8, 0x10'u8, 0x18'u8, 0x10'u8, 0x10'u8, 0x30'u8, 0x00'u8, 0x00'u8], # }
    [0x00'u8, 0x00'u8, 0x00'u8, 0x7C'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8], # ~
]

proc loadBitmapFallbackFont(): Font =
  ## 128x48 atlas: 16 columns of 8x8 cells (95 glyphs, 6 rows).
  let atlasW = 128
  let atlasH = 48
  var pixels = newSeq[uint8](atlasW * atlasH)
  result = Font(baseSize: 8, glyphPadding: 0, internalAscent: 6,
                internalAlphaTex: true)
  for idx in 0 ..< 95:
    let cp = 32 + idx
    let cx = (idx mod 16) * 8
    let cy = (idx div 16) * 8
    for row in 0 ..< 8:
      let bits = Glyph8x8[idx][row]
      for col in 0 ..< 8:
        if (bits and (0x80'u8 shr col)) != 0:
          pixels[(cy + row) * atlasW + cx + col] = 255
    result.glyphs.add GlyphInfo(value: cp, offsetX: 0, offsetY: -6,
      advanceX: 8, internalRec: rect(cx.float32, cy.float32, 8, 8),
      internalAdvance: 8)
  result.glyphCount = result.glyphs.len
  result.texture = uploadAtlas(pixels, atlasW, atlasH)

var defaultFont: Font
var defaultFontLoaded: bool
var textLineSpacing = 2 ## raylib default

type FontAtlasData = object
  ## CPU copy of a font atlas, kept for ExportFontAsCode (the GPU
  ## texture alone cannot be read back before InitWindow).
  texId: uint32
  width, height, format: int
  pixels: seq[uint8]

var fontAtlasRegistry: seq[FontAtlasData]

proc GetFontDefault*(): Font =
  ## Get the default Font (system font, or the 8x8 bitmap fallback
  ## when no system font exists).
  if defaultFontLoaded: return defaultFont
  if not ready: return Font()
  let path = findSystemFont()
  if path.len > 0:
    try:
      let data = readFile(path)
      defaultFont = loadFontFromData(data, 32, [])
      if defaultFont.glyphCount > 0:
        logMsg("default font: " & path)
    except IOError:
      discard
  when defined(emscripten):
    # No system fonts in the browser sandbox: use the embedded
    # Latin subset (see defaultfontdata.nim) instead of the 8x8
    # bitmap. Atlas covers printable ASCII, Latin-1 supplement and
    # common punctuation so accented text renders by default.
    if defaultFont.glyphCount == 0:
      var cps: seq[int]
      for cp in 32 .. 126: cps.add cp
      for cp in 160 .. 255: cps.add cp
      for cp in [8211, 8212, 8216, 8217, 8220, 8221, 8226, 8230,
                 8364, 8592, 8593, 8594, 8595, 8722]:
        cps.add cp
      defaultFont = loadFontFromData(embeddedDefaultFont, 32, cps)
      if defaultFont.glyphCount > 0:
        logMsg("default font: embedded Rayndl Default Sans " &
               "(web, no system fonts)")
  if defaultFont.glyphCount == 0:
    logMsg("default font: no system font found, using 8x8 bitmap")
    defaultFont = loadBitmapFallbackFont()
  defaultFont.internalIsDefault = true
  defaultFontLoaded = true
  defaultFont

# ------------------------------------------- BMFont / sprite fonts
# LoadFontFromImage is defined with the image-font code below; the
# extension dispatch here needs it for sprite fonts.
proc LoadFontFromImage*(image: Image, key: Color,
                        firstChar: int): Font

proc loadImageRgbaFile(path: string, grayAsAlpha: bool):
    tuple[pixels: seq[uint8], width, height: int] =
  ## Decode an image file (PNG/JPG/BMP/TGA/GIF/...) to RGBA8 via
  ## stb_image, keeping the source channel count meaningful: a
  ## grayscale page becomes white with the gray value as alpha when
  ## `grayAsAlpha` (raylib's BMFont grayscale handling, e.g. the
  ## pixantiqua page is white text on black), otherwise gray RGB
  ## with opaque alpha. Empty pixels on failure.
  var w, h, comp: cint
  let data = stbiLoad(path.cstring, addr w, addr h, addr comp, 0)
  if data == nil or w <= 0 or h <= 0 or comp < 1 or comp > 4:
    if data != nil: stbiImageFree(data)
    return (@[], 0, 0)
  let count = w.int * h.int
  result = (newSeq[uint8](count * 4), w.int, h.int)
  let src = cast[ptr UncheckedArray[uint8]](data)
  for i in 0 ..< count:
    let s = i * comp.int
    let d = i * 4
    case comp
    of 1:
      if grayAsAlpha:
        result.pixels[d] = 255; result.pixels[d + 1] = 255
        result.pixels[d + 2] = 255; result.pixels[d + 3] = src[s]
      else:
        result.pixels[d] = src[s]; result.pixels[d + 1] = src[s]
        result.pixels[d + 2] = src[s]; result.pixels[d + 3] = 255
    of 2:
      result.pixels[d] = src[s]; result.pixels[d + 1] = src[s]
      result.pixels[d + 2] = src[s]; result.pixels[d + 3] = src[s + 1]
    of 3:
      result.pixels[d] = src[s]; result.pixels[d + 1] = src[s + 1]
      result.pixels[d + 2] = src[s + 2]; result.pixels[d + 3] = 255
    else:
      result.pixels[d] = src[s]; result.pixels[d + 1] = src[s + 1]
      result.pixels[d + 2] = src[s + 2]; result.pixels[d + 3] = src[s + 3]
  stbiImageFree(data)

type
  BmChar = object
    id, x, y, width, height: int
    xoffset, yoffset, xadvance, page: int
  BmFontData = object
    infoSize: int ## info size= (may be negative in AngelCode files)
    lineHeight, base, scaleW, scaleH: int
    pageFiles: seq[string] ## indexed by page id
    chars: seq[BmChar]
    kerning: seq[tuple[first, second, amount: int]]

proc parseBmAttrs(line: string, start: int):
    seq[tuple[key, val: string]] =
  ## key=value pairs from a BMFont text/XML line; values may be
  ## double-quoted (face="DejaVu Sans") or bare (padding=2,2,2,2).
  var i = start
  while i < line.len:
    while i < line.len and line[i] in {' ', '\t', '/', '>'}: inc i
    if i >= line.len: break
    let keyStart = i
    while i < line.len and line[i] in
        {'a'..'z', 'A'..'Z', '0'..'9', '_'}: inc i
    if i == keyStart: break
    let key = line[keyStart ..< i]
    while i < line.len and line[i] in {' ', '\t'}: inc i
    if i >= line.len or line[i] != '=': break
    inc i
    while i < line.len and line[i] in {' ', '\t'}: inc i
    var val = ""
    if i < line.len and line[i] == '"':
      inc i
      let valStart = i
      while i < line.len and line[i] != '"': inc i
      val = line[valStart ..< i]
      if i < line.len: inc i
    else:
      let valStart = i
      while i < line.len and line[i] notin {' ', '\t', '/', '>'}: inc i
      val = line[valStart ..< i]
    result.add (key, val)

proc bmAttr(attrs: seq[tuple[key, val: string]], key: string,
            fallback: int): int =
  for (k, v) in attrs:
    if k == key:
      try: return parseInt(v.strip())
      except ValueError: return fallback
  fallback

proc bmAttrStr(attrs: seq[tuple[key, val: string]], key: string):
    string =
  for (k, v) in attrs:
    if k == key: return v
  ""

proc parseBmFontText(data: string): BmFontData =
  ## AngelCode text format (also accepts the XML flavour: tags
  ## like `<char id="65" x="0" .../>` parse through the same
  ## attribute scanner, several tags per line included).
  ## Order-independent; unknown lines ignored.
  let normalized = if "<?xml" in data or "<font" in data:
                     data.replace("<", "\n<")
                   else: data
  for rawLine in normalized.splitLines():
    let line = rawLine.strip()
    if line.len == 0: continue
    var i = 0
    if line[i] == '<': inc i
    if i < line.len and line[i] in {'/', '?', '!'}: continue
    let tagStart = i
    while i < line.len and line[i] in {'a'..'z', 'A'..'Z'}: inc i
    if i == tagStart: continue
    let tag = line[tagStart ..< i]
    let attrs = parseBmAttrs(line, i)
    case tag
    of "info":
      result.infoSize = bmAttr(attrs, "size", result.infoSize)
    of "common":
      result.lineHeight = bmAttr(attrs, "lineHeight", 0)
      result.base = bmAttr(attrs, "base", 0)
      result.scaleW = bmAttr(attrs, "scaleW", 0)
      result.scaleH = bmAttr(attrs, "scaleH", 0)
      # pages= is advisory; the page lines themselves are counted.
    of "page":
      let id = bmAttr(attrs, "id", result.pageFiles.len)
      let file = bmAttrStr(attrs, "file")
      if id >= 0 and file.len > 0:
        if id >= result.pageFiles.len:
          result.pageFiles.setLen(id + 1)
        result.pageFiles[id] = file
    of "char":
      result.chars.add BmChar(
        id: bmAttr(attrs, "id", -1), x: bmAttr(attrs, "x", 0),
        y: bmAttr(attrs, "y", 0), width: bmAttr(attrs, "width", 0),
        height: bmAttr(attrs, "height", 0),
        xoffset: bmAttr(attrs, "xoffset", 0),
        yoffset: bmAttr(attrs, "yoffset", 0),
        xadvance: bmAttr(attrs, "xadvance", 0),
        page: bmAttr(attrs, "page", 0))
    of "kerning":
      result.kerning.add (bmAttr(attrs, "first", -1),
                          bmAttr(attrs, "second", -1),
                          bmAttr(attrs, "amount", 0))
    else:
      discard # chars/kernings counts, font name, etc.

proc parseBmFontBinary(data: string): BmFontData =
  ## AngelCode binary format ("BMF" + version 2/3): typed blocks
  ## with little-endian fields. Raises ValueError on truncation.
  proc need(pos, n: int) =
    if pos < 0 or pos + n > data.len:
      raise newException(ValueError, "truncated BMFont binary")
  proc u8(pos: int): int = need(pos, 1); data[pos].uint8.int
  proc u16(pos: int): int =
    need(pos, 2)
    data[pos].uint8.int or (data[pos + 1].uint8.int shl 8)
  proc i16(pos: int): int =
    let v = u16(pos)
    if v >= 0x8000: v - 0x10000 else: v
  proc u32(pos: int): int =
    need(pos, 4)
    data[pos].uint8.int or (data[pos + 1].uint8.int shl 8) or
      (data[pos + 2].uint8.int shl 16) or
      (data[pos + 3].uint8.int shl 24)
  var declaredPages = 0
  var pos = 4 # "BMF" + version byte
  while pos + 5 <= data.len:
    let blockType = u8(pos)
    let blockSize = u32(pos + 1)
    let start = pos + 5
    need(start, blockSize)
    case blockType
    of 1: # info: fontSize i16, then flags/padding/name (unused)
      if blockSize >= 2: result.infoSize = i16(start)
    of 2: # common
      if blockSize >= 15:
        result.lineHeight = u16(start)
        result.base = u16(start + 2)
        result.scaleW = u16(start + 4)
        result.scaleH = u16(start + 6)
        declaredPages = u16(start + 8)
    of 3: # pages: null-terminated names, padded to equal length
      var firstLen = 0
      while start + firstLen < start + blockSize and
          data[start + firstLen] != '\0': inc firstLen
      let stride = firstLen + 1
      let count = if declaredPages > 0: declaredPages
                  elif stride > 0: blockSize div stride
                  else: 0
      for p in 0 ..< count:
        let nameStart = start + p * stride
        if nameStart >= start + blockSize: break
        var nameEnd = nameStart
        while nameEnd < start + blockSize and data[nameEnd] != '\0':
          inc nameEnd
        result.pageFiles.add data[nameStart ..< nameEnd]
    of 4: # chars: 20 bytes each
      for off in countup(start, start + blockSize - 20, 20):
        result.chars.add BmChar(
          id: u32(off), x: u16(off + 4), y: u16(off + 6),
          width: u16(off + 8), height: u16(off + 10),
          xoffset: i16(off + 12), yoffset: i16(off + 14),
          xadvance: i16(off + 16), page: u8(off + 18))
    of 5: # kerning pairs: 10 bytes each
      for off in countup(start, start + blockSize - 10, 10):
        result.kerning.add (u32(off), u32(off + 4), i16(off + 8))
    else:
      discard
    pos = start + blockSize

proc loadBMFont(fileName: string): Font =
  ## Load an AngelCode BMFont (.fnt, text/XML/binary) with its page
  ## textures, as raylib's LoadBMFont: baseSize is the lineHeight,
  ## pages are merged into one atlas stacked vertically (glyph
  ## rects offset by page), and a grayscale page is treated as
  ## white-with-alpha. Unlike raylib, kerning pairs are kept and
  ## applied by MeasureTextEx / DrawTextEx. Glyph offsetY is stored
  ## baseline-relative (yoffset - base), rayndl's convention (see
  ## the TTF path), so drawing lands exactly where raylib puts it.
  ## An empty Font is returned on failure, with the reason logged.
  var data: string
  try:
    data = readFile(fileName)
  except IOError:
    logMsg("LoadFont: BMFont file not found: " & fileName)
    return Font()
  var bm: BmFontData
  try:
    if data.len >= 4 and data[0 .. 2] == "BMF":
      if data[3].uint8 notin {2'u8, 3'u8}:
        logMsg("LoadFont: unsupported BMFont binary version " &
               $data[3].uint8.int & ": " & fileName)
        return Font()
      bm = parseBmFontBinary(data)
    else:
      bm = parseBmFontText(data)
  except ValueError as e:
    logMsg("LoadFont: malformed BMFont (" & e.msg & "): " & fileName)
    return Font()
  # Drop empty page slots (ids never declared) and invalid chars.
  var pageFiles: seq[string]
  for f in bm.pageFiles:
    if f.len > 0: pageFiles.add f
  bm.pageFiles = pageFiles
  bm.chars.keepIf(proc(c: BmChar): bool = c.id >= 0)
  if bm.chars.len == 0 or bm.pageFiles.len == 0:
    logMsg("LoadFont: BMFont has no glyphs or no pages: " & fileName)
    return Font()
  if bm.pageFiles.len > 64 or bm.chars.len > 1_000_000:
    logMsg("LoadFont: BMFont implausibly large: " & fileName)
    return Font()
  let baseSize = if bm.lineHeight > 0: bm.lineHeight
                 elif bm.infoSize != 0: abs(bm.infoSize)
                 else: 0
  if baseSize <= 0 or baseSize > 4096:
    logMsg("LoadFont: BMFont has no usable lineHeight: " & fileName)
    return Font()
  let ascent = if bm.base > 0: bm.base else: baseSize
  # Load page images (relative to the .fnt file, as in raylib).
  let dir = parentDir(fileName)
  var pages: seq[tuple[pixels: seq[uint8], width, height: int]]
  for pageFile in bm.pageFiles:
    let path = if isAbsolute(pageFile): pageFile
               elif dir.len > 0: dir / pageFile
               else: pageFile
    let page = loadImageRgbaFile(path, grayAsAlpha = true)
    if page.pixels.len == 0:
      logMsg("LoadFont: BMFont page image failed to load: " & path)
      return Font()
    pages.add page
  let pageW = if bm.scaleW > 0: bm.scaleW
              else: pages.mapIt(it.width).max
  let pageH = if bm.scaleH > 0: bm.scaleH
              else: pages.mapIt(it.height).max
  if pageW <= 0 or pageH <= 0 or pageW > 16384 or pageH > 16384:
    logMsg("LoadFont: BMFont page size unusable: " & fileName)
    return Font()
  # Merge pages vertically into one RGBA atlas (raylib layout);
  # a page whose size differs from scaleW/scaleH is resampled
  # nearest-neighbour into its slot so glyph rects stay valid.
  let atlasW = pageW
  let atlasH = pageH * pages.len
  var pixels = newSeq[uint8](atlasW * atlasH * 4)
  for p, page in pages:
    for y in 0 ..< pageH:
      let sy = min(y * page.height div pageH, page.height - 1)
      for x in 0 ..< pageW:
        let sx = min(x * page.width div pageW, page.width - 1)
        let s = (sy * page.width + sx) * 4
        let d = ((p * pageH + y) * atlasW + x) * 4
        pixels[d] = page.pixels[s]
        pixels[d + 1] = page.pixels[s + 1]
        pixels[d + 2] = page.pixels[s + 2]
        pixels[d + 3] = page.pixels[s + 3]
  result = Font(baseSize: baseSize, glyphCount: bm.chars.len,
                glyphPadding: 0, internalAscent: ascent.float32,
                internalAlphaTex: false)
  result.texture = Texture2D(id: nextTexId, width: atlasW,
    height: atlasH, mipmaps: 1,
    format: PIXELFORMAT_UNCOMPRESSED_R8G8B8A8.ord,
    internalFilter: TEXTURE_FILTER_POINT.ord,
    internalWrap: TEXTURE_WRAP_CLAMP.ord)
  inc nextTexId
  fontAtlasRegistry.add FontAtlasData(texId: result.texture.id,
    width: atlasW, height: atlasH,
    format: PIXELFORMAT_UNCOMPRESSED_R8G8B8A8.ord, pixels: pixels)
  if ready:
    let tex = createGpuTexture(atlasW, atlasH,
      GPU_TEXTUREFORMAT_R8G8B8A8_UNORM, GPU_TEXTUREUSAGE_SAMPLER.uint32)
    result.texture.internalTex = cast[pointer](tex)
    result.texture.internalSampler = samplerFor(
      result.texture.internalFilter, result.texture.internalWrap)
    registerTextureId(result.texture)
    if tex != nil:
      uploadPixels(tex, addr pixels[0], atlasW, atlasH, 4)
  var warnedPage = false
  for c in bm.chars:
    var page = c.page
    if page < 0 or page >= pages.len:
      if not warnedPage:
        logMsg("LoadFont: BMFont glyph page out of range in " &
               fileName & ", clamping")
        warnedPage = true
      page = clamp(page, 0, pages.len - 1)
    result.glyphs.add GlyphInfo(value: c.id, offsetX: c.xoffset,
      offsetY: c.yoffset - ascent, advanceX: c.xadvance,
      internalRec: rect(c.x.float32,
                        (c.y + page * pageH).float32,
                        c.width.float32, c.height.float32),
      internalAdvance: c.xadvance.float32)
  result.internalKerning = bm.kerning.filterIt(
    it.first >= 0 and it.second >= 0 and it.amount != 0)
  result.internalKerning.sort(proc(a, b: tuple[first, second,
      amount: int]): int =
    if a.first != b.first: cmp(a.first, b.first)
    else: cmp(a.second, b.second))
  logMsg("LoadFont: BMFont loaded: " & fileName & " (" &
         $result.glyphCount & " glyphs, baseSize " & $baseSize &
         ", " & $pages.len & " page(s)" &
         (if result.internalKerning.len > 0:
            ", " & $result.internalKerning.len & " kerning pairs"
          else: "") & ")")

proc loadSpriteFont(fileName: string): Font =
  ## Load an image sprite font (raylib's LoadFont fallback branch):
  ## LoadFontFromImage with the magenta separator key, first char
  ## 32. An empty Font is returned when the image cannot be read;
  ## a readable image with no magenta border yields the default
  ## font, as in raylib's LoadFontFromImage.
  let image = loadImageRgbaFile(fileName, grayAsAlpha = false)
  if image.pixels.len == 0:
    logMsg("LoadFont: failed to load image font: " & fileName)
    return Font()
  result = LoadFontFromImage(
    Image(data: image.pixels, width: image.width,
          height: image.height, mipmaps: 1,
          format: PIXELFORMAT_UNCOMPRESSED_R8G8B8A8.ord),
    MAGENTA, 32)
  if result.glyphCount == 0 or result.internalIsDefault:
    logMsg("LoadFont: no magenta-separated glyphs in sprite font: " &
           fileName)
  else:
    logMsg("LoadFont: sprite font loaded: " & fileName & " (" &
           $result.glyphCount & " glyphs, baseSize " &
           $result.baseSize & ")")

proc LoadFontEx*(fileName: string, fontSize: int,
                 codepoints: openArray[int]): Font =
  ## Load font from file with extended parameters, use empty
  ## codepoints to load the default character set; font size is
  ## provided in pixels height. Dispatches by extension, as
  ## raylib's LoadFont does: `.ttf`/`.otf`/`.ttc` are rasterized
  ## at `fontSize` for `codepoints`; `.fnt` loads a BMFont and any
  ## other extension an image sprite font, both ignoring
  ## `fontSize`/`codepoints` (their metrics are baked in).
  if IsFileExtension(fileName, ".fnt"):
    return loadBMFont(fileName)
  if IsFileExtension(fileName, ".ttf;.otf;.ttc"):
    try:
      let data = readFile(fileName)
      return loadFontFromData(data, fontSize, codepoints)
    except IOError:
      logMsg("LoadFontEx failed: " & fileName)
      return Font()
  if IsFileExtension(fileName, ".bdf"):
    logMsg("LoadFontEx: BDF fonts are not supported: " & fileName)
    return Font()
  loadSpriteFont(fileName)

proc LoadFont*(fileName: string): Font =
  ## Load font from file into GPU memory (VRAM). `.ttf`/`.otf`
  ## fonts are generated at 32px with the default charset,
  ## `.fnt` loads a BMFont, and image files (`.png`, `.jpg`, ...)
  ## load as magenta-separated sprite fonts, as in raylib.
  LoadFontEx(fileName, 32, [])

proc LoadFontFromMemory*(fileType: string, fileData: string,
                         fontSize: int,
                         codepoints: openArray[int]): Font =
  ## Load font from memory buffer, fileType refers to extension:
  ## i.e. '.ttf' ('.otf' and '.ttc' also accepted; stb_truetype
  ## parses all of them). Unsupported types or unparseable data
  ## return an empty Font (check with IsFontValid) instead of
  ## raylib's silent default-font substitution.
  let ext = fileType.toLowerAscii
  if ext notin [".ttf", ".otf", ".ttc", "ttf", "otf", "ttc"]:
    logMsg("LoadFontFromMemory: unsupported file type " & fileType)
    return Font()
  loadFontFromData(fileData, fontSize, codepoints)

proc LoadFontFromMemory*(fileType: string,
                         fileData: openArray[uint8], fontSize: int,
                         codepoints: openArray[int]): Font =
  ## Load font from a memory byte buffer (see the string overload).
  var data = newString(fileData.len)
  if fileData.len > 0:
    copyMem(addr data[0], unsafeAddr fileData[0], fileData.len)
  LoadFontFromMemory(fileType, data, fontSize, codepoints)

proc LoadFontFromMemory*(fileType: string, fileData: string,
                         fontSize: int, codepoints: openArray[int],
                         fontType: FontType): Font =
  ## Load font from memory with an explicit generation method
  ## (FONT_DEFAULT / FONT_BITMAP / FONT_SDF). Note: SDF glyphs need
  ## an SDF shader to look right; rayndl's text shader samples the
  ## atlas as alpha, so an SDF font drawn directly looks bloated.
  let ext = fileType.toLowerAscii
  if ext notin [".ttf", ".otf", ".ttc", "ttf", "otf", "ttc"]:
    logMsg("LoadFontFromMemory: unsupported file type " & fileType)
    return Font()
  loadFontFromData(fileData, fontSize, codepoints, fontType)

proc IsFontValid*(font: Font): bool =
  ## Check if a font is valid (font data loaded, WARNING: GPU
  ## texture not checked).
  font.baseSize > 0 and font.glyphCount > 0 and
    font.glyphs.len >= font.glyphCount

proc IsFontReady*(font: Font): bool =
  ## rayndl's earlier name for IsFontValid, kept for compatibility.
  IsFontValid(font)

proc UnloadFont*(font: Font) =
  ## Unload font from GPU memory (VRAM). The default font is owned
  ## by rayndl and is not unloaded.
  if font.internalIsDefault: return
  var i = 0
  while i < fontAtlasRegistry.len:
    if fontAtlasRegistry[i].texId == font.texture.id:
      fontAtlasRegistry.delete(i)
    else:
      inc i
  unregisterTextureId(font.texture.id, font.texture.internalTex)
  if font.texture.internalTex != nil:
    releaseGPUTexture(device, cast[GPUTexture](font.texture.internalTex))

proc GetGlyphIndex*(font: Font, codepoint: int): int =
  ## Get glyph index position in font for a codepoint (unicode
  ## character), fallback to '?' if not found.
  var fallback = 0
  for i, g in font.glyphs:
    if g.value == '?'.ord: fallback = i
    if g.value == codepoint: return i
  fallback

proc GetGlyphInfo*(font: Font, codepoint: int): GlyphInfo =
  ## Get glyph font info data for a codepoint (unicode character),
  ## fallback to '?' if not found.
  if font.glyphs.len == 0:
    return GlyphInfo(value: codepoint,
                     internalAdvance: font.baseSize.float32 / 2)
  font.glyphs[GetGlyphIndex(font, codepoint)]

proc GetGlyphAtlasRec*(font: Font, codepoint: int): Rectangle =
  ## Get glyph rectangle in font atlas for a codepoint (unicode
  ## character), fallback to '?' if not found.
  GetGlyphInfo(font, codepoint).internalRec

proc glyphFor(font: Font, cp: int): GlyphInfo =
  GetGlyphInfo(font, cp)

proc kernAmount(font: Font, first, second: int): int =
  ## BMFont kerning amount (at baseSize) between two codepoints,
  ## 0 when the font has no such pair. Pairs are kept sorted, so
  ## this is a binary search.
  var lo = 0
  var hi = font.internalKerning.len - 1
  while lo <= hi:
    let mid = (lo + hi) div 2
    let pair = font.internalKerning[mid]
    if pair.first < first or
       (pair.first == first and pair.second < second):
      lo = mid + 1
    elif pair.first > first or
         (pair.first == first and pair.second > second):
      hi = mid - 1
    else:
      return pair.amount
  0

proc SetTextLineSpacing*(spacing: int) =
  ## Set vertical line spacing when drawing with line-breaks
  ## (extra pixels between lines; raylib default is 2).
  textLineSpacing = spacing

proc MeasureTextEx*(font: Font, text: string, fontSize,
                    spacing: float32): Vector2 =
  ## Measure string size for Font.
  let f = if font.glyphCount > 0: font else: GetFontDefault()
  if f.baseSize == 0: return vec2(0, 0)
  let scale = fontSize / f.baseSize.float32
  var maxW = 0.0'f32
  var lineW = 0.0'f32
  var lines = 1
  var first = true
  var prevCp = -1
  for cp in codepointsOf(text):
    if cp == '\n'.ord:
      maxW = max(maxW, lineW)
      lineW = 0
      inc lines
      first = true
      prevCp = -1
      continue
    if not first:
      lineW += spacing + kernAmount(f, prevCp, cp).float32 * scale
    first = false
    prevCp = cp
    lineW += glyphFor(f, cp).internalAdvance * scale
  maxW = max(maxW, lineW)
  vec2(maxW, fontSize + float32(lines - 1) *
             (fontSize + textLineSpacing.float32))

proc MeasureText*(text: string, fontSize: int): int =
  ## Measure string width for default font.
  int(MeasureTextEx(GetFontDefault(), text, fontSize.float32, 1).x + 0.5)

template drawGlyphRun(font: Font, position: Vector2,
                      fontSize, spacing: float32, tint: Color,
                      source: untyped) =
  ## Shared glyph loop; `source` is a codepoint iterable (an
  ## openArray[int] or the inline codepointsOf iterator, which
  ## allocates nothing). Glyph quads go through the slim indexed
  ## 2D batch (4 vertices + 6 indices per glyph). 2D culling:
  ## a bounds prepass skips the whole run before batchBegin
  ## when it is provably off-target; otherwise each glyph
  ## gates individually (partially visible text).
  let f = if font.glyphCount > 0: font else: GetFontDefault()
  if f.baseSize != 0 and f.texture.internalTex != nil:
    let scale = fontSize / f.baseSize.float32
    let tw = f.texture.width.float32
    let th = f.texture.height.float32
    # Bounds prepass (no allocation, same advance math).
    var hasBounds = false
    var boundsFinite = true
    var bLo = vec2(0, 0)
    var bHi = vec2(0, 0)
    block:
      var cx = position.x
      var baseline = position.y + f.internalAscent * scale
      var prevCp = -1
      for cp in source:
        if cp == '\n'.ord:
          cx = position.x
          baseline += fontSize + textLineSpacing.float32
          prevCp = -1
          continue
        if prevCp >= 0:
          cx += kernAmount(f, prevCp, cp).float32 * scale
        prevCp = cp
        let g = glyphFor(f, cp)
        let rec = g.internalRec
        if rec.width > 0 and rec.height > 0:
          let x0 = cx + g.offsetX.float32 * scale
          let y0 = baseline + g.offsetY.float32 * scale
          let x1 = x0 + rec.width * scale
          let y1 = y0 + rec.height * scale
          if not (x0 == x0 and y0 == y0 and x1 == x1 and y1 == y1):
            boundsFinite = false
          elif not hasBounds:
            hasBounds = true
            bLo = vec2(min(x0, x1), min(y0, y1))
            bHi = vec2(max(x0, x1), max(y0, y1))
          else:
            bLo = vec2(min(bLo.x, min(x0, x1)),
                       min(bLo.y, min(y0, y1)))
            bHi = vec2(max(bHi.x, max(x0, x1)),
                       max(bHi.y, max(y0, y1)))
        cx += g.internalAdvance * scale + spacing
    if hasBounds and (not boundsFinite or visible2dPrecheck(
        rect(bLo.x, bLo.y, bHi.x - bLo.x, bHi.y - bLo.y))):
      var cx = position.x
      var baseline = position.y + f.internalAscent * scale
      # Grayscale atlases sample as alpha; color atlases (image
      # fonts from LoadFontFromImage) sample as RGBA * tint.
      batchBegin(pkTri, if f.internalAlphaTex: tkAlpha else: tkColor,
                 f.texture.internalTex, f.texture.internalSampler,
                 slim = true, quad = true)
      var prevCp = -1
      for cp in source:
        if cp == '\n'.ord:
          cx = position.x
          baseline += fontSize + textLineSpacing.float32
          prevCp = -1
          continue
        if prevCp >= 0:
          cx += kernAmount(f, prevCp, cp).float32 * scale
        prevCp = cp
        let g = glyphFor(f, cp)
        let rec = g.internalRec
        if rec.width > 0 and rec.height > 0:
          let x0 = cx + g.offsetX.float32 * scale
          let y0 = baseline + g.offsetY.float32 * scale
          let x1 = x0 + rec.width * scale
          let y1 = y0 + rec.height * scale
          if visible2d(rect(x0, y0, x1 - x0, y1 - y0)):
            let u0 = rec.x / tw
            let v0 = rec.y / th
            let u1 = (rec.x + rec.width) / tw
            let v1 = (rec.y + rec.height) / th
            quad2dUv(vec2(x0, y0), vec2(x1, y0), vec2(x1, y1),
                     vec2(x0, y1), tint,
                     [vec2(u0, v0), vec2(u1, v0), vec2(u1, v1),
                      vec2(u0, v1)])
        cx += g.internalAdvance * scale + spacing

proc drawCodepoints(font: Font, codepoints: openArray[int],
                    position: Vector2, fontSize, spacing: float32,
                    tint: Color) =
  drawGlyphRun(font, position, fontSize, spacing, tint, codepoints)

type GlyphQuad = tuple[x0, y0, x1, y1, u0, v0, u1, v1: float32]
type TextLayout = object
  quads: seq[GlyphQuad]
  bounds: Rectangle ## union of quads, relative to draw position
  hasBounds: bool
  built: bool
var textLayoutCache: Table[Hash, TextLayout]
  ## Layout cache: (font atlas, baseSize, glyphCount, text,
  ## fontSize, spacing, lineSpacing) -> glyph quads + union
  ## bounds relative to the draw position (the bounds feed
  ## the 2D culling whole-string precheck). Repeated HUD
  ## strings skip UTF-8 scan,
  ## glyph lookup and kerning entirely; only quad emission
  ## remains. Capped: cleared wholesale at 512 entries (HUD
  ## working sets are small; dynamic strings like FPS use the
  ## uncached codepoint path in DrawFPS).

proc DrawTextEx*(font: Font, text: string, position: Vector2,
                 fontSize, spacing: float32, tint: Color) =
  ## Draw text using font and additional parameters, through
  ## the layout cache above.
  let f = if font.glyphCount > 0: font else: GetFontDefault()
  if f.baseSize == 0 or f.texture.internalTex == nil:
    drawGlyphRun(font, position, fontSize, spacing, tint,
                 codepointsOf(text))
    return
  var h: Hash = 0
  h = h !& hash(cast[uint](f.texture.internalTex))
  h = h !& hash(f.baseSize) !& hash(f.glyphCount) !&
      hash(f.texture.width) !& hash(f.texture.height) !&
      hash(text) !& hash(fontSize) !& hash(spacing) !&
      hash(textLineSpacing)
  h = !$h
  var layout = textLayoutCache.getOrDefault(h)
  if not layout.built and text.len > 0:
    var quads: seq[GlyphQuad]
    let scale = fontSize / f.baseSize.float32
    let tw = f.texture.width.float32
    let th = f.texture.height.float32
    var cx = 0.0'f32
    var baseline = f.internalAscent * scale
    var prevCp = -1
    for cp in codepointsOf(text):
      if cp == '\n'.ord:
        cx = 0
        baseline += fontSize + textLineSpacing.float32
        prevCp = -1
        continue
      if prevCp >= 0:
        cx += kernAmount(f, prevCp, cp).float32 * scale
      prevCp = cp
      let g = glyphFor(f, cp)
      let rec = g.internalRec
      if rec.width > 0 and rec.height > 0:
        let x0 = cx + g.offsetX.float32 * scale
        let y0 = baseline + g.offsetY.float32 * scale
        let q: GlyphQuad = (x0, y0, x0 + rec.width * scale,
                 y0 + rec.height * scale,
                 rec.x / tw, rec.y / th,
                 (rec.x + rec.width) / tw,
                 (rec.y + rec.height) / th)
        quads.add q
        if not layout.hasBounds:
          layout.hasBounds = true
          layout.bounds = rect(min(q.x0, q.x1), min(q.y0, q.y1),
                               abs(q.x1 - q.x0), abs(q.y1 - q.y0))
        else:
          let loX = min(layout.bounds.x, min(q.x0, q.x1))
          let loY = min(layout.bounds.y, min(q.y0, q.y1))
          let hiX = max(layout.bounds.x + layout.bounds.width,
                        max(q.x0, q.x1))
          let hiY = max(layout.bounds.y + layout.bounds.height,
                        max(q.y0, q.y1))
          layout.bounds = rect(loX, loY, hiX - loX, hiY - loY)
      cx += g.internalAdvance * scale + spacing
    layout.quads = quads
    layout.built = true
    if textLayoutCache.len >= 512: textLayoutCache.clear()
    textLayoutCache[h] = layout
  if not layout.hasBounds:
    return # no glyph quads (empty/space-only): nothing to draw
  if not visible2dPrecheck(rect(position.x + layout.bounds.x,
      position.y + layout.bounds.y, layout.bounds.width,
      layout.bounds.height)):
    return
  batchBegin(pkTri, if f.internalAlphaTex: tkAlpha else: tkColor,
             f.texture.internalTex, f.texture.internalSampler,
             slim = true, quad = true)
  for q in layout.quads:
    if visible2d(rect(position.x + q.x0, position.y + q.y0,
                      q.x1 - q.x0, q.y1 - q.y0)):
      quad2dUv(vec2(position.x + q.x0, position.y + q.y0),
               vec2(position.x + q.x1, position.y + q.y0),
               vec2(position.x + q.x1, position.y + q.y1),
               vec2(position.x + q.x0, position.y + q.y1), tint,
               [vec2(q.u0, q.v0), vec2(q.u1, q.v0),
                vec2(q.u1, q.v1), vec2(q.u0, q.v1)])

proc DrawText*(text: string, posX, posY, fontSize: int, color: Color) =
  ## Draw text (using default font).
  DrawTextEx(GetFontDefault(), text, vec2(posX.float32, posY.float32),
             fontSize.float32, 1, color)

proc DrawTextPro*(font: Font, text: string, position, origin: Vector2,
                  rotation, fontSize, spacing: float32, tint: Color) =
  ## Draw text using Font and pro parameters (rotation).
  ## Implementation: draws with an offset DrawTextEx when rotation==0;
  ## with rotation, uses an equivalent Camera2D around the point.
  if rotation == 0:
    DrawTextEx(font, text, position - origin, fontSize, spacing, tint)
    return
  # Camera2D with offset=position, target=position+origin... the desired
  # transform: p' = position + R(rotation)*(p - origin), where p is the
  # position of the text drawn at (0,0). With Camera2D: p' = offset +
  # R(rot)*(p - target). So offset=position, target=origin, zoom=1.
  cam2dStack.add Camera2D(offset: position, target: origin,
                         rotation: rotation, zoom: 1)
  DrawTextEx(font, text, vec2(0, 0), fontSize, spacing, tint)
  cam2dStack.setLen(cam2dStack.len - 1)

proc DrawTextCodepoint*(font: Font, codepoint: int, position: Vector2,
                        fontSize: float32, tint: Color) =
  ## Draw one character (codepoint).
  drawCodepoints(font, [codepoint], position, fontSize, 0, tint)

proc DrawTextCodepoints*(font: Font, codepoints: openArray[int],
                         position: Vector2, fontSize, spacing: float32,
                         tint: Color) =
  ## Draw multiple characters (codepoints). '\n' starts a new line,
  ## honouring SetTextLineSpacing.
  drawCodepoints(font, codepoints, position, fontSize, spacing, tint)

proc DrawFPS*(posX, posY: int) =
  ## Draw current FPS. Formatted into a stack buffer: no string
  ## or codepoint allocation per frame.
  var buf: array[24, char]
  var n = 0
  for c in "FPS: ":
    buf[n] = c; inc n
  var value = fps
  if value < 0:
    buf[n] = '-'; inc n
    value = -value
  var digits: array[12, char]
  var d = 0
  if value == 0:
    digits[d] = '0'; inc d
  while value > 0:
    digits[d] = char('0'.ord + value mod 10); inc d
    value = value div 10
  while d > 0:
    dec d
    buf[n] = digits[d]; inc n
  drawGlyphRun(GetFontDefault(), vec2(posX.float32, posY.float32),
               20, 1, LIME, codepointsOf(buf.toOpenArray(0, n - 1)))

# ------------------------------------------------- image font (XNA style)
proc imagePixelsRgba(image: Image): seq[uint8] =
  ## Base level of an uncompressed 8/16-bit image as RGBA8 bytes;
  ## empty for invalid, float or compressed formats. (images.nim
  ## has the general converter, but it imports this module, so the
  ## formats an image font realistically uses are handled here.)
  if image.width <= 0 or image.height <= 0:
    return @[]
  let count = image.width * image.height
  proc need(bytesPerPixel: int): bool =
    image.data.len >= count * bytesPerPixel
  result = newSeq[uint8](count * 4)
  case image.format
  of PIXELFORMAT_UNCOMPRESSED_GRAYSCALE.ord:
    if not need(1): return @[]
    for i in 0 ..< count:
      let v = image.data[i]
      result[i * 4] = v; result[i * 4 + 1] = v
      result[i * 4 + 2] = v; result[i * 4 + 3] = 255
  of PIXELFORMAT_UNCOMPRESSED_GRAY_ALPHA.ord:
    if not need(2): return @[]
    for i in 0 ..< count:
      let v = image.data[i * 2]
      result[i * 4] = v; result[i * 4 + 1] = v
      result[i * 4 + 2] = v; result[i * 4 + 3] = image.data[i * 2 + 1]
  of PIXELFORMAT_UNCOMPRESSED_R5G6B5.ord:
    if not need(2): return @[]
    for i in 0 ..< count:
      let p = image.data[i * 2].uint16 or
              (image.data[i * 2 + 1].uint16 shl 8)
      result[i * 4] = uint8(((p shr 11) and 0x1F) * 255 div 31)
      result[i * 4 + 1] = uint8(((p shr 5) and 0x3F) * 255 div 63)
      result[i * 4 + 2] = uint8((p and 0x1F) * 255 div 31)
      result[i * 4 + 3] = 255
  of PIXELFORMAT_UNCOMPRESSED_R8G8B8.ord:
    if not need(3): return @[]
    for i in 0 ..< count:
      result[i * 4] = image.data[i * 3]
      result[i * 4 + 1] = image.data[i * 3 + 1]
      result[i * 4 + 2] = image.data[i * 3 + 2]
      result[i * 4 + 3] = 255
  of PIXELFORMAT_UNCOMPRESSED_R5G5B5A1.ord:
    if not need(2): return @[]
    for i in 0 ..< count:
      let p = image.data[i * 2].uint16 or
              (image.data[i * 2 + 1].uint16 shl 8)
      result[i * 4] = uint8(((p shr 11) and 0x1F) * 255 div 31)
      result[i * 4 + 1] = uint8(((p shr 6) and 0x1F) * 255 div 31)
      result[i * 4 + 2] = uint8(((p shr 1) and 0x1F) * 255 div 31)
      result[i * 4 + 3] = if (p and 1) != 0: 255'u8 else: 0'u8
  of PIXELFORMAT_UNCOMPRESSED_R4G4B4A4.ord:
    if not need(2): return @[]
    for i in 0 ..< count:
      let p = image.data[i * 2].uint16 or
              (image.data[i * 2 + 1].uint16 shl 8)
      result[i * 4] = uint8(((p shr 12) and 0xF) * 17)
      result[i * 4 + 1] = uint8(((p shr 8) and 0xF) * 17)
      result[i * 4 + 2] = uint8(((p shr 4) and 0xF) * 17)
      result[i * 4 + 3] = uint8((p and 0xF) * 17)
  of PIXELFORMAT_UNCOMPRESSED_R8G8B8A8.ord:
    if not need(4): return @[]
    result = image.data[0 ..< count * 4]
  else:
    return @[]

proc LoadFontFromImage*(image: Image, key: Color,
                        firstChar: int): Font =
  ## Load font from Image (XNA style): glyphs are separated by
  ## `key`-colored spacing. The key color border at the top-left
  ## gives the character/line spacing, the first glyph column
  ## gives the character height, and glyphs are scanned left to
  ## right, top to bottom, starting at codepoint `firstChar` (at
  ## most 256 glyphs). Key pixels become transparent; glyph colors
  ## are kept and multiplied by the DrawText tint. On a malformed
  ## image the default font is returned, as in raylib. Load it
  ## after InitWindow to draw with it (the atlas texture is only
  ## uploaded when the GPU is ready, as in raylib); glyph data and
  ## ExportFontAsCode work either way.
  var pixels = imagePixelsRgba(image)
  if pixels.len == 0:
    logMsg("LoadFontFromImage: unsupported or invalid image format " &
           $image.format)
    return GetFontDefault()
  proc pixelAt(x, y: int): Color =
    let i = (y * image.width + x) * 4
    Color(r: pixels[i], g: pixels[i + 1], b: pixels[i + 2],
          a: pixels[i + 3])
  # Character/line spacing: first non-key pixel, scanning rows.
  var charSpacing = 0
  var lineSpacing = 0
  block findSpacing:
    for y in 0 ..< image.height:
      for x in 0 ..< image.width:
        if pixelAt(x, y) != key:
          charSpacing = x
          lineSpacing = y
          break findSpacing
  if charSpacing == 0 or lineSpacing == 0:
    logMsg("LoadFontFromImage: no key-color border found")
    return GetFontDefault()
  # Character height: first glyph column down to the next key row.
  var charHeight = 0
  while lineSpacing + charHeight < image.height and
      pixelAt(charSpacing, lineSpacing + charHeight) != key:
    inc charHeight
  if charHeight == 0:
    return GetFontDefault()
  # Scan glyph rectangles.
  const MaxGlyphsFromImage = 256
  var recs: seq[Rectangle]
  var line = 0
  while lineSpacing + line * (charHeight + lineSpacing) <
        image.height and recs.len < MaxGlyphsFromImage:
    let y = lineSpacing + line * (charHeight + lineSpacing)
    var x = charSpacing
    while x < image.width and pixelAt(x, y) != key and
        recs.len < MaxGlyphsFromImage:
      var charWidth = 0
      while x + charWidth < image.width and
          pixelAt(x + charWidth, y) != key:
        inc charWidth
      recs.add rect(x.float32, y.float32, charWidth.float32,
                    charHeight.float32)
      x += charWidth + charSpacing
    inc line
  if recs.len == 0:
    logMsg("LoadFontFromImage: no glyphs found")
    return GetFontDefault()
  # Remove the key color (transparent) to avoid scaling artifacts.
  for i in 0 ..< image.width * image.height:
    if Color(r: pixels[i * 4], g: pixels[i * 4 + 1],
             b: pixels[i * 4 + 2], a: pixels[i * 4 + 3]) == key:
      pixels[i * 4] = 0; pixels[i * 4 + 1] = 0
      pixels[i * 4 + 2] = 0; pixels[i * 4 + 3] = 0
  result = Font(baseSize: charHeight, glyphCount: recs.len,
                glyphPadding: 0,
                internalAscent: charHeight.float32,
                internalAlphaTex: false)
  result.texture = Texture2D(id: nextTexId, width: image.width,
    height: image.height, mipmaps: 1,
    format: PIXELFORMAT_UNCOMPRESSED_R8G8B8A8.ord,
    internalFilter: TEXTURE_FILTER_POINT.ord,
    internalWrap: TEXTURE_WRAP_CLAMP.ord)
  inc nextTexId
  fontAtlasRegistry.add FontAtlasData(texId: result.texture.id,
    width: image.width, height: image.height,
    format: PIXELFORMAT_UNCOMPRESSED_R8G8B8A8.ord, pixels: pixels)
  if ready:
    let tex = createGpuTexture(image.width, image.height,
      GPU_TEXTUREFORMAT_R8G8B8A8_UNORM,
      GPU_TEXTUREUSAGE_SAMPLER.uint32)
    result.texture.internalTex = cast[pointer](tex)
    result.texture.internalSampler = samplerFor(
      result.texture.internalFilter, result.texture.internalWrap)
    if tex != nil:
      uploadPixels(tex, addr pixels[0], image.width, image.height, 4)
  for i, rec in recs:
    result.glyphs.add GlyphInfo(value: firstChar + i, offsetX: 0,
      offsetY: -charHeight, advanceX: rec.width.int,
      internalRec: rec, internalAdvance: rec.width)

# ------------------------------------------------------ export as code
proc downloadFontAtlas(font: Font):
    tuple[width, height, format: int, pixels: seq[uint8]] =
  ## Atlas pixels for ExportFontAsCode: CPU copy when registered
  ## (image fonts), otherwise a GPU download (grayscale for alpha
  ## atlases, RGBA8 for color atlases).
  for entry in fontAtlasRegistry:
    if entry.texId == font.texture.id:
      return (entry.width, entry.height, entry.format, entry.pixels)
  if font.texture.internalTex == nil or not ready:
    return (0, 0, 0, @[])
  let grayscale = font.internalAlphaTex or
    font.texture.format == PIXELFORMAT_UNCOMPRESSED_GRAYSCALE.ord
  let bpp = if grayscale: 1 else: 4
  let w = font.texture.width
  let h = font.texture.height
  let size = (w * h * bpp).uint32
  var tbInfo = GPUTransferBufferCreateInfo(
    usage: GPU_TRANSFERBUFFERUSAGE_DOWNLOAD, size: size)
  let tb = createGPUTransferBuffer(device, addr tbInfo)
  let c = acquireGPUCommandBuffer(device)
  let copy = beginGPUCopyPass(c)
  var src = GPUTextureRegion(
    texture: cast[ptr GPUTexture](font.texture.internalTex),
    w: w.uint32, h: h.uint32, d: 1)
  var dst = GPUTextureTransferInfo(
    transferBuffer: cast[ptr GPUTransferBuffer](tb),
    pixelsPerRow: w.uint32, rowsPerLayer: h.uint32)
  downloadFromGPUTexture(copy, addr src, addr dst)
  endGPUCopyPass(copy)
  let fence = submitGPUCommandBufferAndAcquireFence(c)
  var fences = [fence]
  discard waitForGPUFences(device, true, fences)
  releaseGPUFence(device, fence)
  let mapped = mapGPUTransferBuffer(device, tb, false)
  var pixels = newSeq[uint8](size.int)
  copyMem(addr pixels[0], mapped, size.int)
  unmapGPUTransferBuffer(device, tb)
  releaseGPUTransferBuffer(device, tb)
  (w, h, if grayscale: PIXELFORMAT_UNCOMPRESSED_GRAYSCALE.ord
         else: PIXELFORMAT_UNCOMPRESSED_R8G8B8A8.ord, pixels)

proc textToPascal(text: string): string =
  var capitalizeNext = true
  for ch in text:
    if ch in {'a'..'z', 'A'..'Z', '0'..'9'}:
      result.add(if capitalizeNext: ch.toUpperAscii
                 else: ch)
      capitalizeNext = false
    else:
      capitalizeNext = true
  if result.len == 0:
    result = "Font"
  elif result[0] in {'0'..'9'}:
    result = "Font" & result

proc ExportFontAsCode*(font: Font, fileName: string): bool =
  ## Export font as code file, returns true on success. Writes a C
  ## header in raylib's FontAsCode format: the atlas pixels
  ## DEFLATE-compressed (CompressData) as `fontData_<Name>`, glyph
  ## rectangles, glyph info and a `LoadFont_<Name>()` loader. Note
  ## rayndl's CompressData emits a zlib stream, which rayndl's
  ## DecompressData (and raylib up to 5.0) reads; raylib 5.5's
  ## raw-DEFLATE DecompressData does not. The file is written
  ## through SaveFileText, so a SetSaveFileTextCallback applies.
  if not IsFontValid(font):
    logMsg("ExportFontAsCode: invalid font")
    return false
  let (atlasW, atlasH, atlasFormat, pixels) = downloadFontAtlas(font)
  if pixels.len == 0:
    logMsg("ExportFontAsCode: no atlas pixels available")
    return false
  let name = textToPascal(GetFileNameWithoutExt(fileName))
  let upperName = name.toUpperAscii
  let compressed = CompressData(pixels)
  var txt = "////////////////////////////////////////////////////////////////////////////////////////\n" &
    "// FontAsCode exporter v1.0 - Font data exported as an array of bytes                 //\n" &
    "// more info and bugs-report:  github.com/raysan5/raylib                              //\n" &
    "// feedback and support:       ray[at]raylib.com                                      //\n" &
    "////////////////////////////////////////////////////////////////////////////////////////\n\n"
  txt &= "#define COMPRESSED_DATA_SIZE_FONT_" & upperName & " " &
         $compressed.len & "\n\n"
  txt &= "// Font image pixels data compressed (DEFLATE, zlib stream)\n"
  txt &= "// NOTE: Requires DecompressData() to uncompress\n"
  txt &= "static unsigned char fontData_" & name &
         "[COMPRESSED_DATA_SIZE_FONT_" & upperName & "] = { "
  for i, byte in compressed:
    if i > 0:
      txt &= (if i mod 20 == 0: ",\n    " else: ", ")
    txt &= "0x" & toHex(byte.int, 2).toLowerAscii
  txt &= " };\n\n"
  txt &= "// Font characters rectangles data\n"
  txt &= "static Rectangle fontRecs_" & name & "[" &
         $font.glyphCount & "] = {\n"
  for i in 0 ..< font.glyphCount:
    let rec = font.glyphs[i].internalRec
    txt &= "    { " & $int(rec.x) & ", " & $int(rec.y) & ", " &
           $int(rec.width) & " , " & $int(rec.height) & " },\n"
  txt &= "};\n\n"
  txt &= "// Font glyphs info data\n"
  txt &= "// NOTE: No glyphs.image data provided\n"
  txt &= "static GlyphInfo fontGlyphs_" & name & "[" &
         $font.glyphCount & "] = {\n"
  for i in 0 ..< font.glyphCount:
    let glyph = font.glyphs[i]
    txt &= "    { " & $glyph.value & ", " & $glyph.offsetX & ", " &
           $glyph.offsetY & ", " & $glyph.advanceX & ", { 0 }},\n"
  txt &= "};\n\n"
  txt &= "// Font loading function: " & name & "\n"
  txt &= "static Font LoadFont_" & name & "(void)\n{\n"
  txt &= "    Font font = { 0 };\n\n"
  txt &= "    font.baseSize = " & $font.baseSize & ";\n"
  txt &= "    font.glyphCount = " & $font.glyphCount & ";\n"
  txt &= "    font.glyphPadding = " & $font.glyphPadding & ";\n\n"
  txt &= "    // Custom font loading\n"
  txt &= "    // NOTE: Compressed font image data (DEFLATE), it requires DecompressData() function\n"
  txt &= "    int fontDataSize_" & name & " = 0;\n"
  txt &= "    unsigned char *data = DecompressData(fontData_" & name &
         ", COMPRESSED_DATA_SIZE_FONT_" & upperName &
         ", &fontDataSize_" & name & ");\n"
  txt &= "    Image imFont = { data, " & $atlasW & ", " & $atlasH &
         ", 1, " & $atlasFormat & " };\n\n"
  txt &= "    // Load texture from image\n"
  txt &= "    font.texture = LoadTextureFromImage(imFont);\n"
  txt &= "    UnloadImage(imFont);  // Uncompressed data can be unloaded from memory\n\n"
  txt &= "    // Assign glyph recs and info data directly\n"
  txt &= "    // WARNING: This font data must not be unloaded\n"
  txt &= "    font.recs = fontRecs_" & name & ";\n"
  txt &= "    font.glyphs = fontGlyphs_" & name & ";\n\n"
  txt &= "    return font;\n"
  txt &= "}\n"
  result = SaveFileText(fileName, txt)
  if result:
    TraceLog(LOG_INFO, "FILEIO: [%s] Font as code exported successfully",
             fileName)
  else:
    TraceLog(LOG_WARNING, "FILEIO: [%s] Failed to export font as code",
             fileName)
