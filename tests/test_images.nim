## test_images — CPU image/color asserts (always) + GPU texture test
## (NPatch, cubemap, UpdateTexture, mipmaps) when a Vulkan/Metal
## driver is available; without a GPU it prints SKIP.
## Run: nim c -r tests/test_images.nim

import std/[base64, math, os, strformat, strutils]
import rayndl
import rayndl/images # until rayndl.nim re-exports it

var failures = 0
var checks = 0
proc check(cond: bool, name: string) =
  inc checks
  if cond:
    echo "  ok: ", name
  else:
    inc failures
    echo "  FAILED: ", name

proc near(c, expected: Color, tol: int): bool =
  abs(c.r.int - expected.r.int) <= tol and
  abs(c.g.int - expected.g.int) <= tol and
  abs(c.b.int - expected.b.int) <= tol and
  abs(c.a.int - expected.a.int) <= tol

echo "== pixel formats / colors =="
check(GetPixelDataSize(10, 10,
  PIXELFORMAT_UNCOMPRESSED_GRAYSCALE.ord) == 100, "size grayscale")
check(GetPixelDataSize(10, 10,
  PIXELFORMAT_UNCOMPRESSED_R5G6B5.ord) == 200, "size R5G6B5")
check(GetPixelDataSize(10, 10,
  PIXELFORMAT_UNCOMPRESSED_R8G8B8.ord) == 300, "size R8G8B8")
check(GetPixelDataSize(10, 10,
  PIXELFORMAT_UNCOMPRESSED_R32G32B32A32.ord) == 1600, "size RGBA32f")
check(GetPixelDataSize(10, 10,
  PIXELFORMAT_UNCOMPRESSED_R16G16B16A16.ord) == 800, "size RGBA16f")
check(GetPixelDataSize(16, 16, PIXELFORMAT_COMPRESSED_DXT1_RGB) == 128,
      "size DXT1")
check(GetPixelDataSize(16, 16, PIXELFORMAT_COMPRESSED_DXT5_RGBA) == 256,
      "size DXT5")
check(GetPixelDataSize(2, 2, PIXELFORMAT_COMPRESSED_DXT1_RGB) == 8,
      "size DXT1 tiny minimum block")
check(GetPixelDataSize(16, 16, PIXELFORMAT_COMPRESSED_ASTC_8x8_RGBA) ==
      64, "size ASTC 8x8")

let sample = Color(r: 200, g: 100, b: 50, a: 255)
for format in [PIXELFORMAT_UNCOMPRESSED_R5G6B5.ord,
               PIXELFORMAT_UNCOMPRESSED_R8G8B8.ord,
               PIXELFORMAT_UNCOMPRESSED_R5G5B5A1.ord,
               PIXELFORMAT_UNCOMPRESSED_R4G4B4A4.ord,
               PIXELFORMAT_UNCOMPRESSED_R8G8B8A8.ord,
               PIXELFORMAT_UNCOMPRESSED_R32G32B32.ord,
               PIXELFORMAT_UNCOMPRESSED_R32G32B32A32.ord,
               PIXELFORMAT_UNCOMPRESSED_R16G16B16.ord,
               PIXELFORMAT_UNCOMPRESSED_R16G16B16A16.ord]:
  var buf = newSeq[uint8](16)
  SetPixelColor(buf, sample, format)
  let back = GetPixelColor(buf, format)
  check(near(back, sample, 20),
        "Set/GetPixelColor roundtrip format " & $format & ": " & $back)
var gaBuf = newSeq[uint8](4)
SetPixelColor(gaBuf, sample, PIXELFORMAT_UNCOMPRESSED_GRAY_ALPHA.ord)
let gaBack = GetPixelColor(gaBuf,
  PIXELFORMAT_UNCOMPRESSED_GRAY_ALPHA.ord)
check(gaBack.r == gaBack.g and gaBack.a == 255 and
      abs(gaBack.r.int - 124) <= 2, "gray_alpha luminance+alpha")
var grayBuf = newSeq[uint8](4)
SetPixelColor(grayBuf, WHITE, PIXELFORMAT_UNCOMPRESSED_GRAYSCALE.ord)
check(GetPixelColor(grayBuf,
  PIXELFORMAT_UNCOMPRESSED_GRAYSCALE.ord) == WHITE, "grayscale white")
var f32Buf = newSeq[uint8](4)
SetPixelColor(f32Buf, sample, PIXELFORMAT_UNCOMPRESSED_R32.ord)
check(abs(GetPixelColor(f32Buf,
  PIXELFORMAT_UNCOMPRESSED_R32.ord).r.int - 200) <= 1, "R32 red channel")
var ptrBuf: array[4, uint8]
SetPixelColor(addr ptrBuf[0], RED,
              PIXELFORMAT_UNCOMPRESSED_R8G8B8A8.ord)
check(GetPixelColor(addr ptrBuf[0],
  PIXELFORMAT_UNCOMPRESSED_R8G8B8A8.ord) == RED, "pointer Get/SetPixelColor")

check(ColorFromHSV(0, 1, 1) == Color(r: 255, g: 0, b: 0, a: 255),
      "ColorFromHSV red")
