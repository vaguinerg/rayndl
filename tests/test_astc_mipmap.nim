## test_astc_mipmap — pre-compressed textures (.astc/KTX1/KTX2
## containers, ASTC/BC upload, void-extent CPU fallback) and
## GenTextureMipmaps (GPU blit + generate, minification quality).
## CPU asserts always run; GPU pixel checks run when a Vulkan/Metal
## driver is available, otherwise they print SKIP. On a GPU without
## ASTC support the ASTC checks exercise the constant-block CPU
## fallback and say so instead of pretending raw upload worked.
## Run headless like test_rayndl (Xvfb + SwiftShader Vulkan):
##   VK_ICD_FILENAMES=/opt/meta-chromium/vk_swiftshader_icd.json \
##   LD_LIBRARY_PATH=build/sdl-linux xvfb-run nim c -r \
##     tests/test_astc_mipmap.nim

import std/[os, strformat]
import rayndl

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

proc constantAstcBlock(color: Color): array[16, uint8] =
  ## LDR void-extent (constant-color) ASTC block, the form
  ## encoders emit for solid areas: FC FD FF.. + UNORM16 RGBA.
  result = [0xFC'u8, 0xFD, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF,
            0, 0, 0, 0, 0, 0, 0, 0]
  for ch, v in [color.r, color.g, color.b, color.a]:
    let v16 = v.int * 257 # 0..255 -> 0..65535
    result[8 + ch * 2] = uint8(v16 and 0xFF)
    result[9 + ch * 2] = uint8(v16 shr 8)

proc constantAstcImage(w, h, format: int, color: Color): Image =
  result = newImage(w, h, format)
  let blk = constantAstcBlock(color)
  for off in countup(0, result.data.len - 16, 16):
    copyMem(addr result.data[off], unsafeAddr blk[0], 16)

proc addMipLevel(image: var Image, color: Color) =
  ## Append one constant-color ASTC mip level to an image.
  let level = image.mipmaps
  let lw = max(image.width shr level, 1)
  let lh = max(image.height shr level, 1)
  let size = GetPixelDataSize(lw, lh, image.format)
  let blk = constantAstcBlock(color)
  let start = image.data.len
  image.data.setLen(start + size)
  for off in countup(start, start + size - 16, 16):
    copyMem(addr image.data[off], unsafeAddr blk[0], 16)
  inc image.mipmaps

echo "== compressed sizes / formats (CPU) =="
check(GetPixelDataSize(10, 10, PIXELFORMAT_COMPRESSED_ASTC_4x4_RGBA) ==
      144, "ASTC 4x4 10x10 rounds up to 3x3 blocks")
check(GetPixelDataSize(10, 10, PIXELFORMAT_COMPRESSED_ASTC_8x8_RGBA) ==
      64, "ASTC 8x8 10x10 rounds up to 2x2 blocks")
check(GetPixelDataSize(1, 1, PIXELFORMAT_COMPRESSED_ASTC_8x8_RGBA) ==
      16, "ASTC 8x8 1x1 is one block")
check(GetPixelDataSize(13, 7, PIXELFORMAT_COMPRESSED_ASTC_6x6_RGBA) ==
      96, "ASTC 6x6 13x7 is 3x2 blocks")
check(GetPixelDataSize(10, 10, PIXELFORMAT_COMPRESSED_DXT1_RGBA) == 72,
      "DXT1 10x10 rounds up to 3x3 blocks")
check(GetPixelDataSize(16, 16, PIXELFORMAT_COMPRESSED_BC7_RGBA) == 256,
      "BC7 16x16")
check(GetPixelDataSize(16, 16, PIXELFORMAT_COMPRESSED_ASTC_8x8_RGBA) ==
      64, "ASTC 8x8 16x16 (raylib size unchanged)")
check(astcFormatForBlockSize(6, 5) ==
      PIXELFORMAT_COMPRESSED_ASTC_6x5_RGBA and
      astcBlockSize(PIXELFORMAT_COMPRESSED_ASTC_6x5_RGBA) == (6, 5),
      "ASTC block size <-> format")
check(astcFormatForBlockSize(7, 7) == 0, "ASTC 7x7 does not exist")
check(maxMipLevels(64, 64) == 7 and maxMipLevels(100, 60) == 7 and
      maxMipLevels(1, 1) == 1, "maxMipLevels")

