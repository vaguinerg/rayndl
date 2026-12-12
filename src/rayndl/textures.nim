## textures.nim — GPU textures, raylib API (module: textures, GPU
## half; CPU images live in images.nim).
##
## Internal storage is always R8G8B8A8_UNORM for uncompressed images
## (converted on upload, whatever the source PixelFormat), so every
## texture samples the same way in the batch shader; `texture.format`
## still reports the source format and UpdateTexture expects pixels
## in that format. Compressed images (DXT/BC, ASTC) upload raw when
## the driver supports the format; ETC/PVRT have no SDL_GPU equivalent
## and fail with a log message.
##
## SetTextureFilter anisotropic modes: backend.samplerFor requests
## maxAnisotropy 4/8/16, but the device is created with the optional
## anisotropy feature disabled (backend.nim createDevice, for the
## Galaxy A17's Mali-G68) — and SDL *asserts* (it does not fail
## gracefully) when a sampler asks for anisotropy on such a device.
## So SetTextureFilter probes the device property
## SDL.gpu.device.feature.anisotropy and degrades the anisotropic
## modes to trilinear while the feature is off. Enabling
## PROP_GPU_DEVICE_CREATE_FEATURE_ANISOTROPY in backend.nim (when
## the hardware supports it) turns real anisotropic filtering on
## with no change here.
##
## SetTextureWrap TEXTURE_WRAP_MIRROR_CLAMP: SDL_GPU has no
## mirror-clamp address mode, so it maps to mirrored repeat.

import std/math
import ./types
import sdl3 except Color, GamepadButton, GamepadAxis, Texture, BlendMode,
  PixelFormat
import ./backend
import ./images

type TextureCubemap* = Texture2D

const FmtRGBA8 = PIXELFORMAT_UNCOMPRESSED_R8G8B8A8.ord

var anisotropyProbed = false
var anisotropySupported = false
proc effectiveSampler(filter, wrap: int): pointer =
  ## samplerFor, but never asking SDL for anisotropy the device was
  ## created without (that is an SDL assertion failure, not an error
  ## return — verified headless on SwiftShader).
  var f = filter
  if f >= TEXTURE_FILTER_ANISOTROPIC_4X.ord:
    if not anisotropyProbed and ready:
      anisotropyProbed = true
      let props = getGPUDeviceProperties(device)
      anisotropySupported = getBooleanProperty(props,
        "SDL.gpu.device.feature.anisotropy", false)
      logMsg("anisotropic filtering: " &
             (if anisotropySupported: "supported"
              else: "feature disabled, using trilinear"))
    if not anisotropySupported:
      f = TEXTURE_FILTER_TRILINEAR.ord
  samplerFor(f, wrap)

proc uploadRegion(tex: GPUTexture, pixels: pointer, x, y, w, h,
                  layer, level, bpp: int) =
  ## Upload into a sub-rectangle / layer / mip level. bpp is bytes
  ## per pixel (for compressed data pass the whole block size with
  ## w*h*bpp == byte count, e.g. bpp = size div (w*h) is wrong for
  ## sub-byte formats; compressed uploads use uploadRaw instead).
  let size = (w * h * bpp).uint32
  var tbInfo = GPUTransferBufferCreateInfo(
    usage: GPU_TRANSFERBUFFERUSAGE_UPLOAD, size: size)
  let tb = createGPUTransferBuffer(device, addr tbInfo)
  let mapped = mapGPUTransferBuffer(device, tb, false)
  copyMem(mapped, pixels, size.int)
  unmapGPUTransferBuffer(device, tb)
  let c = acquireGPUCommandBuffer(device)
  let copy = beginGPUCopyPass(c)
  var src = GPUTextureTransferInfo(
    transferBuffer: cast[ptr GPUTransferBuffer](tb),
    pixelsPerRow: w.uint32, rowsPerLayer: h.uint32)
  var dst = GPUTextureRegion(texture: cast[ptr GPUTexture](tex),
    mipLevel: level.uint32, layer: layer.uint32,
    x: x.uint32, y: y.uint32, w: w.uint32, h: h.uint32, d: 1)
  uploadToGPUTexture(copy, addr src, addr dst, false)
  endGPUCopyPass(copy)
  discard submitGPUCommandBuffer(c)
  releaseGPUTransferBuffer(device, tb)

