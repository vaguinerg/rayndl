## test_text — text module tests: Text* string utils, UTF-8
## codepoints, font data/atlas from a system TTF read at runtime,
## and (when a GPU driver is available) a DrawTextCodepoints pixel
## check. Without a GPU the pixel part prints SKIP.
## Run: nim c -r tests/test_text.nim

import std/[os, strformat, strutils]
import rayndl
import rayndl/textutils

var failures = 0
var checks = 0
proc check(cond: bool, name: string) =
  inc checks
  if cond:
    echo "  ok: ", name
  else:
    inc failures
    echo "  FAILED: ", name

echo "== Text* string utils =="
var dst = ""
check(TextCopy(dst, "hello") == 5 and dst == "hello", "TextCopy")
check(TextIsEqual("abc", "abc") and not TextIsEqual("abc", "abd"),
      "TextIsEqual")
check(TextLength("hello") == 5 and TextLength("") == 0, "TextLength")
check(TextFormat("%s: %d (%.1f%%)", "fps", 60, 99.95) ==
      "fps: 60 (100.0%)", "TextFormat %s %d %.1f %%")
check(TextFormat("[%5d|%-5d|%05d|%+d]", 42, 42, 42, 42) ==
      "[   42|42   |00042|+42]", "TextFormat width/flags")
check(TextFormat("%x %X %#x %o %c", 255, 255, 255, 8, 'A') ==
      "ff FF 0xff 10 A", "TextFormat %x %X %#x %o %c")
check(TextFormat("%.3s %g %e", "abcdef", 0.0000123, 12345.0) ==
      "abc 1.23e-05 1.234500e+04", "TextFormat %.3s %g %e")
check(TextFormat("no args") == "no args", "TextFormat plain")
check(TextSubtext("hello world", 6, 5) == "world", "TextSubtext")
check(TextSubtext("hello", 3, 99) == "lo" and
      TextSubtext("hello", 99, 2) == "", "TextSubtext clamped")
check(TextReplace("aaa bbb aaa", "aaa", "x") == "x bbb x",
      "TextReplace")
check(TextReplace("abc", "", "x") == "abc", "TextReplace empty")
check(TextInsert("hello", "XX", 2) == "heXXllo", "TextInsert")
check(TextInsert("hello", "!", 99) == "hello!", "TextInsert clamped")
check(TextJoin(["a", "b", "c"], ", ") == "a, b, c", "TextJoin")
check(TextJoin(["a", "b", "c"], 2, "-") == "a-b",
      "TextJoin with count")
check(TextSplit("a,b,,c", ',') == @["a", "b", "", "c"], "TextSplit")
var splitCount = 0
check(TextSplit("x;y", ';', splitCount) == @["x", "y"] and
      splitCount == 2, "TextSplit with count")
var appended = "hello     "
var pos = 5
TextAppend(appended, " world", pos)
check(appended == "hello world" and pos == 11, "TextAppend")
var grown = "ab"
var pos2 = 2
TextAppend(grown, "cd", pos2)
check(grown == "abcd" and pos2 == 4, "TextAppend grows")
check(TextFindIndex("hello world", "world") == 6 and
      TextFindIndex("hello", "z") == -1, "TextFindIndex")
check(TextToUpper("Hello, World!") == "HELLO, WORLD!", "TextToUpper")
check(TextToLower("Hello, World!") == "hello, world!", "TextToLower")
check(TextToPascal("hello_world") == "HelloWorld", "TextToPascal")
check(TextToSnake("helloWorld") == "hello_world", "TextToSnake")
check(TextToSnake("HelloWorld") == "hello_world",
      "TextToSnake leading capital")
check(TextToCamel("hello_world") == "helloWorld", "TextToCamel")
check(TextToInteger("123abc") == 123 and TextToInteger("-42") == -42 and
      TextToInteger("+7") == 7 and TextToInteger("abc") == 0,
      "TextToInteger")