echo "== .astc / KTX containers (CPU) =="
let teal = Color(r: 32, g: 180, b: 90, a: 255)
var astcImg = constantAstcImage(20, 12,
  PIXELFORMAT_COMPRESSED_ASTC_6x6_RGBA, teal)
let astcBytes = ExportImageToMemory(astcImg, ".astc")
check(astcBytes.len == 16 + astcImg.data.len, "ExportImage .astc size")
var astcBack = LoadImageFromMemory(".astc", astcBytes)
check(astcBack.width == 20 and astcBack.height == 12 and
      astcBack.format == PIXELFORMAT_COMPRESSED_ASTC_6x6_RGBA and
      astcBack.mipmaps == 1 and astcBack.data == astcImg.data,
      ".astc roundtrip")
createDir("build")
proc writeBytes(fileName: string, bytes: openArray[uint8]) =
  var f = open(fileName, fmWrite)
  if bytes.len > 0:
    discard f.writeBuffer(unsafeAddr bytes[0], bytes.len)
  f.close()
writeBytes("build/test_astc_mipmap.bin", astcBytes)
var sniffed = LoadImage("build/test_astc_mipmap.bin")
check(sniffed.format == PIXELFORMAT_COMPRESSED_ASTC_6x6_RGBA and
      sniffed.width == 20, "LoadImage sniffs .astc magic, any extension")
var truncated = LoadImageFromMemory(".astc", astcBytes[0 ..< 20])
check(not IsImageValid(truncated), "truncated .astc rejected")

# KTX1 with a baked mip chain, one constant color per level.
var chainImg = constantAstcImage(32, 32,
  PIXELFORMAT_COMPRESSED_ASTC_8x8_RGBA, RED)
for color in [GREEN, BLUE, YELLOW, MAGENTA]:
  chainImg.addMipLevel(color)
check(chainImg.mipmaps == 5, "built 5-level ASTC chain")
let ktxBytes = ExportImageToMemory(chainImg, ".ktx")
var ktxBack = LoadImageFromMemory(".ktx", ktxBytes)
check(ktxBack.width == 32 and ktxBack.mipmaps == 5 and
      ktxBack.format == PIXELFORMAT_COMPRESSED_ASTC_8x8_RGBA and
      ktxBack.data == chainImg.data, "KTX1 roundtrip with mip chain")
var cubeKtx = ktxBytes
cubeKtx[52] = 6 # faces field: pretend it is a cubemap
check(not IsImageValid(LoadImageFromMemory(".ktx", cubeKtx)),
      "KTX cubemap rejected with a log message")

# Hand-built KTX2: ASTC 4x4, 16x16, 2 levels, no supercompression.
proc buildKtx2(supercompression: uint32): seq[uint8] =
  proc addU32(buf: var seq[uint8], v: uint32) =
    for i in 0 ..< 4: buf.add(uint8((v shr (8 * i)) and 0xFF))
  proc addU64(buf: var seq[uint8], v: uint64) =
    for i in 0 ..< 8: buf.add(uint8((v shr (8 * i)) and 0xFF))
  let level0 = constantAstcImage(16, 16,
    PIXELFORMAT_COMPRESSED_ASTC_4x4_RGBA, teal).data
  let level1 = constantAstcImage(8, 8,
    PIXELFORMAT_COMPRESSED_ASTC_4x4_RGBA, MAGENTA).data
  let dataStart = 80 + 2 * 24
  result = @[0xAB'u8, 0x4B, 0x54, 0x58, 0x20, 0x32, 0x30, 0xBB,
             0x0D, 0x0A, 0x1A, 0x0A]
  result.addU32(157) # vkFormat ASTC_4x4_UNORM
  result.addU32(1)   # typeSize
  result.addU32(16); result.addU32(16) # width, height
  result.addU32(0)   # pixelDepth
  result.addU32(0)   # layerCount
  result.addU32(1)   # faceCount
  result.addU32(2)   # levelCount
  result.addU32(supercompression)
  result.addU32(0); result.addU32(0) # dfd offset/length (unused here)
  result.addU32(0); result.addU32(0) # kvd offset/length
  result.addU64(0); result.addU64(0) # sgd offset/length
  result.addU64(dataStart.uint64)
  result.addU64(level0.len.uint64)
  result.addU64(level0.len.uint64)
  result.addU64((dataStart + level0.len).uint64)
  result.addU64(level1.len.uint64)
  result.addU64(level1.len.uint64)
  result.add(level0)
  result.add(level1)