check(ColorFromHSV(120, 1, 1).g == 255, "ColorFromHSV green")
for c in [RED, GREEN, BLUE, GOLD, PURPLE, Color(r: 12, g: 34, b: 56,
                                                a: 255)]:
  let hsv = ColorToHSV(c)
  let back = ColorFromHSV(hsv.x, hsv.y, hsv.z)
  check(near(back, c, 2), "HSV roundtrip " & $c & " -> " & $back)
check(ColorBrightness(BLACK, 1) == WHITE, "ColorBrightness to white")
check(ColorBrightness(WHITE, -1).r == 0, "ColorBrightness to black")
check(ColorContrast(GRAY, 0) == GRAY, "ColorContrast identity")
check(ColorContrast(WHITE, 1) == WHITE, "ColorContrast white stays")
check(ColorAlphaBlend(BLUE, RED, WHITE) == RED,
      "ColorAlphaBlend opaque src")
check(ColorAlphaBlend(BLUE, Color(r: 255, g: 0, b: 0, a: 0),
                      WHITE) == BLUE, "ColorAlphaBlend transparent src")
let halfBlend = ColorAlphaBlend(BLACK,
  Color(r: 255, g: 255, b: 255, a: 128), WHITE)
check(abs(halfBlend.r.int - 128) <= 2 and halfBlend.a == 255,
      "ColorAlphaBlend half: " & $halfBlend)

echo "== generation =="
var img = GenImageColor(8, 8, RED)
check(IsImageValid(img) and GetImageColor(img, 0, 0) == RED and
      GetImageColor(img, 7, 7) == RED, "GenImageColor")
check(not IsImageValid(Image()), "IsImageValid empty")
var gradV = GenImageGradientLinear(4, 16, 0, BLACK, WHITE)
check(GetImageColor(gradV, 0, 0).r < 20 and
      GetImageColor(gradV, 0, 15).r > 235,
      "GenImageGradientLinear vertical 0deg")
var gradH = GenImageGradientLinear(16, 4, 90, BLACK, WHITE)
check(GetImageColor(gradH, 0, 0).r < 20 and
      GetImageColor(gradH, 15, 0).r > 235,
      "GenImageGradientLinear horizontal 90deg")
var radial = GenImageGradientRadial(32, 32, 0, WHITE, BLACK)
check(GetImageColor(radial, 16, 16).r > 200 and
      GetImageColor(radial, 0, 0).r < 55, "GenImageGradientRadial")
var square = GenImageGradientSquare(32, 32, 0, WHITE, BLACK)
check(GetImageColor(square, 16, 16).r > 200 and
      GetImageColor(square, 0, 16).r < 55, "GenImageGradientSquare")
var checked = GenImageChecked(8, 8, 2, 2, RED, BLUE)
check(GetImageColor(checked, 0, 0) == RED and
      GetImageColor(checked, 7, 0) == BLUE and
      GetImageColor(checked, 7, 7) == RED, "GenImageChecked")
var noise1 = GenImageWhiteNoise(16, 16, 1)
var noise0 = GenImageWhiteNoise(16, 16, 0)
check(GetImageColor(noise1, 3, 3) == WHITE and
      GetImageColor(noise0, 3, 3) == BLACK, "GenImageWhiteNoise 0/1")
var perlin = GenImagePerlinNoise(64, 64, 0, 0, 4)
var perlinMin = 255
var perlinMax = 0
var perlinGray = true
for y in 0 ..< 64:
  for x in 0 ..< 64:
    let c = GetImageColor(perlin, x, y)
    if c.r != c.g or c.g != c.b or c.a != 255: perlinGray = false
    perlinMin = min(perlinMin, c.r.int)
    perlinMax = max(perlinMax, c.r.int)
check(perlinGray and perlinMax - perlinMin > 40,
      fmt"GenImagePerlinNoise grayscale range {perlinMin}..{perlinMax}")
var cellular = GenImageCellular(64, 64, 16)
var cellMax = 0
for y in 0 ..< 64:
  for x in 0 ..< 64:
    cellMax = max(cellMax, GetImageColor(cellular, x, y).r.int)
check(cellMax > 100, "GenImageCellular has bright cell borders")
var textImg = GenImageText(16, 4, "hello")
check(textImg.format == PIXELFORMAT_UNCOMPRESSED_GRAYSCALE.ord and
      textImg.data[0] == 'h'.uint8 and textImg.data[4] == 'o'.uint8,
      "GenImageText stores bytes")

echo "== manipulation =="
var src = GenImageColor(4, 4, RED)
ImageDrawPixel(src, 1, 1, BLUE)
var copy = ImageCopy(src)
ImageDrawPixel(copy, 1, 1, GREEN)
check(GetImageColor(src, 1, 1) == BLUE and
      GetImageColor(copy, 1, 1) == GREEN, "ImageCopy independent")
var piece = ImageFromImage(src, rect(1, 1, 2, 2))
check(piece.width == 2 and GetImageColor(piece, 0, 0) == BLUE,
      "ImageFromImage")
var channel = ImageFromChannel(GenImageColor(2, 2,
  Color(r: 10, g: 20, b: 30, a: 40)), 2)
check(channel.format == PIXELFORMAT_UNCOMPRESSED_GRAYSCALE.ord and
      channel.data[0] == 30, "ImageFromChannel blue")