proc uploadRaw(tex: GPUTexture, pixels: pointer, byteCount, w, h,
               layer, level: int) =
  ## Upload an exact byte count (compressed blocks). pixelsPerRow is
  ## in texels; for block formats SDL expects the block-row texel
  ## count, which for a full level equals w.
  var tbInfo = GPUTransferBufferCreateInfo(
    usage: GPU_TRANSFERBUFFERUSAGE_UPLOAD, size: byteCount.uint32)
  let tb = createGPUTransferBuffer(device, addr tbInfo)
  let mapped = mapGPUTransferBuffer(device, tb, false)
  copyMem(mapped, pixels, byteCount)
  unmapGPUTransferBuffer(device, tb)
  let c = acquireGPUCommandBuffer(device)
  let copy = beginGPUCopyPass(c)
  var src = GPUTextureTransferInfo(
    transferBuffer: cast[ptr GPUTransferBuffer](tb),
    pixelsPerRow: w.uint32, rowsPerLayer: h.uint32)
  var dst = GPUTextureRegion(texture: cast[ptr GPUTexture](tex),
    mipLevel: level.uint32, layer: layer.uint32,
    w: w.uint32, h: h.uint32, d: 1)
  uploadToGPUTexture(copy, addr src, addr dst, false)
  endGPUCopyPass(copy)
  discard submitGPUCommandBuffer(c)
  releaseGPUTransferBuffer(device, tb)

proc makeTexture(w, h: int, usage: uint32, levels: int = 1,
                 format: GPUTextureFormat =
                   GPU_TEXTUREFORMAT_R8G8B8A8_UNORM,
                 texType: GPUTextureType = GPU_TEXTURETYPE_2D,
                 layers: int = 1): Texture2D =
  var info = GPUTextureCreateInfo(type: texType, format: format,
    usage: usage, width: w.uint32, height: h.uint32,
    layerCountOrDepth: layers.uint32, numLevels: levels.uint32,
    sampleCount: GPU_SAMPLECOUNT_1)
  let tex = createGPUTexture(device, addr info)
  result = Texture2D(id: nextTexId, width: w, height: h,
    mipmaps: levels, format: FmtRGBA8,
    internalTex: cast[pointer](tex),
    internalFilter: TEXTURE_FILTER_POINT.ord,
    internalWrap: TEXTURE_WRAP_REPEAT.ord)
  inc nextTexId
  result.internalSampler = samplerFor(result.internalFilter,
                                      result.internalWrap)
  registerTextureId(result.id, result.internalTex,
                    result.internalSampler, w, h, format,
                    isCube = texType == GPU_TEXTURETYPE_CUBE)

proc compressedGpuFormat(format: int): GPUTextureFormat =
  case format
  of PIXELFORMAT_COMPRESSED_DXT1_RGB,
     PIXELFORMAT_COMPRESSED_DXT1_RGBA: GPU_TEXTUREFORMAT_BC1_RGBA_UNORM
  of PIXELFORMAT_COMPRESSED_DXT3_RGBA: GPU_TEXTUREFORMAT_BC2_RGBA_UNORM
  of PIXELFORMAT_COMPRESSED_DXT5_RGBA: GPU_TEXTUREFORMAT_BC3_RGBA_UNORM
  of PIXELFORMAT_COMPRESSED_ASTC_4x4_RGBA:
    GPU_TEXTUREFORMAT_ASTC_4x4_UNORM
  of PIXELFORMAT_COMPRESSED_ASTC_8x8_RGBA:
    GPU_TEXTUREFORMAT_ASTC_8x8_UNORM
  else: GPU_TEXTUREFORMAT_INVALID

