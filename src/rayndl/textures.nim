## textures.nim — GPU textures, raylib API (module: textures, GPU
## half; CPU images live in images.nim).
##
## Internal storage is always R8G8B8A8_UNORM for uncompressed images
## (converted on upload, whatever the source PixelFormat), so every
## texture samples the same way in the batch shader; `texture.format`
## still reports the source format and UpdateTexture expects pixels
## in that format. Compressed images (DXT/BC incl. BC7, every 2D
## ASTC footprint) upload raw, mip chain included, when the driver
## supports the format — load them from .astc/.ktx/.ktx2 files via
## LoadImage/LoadTexture (images.nim). ETC/PVRT have no SDL_GPU
## equivalent, and a GPU without ASTC (most desktop D3D/Vulkan)
## cannot sample ASTC blocks: both fail with a clear log message,
## except that an ASTC image made only of constant-color
## (void-extent) blocks is CPU-decoded to RGBA8 as a fallback.
## There is no full ASTC software decoder and no ASTC encoding at
## load time; bake the format your target GPU supports (ASTC on
## mobile, BC7/DXT on desktop) into a .ktx offline. Mipmaps for
## compressed textures must be baked into that file too:
## GenTextureMipmaps cannot generate into block-compressed
## textures (no color-target/blit destination), it only works on
## uncompressed textures, via GPU blit + SDL_GenerateMipmaps.
##
## SetTextureFilter anisotropic modes request maxAnisotropy
## 4/8/16, but the device is created with the optional
## anisotropy feature disabled (backend.nim createDevice, for the
## Galaxy A17's Mali-G57 MC2) — and SDL *asserts* (it does not fail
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
# The bindings type GPUSampler as an object; declare the pointer
# version, as backend.nim does.
when defined(emscripten):
  proc createSamplerPtr(device: GPUDevice,
                      info: ptr GPUSamplerCreateInfo): pointer
    {.importc: "SDL_CreateGPUSampler", cdecl.}
else:
  proc createSamplerPtr(device: GPUDevice,
                      info: ptr GPUSamplerCreateInfo): pointer
    {.importc: "SDL_CreateGPUSampler", cdecl, dynlib: LibName.}
