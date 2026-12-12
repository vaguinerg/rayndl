## text.nim — fontes e texto, API do raylib.
## Fonte padrao: procura uma fonte do sistema por plataforma e rasteriza
## um atlas com a stb_truetype vendorizada (dominio publico). Sem fonte
## do sistema, cai para uma fonte bitmap 3x5 embutida (maiusculas e
## digitos) para nunca ficar sem texto.

import std/[math, os, strutils, unicode]
import ./types
import sdl3 except Color, GamepadButton, GamepadAxis, Texture, BlendMode, PixelFormat
import ./backend

{.compile: "vendor/stb_truetype_impl.c".}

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
  AlignedQuad {.bycopy.} = object
    x0, y0, s0, t0, x1, y1, s1, t1: cfloat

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
  var fallback = ""
  for dir in dirs:
    if not dirExists(dir): continue
    for path in walkDirRec(dir):
      let lower = path.toLowerAscii
      if not (lower.endsWith(".ttf") or lower.endsWith(".otf")): continue
      if fallback.len == 0: fallback = path
      for hint in ["roboto", "notosans", "droidsans", "dejavusans",
                   "liberationsans", "segoeui", "arial", "helvetica"]:
        if hint in lower and "bold" notin lower and
           "italic" notin lower and "condensed" notin lower:
          return path
  fallback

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
  if tex != nil:
    uploadPixels(tex, unsafeAddr pixels[0], w, h, 1)

proc loadFontFromData(data: string, fontSize: int,
                      codepoints: openArray[int]): Font =
  var cps: seq[int]
  if codepoints.len > 0:
    cps = @codepoints
  else:
    for cp in 32 .. 126: cps.add cp
  var packed = newSeq[PackedChar](cps.len)
  var cpInts = newSeq[cint](cps.len)
  for i, cp in cps: cpInts[i] = cp.cint
  var atlasW = 512
  var atlasH = 512
  var pixels: seq[uint8]
  var ok = false
  while atlasW <= 2048 and not ok:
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
    logMsg("LoadFont: nao coube no atlas")
    return Font()
  var ascent, descent, lineGap: cfloat
  getScaledFontVMetrics(cast[ptr uint8](unsafeAddr data[0]), 0,
                        fontSize.cfloat, addr ascent, addr descent,
                        addr lineGap)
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

# ------------------------------------------------------ fonte bitmap 3x5
const Glyph3x5: array[char, string] = block:
  var t: array[char, string]
  for c in char.low .. char.high: t[c] = "000000000000000"
  t['A'] = "010101111101101"; t['B'] = "110101110101110"
  t['C'] = "011100100100011"; t['D'] = "110101101101110"
  t['E'] = "111100110100111"; t['F'] = "111100110100100"
  t['G'] = "011100101101011"; t['H'] = "101101111101101"
  t['I'] = "111010010010111"; t['J'] = "001001001101010"
  t['K'] = "101101110101101"; t['L'] = "100100100100111"
  t['M'] = "101111111101101"; t['N'] = "101111111111101"
  t['O'] = "010101101101010"; t['P'] = "110101110100100"
  t['Q'] = "010101101010001"; t['R'] = "110101110101101"
  t['S'] = "011100010001110"; t['T'] = "111010010010010"
  t['U'] = "101101101101111"; t['V'] = "101101101101010"
  t['W'] = "101101111111101"; t['X'] = "101101010101101"
  t['Y'] = "101101010010010"; t['Z'] = "111001010100111"
  t['0'] = "111101101101111"; t['1'] = "010110010010111"
  t['2'] = "111001111100111"; t['3'] = "111001011001111"
  t['4'] = "101101111001001"; t['5'] = "111100111001111"
  t['6'] = "111100111101111"; t['7'] = "111001001010010"
  t['8'] = "111101111101111"; t['9'] = "111101111001111"
  t[' '] = "000000000000000"; t['.'] = "000000000000010"
  t[','] = "000000000010100"; t[':'] = "000010000010000"
  t['-'] = "000000111000000"; t['+'] = "000010111010000"
  t['/'] = "001001010100100"; t['('] = "001010010010001"
  t[')'] = "100010010010100"; t['!'] = "010010010000010"
  t['?'] = "110001011000010"; t['%'] = "101001010100101"
  t['='] = "000111000111000"; t['<'] = "001010100010001"
  t['>'] = "100010001010100"; t['_'] = "000000000000111"
  t

