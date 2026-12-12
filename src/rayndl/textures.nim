## textures.nim — imagens (CPU) e texturas (GPU), API do raylib.
## PNG/JPG/BMP/etc. via stb_image vendorizado (dominio publico).

import std/math
import ./types
import sdl3 except Color, GamepadButton, GamepadAxis, Texture, BlendMode, PixelFormat
import ./backend

{.compile: "vendor/stb_image_impl.c".}
proc stbiLoad(filename: cstring, x, y, comp: ptr cint,
              reqComp: cint): ptr uint8 {.importc: "stbi_load", cdecl.}
proc stbiLoadFromMemory(buffer: ptr uint8, len: cint, x, y, comp: ptr cint,
                        reqComp: cint): ptr uint8
  {.importc: "stbi_load_from_memory", cdecl.}
proc stbiImageFree(p: pointer) {.importc: "stbi_image_free", cdecl.}

proc imageFromRgba(data: ptr uint8, w, h: int): Image =
  result = Image(width: w, height: h, mipmaps: 1,
                 format: PIXELFORMAT_UNCOMPRESSED_R8G8B8A8.ord)
  result.data = newSeq[uint8](w * h * 4)
  copyMem(addr result.data[0], data, w * h * 4)

proc LoadImage*(fileName: string): Image =
  var w, h, comp: cint
  let data = stbiLoad(fileName.cstring, addr w, addr h, addr comp, 4)
  if data == nil:
    logMsg("LoadImage falhou: " & fileName)
    return Image()
  result = imageFromRgba(data, w.int, h.int)
  stbiImageFree(data)

proc LoadImageFromMemory*(fileType: string, fileData: openArray[uint8]):
    Image =
  var w, h, comp: cint
  let data = stbiLoadFromMemory(unsafeAddr fileData[0], fileData.len.cint,
                                addr w, addr h, addr comp, 4)
  if data == nil: return Image()
  result = imageFromRgba(data, w.int, h.int)
  stbiImageFree(data)

proc UnloadImage*(image: var Image) =
  image.data.setLen(0)
  image.width = 0; image.height = 0
proc IsImageReady*(image: Image): bool =
  image.width > 0 and image.data.len >= image.width * image.height * 4

proc GenImageColor*(width, height: int, color: Color): Image =
  result = Image(width: width, height: height, mipmaps: 1,
                 format: PIXELFORMAT_UNCOMPRESSED_R8G8B8A8.ord)
  result.data = newSeq[uint8](width * height * 4)
  for i in 0 ..< width * height:
    result.data[i * 4] = color.r
    result.data[i * 4 + 1] = color.g
    result.data[i * 4 + 2] = color.b
    result.data[i * 4 + 3] = color.a

proc GenImageGradientLinear*(width, height, direction: int,
                             start, `end`: Color): Image =
  result = GenImageColor(width, height, start)
  for y in 0 ..< height:
    for x in 0 ..< width:
      let t = if direction == 0: x.float32 / max(width - 1, 1).float32
              else: y.float32 / max(height - 1, 1).float32
      let i = (y * width + x) * 4
      result.data[i] = uint8(start.r.float32 +
        (`end`.r.float32 - start.r.float32) * t)
      result.data[i + 1] = uint8(start.g.float32 +
        (`end`.g.float32 - start.g.float32) * t)
      result.data[i + 2] = uint8(start.b.float32 +
        (`end`.b.float32 - start.b.float32) * t)
      result.data[i + 3] = uint8(start.a.float32 +
        (`end`.a.float32 - start.a.float32) * t)

proc GenImageChecked*(width, height, checksX, checksY: int,
                      col1, col2: Color): Image =
  result = GenImageColor(width, height, col1)
  for y in 0 ..< height:
    for x in 0 ..< width:
      let cx = x * checksX div max(width, 1)
      let cy = y * checksY div max(height, 1)
      let c = if (cx + cy) mod 2 == 0: col1 else: col2
      let i = (y * width + x) * 4
      result.data[i] = c.r; result.data[i + 1] = c.g
      result.data[i + 2] = c.b; result.data[i + 3] = c.a

proc ExportImage*(image: Image, fileName: string): bool =
  savePng(fileName, image.data, image.width, image.height, false)

proc makeTexture(w, h: int, usage: uint32): Texture2D =
  let tex = createGpuTexture(w, h, GPU_TEXTUREFORMAT_R8G8B8A8_UNORM, usage)
  result = Texture2D(id: nextTexId, width: w, height: h, mipmaps: 1,
    format: PIXELFORMAT_UNCOMPRESSED_R8G8B8A8.ord,
    internalTex: cast[pointer](tex),
    internalFilter: TEXTURE_FILTER_POINT.ord,
    internalWrap: TEXTURE_WRAP_REPEAT.ord)
  inc nextTexId
  result.internalSampler = samplerFor(result.internalFilter,
                                      result.internalWrap)

proc LoadTextureFromImage*(image: Image): Texture2D =
  if not IsImageReady(image): return Texture2D()
  result = makeTexture(image.width, image.height,
                       GPU_TEXTUREUSAGE_SAMPLER.uint32)
  if result.internalTex != nil:
    uploadPixels(cast[GPUTexture](result.internalTex),
                 unsafeAddr image.data[0], image.width, image.height, 4)

proc LoadTexture*(fileName: string): Texture2D =
  var image = LoadImage(fileName)
  result = LoadTextureFromImage(image)
  UnloadImage(image)

proc UnloadTexture*(texture: Texture2D) =
  if texture.internalTex != nil:
    releaseGPUTexture(device, cast[GPUTexture](texture.internalTex))
proc IsTextureReady*(texture: Texture2D): bool =
  texture.internalTex != nil

proc SetTextureFilter*(texture: var Texture2D, filter: int) =
  texture.internalFilter = filter
  texture.internalSampler = samplerFor(filter, texture.internalWrap)
proc SetTextureFilter*(texture: var Texture2D, filter: TextureFilter) =
  SetTextureFilter(texture, filter.ord)
proc SetTextureWrap*(texture: var Texture2D, wrap: int) =
  texture.internalWrap = wrap
  texture.internalSampler = samplerFor(texture.internalFilter, wrap)
proc SetTextureWrap*(texture: var Texture2D, wrap: TextureWrap) =
  SetTextureWrap(texture, wrap.ord)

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

proc UnloadRenderTexture*(target: RenderTexture2D) =
  UnloadTexture(target.texture)
  if target.internalDepthTex != nil:
    releaseGPUTexture(device, cast[GPUTexture](target.internalDepthTex))
proc IsRenderTextureReady*(target: RenderTexture2D): bool =
  target.texture.internalTex != nil

# ------------------------------------------------------------------ desenho
proc drawTexQuad(texture: Texture2D, source, dest: Rectangle,
                 origin: Vector2, rotation: float32, tint: Color) =
  if texture.internalTex == nil: return
  var src = source
  var dst = dest
  # source com largura/altura negativa = espelhar (semantica do raylib).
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
  let p0 = rot(vec2(0, 0))
  let p1 = rot(vec2(dst.width, 0))
  let p2 = rot(vec2(dst.width, dst.height))
  let p3 = rot(vec2(0, dst.height))
  batchBegin(pkTri, tkColor, texture.internalTex, texture.internalSampler)
  vert2d(p0, tint, vec2(u0, v0))
  vert2d(p1, tint, vec2(u1, v0))
  vert2d(p2, tint, vec2(u1, v1))
  vert2d(p0, tint, vec2(u0, v0))
  vert2d(p2, tint, vec2(u1, v1))
  vert2d(p3, tint, vec2(u0, v1))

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