check(abs(TextToFloat("3.25xyz") - 3.25'f32) < 0.001 and
      abs(TextToFloat("-0.5") + 0.5'f32) < 0.001 and
      TextToFloat("10") == 10.0'f32, "TextToFloat")

echo "== UTF-8 codepoints =="
let accented = "ação" # a, c-cedilla, a-tilde, o
check(GetCodepointCount(accented) == 4, "GetCodepointCount accents")
check(LoadCodepoints(accented) == @[97, 231, 227, 111],
      "LoadCodepoints accents")
check(LoadUTF8([97, 231, 227, 111]) == accented, "LoadUTF8 accents")
let emoji = "a😀b" # U+1F600, 4 bytes
check(GetCodepointCount(emoji) == 3, "GetCodepointCount emoji")
check(LoadCodepoints(emoji) == @[97, 0x1F600, 98],
      "LoadCodepoints emoji")
check(LoadUTF8(LoadCodepoints(emoji)) == emoji, "UTF-8 roundtrip emoji")
var cpSize = 0
check(GetCodepoint("çx", cpSize) == 231 and cpSize == 2,
      "GetCodepoint 2-byte")
check(GetCodepointNext("😀x", cpSize) == 0x1F600 and cpSize == 4,
      "GetCodepointNext 4-byte")
check(GetCodepoint("a", cpSize) == 97 and cpSize == 1,
      "GetCodepoint ASCII")
check(GetCodepointPrevious("abç", cpSize) == 231 and cpSize == 2,
      "GetCodepointPrevious accent")
check(GetCodepointPrevious("a😀", cpSize) == 0x1F600 and cpSize == 4,
      "GetCodepointPrevious emoji")
check(GetCodepointPrevious("", cpSize) == 0x3f and cpSize == 0,
      "GetCodepointPrevious empty")
var utf8Size = 0
check(CodepointToUTF8(231, utf8Size) == "ç" and utf8Size == 2,
      "CodepointToUTF8 accent")
check(CodepointToUTF8(0x1F600) == "😀", "CodepointToUTF8 emoji")
check(CodepointToUTF8(0x110000) == "?", "CodepointToUTF8 invalid")
let invalid = "\xC3\x28" # truncated 2-byte sequence then '('
check(GetCodepoint(invalid, cpSize) == 0x3f, "GetCodepoint invalid -> ?")
var utf8Text = LoadUTF8([65, 66])
UnloadUTF8(utf8Text)
check(utf8Text == "", "UnloadUTF8")
var cps = LoadCodepoints("abc")
UnloadCodepoints(cps)
check(cps.len == 0, "UnloadCodepoints")
var loadCount = 0
check(LoadCodepoints("ação", loadCount).len == 4 and loadCount == 4,
      "LoadCodepoints with count")

echo "== font data / atlas (system TTF, no GPU) =="
proc findTestFont(): string =
  for candidate in ["/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
                    "/usr/share/fonts/truetype/liberation/" &
                      "LiberationSans-Regular.ttf",
                    "/system/fonts/Roboto-Regular.ttf",
                    "/System/Library/Fonts/Helvetica.ttc"]:
    if fileExists(candidate): return candidate
  for dir in ["/usr/share/fonts", "/system/fonts"]:
    if dirExists(dir):
      for path in walkDirRec(dir):
        if path.toLowerAscii.endsWith(".ttf"): return path
  ""

let fontPath = findTestFont()
if fontPath.len == 0:
  echo "  SKIP: no system TTF found for font data tests"
else:
  echo "  font: ", fontPath
  let fontData = readFile(fontPath)
  var glyphs = LoadFontData(fontData, 32, [], FONT_DEFAULT)
  check(glyphs.len == 95, "LoadFontData default charset (95 glyphs)")
  check(glyphs[0].value == 32 and glyphs[^1].value == 126,
        "LoadFontData codepoint range")
  let glyphA = glyphs['A'.ord - 32]
  check(glyphA.advanceX > 0 and glyphA.internalRec.width > 0 and
        glyphA.internalRec.height > 0, "LoadFontData glyph 'A' metrics")
  var recs: seq[Rectangle]
  let atlas = GenImageFontAtlas(glyphs, recs, 32, 4, 0)
  check(atlas.width > 0 and atlas.height > 0 and
        atlas.data.len == atlas.width * atlas.height and
        atlas.format == PIXELFORMAT_UNCOMPRESSED_GRAYSCALE.ord,
        "GenImageFontAtlas shelf image")
  check(recs.len == 95 and recs['A'.ord - 32].width ==
        glyphA.internalRec.width, "GenImageFontAtlas glyph recs")
  var atlasHasInk = false
  for p in atlas.data:
    if p > 0: atlasHasInk = true; break
  check(atlasHasInk, "GenImageFontAtlas has ink")
  let (atlas2, recs2) = GenImageFontAtlas(glyphs, 32, 2, 1)
  check(atlas2.width > 0 and recs2.len == 95,
        "GenImageFontAtlas skyline packMethod=1")
  UnloadFontData(glyphs)
  check(glyphs.len == 0, "UnloadFontData clears")
  var bitmapGlyphs = LoadFontData(fontData, 16, [65, 66, 67],
                                  FONT_BITMAP)
  check(bitmapGlyphs.len == 3, "LoadFontData FONT_BITMAP subset")
  var bitmapRecs: seq[Rectangle]
  let bitmapAtlas = GenImageFontAtlas(bitmapGlyphs, bitmapRecs, 16, 1, 0)
  var onlyBlackWhite = bitmapAtlas.width > 0
  for p in bitmapAtlas.data:
    if p != 0 and p != 255: onlyBlackWhite = false; break
  check(onlyBlackWhite, "FONT_BITMAP atlas is black & white")
  UnloadFontData(bitmapGlyphs, 3)
  var sdfGlyphs = LoadFontData(fontData, 32, [65], FONT_SDF)
  check(sdfGlyphs.len == 1 and sdfGlyphs[0].internalRec.width > 0,
        "LoadFontData FONT_SDF")
  UnloadFontData(sdfGlyphs)
  check(LoadFontData("not a font", 32, [], FONT_DEFAULT).len == 0,
        "LoadFontData rejects garbage")

echo "== GPU =="
InitWindow(400, 200, "rayndl text test")
if not IsWindowReady():
  echo "  SKIP: no GPU/Vulkan driver on this machine; ",
       "pixel verification not run."
  echo fmt"result: {checks - failures}/{checks} checks (no GPU)"
  quit(if failures == 0: 0 else: 1)

let defaultFont = GetFontDefault()
check(IsFontValid(defaultFont), "IsFontValid(GetFontDefault())")
check(not IsFontValid(Font()), "IsFontValid(empty) is false")
check(GetGlyphIndex(defaultFont, 'A'.ord) >= 0 and
      defaultFont.glyphs[GetGlyphIndex(defaultFont, 'A'.ord)].value ==
      'A'.ord, "GetGlyphIndex 'A'")
check(GetGlyphInfo(defaultFont, 'A'.ord).value == 'A'.ord,
      "GetGlyphInfo 'A'")
check(GetGlyphInfo(defaultFont, 0x1F600).value == '?'.ord,
      "GetGlyphInfo fallback '?'")
check(GetGlyphAtlasRec(defaultFont, 'A'.ord).width > 0,
      "GetGlyphAtlasRec 'A'")
SetTextLineSpacing(10)
let twoLines = MeasureTextEx(defaultFont, "A\nA", 20, 1)
check(abs(twoLines.y - 50) < 0.01,
      "MeasureTextEx line spacing (20 + 20+10)")
SetTextLineSpacing(2)

if fontPath.len > 0:
  let fontData = readFile(fontPath)
  var font = LoadFontFromMemory(".ttf", fontData, 48,
                                LoadCodepoints("Agç09"))
  check(IsFontValid(font) and font.glyphCount == 5,
        "LoadFontFromMemory custom codepoints")
  check(GetGlyphInfo(font, 231).value == 231,
        "LoadFontFromMemory accented glyph")
  UnloadFont(font)
  check(not IsFontValid(LoadFontFromMemory(".png", fontData, 32, [])),
        "LoadFontFromMemory rejects .png")
  check(not IsFontValid(LoadFontFromMemory(".ttf", "garbage", 32, [])),
        "LoadFontFromMemory rejects garbage data")

# Pixel check: black codepoints on white must darken some pixels in
# the text area and leave a far corner white.
for frame in 0 ..< 3:
  BeginDrawing()
  ClearBackground(WHITE)
  DrawTextCodepoints(defaultFont, LoadCodepoints("Ag09"),
                     vec2(20, 20), 64, 2, BLACK)
  DrawTextCodepoint(defaultFont, 'X'.ord, vec2(20, 110), 48, BLACK)
  discard LoadImageFromScreen()
  EndDrawing()
let img = GetScreenshotImage()
check(img.width > 0, "LoadImageFromScreen")
if img.width > 0:
  proc darkPixels(x0, y0, x1, y1: int): int =
    let sx0 = x0 * img.width div 400
    let sx1 = x1 * img.width div 400
    let sy0 = y0 * img.height div 200
    let sy1 = y1 * img.height div 200
    for y in sy0 ..< sy1:
      for x in sx0 ..< sx1:
        let i = (y * img.width + x) * 4
        if img.data[i].int < 100: inc result
  check(darkPixels(20, 20, 260, 95) > 50,
        "DrawTextCodepoints draws ink")
  check(darkPixels(20, 110, 90, 165) > 20,
        "DrawTextCodepoint draws ink")
  check(darkPixels(340, 150, 395, 195) == 0,
        "background corner stays white")

CloseWindow()
echo fmt"result: {checks - failures}/{checks} checks passed"
quit(if failures == 0: 0 else: 1)