proc loadBitmapFallbackFont(): Font =
  ## Atlas 128x64: cada glifo 3x5 com 1px de margem (celula 4x6).
  let atlasW = 128
  let atlasH = 64
  var pixels = newSeq[uint8](atlasW * atlasH)
  result = Font(baseSize: 5, glyphPadding: 1, internalAscent: 5,
                internalAlphaTex: true)
  var idx = 0
  for cp in 32 .. 126:
    let ch = if cp >= 'a'.ord and cp <= 'z'.ord: char(cp - 32)
             else: char(cp)
    let bits = Glyph3x5[ch]
    let cx = (idx mod 32) * 4
    let cy = (idx div 32) * 6
    for row in 0 ..< 5:
      for col in 0 ..< 3:
        if bits[row * 3 + col] == '1':
          pixels[(cy + row) * atlasW + cx + col] = 255
    result.glyphs.add GlyphInfo(value: cp, offsetX: 0, offsetY: -5,
      advanceX: 4, internalRec: rect(cx.float32, cy.float32, 3, 5),
      internalAdvance: 4)
    inc idx
  result.glyphCount = result.glyphs.len
  result.texture = uploadAtlas(pixels, atlasW, atlasH)

var defaultFont: Font
var defaultFontLoaded: bool

proc GetFontDefault*(): Font =
  if defaultFontLoaded: return defaultFont
  if not ready: return Font()
  let path = findSystemFont()
  if path.len > 0:
    try:
      let data = readFile(path)
      defaultFont = loadFontFromData(data, 32, [])
      if defaultFont.glyphCount > 0:
        logMsg("fonte padrao: " & path)
    except IOError:
      discard
  if defaultFont.glyphCount == 0:
    logMsg("fonte padrao: nenhuma fonte do sistema, usando bitmap 3x5")
    defaultFont = loadBitmapFallbackFont()
  defaultFont.internalIsDefault = true
  defaultFontLoaded = true
  defaultFont

proc LoadFontEx*(fileName: string, fontSize: int,
                 codepoints: openArray[int]): Font =
  try:
    let data = readFile(fileName)
    result = loadFontFromData(data, fontSize, codepoints)
  except IOError:
    logMsg("LoadFontEx falhou: " & fileName)
    result = Font()

proc LoadFont*(fileName: string): Font =
  LoadFontEx(fileName, 32, [])

proc UnloadFont*(font: Font) =
  if font.internalIsDefault: return
  if font.texture.internalTex != nil:
    releaseGPUTexture(device, cast[GPUTexture](font.texture.internalTex))
proc IsFontReady*(font: Font): bool = font.glyphCount > 0

proc glyphFor(font: Font, cp: int): GlyphInfo =
  for g in font.glyphs:
    if g.value == cp: return g
  for g in font.glyphs:
    if g.value == '?'.ord: return g
  GlyphInfo(value: cp, internalAdvance: font.baseSize.float32 / 2)

proc MeasureTextEx*(font: Font, text: string, fontSize,
                    spacing: float32): Vector2 =
  let f = if font.glyphCount > 0: font else: GetFontDefault()
  if f.baseSize == 0: return vec2(0, 0)
  let scale = fontSize / f.baseSize.float32
  var maxW = 0.0'f32
  var lineW = 0.0'f32
  var lines = 1
  var first = true
  for rune in text.runes:
    let cp = rune.int
    if cp == '\n'.ord:
      maxW = max(maxW, lineW)
      lineW = 0
      inc lines
      first = true
      continue
    if not first: lineW += spacing
    first = false
    lineW += glyphFor(f, cp).internalAdvance * scale
  maxW = max(maxW, lineW)
  vec2(maxW, fontSize * lines.float32)

