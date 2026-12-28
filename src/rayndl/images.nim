## images.nim — CPU images and colors, raylib API (module: textures,
## image half). PNG/JPG/BMP/TGA/GIF/HDR via vendored stb_image /
## stb_image_write (public domain).
##
## Pixel storage: `Image.data` holds the base level in the image's own
## PixelFormat (not always RGBA8); when `mipmaps > 1` the smaller
## levels follow the base level back to back, as in raylib. All
## uncompressed formats (grayscale, R5G6B5, float, half float, ...)
## convert through a normalized float intermediate, so every
## manipulation/drawing command works in every uncompressed format
## and preserves it. Compressed formats (DXT/BC, ETC, PVRT, ASTC)
## can be loaded raw (LoadImageRaw), from pre-compressed container
## files (.astc, .ktx, .ktx2 — see the container section below,
## mip chains included), sized with GetPixelDataSize, exported as
## code or back to .astc/.ktx, and uploaded to the GPU raw when the
## driver supports the format (see textures.nim); like raylib, CPU
## manipulation of compressed data is not supported, and rayndl
## never encodes ASTC at load time (encoding is an offline step,
## e.g. astcenc; the .astc/.ktx file is the cache).
##
## NOTE: rayndl.nim must `import rayndl/images` and export it for
## these commands to be reachable through `import rayndl`.

import std/[math, os, random, strutils, tables, unicode]
import ./types
import sdl3 except Color, GamepadButton, GamepadAxis, Texture, BlendMode,
  PixelFormat
import ./backend
import ./text

# stb_image_impl.c / stb_image_write_impl.c are compiled by
# backend.nim; only declare the entry points here.
proc stbiLoad(filename: cstring, x, y, comp: ptr cint,
              reqComp: cint): ptr uint8 {.importc: "stbi_load", cdecl.}
proc stbiLoadFromMemory(buffer: ptr uint8, len: cint, x, y, comp: ptr cint,
                        reqComp: cint): ptr uint8
  {.importc: "stbi_load_from_memory", cdecl.}
proc stbiLoadf(filename: cstring, x, y, comp: ptr cint,
               reqComp: cint): ptr cfloat {.importc: "stbi_loadf", cdecl.}
proc stbiLoadfFromMemory(buffer: ptr uint8, len: cint, x, y, comp: ptr cint,
                         reqComp: cint): ptr cfloat
  {.importc: "stbi_loadf_from_memory", cdecl.}
proc stbiLoadGifFromMemory(buffer: ptr uint8, len: cint,
                           delays: ptr ptr cint, x, y, z, comp: ptr cint,
                           reqComp: cint): ptr uint8
  {.importc: "stbi_load_gif_from_memory", cdecl.}
proc stbiImageFree(p: pointer) {.importc: "stbi_image_free", cdecl.}
type StbiWriteFunc = proc(context: pointer, data: pointer, size: cint)
  {.cdecl.}
proc stbiWritePngToFunc(fn: StbiWriteFunc, context: pointer, w, h,
                        comp: cint, data: pointer, stride: cint): cint
  {.importc: "stbi_write_png_to_func", cdecl.}
proc stbiWriteBmpToFunc(fn: StbiWriteFunc, context: pointer, w, h,
                        comp: cint, data: pointer): cint
  {.importc: "stbi_write_bmp_to_func", cdecl.}
proc stbiWriteTgaToFunc(fn: StbiWriteFunc, context: pointer, w, h,
                        comp: cint, data: pointer): cint
  {.importc: "stbi_write_tga_to_func", cdecl.}
proc stbiWriteJpgToFunc(fn: StbiWriteFunc, context: pointer, w, h,
                        comp: cint, data: pointer,
                        quality: cint): cint
  {.importc: "stbi_write_jpg_to_func", cdecl.}
proc stbiWriteHdrToFunc(fn: StbiWriteFunc, context: pointer, w, h,
                        comp: cint, data: pointer): cint
  {.importc: "stbi_write_hdr_to_func", cdecl.}

# ------------------------------------------------------------- enums
# raylib.h values. These live here (not types.nim) for now; NPatchInfo
# itself is already in types.nim.
type CubemapLayout* = enum
  CUBEMAP_LAYOUT_AUTO_DETECT = 0
  CUBEMAP_LAYOUT_LINE_VERTICAL = 1
  CUBEMAP_LAYOUT_LINE_HORIZONTAL = 2
  CUBEMAP_LAYOUT_CROSS_THREE_BY_FOUR = 3
  CUBEMAP_LAYOUT_CROSS_FOUR_BY_THREE = 4

type NPatchLayout* = enum
  NPATCH_NINE_PATCH = 0
  NPATCH_THREE_PATCH_VERTICAL = 1
  NPATCH_THREE_PATCH_HORIZONTAL = 2

# Compressed PixelFormat values (types.nim's PixelFormat enum stops at
# the uncompressed formats). Plain int constants so they can be used
# anywhere a format int is expected.
const
  PIXELFORMAT_COMPRESSED_DXT1_RGB* = 14
  PIXELFORMAT_COMPRESSED_DXT1_RGBA* = 15
  PIXELFORMAT_COMPRESSED_DXT3_RGBA* = 16
  PIXELFORMAT_COMPRESSED_DXT5_RGBA* = 17
  PIXELFORMAT_COMPRESSED_ETC1_RGB* = 18
  PIXELFORMAT_COMPRESSED_ETC2_RGB* = 19
  PIXELFORMAT_COMPRESSED_ETC2_EAC_RGBA* = 20
  PIXELFORMAT_COMPRESSED_PVRT_RGB* = 21
  PIXELFORMAT_COMPRESSED_PVRT_RGBA* = 22
  PIXELFORMAT_COMPRESSED_ASTC_4x4_RGBA* = 23
  PIXELFORMAT_COMPRESSED_ASTC_8x8_RGBA* = 24
  # rayndl extensions (raylib's PixelFormat stops at 24): the other
  # 2D ASTC footprints SDL_GPU exposes, plus BC7. They behave like
  # the raylib compressed formats everywhere (isCompressedFormat,
  # GetPixelDataSize, raw GPU upload); only rlGetPixelFormatName and
  # friends do not know their names.
  PIXELFORMAT_COMPRESSED_ASTC_5x4_RGBA* = 25
  PIXELFORMAT_COMPRESSED_ASTC_5x5_RGBA* = 26
  PIXELFORMAT_COMPRESSED_ASTC_6x5_RGBA* = 27
  PIXELFORMAT_COMPRESSED_ASTC_6x6_RGBA* = 28
  PIXELFORMAT_COMPRESSED_ASTC_8x5_RGBA* = 29
  PIXELFORMAT_COMPRESSED_ASTC_8x6_RGBA* = 30
  PIXELFORMAT_COMPRESSED_ASTC_10x5_RGBA* = 31
  PIXELFORMAT_COMPRESSED_ASTC_10x6_RGBA* = 32
  PIXELFORMAT_COMPRESSED_ASTC_10x8_RGBA* = 33
  PIXELFORMAT_COMPRESSED_ASTC_10x10_RGBA* = 34
  PIXELFORMAT_COMPRESSED_ASTC_12x10_RGBA* = 35
  PIXELFORMAT_COMPRESSED_ASTC_12x12_RGBA* = 36
  PIXELFORMAT_COMPRESSED_BC7_RGBA* = 37

const FmtRGBA8 = PIXELFORMAT_UNCOMPRESSED_R8G8B8A8.ord

proc isCompressedFormat*(format: int): bool {.inline.} =
  ## Check whether a pixel format is a compressed format
  format >= PIXELFORMAT_COMPRESSED_DXT1_RGB

proc bitsPerPixel(format: int): int =
  case format
  of PIXELFORMAT_UNCOMPRESSED_GRAYSCALE.ord: 8
  of PIXELFORMAT_UNCOMPRESSED_GRAY_ALPHA.ord,
     PIXELFORMAT_UNCOMPRESSED_R5G6B5.ord,
     PIXELFORMAT_UNCOMPRESSED_R5G5B5A1.ord,
     PIXELFORMAT_UNCOMPRESSED_R4G4B4A4.ord,
     PIXELFORMAT_UNCOMPRESSED_R16.ord: 16
  of PIXELFORMAT_UNCOMPRESSED_R8G8B8.ord: 24
  of PIXELFORMAT_UNCOMPRESSED_R8G8B8A8.ord,
     PIXELFORMAT_UNCOMPRESSED_R32.ord: 32
  of PIXELFORMAT_UNCOMPRESSED_R16G16B16.ord: 48
  of PIXELFORMAT_UNCOMPRESSED_R16G16B16A16.ord: 64
  of PIXELFORMAT_UNCOMPRESSED_R32G32B32.ord: 96
  of PIXELFORMAT_UNCOMPRESSED_R32G32B32A32.ord: 128
  of PIXELFORMAT_COMPRESSED_DXT1_RGB, PIXELFORMAT_COMPRESSED_DXT1_RGBA,
     PIXELFORMAT_COMPRESSED_ETC1_RGB, PIXELFORMAT_COMPRESSED_ETC2_RGB,
     PIXELFORMAT_COMPRESSED_PVRT_RGB, PIXELFORMAT_COMPRESSED_PVRT_RGBA: 4
  of PIXELFORMAT_COMPRESSED_DXT3_RGBA, PIXELFORMAT_COMPRESSED_DXT5_RGBA,
     PIXELFORMAT_COMPRESSED_ETC2_EAC_RGBA,
     PIXELFORMAT_COMPRESSED_ASTC_4x4_RGBA: 8
  of PIXELFORMAT_COMPRESSED_ASTC_8x8_RGBA: 2
  else: 0

proc astcBlockSize*(format: int): tuple[w, h: int] =
  ## ASTC block footprint of a compressed format, (0, 0) when the
  ## format is not ASTC (rayndl helper).
  case format
  of PIXELFORMAT_COMPRESSED_ASTC_4x4_RGBA: (4, 4)
  of PIXELFORMAT_COMPRESSED_ASTC_5x4_RGBA: (5, 4)
  of PIXELFORMAT_COMPRESSED_ASTC_5x5_RGBA: (5, 5)
  of PIXELFORMAT_COMPRESSED_ASTC_6x5_RGBA: (6, 5)
  of PIXELFORMAT_COMPRESSED_ASTC_6x6_RGBA: (6, 6)
  of PIXELFORMAT_COMPRESSED_ASTC_8x5_RGBA: (8, 5)
  of PIXELFORMAT_COMPRESSED_ASTC_8x6_RGBA: (8, 6)
  of PIXELFORMAT_COMPRESSED_ASTC_8x8_RGBA: (8, 8)
  of PIXELFORMAT_COMPRESSED_ASTC_10x5_RGBA: (10, 5)
  of PIXELFORMAT_COMPRESSED_ASTC_10x6_RGBA: (10, 6)
  of PIXELFORMAT_COMPRESSED_ASTC_10x8_RGBA: (10, 8)
  of PIXELFORMAT_COMPRESSED_ASTC_10x10_RGBA: (10, 10)
  of PIXELFORMAT_COMPRESSED_ASTC_12x10_RGBA: (12, 10)
  of PIXELFORMAT_COMPRESSED_ASTC_12x12_RGBA: (12, 12)
  else: (0, 0)

proc astcFormatForBlockSize*(blockW, blockH: int): int =
  ## Compressed format for an ASTC block footprint, 0 when SDL_GPU
  ## has no such 2D format (rayndl helper).
  for format in PIXELFORMAT_COMPRESSED_ASTC_4x4_RGBA ..
                PIXELFORMAT_COMPRESSED_ASTC_12x12_RGBA:
    let bs = astcBlockSize(format)
    if bs.w == blockW and bs.h == blockH: return format
  0

proc compressedBlockInfo(format: int):
    tuple[w, h, bytes: int] =
  ## Block footprint and byte size of a compressed format;
  ## (0, 0, 0) for uncompressed formats and for PVRT, whose storage
  ## is not a simple block grid (GetPixelDataSize keeps the raylib
  ## bits-per-pixel formula for it).
  let astc = astcBlockSize(format)
  if astc.w > 0: return (astc.w, astc.h, 16)
  case format
  of PIXELFORMAT_COMPRESSED_DXT1_RGB, PIXELFORMAT_COMPRESSED_DXT1_RGBA,
     PIXELFORMAT_COMPRESSED_ETC1_RGB,
     PIXELFORMAT_COMPRESSED_ETC2_RGB: (4, 4, 8)
  of PIXELFORMAT_COMPRESSED_DXT3_RGBA, PIXELFORMAT_COMPRESSED_DXT5_RGBA,
     PIXELFORMAT_COMPRESSED_ETC2_EAC_RGBA,
     PIXELFORMAT_COMPRESSED_BC7_RGBA: (4, 4, 16)
  else: (0, 0, 0)

proc GetPixelDataSize*(width, height, format: int): int =
  ## Size in bytes of width*height pixels in `format`. Block
  ## formats round each dimension up to whole blocks, so e.g. a
  ## 10x10 ASTC 4x4 image is 3x3 blocks = 144 bytes (raylib's
  ## bits-per-pixel formula undercounts non-multiple sizes and
  ## would truncate the GPU upload; sizes raylib got right, like
  ## 16x16 or the tiny-image minimum block, are unchanged).
  if width <= 0 or height <= 0: return 0
  let blk = compressedBlockInfo(format)
  if blk.bytes > 0:
    return ((width + blk.w - 1) div blk.w) *
           ((height + blk.h - 1) div blk.h) * blk.bytes
  let bpp = bitsPerPixel(format)
  result = int(bpp.float64 / 8.0 * width.float64 * height.float64)
  if width < 4 and height < 4:
    if format >= PIXELFORMAT_COMPRESSED_DXT1_RGB and
       format < PIXELFORMAT_COMPRESSED_DXT3_RGBA:
      result = 8
    elif format >= PIXELFORMAT_COMPRESSED_DXT3_RGBA and
         format < PIXELFORMAT_COMPRESSED_ASTC_8x8_RGBA:
      result = 16

proc bytesPerPixel*(format: int): int =
  ## Bytes per pixel for uncompressed formats, 0 for compressed/unknown.
  if isCompressedFormat(format): 0 else: bitsPerPixel(format) div 8

# ------------------------------------------------------ half <-> float
proc halfToFloat(h: uint16): float32 =
  let sign = uint32(h shr 15) shl 31
  let exp = int((h shr 10) and 0x1F)
  let frac = uint32(h and 0x3FF)
  var bits: uint32
  if exp == 0:
    if frac == 0:
      bits = sign
    else:
      # subnormal half -> normalized float
      var e = -14
      var f = frac
      while (f and 0x400) == 0:
        f = f shl 1
        dec e
      f = f and 0x3FF
      bits = sign or (uint32(e + 127) shl 23) or (f shl 13)
  elif exp == 31:
    bits = sign or 0x7F800000'u32 or (frac shl 13) # inf / nan
  else:
    bits = sign or (uint32(exp - 15 + 127) shl 23) or (frac shl 13)
  cast[float32](bits)

