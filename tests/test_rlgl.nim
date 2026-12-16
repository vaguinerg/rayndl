## test_rlgl — rlgl API pixel checks (headless Xvfb + SwiftShader
## Vulkan works: VK_ICD_FILENAMES=/opt/meta-chromium/vk_swiftshader_icd.json
## LD_LIBRARY_PATH=build/sdl-linux xvfb-run nim c -r tests/test_rlgl.nim)

import std/strformat
import rayndl
import rayndl/rlgl

var failures = 0
var checks = 0
proc check(cond: bool, name: string) =
  inc checks
  if cond:
    echo "  ok: ", name
  else:
    inc failures
    echo "  FAILED: ", name

const PureRed = Color(r: 255, g: 0, b: 0, a: 255)
const PureBlue = Color(r: 0, g: 0, b: 255, a: 255)
const PureGreen = Color(r: 0, g: 255, b: 0, a: 255)
const PureYellow = Color(r: 255, g: 255, b: 0, a: 255)
const PureMagenta = Color(r: 255, g: 0, b: 255, a: 255)
const W = 400
const H = 300

proc pixelAt(img: Image, x, y: int): Color =
  let sx = clamp(x * img.width div W, 0, img.width - 1)
  let sy = clamp(y * img.height div H, 0, img.height - 1)
  let i = (sy * img.width + sx) * 4
  Color(r: img.data[i], g: img.data[i + 1], b: img.data[i + 2],
        a: img.data[i + 3])

proc near(c, expected: Color, tol: int = 16): bool =
  abs(c.r.int - expected.r.int) <= tol and
  abs(c.g.int - expected.g.int) <= tol and
  abs(c.b.int - expected.b.int) <= tol

proc render(scene: proc()): Image =
  for frame in 0 ..< 2:
    BeginDrawing()
    ClearBackground(RAYWHITE)
    scene()
    discard LoadImageFromScreen()
    EndDrawing()
  GetScreenshotImage()

proc resetState() =
  rlDisableScissorTest()
  rlEnableBackfaceCulling()
  rlSetCullFace(RL_CULL_FACE_BACK.ord)
  rlDisableDepthTest()
  rlEnableDepthMask()
  rlEnableColorBlend()
  rlSetBlendMode(RL_BLEND_ALPHA.ord)
  rlDisableWireMode()
  rlColorMask(true, true, true, true)
  rlSetLineWidth(1)
  rlDisableTexture()
  rlDisableShader()
  rlViewport(0, 0, W, H)
  rlMatrixMode(RL_PROJECTION)
  rlLoadIdentity()
  rlOrtho(0, W.float64, H.float64, 0, 0, 1)
  rlMatrixMode(RL_MODELVIEW)
  rlLoadIdentity()
  rlColor4ub(255, 255, 255, 255)
  rlTexCoord2f(0, 0)
  rlNormal3f(0, 0, 1)

proc quad(x, y, w, h: float32) =
  ## Pixel-space quad, raylib winding (top-left first, going down).
  rlBegin(RL_QUADS)
  rlVertex2f(x, y)
  rlVertex2f(x, y + h)
  rlVertex2f(x + w, y + h)
  rlVertex2f(x + w, y)
  rlEnd()

echo "== rlgl constants / misc (no GPU) =="
check(RL_LINES == 1 and RL_TRIANGLES == 4 and RL_QUADS == 7,
      "primitive constants")
check(RL_OPENGL_43.ord == 4 and RL_LOG_NONE.ord == 7, "enum values")
check(RL_PIXELFORMAT_UNCOMPRESSED_R8G8B8A8.ord == 7 and
      RL_PIXELFORMAT_COMPRESSED_ASTC_8x8_RGBA.ord == 24,
      "pixel format enum")
check(RL_SHADER_LOC_MAP_BRDF.ord == 25 and
      RL_ATTACHMENT_DEPTH.ord == 100 and
      RL_ATTACHMENT_TEXTURE2D.ord == 100, "shader/attachment enums")
check(rlGetPixelFormatName(7) ==
      "PIXELFORMAT_UNCOMPRESSED_R8G8B8A8", "rlGetPixelFormatName")