proc MeasureText*(text: string, fontSize: int): int =
  int(MeasureTextEx(GetFontDefault(), text, fontSize.float32, 1).x + 0.5)

proc DrawTextEx*(font: Font, text: string, position: Vector2,
                 fontSize, spacing: float32, tint: Color) =
  let f = if font.glyphCount > 0: font else: GetFontDefault()
  if f.baseSize == 0 or f.texture.internalTex == nil: return
  let scale = fontSize / f.baseSize.float32
  let tw = f.texture.width.float32
  let th = f.texture.height.float32
  var cx = position.x
  var baseline = position.y + f.internalAscent * scale
  batchBegin(pkTri, tkAlpha, f.texture.internalTex,
             f.texture.internalSampler)
  for rune in text.runes:
    let cp = rune.int
    if cp == '\n'.ord:
      cx = position.x
      baseline += fontSize
      continue
    let g = glyphFor(f, cp)
    let rec = g.internalRec
    if rec.width > 0 and rec.height > 0:
      let x0 = cx + g.offsetX.float32 * scale
      let y0 = baseline + g.offsetY.float32 * scale
      let x1 = x0 + rec.width * scale
      let y1 = y0 + rec.height * scale
      let u0 = rec.x / tw
      let v0 = rec.y / th
      let u1 = (rec.x + rec.width) / tw
      let v1 = (rec.y + rec.height) / th
      vert2d(vec2(x0, y0), tint, vec2(u0, v0))
      vert2d(vec2(x1, y0), tint, vec2(u1, v0))
      vert2d(vec2(x1, y1), tint, vec2(u1, v1))
      vert2d(vec2(x0, y0), tint, vec2(u0, v0))
      vert2d(vec2(x1, y1), tint, vec2(u1, v1))
      vert2d(vec2(x0, y1), tint, vec2(u0, v1))
    cx += g.internalAdvance * scale + spacing

proc DrawText*(text: string, posX, posY, fontSize: int, color: Color) =
  DrawTextEx(GetFontDefault(), text, vec2(posX.float32, posY.float32),
             fontSize.float32, 1, color)

proc DrawTextPro*(font: Font, text: string, position, origin: Vector2,
                  rotation, fontSize, spacing: float32, tint: Color) =
  ## Rotaciona em torno de position-origin (aproximacao via Camera2D
  ## temporaria nao e possivel aqui; aplica transformacao manual).
  ## Implementacao: desenha com DrawTextEx deslocado quando rotation==0;
  ## com rotacao, usa uma Camera2D equivalente ao redor do ponto.
  if rotation == 0:
    DrawTextEx(font, text, position - origin, fontSize, spacing, tint)
    return
  # Camera2D com offset=position, target=position+origin... a transformacao
  # desejada: p' = position + R(rotation)*(p - origin) onde p e a posicao
  # do texto desenhado em (0,0). Com Camera2D: p' = offset + R(rot)*(p -
  # target). Logo offset=position, target=origin, zoom=1.
  cam2dStack.add Camera2D(offset: position, target: origin,
                         rotation: rotation, zoom: 1)
  DrawTextEx(font, text, vec2(0, 0), fontSize, spacing, tint)
  cam2dStack.setLen(cam2dStack.len - 1)

proc DrawTextCodepoint*(font: Font, codepoint: int, position: Vector2,
                        fontSize: float32, tint: Color) =
  DrawTextEx(font, $Rune(codepoint), position, fontSize, 0, tint)

proc DrawFPS*(posX, posY: int) =
  DrawText("FPS: " & $fps, posX, posY, 20, LIME)