var ktx2Back = LoadImageFromMemory(".ktx2", buildKtx2(0))
check(ktx2Back.width == 16 and ktx2Back.mipmaps == 2 and
      ktx2Back.format == PIXELFORMAT_COMPRESSED_ASTC_4x4_RGBA and
      ktx2Back.data.len == 256 + 64, "KTX2 ASTC with mip chain")
check(not IsImageValid(LoadImageFromMemory(".ktx2", buildKtx2(2))),
      "KTX2 Zstd supercompression rejected with a log message")

echo "== void-extent CPU decode (CPU) =="
var decoded = decodeAstcConstantBlocks(astcImg)
check(IsImageValid(decoded) and decoded.width == 20 and
      near(GetImageColor(decoded, 0, 0), teal, 1) and
      near(GetImageColor(decoded, 19, 11), teal, 1),
      "constant ASTC blocks decode to the constant color")
var generalAstc = newImage(8, 8, PIXELFORMAT_COMPRESSED_ASTC_4x4_RGBA)
check(not IsImageValid(decodeAstcConstantBlocks(generalAstc)),
      "general ASTC blocks are not CPU-decoded (clear failure)")

echo "== GPU =="
InitWindow(320, 240, "rayndl test_astc_mipmap")
if not IsWindowReady():
  echo "  SKIP: no GPU/Vulkan driver; GPU checks not run."
  echo fmt"result: {checks - failures}/{checks} checks (CPU only)"
  quit(if failures == 0: 0 else: 1)

proc screenPixel(x, y: int): Color =
  let img = GetScreenshotImage()
  if img.width == 0: return BLANK
  GetImageColor(img, x * img.width div 320, y * img.height div 240)

proc drawFrames(draw: proc()) =
  for frame in 0 ..< 3:
    BeginDrawing()
    ClearBackground(BLACK)
    draw()
    discard LoadImageFromScreen()
    EndDrawing()

# ASTC upload (raw when supported, CPU fallback otherwise).
var astcTex = LoadTextureFromImage(constantAstcImage(64, 64,
  PIXELFORMAT_COMPRESSED_ASTC_4x4_RGBA, teal))
check(IsTextureValid(astcTex), "ASTC texture loads")
if IsTextureValid(astcTex):
  if astcTex.format == PIXELFORMAT_COMPRESSED_ASTC_4x4_RGBA:
    echo "  note: raw ASTC upload path (GPU supports ASTC)"
  else:
    echo "  note: CPU void-extent fallback path (no ASTC on GPU)"
  drawFrames(proc() = DrawTexture(astcTex, 10, 10, WHITE))
  check(near(screenPixel(42, 42), teal, 6),
        "ASTC texture draws its color: " & $screenPixel(42, 42))

# Baked mip chain: minified sampling must come from a deep level.
var chainTex = LoadTextureFromImage(chainImg)
check(IsTextureValid(chainTex) and chainTex.mipmaps == 5,
      "KTX-style ASTC mip chain uploads, levels=" & $chainTex.mipmaps)
if IsTextureValid(chainTex):
  SetTextureFilter(chainTex, TEXTURE_FILTER_TRILINEAR)
  drawFrames(proc() = DrawTexture(chainTex, 10, 10, WHITE))
  check(near(screenPixel(26, 26), RED, 24),
        "baked chain base level is red: " & $screenPixel(26, 26))
  drawFrames(proc() =
    DrawTexturePro(chainTex, rect(0, 0, 32, 32), rect(10, 10, 4, 4),
                   vec2(0, 0), 0, WHITE))
  let minified = screenPixel(12, 12)
  if chainTex.format == PIXELFORMAT_COMPRESSED_ASTC_8x8_RGBA:
    # LOD ~3: the yellow/magenta levels, not the red base.
    check(minified.r > 150 and (minified.g > 150 or minified.b > 60) and
          not near(minified, RED, 40),
          "minified sample uses baked deep mip: " & $minified)
  else:
    echo "  note: no ASTC on GPU, baked-chain sampling skipped; " &
         "fallback regenerated mips from the base level"
    check(minified.r > 150, "fallback minified stays red: " &
          $minified)
  GenTextureMipmaps(chainTex) # must not crash or lose the chain
  check(IsTextureValid(chainTex) and chainTex.mipmaps == 5,
        "GenTextureMipmaps on compressed texture keeps baked chain")