var internal, fmt, typ: uint32
rlGetGlTextureFormats(7, internal, fmt, typ)
check(internal == 0x8058 and fmt == 0x1908 and typ == 0x1401,
      "rlGetGlTextureFormats RGBA8")

echo "== GPU =="
InitWindow(W, H, "rayndl rlgl test")
if not IsWindowReady():
  echo "  SKIP: no GPU/Vulkan driver on this machine"
  echo fmt"result: {checks - failures}/{checks} checks (no GPU)"
  quit(if failures == 0: 0 else: 1)
rlglInit(W, H)
check(rlGetVersion() == RL_OPENGL_43.ord, "rlGetVersion")
check(rlGetTextureIdDefault() != 0, "rlGetTextureIdDefault")
check(rlGetShaderIdDefault() != 0, "rlGetShaderIdDefault")
check(rlGetShaderLocsDefault() != nil, "rlGetShaderLocsDefault")
check(rlGetFramebufferWidth() == W and
      rlGetFramebufferHeight() == H, "framebuffer size")

# Immediate triangle with default (pixel) matrices + drawing order
# against regular rayndl draws.
var img = render(proc() =
  rlColor4ub(255, 0, 0, 255)
  rlBegin(RL_TRIANGLES)
  rlVertex2i(50, 250)
  rlVertex2i(350, 250)
  rlVertex2i(200, 50)
  rlEnd()
  DrawRectangle(180, 130, 40, 40, BLUE))
check(near(pixelAt(img, 200, 200), PureRed), "immediate triangle center")
check(near(pixelAt(img, 200, 150), BLUE),
      "regular draw after rlgl stays on top (flush hook)")
check(near(pixelAt(img, 20, 20), RAYWHITE), "triangle outside")

# Backface culling: clockwise (in eye space) triangle is culled.
resetState()
img = render(proc() =
  rlColor4ub(255, 0, 0, 255)
  rlBegin(RL_TRIANGLES)
  rlVertex2f(50, 250)   # bottom-left
  rlVertex2f(200, 50)   # top: CW in eye space
  rlVertex2f(350, 250)  # bottom-right
  rlEnd())
check(near(pixelAt(img, 200, 200), RAYWHITE),
      "backface culling culls CW triangle")
img = render(proc() =
  rlDisableBackfaceCulling()
  rlColor4ub(255, 0, 0, 255)
  rlBegin(RL_TRIANGLES)
  rlVertex2f(50, 250)
  rlVertex2f(200, 50)
  rlVertex2f(350, 250)
  rlEnd())
check(near(pixelAt(img, 200, 200), PureRed),
      "culling disabled draws CW triangle")

# Matrix translate + rotate through push/pop transform.
resetState()
img = render(proc() =
  rlColor4ub(0, 200, 0, 255)
  rlPushMatrix()
  rlTranslatef(200, 150, 0)
  rlRotatef(90, 0, 0, 1)
  quad(20, -10, 60, 20) # right of center; +90deg in pixel space
                        # (y down) rotates it below center
  rlPopMatrix())
check(near(pixelAt(img, 200, 200), Color(r: 0, g: 200, b: 0, a: 255)),
      "translate+rotate moves quad below center")
check(near(pixelAt(img, 260, 150), RAYWHITE),
      "rotated quad not at unrotated position")
let mv = rlGetMatrixModelview()
check(abs(mv.m0 - 1) < 0.001 and abs(mv.m5 - 1) < 0.001,
      "modelview identity after pop")