proc LoadTextureFromImage*(image: Image): Texture2D =
  if not IsImageValid(image) or not ready:
    if not ready:
      logMsg("LoadTextureFromImage: no window/GPU yet")
    return Texture2D()
  let levels = max(image.mipmaps, 1)
  if isCompressedFormat(image.format):
    let gpuFormat = compressedGpuFormat(image.format)
    if gpuFormat == GPU_TEXTUREFORMAT_INVALID or
       not gpuTextureSupportsFormat(device, gpuFormat,
             GPU_TEXTURETYPE_2D, GPU_TEXTUREUSAGE_SAMPLER.uint32):
      logMsg("LoadTextureFromImage: compressed format " &
             $image.format & " not supported by this GPU/SDL_GPU")
      return Texture2D()
    result = makeTexture(image.width, image.height,
      GPU_TEXTUREUSAGE_SAMPLER.uint32, levels, gpuFormat)
    if result.internalTex == nil: return Texture2D()
    result.format = image.format
    for level in 0 ..< levels:
      let lw = max(image.width shr level, 1)
      let lh = max(image.height shr level, 1)
      let size = GetPixelDataSize(lw, lh, image.format)
      let off = mipLevelOffset(image, level)
      if off + size > image.data.len: break
      uploadRaw(cast[GPUTexture](result.internalTex),
                unsafeAddr image.data[off], size, lw, lh, 0, level)
    return
  result = makeTexture(image.width, image.height,
    GPU_TEXTUREUSAGE_SAMPLER.uint32 or
    (if levels > 1: GPU_TEXTUREUSAGE_COLOR_TARGET.uint32 else: 0),
    levels)
  if result.internalTex == nil: return Texture2D()
  result.format = image.format
  for level in 0 ..< levels:
    let lw = max(image.width shr level, 1)
    let lh = max(image.height shr level, 1)
    let off = mipLevelOffset(image, level)
    let size = mipLevelSize(image.width, image.height, image.format,
                            level)
    if off + size > image.data.len: break
    var levelImage = Image(width: lw, height: lh, mipmaps: 1,
                           format: image.format)
    levelImage.data = image.data[off ..< off + size]
    let rgba = imageToRgba8(levelImage)
    uploadRegion(cast[GPUTexture](result.internalTex),
                 unsafeAddr rgba[0], 0, 0, lw, lh, 0, level, 4)

proc LoadTexture*(fileName: string): Texture2D =
  var image = LoadImage(fileName)
  result = LoadTextureFromImage(image)
  UnloadImage(image)

proc UnloadTexture*(texture: Texture2D) =
  let texture = resolveTexture(texture)
  if texture.internalTex != nil and ready:
    unregisterTextureId(texture.id, texture.internalTex)
    releaseGPUTexture(device, cast[GPUTexture](texture.internalTex))

proc IsTextureReady*(texture: Texture2D): bool =
  resolveTexture(texture).internalTex != nil

proc IsTextureValid*(texture: Texture2D): bool =
  IsTextureReady(texture)

proc LoadRenderTexture*(width, height: int): RenderTexture2D =
  result.id = nextTexId
  inc nextTexId
  result.texture = makeTexture(width, height,
    GPU_TEXTUREUSAGE_COLOR_TARGET.uint32 or
    GPU_TEXTUREUSAGE_SAMPLER.uint32)
  let depth = createGpuTexture(width, height, depthFormat,
    GPU_TEXTUREUSAGE_DEPTH_STENCIL_TARGET.uint32)
  result.internalDepthTex = cast[pointer](depth)
  result.depth = Texture2D(id: nextTexId, width: width, height: height,
    mipmaps: 1, format: 0, internalTex: cast[pointer](depth))
  inc nextTexId
  registerTextureId(result.depth.id, result.depth.internalTex, nil,
                    width, height, depthFormat, isDepth = true)
  registerFramebufferId(result.id, result.texture.id, result.depth.id)

proc UnloadRenderTexture*(target: RenderTexture2D) =
  unregisterFramebufferId(target.id)
  UnloadTexture(target.texture)
  let depthTex = if target.internalDepthTex != nil:
                   target.internalDepthTex
                 else: resolveTexture(target.depth).internalTex
  if depthTex != nil and ready:
    unregisterTextureId(target.depth.id, depthTex)
    releaseGPUTexture(device, cast[GPUTexture](depthTex))

proc IsRenderTextureReady*(target: RenderTexture2D): bool =
  resolveTexture(target.texture).internalTex != nil

proc IsRenderTextureValid*(target: RenderTexture2D): bool =
  IsRenderTextureReady(target)

