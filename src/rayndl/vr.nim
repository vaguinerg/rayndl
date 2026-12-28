## vr.nim — VR stereo simulator (raylib VrDeviceInfo/VrStereoConfig
## API) on SDL_GPU.
##
## How it renders: BeginVrStereoMode redirects drawing to an internal
## eye texture the size of the current target. While active, the
## backend duplicates every 2D/3D primitive into the left and right
## halves (3D with the per-eye projection and view offset, so there
## is real parallax; 2D duplicated without parallax, HUD-style).
## EndVrStereoMode draws the eye texture back to the original target
## through the embedded lens-distortion shader (shaders/rayndl_vr.*,
## following raylib's distortion330.fs: barrel distortion plus
## chromatic aberration, black outside the lens).
##
## Differences from raylib, by design:
## - raylib's BeginVrStereoMode only enables stereo batch rendering
##   and the distortion pass is left to the user (render texture +
##   distortion shader, as in core_vr_simulator). rayndl does both
##   steps, so the plain Begin/End pair already shows the distorted
##   side-by-side image. Users who want the raw stereo image can
##   still do it manually with config.projection/viewOffset.
## - config.projection matrices keep raylib's OpenGL clip-z values;
##   they are converted to Vulkan/Metal clip-z internally.
## - Text/texture quads go through vert2d and are duplicated per
##   eye; scissor rectangles are not eye-aware (they apply to the
##   full target), so avoid scissor inside VR mode.
## - One VR mode at a time; nesting logs an error and is ignored.

import std/math
import ./types
import sdl3 except Color, GamepadButton, GamepadAxis, Texture, BlendMode, PixelFormat
import ./backend
import ./shaders

type
  VrDeviceInfo* = object
    hResolution*: int
    vResolution*: int
    hScreenSize*: float32
    vScreenSize*: float32
    eyeToScreenDistance*: float32
    lensSeparationDistance*: float32
    interpupillaryDistance*: float32
    lensDistortionValues*: array[4, float32]
    chromaAbCorrection*: array[4, float32]

  VrStereoConfig* = object
    projection*: array[2, Matrix]
    viewOffset*: array[2, Matrix]
    leftLensCenter*: array[2, float32]
    rightLensCenter*: array[2, float32]
    leftScreenCenter*: array[2, float32]
    rightScreenCenter*: array[2, float32]
    scale*: array[2, float32]
    scaleIn*: array[2, float32]
    # rayndl internals: distortion parameters copied from the device
    # (raylib keeps them in the distortion shader uniforms instead).
    internalWarp*: array[4, float32]
    internalChroma*: array[4, float32]

proc identityMatrix(): Matrix =
  Matrix(m0: 1, m5: 1, m10: 1, m15: 1)

proc translateMatrix(x, y, z: float32): Matrix =
  result = identityMatrix()
  result.m12 = x; result.m13 = y; result.m14 = z

proc mulMatrix(a, b: Matrix): Matrix =
  ## raymath MatrixMultiply(a, b): applies a first, then b
  ## (column-major storage, result = b * a mathematically).
  let av = [a.m0, a.m1, a.m2, a.m3, a.m4, a.m5, a.m6, a.m7,
            a.m8, a.m9, a.m10, a.m11, a.m12, a.m13, a.m14, a.m15]
  let bv = [b.m0, b.m1, b.m2, b.m3, b.m4, b.m5, b.m6, b.m7,
            b.m8, b.m9, b.m10, b.m11, b.m12, b.m13, b.m14, b.m15]
  var rv: array[16, float32]
  for col in 0 ..< 4:
    for row in 0 ..< 4:
      var s = 0.0'f32
      for k in 0 ..< 4:
        s += bv[k * 4 + row] * av[col * 4 + k]
      rv[col * 4 + row] = s
  Matrix(m0: rv[0], m1: rv[1], m2: rv[2], m3: rv[3],
         m4: rv[4], m5: rv[5], m6: rv[6], m7: rv[7],
         m8: rv[8], m9: rv[9], m10: rv[10], m11: rv[11],
         m12: rv[12], m13: rv[13], m14: rv[14], m15: rv[15])