var fmt = GenImageColor(4, 4, sample)
ImageFormat(fmt, PIXELFORMAT_UNCOMPRESSED_GRAYSCALE.ord)
check(fmt.format == PIXELFORMAT_UNCOMPRESSED_GRAYSCALE.ord and
      fmt.data.len == 16 and abs(fmt.data[0].int - 124) <= 2,
      "ImageFormat to grayscale luminance: " & $fmt.data[0])
ImageFormat(fmt, PIXELFORMAT_UNCOMPRESSED_R8G8B8A8.ord)
check(near(GetImageColor(fmt, 0, 0),
           Color(r: 124, g: 124, b: 124, a: 255), 2),
      "ImageFormat back to RGBA")
var fmtF = GenImageColor(2, 2, sample)
ImageFormat(fmtF, PIXELFORMAT_UNCOMPRESSED_R32G32B32A32.ord)
check(fmtF.data.len == 64, "ImageFormat to float size")
ImageFormat(fmtF, PIXELFORMAT_UNCOMPRESSED_R16G16B16A16.ord)
ImageFormat(fmtF, PIXELFORMAT_UNCOMPRESSED_R8G8B8A8.ord)
check(near(GetImageColor(fmtF, 0, 0), sample, 2),
      "ImageFormat float->half->RGBA roundtrip")
var fmtC = GenImageColor(4, 4, RED)
ImageFormat(fmtC, PIXELFORMAT_COMPRESSED_DXT1_RGB)
check(fmtC.format == PIXELFORMAT_UNCOMPRESSED_R8G8B8A8.ord,
      "ImageFormat refuses compressed (raylib behavior)")

var pot = GenImageColor(5, 3, RED)
ImageToPOT(pot, BLUE)
check(pot.width == 8 and pot.height == 4 and
      GetImageColor(pot, 0, 0) == RED and
      GetImageColor(pot, 7, 3) == BLUE, "ImageToPOT")
var crop = GenImageChecked(8, 8, 2, 2, RED, BLUE)
ImageCrop(crop, rect(4, 0, 4, 4))
check(crop.width == 4 and GetImageColor(crop, 0, 0) == BLUE,
      "ImageCrop")
var alphaImg = GenImageColor(10, 10, BLANK)
ImageDrawRectangle(alphaImg, 2, 3, 4, 5, RED)
let border = GetImageAlphaBorder(alphaImg, 0.5)
check(border.x == 2 and border.y == 3 and border.width == 4 and
      border.height == 5, "GetImageAlphaBorder: " & $border)
ImageAlphaCrop(alphaImg, 0.5)
check(alphaImg.width == 4 and alphaImg.height == 5, "ImageAlphaCrop")
var clearImg = GenImageColor(2, 1, Color(r: 255, g: 0, b: 0, a: 10))
ImageDrawPixel(clearImg, 1, 0, BLUE)
ImageAlphaClear(clearImg, GREEN, 0.5)
check(GetImageColor(clearImg, 0, 0) == GREEN and
      GetImageColor(clearImg, 1, 0) == BLUE, "ImageAlphaClear")
var maskImg = GenImageColor(2, 2, RED)
var mask = GenImageColor(2, 2, Color(r: 128, g: 128, b: 128, a: 255))
ImageAlphaMask(maskImg, mask)
check(abs(GetImageColor(maskImg, 0, 0).a.int - 128) <= 2,
      "ImageAlphaMask")
var premul = GenImageColor(1, 1, Color(r: 200, g: 100, b: 0, a: 128))
ImageAlphaPremultiply(premul)
check(abs(GetImageColor(premul, 0, 0).r.int - 100) <= 2,
      "ImageAlphaPremultiply")

var blur = GenImageColor(16, 16, BLACK)
ImageDrawPixel(blur, 8, 8, WHITE)
ImageBlurGaussian(blur, 2)
check(GetImageColor(blur, 8, 8).r < 255 and
      GetImageColor(blur, 8, 8).r > GetImageColor(blur, 10, 8).r and
      GetImageColor(blur, 10, 8).r > 0, "ImageBlurGaussian spreads")