# ------------------------------------------------------------- cubemap
proc LoadTextureCubemap*(image: Image, layout: int): TextureCubemap =
  ## Faces in raylib/SDL order: +X, -X, +Y, -Y, +Z, -Z. The result
  ## is a real SDL_GPU cube texture (for skybox/custom-shader use);
  ## drawing it with DrawTexture samples it as a plain 2D texture,
  ## which most drivers reject — use it through shaders/models.
  if not IsImageValid(image) or not ready:
    return TextureCubemap()
  var lay = layout
  var size = 0
  if lay == CUBEMAP_LAYOUT_AUTO_DETECT.ord:
    if image.width > image.height:
      if image.width div 6 == image.height:
        lay = CUBEMAP_LAYOUT_LINE_HORIZONTAL.ord
        size = image.width div 6
      elif image.width div 4 == image.height div 3:
        lay = CUBEMAP_LAYOUT_CROSS_FOUR_BY_THREE.ord
        size = image.width div 4
    elif image.height > image.width:
      if image.height div 6 == image.width:
        lay = CUBEMAP_LAYOUT_LINE_VERTICAL.ord
        size = image.height div 6
      elif image.width div 3 == image.height div 4:
        lay = CUBEMAP_LAYOUT_CROSS_THREE_BY_FOUR.ord
        size = image.width div 3
  else:
    case lay
    of CUBEMAP_LAYOUT_LINE_VERTICAL.ord: size = image.height div 6
    of CUBEMAP_LAYOUT_LINE_HORIZONTAL.ord: size = image.width div 6
    of CUBEMAP_LAYOUT_CROSS_THREE_BY_FOUR.ord: size = image.width div 3
    of CUBEMAP_LAYOUT_CROSS_FOUR_BY_THREE.ord: size = image.width div 4
    else: discard
  if size <= 0:
    logMsg("LoadTextureCubemap: could not detect layout")
    return TextureCubemap()
  var faceRecs: array[6, Rectangle]
  for i in 0 ..< 6:
    faceRecs[i] = rect(0, 0, size.float32, size.float32)
  case lay
  of CUBEMAP_LAYOUT_LINE_VERTICAL.ord:
    for i in 0 ..< 6: faceRecs[i].y = (size * i).float32
  of CUBEMAP_LAYOUT_LINE_HORIZONTAL.ord:
    for i in 0 ..< 6: faceRecs[i].x = (size * i).float32
  of CUBEMAP_LAYOUT_CROSS_THREE_BY_FOUR.ord:
    faceRecs[0].x = size.float32; faceRecs[0].y = size.float32
    faceRecs[1].x = size.float32; faceRecs[1].y = (size * 3).float32
    faceRecs[2].x = size.float32; faceRecs[2].y = 0
    faceRecs[3].x = size.float32; faceRecs[3].y = (size * 2).float32
    faceRecs[4].x = 0; faceRecs[4].y = size.float32
    faceRecs[5].x = (size * 2).float32; faceRecs[5].y = size.float32
  of CUBEMAP_LAYOUT_CROSS_FOUR_BY_THREE.ord:
    faceRecs[0].x = (size * 2).float32; faceRecs[0].y = size.float32
    faceRecs[1].x = 0; faceRecs[1].y = size.float32
    faceRecs[2].x = size.float32; faceRecs[2].y = 0
    faceRecs[3].x = size.float32; faceRecs[3].y = (size * 2).float32
    faceRecs[4].x = size.float32; faceRecs[4].y = size.float32
    faceRecs[5].x = (size * 3).float32; faceRecs[5].y = size.float32
  else:
    return TextureCubemap()
  if isCompressedFormat(image.format):
    # Only the vertical line layout can be uploaded without decoding.
    if lay != CUBEMAP_LAYOUT_LINE_VERTICAL.ord:
      logMsg("LoadTextureCubemap: compressed cubemap needs " &
             "CUBEMAP_LAYOUT_LINE_VERTICAL")
      return TextureCubemap()
    let gpuFormat = compressedGpuFormat(image.format)
    if gpuFormat == GPU_TEXTUREFORMAT_INVALID or
       not gpuTextureSupportsFormat(device, gpuFormat,
             GPU_TEXTURETYPE_CUBE, GPU_TEXTUREUSAGE_SAMPLER.uint32):
      logMsg("LoadTextureCubemap: compressed format not supported")
      return TextureCubemap()
    result = makeTexture(size, size, GPU_TEXTUREUSAGE_SAMPLER.uint32,
                         1, gpuFormat, GPU_TEXTURETYPE_CUBE, 6)
    if result.internalTex == nil: return TextureCubemap()
    result.format = image.format
    let faceSize = GetPixelDataSize(size, size, image.format)
    for i in 0 ..< 6:
      if (i + 1) * faceSize > image.data.len: break
      uploadRaw(cast[GPUTexture](result.internalTex),
                unsafeAddr image.data[i * faceSize], faceSize,
                size, size, i, 0)
    return
  result = makeTexture(size, size,
    GPU_TEXTUREUSAGE_SAMPLER.uint32 or
    GPU_TEXTUREUSAGE_COLOR_TARGET.uint32,
    1, GPU_TEXTUREFORMAT_R8G8B8A8_UNORM, GPU_TEXTURETYPE_CUBE, 6)
  if result.internalTex == nil: return TextureCubemap()
  result.format = image.format
  for i in 0 ..< 6:
    var face = ImageFromImage(image, faceRecs[i])
    let rgba = imageToRgba8(face)
    uploadRegion(cast[GPUTexture](result.internalTex),
                 unsafeAddr rgba[0], 0, 0, size, size, i, 0, 4)
    UnloadImage(face)