proc floatToHalf(f: float32): uint16 =
  let bits = cast[uint32](f)
  let sign = uint16((bits shr 16) and 0x8000)
  let exp = int((bits shr 23) and 0xFF) - 127
  let frac = bits and 0x7FFFFF
  if exp >= 16:
    return sign or 0x7C00 # inf (or overflow)
  if exp < -24:
    return sign # underflow to zero
  if exp < -14:
    # subnormal half
    var m = frac or 0x800000
    let shift = (-14 - exp)
    var half = m shr (shift + 13)
    let rem = m and ((1'u32 shl (shift + 13)) - 1)
    let halfway = 1'u32 shl (shift + 12)
    if rem > halfway or (rem == halfway and (half and 1) == 1):
      inc half
    return sign or uint16(half)
  var half = sign or uint16(exp + 15) shl 10 or uint16(frac shr 13)
  let rem = frac and 0x1FFF
  if rem > 0x1000 or (rem == 0x1000 and (half and 1) == 1):
    inc half
  half

# ------------------------------------------- normalized float pixels
# Internal working representation: RGBA float32, nominally [0..1]
# (float/half formats may hold values outside that range).
type PixF = array[4, float32]

proc clamp01(v: float32): float32 {.inline.} = clamp(v, 0.0'f32, 1.0'f32)
proc toByte(v: float32): uint8 {.inline.} =
  uint8(clamp01(v) * 255.0'f32 + 0.5'f32)
proc luminance(p: PixF): float32 {.inline.} =
  p[0] * 0.299'f32 + p[1] * 0.587'f32 + p[2] * 0.114'f32

proc readU16(data: openArray[uint8], off: int): uint16 {.inline.} =
  uint16(data[off]) or (uint16(data[off + 1]) shl 8)
proc writeU16(data: var openArray[uint8], off: int, v: uint16) {.inline.} =
  data[off] = uint8(v and 0xFF)
  data[off + 1] = uint8(v shr 8)
proc readF32(data: openArray[uint8], off: int): float32 {.inline.} =
  var bits: uint32
  copyMem(addr bits, unsafeAddr data[off], 4)
  cast[float32](bits)
proc writeF32(data: var openArray[uint8], off: int, v: float32) {.inline.} =
  let bits = cast[uint32](v)
  copyMem(addr data[off], unsafeAddr bits, 4)

proc readPixelF*(data: openArray[uint8], byteOff, format: int): PixF =
  ## One pixel as normalized RGBA floats. Compressed formats read as
  ## transparent black (raylib GetPixelColor behavior).
  case format
  of PIXELFORMAT_UNCOMPRESSED_GRAYSCALE.ord:
    let g = data[byteOff].float32 / 255
    [g, g, g, 1.0'f32]
  of PIXELFORMAT_UNCOMPRESSED_GRAY_ALPHA.ord:
    let g = data[byteOff].float32 / 255
    [g, g, g, data[byteOff + 1].float32 / 255]
  of PIXELFORMAT_UNCOMPRESSED_R5G6B5.ord:
    let v = readU16(data, byteOff)
    [(v shr 11).float32 / 31, ((v shr 5) and 0x3F).float32 / 63,
     (v and 0x1F).float32 / 31, 1.0'f32]
  of PIXELFORMAT_UNCOMPRESSED_R8G8B8.ord:
    [data[byteOff].float32 / 255, data[byteOff + 1].float32 / 255,
     data[byteOff + 2].float32 / 255, 1.0'f32]
  of PIXELFORMAT_UNCOMPRESSED_R5G5B5A1.ord:
    let v = readU16(data, byteOff)
    [(v shr 11).float32 / 31, ((v shr 6) and 0x1F).float32 / 31,
     ((v shr 1) and 0x1F).float32 / 31,
     if (v and 1) != 0: 1.0'f32 else: 0.0'f32]
  of PIXELFORMAT_UNCOMPRESSED_R4G4B4A4.ord:
    let v = readU16(data, byteOff)
    [(v shr 12).float32 / 15, ((v shr 8) and 0xF).float32 / 15,
     ((v shr 4) and 0xF).float32 / 15, (v and 0xF).float32 / 15]
  of FmtRGBA8:
    [data[byteOff].float32 / 255, data[byteOff + 1].float32 / 255,
     data[byteOff + 2].float32 / 255, data[byteOff + 3].float32 / 255]
  of PIXELFORMAT_UNCOMPRESSED_R32.ord:
    let g = readF32(data, byteOff)
    [g, g, g, 1.0'f32]
  of PIXELFORMAT_UNCOMPRESSED_R32G32B32.ord:
    [readF32(data, byteOff), readF32(data, byteOff + 4),
     readF32(data, byteOff + 8), 1.0'f32]
  of PIXELFORMAT_UNCOMPRESSED_R32G32B32A32.ord:
    [readF32(data, byteOff), readF32(data, byteOff + 4),
     readF32(data, byteOff + 8), readF32(data, byteOff + 12)]
  of PIXELFORMAT_UNCOMPRESSED_R16.ord:
    let g = halfToFloat(readU16(data, byteOff))
    [g, g, g, 1.0'f32]
  of PIXELFORMAT_UNCOMPRESSED_R16G16B16.ord:
    [halfToFloat(readU16(data, byteOff)),
     halfToFloat(readU16(data, byteOff + 2)),
     halfToFloat(readU16(data, byteOff + 4)), 1.0'f32]
  of PIXELFORMAT_UNCOMPRESSED_R16G16B16A16.ord:
    [halfToFloat(readU16(data, byteOff)),
     halfToFloat(readU16(data, byteOff + 2)),
     halfToFloat(readU16(data, byteOff + 4)),
     halfToFloat(readU16(data, byteOff + 6))]
  else:
    [0.0'f32, 0, 0, 0]

proc writePixelF*(data: var openArray[uint8], byteOff, format: int,
                  p: PixF) =
  ## Inverse of readPixelF. Integer formats clamp to [0..1] and round;
  ## float/half formats store the raw value. Grayscale formats store
  ## luminance; single-channel float/half store the red channel.
  case format
  of PIXELFORMAT_UNCOMPRESSED_GRAYSCALE.ord:
    data[byteOff] = toByte(luminance(p))
  of PIXELFORMAT_UNCOMPRESSED_GRAY_ALPHA.ord:
    data[byteOff] = toByte(luminance(p))
    data[byteOff + 1] = toByte(p[3])
  of PIXELFORMAT_UNCOMPRESSED_R5G6B5.ord:
    writeU16(data, byteOff,
      (uint16(clamp01(p[0]) * 31 + 0.5) shl 11) or
      (uint16(clamp01(p[1]) * 63 + 0.5) shl 5) or
      uint16(clamp01(p[2]) * 31 + 0.5))
  of PIXELFORMAT_UNCOMPRESSED_R8G8B8.ord:
    data[byteOff] = toByte(p[0])
    data[byteOff + 1] = toByte(p[1])
    data[byteOff + 2] = toByte(p[2])
  of PIXELFORMAT_UNCOMPRESSED_R5G5B5A1.ord:
    writeU16(data, byteOff,
      (uint16(clamp01(p[0]) * 31 + 0.5) shl 11) or
      (uint16(clamp01(p[1]) * 31 + 0.5) shl 6) or
      (uint16(clamp01(p[2]) * 31 + 0.5) shl 1) or
      (if p[3] > 0.5'f32: 1'u16 else: 0'u16))
  of PIXELFORMAT_UNCOMPRESSED_R4G4B4A4.ord:
    writeU16(data, byteOff,
      (uint16(clamp01(p[0]) * 15 + 0.5) shl 12) or
      (uint16(clamp01(p[1]) * 15 + 0.5) shl 8) or
      (uint16(clamp01(p[2]) * 15 + 0.5) shl 4) or
      uint16(clamp01(p[3]) * 15 + 0.5))
  of FmtRGBA8:
    data[byteOff] = toByte(p[0])
    data[byteOff + 1] = toByte(p[1])
    data[byteOff + 2] = toByte(p[2])
    data[byteOff + 3] = toByte(p[3])
  of PIXELFORMAT_UNCOMPRESSED_R32.ord:
    writeF32(data, byteOff, p[0])
  of PIXELFORMAT_UNCOMPRESSED_R32G32B32.ord:
    writeF32(data, byteOff, p[0])
    writeF32(data, byteOff + 4, p[1])
    writeF32(data, byteOff + 8, p[2])
  of PIXELFORMAT_UNCOMPRESSED_R32G32B32A32.ord:
    writeF32(data, byteOff, p[0])
    writeF32(data, byteOff + 4, p[1])
    writeF32(data, byteOff + 8, p[2])
    writeF32(data, byteOff + 12, p[3])
  of PIXELFORMAT_UNCOMPRESSED_R16.ord:
    writeU16(data, byteOff, floatToHalf(p[0]))
  of PIXELFORMAT_UNCOMPRESSED_R16G16B16.ord:
    writeU16(data, byteOff, floatToHalf(p[0]))
    writeU16(data, byteOff + 2, floatToHalf(p[1]))
    writeU16(data, byteOff + 4, floatToHalf(p[2]))
  of PIXELFORMAT_UNCOMPRESSED_R16G16B16A16.ord:
    writeU16(data, byteOff, floatToHalf(p[0]))
    writeU16(data, byteOff + 2, floatToHalf(p[1]))
    writeU16(data, byteOff + 4, floatToHalf(p[2]))
    writeU16(data, byteOff + 6, floatToHalf(p[3]))
  else:
    discard

proc pixToColor(p: PixF): Color {.inline.} =
  Color(r: toByte(p[0]), g: toByte(p[1]), b: toByte(p[2]),
        a: toByte(p[3]))
proc colorToPix(c: Color): PixF {.inline.} =
  [c.r.float32 / 255, c.g.float32 / 255, c.b.float32 / 255,
   c.a.float32 / 255]

# ------------------------------------------------------------ colors
proc ColorToHSV*(color: Color): Vector3 =
  ## Hue [0..360], saturation/value [0..1].
  let r = color.r.float32 / 255
  let g = color.g.float32 / 255
  let b = color.b.float32 / 255
  let maxc = max(r, max(g, b))
  let minc = min(r, min(g, b))
  let delta = maxc - minc
  var hue = 0.0'f32
  if delta > 0:
    if maxc == r:
      hue = 60 * (((g - b) / delta) mod 6)
    elif maxc == g:
      hue = 60 * ((b - r) / delta + 2)
    else:
      hue = 60 * ((r - g) / delta + 4)
    if hue < 0: hue += 360
  let sat = if maxc == 0: 0.0'f32 else: delta / maxc
  vec3(hue, sat, maxc)

proc ColorFromHSV*(hue, saturation, value: float32): Color =
  var h = hue mod 360
  if h < 0: h += 360
  let s = clamp01(saturation)
  let v = clamp01(value)
  let c = v * s
  let x = c * (1 - abs(((h / 60) mod 2) - 1))
  let m = v - c
  var r, g, b: float32
  if h < 60: (r, g, b) = (c, x, 0.0'f32)
  elif h < 120: (r, g, b) = (x, c, 0.0'f32)
  elif h < 180: (r, g, b) = (0.0'f32, c, x)
  elif h < 240: (r, g, b) = (0.0'f32, x, c)
  elif h < 300: (r, g, b) = (x, 0.0'f32, c)
  else: (r, g, b) = (c, 0.0'f32, x)
  Color(r: toByte(r + m), g: toByte(g + m), b: toByte(b + m), a: 255)

proc ColorBrightness*(color: Color, factor: float32): Color =
  ## factor [-1..1]: negative darkens towards black, positive
  ## lightens towards white (raylib formula).
  let f = clamp(factor, -1.0'f32, 1.0'f32)
  proc adj(v: uint8): uint8 =
    let x = v.float32
    uint8(if f < 0: x * (1 + f) else: (255 - x) * f + x)
  Color(r: adj(color.r), g: adj(color.g), b: adj(color.b), a: color.a)

proc ColorContrast*(color: Color, contrast: float32): Color =
  ## contrast [-1..1] (raylib formula).
  var c = clamp(contrast, -1.0'f32, 1.0'f32)
  c = (1 + c) * (1 + c)
  proc adj(v: uint8): uint8 =
    var p = v.float32 / 255 - 0.5'f32
    p = p * c + 0.5'f32
    toByte(p)
  Color(r: adj(color.r), g: adj(color.g), b: adj(color.b), a: color.a)

proc ColorAlphaBlend*(dst, src, tint: Color): Color =
  ## src (tinted) alpha-blended over dst, straight (non-premultiplied)
  ## alpha, raylib integer formula.
  proc mul(a, b: uint8): uint8 =
    uint8((a.uint32 * (b.uint32 + 1)) shr 8)
  let s = Color(r: mul(src.r, tint.r), g: mul(src.g, tint.g),
                b: mul(src.b, tint.b), a: mul(src.a, tint.a))
  if s.a == 0: return dst
  if s.a == 255: return s
  let alpha = s.a.uint32 + 1
  let outA = (alpha * 256 + dst.a.uint32 * (256 - alpha)) shr 8
  result = Color(a: uint8(outA))
  if outA > 0:
    proc mix(sc, dc: uint8): uint8 =
      uint8(((sc.uint32 * alpha * 256 +
              dc.uint32 * dst.a.uint32 * (256 - alpha)) div outA) shr 8)
    result.r = mix(s.r, dst.r)
    result.g = mix(s.g, dst.g)
    result.b = mix(s.b, dst.b)

proc GetPixelColor*(srcPtr: pointer, format: int): Color =
  ## Color from a raw pixel pointer in `format`.
  if srcPtr == nil or bytesPerPixel(format) == 0: return BLANK
  var buf: array[16, uint8]
  copyMem(addr buf[0], srcPtr, bytesPerPixel(format))
  pixToColor(readPixelF(buf, 0, format))

proc GetPixelColor*(src: openArray[uint8], format: int): Color =
  if src.len < bytesPerPixel(format) or bytesPerPixel(format) == 0:
    return BLANK
  pixToColor(readPixelF(src, 0, format))

proc SetPixelColor*(dstPtr: pointer, color: Color, format: int) =
  if dstPtr == nil or bytesPerPixel(format) == 0: return
  var buf: array[16, uint8]
  writePixelF(buf, 0, format, colorToPix(color))
  copyMem(dstPtr, addr buf[0], bytesPerPixel(format))

proc SetPixelColor*(dst: var openArray[uint8], color: Color,
                    format: int) =
  if dst.len < bytesPerPixel(format) or bytesPerPixel(format) == 0:
    return
  writePixelF(dst, 0, format, colorToPix(color))

# ------------------------------------------------------- image basics
proc newImage*(width, height, format: int): Image =
  ## Zero-filled image in `format` (rayndl helper).
  result = Image(width: width, height: height, mipmaps: 1,
                 format: format)
  if width > 0 and height > 0:
    result.data = newSeq[uint8](GetPixelDataSize(width, height, format))

proc baseDataSize*(image: Image): int =
  ## Size in bytes of an image's base-level pixel data
  GetPixelDataSize(image.width, image.height, image.format)

proc IsImageValid*(image: Image): bool =
  image.width > 0 and image.height > 0 and image.format > 0 and
    image.data.len >= baseDataSize(image) and baseDataSize(image) > 0

proc IsImageReady*(image: Image): bool =
  ## Check whether an image is valid and ready to use
  IsImageValid(image)

proc UnloadImage*(image: var Image) =
  image.data.setLen(0)
  image.width = 0
  image.height = 0
  image.mipmaps = 0
  image.format = 0

proc mipLevelSize*(width, height, format, level: int): int =
  ## Byte size of one mipmap level (rayndl helper).
  GetPixelDataSize(max(width shr level, 1), max(height shr level, 1),
                   format)

proc mipLevelOffset*(image: Image, level: int): int =
  ## Byte offset of a mipmap level inside image.data (rayndl helper).
  for l in 0 ..< level:
    result += mipLevelSize(image.width, image.height, image.format, l)

proc getPix(image: Image, x, y: int): PixF {.inline.} =
  let bpp = bytesPerPixel(image.format)
  readPixelF(image.data, (y * image.width + x) * bpp, image.format)

proc setPix(image: var Image, x, y: int, p: PixF) {.inline.} =
  let bpp = bytesPerPixel(image.format)
  writePixelF(image.data, (y * image.width + x) * bpp, image.format, p)

proc GetImageColor*(image: Image, x, y: int): Color =
  if not IsImageValid(image) or isCompressedFormat(image.format) or
     x < 0 or y < 0 or x >= image.width or y >= image.height:
    return BLANK
  pixToColor(getPix(image, x, y))

proc imageToRgba8*(image: Image): seq[uint8] =
  ## Base level converted to RGBA8 bytes (rayndl helper, used by the
  ## GPU upload path). Empty for invalid/compressed images.
  if not IsImageValid(image) or isCompressedFormat(image.format):
    return @[]
  if image.format == FmtRGBA8:
    return image.data[0 ..< baseDataSize(image)]
  result = newSeq[uint8](image.width * image.height * 4)
  for i in 0 ..< image.width * image.height:
    writePixelF(result, i * 4, FmtRGBA8,
                readPixelF(image.data, i * bytesPerPixel(image.format),
                           image.format))

proc rgba8ToImage*(pixels: openArray[uint8], width, height: int): Image =
  ## Create an Image from raw RGBA8 pixels
  result = Image(width: width, height: height, mipmaps: 1,
                 format: FmtRGBA8)
  result.data = @pixels
  result.data.setLen(min(pixels.len, width * height * 4))

proc convertPixels*(pixels: openArray[uint8], width, height, format: int):
    seq[uint8] =
  ## Raw pixels in `format` converted to RGBA8 (rayndl helper for
  ## UpdateTexture). Returns the input copy when already RGBA8.
  if format == FmtRGBA8:
    return @pixels
  if isCompressedFormat(format):
    return @pixels
  let bpp = bytesPerPixel(format)
  result = newSeq[uint8](width * height * 4)
  for i in 0 ..< width * height:
    if (i + 1) * bpp > pixels.len: break
    writePixelF(result, i * 4, FmtRGBA8,
                readPixelF(pixels, i * bpp, format))

proc dropMipmaps(image: var Image) =
  ## Keep only the base level (after an operation that invalidates
  ## the smaller levels).
  if image.mipmaps > 1:
    image.data.setLen(baseDataSize(image))
    image.mipmaps = 1

# ------------------------------------------------------------- loading
proc imageFromStb(data: ptr uint8, w, h: int): Image =
  result = Image(width: w, height: h, mipmaps: 1, format: FmtRGBA8)
  result.data = newSeq[uint8](w * h * 4)
  copyMem(addr result.data[0], data, w * h * 4)

proc imageFromStbFloat(data: ptr cfloat, w, h: int): Image =
  result = Image(width: w, height: h, mipmaps: 1,
    format: PIXELFORMAT_UNCOMPRESSED_R32G32B32A32.ord)
  result.data = newSeq[uint8](w * h * 16)
  copyMem(addr result.data[0], data, w * h * 16)

# ------------------------------------------- compressed containers
# Pre-compressed texture files: .astc (astcenc output, single level)
# and KTX 1 / KTX 2 (mip chain included). The blocks are stored
# as-is in Image.data, levels back to back like every other image,
# and textures.nim uploads them raw when the GPU supports the
# format. rayndl never encodes ASTC at load time: encoding is an
# offline step (astcenc / toktx) and the container file is the
# cache. KTX2 supercompression (BasisLZ / Zstd / Zlib) and cubemap
# / array / 3D containers are rejected with a log message; bake
# ASTC for mobile GPUs, BC7/DXT for desktop, in a plain KTX.
const astcFormatsInOrder = [
  PIXELFORMAT_COMPRESSED_ASTC_4x4_RGBA,
  PIXELFORMAT_COMPRESSED_ASTC_5x4_RGBA,
  PIXELFORMAT_COMPRESSED_ASTC_5x5_RGBA,
  PIXELFORMAT_COMPRESSED_ASTC_6x5_RGBA,
  PIXELFORMAT_COMPRESSED_ASTC_6x6_RGBA,
  PIXELFORMAT_COMPRESSED_ASTC_8x5_RGBA,
  PIXELFORMAT_COMPRESSED_ASTC_8x6_RGBA,
  PIXELFORMAT_COMPRESSED_ASTC_8x8_RGBA,
  PIXELFORMAT_COMPRESSED_ASTC_10x5_RGBA,
  PIXELFORMAT_COMPRESSED_ASTC_10x6_RGBA,
  PIXELFORMAT_COMPRESSED_ASTC_10x8_RGBA,
  PIXELFORMAT_COMPRESSED_ASTC_10x10_RGBA,
  PIXELFORMAT_COMPRESSED_ASTC_12x10_RGBA,
  PIXELFORMAT_COMPRESSED_ASTC_12x12_RGBA]

proc readU32LE(data: openArray[uint8], off: int): uint32 {.inline.} =
  uint32(data[off]) or (uint32(data[off + 1]) shl 8) or
    (uint32(data[off + 2]) shl 16) or (uint32(data[off + 3]) shl 24)
proc readU64LE(data: openArray[uint8], off: int): uint64 {.inline.} =
  uint64(readU32LE(data, off)) or (uint64(readU32LE(data, off + 4)) shl 32)

proc maxMipLevels*(width, height: int): int =
  ## Levels in a full mip chain down to 1x1 (rayndl helper).
  result = 1
  var w = width
  var h = height
  while w > 1 or h > 1:
    w = max(w div 2, 1)
    h = max(h div 2, 1)
    inc result

proc hasAstcMagic(data: openArray[uint8]): bool =
  data.len >= 16 and data[0] == 0x13 and data[1] == 0xAB and
    data[2] == 0xA1 and data[3] == 0x5C

proc ktxVersion(data: openArray[uint8]): int =
  ## 1 or 2 for a KTX identifier, 0 otherwise.
  const ident = [0xAB'u8, 0x4B, 0x54, 0x58, 0x20, 0x31, 0x31, 0xBB,
                 0x0D, 0x0A, 0x1A, 0x0A]
  if data.len < 12: return 0
  for i in 0 ..< 12:
    if i == 5 or i == 6: continue # version digits
    if data[i] != ident[i]: return 0
  if data[5] == '1'.uint8 and data[6] == '1'.uint8: 1
  elif data[5] == '2'.uint8 and data[6] == '0'.uint8: 2
  else: 0

proc parseAstcFile(data: openArray[uint8], source: string): Image =
  ## .astc: 16-byte header (magic, block xyz, dimensions as 24-bit
  ## little-endian), then the blocks of the single level.
  let blockW = data[4].int
  let blockH = data[5].int
  let blockD = data[6].int
  let w = data[7].int or (data[8].int shl 8) or (data[9].int shl 16)
  let h = data[10].int or (data[11].int shl 8) or (data[12].int shl 16)
  let d = data[13].int or (data[14].int shl 8) or (data[15].int shl 16)
  if blockD != 1 or d > 1:
    logMsg("LoadImage: 3D ASTC not supported: " & source)
    return Image()
  let format = astcFormatForBlockSize(blockW, blockH)
  if format == 0 or w <= 0 or h <= 0:
    logMsg("LoadImage: unsupported ASTC block size " & $blockW & "x" &
           $blockH & ": " & source)
    return Image()
  let size = GetPixelDataSize(w, h, format)
  if data.len < 16 + size:
    logMsg("LoadImage: truncated .astc file: " & source)
    return Image()
  result = Image(width: w, height: h, mipmaps: 1, format: format)
  result.data = @data[16 ..< 16 + size]

type ContainerFormat = tuple[format: int, swizzleBGRA, srgb: bool]

proc formatFromGlInternal(glInternal: uint32): ContainerFormat =
  ## KTX1 glInternalFormat -> rayndl format (0 = unsupported).
  case glInternal
  of 0x83F0: (PIXELFORMAT_COMPRESSED_DXT1_RGB, false, false)
  of 0x83F1: (PIXELFORMAT_COMPRESSED_DXT1_RGBA, false, false)
  of 0x83F2: (PIXELFORMAT_COMPRESSED_DXT3_RGBA, false, false)
  of 0x83F3: (PIXELFORMAT_COMPRESSED_DXT5_RGBA, false, false)
  of 0x8D64: (PIXELFORMAT_COMPRESSED_ETC1_RGB, false, false)
  of 0x9274: (PIXELFORMAT_COMPRESSED_ETC2_RGB, false, false)
  of 0x9275: (PIXELFORMAT_COMPRESSED_ETC2_RGB, false, true)
  of 0x9276, 0x9277: # ETC2 punchthrough alpha: alpha is dropped
    (PIXELFORMAT_COMPRESSED_ETC2_RGB, false, glInternal == 0x9277)
  of 0x9278: (PIXELFORMAT_COMPRESSED_ETC2_EAC_RGBA, false, false)
  of 0x9279: (PIXELFORMAT_COMPRESSED_ETC2_EAC_RGBA, false, true)
  of 0x8C00: (PIXELFORMAT_COMPRESSED_PVRT_RGB, false, false)
  of 0x8C02: (PIXELFORMAT_COMPRESSED_PVRT_RGBA, false, false)
  of 0x8E8C: (PIXELFORMAT_COMPRESSED_BC7_RGBA, false, false)
  of 0x8E8D: (PIXELFORMAT_COMPRESSED_BC7_RGBA, false, true)
  of 0x1908, 0x8058: (FmtRGBA8, false, false)       # RGBA / RGBA8
  of 0x8C43: (FmtRGBA8, false, true)                # SRGB8_ALPHA8
  of 0x1907, 0x8051:
    (PIXELFORMAT_UNCOMPRESSED_R8G8B8.ord, false, false)
  of 0x8C41:
    (PIXELFORMAT_UNCOMPRESSED_R8G8B8.ord, false, true) # SRGB8
  of 0x8229, 0x1903:
    (PIXELFORMAT_UNCOMPRESSED_GRAYSCALE.ord, false, false) # R8 / RED
  else:
    if glInternal >= 0x93B0 and glInternal <= 0x93BD:
      (astcFormatsInOrder[glInternal.int - 0x93B0], false, false)
    elif glInternal >= 0x93D0 and glInternal <= 0x93DD:
      (astcFormatsInOrder[glInternal.int - 0x93D0], false, true)
    else:
      (0, false, false)

proc formatFromVkFormat(vkFormat: uint32): ContainerFormat =
  ## KTX2 vkFormat -> rayndl format (0 = unsupported).
  case vkFormat
  of 37: (FmtRGBA8, false, false)                   # R8G8B8A8_UNORM
  of 43: (FmtRGBA8, false, true)                    # ..._SRGB
  of 44: (FmtRGBA8, true, false)                    # B8G8R8A8_UNORM
  of 50: (FmtRGBA8, true, true)                     # ..._SRGB
  of 23:
    (PIXELFORMAT_UNCOMPRESSED_R8G8B8.ord, false, false)
  of 29:
    (PIXELFORMAT_UNCOMPRESSED_R8G8B8.ord, false, true)
  of 9:
    (PIXELFORMAT_UNCOMPRESSED_GRAYSCALE.ord, false, false) # R8_UNORM
  of 131: (PIXELFORMAT_COMPRESSED_DXT1_RGB, false, false)  # BC1
  of 133: (PIXELFORMAT_COMPRESSED_DXT1_RGBA, false, false)
  of 135: (PIXELFORMAT_COMPRESSED_DXT3_RGBA, false, false) # BC2
  of 137: (PIXELFORMAT_COMPRESSED_DXT5_RGBA, false, false) # BC3
  of 145: (PIXELFORMAT_COMPRESSED_BC7_RGBA, false, false)
  of 146: (PIXELFORMAT_COMPRESSED_BC7_RGBA, false, true)
  of 147: (PIXELFORMAT_COMPRESSED_ETC2_RGB, false, false)
  of 148: (PIXELFORMAT_COMPRESSED_ETC2_RGB, false, true)
  of 149: (PIXELFORMAT_COMPRESSED_ETC2_RGB, false, false) # punchthrough
  of 150: (PIXELFORMAT_COMPRESSED_ETC2_RGB, false, true)
  of 151: (PIXELFORMAT_COMPRESSED_ETC2_EAC_RGBA, false, false)
  of 152: (PIXELFORMAT_COMPRESSED_ETC2_EAC_RGBA, false, true)
  else:
    if vkFormat >= 157 and vkFormat <= 170:
      (astcFormatsInOrder[vkFormat.int - 157], false, false)
    elif vkFormat >= 171 and vkFormat <= 184:
      (astcFormatsInOrder[vkFormat.int - 171], false, true)
    else:
      (0, false, false)

proc finishContainerImage(w, h, levels: int, cf: ContainerFormat,
                          source: string,
                          levelData: seq[seq[uint8]]): Image =
  if cf.srgb:
    logMsg("LoadImage: sRGB texture loaded as UNORM (raylib has " &
           "no sRGB pixel format): " & source)
  result = Image(width: w, height: h, mipmaps: levels,
                 format: cf.format)
  for level in levelData:
    var bytes = level
    if cf.swizzleBGRA:
      for i in countup(0, bytes.len - 4, 4):
        swap(bytes[i], bytes[i + 2])
    result.data.add(bytes)

proc parseKtx1(data: openArray[uint8], source: string): Image =
  if data.len < 64:
    logMsg("LoadImage: truncated KTX file: " & source)
    return Image()
  if readU32LE(data, 12) != 0x04030201'u32:
    logMsg("LoadImage: big-endian KTX not supported: " & source)
    return Image()
  let glType = readU32LE(data, 16)
  let cf = formatFromGlInternal(readU32LE(data, 28))
  let w = readU32LE(data, 36).int
  let h = readU32LE(data, 40).int
  let depth = readU32LE(data, 44).int
  let arrayElements = readU32LE(data, 48).int
  let faces = readU32LE(data, 52).int
  var levels = readU32LE(data, 56).int
  let kvBytes = readU32LE(data, 60).int
  if cf.format == 0:
    logMsg("LoadImage: unsupported KTX internal format 0x" &
           toHex(readU32LE(data, 28).int, 4) & ": " & source)
    return Image()
  if w <= 0 or h <= 0 or depth > 0 or arrayElements > 0 or faces != 1:
    logMsg("LoadImage: only plain 2D KTX textures are supported " &
           "(no cubemap/array/3D): " & source)
    return Image()
  if not isCompressedFormat(cf.format) and glType != 0x1401:
    logMsg("LoadImage: only unsigned-byte uncompressed KTX is " &
           "supported: " & source)
    return Image()
  if levels == 0: levels = 1 # 0 = "generate mipmaps", base only
  levels = min(levels, maxMipLevels(w, h))
  var pos = 64 + kvBytes
  var levelData: seq[seq[uint8]]
  for level in 0 ..< levels:
    if pos + 4 > data.len:
      logMsg("LoadImage: truncated KTX mip level: " & source)
      return Image()
    let imageSize = readU32LE(data, pos).int
    pos += 4
    let lw = max(w shr level, 1)
    let lh = max(h shr level, 1)
    let expected = GetPixelDataSize(lw, lh, cf.format)
    if imageSize < expected or pos + imageSize > data.len:
      logMsg("LoadImage: KTX mip level size mismatch: " & source)
      return Image()
    let bpp = bytesPerPixel(cf.format)
    let paddedRow = (lw * bpp + 3) and not 3
    if bpp > 0 and imageSize == paddedRow * lh and
       paddedRow != lw * bpp:
      # Uncompressed rows padded to a multiple of 4 bytes.
      var bytes = newSeq[uint8](expected)
      for y in 0 ..< lh:
        copyMem(addr bytes[y * lw * bpp],
                unsafeAddr data[pos + y * paddedRow], lw * bpp)
      levelData.add(bytes)
    elif imageSize == expected:
      levelData.add(@data[pos ..< pos + expected])
    else:
      logMsg("LoadImage: KTX mip level size mismatch: " & source)
      return Image()
    pos += imageSize + ((4 - (imageSize and 3)) and 3)
  finishContainerImage(w, h, levels, cf, source, levelData)

proc parseKtx2(data: openArray[uint8], source: string): Image =
  if data.len < 80:
    logMsg("LoadImage: truncated KTX2 file: " & source)
    return Image()
  let vkFormat = readU32LE(data, 12)
  let cf = formatFromVkFormat(vkFormat)
  let w = readU32LE(data, 20).int
  let h = readU32LE(data, 24).int
  let depth = readU32LE(data, 28).int
  let layerCount = readU32LE(data, 32).int
  let faceCount = readU32LE(data, 36).int
  var levels = readU32LE(data, 40).int
  let supercompression = readU32LE(data, 44).int
  if supercompression != 0:
    let scheme = case supercompression
      of 1: "BasisLZ"
      of 2: "Zstd"
      of 3: "Zlib"
      else: "unknown"
    logMsg("LoadImage: KTX2 supercompression (" & scheme &
           ") not supported, transcode to plain KTX2/KTX: " & source)
    return Image()
  if cf.format == 0:
    logMsg("LoadImage: unsupported KTX2 vkFormat " & $vkFormat &
           ": " & source)
    return Image()
  if w <= 0 or h <= 0 or depth > 0 or layerCount > 1 or faceCount != 1:
    logMsg("LoadImage: only plain 2D KTX2 textures are supported " &
           "(no cubemap/array/3D): " & source)
    return Image()
  if levels == 0: levels = 1 # 0 = "generate mipmaps", base only
  levels = min(levels, maxMipLevels(w, h))
  if 80 + levels * 24 > data.len:
    logMsg("LoadImage: truncated KTX2 level index: " & source)
    return Image()
  var levelData: seq[seq[uint8]]
  for level in 0 ..< levels:
    let indexOff = 80 + level * 24
    let byteOffset = readU64LE(data, indexOff)
    let byteLength = readU64LE(data, indexOff + 8)
    let lw = max(w shr level, 1)
    let lh = max(h shr level, 1)
    let expected = GetPixelDataSize(lw, lh, cf.format)
    if byteLength < expected.uint64 or
       byteOffset > data.len.uint64 or
       byteLength > data.len.uint64 - byteOffset:
      logMsg("LoadImage: KTX2 mip level size mismatch: " & source)
      return Image()
    let start = byteOffset.int
    levelData.add(@data[start ..< start + expected])
  finishContainerImage(w, h, levels, cf, source, levelData)

proc loadContainerImage(data: openArray[uint8], source: string):
    Image =
  ## .astc / KTX1 / KTX2 by magic bytes; invalid Image when the
  ## data is none of those.
  if hasAstcMagic(data): return parseAstcFile(data, source)
  case ktxVersion(data)
  of 1: parseKtx1(data, source)
  of 2: parseKtx2(data, source)
  else: Image()

proc decodeAstcConstantBlocks*(image: Image): Image =
  ## CPU-decode an ASTC image whose blocks are all LDR void-extent
  ## (constant-color) blocks — the blocks encoders emit for solid
  ## areas — into an RGBA8 image (base level only). Returns an
  ## invalid Image when any block is a general ASTC block: rayndl
  ## has no full ASTC software decoder, so on a GPU without ASTC
  ## support such textures fail with a clear log message instead
  ## (see LoadTextureFromImage). This is the fallback for solid /
  ## flat-color ASTC assets on ASTC-less desktop GPUs.
  let bs = astcBlockSize(image.format)
  if bs.w == 0 or not IsImageValid(image): return Image()
  result = Image(width: image.width, height: image.height,
                 mipmaps: 1, format: FmtRGBA8)
  result.data = newSeq[uint8](image.width * image.height * 4)
  let blocksX = (image.width + bs.w - 1) div bs.w
  let blocksY = (image.height + bs.h - 1) div bs.h
  for by in 0 ..< blocksY:
    for bx in 0 ..< blocksX:
      let off = (by * blocksX + bx) * 16
      if off + 16 > image.data.len: return Image()
      let mode = uint16(image.data[off]) or
                 (uint16(image.data[off + 1]) shl 8)
      # Void-extent: bits 0..8 = 0x1FC, bit 9 = 0 (LDR UNORM16,
      # 1 would be FP16), bits 10..11 = 0b11 reserved.
      if (mode and 0x1FF) != 0x1FC or (mode and 0x200) != 0 or
         (mode and 0xC00) != 0xC00:
        return Image()
      var rgba: array[4, uint8]
      for ch in 0 ..< 4:
        let v = int(image.data[off + 8 + ch * 2]) or
                (int(image.data[off + 9 + ch * 2]) shl 8)
        rgba[ch] = uint8((v * 255 + 32767) div 65535)
      for y in 0 ..< bs.h:
        let py = by * bs.h + y
        if py >= image.height: break
        for x in 0 ..< bs.w:
          let px = bx * bs.w + x
          if px >= image.width: break
          let dst = (py * image.width + px) * 4
          for ch in 0 ..< 4: result.data[dst + ch] = rgba[ch]

proc LoadImage*(fileName: string): Image =
  ## PNG/JPG/BMP/TGA/GIF(first frame)/PSD/PNM/... via stb_image;
  ## .hdr loads as R32G32B32A32 float; .astc/.ktx/.ktx2 load as
  ## pre-compressed blocks (sniffed by magic, any extension) with
  ## their mip chain. Everything else becomes RGBA8.
  try:
    var f = open(fileName, fmRead)
    var head: array[16, uint8]
    let headLen = f.readBuffer(addr head[0], head.len)
    f.close()
    if headLen >= 12 and
       (hasAstcMagic(head) or ktxVersion(head) != 0):
      let raw = readFile(fileName)
      var bytes = newSeq[uint8](raw.len)
      if raw.len > 0:
        copyMem(addr bytes[0], unsafeAddr raw[0], raw.len)
      return loadContainerImage(bytes, fileName)
  except IOError:
    discard # stb_image below reports the failure
  var w, h, comp: cint
  if fileName.toLowerAscii.endsWith(".hdr"):
    let data = stbiLoadf(fileName.cstring, addr w, addr h, addr comp, 4)
    if data == nil:
      logMsg("LoadImage failed: " & fileName)
      return Image()
    result = imageFromStbFloat(data, w.int, h.int)
    stbiImageFree(data)
    return
  let data = stbiLoad(fileName.cstring, addr w, addr h, addr comp, 4)
  if data == nil:
    logMsg("LoadImage failed: " & fileName)
    return Image()
  result = imageFromStb(data, w.int, h.int)
  stbiImageFree(data)

proc LoadImageFromMemory*(fileType: string, fileData: openArray[uint8]):
    Image =
  ## fileType is the extension (".png", "png", ".hdr", ".astc",
  ## ".ktx", ...); decoding itself sniffs the content, as stb_image
  ## does (compressed containers by magic bytes).
  if fileData.len == 0: return Image()
  if hasAstcMagic(fileData) or ktxVersion(fileData) != 0:
    return loadContainerImage(fileData, fileType)
  var w, h, comp: cint
  if fileType.toLowerAscii.contains("hdr"):
    let data = stbiLoadfFromMemory(unsafeAddr fileData[0],
      fileData.len.cint, addr w, addr h, addr comp, 4)
    if data == nil: return Image()
    result = imageFromStbFloat(data, w.int, h.int)
    stbiImageFree(data)
    return
  let data = stbiLoadFromMemory(unsafeAddr fileData[0],
    fileData.len.cint, addr w, addr h, addr comp, 4)
  if data == nil: return Image()
  result = imageFromStb(data, w.int, h.int)
  stbiImageFree(data)

proc LoadImageRaw*(fileName: string, width, height, format,
                   headerSize: int): Image =
  ## Raw pixel data from file, skipping `headerSize` bytes. Works for
  ## every format, compressed included (bytes stored as-is).
  try:
    let raw = readFile(fileName)
    let size = GetPixelDataSize(width, height, format)
    if size <= 0 or raw.len < headerSize + size:
      logMsg("LoadImageRaw: file too small: " & fileName)
      return Image()
    result = Image(width: width, height: height, mipmaps: 1,
                   format: format)
    result.data = newSeq[uint8](size)
    copyMem(addr result.data[0], unsafeAddr raw[headerSize], size)
  except IOError:
    logMsg("LoadImageRaw failed: " & fileName)
    result = Image()

proc LoadImageAnimFromMemory*(fileType: string,
                              fileData: openArray[uint8],
                              frames: var int): Image =
  ## Animated GIF: frames appended vertically in data (frame i at byte
  ## offset i*width*height*4), `frames` receives the frame count.
  ## Non-animated data loads as a single frame.
  frames = 0
  if fileData.len == 0: return Image()
  var delays: ptr cint
  var w, h, z, comp: cint
  let data = stbiLoadGifFromMemory(unsafeAddr fileData[0],
    fileData.len.cint, addr delays, addr w, addr h, addr z, addr comp, 4)
  if data != nil and z > 0:
    frames = z.int
    result = Image(width: w.int, height: h.int, mipmaps: 1,
                   format: FmtRGBA8)
    result.data = newSeq[uint8](w.int * h.int * 4 * z.int)
    copyMem(addr result.data[0], data, result.data.len)
    stbiImageFree(data)
    if delays != nil: stbiImageFree(delays)
    return
  result = LoadImageFromMemory(fileType, fileData)
  if IsImageValid(result): frames = 1

proc LoadImageAnim*(fileName: string, frames: var int): Image =
  frames = 0
  try:
    let raw = readFile(fileName)
    var bytes = newSeq[uint8](raw.len)
    if raw.len > 0:
      copyMem(addr bytes[0], unsafeAddr raw[0], raw.len)
    result = LoadImageAnimFromMemory(
      "." & fileName.splitFile.ext.strip(chars = {'.'}), bytes, frames)
  except IOError:
    logMsg("LoadImageAnim failed: " & fileName)
    result = Image()

proc downloadTexPixels(tex: pointer, w, h, bpp: int): seq[uint8] =
  ## Synchronous GPU texture download with an explicit bytes-per-pixel
  ## (backend.downloadPixels assumes RGBA8).
  if tex == nil or not ready: return @[]
  let size = (w * h * bpp).uint32
  var tbInfo = GPUTransferBufferCreateInfo(
    usage: GPU_TRANSFERBUFFERUSAGE_DOWNLOAD, size: size)
  let tb = createGPUTransferBuffer(device, addr tbInfo)
  let c = acquireGPUCommandBuffer(device)
  let copy = beginGPUCopyPass(c)
  var src = GPUTextureRegion(texture: cast[ptr GPUTexture](tex),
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
  result = newSeq[uint8](size.int)
  copyMem(addr result[0], mapped, size.int)
  unmapGPUTransferBuffer(device, tb)
  releaseGPUTransferBuffer(device, tb)

proc LoadImageFromTexture*(texture: Texture2D): Image =
  ## Downloads the texture's base level. Textures created by rayndl
  ## hold RGBA8 internally (grayscale font atlases hold R8), so the
  ## result is RGBA8 — or grayscale for a grayscale texture.
  let texture = resolveTexture(texture)
  if texture.internalTex == nil or not ready:
    logMsg("LoadImageFromTexture: texture not ready")
    return Image()
  if isCompressedFormat(texture.format):
    logMsg("LoadImageFromTexture: compressed texture download " &
           "not supported")
    return Image()
  if texture.format == PIXELFORMAT_UNCOMPRESSED_GRAYSCALE.ord:
    let pixels = downloadTexPixels(texture.internalTex, texture.width,
                                   texture.height, 1)
    if pixels.len == 0: return Image()
    return Image(data: pixels, width: texture.width,
                 height: texture.height, mipmaps: 1,
                 format: PIXELFORMAT_UNCOMPRESSED_GRAYSCALE.ord)
  let pixels = downloadTexPixels(texture.internalTex, texture.width,
                                 texture.height, 4)
  if pixels.len == 0: return Image()
  Image(data: pixels, width: texture.width, height: texture.height,
        mipmaps: 1, format: FmtRGBA8)

# LoadImageFromScreen already exists in window.nim (it needs the
# frame/screenshot machinery); it is not duplicated here.

# ------------------------------------------------------------ exporting
proc collectWrite(context: pointer, data: pointer, size: cint) {.cdecl.} =
  if size <= 0: return
  let buf = cast[ptr seq[uint8]](context)
  let old = buf[].len
  buf[].setLen(old + size.int)
  copyMem(addr buf[][old], data, size.int)

proc glInternalForFormat(format: int): uint32 =
  ## Inverse of formatFromGlInternal for the formats ExportImage
  ## can write as KTX1; 0 when there is no mapping.
  case format
  of PIXELFORMAT_COMPRESSED_DXT1_RGB: 0x83F0
  of PIXELFORMAT_COMPRESSED_DXT1_RGBA: 0x83F1
  of PIXELFORMAT_COMPRESSED_DXT3_RGBA: 0x83F2
  of PIXELFORMAT_COMPRESSED_DXT5_RGBA: 0x83F3
  of PIXELFORMAT_COMPRESSED_ETC1_RGB: 0x8D64
  of PIXELFORMAT_COMPRESSED_ETC2_RGB: 0x9274
  of PIXELFORMAT_COMPRESSED_ETC2_EAC_RGBA: 0x9278
  of PIXELFORMAT_COMPRESSED_PVRT_RGB: 0x8C00
  of PIXELFORMAT_COMPRESSED_PVRT_RGBA: 0x8C02
  of PIXELFORMAT_COMPRESSED_BC7_RGBA: 0x8E8C
  of FmtRGBA8: 0x8058
  of PIXELFORMAT_UNCOMPRESSED_R8G8B8.ord: 0x8051
  of PIXELFORMAT_UNCOMPRESSED_GRAYSCALE.ord: 0x8229
  else:
    for i, f in astcFormatsInOrder:
      if f == format: return uint32(0x93B0 + i)
    0

proc exportAstcToMemory(image: Image): seq[uint8] =
  ## .astc container: header + base-level blocks. The format has
  ## no mip chain; extra levels are dropped with a log message
  ## (use .ktx to keep them).
  let bs = astcBlockSize(image.format)
  if bs.w == 0:
    logMsg("ExportImage: .astc needs an ASTC image, format is " &
           $image.format)
    return @[]
  if image.mipmaps > 1:
    logMsg("ExportImage: .astc stores one level, dropping " &
           $(image.mipmaps - 1) & " mip levels (use .ktx)")
  result = @[0x13'u8, 0xAB, 0xA1, 0x5C, bs.w.uint8, bs.h.uint8, 1]
  for dim in [image.width, image.height, 1]:
    result.add(uint8(dim and 0xFF))
    result.add(uint8((dim shr 8) and 0xFF))
    result.add(uint8((dim shr 16) and 0xFF))
  result.add(image.data[0 ..< baseDataSize(image)])

proc exportKtxToMemory(image: Image): seq[uint8] =
  ## KTX1 container with the full mip chain, for compressed
  ## formats and RGBA8/RGB/grayscale. This is the on-disk cache
  ## form of a pre-compressed texture: LoadImage reads it back
  ## and LoadTextureFromImage uploads the blocks raw.
  let glInternal = glInternalForFormat(image.format)
  if glInternal == 0:
    logMsg("ExportImage: no KTX mapping for format " & $image.format)
    return @[]
  let levels = clamp(image.mipmaps, 1, maxMipLevels(image.width,
                                                     image.height))
  let compressed = isCompressedFormat(image.format)
  proc addU32(buf: var seq[uint8], v: uint32) =
    for i in 0 ..< 4: buf.add(uint8((v shr (8 * i)) and 0xFF))
  result = @[0xAB'u8, 0x4B, 0x54, 0x58, 0x20, 0x31, 0x31, 0xBB,
             0x0D, 0x0A, 0x1A, 0x0A]
  result.addU32(0x04030201)          # endianness
  result.addU32(if compressed: 0 else: 0x1401) # glType
  result.addU32(1)                   # glTypeSize
  result.addU32(if compressed: 0
                elif image.format == FmtRGBA8: 0x1908
                elif image.format ==
                     PIXELFORMAT_UNCOMPRESSED_GRAYSCALE.ord: 0x1903
                else: 0x1907)        # glFormat
  result.addU32(glInternal)
  result.addU32(if image.format ==
                   PIXELFORMAT_UNCOMPRESSED_GRAYSCALE.ord: 0x1903
                elif image.format ==
                     PIXELFORMAT_UNCOMPRESSED_R8G8B8.ord: 0x1907
                else: 0x1908)        # glBaseInternalFormat
  result.addU32(image.width.uint32)
  result.addU32(image.height.uint32)
  result.addU32(0)                   # pixelDepth
  result.addU32(0)                   # arrayElements
  result.addU32(1)                   # faces
  result.addU32(levels.uint32)
  result.addU32(0)                   # key/value bytes
  for level in 0 ..< levels:
    let size = mipLevelSize(image.width, image.height,
                            image.format, level)
    let off = mipLevelOffset(image, level)
    if off + size > image.data.len:
      logMsg("ExportImage: image data shorter than its mip chain")
      return @[]
    result.addU32(size.uint32)
    result.add(image.data[off ..< off + size])
    for i in 0 ..< ((4 - (size and 3)) and 3): result.add(0)

proc ExportImageToMemory*(image: Image, fileType: string): seq[uint8] =
  ## Encodes to ".png"/".bmp"/".tga"/".jpg"/".hdr" in memory, or
  ## writes the pre-compressed blocks as ".astc" (ASTC images, base
  ## level) / ".ktx" (KTX1 with mip chain). Compressed images
  ## cannot be encoded to the stb formats (no CPU decoder).
  ## (raylib returns a malloc'd buffer + size; rayndl returns a seq.)
  if not IsImageValid(image):
    return @[]
  let ext = fileType.toLowerAscii.strip(chars = {'.'})
  if ext == "astc": return exportAstcToMemory(image)
  if ext == "ktx": return exportKtxToMemory(image)
  if isCompressedFormat(image.format):
    logMsg("ExportImageToMemory: compressed image, use .astc/.ktx")
    return @[]
  if ext == "hdr":
    # float RGBA data, whatever the source format
    var floats = newSeq[float32](image.width * image.height * 4)
    for i in 0 ..< image.width * image.height:
      let p = getPix(image, i mod image.width, i div image.width)
      for ch in 0 ..< 4: floats[i * 4 + ch] = p[ch]
    discard stbiWriteHdrToFunc(collectWrite, addr result,
      image.width.cint, image.height.cint, 4, addr floats[0])
    return
  let rgba = imageToRgba8(image)
  let stride = (image.width * 4).cint
  let ok = case ext
    of "png": stbiWritePngToFunc(collectWrite, addr result,
                image.width.cint, image.height.cint, 4,
                unsafeAddr rgba[0], stride)
    of "bmp": stbiWriteBmpToFunc(collectWrite, addr result,
                image.width.cint, image.height.cint, 4,
                unsafeAddr rgba[0])
    of "tga": stbiWriteTgaToFunc(collectWrite, addr result,
                image.width.cint, image.height.cint, 4,
                unsafeAddr rgba[0])
    of "jpg", "jpeg": stbiWriteJpgToFunc(collectWrite, addr result,
                image.width.cint, image.height.cint, 4,
                unsafeAddr rgba[0], 90)
    else: 0
  if ok == 0:
    logMsg("ExportImageToMemory: unsupported type " & fileType)
    result.setLen(0)

proc ExportImage*(image: Image, fileName: string): bool =
  ## Extension decides the format: .png .bmp .tga .jpg .hdr, plus
  ## .astc/.ktx for pre-compressed blocks (see ExportImageToMemory)
  let ext = fileName.splitFile.ext
  let bytes = ExportImageToMemory(image, ext)
  if bytes.len == 0: return false
  try:
    var f = open(fileName, fmWrite)
    discard f.writeBuffer(unsafeAddr bytes[0], bytes.len)
    f.close()
    true
  except IOError:
    logMsg("ExportImage failed: " & fileName)
    false

proc ExportImageAsCode*(image: Image, fileName: string): bool =
  ## C header with the raw pixel bytes (raylib format).
  if not IsImageValid(image): return false
  let dataSize = baseDataSize(image)
  var varName = fileName.splitFile.name.toUpperAscii
  for i in 0 ..< varName.len:
    if varName[i] notin {'A'..'Z', '0'..'9', '_'}: varName[i] = '_'
  var txt = "////////////////////////////////////////////////////////////////////////////////////////\n" &
    "// ImageAsCode exporter v1.0 - Image pixel data exported as an array of bytes         //\n" &
    "// more info and bugs-report:  github.com/raysan5/raylib                              //\n" &
    "////////////////////////////////////////////////////////////////////////////////////////\n\n"
  txt &= "// Image data information\n"
  txt &= "#define " & varName & "_WIDTH    " & $image.width & "\n"
  txt &= "#define " & varName & "_HEIGHT   " & $image.height & "\n"
  txt &= "#define " & varName & "_FORMAT   " & $image.format &
         "          // raylib internal pixel format\n\n"
  txt &= "static unsigned char " & varName & "_DATA[" & $dataSize &
         "] = { "
  for i in 0 ..< dataSize:
    if i > 0:
      txt &= (if i mod 20 == 0: ",\n" else: ", ")
    txt &= "0x" & toHex(image.data[i].int, 2).toLowerAscii
  txt &= " };\n"
  try:
    writeFile(fileName, txt)
    true
  except IOError:
    logMsg("ExportImageAsCode failed: " & fileName)
    false

# ----------------------------------------------------------- generation
proc blendPix(a, b: PixF, t: float32): PixF =
  for i in 0 ..< 4:
    result[i] = a[i] + (b[i] - a[i]) * t

proc GenImageColor*(width, height: int, color: Color): Image =
  result = newImage(width, height, FmtRGBA8)
  let p = colorToPix(color)
  for i in 0 ..< width * height:
    writePixelF(result.data, i * 4, FmtRGBA8, p)

proc GenImageGradientLinear*(width, height, direction: int,
                             start, `end`: Color): Image =
  ## direction in degrees [0..360], 0 = vertical gradient
  ## (start at top), 90 = horizontal (start at left). raylib formula.
  result = newImage(width, height, FmtRGBA8)
  let radian = (90 - direction).float32 / 180 * PI.float32
  let cosDir = cos(radian)
  let sinDir = sin(radian)
  let startingPos = 0.5'f32 - cosDir * width.float32 / 2 -
                    sinDir * height.float32 / 2
  let maxPos = if (sinDir < 0) == (cosDir < 0): abs(startingPos)
               else: abs(startingPos + width.float32 * cosDir)
  let ps = colorToPix(start)
  let pe = colorToPix(`end`)
  for y in 0 ..< height:
    for x in 0 ..< width:
      var factor = (startingPos + x.float32 * cosDir +
                    y.float32 * sinDir) / max(maxPos, 1e-6'f32)
      factor = clamp(factor, -1.0'f32, 1.0'f32) / 2 + 0.5'f32
      setPix(result, x, y, blendPix(ps, pe, factor))

proc GenImageGradientRadial*(width, height: int, density: float32,
                             inner, outer: Color): Image =
  result = newImage(width, height, FmtRGBA8)
  let radius = min(width, height).float32 / 2
  let cx = width.float32 / 2
  let cy = height.float32 / 2
  let pi = colorToPix(inner)
  let po = colorToPix(outer)
  for y in 0 ..< height:
    for x in 0 ..< width:
      let dist = hypot(x.float32 - cx, y.float32 - cy)
      var factor = (dist - radius * density) /
                   max(radius * (1 - density), 1e-6'f32)
      factor = clamp01(factor)
      setPix(result, x, y, blendPix(pi, po, factor))

proc GenImageGradientSquare*(width, height: int, density: float32,
                             inner, outer: Color): Image =
  result = newImage(width, height, FmtRGBA8)
  let cx = width.float32 / 2
  let cy = height.float32 / 2
  let pi = colorToPix(inner)
  let po = colorToPix(outer)
  for y in 0 ..< height:
    for x in 0 ..< width:
      let nd = max(abs(x.float32 - cx) / max(cx, 1e-6'f32),
                   abs(y.float32 - cy) / max(cy, 1e-6'f32))
      let factor = clamp01((nd - density) /
                           max(1 - density, 1e-6'f32))
      setPix(result, x, y, blendPix(pi, po, factor))

proc GenImageChecked*(width, height, checksX, checksY: int,
                      col1, col2: Color): Image =
  result = newImage(width, height, FmtRGBA8)
  let p1 = colorToPix(col1)
  let p2 = colorToPix(col2)
  for y in 0 ..< height:
    for x in 0 ..< width:
      let cx = x * max(checksX, 1) div max(width, 1)
      let cy = y * max(checksY, 1) div max(height, 1)
      setPix(result, x, y, if (cx + cy) mod 2 == 0: p1 else: p2)

var rngReady = false
proc ensureRng() =
  if not rngReady:
    randomize()
    rngReady = true

proc GenImageWhiteNoise*(width, height: int, factor: float32): Image =
  ## Each pixel is white with probability `factor`, else black.
  ensureRng()
  result = newImage(width, height, FmtRGBA8)
  for i in 0 ..< width * height:
    let v = if rand(99) < int(factor * 100): 255'u8 else: 0'u8
    result.data[i * 4] = v
    result.data[i * 4 + 1] = v
    result.data[i * 4 + 2] = v
    result.data[i * 4 + 3] = 255

# Gradient (Perlin) noise, deterministic hash-based; fbm with the
# same lacunarity/gain/octaves raylib passes to stb_perlin_fbm_noise3.
proc hashGrad(ix, iy, iz: int): array[3, float32] =
  var h = uint32(ix * 374761393 + iy * 668265263 + iz * 2147483647)
  h = (h xor (h shr 13)) * 1274126177'u32
  h = h xor (h shr 16)
  # 12 edge gradients of a cube, as in classic Perlin noise
  const grads: array[12, array[3, float32]] = [
    [1.0'f32, 1, 0], [-1.0'f32, 1, 0], [1.0'f32, -1, 0],
    [-1.0'f32, -1, 0], [1.0'f32, 0, 1], [-1.0'f32, 0, 1],
    [1.0'f32, 0, -1], [-1.0'f32, 0, -1], [0.0'f32, 1, 1],
    [0.0'f32, -1, 1], [0.0'f32, 1, -1], [0.0'f32, -1, -1]]
  grads[int(h mod 12)]

proc perlin3(x, y, z: float32): float32 =
  let xi = floor(x).int
  let yi = floor(y).int
  let zi = floor(z).int
  let xf = x - xi.float32
  let yf = y - yi.float32
  let zf = z - zi.float32
  proc fade(t: float32): float32 = t * t * t * (t * (t * 6 - 15) + 10)
  let u = fade(xf)
  let v = fade(yf)
  let w = fade(zf)
  proc corner(dx, dy, dz: int): float32 =
    let g = hashGrad(xi + dx, yi + dy, zi + dz)
    g[0] * (xf - dx.float32) + g[1] * (yf - dy.float32) +
      g[2] * (zf - dz.float32)
  proc lerp(a, b, t: float32): float32 = a + (b - a) * t
  let x00 = lerp(corner(0, 0, 0), corner(1, 0, 0), u)
  let x10 = lerp(corner(0, 1, 0), corner(1, 1, 0), u)
  let x01 = lerp(corner(0, 0, 1), corner(1, 0, 1), u)
  let x11 = lerp(corner(0, 1, 1), corner(1, 1, 1), u)
  lerp(lerp(x00, x10, v), lerp(x01, x11, v), w)

proc GenImagePerlinNoise*(width, height, offsetX, offsetY: int,
                          scale: float32): Image =
  result = newImage(width, height, FmtRGBA8)
  let aspect = width.float32 / max(height, 1).float32
  for y in 0 ..< height:
    for x in 0 ..< width:
      var nx = (x + offsetX).float32 * (scale / max(width, 1).float32)
      var ny = (y + offsetY).float32 * (scale / max(height, 1).float32)
      if width > height: nx *= aspect
      else: ny /= aspect
      var p = 0.0'f32
      var amp = 1.0'f32
      var freq = 1.0'f32
      var norm = 0.0'f32
      for octave in 0 ..< 6:
        p += amp * perlin3(nx * freq, ny * freq, freq)
        norm += amp
        amp *= 0.5'f32
        freq *= 2.0'f32
      p = clamp(p / norm * 1.4142'f32, -1.0'f32, 1.0'f32)
      let intensity = toByte((p + 1) / 2)
      let i = (y * width + x) * 4
      result.data[i] = intensity
      result.data[i + 1] = intensity
      result.data[i + 2] = intensity
      result.data[i + 3] = 255

proc GenImageCellular*(width, height, tileSize: int): Image =
  ## Voronoi-ish cells: intensity grows with distance to the nearest
  ## seed (one random seed per tileSize x tileSize tile).
  ensureRng()
  result = newImage(width, height, FmtRGBA8)
  let tile = max(tileSize, 1)
  let seedsX = max(width div tile, 1)
  let seedsY = max(height div tile, 1)
  var seeds = newSeq[tuple[x, y: int]](seedsX * seedsY)
  for i in 0 ..< seeds.len:
    seeds[i] = ((i mod seedsX) * tile + rand(tile - 1),
                (i div seedsX) * tile + rand(tile - 1))
  for y in 0 ..< height:
    for x in 0 ..< width:
      let tileX = min(x div tile, seedsX - 1)
      let tileY = min(y div tile, seedsY - 1)
      var minDist = 1e9'f32
      for j in -1 .. 1:
        for i in -1 .. 1:
          let sx = tileX + i
          let sy = tileY + j
          if sx < 0 or sy < 0 or sx >= seedsX or sy >= seedsY: continue
          let s = seeds[sy * seedsX + sx]
          minDist = min(minDist,
            hypot((x - s.x).float32, (y - s.y).float32))
      let intensity = uint8(min(minDist * 256 / tile.float32, 255))
      let idx = (y * width + x) * 4
      result.data[idx] = intensity
      result.data[idx + 1] = intensity
      result.data[idx + 2] = intensity
      result.data[idx + 3] = 255

proc GenImageText*(width, height: int, text: string): Image =
  ## Grayscale image whose bytes are the text itself (raylib quirk:
  ## useful to smuggle text through an image/texture).
  result = newImage(width, height,
                    PIXELFORMAT_UNCOMPRESSED_GRAYSCALE.ord)
  let n = min(text.len, result.data.len)
  if n > 0:
    copyMem(addr result.data[0], unsafeAddr text[0], n)

# --------------------------------------------------------- manipulation
proc ImageCopy*(image: Image): Image =
  result = image
  result.data = image.data # seq assignment copies

proc ImageFromImage*(image: Image, rec: Rectangle): Image =
  ## Crop copy; the rectangle is clamped to the image.
  if not IsImageValid(image) or isCompressedFormat(image.format):
    return Image()
  let x0 = clamp(rec.x.int, 0, image.width)
  let y0 = clamp(rec.y.int, 0, image.height)
  let x1 = clamp((rec.x + rec.width).int, x0, image.width)
  let y1 = clamp((rec.y + rec.height).int, y0, image.height)
  result = newImage(max(x1 - x0, 0), max(y1 - y0, 0), image.format)
  let bpp = bytesPerPixel(image.format)
  for y in 0 ..< result.height:
    copyMem(addr result.data[y * result.width * bpp],
            unsafeAddr image.data[((y0 + y) * image.width + x0) * bpp],
            result.width * bpp)

proc ImageFromChannel*(image: Image, selectedChannel: int): Image =
  ## Grayscale image from one channel (0=R, 1=G, 2=B, 3=A).
  if not IsImageValid(image) or isCompressedFormat(image.format):
    return Image()
  let ch = clamp(selectedChannel, 0, 3)
  result = newImage(image.width, image.height,
                    PIXELFORMAT_UNCOMPRESSED_GRAYSCALE.ord)
  for y in 0 ..< image.height:
    for x in 0 ..< image.width:
      result.data[y * image.width + x] = toByte(getPix(image, x, y)[ch])

proc ImageFormat*(image: var Image, newFormat: int) =
  ## Convert between uncompressed formats (float intermediate, so
  ## float/half precision survives). Compressed in/out is not
  ## supported, as in raylib. Mipmaps are dropped.
  if not IsImageValid(image) or newFormat == 0 or
     newFormat == image.format:
    return
  if isCompressedFormat(image.format) or isCompressedFormat(newFormat):
    logMsg("ImageFormat: compressed format conversion not supported")
    return
  var converted = newImage(image.width, image.height, newFormat)
  let srcBpp = bytesPerPixel(image.format)
  let dstBpp = bytesPerPixel(newFormat)
  for i in 0 ..< image.width * image.height:
    writePixelF(converted.data, i * dstBpp, newFormat,
                readPixelF(image.data, i * srcBpp, image.format))
  image = converted

proc ImageToPOT*(image: var Image, fill: Color) =
  ## Grow to the next power-of-two size, padding right/bottom.
  if not IsImageValid(image) or isCompressedFormat(image.format):
    return
  proc nextPot(v: int): int =
    result = 1
    while result < v: result *= 2
  let nw = nextPot(image.width)
  let nh = nextPot(image.height)
  if nw == image.width and nh == image.height: return
  var padded = newImage(nw, nh, image.format)
  let p = colorToPix(fill)
  for i in 0 ..< nw * nh:
    writePixelF(padded.data, i * bytesPerPixel(image.format),
                image.format, p)
  let bpp = bytesPerPixel(image.format)
  for y in 0 ..< image.height:
    copyMem(addr padded.data[y * nw * bpp],
            unsafeAddr image.data[y * image.width * bpp],
            image.width * bpp)
  image = padded

proc ImageCrop*(image: var Image, crop: Rectangle) =
  if not IsImageValid(image): return
  let cropped = ImageFromImage(image, crop)
  if IsImageValid(cropped): image = cropped

proc GetImageAlphaBorder*(image: Image, threshold: float32): Rectangle =
  ## Bounding rectangle of pixels with alpha > threshold.
  if not IsImageValid(image) or isCompressedFormat(image.format):
    return rect(0, 0, 0, 0)
  var minX = image.width
  var minY = image.height
  var maxX = -1
  var maxY = -1
  for y in 0 ..< image.height:
    for x in 0 ..< image.width:
      if getPix(image, x, y)[3] > threshold:
        minX = min(minX, x); maxX = max(maxX, x)
        minY = min(minY, y); maxY = max(maxY, y)
  if maxX < 0: return rect(0, 0, 0, 0)
  rect(minX.float32, minY.float32, (maxX - minX + 1).float32,
       (maxY - minY + 1).float32)

proc ImageAlphaCrop*(image: var Image, threshold: float32) =
  if not IsImageValid(image): return
  let border = GetImageAlphaBorder(image, threshold)
  if border.width > 0 and border.height > 0:
    ImageCrop(image, border)

proc ImageAlphaClear*(image: var Image, color: Color,
                      threshold: float32) =
  ## Pixels with alpha <= threshold become `color`.
  if not IsImageValid(image) or isCompressedFormat(image.format):
    return
  let p = colorToPix(color)
  for y in 0 ..< image.height:
    for x in 0 ..< image.width:
      if getPix(image, x, y)[3] <= threshold:
        setPix(image, x, y, p)

proc ImageAlphaMask*(image: var Image, alphaMask: Image) =
  ## image alpha *= mask luminance (mask resized by nearest sampling
  ## when sizes differ; raylib requires equal sizes).
  if not IsImageValid(image) or not IsImageValid(alphaMask) or
     isCompressedFormat(image.format) or
     isCompressedFormat(alphaMask.format):
    return
  for y in 0 ..< image.height:
    for x in 0 ..< image.width:
      let mx = x * alphaMask.width div image.width
      let my = y * alphaMask.height div image.height
      var p = getPix(image, x, y)
      p[3] *= luminance(getPix(alphaMask, mx, my))
      setPix(image, x, y, p)

proc ImageAlphaPremultiply*(image: var Image) =
  if not IsImageValid(image) or isCompressedFormat(image.format):
    return
  for y in 0 ..< image.height:
    for x in 0 ..< image.width:
      var p = getPix(image, x, y)
      p[0] *= p[3]; p[1] *= p[3]; p[2] *= p[3]
      setPix(image, x, y, p)

proc convolve(image: var Image, kernel: openArray[float32],
              kernelSize: int, normalizeKernel: bool) =
  ## Square convolution over the base level, edge-clamped sampling.
  ## Alpha is convolved too (raylib ImageKernelConvolution does).
  if not IsImageValid(image) or isCompressedFormat(image.format) or
     kernelSize <= 0 or kernel.len < kernelSize * kernelSize:
    return
  var sum = 0.0'f32
  for k in kernel: sum += k
  let divisor = if normalizeKernel and abs(sum) > 1e-6: sum else: 1.0'f32
  let src = ImageCopy(image)
  let half = kernelSize div 2
  for y in 0 ..< image.height:
    for x in 0 ..< image.width:
      var acc: PixF
      for ky in 0 ..< kernelSize:
        for kx in 0 ..< kernelSize:
          let sx = clamp(x + kx - half, 0, image.width - 1)
          let sy = clamp(y + ky - half, 0, image.height - 1)
          let p = getPix(src, sx, sy)
          let k = kernel[ky * kernelSize + kx] / divisor
          for ch in 0 ..< 4: acc[ch] += p[ch] * k
      setPix(image, x, y, acc)
  dropMipmaps(image)

proc ImageKernelConvolution*(image: var Image,
                             kernel: openArray[float32],
                             kernelSize: int) =
  convolve(image, kernel, kernelSize, false)

proc ImageBlurGaussian*(image: var Image, blurSize: int) =
  ## Separable Gaussian blur; blurSize is the kernel radius in pixels
  ## (raylib approximates with box blurs of the same extent).
  if blurSize <= 0 or not IsImageValid(image) or
     isCompressedFormat(image.format):
    return
  let sigma = max(blurSize.float32 / 2, 0.5'f32)
  var kernel = newSeq[float32](blurSize * 2 + 1)
  var sum = 0.0'f32
  for i in -blurSize .. blurSize:
    let v = exp(-(i.float32 * i.float32) / (2 * sigma * sigma))
    kernel[i + blurSize] = v
    sum += v
  for i in 0 ..< kernel.len: kernel[i] /= sum
  # horizontal pass
  var src = ImageCopy(image)
  for y in 0 ..< image.height:
    for x in 0 ..< image.width:
      var acc: PixF
      for k in -blurSize .. blurSize:
        let sx = clamp(x + k, 0, image.width - 1)
        let p = getPix(src, sx, y)
        let w = kernel[k + blurSize]
        for ch in 0 ..< 4: acc[ch] += p[ch] * w
      setPix(image, x, y, acc)
  # vertical pass
  src = ImageCopy(image)
  for y in 0 ..< image.height:
    for x in 0 ..< image.width:
      var acc: PixF
      for k in -blurSize .. blurSize:
        let sy = clamp(y + k, 0, image.height - 1)
        let p = getPix(src, x, sy)
        let w = kernel[k + blurSize]
        for ch in 0 ..< 4: acc[ch] += p[ch] * w
      setPix(image, x, y, acc)
  dropMipmaps(image)

proc sampleBilinear(image: Image, fx, fy: float32): PixF =
  let x0 = clamp(floor(fx).int, 0, image.width - 1)
  let y0 = clamp(floor(fy).int, 0, image.height - 1)
  let x1 = min(x0 + 1, image.width - 1)
  let y1 = min(y0 + 1, image.height - 1)
  let tx = clamp01(fx - x0.float32)
  let ty = clamp01(fy - y0.float32)
  let top = blendPix(getPix(image, x0, y0), getPix(image, x1, y0), tx)
  let bot = blendPix(getPix(image, x0, y1), getPix(image, x1, y1), tx)
  blendPix(top, bot, ty)

proc cubicWeight(t: float32): float32 =
  ## Catmull-Rom spline kernel.
  let at = abs(t)
  if at < 1: 1.5'f32 * at * at * at - 2.5'f32 * at * at + 1
  elif at < 2: -0.5'f32 * at * at * at + 2.5'f32 * at * at -
               4 * at + 2
  else: 0

proc ImageResize*(image: var Image, newWidth, newHeight: int) =
  ## Bicubic (Catmull-Rom) resize, as raylib.
  if not IsImageValid(image) or isCompressedFormat(image.format) or
     newWidth <= 0 or newHeight <= 0:
    return
  if newWidth == image.width and newHeight == image.height: return
  var resized = newImage(newWidth, newHeight, image.format)
  let scaleX = image.width.float32 / newWidth.float32
  let scaleY = image.height.float32 / newHeight.float32
  for y in 0 ..< newHeight:
    for x in 0 ..< newWidth:
      let fx = (x.float32 + 0.5'f32) * scaleX - 0.5'f32
      let fy = (y.float32 + 0.5'f32) * scaleY - 0.5'f32
      let x0 = floor(fx).int
      let y0 = floor(fy).int
      var acc: PixF
      var wsum = 0.0'f32
      for j in -1 .. 2:
        for i in -1 .. 2:
          let sx = clamp(x0 + i, 0, image.width - 1)
          let sy = clamp(y0 + j, 0, image.height - 1)
          let w = cubicWeight(fx - (x0 + i).float32) *
                  cubicWeight(fy - (y0 + j).float32)
          let p = getPix(image, sx, sy)
          for ch in 0 ..< 4: acc[ch] += p[ch] * w
          wsum += w
      if abs(wsum) > 1e-6:
        for ch in 0 ..< 4: acc[ch] /= wsum
      setPix(resized, x, y, acc)
  image = resized

proc ImageResizeNN*(image: var Image, newWidth, newHeight: int) =
  if not IsImageValid(image) or isCompressedFormat(image.format) or
     newWidth <= 0 or newHeight <= 0:
    return
  var resized = newImage(newWidth, newHeight, image.format)
  let bpp = bytesPerPixel(image.format)
  for y in 0 ..< newHeight:
    let sy = y * image.height div newHeight
    for x in 0 ..< newWidth:
      let sx = x * image.width div newWidth
      copyMem(addr resized.data[(y * newWidth + x) * bpp],
              unsafeAddr image.data[(sy * image.width + sx) * bpp], bpp)
  image = resized

proc ImageResizeCanvas*(image: var Image, newWidth, newHeight,
                        offsetX, offsetY: int, fill: Color) =
  ## New canvas filled with `fill`, old image blitted at the offset
  ## (negative offsets crop).
  if not IsImageValid(image) or isCompressedFormat(image.format) or
     newWidth <= 0 or newHeight <= 0:
    return
  var canvas = newImage(newWidth, newHeight, image.format)
  let p = colorToPix(fill)
  let bpp = bytesPerPixel(image.format)
  for i in 0 ..< newWidth * newHeight:
    writePixelF(canvas.data, i * bpp, image.format, p)
  for y in 0 ..< image.height:
    let dy = y + offsetY
    if dy < 0 or dy >= newHeight: continue
    for x in 0 ..< image.width:
      let dx = x + offsetX
      if dx < 0 or dx >= newWidth: continue
      copyMem(addr canvas.data[(dy * newWidth + dx) * bpp],
              unsafeAddr image.data[(y * image.width + x) * bpp], bpp)
  image = canvas

proc ImageMipmaps*(image: var Image) =
  ## Appends all mipmap levels (box-filtered 2x2) after the base
  ## level and sets image.mipmaps. No-op if already mipmapped.
  if not IsImageValid(image) or isCompressedFormat(image.format) or
     image.mipmaps > 1:
    return
  var levels = 1
  var w = image.width
  var h = image.height
  while w > 1 or h > 1:
    w = max(w div 2, 1)
    h = max(h div 2, 1)
    inc levels
  if levels == 1: return
  var data = image.data[0 ..< baseDataSize(image)]
  var prevW = image.width
  var prevH = image.height
  var prevOff = 0
  let bpp = bytesPerPixel(image.format)
  for level in 1 ..< levels:
    let lw = max(prevW div 2, 1)
    let lh = max(prevH div 2, 1)
    let off = data.len
    data.setLen(off + lw * lh * bpp)
    for y in 0 ..< lh:
      for x in 0 ..< lw:
        var acc: PixF
        var count = 0
        for dy in 0 .. 1:
          for dx in 0 .. 1:
            let sx = min(x * 2 + dx, prevW - 1)
            let sy = min(y * 2 + dy, prevH - 1)
            let p = readPixelF(data, prevOff + (sy * prevW + sx) * bpp,
                               image.format)
            for ch in 0 ..< 4: acc[ch] += p[ch]
            inc count
        for ch in 0 ..< 4: acc[ch] /= count.float32
        writePixelF(data, off + (y * lw + x) * bpp, image.format, acc)
    prevW = lw
    prevH = lh
    prevOff = off
  image.data = data
  image.mipmaps = levels

proc ImageDither*(image: var Image, rBpp, gBpp, bBpp, aBpp: int) =
  ## Floyd-Steinberg dithering to rBpp/gBpp/bBpp/aBpp bits per
  ## channel (values stay stored in the image's own format).
  if not IsImageValid(image) or isCompressedFormat(image.format):
    return
  let bpps = [rBpp, gBpp, bBpp, aBpp]
  var levels: array[4, float32]
  for ch in 0 ..< 4:
    levels[ch] = float32((1 shl clamp(bpps[ch], 1, 8)) - 1)
  var work = newSeq[PixF](image.width * image.height)
  for y in 0 ..< image.height:
    for x in 0 ..< image.width:
      work[y * image.width + x] = getPix(image, x, y)
  for y in 0 ..< image.height:
    for x in 0 ..< image.width:
      let idx = y * image.width + x
      var quantized: PixF
      var err: PixF
      for ch in 0 ..< 4:
        quantized[ch] = round(clamp01(work[idx][ch]) * levels[ch]) /
                        levels[ch]
        err[ch] = work[idx][ch] - quantized[ch]
      setPix(image, x, y, quantized)
      # distribute error: right 7/16, down-left 3/16, down 5/16,
      # down-right 1/16
      const spread = [(1, 0, 7.0'f32 / 16), (-1, 1, 3.0'f32 / 16),
                      (0, 1, 5.0'f32 / 16), (1, 1, 1.0'f32 / 16)]
      for (dx, dy, w) in spread:
        let nx = x + dx
        let ny = y + dy
        if nx < 0 or ny < 0 or nx >= image.width or
           ny >= image.height:
          continue
        for ch in 0 ..< 4:
          work[ny * image.width + nx][ch] += err[ch] * w
  dropMipmaps(image)

proc ImageFlipVertical*(image: var Image) =
  if not IsImageValid(image) or isCompressedFormat(image.format):
    return
  let bpp = bytesPerPixel(image.format)
  let rowBytes = image.width * bpp
  var tmp = newSeq[uint8](rowBytes)
  for y in 0 ..< image.height div 2:
    let top = y * rowBytes
    let bot = (image.height - 1 - y) * rowBytes
    copyMem(addr tmp[0], addr image.data[top], rowBytes)
    copyMem(addr image.data[top], addr image.data[bot], rowBytes)
    copyMem(addr image.data[bot], addr tmp[0], rowBytes)
  dropMipmaps(image)

proc ImageFlipHorizontal*(image: var Image) =
  if not IsImageValid(image) or isCompressedFormat(image.format):
    return
  let bpp = bytesPerPixel(image.format)
  var tmp = newSeq[uint8](bpp)
  for y in 0 ..< image.height:
    for x in 0 ..< image.width div 2:
      let a = (y * image.width + x) * bpp
      let b = (y * image.width + image.width - 1 - x) * bpp
      copyMem(addr tmp[0], addr image.data[a], bpp)
      copyMem(addr image.data[a], addr image.data[b], bpp)
      copyMem(addr image.data[b], addr tmp[0], bpp)
  dropMipmaps(image)

proc ImageRotateCW*(image: var Image) =
  if not IsImageValid(image) or isCompressedFormat(image.format):
    return
  var rotated = newImage(image.height, image.width, image.format)
  for y in 0 ..< image.height:
    for x in 0 ..< image.width:
      setPix(rotated, image.height - 1 - y, x, getPix(image, x, y))
  image = rotated

proc ImageRotateCCW*(image: var Image) =
  if not IsImageValid(image) or isCompressedFormat(image.format):
    return
  var rotated = newImage(image.height, image.width, image.format)
  for y in 0 ..< image.height:
    for x in 0 ..< image.width:
      setPix(rotated, y, image.width - 1 - x, getPix(image, x, y))
  image = rotated

proc ImageRotate*(image: var Image, degrees: int) =
  ## Rotate by an arbitrary angle (clockwise for positive degrees,
  ## as in raylib); canvas grows to fit, corners transparent,
  ## bilinear sampling.
  if not IsImageValid(image) or isCompressedFormat(image.format):
    return
  let deg = ((degrees mod 360) + 360) mod 360
  if deg == 0: return
  if deg == 90:
    ImageRotateCW(image)
    return
  if deg == 270:
    ImageRotateCCW(image)
    return
  let rad = degrees.float32 * DEG2RAD
  let sinR = sin(rad)
  let cosR = cos(rad)
  let nw = int(abs(image.width.float32 * cosR) +
               abs(image.height.float32 * sinR))
  let nh = int(abs(image.height.float32 * cosR) +
               abs(image.width.float32 * sinR))
  var rotated = newImage(max(nw, 1), max(nh, 1), image.format)
  for y in 0 ..< rotated.height:
    for x in 0 ..< rotated.width:
      let oldX = (x.float32 + 0.5'f32 - nw.float32 / 2) * cosR +
                 (y.float32 + 0.5'f32 - nh.float32 / 2) * sinR +
                 image.width.float32 / 2 - 0.5'f32
      let oldY = (y.float32 + 0.5'f32 - nh.float32 / 2) * cosR -
                 (x.float32 + 0.5'f32 - nw.float32 / 2) * sinR +
                 image.height.float32 / 2 - 0.5'f32
      if oldX >= 0 and oldX < image.width.float32 and
         oldY >= 0 and oldY < image.height.float32:
        setPix(rotated, x, y, sampleBilinear(image, oldX, oldY))
  image = rotated

proc mapPixels(image: var Image, fn: proc(p: PixF): PixF) =
  if not IsImageValid(image) or isCompressedFormat(image.format):
    return
  for y in 0 ..< image.height:
    for x in 0 ..< image.width:
      setPix(image, x, y, fn(getPix(image, x, y)))

proc ImageColorTint*(image: var Image, color: Color) =
  let t = colorToPix(color)
  mapPixels(image, proc(p: PixF): PixF =
    [p[0] * t[0], p[1] * t[1], p[2] * t[2], p[3] * t[3]])

proc ImageColorInvert*(image: var Image) =
  mapPixels(image, proc(p: PixF): PixF =
    [1 - p[0], 1 - p[1], 1 - p[2], p[3]])

proc ImageColorGrayscale*(image: var Image) =
  mapPixels(image, proc(p: PixF): PixF =
    let g = luminance(p)
    [g, g, g, p[3]])

proc ImageColorContrast*(image: var Image, contrast: float32) =
  ## contrast [-100..100] (raylib ImageColorContrast range).
  let c = clamp(contrast, -100.0'f32, 100.0'f32) / 100
  let factor = (1 + c) * (1 + c)
  mapPixels(image, proc(p: PixF): PixF =
    result = p
    for ch in 0 ..< 3:
      result[ch] = (p[ch] - 0.5'f32) * factor + 0.5'f32)

proc ImageColorBrightness*(image: var Image, brightness: int) =
  ## brightness [-255..255] added to every channel.
  let b = clamp(brightness, -255, 255).float32 / 255
  mapPixels(image, proc(p: PixF): PixF =
    [p[0] + b, p[1] + b, p[2] + b, p[3]])

proc ImageColorReplace*(image: var Image, color, replace: Color) =
  if not IsImageValid(image) or isCompressedFormat(image.format):
    return
  let rp = colorToPix(replace)
  for y in 0 ..< image.height:
    for x in 0 ..< image.width:
      if pixToColor(getPix(image, x, y)) == color:
        setPix(image, x, y, rp)

proc LoadImageColors*(image: Image): seq[Color] =
  if not IsImageValid(image) or isCompressedFormat(image.format):
    return @[]
  result = newSeq[Color](image.width * image.height)
  for y in 0 ..< image.height:
    for x in 0 ..< image.width:
      result[y * image.width + x] = pixToColor(getPix(image, x, y))

proc UnloadImageColors*(colors: var seq[Color]) =
  colors.setLen(0)

proc LoadImagePalette*(image: Image, maxPaletteSize: int,
                       colorCount: var int): seq[Color] =
  ## Unique colors in first-seen order, up to maxPaletteSize.
  colorCount = 0
  if not IsImageValid(image) or isCompressedFormat(image.format):
    return @[]
  var seen = initTable[uint32, bool]()
  for y in 0 ..< image.height:
    for x in 0 ..< image.width:
      let c = pixToColor(getPix(image, x, y))
      let key = (c.r.uint32 shl 24) or (c.g.uint32 shl 16) or
                (c.b.uint32 shl 8) or c.a.uint32
      if key notin seen:
        seen[key] = true
        result.add c
        if maxPaletteSize > 0 and result.len >= maxPaletteSize:
          colorCount = result.len
          return
  colorCount = result.len

proc UnloadImagePalette*(colors: var seq[Color]) =
  colors.setLen(0)

# -------------------------------------------------------------- drawing
# Software rendering into an image. Primitives write the color
# directly (no blending, as in raylib); ImageDraw and the text
# commands alpha-blend. All work in any uncompressed format.
proc blendOver(dst, src: PixF): PixF =
  ## Straight-alpha src over dst.
  let outA = src[3] + dst[3] * (1 - src[3])
  if outA <= 0: return [0.0'f32, 0, 0, 0]
  for ch in 0 ..< 3:
    result[ch] = (src[ch] * src[3] +
                  dst[ch] * dst[3] * (1 - src[3])) / outA
  result[3] = outA

proc drawable(dst: Image): bool =
  IsImageValid(dst) and not isCompressedFormat(dst.format)

proc putPixel(dst: var Image, x, y: int, p: PixF) {.inline.} =
  if x >= 0 and y >= 0 and x < dst.width and y < dst.height:
    setPix(dst, x, y, p)

proc ImageClearBackground*(dst: var Image, color: Color) =
  if not drawable(dst): return
  let p = colorToPix(color)
  let bpp = bytesPerPixel(dst.format)
  for i in 0 ..< dst.width * dst.height:
    writePixelF(dst.data, i * bpp, dst.format, p)

proc ImageDrawPixel*(dst: var Image, posX, posY: int, color: Color) =
  if drawable(dst):
    putPixel(dst, posX, posY, colorToPix(color))

proc ImageDrawPixelV*(dst: var Image, position: Vector2, color: Color) =
  ImageDrawPixel(dst, position.x.int, position.y.int, color)

proc ImageDrawLine*(dst: var Image, startPosX, startPosY, endPosX,
                    endPosY: int, color: Color) =
  if not drawable(dst): return
  let p = colorToPix(color)
  var x0 = startPosX
  var y0 = startPosY
  let dx = abs(endPosX - x0)
  let dy = -abs(endPosY - y0)
  let sx = if x0 < endPosX: 1 else: -1
  let sy = if y0 < endPosY: 1 else: -1
  var err = dx + dy
  while true:
    putPixel(dst, x0, y0, p)
    if x0 == endPosX and y0 == endPosY: break
    let e2 = 2 * err
    if e2 >= dy:
      err += dy
      x0 += sx
    if e2 <= dx:
      err += dx
      y0 += sy

proc ImageDrawLineV*(dst: var Image, start, `end`: Vector2,
                     color: Color) =
  ImageDrawLine(dst, start.x.int, start.y.int, `end`.x.int,
                `end`.y.int, color)

proc ImageDrawLineEx*(dst: var Image, start, `end`: Vector2, thick: int,
                      color: Color) =
  if not drawable(dst): return
  if thick <= 1:
    ImageDrawLineV(dst, start, `end`, color)
    return
  let p = colorToPix(color)
  let radius = thick.float32 / 2
  let minX = int(min(start.x, `end`.x) - radius - 1)
  let maxX = int(max(start.x, `end`.x) + radius + 1)
  let minY = int(min(start.y, `end`.y) - radius - 1)
  let maxY = int(max(start.y, `end`.y) + radius + 1)
  let d = `end` - start
  let len2 = max(d.x * d.x + d.y * d.y, 1e-6'f32)
  for y in minY .. maxY:
    for x in minX .. maxX:
      let t = clamp(((x.float32 - start.x) * d.x +
                     (y.float32 - start.y) * d.y) / len2, 0.0'f32, 1)
      let px = start.x + d.x * t
      let py = start.y + d.y * t
      if hypot(x.float32 - px, y.float32 - py) <= radius:
        putPixel(dst, x, y, p)

proc ImageDrawCircle*(dst: var Image, centerX, centerY, radius: int,
                      color: Color) =
  if not drawable(dst) or radius < 0: return
  let p = colorToPix(color)
  for y in centerY - radius .. centerY + radius:
    for x in centerX - radius .. centerX + radius:
      let dx = x - centerX
      let dy = y - centerY
      if dx * dx + dy * dy <= radius * radius:
        putPixel(dst, x, y, p)

proc ImageDrawCircleV*(dst: var Image, center: Vector2, radius: int,
                       color: Color) =
  ImageDrawCircle(dst, center.x.int, center.y.int, radius, color)

proc ImageDrawCircleLines*(dst: var Image, centerX, centerY,
                           radius: int, color: Color) =
  if not drawable(dst) or radius < 0: return
  let p = colorToPix(color)
  for y in centerY - radius - 1 .. centerY + radius + 1:
    for x in centerX - radius - 1 .. centerX + radius + 1:
      let dist = hypot((x - centerX).float32, (y - centerY).float32)
      if abs(dist - radius.float32) <= 0.5'f32:
        putPixel(dst, x, y, p)

proc ImageDrawCircleLinesV*(dst: var Image, center: Vector2,
                            radius: int, color: Color) =
  ImageDrawCircleLines(dst, center.x.int, center.y.int, radius, color)

proc ImageDrawRectangle*(dst: var Image, posX, posY, width, height: int,
                         color: Color) =
  if not drawable(dst): return
  let p = colorToPix(color)
  for y in posY ..< posY + height:
    for x in posX ..< posX + width:
      putPixel(dst, x, y, p)

proc ImageDrawRectangleV*(dst: var Image, position, size: Vector2,
                          color: Color) =
  ImageDrawRectangle(dst, position.x.int, position.y.int, size.x.int,
                     size.y.int, color)

proc ImageDrawRectangleRec*(dst: var Image, rec: Rectangle,
                            color: Color) =
  ImageDrawRectangle(dst, rec.x.int, rec.y.int, rec.width.int,
                     rec.height.int, color)

proc ImageDrawRectangleLines*(dst: var Image, rec: Rectangle,
                              thick: int, color: Color) =
  if not drawable(dst) or thick <= 0: return
  let x0 = rec.x.int
  let y0 = rec.y.int
  let w = rec.width.int
  let h = rec.height.int
  ImageDrawRectangle(dst, x0, y0, w, thick, color)
  ImageDrawRectangle(dst, x0, y0 + h - thick, w, thick, color)
  ImageDrawRectangle(dst, x0, y0, thick, h, color)
  ImageDrawRectangle(dst, x0 + w - thick, y0, thick, h, color)

proc ImageDrawRectangleLinesEx*(dst: var Image, rec: Rectangle,
                                thick: int, color: Color) =
  ## Alias of ImageDrawRectangleLines (the raylib name has no Ex).
  ImageDrawRectangleLines(dst, rec, thick, color)

proc drawTrianglePix(dst: var Image, v1, v2, v3: Vector2,
                     c1, c2, c3: PixF) =
  let minX = int(min(v1.x, min(v2.x, v3.x)))
  let maxX = int(max(v1.x, max(v2.x, v3.x)))
  let minY = int(min(v1.y, min(v2.y, v3.y)))
  let maxY = int(max(v1.y, max(v2.y, v3.y)))
  let denom = (v2.y - v3.y) * (v1.x - v3.x) +
              (v3.x - v2.x) * (v1.y - v3.y)
  if abs(denom) < 1e-9: return
  for y in minY .. maxY:
    for x in minX .. maxX:
      let px = x.float32 + 0.5'f32
      let py = y.float32 + 0.5'f32
      let w1 = ((v2.y - v3.y) * (px - v3.x) +
                (v3.x - v2.x) * (py - v3.y)) / denom
      let w2 = ((v3.y - v1.y) * (px - v3.x) +
                (v1.x - v3.x) * (py - v3.y)) / denom
      let w3 = 1 - w1 - w2
      if w1 >= 0 and w2 >= 0 and w3 >= 0:
        var p: PixF
        for ch in 0 ..< 4:
          p[ch] = c1[ch] * w1 + c2[ch] * w2 + c3[ch] * w3
        putPixel(dst, x, y, p)

proc ImageDrawTriangle*(dst: var Image, v1, v2, v3: Vector2,
                        color: Color) =
  if not drawable(dst): return
  let p = colorToPix(color)
  drawTrianglePix(dst, v1, v2, v3, p, p, p)

proc ImageDrawTriangleEx*(dst: var Image, v1, v2, v3: Vector2,
                          c1, c2, c3: Color) =
  if not drawable(dst): return
  drawTrianglePix(dst, v1, v2, v3, colorToPix(c1), colorToPix(c2),
                  colorToPix(c3))

proc ImageDrawTriangleLines*(dst: var Image, v1, v2, v3: Vector2,
                             color: Color) =
  ImageDrawLineV(dst, v1, v2, color)
  ImageDrawLineV(dst, v2, v3, color)
  ImageDrawLineV(dst, v3, v1, color)

proc ImageDrawTriangleFan*(dst: var Image, points: openArray[Vector2],
                           color: Color) =
  if points.len < 3: return
  for i in 1 ..< points.len - 1:
    ImageDrawTriangle(dst, points[0], points[i], points[i + 1], color)

proc ImageDrawTriangleStrip*(dst: var Image,
                             points: openArray[Vector2], color: Color) =
  if points.len < 3: return
  for i in 0 ..< points.len - 2:
    ImageDrawTriangle(dst, points[i], points[i + 1], points[i + 2],
                      color)

proc ImageDraw*(dst: var Image, src: Image, srcRec, dstRec: Rectangle,
                tint: Color) =
  ## Blit srcRec of src into dstRec of dst (bilinear when scaling),
  ## tinted and alpha-blended over dst, as in raylib.
  if not drawable(dst) or not drawable(src): return
  if dstRec.width <= 0 or dstRec.height <= 0 or
     srcRec.width == 0 or srcRec.height == 0:
    return
  let t = colorToPix(tint)
  let x0 = max(dstRec.x.int, 0)
  let y0 = max(dstRec.y.int, 0)
  let x1 = min((dstRec.x + dstRec.width).int, dst.width)
  let y1 = min((dstRec.y + dstRec.height).int, dst.height)
  for y in y0 ..< y1:
    for x in x0 ..< x1:
      let u = (x.float32 + 0.5'f32 - dstRec.x) / dstRec.width
      let v = (y.float32 + 0.5'f32 - dstRec.y) / dstRec.height
      let sx = srcRec.x + u * srcRec.width - 0.5'f32
      let sy = srcRec.y + v * srcRec.height - 0.5'f32
      var p = sampleBilinear(src, sx, sy)
      for ch in 0 ..< 4: p[ch] *= t[ch]
      setPix(dst, x, y, blendOver(getPix(dst, x, y), p))

# ------------------------------------------------------------ text
# With a real Font (GPU atlas) glyphs are sampled from the atlas
# downloaded once and cached. Without a window/font (pure CPU use)
# a built-in 3x5 bitmap font is used (the only bitmap font left;
# the default font is the embedded Rayndl Default Sans).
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

proc bitmapTextSize(text: string, fontSize: float32): Vector2 =
  let scale = fontSize / 5
  var maxChars = 0
  var cur = 0
  var lines = 1
  for rune in text.runes:
    if rune.int == '\n'.ord:
      maxChars = max(maxChars, cur)
      cur = 0
      inc lines
    else:
      inc cur
  maxChars = max(maxChars, cur)
  vec2(maxChars.float32 * 4 * scale, fontSize * lines.float32)

proc drawBitmapText(dst: var Image, text: string, position: Vector2,
                    fontSize: float32, tint: Color) =
  let scale = fontSize / 5
  let p = colorToPix(tint)
  var cx = position.x
  var cy = position.y
  for rune in text.runes:
    let cp = rune.int
    if cp == '\n'.ord:
      cx = position.x
      cy += fontSize
      continue
    let ch = if cp >= 'a'.ord and cp <= 'z'.ord: char(cp - 32)
             elif cp >= 32 and cp < 127: char(cp)
             else: '?'
    let bits = Glyph3x5[ch]
    let gw = int(3 * scale + 0.5'f32)
    let gh = int(5 * scale + 0.5'f32)
    for dy in 0 ..< gh:
      for dx in 0 ..< gw:
        let bx = min(int(dx.float32 / scale), 2)
        let by = min(int(dy.float32 / scale), 4)
        if bits[by * 3 + bx] == '1':
          let x = int(cx) + dx
          let y = int(cy) + dy
          if x >= 0 and y >= 0 and x < dst.width and y < dst.height:
            setPix(dst, x, y, blendOver(getPix(dst, x, y), p))
    cx += 4 * scale

var atlasCacheId: uint32
var atlasCache: seq[uint8]
var atlasCacheBpp: int

proc fontAtlasPixels(font: Font): tuple[pixels: seq[uint8], bpp: int] =
  if font.texture.id == atlasCacheId and atlasCache.len > 0:
    return (atlasCache, atlasCacheBpp)
  let bpp = if font.internalAlphaTex: 1 else: 4
  let pixels = downloadTexPixels(font.texture.internalTex,
                                 font.texture.width,
                                 font.texture.height, bpp)
  atlasCacheId = font.texture.id
  atlasCache = pixels
  atlasCacheBpp = bpp
  (pixels, bpp)

proc glyphOf(font: Font, cp: int): GlyphInfo =
  for g in font.glyphs:
    if g.value == cp: return g
  for g in font.glyphs:
    if g.value == '?'.ord: return g
  GlyphInfo(value: cp, internalAdvance: font.baseSize.float32 / 2)

proc ImageDrawTextEx*(dst: var Image, font: Font, text: string,
                      position: Vector2, fontSize, spacing: float32,
                      tint: Color) =
  if not drawable(dst): return
  if font.glyphCount == 0 or font.baseSize == 0 or
     font.texture.internalTex == nil:
    drawBitmapText(dst, text, position, fontSize, tint)
    return
  let (atlas, bpp) = fontAtlasPixels(font)
  if atlas.len == 0:
    drawBitmapText(dst, text, position, fontSize, tint)
    return
  let scale = fontSize / font.baseSize.float32
  let p = colorToPix(tint)
  var cx = position.x
  var baseline = position.y + font.internalAscent * scale
  for rune in text.runes:
    let cp = rune.int
    if cp == '\n'.ord:
      cx = position.x
      baseline += fontSize
      continue
    let g = glyphOf(font, cp)
    let rec = g.internalRec
    if rec.width > 0 and rec.height > 0:
      let x0 = cx + g.offsetX.float32 * scale
      let y0 = baseline + g.offsetY.float32 * scale
      let dw = int(rec.width * scale + 0.5'f32)
      let dh = int(rec.height * scale + 0.5'f32)
      for dy in 0 ..< dh:
        for dx in 0 ..< dw:
          let sx = int(rec.x + dx.float32 / scale)
          let sy = int(rec.y + dy.float32 / scale)
          if sx < 0 or sy < 0 or sx >= font.texture.width or
             sy >= font.texture.height:
            continue
          let idx = (sy * font.texture.width + sx) * bpp
          let coverage = if bpp == 1: atlas[idx].float32 / 255
                         else: atlas[idx + 3].float32 / 255
          if coverage <= 0: continue
          let x = int(x0) + dx
          let y = int(y0) + dy
          if x < 0 or y < 0 or x >= dst.width or y >= dst.height:
            continue
          var src = p
          src[3] *= coverage
          setPix(dst, x, y, blendOver(getPix(dst, x, y), src))
    cx += g.internalAdvance * scale + spacing

proc ImageDrawText*(dst: var Image, text: string, posX, posY,
                    fontSize: int, color: Color) =
  ## Default font when a window exists; 3x5 bitmap otherwise.
  if ready:
    ImageDrawTextEx(dst, GetFontDefault(), text,
                    vec2(posX.float32, posY.float32),
                    fontSize.float32, 1, color)
  elif drawable(dst):
    drawBitmapText(dst, text, vec2(posX.float32, posY.float32),
                   fontSize.float32, color)

proc ImageTextEx*(font: Font, text: string, fontSize, spacing: float32,
                  tint: Color): Image =
  ## Transparent image with the text drawn on it.
  var size: Vector2
  if font.glyphCount > 0 and font.baseSize > 0:
    size = MeasureTextEx(font, text, fontSize, spacing)
  else:
    size = bitmapTextSize(text, fontSize)
  result = newImage(max(int(size.x + 0.5'f32), 1),
                    max(int(size.y + 0.5'f32), 1), FmtRGBA8)
  ImageDrawTextEx(result, font, text, vec2(0, 0), fontSize, spacing,
                  tint)

proc ImageText*(text: string, fontSize: int, color: Color): Image =
  if ready:
    ImageTextEx(GetFontDefault(), text, fontSize.float32, 1, color)
  else:
    ImageTextEx(Font(), text, fontSize.float32, 1, color)