let proj = rlGetMatrixProjection()
check(abs(proj.m0 - 2.0'f32 / W.float32) < 0.0001,
      "projection is pixel ortho")

# Scissor (GL bottom-left origin): left half only.
resetState()
img = render(proc() =
  rlEnableScissorTest()
  rlScissor(0, 0, W div 2, H)
  rlColor4ub(255, 0, 0, 255)
  quad(0, 0, W.float32, H.float32)
  rlDisableScissorTest())
check(near(pixelAt(img, 50, 150), PureRed), "scissor draws inside")
check(near(pixelAt(img, 350, 150), RAYWHITE),
      "scissor does not draw outside")

# Viewport: right half only.
resetState()
img = render(proc() =
  rlViewport(W div 2, 0, W div 2, H)
  rlColor4ub(0, 0, 255, 255)
  quad(0, 0, W.float32, H.float32))
check(near(pixelAt(img, 350, 150), PureBlue), "viewport draws in rect")
check(near(pixelAt(img, 50, 150), RAYWHITE),
      "viewport does not draw outside")
resetState()

# Depth test on/off with explicit z.
proc depthScene(depthOn: bool): Image =
  resetState()
  rlMatrixMode(RL_PROJECTION)
  rlLoadIdentity()
  rlOrtho(0, W.float64, H.float64, 0, -10, 10)
  rlMatrixMode(RL_MODELVIEW)
  rlLoadIdentity()
  render(proc() =
    if depthOn: rlEnableDepthTest() else: rlDisableDepthTest()
    rlColor4ub(255, 0, 0, 255)
    rlBegin(RL_QUADS) # near (z=2)
    rlVertex3f(100, 75, 2); rlVertex3f(100, 225, 2)
    rlVertex3f(300, 225, 2); rlVertex3f(300, 75, 2)
    rlEnd()
    rlColor4ub(0, 0, 255, 255)
    rlBegin(RL_QUADS) # far (z=-2), drawn second
    rlVertex3f(100, 75, -2); rlVertex3f(100, 225, -2)
    rlVertex3f(300, 225, -2); rlVertex3f(300, 75, -2)
    rlEnd())
img = depthScene(true)
check(near(pixelAt(img, 200, 150), PureRed),
      "depth test keeps near quad")
img = depthScene(false)
check(near(pixelAt(img, 200, 150), PureBlue),
      "depth test off: later quad wins")

# Color mask + blend disable + wireframe.
resetState()
img = render(proc() =
  rlColorMask(true, false, false, true)
  rlColor4ub(255, 255, 255, 255)
  quad(0, 0, W.float32, H.float32))
let masked = pixelAt(img, 200, 150)
check(masked.r > 200 and masked.g > 200 and masked.b > 200,
      "color mask keeps green/blue from clear")
resetState()
img = render(proc() =
  rlEnableWireMode()
  rlColor4ub(255, 0, 0, 255)
  quad(100, 75, 200, 150)
  rlDisableWireMode())
check(near(pixelAt(img, 200, 74), PureRed, 40), "wireframe top edge")
check(near(pixelAt(img, 200, 150), RAYWHITE),
      "wireframe interior empty")

# Texture: load, parameters, immediate textured quad, readback.
resetState()
var texData = [255'u8, 0, 0, 255, 0, 255, 0, 255,
               0, 0, 255, 255, 255, 255, 0, 255]
let texId = rlLoadTexture(addr texData[0], 2, 2,
                          RL_PIXELFORMAT_UNCOMPRESSED_R8G8B8A8.ord, 1)
check(texId != 0, "rlLoadTexture")
rlTextureParameters(texId, RL_TEXTURE_MIN_FILTER,
                    RL_TEXTURE_FILTER_NEAREST)
rlTextureParameters(texId, RL_TEXTURE_MAG_FILTER,
                    RL_TEXTURE_FILTER_NEAREST)
rlTextureParameters(texId, RL_TEXTURE_WRAP_S, RL_TEXTURE_WRAP_CLAMP)
rlTextureParameters(texId, RL_TEXTURE_WRAP_T, RL_TEXTURE_WRAP_CLAMP)
img = render(proc() =
  rlSetTexture(texId)
  rlColor4ub(255, 255, 255, 255)
  rlBegin(RL_QUADS)
  rlTexCoord2f(0, 0); rlVertex2f(100, 75)
  rlTexCoord2f(0, 1); rlVertex2f(100, 225)
  rlTexCoord2f(1, 1); rlVertex2f(300, 225)
  rlTexCoord2f(1, 0); rlVertex2f(300, 75)
  rlEnd()
  rlSetTexture(0))
check(near(pixelAt(img, 150, 100), PureRed), "textured quad top-left")
check(near(pixelAt(img, 250, 200), PureYellow),
      "textured quad bottom-right")
var mipCount = 0
rlGenTextureMipmaps(texId, 2, 2,
                    RL_PIXELFORMAT_UNCOMPRESSED_R8G8B8A8.ord, mipCount)
check(mipCount == 2, "rlGenTextureMipmaps count")
let readBack = rlReadTexturePixels(texId, 2, 2,
                                   RL_PIXELFORMAT_UNCOMPRESSED_R8G8B8A8.ord)
check(readBack != nil, "rlReadTexturePixels")
if readBack != nil:
  let p = cast[ptr UncheckedArray[uint8]](readBack)
  check(p[0] == 255 and p[1] == 0 and p[2] == 0,
        "readback first pixel red")
  MemFree(readBack)

# Custom render batch.
resetState()
let batch = rlLoadRenderBatch(1, 64)
check(batch.bufferCount == 1 and
      batch.vertexBuffer[0].elementCount == 64, "rlLoadRenderBatch")
img = render(proc() =
  rlSetRenderBatchActive(batch)
  rlColor4ub(255, 0, 255, 255)
  quad(150, 100, 100, 100)
  rlSetRenderBatchActive(nil))
check(near(pixelAt(img, 200, 150), PureMagenta), "custom render batch")
check(not rlCheckRenderBatchLimit(4), "rlCheckRenderBatchLimit")
rlUnloadRenderBatch(batch)

# Vertex buffer + VAO draw (positions + colors), elements, instanced.
resetState()
var positions = [100'f32, 225, 0, 300, 225, 0, 200, 75, 0]
var colors = [255'u8, 0, 0, 255, 0, 255, 0, 255, 0, 0, 255, 255]
let posVbo = rlLoadVertexBuffer(addr positions[0],
                                positions.len * 4, false)
let colVbo = rlLoadVertexBuffer(addr colors[0], colors.len, false)
check(posVbo != 0 and colVbo != 0, "rlLoadVertexBuffer")
let vao = rlLoadVertexArray()
check(rlEnableVertexArray(vao), "rlEnableVertexArray")
rlEnableVertexBuffer(posVbo)
rlSetVertexAttribute(0, 3, RL_FLOAT, false, 0, 0)
rlEnableVertexAttribute(0)
rlEnableVertexBuffer(colVbo)
rlSetVertexAttribute(3, 4, RL_UNSIGNED_BYTE, true, 0, 0)
rlEnableVertexAttribute(3)
rlDisableVertexBuffer()
img = render(proc() =
  rlDrawVertexArray(0, 3))
let center = pixelAt(img, 200, 175)
check(center.r > 40 and center.g > 40 and center.b > 40,
      "vertex buffer triangle interpolated color: " & $center)
var indices = [0'u16, 1, 2]
let elemVbo = rlLoadVertexBufferElement(addr indices[0], 6, false)
rlEnableVertexBufferElement(elemVbo)
img = render(proc() =
  rlDrawVertexArrayElements(0, 3, nil)
  rlDrawVertexArrayInstanced(0, 3, 2)
  rlDrawVertexArrayElementsInstanced(0, 3, nil, 2))
check(pixelAt(img, 200, 175).r > 40, "element/instanced draws")
rlDisableVertexArray()
rlUnloadVertexArray(vao)
rlUnloadVertexBuffer(posVbo)
rlUnloadVertexBuffer(colVbo)
rlUnloadVertexBuffer(elemVbo)

# Framebuffer: render into it, blit to screen, sample as texture.
resetState()
let fbTex = rlLoadTexture(nil, 100, 100,
                          RL_PIXELFORMAT_UNCOMPRESSED_R8G8B8A8.ord, 1)
let fbDepth = rlLoadTextureDepth(100, 100, true)
let fbo = rlLoadFramebuffer()
rlFramebufferAttach(fbo, fbTex, RL_ATTACHMENT_COLOR_CHANNEL0.ord,
                    RL_ATTACHMENT_TEXTURE2D.ord, 0)
rlFramebufferAttach(fbo, fbDepth, RL_ATTACHMENT_DEPTH.ord,
                    RL_ATTACHMENT_RENDERBUFFER.ord, 0)
check(rlFramebufferComplete(fbo), "rlFramebufferComplete")
for frame in 0 ..< 2:
  BeginDrawing()
  ClearBackground(RAYWHITE)
  rlEnableFramebuffer(fbo)
  check(rlGetActiveFramebuffer() == fbo, "rlGetActiveFramebuffer")
  rlClearColor(0, 200, 0, 255)
  rlClearScreenBuffers()
  rlColor4ub(255, 0, 0, 255)
  quad(0, 0, 100, 50) # top half of the framebuffer
  rlDrawRenderBatchActive()
  rlDisableFramebuffer()
  rlBindFramebuffer(RL_READ_FRAMEBUFFER.uint32, fbo)
  rlBindFramebuffer(RL_DRAW_FRAMEBUFFER.uint32, 0)
  rlBlitFramebuffer(0, 0, 100, 100, 0, 0, 100, 100,
                    RL_COLOR_BUFFER_BIT)
  rlBindFramebuffer(RL_READ_FRAMEBUFFER.uint32, 0)
  discard LoadImageFromScreen()
  EndDrawing()
img = GetScreenshotImage()
check(near(pixelAt(img, 50, 225), PureRed),
      "framebuffer blit top half red")
check(near(pixelAt(img, 50, 275), Color(r: 0, g: 200, b: 0, a: 255)),
      "framebuffer blit bottom half green")
check(near(pixelAt(img, 300, 100), RAYWHITE),
      "blit does not cover whole screen")

# Graphics shader through rlgl (GLSL fragment tint).
resetState()
let fragCode = """
#version 330
in vec2 fragTexCoord;
in vec4 fragColor;
uniform sampler2D texture0;
uniform vec4 tint;
out vec4 finalColor;
void main() {
    finalColor = texture(texture0, fragTexCoord) * tint;
}
"""
let progId = rlLoadShaderCode("", fragCode)
check(progId != 0 and progId != rlGetShaderIdDefault(),
      "rlLoadShaderCode")
let tintLoc = rlGetLocationUniform(progId, "tint")
check(tintLoc >= 0, "rlGetLocationUniform tint")
img = render(proc() =
  rlEnableShader(progId)
  var tint = [0.0'f32, 1, 0, 1]
  rlSetUniform(tintLoc, addr tint[0], RL_SHADER_UNIFORM_VEC4.ord, 1)
  rlColor4ub(255, 255, 255, 255)
  quad(100, 75, 200, 150)
  rlDisableShader())
check(near(pixelAt(img, 200, 150), PureGreen, 40),
      "custom fragment shader tints green")
rlUnloadShaderProgram(progId)

# rlLoadDrawQuad fullscreen with texture.
resetState()
img = render(proc() =
  rlActiveTextureSlot(0)
  rlEnableTexture(texId)
  rlLoadDrawQuad()
  rlDisableTexture())
check(near(pixelAt(img, 50, 40), PureRed, 40), "rlLoadDrawQuad textured")

# Stereo flag + matrices.
rlEnableStereoRender()
check(rlIsStereoRenderEnabled(), "rlEnableStereoRender")
rlDisableStereoRender()
check(not rlIsStereoRenderEnabled(), "rlDisableStereoRender")
rlSetLineWidth(3)
check(rlGetLineWidth() == 3, "line width")
rlSetLineWidth(1)
rlEnableSmoothLines()
rlDisableSmoothLines()
rlEnablePointMode()
rlDisableWireMode()
rlCheckErrors()

# Compute shader: SSBO in/out + image texture + uniform.
echo "== compute =="
let computeCode = """
#version 430
layout(local_size_x = 64) in;
layout(std430, binding = 1) readonly buffer InBuf {
    float data[];
} inBuf;
layout(std430, binding = 2) buffer OutBuf {
    float data[];
} outBuf;
layout(rgba8, binding = 3) writeonly uniform image2D img;
uniform float scale;
void main() {
    uint i = gl_GlobalInvocationID.x;
    outBuf.data[i] = inBuf.data[i] * scale;
    ivec2 p = ivec2(int(i % 8u), int(i / 8u));
    imageStore(img, p, vec4(1.0, 0.0, 1.0, 1.0));
}
"""
let compStage = rlCompileShader(computeCode, RL_COMPUTE_SHADER)
check(compStage != 0, "rlCompileShader compute")
let compProg = rlLoadComputeShaderProgram(compStage)
check(compProg != 0, "rlLoadComputeShaderProgram (GLSL->SPIR-V)")
if compProg != 0:
  var input: array[64, float32]
  for i in 0 ..< 64: input[i] = i.float32
  let ssboIn = rlLoadShaderBuffer(64 * 4, addr input[0],
                                  RL_DYNAMIC_COPY)
  let ssboOut = rlLoadShaderBuffer(64 * 4, nil, RL_DYNAMIC_COPY)
  check(ssboIn != 0 and ssboOut != 0, "rlLoadShaderBuffer")
  check(rlGetShaderBufferSize(ssboOut) == 256,
        "rlGetShaderBufferSize")
  let imgTex = rlLoadTexture(nil, 8, 8,
                             RL_PIXELFORMAT_UNCOMPRESSED_R8G8B8A8.ord,
                             1)
  rlEnableShader(compProg)
  let scaleLoc = rlGetLocationUniform(compProg, "scale")
  check(scaleLoc >= 0, "compute uniform location")
  var scale = 2.5'f32
  rlSetUniform(scaleLoc, addr scale, RL_SHADER_UNIFORM_FLOAT.ord, 1)
  rlBindShaderBuffer(ssboIn, 1)
  rlBindShaderBuffer(ssboOut, 2)
  rlBindImageTexture(imgTex, 3,
                     RL_PIXELFORMAT_UNCOMPRESSED_R8G8B8A8.ord, false)
  rlComputeShaderDispatch(1, 1, 1)
  rlDisableShader()
  var output: array[64, float32]
  rlReadShaderBuffer(ssboOut, addr output[0], 64 * 4, 0)
  check(abs(output[0]) < 0.001 and abs(output[10] - 25) < 0.001 and
        abs(output[63] - 157.5) < 0.001,
        "compute SSBO result: " & $output[10] & ", " & $output[63])
  let imgPixels = rlReadTexturePixels(
    imgTex, 8, 8, RL_PIXELFORMAT_UNCOMPRESSED_R8G8B8A8.ord)
  check(imgPixels != nil, "compute image readback")
  if imgPixels != nil:
    let p = cast[ptr UncheckedArray[uint8]](imgPixels)
    check(p[0] > 200 and p[1] < 60 and p[2] > 200,
          "compute image pixel magenta")
    MemFree(imgPixels)
  # SSBO copy + update.
  let ssboCopy = rlLoadShaderBuffer(64 * 4, nil, RL_DYNAMIC_COPY)
  rlCopyShaderBuffer(ssboCopy, ssboOut, 0, 0, 64 * 4)
  var copied: array[64, float32]
  rlReadShaderBuffer(ssboCopy, addr copied[0], 64 * 4, 0)
  check(abs(copied[20] - 50) < 0.001, "rlCopyShaderBuffer")
  var patch = 99.0'f32
  rlUpdateShaderBuffer(ssboCopy, addr patch, 4, 0)
  rlReadShaderBuffer(ssboCopy, addr copied[0], 4, 0)
  check(abs(copied[0] - 99) < 0.001, "rlUpdateShaderBuffer")
  rlUnloadShaderBuffer(ssboIn)
  rlUnloadShaderBuffer(ssboOut)
  rlUnloadShaderBuffer(ssboCopy)
  rlUnloadTexture(imgTex)
  rlUnloadShaderProgram(compProg)

rlUnloadTexture(texId)
rlUnloadFramebuffer(fbo)
rlUnloadTexture(fbTex)
rlUnloadTexture(fbDepth)
rlglClose()
CloseWindow()
echo fmt"result: {checks - failures}/{checks} checks passed"
quit(if failures == 0: 0 else: 1)