proc LoadTextureCubemap*(image: Image,
                         layout: CubemapLayout): TextureCubemap =
  LoadTextureCubemap(image, layout.ord)

# -------------------------------------------------------------- update
proc UpdateTextureRec*(texture: Texture2D, rec: Rectangle,
                       pixels: openArray[uint8]) =
  ## Pixels are in texture.format (converted to RGBA8 on upload for
  ## uncompressed formats; raw for compressed).
  let texture = resolveTexture(texture)
  if texture.internalTex == nil or not ready or pixels.len == 0:
    return
  let x = clamp(rec.x.int, 0, texture.width)
  let y = clamp(rec.y.int, 0, texture.height)
  let w = clamp(rec.width.int, 0, texture.width - x)
  let h = clamp(rec.height.int, 0, texture.height - y)
  if w <= 0 or h <= 0: return
  if isCompressedFormat(texture.format):
    let size = min(GetPixelDataSize(w, h, texture.format), pixels.len)
    uploadRaw(cast[GPUTexture](texture.internalTex),
              unsafeAddr pixels[0], size, w, h, 0, 0)
    return
  let rgba = convertPixels(pixels, w, h, texture.format)
  uploadRegion(cast[GPUTexture](texture.internalTex),
               unsafeAddr rgba[0], x, y, w, h, 0, 0, 4)

proc UpdateTextureRec*(texture: Texture2D, rec: Rectangle,
                       pixels: pointer) =
  if pixels == nil: return
  let size = GetPixelDataSize(rec.width.int, rec.height.int,
                              texture.format)
  var buf = newSeq[uint8](size)
  copyMem(addr buf[0], pixels, size)
  UpdateTextureRec(texture, rec, buf)

proc UpdateTexture*(texture: Texture2D, pixels: openArray[uint8]) =
  UpdateTextureRec(texture,
    rect(0, 0, texture.width.float32, texture.height.float32), pixels)

proc UpdateTexture*(texture: Texture2D, pixels: pointer) =
  UpdateTextureRec(texture,
    rect(0, 0, texture.width.float32, texture.height.float32), pixels)

proc GenTextureMipmaps*(texture: var Texture2D) =
  ## SDL_GPU textures are immutable, so the texture is recreated with
  ## a full mip chain (same id/filter/wrap/format fields), the base
  ## level is re-uploaded and SDL generates the smaller levels.
  ## Not meaningful for render textures or compressed textures.
  texture = resolveTexture(texture)
  if texture.internalTex == nil or not ready: return
  if isCompressedFormat(texture.format):
    logMsg("GenTextureMipmaps: not supported for compressed textures")
    return
  var levels = 1
  var w = texture.width
  var h = texture.height
  while w > 1 or h > 1:
    w = max(w div 2, 1)
    h = max(h div 2, 1)
    inc levels
  if levels == 1:
    texture.mipmaps = 1
    return
  let pixels = downloadPixels(cast[GPUTexture](texture.internalTex),
                              texture.width, texture.height)
  let oldTex = texture.internalTex
  let keepId = texture.id
  let keepFormat = texture.format
  let keepFilter = texture.internalFilter
  let keepWrap = texture.internalWrap
  var fresh = makeTexture(texture.width, texture.height,
    GPU_TEXTUREUSAGE_SAMPLER.uint32 or
    GPU_TEXTUREUSAGE_COLOR_TARGET.uint32, levels)
  if fresh.internalTex == nil:
    logMsg("GenTextureMipmaps: could not recreate texture")
    return
  uploadRegion(cast[GPUTexture](fresh.internalTex),
               unsafeAddr pixels[0], 0, 0, texture.width,
               texture.height, 0, 0, 4)
  let c = acquireGPUCommandBuffer(device)
  generateMipmapsForGPUTexture(c,
    cast[GPUTexture](fresh.internalTex))
  discard submitGPUCommandBuffer(c)
  releaseGPUTexture(device, cast[GPUTexture](oldTex))
  fresh.id = keepId
  fresh.format = keepFormat
  fresh.internalFilter = keepFilter
  fresh.internalWrap = keepWrap
  fresh.internalSampler = effectiveSampler(keepFilter, keepWrap)
  dec nextTexId # makeTexture consumed an id we are not using
  unregisterTextureId(fresh.id, fresh.internalTex)
  texture = fresh
  registerTextureId(texture)