var kern = GenImageColor(4, 4, sample)
ImageKernelConvolution(kern, [0.0'f32, 0, 0, 0, 1, 0, 0, 0, 0], 3)
check(GetImageColor(kern, 1, 1) == sample, "ImageKernelConvolution identity")

var nn = GenImageChecked(4, 4, 2, 2, RED, BLUE)
ImageResizeNN(nn, 8, 8)
check(nn.width == 8 and GetImageColor(nn, 0, 0) == RED and
      GetImageColor(nn, 7, 0) == BLUE, "ImageResizeNN")
var bicubic = GenImageColor(8, 8, GOLD)
ImageResize(bicubic, 20, 12)
check(bicubic.width == 20 and bicubic.height == 12 and
      near(GetImageColor(bicubic, 10, 6), GOLD, 1),
      "ImageResize bicubic solid color")
var canvas = GenImageColor(4, 4, RED)
ImageResizeCanvas(canvas, 8, 8, 2, 2, BLUE)
check(GetImageColor(canvas, 0, 0) == BLUE and
      GetImageColor(canvas, 3, 3) == RED, "ImageResizeCanvas")
var mips = GenImageColor(16, 16, RED)
ImageDrawRectangle(mips, 0, 0, 8, 16, BLUE)
ImageMipmaps(mips)
check(mips.mipmaps == 5 and mips.data.len == 16 * 16 * 4 + 8 * 8 * 4 +
      4 * 4 * 4 + 2 * 2 * 4 + 4, "ImageMipmaps levels/size")
let mip1 = mipLevelOffset(mips, 1)
check(mips.data[mip1] == BLUE.r, "ImageMipmaps level1 pixel")
var dither = GenImageGradientLinear(32, 8, 90, BLACK, WHITE)
ImageDither(dither, 1, 1, 1, 8)
var ditherOk = true
for y in 0 ..< 8:
  for x in 0 ..< 32:
    let c = GetImageColor(dither, x, y)
    if c.r notin [0'u8, 255'u8]: ditherOk = false
check(ditherOk, "ImageDither 1bpp only black/white")

var flip = GenImageColor(2, 2, BLACK)
ImageDrawPixel(flip, 0, 0, RED)
var flipV = ImageCopy(flip)
ImageFlipVertical(flipV)
check(GetImageColor(flipV, 0, 1) == RED, "ImageFlipVertical")
var flipH = ImageCopy(flip)
ImageFlipHorizontal(flipH)
check(GetImageColor(flipH, 1, 0) == RED, "ImageFlipHorizontal")
var rot = GenImageColor(4, 2, BLACK)
ImageDrawPixel(rot, 0, 0, RED)
var rotCW = ImageCopy(rot)
ImageRotateCW(rotCW)
check(rotCW.width == 2 and rotCW.height == 4 and
      GetImageColor(rotCW, 1, 0) == RED, "ImageRotateCW")
var rotCCW = ImageCopy(rot)
ImageRotateCCW(rotCCW)
check(rotCCW.width == 2 and GetImageColor(rotCCW, 0, 3) == RED,
      "ImageRotateCCW")
var rot180 = ImageCopy(rot)
ImageRotate(rot180, 180)
check(GetImageColor(rot180, 3, 1) == RED, "ImageRotate 180")
var rot45 = GenImageColor(16, 16, RED)
ImageRotate(rot45, 45)
check(rot45.width > 16 and rot45.height > 16 and
      GetImageColor(rot45, rot45.width div 2,
                    rot45.height div 2) == RED and
      GetImageColor(rot45, 0, 0).a == 0, "ImageRotate 45 grows canvas")

var tinted = GenImageColor(2, 2, WHITE)
ImageColorTint(tinted, RED)
check(GetImageColor(tinted, 0, 0) == RED, "ImageColorTint")
var inverted = GenImageColor(2, 2, Color(r: 10, g: 20, b: 30, a: 255))
ImageColorInvert(inverted)
check(GetImageColor(inverted, 0, 0) ==
      Color(r: 245, g: 235, b: 225, a: 255), "ImageColorInvert")
var grayed = GenImageColor(2, 2, RED)
ImageColorGrayscale(grayed)
let gc = GetImageColor(grayed, 0, 0)
check(gc.r == gc.g and gc.g == gc.b and gc.r > 50, "ImageColorGrayscale")
var contrasted = GenImageColor(2, 2, Color(r: 200, g: 200, b: 200,
                                           a: 255))
ImageColorContrast(contrasted, 100)
check(GetImageColor(contrasted, 0, 0).r == 255, "ImageColorContrast")
var brightened = GenImageColor(2, 2, Color(r: 100, g: 100, b: 100,
                                           a: 255))
ImageColorBrightness(brightened, 50)
check(GetImageColor(brightened, 0, 0).r == 150, "ImageColorBrightness")
var replaced = GenImageChecked(4, 4, 2, 2, RED, BLUE)
ImageColorReplace(replaced, RED, GREEN)
check(GetImageColor(replaced, 0, 0) == GREEN and
      GetImageColor(replaced, 3, 0) == BLUE, "ImageColorReplace")
var colors = LoadImageColors(replaced)
check(colors.len == 16 and colors[0] == GREEN, "LoadImageColors")
UnloadImageColors(colors)
check(colors.len == 0, "UnloadImageColors")
var colorCount = 0
var palette = LoadImagePalette(replaced, 16, colorCount)
check(colorCount == 2 and palette.len == 2, "LoadImagePalette")
UnloadImagePalette(palette)
check(palette.len == 0, "UnloadImagePalette")

echo "== drawing =="
var draw = GenImageColor(32, 32, BLACK)
ImageDrawPixel(draw, 1, 2, RED)
ImageDrawPixelV(draw, vec2(3, 4), GREEN)
ImageDrawLine(draw, 0, 10, 31, 10, BLUE)
ImageDrawLineV(draw, vec2(0, 12), vec2(31, 12), YELLOW)
ImageDrawLineEx(draw, vec2(0, 20), vec2(31, 20), 5, PURPLE)
check(GetImageColor(draw, 1, 2) == RED and
      GetImageColor(draw, 3, 4) == GREEN and
      GetImageColor(draw, 15, 10) == BLUE and
      GetImageColor(draw, 15, 12) == YELLOW and
      GetImageColor(draw, 15, 18) == PURPLE and
      GetImageColor(draw, 15, 25) == BLACK,
      "ImageDrawPixel/Line/LineV/LineEx")
var circ = GenImageColor(32, 32, BLACK)
ImageDrawCircle(circ, 16, 16, 8, RED)
ImageDrawCircleV(circ, vec2(4, 4), 2, GREEN)
ImageDrawCircleLines(circ, 16, 16, 12, BLUE)
ImageDrawCircleLinesV(circ, vec2(28, 28), 3, YELLOW)
check(GetImageColor(circ, 16, 16) == RED and
      GetImageColor(circ, 16, 4) == BLUE and
      GetImageColor(circ, 0, 0) == BLACK and
      GetImageColor(circ, 4, 4) == GREEN and
      GetImageColor(circ, 31, 28) == YELLOW,
      "ImageDrawCircle/V/Lines/LinesV")
var rects = GenImageColor(32, 32, BLACK)
ImageDrawRectangle(rects, 2, 2, 8, 8, RED)
ImageDrawRectangleV(rects, vec2(12, 2), vec2(8, 8), GREEN)
ImageDrawRectangleRec(rects, rect(22, 2, 8, 8), BLUE)
ImageDrawRectangleLines(rects, rect(2, 14, 20, 14), 2, YELLOW)
check(GetImageColor(rects, 5, 5) == RED and
      GetImageColor(rects, 15, 5) == GREEN and
      GetImageColor(rects, 25, 5) == BLUE and
      GetImageColor(rects, 2, 20) == YELLOW and
      GetImageColor(rects, 10, 20) == BLACK,
      "ImageDrawRectangle/V/Rec/Lines")
var tri = GenImageColor(32, 32, BLACK)
ImageDrawTriangle(tri, vec2(2, 2), vec2(30, 2), vec2(2, 30), RED)
ImageDrawTriangleLines(tri, vec2(10, 10), vec2(30, 30), vec2(10, 30),
                       GREEN)
check(GetImageColor(tri, 5, 5) == RED and
      GetImageColor(tri, 28, 28) == GREEN, "ImageDrawTriangle/Lines")
var triEx = GenImageColor(32, 32, BLACK)
ImageDrawTriangleEx(triEx, vec2(0, 0), vec2(31, 0), vec2(0, 31),
                    Color(r: 255, g: 0, b: 0, a: 255),
                    Color(r: 0, g: 255, b: 0, a: 255),
                    Color(r: 0, g: 0, b: 255, a: 255))
let triCenter = GetImageColor(triEx, 10, 10)
check(triCenter.r > 40 and triCenter.g > 40 and triCenter.b > 40,
      "ImageDrawTriangleEx interpolates: " & $triCenter)
var fan = GenImageColor(32, 32, BLACK)
ImageDrawTriangleFan(fan, [vec2(16, 16), vec2(2, 2), vec2(30, 2),
                           vec2(30, 30), vec2(2, 30)], RED)
check(GetImageColor(fan, 16, 8) == RED, "ImageDrawTriangleFan")
var strip = GenImageColor(32, 32, BLACK)
ImageDrawTriangleStrip(strip, [vec2(2, 2), vec2(2, 30), vec2(16, 2),
                               vec2(16, 30), vec2(30, 2), vec2(30, 30)],
                       BLUE)
check(GetImageColor(strip, 8, 16) == BLUE and
      GetImageColor(strip, 24, 16) == BLUE, "ImageDrawTriangleStrip")
var blitDst = GenImageColor(16, 16, BLACK)
var blitSrc = GenImageColor(8, 8, Color(r: 255, g: 255, b: 255,
                                        a: 128))
ImageDraw(blitDst, blitSrc, rect(0, 0, 8, 8), rect(4, 4, 8, 8), WHITE)
check(abs(GetImageColor(blitDst, 8, 8).r.int - 128) <= 2 and
      GetImageColor(blitDst, 0, 0) == BLACK,
      "ImageDraw alpha blends")
var blitScaled = GenImageColor(16, 16, BLACK)
ImageDraw(blitScaled, GenImageColor(4, 4, RED), rect(0, 0, 4, 4),
          rect(0, 0, 16, 16), WHITE)
check(GetImageColor(blitScaled, 15, 15) == RED, "ImageDraw scales")
ImageClearBackground(blitDst, GREEN)
check(GetImageColor(blitDst, 0, 0) == GREEN, "ImageClearBackground")

var textDraw = GenImageColor(64, 32, BLACK)
ImageDrawText(textDraw, "HI", 2, 2, 20, WHITE)
var textPixels = 0
for y in 0 ..< 32:
  for x in 0 ..< 64:
    if GetImageColor(textDraw, x, y).r > 200: inc textPixels
check(textPixels > 20, "ImageDrawText bitmap fallback pixels: " &
      $textPixels)
var imgText = ImageText("OK", 20, WHITE)
check(imgText.width > 10 and imgText.height >= 20,
      "ImageText size " & $imgText.width & "x" & $imgText.height)
var imgTextEx = ImageTextEx(Font(), "OK", 20, 1, RED)
check(IsImageValid(imgTextEx), "ImageTextEx fallback font")

echo "== load / export =="
createDir("build")
var exportImg = GenImageChecked(16, 16, 2, 2, RED, BLUE)
check(ExportImage(exportImg, "build/test_images_export.png"),
      "ExportImage png")
var loaded = LoadImage("build/test_images_export.png")
check(loaded.width == 16 and GetImageColor(loaded, 0, 0) == RED and
      GetImageColor(loaded, 15, 0) == BLUE, "LoadImage png roundtrip")
let pngMem = ExportImageToMemory(exportImg, ".png")
check(pngMem.len > 8 and pngMem[0] == 0x89 and pngMem[1] == 'P'.uint8,
      "ExportImageToMemory png magic")
var fromMem = LoadImageFromMemory(".png", pngMem)
check(fromMem.width == 16 and GetImageColor(fromMem, 0, 0) == RED,
      "LoadImageFromMemory png")
let jpgMem = ExportImageToMemory(exportImg, ".jpg")
check(jpgMem.len > 2 and jpgMem[0] == 0xFF and jpgMem[1] == 0xD8,
      "ExportImageToMemory jpg magic")
let bmpMem = ExportImageToMemory(exportImg, ".bmp")
check(bmpMem.len > 2 and bmpMem[0] == 'B'.uint8 and
      bmpMem[1] == 'M'.uint8, "ExportImageToMemory bmp magic")
check(ExportImage(exportImg, "build/test_images_export.bmp"),
      "ExportImage bmp")
check(ExportImageAsCode(exportImg, "build/test_images_export.h"),
      "ExportImageAsCode")
let codeText = readFile("build/test_images_export.h")
check("TEST_IMAGES_EXPORT_WIDTH" in codeText and
      "TEST_IMAGES_EXPORT_DATA" in codeText, "ExportImageAsCode content")
# raw with header
var rawBytes = "HDR!"
for i in 0 ..< 4:
  rawBytes.add char(255); rawBytes.add char(0)
  rawBytes.add char(0); rawBytes.add char(255)
writeFile("build/test_images_raw.bin", rawBytes)
var rawImg = LoadImageRaw("build/test_images_raw.bin", 2, 2,
                          PIXELFORMAT_UNCOMPRESSED_R8G8B8A8.ord, 4)
check(IsImageValid(rawImg) and GetImageColor(rawImg, 1, 1) ==
      Color(r: 255, g: 0, b: 0, a: 255),
      "LoadImageRaw with header")
# animated gif (2 frames, 4x4, red then blue) embedded as base64
let gifStr = decode("R0lGODlhBAAEAIEAAP8AAAAAAAAAAAAAACH/C05FVFNDQVBF" &
  "Mi4wAwEAAAAh+QQACgAAACwAAAAABAAEAAAICQABCBxIsCCAgAAh+QQBCgABACwAAAAA" &
  "BAAEAIEAAP8AAAAAAAAAAAAICQABCBxIsCCAgAA7")
var gifBytes = newSeq[uint8](gifStr.len)
copyMem(addr gifBytes[0], unsafeAddr gifStr[0], gifStr.len)
writeFile("build/test_images_anim.gif", gifStr)
var frames = 0
var anim = LoadImageAnim("build/test_images_anim.gif", frames)
check(frames == 2 and anim.width == 4 and anim.height == 4 and
      anim.data.len == 4 * 4 * 4 * 2,
      "LoadImageAnim gif frames=" & $frames)
if frames == 2:
  check(anim.data[0] == 255 and anim.data[2] == 0,
        "LoadImageAnim frame0 red")
  let f1 = 4 * 4 * 4
  check(anim.data[f1 + 2] == 255 and anim.data[f1] == 0,
        "LoadImageAnim frame1 blue")
var frames2 = 0
var anim2 = LoadImageAnimFromMemory(".gif", gifBytes, frames2)
check(frames2 == 2 and IsImageValid(anim2),
      "LoadImageAnimFromMemory gif")

let hdrMem = ExportImageToMemory(exportImg, ".hdr")
check(hdrMem.len > 10, "ExportImageToMemory hdr")
var hdrImg = LoadImageFromMemory(".hdr", hdrMem)
check(hdrImg.format ==
      PIXELFORMAT_UNCOMPRESSED_R32G32B32A32.ord and
      near(GetImageColor(hdrImg, 0, 0), RED, 4),
      "LoadImageFromMemory hdr float format")

echo "== GPU =="
InitWindow(320, 240, "rayndl test_images")
if not IsWindowReady():
  echo "  SKIP: no GPU/Vulkan driver; GPU checks not run."
  echo fmt"result: {checks - failures}/{checks} checks (CPU only)"
  quit(if failures == 0: 0 else: 1)

proc screenPixel(x, y: int): Color =
  let img = GetScreenshotImage()
  if img.width == 0: return BLANK
  let sx = x * img.width div 320
  let sy = y * img.height div 240
  GetImageColor(img, sx, sy)

proc drawFrames(draw: proc()) =
  for frame in 0 ..< 3:
    BeginDrawing()
    ClearBackground(BLACK)
    draw()
    discard LoadImageFromScreen()
    EndDrawing()

# grayscale image -> texture (converted to RGBA on upload)
var grayImg = newImage(16, 16, PIXELFORMAT_UNCOMPRESSED_GRAYSCALE.ord)
for i in 0 ..< grayImg.data.len: grayImg.data[i] = 200
var grayTex = LoadTextureFromImage(grayImg)
check(IsTextureValid(grayTex) and
      grayTex.format == PIXELFORMAT_UNCOMPRESSED_GRAYSCALE.ord,
      "LoadTextureFromImage grayscale")
drawFrames(proc() = DrawTexture(grayTex, 10, 10, WHITE))
check(near(screenPixel(18, 18), Color(r: 200, g: 200, b: 200,
                                      a: 255), 4),
      "grayscale texture draws gray: " & $screenPixel(18, 18))

# UpdateTexture / UpdateTextureRec
var updTex = LoadTextureFromImage(GenImageColor(16, 16, RED))
var greenPixels = GenImageColor(16, 16, GREEN).data
UpdateTexture(updTex, greenPixels)
drawFrames(proc() = DrawTexture(updTex, 10, 10, WHITE))
check(near(screenPixel(18, 18), GREEN, 4), "UpdateTexture")
var bluePixels = GenImageColor(8, 8, BLUE).data
UpdateTextureRec(updTex, rect(0, 0, 8, 8), bluePixels)
drawFrames(proc() = DrawTexture(updTex, 10, 10, WHITE))
check(near(screenPixel(12, 12), BLUE, 4) and
      near(screenPixel(22, 22), GREEN, 4), "UpdateTextureRec subrect")
var fromTex = LoadImageFromTexture(updTex)
check(fromTex.width == 16 and near(GetImageColor(fromTex, 2, 2),
                                   BLUE, 4) and
      near(GetImageColor(fromTex, 12, 12), GREEN, 4),
      "LoadImageFromTexture")

# mipmaps: from image and generated on GPU
var mipImg = GenImageColor(64, 64, GOLD)
ImageMipmaps(mipImg)
var mipTex = LoadTextureFromImage(mipImg)
check(mipTex.mipmaps == 7, "LoadTextureFromImage with mipmaps")
var genMipTex = LoadTextureFromImage(GenImageColor(64, 64, GOLD))
GenTextureMipmaps(genMipTex)
check(genMipTex.mipmaps == 7 and IsTextureValid(genMipTex),
      "GenTextureMipmaps levels=" & $genMipTex.mipmaps)
SetTextureFilter(genMipTex, TEXTURE_FILTER_TRILINEAR)
drawFrames(proc() =
  DrawTexturePro(genMipTex, rect(0, 0, 64, 64), rect(10, 10, 8, 8),
                 vec2(0, 0), 0, WHITE))
check(near(screenPixel(14, 14), GOLD, 8),
      "mipmapped texture draws minified: " & $screenPixel(14, 14))

# all filter / wrap modes accepted (anisotropic degrades, see header)
var filterTex = LoadTextureFromImage(GenImageChecked(32, 32, 4, 4,
                                                     RED, BLUE))
for filter in [TEXTURE_FILTER_POINT, TEXTURE_FILTER_BILINEAR,
               TEXTURE_FILTER_TRILINEAR,
               TEXTURE_FILTER_ANISOTROPIC_4X,
               TEXTURE_FILTER_ANISOTROPIC_8X,
               TEXTURE_FILTER_ANISOTROPIC_16X]:
  SetTextureFilter(filterTex, filter)
  check(filterTex.internalSampler != nil,
        "SetTextureFilter " & $filter)
for wrap in [TEXTURE_WRAP_REPEAT, TEXTURE_WRAP_CLAMP,
             TEXTURE_WRAP_MIRROR_REPEAT, TEXTURE_WRAP_MIRROR_CLAMP]:
  SetTextureWrap(filterTex, wrap)
  check(filterTex.internalSampler != nil, "SetTextureWrap " & $wrap)
SetTextureFilter(filterTex, TEXTURE_FILTER_ANISOTROPIC_16X)
SetTextureWrap(filterTex, TEXTURE_WRAP_REPEAT)
drawFrames(proc() = DrawTexture(filterTex, 10, 10, WHITE))
check(screenPixel(12, 12).r > 100,
      "anisotropic-filtered texture still draws")

# NPatch: 24x24 source, 8px borders; corners RED, edges GREEN,
# center BLUE. Drawn at 96x96: corners stay 8px.
var npImg = GenImageColor(24, 24, BLUE)
ImageDrawRectangle(npImg, 0, 0, 24, 8, GREEN)
ImageDrawRectangle(npImg, 0, 16, 24, 8, GREEN)
ImageDrawRectangle(npImg, 0, 8, 8, 8, GREEN)
ImageDrawRectangle(npImg, 16, 8, 8, 8, GREEN)
ImageDrawRectangle(npImg, 0, 0, 8, 8, RED)
ImageDrawRectangle(npImg, 16, 0, 8, 8, RED)
ImageDrawRectangle(npImg, 0, 16, 8, 8, RED)
ImageDrawRectangle(npImg, 16, 16, 8, 8, RED)
var npTex = LoadTextureFromImage(npImg)
let npInfo = NPatchInfo(source: rect(0, 0, 24, 24), left: 8, top: 8,
                        right: 8, bottom: 8,
                        layout: NPATCH_NINE_PATCH.ord)
drawFrames(proc() =
  DrawTextureNPatch(npTex, npInfo, rect(10, 10, 96, 96), vec2(0, 0),
                    0, WHITE))
check(near(screenPixel(14, 14), RED, 4), "NPatch corner stays red")
check(near(screenPixel(58, 14), GREEN, 4), "NPatch top edge green")
check(near(screenPixel(58, 58), BLUE, 4), "NPatch center blue")
check(near(screenPixel(102, 102), RED, 4), "NPatch far corner red")
let npThree = NPatchInfo(source: rect(0, 0, 24, 24), left: 8, top: 8,
                         right: 8, bottom: 8,
                         layout: NPATCH_THREE_PATCH_HORIZONTAL.ord)
drawFrames(proc() =
  DrawTextureNPatch(npTex, npThree, rect(10, 10, 96, 24), vec2(0, 0),
                    0, WHITE))
check(near(screenPixel(14, 22), GREEN, 4) and
      near(screenPixel(58, 22), BLUE, 4),
      "NPatch three-patch horizontal")

# cubemap layouts
var cubeImg = GenImageColor(96, 16, RED) # 6 faces of 16, horizontal
let faceColors = [RED, GREEN, BLUE, YELLOW, PURPLE, ORANGE]
for i in 0 ..< 6:
  ImageDrawRectangle(cubeImg, i * 16, 0, 16, 16, faceColors[i])
var cubemap = LoadTextureCubemap(cubeImg,
                                 CUBEMAP_LAYOUT_LINE_HORIZONTAL)
check(IsTextureValid(cubemap) and cubemap.width == 16 and
      cubemap.height == 16, "LoadTextureCubemap line horizontal")
var cubemapAuto = LoadTextureCubemap(cubeImg,
                                     CUBEMAP_LAYOUT_AUTO_DETECT)
check(IsTextureValid(cubemapAuto) and cubemapAuto.width == 16,
      "LoadTextureCubemap auto detect")
var crossImg = GenImageColor(64, 48, RED) # 4x3 cross, face 16
var cubemapCross = LoadTextureCubemap(crossImg,
                                      CUBEMAP_LAYOUT_CROSS_FOUR_BY_THREE)
check(IsTextureValid(cubemapCross) and cubemapCross.width == 16,
      "LoadTextureCubemap cross 4x3")
var crossImg2 = GenImageColor(48, 64, RED) # 3x4 cross
var cubemapCross2 = LoadTextureCubemap(crossImg2,
                                       CUBEMAP_LAYOUT_CROSS_THREE_BY_FOUR)
check(IsTextureValid(cubemapCross2) and cubemapCross2.width == 16,
      "LoadTextureCubemap cross 3x4")
var vertImg = GenImageColor(16, 96, RED)
var cubemapVert = LoadTextureCubemap(vertImg,
                                     CUBEMAP_LAYOUT_LINE_VERTICAL)
check(IsTextureValid(cubemapVert) and cubemapVert.width == 16,
      "LoadTextureCubemap line vertical")

# text with the real default font atlas
var fontText = ImageText("Hi", 32, WHITE)
var fontPixels = 0
for y in 0 ..< fontText.height:
  for x in 0 ..< fontText.width:
    if GetImageColor(fontText, x, y).a > 100: inc fontPixels
check(fontPixels > 20, "ImageText with default font pixels: " &
      $fontPixels)
var fontDraw = GenImageColor(96, 48, BLACK)
ImageDrawTextEx(fontDraw, GetFontDefault(), "Hi", vec2(2, 2), 32, 1,
                WHITE)
var fontDrawPixels = 0
for y in 0 ..< 48:
  for x in 0 ..< 96:
    if GetImageColor(fontDraw, x, y).r > 100: inc fontDrawPixels
check(fontDrawPixels > 20, "ImageDrawTextEx default font pixels: " &
      $fontDrawPixels)

# compressed upload: BC1 raw blocks if the driver supports them,
# ETC must fail gracefully (no SDL_GPU equivalent)
var bcImg = newImage(16, 16, PIXELFORMAT_COMPRESSED_DXT1_RGBA)
for i in 0 ..< bcImg.data.len: bcImg.data[i] = 0xFF
var bcTex = LoadTextureFromImage(bcImg)
if IsTextureValid(bcTex):
  echo "  ok: LoadTextureFromImage DXT1/BC1 uploaded"
  inc checks
  UnloadTexture(bcTex)
else:
  echo "  note: DXT1/BC1 not supported by this driver, skipped"
var etcImg = newImage(16, 16, PIXELFORMAT_COMPRESSED_ETC2_RGB)
var etcTex = LoadTextureFromImage(etcImg)
check(not IsTextureValid(etcTex),
      "LoadTextureFromImage ETC2 fails gracefully (no SDL_GPU format)")

UnloadTexture(grayTex)
UnloadTexture(updTex)
UnloadTexture(mipTex)
UnloadTexture(genMipTex)
UnloadTexture(filterTex)
UnloadTexture(npTex)
UnloadTexture(cubemap)
UnloadTexture(cubemapAuto)
UnloadTexture(cubemapCross)
UnloadTexture(cubemapCross2)
UnloadTexture(cubemapVert)
CloseWindow()
echo fmt"result: {checks - failures}/{checks} checks passed"
quit(if failures == 0: 0 else: 1)