# GenTextureMipmaps: 1px checkerboard minified must average to
# gray, which only happens with a real mip chain.
var checker = GenImageChecked(64, 64, 64, 64, WHITE, BLACK) # 1px checks
var checkerTex = LoadTextureFromImage(checker)
let checkerId = checkerTex.id
GenTextureMipmaps(checkerTex)
check(checkerTex.mipmaps == 7 and checkerTex.id == checkerId and
      IsTextureValid(checkerTex),
      "GenTextureMipmaps full chain, id preserved")
SetTextureFilter(checkerTex, TEXTURE_FILTER_TRILINEAR)
drawFrames(proc() =
  DrawTexturePro(checkerTex, rect(0, 0, 64, 64), rect(10, 10, 8, 8),
                 vec2(0, 0), 0, WHITE))
let avg = screenPixel(14, 14)
check(avg.r.int in 90 .. 165 and abs(avg.r.int - avg.g.int) < 12,
      "minified checkerboard averages to gray (mips work): " & $avg)
drawFrames(proc() = DrawTexture(checkerTex, 10, 10, WHITE))
check(screenPixel(10, 10).r > 200 or screenPixel(11, 10).r > 200,
      "base level still sharp after GenTextureMipmaps")

# NPOT solid color: chain generation and minified color.
var npotTex = LoadTextureFromImage(GenImageColor(100, 60, GOLD))
GenTextureMipmaps(npotTex)
check(npotTex.mipmaps == 7 and IsTextureValid(npotTex),
      "GenTextureMipmaps NPOT 100x60 levels=" & $npotTex.mipmaps)
SetTextureFilter(npotTex, TEXTURE_FILTER_TRILINEAR)
drawFrames(proc() =
  DrawTexturePro(npotTex, rect(0, 0, 100, 60), rect(10, 10, 10, 6),
                 vec2(0, 0), 0, WHITE))
check(near(screenPixel(15, 13), GOLD, 10),
      "NPOT mipmapped texture draws minified: " & $screenPixel(15, 13))

# DXT1/BC1 constant block upload when the driver supports BC.
var bcImg = newImage(16, 16, PIXELFORMAT_COMPRESSED_DXT1_RGBA)
let rgb565 = uint16(((teal.r.int shr 3) shl 11) or
                    ((teal.g.int shr 2) shl 5) or (teal.b.int shr 3))
for off in countup(0, bcImg.data.len - 8, 8):
  bcImg.data[off] = uint8(rgb565 and 0xFF)
  bcImg.data[off + 1] = uint8(rgb565 shr 8)
  bcImg.data[off + 2] = uint8(rgb565 and 0xFF)
  bcImg.data[off + 3] = uint8(rgb565 shr 8)
  # index bytes stay 0: every texel takes color0
var bcTex = LoadTextureFromImage(bcImg)
if IsTextureValid(bcTex):
  drawFrames(proc() = DrawTexture(bcTex, 10, 10, WHITE))
  check(near(screenPixel(18, 18), teal, 16),
        "DXT1/BC1 texture draws its color: " & $screenPixel(18, 18))
  UnloadTexture(bcTex)
else:
  echo "  note: DXT1/BC1 not supported by this driver, skipped"

# LoadTexture straight from a .ktx file on disk.
writeBytes("build/test_astc_mipmap.ktx", ktxBytes)
var fileTex = LoadTexture("build/test_astc_mipmap.ktx")
check(IsTextureValid(fileTex) and fileTex.mipmaps == 5,
      "LoadTexture .ktx file with mip chain")
if IsTextureValid(fileTex):
  drawFrames(proc() = DrawTexture(fileTex, 10, 10, WHITE))
  check(near(screenPixel(26, 26), RED, 24),
        "LoadTexture .ktx draws base level: " & $screenPixel(26, 26))
  UnloadTexture(fileTex)

UnloadTexture(astcTex)
UnloadTexture(chainTex)
UnloadTexture(checkerTex)
UnloadTexture(npotTex)
CloseWindow()
echo fmt"result: {checks - failures}/{checks} checks passed"
quit(if failures == 0: 0 else: 1)