# ---------------------------------------------------------- parameters
proc SetTextureFilter*(texture: var Texture2D, filter: int) =
  ## All TextureFilter modes; anisotropic modes degrade to trilinear
  ## while the device has the anisotropy feature disabled (see the
  ## module header).
  texture = resolveTexture(texture)
  texture.internalFilter = filter
  if ready:
    texture.internalSampler = effectiveSampler(filter,
                                               texture.internalWrap)
    registerTextureId(texture)
proc SetTextureFilter*(texture: var Texture2D, filter: TextureFilter) =
  SetTextureFilter(texture, filter.ord)
proc SetTextureWrap*(texture: var Texture2D, wrap: int) =
  texture = resolveTexture(texture)
  texture.internalWrap = wrap
  if ready:
    texture.internalSampler = effectiveSampler(texture.internalFilter,
                                               wrap)
    registerTextureId(texture)
proc SetTextureWrap*(texture: var Texture2D, wrap: TextureWrap) =
  SetTextureWrap(texture, wrap.ord)

# ----------------------------------------------------------------- drawing
proc emitTexQuad(texture: Texture2D, corners: array[4, Vector2],
                 u0, v0, u1, v1: float32, tint: Color) =
  ## corners in perimeter order: top-left, top-right, bottom-right,
  ## bottom-left (already transformed).
  batchBegin(pkTri, tkColor, texture.internalTex,
             texture.internalSampler)
  vert2d(corners[0], tint, vec2(u0, v0))
  vert2d(corners[1], tint, vec2(u1, v0))
  vert2d(corners[2], tint, vec2(u1, v1))
  vert2d(corners[0], tint, vec2(u0, v0))
  vert2d(corners[2], tint, vec2(u1, v1))
  vert2d(corners[3], tint, vec2(u0, v1))

proc drawTexQuad(textureIn: Texture2D, source, dest: Rectangle,
                 origin: Vector2, rotation: float32, tint: Color) =
  let texture = resolveTexture(textureIn)
  if texture.internalTex == nil: return
  var src = source
  var dst = dest
  # negative source width/height = mirroring (raylib semantics).
  var flipX = false
  var flipY = false
  if src.width < 0:
    flipX = true
    src.x += src.width
    src.width = -src.width
  if src.height < 0:
    flipY = true
    src.y += src.height
    src.height = -src.height
  if dst.width < 0:
    flipX = not flipX
    dst.width = -dst.width
  if dst.height < 0:
    flipY = not flipY
    dst.height = -dst.height
  let tw = texture.width.float32
  let th = texture.height.float32
  var u0 = src.x / tw
  var u1 = (src.x + src.width) / tw
  var v0 = src.y / th
  var v1 = (src.y + src.height) / th
  if flipX: swap(u0, u1)
  if flipY: swap(v0, v1)
  let a = rotation * DEG2RAD
  let ca = cos(a); let sa = sin(a)
  proc rot(p: Vector2): Vector2 =
    let dx = p.x - origin.x
    let dy = p.y - origin.y
    vec2(dst.x + ca * dx - sa * dy, dst.y + sa * dx + ca * dy)
  emitTexQuad(texture,
    [rot(vec2(0, 0)), rot(vec2(dst.width, 0)),
     rot(vec2(dst.width, dst.height)), rot(vec2(0, dst.height))],
    u0, v0, u1, v1, tint)

proc DrawTexture*(texture: Texture2D, posX, posY: int, tint: Color) =
  drawTexQuad(texture,
    rect(0, 0, texture.width.float32, texture.height.float32),
    rect(posX.float32, posY.float32, texture.width.float32,
         texture.height.float32), vec2(0, 0), 0, tint)