var samplerCache: seq[tuple[filter, wrap: int, sampler: pointer]]
proc effectiveSampler(filter, wrap: int): pointer =
  ## Sampler for a raylib filter/wrap pair, cached. Two things
  ## backend.samplerFor cannot do: never ask SDL for anisotropy the
  ## device was created without (that is an SDL assertion failure,
  ## not an error return — verified headless on SwiftShader), and
  ## set maxLod. samplerFor leaves maxLod at 0, which clamps every
  ## sample to the base level and makes mipmaps dead weight
  ## (verified: a baked ASTC chain and a generated checkerboard
  ## chain both sampled level 0 when minified). Trilinear and
  ## anisotropic modes get maxLod 32; point/bilinear keep maxLod 0,
  ## matching raylib's non-mipmapped min filters. The same maxLod
  ## fix is still needed in backend.samplerFor and rlgl's sampler
  ## creation for shapes/text/vr/rlgl textures.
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
  for entry in samplerCache:
    if entry.filter == f and entry.wrap == wrap:
      return entry.sampler
  let lin = f != TEXTURE_FILTER_POINT.ord
  let addrMode = case wrap
    of TEXTURE_WRAP_CLAMP.ord: GPU_SAMPLERADDRESSMODE_CLAMP_TO_EDGE
    of TEXTURE_WRAP_MIRROR_REPEAT.ord, TEXTURE_WRAP_MIRROR_CLAMP.ord:
      GPU_SAMPLERADDRESSMODE_MIRRORED_REPEAT
    else: GPU_SAMPLERADDRESSMODE_REPEAT
  let aniso = anisotropySupported and
              f >= TEXTURE_FILTER_ANISOTROPIC_4X.ord
  var info = GPUSamplerCreateInfo(
    minFilter: if lin: GPU_FILTER_LINEAR else: GPU_FILTER_NEAREST,
    magFilter: if lin: GPU_FILTER_LINEAR else: GPU_FILTER_NEAREST,
    mipmapMode: if f >= TEXTURE_FILTER_TRILINEAR.ord:
        GPU_SAMPLERMIPMAPMODE_LINEAR else: GPU_SAMPLERMIPMAPMODE_NEAREST,
    addressModeU: addrMode, addressModeV: addrMode,
    addressModeW: addrMode,
    maxAnisotropy: (if aniso:
        case f
        of TEXTURE_FILTER_ANISOTROPIC_4X.ord: 4.0'f32
        of TEXTURE_FILTER_ANISOTROPIC_8X.ord: 8.0'f32
        else: 16.0'f32
      else: 1.0'f32),
    minLod: 0,
    maxLod: if f >= TEXTURE_FILTER_TRILINEAR.ord: 32.0'f32
            else: 0.0'f32,
    enableAnisotropy: aniso)
  result = createSamplerPtr(device, addr info)
  if result == nil and info.enableAnisotropy:
    info.enableAnisotropy = false
    info.maxAnisotropy = 1
    result = createSamplerPtr(device, addr info)
  samplerCache.add((f, wrap, result))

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
               layer, level: int, x: int = 0, y: int = 0) =
  ## Upload an exact byte count (compressed blocks). pixelsPerRow is
  ## in texels; for block formats SDL expects the block-row texel
  ## count, which for a full level equals w. x/y must be aligned to
  ## the block footprint (checked by the caller).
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
    x: x.uint32, y: y.uint32, w: w.uint32, h: h.uint32, d: 1)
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
  result.internalSampler = effectiveSampler(result.internalFilter,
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
  of PIXELFORMAT_COMPRESSED_BC7_RGBA: GPU_TEXTUREFORMAT_BC7_RGBA_UNORM
  of PIXELFORMAT_COMPRESSED_ASTC_4x4_RGBA:
    GPU_TEXTUREFORMAT_ASTC_4x4_UNORM
  of PIXELFORMAT_COMPRESSED_ASTC_5x4_RGBA:
    GPU_TEXTUREFORMAT_ASTC_5x4_UNORM
  of PIXELFORMAT_COMPRESSED_ASTC_5x5_RGBA:
    GPU_TEXTUREFORMAT_ASTC_5x5_UNORM
  of PIXELFORMAT_COMPRESSED_ASTC_6x5_RGBA:
    GPU_TEXTUREFORMAT_ASTC_6x5_UNORM
  of PIXELFORMAT_COMPRESSED_ASTC_6x6_RGBA:
    GPU_TEXTUREFORMAT_ASTC_6x6_UNORM
  of PIXELFORMAT_COMPRESSED_ASTC_8x5_RGBA:
    GPU_TEXTUREFORMAT_ASTC_8x5_UNORM
  of PIXELFORMAT_COMPRESSED_ASTC_8x6_RGBA:
    GPU_TEXTUREFORMAT_ASTC_8x6_UNORM
  of PIXELFORMAT_COMPRESSED_ASTC_8x8_RGBA:
    GPU_TEXTUREFORMAT_ASTC_8x8_UNORM
  of PIXELFORMAT_COMPRESSED_ASTC_10x5_RGBA:
    GPU_TEXTUREFORMAT_ASTC_10x5_UNORM
  of PIXELFORMAT_COMPRESSED_ASTC_10x6_RGBA:
    GPU_TEXTUREFORMAT_ASTC_10x6_UNORM
  of PIXELFORMAT_COMPRESSED_ASTC_10x8_RGBA:
    GPU_TEXTUREFORMAT_ASTC_10x8_UNORM
  of PIXELFORMAT_COMPRESSED_ASTC_10x10_RGBA:
    GPU_TEXTUREFORMAT_ASTC_10x10_UNORM
  of PIXELFORMAT_COMPRESSED_ASTC_12x10_RGBA:
    GPU_TEXTUREFORMAT_ASTC_12x10_UNORM
  of PIXELFORMAT_COMPRESSED_ASTC_12x12_RGBA:
    GPU_TEXTUREFORMAT_ASTC_12x12_UNORM
  else: GPU_TEXTUREFORMAT_INVALID
  # ETC1/ETC2/PVRT fall through: SDL_GPU has no such format, even
  # on GPUs (Mali) whose Vulkan driver supports ETC2 natively.

proc GenTextureMipmaps*(texture: var Texture2D) # forward (below)

proc LoadTextureFromImage*(image: Image): Texture2D =
  ## Upload an image, mip chain included. Compressed images upload
  ## raw when the GPU supports the format; when it does not, an
  ## ASTC image of constant-color blocks falls back to a CPU
  ## decode (texture.format becomes RGBA8), anything else fails
  ## with a log message naming the format.
  if not IsImageValid(image) or not ready:
    if not ready:
      logMsg("LoadTextureFromImage: no window/GPU yet")
    return Texture2D()
  let maxLevels = maxMipLevels(image.width, image.height)
  let levels = clamp(max(image.mipmaps, 1), 1, maxLevels)
  if image.mipmaps > levels:
    logMsg("LoadTextureFromImage: clamping mipmaps " &
           $image.mipmaps & " to " & $levels & " for " &
           $image.width & "x" & $image.height)
  if image.data.len < mipLevelOffset(image, levels):
    logMsg("LoadTextureFromImage: image data truncated for " &
           $levels & " mip levels")
    return Texture2D()
  if isCompressedFormat(image.format):
    let gpuFormat = compressedGpuFormat(image.format)
    if gpuFormat == GPU_TEXTUREFORMAT_INVALID or
       not gpuTextureSupportsFormat(device, gpuFormat,
             GPU_TEXTURETYPE_2D, GPU_TEXTUREUSAGE_SAMPLER.uint32):
      let bs = astcBlockSize(image.format)
      if bs.w > 0:
        var decoded = decodeAstcConstantBlocks(image)
        if IsImageValid(decoded):
          logMsg("LoadTextureFromImage: GPU has no ASTC " & $bs.w &
                 "x" & $bs.h & " support; constant-color blocks " &
                 "CPU-decoded to RGBA8")
          result = LoadTextureFromImage(decoded)
          if levels > 1 and result.internalTex != nil:
            GenTextureMipmaps(result)
          return
      logMsg("LoadTextureFromImage: compressed format " &
             $image.format &
             (if bs.w > 0: " (ASTC " & $bs.w & "x" & $bs.h & ")"
              else: "") &
             " not supported by this GPU/SDL_GPU; bake a format " &
             "it supports (ASTC on mobile, BC7/DXT on desktop) " &
             "into a .ktx, or load the image uncompressed")
      return Texture2D()
    result = makeTexture(image.width, image.height,
      GPU_TEXTUREUSAGE_SAMPLER.uint32, levels, gpuFormat)
    if result.internalTex == nil: return Texture2D()
    result.format = image.format
    # Only DXT1_RGB is provably opaque among compressed formats
    # (the rest carry alpha we do not decode to check).
    result.internalOpaque =
      image.format == PIXELFORMAT_COMPRESSED_DXT1_RGB.ord
    setTextureOpaque(result.id, result.internalOpaque)
    for level in 0 ..< levels:
      let lw = max(image.width shr level, 1)
      let lh = max(image.height shr level, 1)
      let size = GetPixelDataSize(lw, lh, image.format)
      let off = mipLevelOffset(image, level)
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
    var levelImage = Image(width: lw, height: lh, mipmaps: 1,
                           format: image.format)
    levelImage.data = image.data[off ..< off + size]
    let rgba = imageToRgba8(levelImage)
    if level == 0:
      # Proven-opaque proof for FLAG_OPAQUE_NO_BLEND_HINT: every
      # base-level alpha is 255 (mip levels average alphas, so
      # they stay 255 too). Formats without alpha convert to 255.
      result.internalOpaque = rgba.len >= lw * lh * 4
      if result.internalOpaque:
        for i in 0 ..< lw * lh:
          if rgba[i * 4 + 3] != 255:
            result.internalOpaque = false
            break
      setTextureOpaque(result.id, result.internalOpaque)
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
  ## Check whether a texture is loaded on the GPU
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

proc loadShadowRenderTexture*(width, height: int): RenderTexture2D =
  ## Internal (lights): render texture whose color is R16_UNORM
  ## when supported as color target + sampler (the shadow map
  ## stores depth in the red channel only). 16 bits are not a
  ## luxury: a spot shadow is perspective depth, and with
  ## near/far 0.25/30 almost the whole 3-10 m band collapses
  ## into a handful of R8 levels, which showed up as striped
  ## acne lines in the flashlight cone on the Galaxy A17.
  ## Falls back to R8, then RGBA8. Same depth attachment as
  ## LoadRenderTexture.
  let usage = GPU_TEXTUREUSAGE_COLOR_TARGET.uint32 or
              GPU_TEXTUREUSAGE_SAMPLER.uint32
  result.id = nextTexId
  inc nextTexId
  for format in [GPU_TEXTUREFORMAT_R16_UNORM,
                 GPU_TEXTUREFORMAT_R8_UNORM,
                 GPU_TEXTUREFORMAT_R8G8B8A8_UNORM]:
    if not gpuTextureSupportsFormat(device, format,
        GPU_TEXTURETYPE_2D, usage.GPUTextureUsageFlags):
      continue
    result.texture = makeTexture(width, height, usage,
                                 format = format)
    if result.texture.internalTex != nil: break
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
  ## Check whether a render texture is loaded on the GPU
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
  # New pixels are unproven: drop the opaque proof for every
  # copy of this texture id.
  setTextureOpaque(texture.id, false)
  let x = clamp(rec.x.int, 0, texture.width)
  let y = clamp(rec.y.int, 0, texture.height)
  let w = clamp(rec.width.int, 0, texture.width - x)
  let h = clamp(rec.height.int, 0, texture.height - y)
  if w <= 0 or h <= 0: return
  if isCompressedFormat(texture.format):
    # Block uploads must start on a block boundary.
    let bs = astcBlockSize(texture.format)
    let (bw, bh) = if bs.w > 0: bs else: (4, 4)
    if x mod bw != 0 or y mod bh != 0:
      logMsg("UpdateTextureRec: compressed update at " & $x & "," &
             $y & " is not aligned to the " & $bw & "x" & $bh &
             " block footprint")
      return
    let size = min(GetPixelDataSize(w, h, texture.format), pixels.len)
    uploadRaw(cast[GPUTexture](texture.internalTex),
              unsafeAddr pixels[0], size, w, h, 0, 0, x, y)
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

proc downloadRegion(tex: pointer, w, h, bpp: int): seq[uint8] =
  ## Synchronous download of a texture's base level with an
  ## explicit bytes-per-pixel (backend.downloadPixels is RGBA8).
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

proc boxDownsample(src: openArray[uint8], w, h, bpp: int):
    tuple[data: seq[uint8], w, h: int] =
  ## One mip level from the previous: 2x2 box average with edge
  ## replication, same rule as ImageMipmaps (CPU fallback path).
  result.w = max(w div 2, 1)
  result.h = max(h div 2, 1)
  result.data = newSeq[uint8](result.w * result.h * bpp)
  for y in 0 ..< result.h:
    for x in 0 ..< result.w:
      for ch in 0 ..< bpp:
        var acc = 0
        for dy in 0 .. 1:
          let sy = min(y * 2 + dy, h - 1)
          for dx in 0 .. 1:
            let sx = min(x * 2 + dx, w - 1)
            acc += src[(sy * w + sx) * bpp + ch].int
        result.data[(y * result.w + x) * bpp + ch] =
          uint8((acc + 2) div 4)

proc GenTextureMipmaps*(texture: var Texture2D) =
  ## Generate the full mip chain. SDL_GPU textures are immutable,
  ## so the texture is recreated with all levels (same id, filter,
  ## wrap and format fields), the base level is blitted across on
  ## the GPU and SDL_GenerateMipmapsForGPUTexture fills the rest;
  ## when the internal format cannot be a color target, the chain
  ## is box-filtered on the CPU and uploaded level by level.
  ## Call outside BeginDrawing/EndDrawing. Not for render/depth/
  ## cubemap textures, and not for compressed textures: block
  ## formats have no color-target/blit destination, so their mip
  ## chain must be baked into the .ktx file (a compressed texture
  ## that already has the full chain is a no-op). Neither path is
  ## sRGB- or alpha-weighted, matching raylib/SDL behavior.
  texture = resolveTexture(texture)
  if texture.internalTex == nil or not ready: return
  if inFrame:
    logMsg("GenTextureMipmaps: call outside BeginDrawing/EndDrawing")
    return
  let reg = resolveTextureId(texture.id)
  if reg.tex == texture.internalTex and (reg.isDepth or reg.isCube):
    logMsg("GenTextureMipmaps: not supported for depth/cubemap " &
           "textures")
    return
  let levels = maxMipLevels(texture.width, texture.height)
  if levels == 1:
    texture.mipmaps = 1
    return
  if isCompressedFormat(texture.format):
    if texture.mipmaps >= levels: return
    logMsg("GenTextureMipmaps: cannot generate mipmaps for " &
           "compressed format " & $texture.format & " (" &
           $texture.mipmaps & " of " & $levels &
           " levels); bake the chain into the .ktx file")
    return
  let gpuFormat = if reg.tex == texture.internalTex and
                     reg.gpuFormat != GPU_TEXTUREFORMAT_INVALID:
                    reg.gpuFormat
                  else: GPU_TEXTUREFORMAT_R8G8B8A8_UNORM
  let bpp = case gpuFormat
    of GPU_TEXTUREFORMAT_R8_UNORM: 1
    of GPU_TEXTUREFORMAT_R8G8B8A8_UNORM: 4
    else: 0
  if bpp == 0:
    logMsg("GenTextureMipmaps: unsupported internal format " &
           $gpuFormat)
    return
  let canColorTarget = gpuTextureSupportsFormat(device, gpuFormat,
    GPU_TEXTURETYPE_2D, GPU_TEXTUREUSAGE_SAMPLER.uint32 or
    GPU_TEXTUREUSAGE_COLOR_TARGET.uint32)
  let oldTex = texture.internalTex
  let keepId = texture.id
  let keepFormat = texture.format
  let keepFilter = texture.internalFilter
  let keepWrap = texture.internalWrap
  var fresh = makeTexture(texture.width, texture.height,
    GPU_TEXTUREUSAGE_SAMPLER.uint32 or
    (if canColorTarget: GPU_TEXTUREUSAGE_COLOR_TARGET.uint32 else: 0),
    levels, gpuFormat)
  if fresh.internalTex == nil:
    logMsg("GenTextureMipmaps: could not recreate texture")
    return
  if canColorTarget:
    # GPU path: blit the base level, generate the chain, one
    # command buffer, no CPU round-trip.
    let c = acquireGPUCommandBuffer(device)
    var blit: GPUBlitInfo
    blit.source = GPUBlitRegion(
      texture: cast[ptr GPUTexture](oldTex),
      w: texture.width.uint32, h: texture.height.uint32)
    blit.destination = GPUBlitRegion(
      texture: cast[ptr GPUTexture](fresh.internalTex),
      w: texture.width.uint32, h: texture.height.uint32)
    blit.loadOp = GPU_LOADOP_DONT_CARE
    blit.filter = GPU_FILTER_NEAREST
    blitGPUTexture(c, addr blit)
    generateMipmapsForGPUTexture(c,
      cast[GPUTexture](fresh.internalTex))
    discard submitGPUCommandBuffer(c)
  else:
    # CPU fallback: download once, box-filter, upload each level.
    logMsg("GenTextureMipmaps: format cannot be a color target, " &
           "generating mipmaps on the CPU")
    var pixels = downloadRegion(oldTex, texture.width,
                                texture.height, bpp)
    if pixels.len == 0:
      unregisterTextureId(fresh.id, fresh.internalTex)
      releaseGPUTexture(device, cast[GPUTexture](fresh.internalTex))
      logMsg("GenTextureMipmaps: base level download failed")
      return
    uploadRegion(cast[GPUTexture](fresh.internalTex),
                 unsafeAddr pixels[0], 0, 0, texture.width,
                 texture.height, 0, 0, bpp)
    var (lw, lh) = (texture.width, texture.height)
    for level in 1 ..< levels:
      let next = boxDownsample(pixels, lw, lh, bpp)
      pixels = next.data
      lw = next.w
      lh = next.h
      uploadRegion(cast[GPUTexture](fresh.internalTex),
                   unsafeAddr pixels[0], 0, 0, lw, lh, 0, level, bpp)
  unregisterTextureId(fresh.id, fresh.internalTex)
  releaseGPUTexture(device, cast[GPUTexture](oldTex))
  fresh.id = keepId
  fresh.format = keepFormat
  fresh.internalOpaque = texture.internalOpaque
  fresh.internalFilter = keepFilter
  fresh.internalWrap = keepWrap
  fresh.internalSampler = effectiveSampler(keepFilter, keepWrap)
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
  if not visible2dPoints(corners): return
  batchBegin(pkTri, tkColor, texture.internalTex,
             texture.internalSampler, slim = true, quad = true)
  quad2dUv(corners[0], corners[1], corners[2], corners[3], tint,
           [vec2(u0, v0), vec2(u1, v0), vec2(u1, v1), vec2(u0, v1)])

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
  block:
    let a0 = rotation * DEG2RAD
    let ca0 = cos(a0); let sa0 = sin(a0)
    proc rot0(p: Vector2): Vector2 =
      let dx = p.x - origin.x
      let dy = p.y - origin.y
      vec2(dest.x + ca0 * dx - sa0 * dy,
           dest.y + sa0 * dx + ca0 * dy)
    if not visible2dPointsPrecheck(
        [rot0(vec2(0, 0)), rot0(vec2(dest.width, 0)),
         rot0(vec2(dest.width, dest.height)),
         rot0(vec2(0, dest.height))]): return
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