proc perspectiveMatrix(fovy, aspect, near, far: float32): Matrix =
  ## raymath MatrixPerspective (OpenGL clip-z, as raylib returns).
  let top = near * tan(fovy * 0.5'f32)
  let right = top * aspect
  result.m0 = near / right
  result.m5 = near / top
  result.m10 = -((far + near) / (far - near))
  result.m11 = -1
  result.m14 = -((far * near * 2) / (far - near))

proc LoadVrStereoConfig*(device: VrDeviceInfo): VrStereoConfig =
  ## Load VR stereo config for VR simulator device parameters.
  ## Same math as raylib's LoadVrStereoConfig.
  result.projection = [identityMatrix(), identityMatrix()]
  result.viewOffset = [identityMatrix(), identityMatrix()]
  result.internalWarp = device.lensDistortionValues
  result.internalChroma = device.chromaAbCorrection
  if result.internalWarp == [0'f32, 0, 0, 0]:
    result.internalWarp = [1'f32, 0, 0, 0]
  if result.internalChroma == [0'f32, 0, 0, 0]:
    result.internalChroma = [1'f32, 0, 1, 0]
  if device.hResolution <= 0 or device.vResolution <= 0 or
     device.hScreenSize <= 0 or device.eyeToScreenDistance <= 0:
    logMsg("LoadVrStereoConfig: incomplete device parameters, " &
           "returning identity config")
    result.leftLensCenter = [0.25'f32, 0.5]
    result.rightLensCenter = [0.75'f32, 0.5]
    result.leftScreenCenter = [0.25'f32, 0.5]
    result.rightScreenCenter = [0.75'f32, 0.5]
    result.scale = [0.25'f32, 0.5]
    result.scaleIn = [4'f32, 2]
    return
  let aspect = (device.hResolution.float32 * 0.5'f32) /
               device.vResolution.float32
  let lensShift = (device.hScreenSize * 0.25'f32 -
                   device.lensSeparationDistance * 0.5'f32) /
                  device.hScreenSize
  result.leftLensCenter = [0.25'f32 + lensShift, 0.5'f32]
  result.rightLensCenter = [0.75'f32 - lensShift, 0.5'f32]
  result.leftScreenCenter = [0.25'f32, 0.5'f32]
  result.rightScreenCenter = [0.75'f32, 0.5'f32]
  let lensRadius = abs(-1.0'f32 - 4.0'f32 * lensShift)
  let lensRadiusSq = lensRadius * lensRadius
  let k = device.lensDistortionValues
  let distortionScale = k[0] + k[1] * lensRadiusSq +
                        k[2] * lensRadiusSq * lensRadiusSq +
                        k[3] * lensRadiusSq * lensRadiusSq * lensRadiusSq
  let normScreenWidth = 0.5'f32
  let normScreenHeight = 1.0'f32
  result.scaleIn = [2.0'f32 / normScreenWidth,
                    2.0'f32 / normScreenHeight / aspect]
  result.scale = [normScreenWidth * 0.5'f32 / distortionScale,
                  normScreenHeight * 0.5'f32 * aspect / distortionScale]
  let fovy = 2.0'f32 * arctan2(device.vScreenSize * 0.5'f32 *
                               distortionScale,
                               device.eyeToScreenDistance)
  let projOffset = 4.0'f32 * lensShift
  let proj = perspectiveMatrix(fovy, aspect, cam3dNear, cam3dFar)
  # raylib: MatrixMultiply(proj, MatrixTranslate(projOffset, 0, 0))
  result.projection[0] = mulMatrix(proj,
                                   translateMatrix(projOffset, 0, 0))
  result.projection[1] = mulMatrix(proj,
                                   translateMatrix(-projOffset, 0, 0))
  result.viewOffset[0] = translateMatrix(
    device.interpupillaryDistance * 0.5'f32, 0.075'f32, 0.045'f32)
  result.viewOffset[1] = translateMatrix(
    -device.interpupillaryDistance * 0.5'f32, 0.075'f32, 0.045'f32)

# ------------------------------------------------------------- rendering
var
  eyeTex: GPUTexture
  eyeDepth: GPUTexture
  eyeW, eyeH: int
  distortionShader: CustomShader
  distortionDevice: pointer
  activeConfig: VrStereoConfig

proc toMat4(m: Matrix): Mat4 =
  [m.m0, m.m1, m.m2, m.m3, m.m4, m.m5, m.m6, m.m7,
   m.m8, m.m9, m.m10, m.m11, m.m12, m.m13, m.m14, m.m15]

proc glToClipZ(m: Mat4): Mat4 =
  ## OpenGL clip z [-w, w] -> Vulkan/Metal [0, w]:
  ## row2' = 0.5 * row2 + 0.5 * row3.
  result = m
  for col in 0 ..< 4:
    result[col * 4 + 2] = 0.5'f32 * m[col * 4 + 2] +
                          0.5'f32 * m[col * 4 + 3]

proc ensureEyeTexture(w, h: int): bool =
  if eyeTex != nil and eyeW == w and eyeH == h: return true
  if eyeTex != nil: releaseGPUTexture(device, eyeTex)
  if eyeDepth != nil: releaseGPUTexture(device, eyeDepth)
  eyeW = w; eyeH = h
  eyeTex = createGpuTexture(w, h, GPU_TEXTUREFORMAT_R8G8B8A8_UNORM,
    GPU_TEXTUREUSAGE_COLOR_TARGET.uint32 or
    GPU_TEXTUREUSAGE_SAMPLER.uint32)
  eyeDepth = createGpuTexture(w, h, depthFormat,
    GPU_TEXTUREUSAGE_DEPTH_STENCIL_TARGET.uint32)
  eyeTex != nil and eyeDepth != nil

proc ensureDistortionShader(): bool =
  if distortionShader != nil and
     distortionDevice == cast[pointer](device):
    return true
  let formats = supportedShaderFormats()
  var frag: pointer
  if (formats and (1'u32 shl 6)) != 0:
    frag = createGpuShader(vrWgsl.toOpenArrayByte(0, vrWgsl.len - 1),
                           1'u32 shl 6, true, 1, 1)
  elif (formats and (1'u32 shl 1)) != 0:
    frag = createGpuShader(
      vrSpirv.toOpenArrayByte(0, vrSpirv.len - 1),
      1'u32 shl 1, true, 1, 1)
  elif (formats and (1'u32 shl 4)) != 0:
    frag = createGpuShader(vrMsl.toOpenArrayByte(0, vrMsl.len - 1),
                           1'u32 shl 4, true, 1, 1, "main0")
  elif (formats and (1'u32 shl 3)) != 0 and vrDxil.len > 0:
    frag = createGpuShader(
      vrDxil.toOpenArrayByte(0, vrDxil.len - 1),
      1'u32 shl 3, true, 1, 1)
  if frag == nil:
    logMsg("VR distortion shader could not be created")
    return false
  distortionShader = CustomShader(
    id: 0xFFFFFF01'u32, fragShader: frag, fragSamplers: 1,
    fragUniformSize: 96, fragUniformData: newSeq[uint8](96),
    valid: true)
  distortionDevice = cast[pointer](device)
  true

proc fillDistortionUniforms(config: VrStereoConfig) =
  ## Layout shared with shaders/rayndl_vr.* (std140, 96 bytes).
  var data = distortionShader.fragUniformData
  proc putVec2(offset: int, v: array[2, float32]) =
    copyMem(addr data[offset], unsafeAddr v[0], 8)
  proc putVec4(offset: int, v: array[4, float32]) =
    copyMem(addr data[offset], unsafeAddr v[0], 16)
  putVec2(0, config.leftLensCenter)
  putVec2(8, config.rightLensCenter)
  putVec2(16, config.leftScreenCenter)
  putVec2(24, config.rightScreenCenter)
  putVec2(32, config.scale)
  putVec2(40, config.scaleIn)
  var warp = config.internalWarp
  if warp == [0'f32, 0, 0, 0]: warp = [1'f32, 0, 0, 0]
  var chroma = config.internalChroma
  if chroma == [0'f32, 0, 0, 0]: chroma = [1'f32, 0, 1, 0]
  putVec4(48, warp)
  putVec4(64, chroma)
  putVec4(80, [1'f32, 1, 1, 1]) # colDiffuse
  distortionShader.fragUniformData = data
  inc distortionShader.uniformVersion # snapshot cache invalidation

proc BeginVrStereoMode*(config: VrStereoConfig) =
  ## Begin stereo rendering: subsequent drawing goes to the internal
  ## eye texture, duplicated side-by-side per eye.
  if not ready:
    logMsg("BeginVrStereoMode before InitWindow")
    return
  if vrActive:
    logMsg("BeginVrStereoMode: already active (nesting not supported)")
    return
  let target = curTarget()
  if not ensureEyeTexture(max(target.w, 2), max(target.h, 1)):
    logMsg("BeginVrStereoMode: eye texture creation failed")
    return
  activeConfig = config
  for eye in 0 .. 1:
    vrProj[eye] = glToClipZ(toMat4(config.projection[eye]))
    vrViewOffset[eye] = toMat4(config.viewOffset[eye])
  targetStack.add Target(tex: cast[pointer](eyeTex),
    depth: cast[pointer](eyeDepth), w: eyeW, h: eyeH,
    format: GPU_TEXTUREFORMAT_R8G8B8A8_UNORM,
    samples: GPU_SAMPLECOUNT_1, isScreen: false)
  pushSegmentForTarget()
  segments[^1].doClear = true
  segments[^1].clearDepth = true
  segments[^1].clearColor = BLACK
  vrActive = true

proc EndVrStereoMode*() =
  ## End stereo rendering: draws the eye texture to the original
  ## target through the lens-distortion shader.
  if not vrActive: return
  flushVrPending()
  vrActive = false
  if targetStack.len > 0 and
     targetStack[^1].tex == cast[pointer](eyeTex):
    targetStack.setLen(targetStack.len - 1)
  pushSegmentForTarget()
  if not ensureDistortionShader():
    return
  fillDistortionUniforms(activeConfig)
  let target = curTarget()
  let prevBlend = blendMode
  let prevShader = activeShader
  let prevScissors = scissorStack
  blendMode = BLEND_ALPHA.ord
  activeShader = distortionShader
  scissorStack.setLen(0)
  batchBegin(pkTri, tkColor, cast[pointer](eyeTex),
             samplerFor(TEXTURE_FILTER_BILINEAR.ord,
                        TEXTURE_WRAP_CLAMP.ord))
  let w = target.w.float32
  let h = target.h.float32
  vertScreen(vec2(0, 0), WHITE, vec2(0, 0))
  vertScreen(vec2(w, 0), WHITE, vec2(1, 0))
  vertScreen(vec2(w, h), WHITE, vec2(1, 1))
  vertScreen(vec2(0, 0), WHITE, vec2(0, 0))
  vertScreen(vec2(w, h), WHITE, vec2(1, 1))
  vertScreen(vec2(0, h), WHITE, vec2(0, 1))
  blendMode = prevBlend
  activeShader = prevShader
  scissorStack = prevScissors

proc UnloadVrStereoConfig*(config: VrStereoConfig) =
  ## Unload VR stereo config. The config itself owns no GPU
  ## resources (the eye texture and distortion shader are shared
  ## module state, recreated on demand); unloading the active
  ## config ends VR mode first so no dangling state remains.
  if vrActive and config.projection == activeConfig.projection and
     config.leftLensCenter == activeConfig.leftLensCenter:
    EndVrStereoMode()