proc DrawTextureV*(texture: Texture2D, position: Vector2, tint: Color) =
  drawTexQuad(texture,
    rect(0, 0, texture.width.float32, texture.height.float32),
    rect(position.x, position.y, texture.width.float32,
         texture.height.float32), vec2(0, 0), 0, tint)
proc DrawTextureEx*(texture: Texture2D, position: Vector2,
                    rotation, scale: float32, tint: Color) =
  drawTexQuad(texture,
    rect(0, 0, texture.width.float32, texture.height.float32),
    rect(position.x, position.y, texture.width.float32 * scale,
         texture.height.float32 * scale), vec2(0, 0), rotation, tint)
proc DrawTextureRec*(texture: Texture2D, source: Rectangle,
                     position: Vector2, tint: Color) =
  drawTexQuad(texture, source,
    rect(position.x, position.y, abs(source.width), abs(source.height)),
    vec2(0, 0), 0, tint)
proc DrawTexturePro*(texture: Texture2D, source, dest: Rectangle,
                     origin: Vector2, rotation: float32, tint: Color) =
  drawTexQuad(texture, source, dest, origin, rotation, tint)

proc DrawTextureNPatch*(texture: Texture2D, nPatchInfo: NPatchInfo,
                        dest: Rectangle, origin: Vector2,
                        rotation: float32, tint: Color) =
  ## Nine-patch (or three-patch vertical/horizontal): corners keep
  ## their size, edges/center stretch. When dest is smaller than the
  ## borders, borders shrink proportionally.
  let texture = resolveTexture(texture)
  if texture.internalTex == nil: return
  let src = nPatchInfo.source
  let layout = nPatchInfo.layout
  # source segments [start, size] along each axis
  var srcX: seq[tuple[start, size: float32]]
  var srcY: seq[tuple[start, size: float32]]
  var dstX: seq[tuple[start, size: float32]]
  var dstY: seq[tuple[start, size: float32]]
  proc segments(srcStart, srcSize, destSize: float32,
                borderA, borderB: int, threePatch: bool):
      tuple[src, dst: seq[tuple[start, size: float32]]] =
    if threePatch:
      # single segment: whole source stretched over whole dest
      return (@[(srcStart, srcSize)], @[(0.0'f32, destSize)])
    var a = borderA.float32
    var b = borderB.float32
    if a + b > destSize and a + b > 0:
      let scale = destSize / (a + b)
      a *= scale
      b *= scale
    let center = max(destSize - a - b, 0.0'f32)
    result.src = @[(srcStart, borderA.float32),
                   (srcStart + borderA.float32,
                    srcSize - borderA.float32 - borderB.float32),
                   (srcStart + srcSize - borderB.float32,
                    borderB.float32)]
    result.dst = @[(0.0'f32, a), (a, center), (a + center, b)]
  let segX = segments(src.x, src.width, dest.width,
                      nPatchInfo.left, nPatchInfo.right,
                      layout == NPATCH_THREE_PATCH_VERTICAL.ord)
  let segY = segments(src.y, src.height, dest.height,
                      nPatchInfo.top, nPatchInfo.bottom,
                      layout == NPATCH_THREE_PATCH_HORIZONTAL.ord)
  srcX = segX.src; dstX = segX.dst
  srcY = segY.src; dstY = segY.dst
  let tw = texture.width.float32
  let th = texture.height.float32
  let a = rotation * DEG2RAD
  let ca = cos(a); let sa = sin(a)
  proc rot(p: Vector2): Vector2 =
    let dx = p.x - origin.x
    let dy = p.y - origin.y
    vec2(dest.x + ca * dx - sa * dy, dest.y + sa * dx + ca * dy)
  for j in 0 ..< srcY.len:
    for i in 0 ..< srcX.len:
      if srcX[i].size <= 0 or srcY[j].size <= 0 or
         dstX[i].size <= 0 or dstY[j].size <= 0:
        continue
      let dx0 = dstX[i].start
      let dy0 = dstY[j].start
      let dx1 = dx0 + dstX[i].size
      let dy1 = dy0 + dstY[j].size
      emitTexQuad(texture,
        [rot(vec2(dx0, dy0)), rot(vec2(dx1, dy0)),
         rot(vec2(dx1, dy1)), rot(vec2(dx0, dy1))],
        srcX[i].start / tw, srcY[j].start / th,
        (srcX[i].start + srcX[i].size) / tw,
        (srcY[j].start + srcY[j].size) / th, tint)
