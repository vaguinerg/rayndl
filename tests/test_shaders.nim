## test_shaders — custom shaders (SPIR-V + GLSL), blend modes, VR
## stereo and ClearBackground depth clearing, with pixel checks.
## Run headless like test_rayndl (Xvfb + SwiftShader Vulkan):
##   nim c -r tests/test_shaders.nim
## The GLSL checks need glslc/glslangValidator on this machine
## ($RAYNDL_GLSLC, PATH or the Android NDK shader-tools); without
## one they print SKIP, everything else still runs.

import std/[math, strformat, strutils]
import rayndl
import rayndl/customshaders
import rayndl/backend as backend
import rayndl/vr

var failures = 0
var checks = 0
proc check(cond: bool, name: string) =
  inc checks
  if cond:
    echo "  ok: ", name
  else:
    inc failures
    echo "  FAILED: ", name

echo "== GLSL transpiler (no GPU) =="
let glslFrag = """
#version 330
in vec2 fragTexCoord;
in vec4 fragColor;
uniform sampler2D texture0;
uniform vec4 colDiffuse;
uniform float amount;
out vec4 finalColor;
void main() {
    vec4 texel = texture(texture0, fragTexCoord);
    float gray = dot(texel.rgb, vec3(0.299, 0.587, 0.114));
    finalColor = mix(texel, vec4(vec3(gray), texel.a), amount) *
                 fragColor * colDiffuse;
}
"""
let msl = transpileGlslToMsl(glslFrag, true)
check(msl.contains("texture0Tex.sample(texture0Smp"),
      "GLSL->MSL texture sampling")
check(msl.contains("[[buffer(0)]]") and msl.contains("float amount"),
      "GLSL->MSL uniform block")
check(msl.contains("fragment float4 main0"), "GLSL->MSL entrypoint")
let hlsl = transpileGlslToHlsl(glslFrag, true)
check(hlsl.contains("register(t0, space2)"), "GLSL->HLSL sampler space")
check(hlsl.contains("cbuffer RayndlUniforms : register(b0, space3)"),
      "GLSL->HLSL uniform space")
check(hlsl.contains("lerp("), "GLSL->HLSL mix -> lerp")

echo "== VR config math (no GPU) =="
let device = VrDeviceInfo(
  hResolution: 2160, vResolution: 1200,
  hScreenSize: 0.133793'f32, vScreenSize: 0.0669'f32,
  eyeToScreenDistance: 0.041'f32, lensSeparationDistance: 0.07'f32,
  interpupillaryDistance: 0.07'f32,
  lensDistortionValues: [1.0'f32, 0.22, 0.24, 0.0],
  chromaAbCorrection: [0.996'f32, -0.004, 1.014, 0.0])
let vrConfig = LoadVrStereoConfig(device)
check(abs(vrConfig.leftLensCenter[0] - 0.2384'f32) < 0.001,
      "leftLensCenter x: " & $vrConfig.leftLensCenter[0])
check(abs(vrConfig.rightLensCenter[0] - 0.7616'f32) < 0.001,
      "rightLensCenter x")
check(abs(vrConfig.scaleIn[0] - 4.0'f32) < 0.001, "scaleIn x = 4")
check(vrConfig.projection[0].m8 > 0 and vrConfig.projection[1].m8 < 0,
      "per-eye projection offsets have opposite signs")
check(abs(vrConfig.viewOffset[0].m12 - 0.035'f32) < 0.0001,
      "left viewOffset x = IPD/2")

echo "== GPU =="
InitWindow(800, 450, "rayndl shader test")
if not IsWindowReady():
  echo "  SKIP: no GPU/Vulkan driver on this machine"
  echo fmt"result: {checks - failures}/{checks} checks (no GPU)"
  quit(if failures == 0: 0 else: 1)
echo "  driver SDL_GPU: ", GetGPUDriverName()

proc pixelAt(img: Image, x, y: int): Color =
  let sx = x * img.width div 800
  let sy = y * img.height div 450
  let i = (sy * img.width + sx) * 4
  Color(r: img.data[i], g: img.data[i + 1], b: img.data[i + 2],
        a: img.data[i + 3])

proc runFrame(body: proc() {.closure.}): Image =
  for frame in 0 ..< 2:
    BeginDrawing()
    body()
    discard LoadImageFromScreen()
    EndDrawing()
  GetScreenshotImage()

proc solidTexture(c: Color): Texture2D =
  var img = Image(width: 64, height: 64, mipmaps: 1,
                  format: PIXELFORMAT_UNCOMPRESSED_R8G8B8A8.ord,
                  data: newSeq[uint8](64 * 64 * 4))
  for i in 0 ..< 64 * 64:
    img.data[i * 4] = c.r; img.data[i * 4 + 1] = c.g
    img.data[i * 4 + 2] = c.b; img.data[i * 4 + 3] = c.a
  LoadTextureFromImage(img)
var whiteTex = solidTexture(WHITE)
var redTex = solidTexture(RED)
var greenTex = solidTexture(GREEN)

# Embedded SPIR-V fragment shader, generated with the NDK glslc from:
#   #version 450
#   layout(location = 0) in vec4 vColor;
#   layout(location = 1) in vec2 vUV;
#   layout(location = 0) out vec4 outColor;
#   layout(set = 2, binding = 0) uniform sampler2D texture0;
#   layout(set = 3, binding = 0) uniform Params {
#       vec4 tint; float invert; };
#   void main() {
#       vec4 c = texture(texture0, vUV) * vColor;
#       if (invert > 0.5) c.rgb = vec3(1.0) - c.rgb;
#       outColor = c * tint; }
# (glslc -fshader-stage=frag tint.frag -o tint.spv; no -O, which
# would strip the names reflection relies on.)
const tintSpirvBytes: array[1632, uint8] = [
  0x03'u8, 0x02'u8, 0x23'u8, 0x07'u8, 0x00'u8, 0x00'u8, 0x01'u8, 0x00'u8, 0x0a'u8, 0x00'u8, 0x0d'u8, 0x00'u8,
  0x3e'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x11'u8, 0x00'u8, 0x02'u8, 0x00'u8,
  0x01'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x0b'u8, 0x00'u8, 0x06'u8, 0x00'u8, 0x01'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x47'u8, 0x4c'u8, 0x53'u8, 0x4c'u8, 0x2e'u8, 0x73'u8, 0x74'u8, 0x64'u8, 0x2e'u8, 0x34'u8, 0x35'u8, 0x30'u8,
  0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x0e'u8, 0x00'u8, 0x03'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x01'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x0f'u8, 0x00'u8, 0x08'u8, 0x00'u8, 0x04'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x04'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x6d'u8, 0x61'u8, 0x69'u8, 0x6e'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x11'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x15'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x37'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x10'u8, 0x00'u8, 0x03'u8, 0x00'u8, 0x04'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x07'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x03'u8, 0x00'u8, 0x03'u8, 0x00'u8, 0x02'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0xc2'u8, 0x01'u8, 0x00'u8, 0x00'u8,
  0x04'u8, 0x00'u8, 0x0a'u8, 0x00'u8, 0x47'u8, 0x4c'u8, 0x5f'u8, 0x47'u8, 0x4f'u8, 0x4f'u8, 0x47'u8, 0x4c'u8,
  0x45'u8, 0x5f'u8, 0x63'u8, 0x70'u8, 0x70'u8, 0x5f'u8, 0x73'u8, 0x74'u8, 0x79'u8, 0x6c'u8, 0x65'u8, 0x5f'u8,
  0x6c'u8, 0x69'u8, 0x6e'u8, 0x65'u8, 0x5f'u8, 0x64'u8, 0x69'u8, 0x72'u8, 0x65'u8, 0x63'u8, 0x74'u8, 0x69'u8,
  0x76'u8, 0x65'u8, 0x00'u8, 0x00'u8, 0x04'u8, 0x00'u8, 0x08'u8, 0x00'u8, 0x47'u8, 0x4c'u8, 0x5f'u8, 0x47'u8,
  0x4f'u8, 0x4f'u8, 0x47'u8, 0x4c'u8, 0x45'u8, 0x5f'u8, 0x69'u8, 0x6e'u8, 0x63'u8, 0x6c'u8, 0x75'u8, 0x64'u8,
  0x65'u8, 0x5f'u8, 0x64'u8, 0x69'u8, 0x72'u8, 0x65'u8, 0x63'u8, 0x74'u8, 0x69'u8, 0x76'u8, 0x65'u8, 0x00'u8,
  0x05'u8, 0x00'u8, 0x04'u8, 0x00'u8, 0x04'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x6d'u8, 0x61'u8, 0x69'u8, 0x6e'u8,
  0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x05'u8, 0x00'u8, 0x03'u8, 0x00'u8, 0x09'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x63'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x05'u8, 0x00'u8, 0x05'u8, 0x00'u8, 0x0d'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x74'u8, 0x65'u8, 0x78'u8, 0x74'u8, 0x75'u8, 0x72'u8, 0x65'u8, 0x30'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x05'u8, 0x00'u8, 0x03'u8, 0x00'u8, 0x11'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x76'u8, 0x55'u8, 0x56'u8, 0x00'u8,
  0x05'u8, 0x00'u8, 0x04'u8, 0x00'u8, 0x15'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x76'u8, 0x43'u8, 0x6f'u8, 0x6c'u8,
  0x6f'u8, 0x72'u8, 0x00'u8, 0x00'u8, 0x05'u8, 0x00'u8, 0x04'u8, 0x00'u8, 0x18'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x50'u8, 0x61'u8, 0x72'u8, 0x61'u8, 0x6d'u8, 0x73'u8, 0x00'u8, 0x00'u8, 0x06'u8, 0x00'u8, 0x05'u8, 0x00'u8,
  0x18'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x74'u8, 0x69'u8, 0x6e'u8, 0x74'u8,
  0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x06'u8, 0x00'u8, 0x05'u8, 0x00'u8, 0x18'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x01'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x69'u8, 0x6e'u8, 0x76'u8, 0x65'u8, 0x72'u8, 0x74'u8, 0x00'u8, 0x00'u8,
  0x05'u8, 0x00'u8, 0x03'u8, 0x00'u8, 0x1a'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x05'u8, 0x00'u8, 0x05'u8, 0x00'u8, 0x37'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x6f'u8, 0x75'u8, 0x74'u8, 0x43'u8,
  0x6f'u8, 0x6c'u8, 0x6f'u8, 0x72'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x47'u8, 0x00'u8, 0x04'u8, 0x00'u8,
  0x0d'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x22'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x02'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x47'u8, 0x00'u8, 0x04'u8, 0x00'u8, 0x0d'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x21'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x47'u8, 0x00'u8, 0x04'u8, 0x00'u8, 0x11'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x1e'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x01'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x47'u8, 0x00'u8, 0x04'u8, 0x00'u8,
  0x15'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x1e'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x48'u8, 0x00'u8, 0x05'u8, 0x00'u8, 0x18'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x23'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x48'u8, 0x00'u8, 0x05'u8, 0x00'u8,
  0x18'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x01'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x23'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x10'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x47'u8, 0x00'u8, 0x03'u8, 0x00'u8, 0x18'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x02'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x47'u8, 0x00'u8, 0x04'u8, 0x00'u8, 0x1a'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x22'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x03'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x47'u8, 0x00'u8, 0x04'u8, 0x00'u8,
  0x1a'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x21'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x47'u8, 0x00'u8, 0x04'u8, 0x00'u8, 0x37'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x1e'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x13'u8, 0x00'u8, 0x02'u8, 0x00'u8, 0x02'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x21'u8, 0x00'u8, 0x03'u8, 0x00'u8, 0x03'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x02'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x16'u8, 0x00'u8, 0x03'u8, 0x00'u8, 0x06'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x20'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x17'u8, 0x00'u8, 0x04'u8, 0x00'u8, 0x07'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x06'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x04'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x20'u8, 0x00'u8, 0x04'u8, 0x00'u8, 0x08'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x07'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x07'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x19'u8, 0x00'u8, 0x09'u8, 0x00'u8,
  0x0a'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x06'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x01'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x01'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x1b'u8, 0x00'u8, 0x03'u8, 0x00'u8,
  0x0b'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x0a'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x20'u8, 0x00'u8, 0x04'u8, 0x00'u8,
  0x0c'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x0b'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x3b'u8, 0x00'u8, 0x04'u8, 0x00'u8, 0x0c'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x0d'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x17'u8, 0x00'u8, 0x04'u8, 0x00'u8, 0x0f'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x06'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x02'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x20'u8, 0x00'u8, 0x04'u8, 0x00'u8,
  0x10'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x01'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x0f'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x3b'u8, 0x00'u8, 0x04'u8, 0x00'u8, 0x10'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x11'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x01'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x20'u8, 0x00'u8, 0x04'u8, 0x00'u8, 0x14'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x01'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x07'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x3b'u8, 0x00'u8, 0x04'u8, 0x00'u8,
  0x14'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x15'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x01'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x1e'u8, 0x00'u8, 0x04'u8, 0x00'u8, 0x18'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x07'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x06'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x20'u8, 0x00'u8, 0x04'u8, 0x00'u8, 0x19'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x02'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x18'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x3b'u8, 0x00'u8, 0x04'u8, 0x00'u8,
  0x19'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x1a'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x02'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x15'u8, 0x00'u8, 0x04'u8, 0x00'u8, 0x1b'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x20'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x01'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x2b'u8, 0x00'u8, 0x04'u8, 0x00'u8, 0x1b'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x1c'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x01'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x20'u8, 0x00'u8, 0x04'u8, 0x00'u8,
  0x1d'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x02'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x06'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x2b'u8, 0x00'u8, 0x04'u8, 0x00'u8, 0x06'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x20'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x00'u8, 0x00'u8, 0x00'u8, 0x3f'u8, 0x14'u8, 0x00'u8, 0x02'u8, 0x00'u8, 0x21'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x17'u8, 0x00'u8, 0x04'u8, 0x00'u8, 0x25'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x06'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x03'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x2b'u8, 0x00'u8, 0x04'u8, 0x00'u8, 0x06'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x26'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x80'u8, 0x3f'u8, 0x2c'u8, 0x00'u8, 0x06'u8, 0x00'u8,
  0x25'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x27'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x26'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x26'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x26'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x15'u8, 0x00'u8, 0x04'u8, 0x00'u8,
  0x2b'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x20'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x2b'u8, 0x00'u8, 0x04'u8, 0x00'u8, 0x2b'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x2c'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x20'u8, 0x00'u8, 0x04'u8, 0x00'u8, 0x2d'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x07'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x06'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x2b'u8, 0x00'u8, 0x04'u8, 0x00'u8,
  0x2b'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x30'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x01'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x2b'u8, 0x00'u8, 0x04'u8, 0x00'u8, 0x2b'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x33'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x02'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x20'u8, 0x00'u8, 0x04'u8, 0x00'u8, 0x36'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x03'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x07'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x3b'u8, 0x00'u8, 0x04'u8, 0x00'u8,
  0x36'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x37'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x03'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x2b'u8, 0x00'u8, 0x04'u8, 0x00'u8, 0x1b'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x39'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x20'u8, 0x00'u8, 0x04'u8, 0x00'u8, 0x3a'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x02'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x07'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x36'u8, 0x00'u8, 0x05'u8, 0x00'u8,
  0x02'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x04'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x03'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0xf8'u8, 0x00'u8, 0x02'u8, 0x00'u8, 0x05'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x3b'u8, 0x00'u8, 0x04'u8, 0x00'u8, 0x08'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x09'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x07'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x3d'u8, 0x00'u8, 0x04'u8, 0x00'u8, 0x0b'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x0e'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x0d'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x3d'u8, 0x00'u8, 0x04'u8, 0x00'u8,
  0x0f'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x12'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x11'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x57'u8, 0x00'u8, 0x05'u8, 0x00'u8, 0x07'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x13'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x0e'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x12'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x3d'u8, 0x00'u8, 0x04'u8, 0x00'u8,
  0x07'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x16'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x15'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x85'u8, 0x00'u8, 0x05'u8, 0x00'u8, 0x07'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x17'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x13'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x16'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x3e'u8, 0x00'u8, 0x03'u8, 0x00'u8,
  0x09'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x17'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x41'u8, 0x00'u8, 0x05'u8, 0x00'u8,
  0x1d'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x1e'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x1a'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x1c'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x3d'u8, 0x00'u8, 0x04'u8, 0x00'u8, 0x06'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x1f'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x1e'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0xba'u8, 0x00'u8, 0x05'u8, 0x00'u8,
  0x21'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x22'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x1f'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x20'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0xf7'u8, 0x00'u8, 0x03'u8, 0x00'u8, 0x24'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0xfa'u8, 0x00'u8, 0x04'u8, 0x00'u8, 0x22'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x23'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x24'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0xf8'u8, 0x00'u8, 0x02'u8, 0x00'u8,
  0x23'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x3d'u8, 0x00'u8, 0x04'u8, 0x00'u8, 0x07'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x28'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x09'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x4f'u8, 0x00'u8, 0x08'u8, 0x00'u8,
  0x25'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x29'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x28'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x28'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x01'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x02'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x83'u8, 0x00'u8, 0x05'u8, 0x00'u8, 0x25'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x2a'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x27'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x29'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x41'u8, 0x00'u8, 0x05'u8, 0x00'u8, 0x2d'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x2e'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x09'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x2c'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x51'u8, 0x00'u8, 0x05'u8, 0x00'u8,
  0x06'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x2f'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x2a'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x3e'u8, 0x00'u8, 0x03'u8, 0x00'u8, 0x2e'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x2f'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x41'u8, 0x00'u8, 0x05'u8, 0x00'u8, 0x2d'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x31'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x09'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x30'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x51'u8, 0x00'u8, 0x05'u8, 0x00'u8, 0x06'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x32'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x2a'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x01'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x3e'u8, 0x00'u8, 0x03'u8, 0x00'u8,
  0x31'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x32'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x41'u8, 0x00'u8, 0x05'u8, 0x00'u8,
  0x2d'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x34'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x09'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x33'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x51'u8, 0x00'u8, 0x05'u8, 0x00'u8, 0x06'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x35'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x2a'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x02'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x3e'u8, 0x00'u8, 0x03'u8, 0x00'u8, 0x34'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x35'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0xf9'u8, 0x00'u8, 0x02'u8, 0x00'u8, 0x24'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0xf8'u8, 0x00'u8, 0x02'u8, 0x00'u8,
  0x24'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x3d'u8, 0x00'u8, 0x04'u8, 0x00'u8, 0x07'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x38'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x09'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x41'u8, 0x00'u8, 0x05'u8, 0x00'u8,
  0x3a'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x3b'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x1a'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x39'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x3d'u8, 0x00'u8, 0x04'u8, 0x00'u8, 0x07'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x3c'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x3b'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x85'u8, 0x00'u8, 0x05'u8, 0x00'u8,
  0x07'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x3d'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x38'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x3c'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x3e'u8, 0x00'u8, 0x03'u8, 0x00'u8, 0x37'u8, 0x00'u8, 0x00'u8, 0x00'u8,
  0x3d'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0xfd'u8, 0x00'u8, 0x01'u8, 0x00'u8, 0x38'u8, 0x00'u8, 0x01'u8, 0x00'u8,
]
let tintSpirv = block:
  var s = newString(tintSpirvBytes.len)
  copyMem(addr s[0], unsafeAddr tintSpirvBytes[0], s.len)
  s

# --- SPIR-V fragment shader (embedded blob, see below) -------------
var spvShader = LoadShaderFromMemory("", tintSpirv)
check(IsShaderValid(spvShader), "SPIR-V shader loads")
let tintLoc = GetShaderLocation(spvShader, "tint")
let invertLoc = GetShaderLocation(spvShader, "invert")
check(tintLoc >= 0 and invertLoc >= 0,
      "SPIR-V reflection finds tint/invert")
check(GetShaderLocation(spvShader, "texture0") >= 0,
      "SPIR-V reflection finds texture0")
check(GetShaderLocation(spvShader, "nope") == -1,
      "unknown uniform location is -1")
check(GetShaderLocationAttrib(spvShader, "vertexPosition") == 0,
      "vertexPosition attrib location")
check(spvShader.locs[SHADER_LOC_MAP_DIFFUSE.ord] >= 0,
      "locs[SHADER_LOC_MAP_DIFFUSE] bound")
var img = runFrame(proc() =
  ClearBackground(BLACK)
  BeginShaderMode(spvShader)
  SetShaderValue(spvShader, tintLoc, vec4(0, 1, 0, 1))
  SetShaderValue(spvShader, invertLoc, 0.0'f32)
  DrawTexture(whiteTex, 100, 100, WHITE)
  # Uniform snapshot: changing values must not affect the first draw.
  SetShaderValue(spvShader, tintLoc, vec4(1, 1, 1, 1))
  SetShaderValue(spvShader, invertLoc, 1.0'f32)
  DrawTexture(whiteTex, 300, 100, WHITE)
  EndShaderMode()
  DrawTexture(whiteTex, 500, 100, WHITE))
check(pixelAt(img, 132, 132).g > 200 and pixelAt(img, 132, 132).r < 60,
      "SPIR-V shader tints green: " & $pixelAt(img, 132, 132))
check(pixelAt(img, 332, 132).r < 60 and pixelAt(img, 332, 132).g < 60,
      "uniform change between draws inverts second: " &
      $pixelAt(img, 332, 132))
check(pixelAt(img, 532, 132).r > 200,
      "default shader after EndShaderMode")

# --- raylib-style GLSL fragment shader ------------------------------
var glslShader = LoadShaderFromMemory("", glslFrag)
if IsShaderValid(glslShader):
  let amountLoc = GetShaderLocation(glslShader, "amount")
  check(amountLoc >= 0, "GLSL uniform location")
  img = runFrame(proc() =
    ClearBackground(BLACK)
    BeginShaderMode(glslShader)
    SetShaderValue(glslShader, amountLoc, 1.0'f32)
    DrawTexture(redTex, 100, 100, WHITE)
    EndShaderMode())
  let p = pixelAt(img, 132, 132)
  check(abs(p.r.int - p.g.int) <= 8 and abs(p.g.int - p.b.int) <= 8 and
        p.r.int > 40 and p.r.int < 120,
        "GLSL grayscale shader: " & $p)
  UnloadShader(glslShader)
else:
  echo "  SKIP: GLSL shader (no glslc on this machine)"

# --- GLSL vertex + fragment with custom varying ---------------------
let glslVert = """
#version 330
in vec3 vertexPosition;
in vec2 vertexTexCoord;
in vec4 vertexColor;
uniform mat4 mvp;
out vec2 fragTexCoord;
out vec4 fragColor;
out float vShade;
void main() {
    fragTexCoord = vertexTexCoord;
    fragColor = vertexColor;
    vShade = 0.5;
    gl_Position = mvp * vec4(vertexPosition, 1.0);
}
"""
let glslFrag2 = """
#version 330
in vec2 fragTexCoord;
in vec4 fragColor;
in float vShade;
uniform vec4 colDiffuse;
out vec4 finalColor;
void main() {
    finalColor = vec4(vShade, 0.0, 0.0, 1.0) * fragColor * colDiffuse;
}
"""
var pairShader = LoadShaderFromMemory(glslVert, glslFrag2)
if IsShaderValid(pairShader):
  img = runFrame(proc() =
    ClearBackground(BLACK)
    BeginShaderMode(pairShader)
    DrawRectangle(100, 100, 100, 100, WHITE)
    EndShaderMode())
  let p = pixelAt(img, 150, 150)
  check(p.r.int > 100 and p.r.int < 160 and p.g.int < 40,
        "GLSL vertex+fragment custom varying: " & $p)
  UnloadShader(pairShader)
else:
  echo "  SKIP: GLSL vertex shader (no glslc on this machine)"

# --- SetShaderValueTexture on a second sampler ----------------------
let glslTex1 = """
#version 330
in vec2 fragTexCoord;
in vec4 fragColor;
uniform sampler2D texture0;
uniform sampler2D texture1;
uniform vec4 colDiffuse;
out vec4 finalColor;
void main() {
    finalColor = texture(texture1, fragTexCoord) * colDiffuse;
}
"""
var tex1Shader = LoadShaderFromMemory("", glslTex1)
if IsShaderValid(tex1Shader):
  SetShaderValueTexture(tex1Shader,
    GetShaderLocation(tex1Shader, "texture1"), greenTex)
  img = runFrame(proc() =
    ClearBackground(BLACK)
    BeginShaderMode(tex1Shader)
    DrawTexture(whiteTex, 100, 100, WHITE)
    EndShaderMode())
  let p = pixelAt(img, 132, 132)
  check(p.g.int > 150 and p.r.int < 80,
        "SetShaderValueTexture binds texture1: " & $p)
  UnloadShader(tex1Shader)
else:
  echo "  SKIP: texture1 shader (no glslc on this machine)"

# --- Blend modes ------------------------------------------------------
img = runFrame(proc() =
  ClearBackground(BLACK)
  # additive: 128 + 128 -> 255
  DrawRectangle(0, 0, 90, 200, color(128, 0, 0, 255))
  BeginBlendMode(BLEND_ADDITIVE)
  DrawRectangle(0, 0, 90, 200, color(128, 0, 0, 255))
  EndBlendMode()
  # add colors: 100 + 100 -> 200
  DrawRectangle(100, 0, 90, 200, color(100, 100, 100, 255))
  BeginBlendMode(BLEND_ADD_COLORS)
  DrawRectangle(100, 0, 90, 200, color(100, 100, 100, 255))
  EndBlendMode()
  # subtract colors: src - dst = 200 - 50 -> 150 (raylib semantics)
  DrawRectangle(200, 0, 90, 200, color(50, 50, 50, 255))
  BeginBlendMode(BLEND_SUBTRACT_COLORS)
  DrawRectangle(200, 0, 90, 200, color(200, 200, 200, 255))
  EndBlendMode()
  # multiplied: white * 128 -> 128
  DrawRectangle(300, 0, 90, 200, WHITE)
  BeginBlendMode(BLEND_MULTIPLIED)
  DrawRectangle(300, 0, 90, 200, color(128, 128, 128, 255))
  EndBlendMode()
  # alpha premultiply: src 128 over black -> 128 (alpha would be 64)
  BeginBlendMode(BLEND_ALPHA_PREMULTIPLY)
  DrawRectangle(400, 0, 90, 200, color(128, 0, 0, 128))
  EndBlendMode()
  # custom: ONE/ZERO replaces
  DrawRectangle(500, 0, 90, 200, WHITE)
  rlSetBlendFactors(RL_ONE, RL_ZERO, RL_FUNC_ADD)
  BeginBlendMode(BLEND_CUSTOM)
  DrawRectangle(500, 0, 90, 200, color(128, 0, 0, 255))
  EndBlendMode()
  # custom separate: rgb replaces, alpha keeps destination
  DrawRectangle(600, 0, 90, 200, WHITE)
  rlSetBlendFactorsSeparate(RL_ONE, RL_ZERO, RL_ZERO, RL_ONE,
                            RL_FUNC_ADD, RL_FUNC_ADD)
  BeginBlendMode(BLEND_CUSTOM_SEPARATE)
  DrawRectangle(600, 0, 90, 200, color(0, 128, 0, 0))
  EndBlendMode())
check(pixelAt(img, 45, 100).r > 240,
      "BLEND_ADDITIVE: " & $pixelAt(img, 45, 100))
check(abs(pixelAt(img, 145, 100).r.int - 200) <= 4,
      "BLEND_ADD_COLORS: " & $pixelAt(img, 145, 100))
check(abs(pixelAt(img, 245, 100).r.int - 150) <= 4,
      "BLEND_SUBTRACT_COLORS: " & $pixelAt(img, 245, 100))
check(abs(pixelAt(img, 345, 100).r.int - 128) <= 4,
      "BLEND_MULTIPLIED: " & $pixelAt(img, 345, 100))
check(abs(pixelAt(img, 445, 100).r.int - 128) <= 4,
      "BLEND_ALPHA_PREMULTIPLY: " & $pixelAt(img, 445, 100))
check(abs(pixelAt(img, 545, 100).r.int - 128) <= 4 and
      pixelAt(img, 545, 100).g < 10,
      "BLEND_CUSTOM via rlSetBlendFactors: " & $pixelAt(img, 545, 100))
check(pixelAt(img, 645, 100).g.int > 100 and
      pixelAt(img, 645, 100).r < 10,
      "BLEND_CUSTOM_SEPARATE: " & $pixelAt(img, 645, 100))

# --- ClearBackground after drawing clears depth too -----------------
var camera = Camera3D(position: vec3(0, 2, 8), target: vec3(0, 0, 0),
                      up: vec3(0, 1, 0), fovy: 45,
                      projection: CAMERA_PERSPECTIVE.ord)
img = runFrame(proc() =
  ClearBackground(RAYWHITE)
  BeginMode3D(camera)
  DrawCube(vec3(0, 0, 0), 2, 2, 2, RED)
  EndMode3D()
  ClearBackground(RAYWHITE)
  BeginMode3D(camera)
  DrawCube(vec3(0, 0, -4), 4, 4, 1, BLUE)
  EndMode3D())
let center = pixelAt(img, 400, 225)
check(center.b.int > 120 and center.r.int < 120,
      "ClearBackground clears depth (blue cube visible): " & $center)

# --- VR stereo --------------------------------------------------------
img = runFrame(proc() =
  ClearBackground(BLACK)
  BeginVrStereoMode(vrConfig)
  ClearBackground(RAYWHITE)
  BeginMode3D(camera)
  DrawCube(vec3(0, 0, 0), 2, 2, 2, RED)
  EndMode3D()
  EndVrStereoMode())
proc rowHasRed(img: Image, x0, x1, y: int): bool =
  for x in countup(x0, x1, 4):
    let p = pixelAt(img, x, y)
    if p.r.int > 120 and p.g.int < 110 and p.b.int < 110:
      return true
  false
check(rowHasRed(img, 40, 360, 225), "VR left eye shows the cube")
check(rowHasRed(img, 440, 760, 225), "VR right eye shows the cube")
let corner = pixelAt(img, 4, 4)
check(corner.r.int < 30 and corner.g.int < 30 and corner.b.int < 30,
      "VR corner outside lens is black: " & $corner)
UnloadVrStereoConfig(vrConfig)


# --- Static-mesh custom shaders (persistent GPU buffers) ------------
# DrawMesh/DrawModel/DrawMeshInstanced of an uploaded mesh under
# a custom shader draw indexed from the static buffers: no
# per-frame CPU vertex upload (backend.frameVertexUploadBytes
# == 0, or 64 bytes per instance when instancing), basic 32-byte
# layout or full 48-byte layout when the shader inputs
# tangent/uv2/bone data. Wires/dynamic keep the CPU path
# (upload > 0) and must render the same.
echo "== static-mesh custom shaders =="
let staticCam = Camera3D(position: vec3(0, 0, 8), target: vec3(0, 0, 0),
                         up: vec3(0, 1, 0), fovy: 45,
                         projection: CAMERA_PERSPECTIVE.ord)
let ident = Matrix(m0: 1, m5: 1, m10: 1, m15: 1)
proc translated(x: float32): Matrix =
  Matrix(m0: 1, m5: 1, m10: 1, m12: x, m15: 1)

let basicVs = """
#version 330
in vec3 vertexPosition;
in vec2 vertexTexCoord;
in vec3 vertexNormal;
in vec4 vertexColor;
uniform mat4 mvp;
uniform vec4 tint;
out vec2 fragTexCoord;
out vec4 fragColor;
void main() {
    fragTexCoord = vertexTexCoord;
    fragColor = vertexColor * tint;
    gl_Position = mvp * vec4(vertexPosition, 1.0);
}
"""
let basicFs = """
#version 330
in vec2 fragTexCoord;
in vec4 fragColor;
uniform sampler2D texture0;
uniform vec4 colDiffuse;
out vec4 finalColor;
void main() {
    finalColor = texture(texture0, fragTexCoord) * fragColor *
                 colDiffuse;
}
"""
var staticCube = GenMeshCube(2, 2, 2)
var staticMat = LoadMaterialDefault()
var basicShader = LoadShaderFromMemory(basicVs, basicFs)
if IsShaderValid(basicShader):
  staticMat.shaderId = basicShader.id.int
  let tintLoc = GetShaderLocation(basicShader, "tint")
  # Same mesh, two matrices, uniform changed between draws.
  img = runFrame(proc() =
    ClearBackground(BLACK)
    BeginMode3D(staticCam)
    SetShaderValue(basicShader, tintLoc, vec4(1, 0, 0, 1))
    DrawMesh(staticCube, staticMat, translated(-1.5))
    SetShaderValue(basicShader, tintLoc, vec4(0, 1, 0, 1))
    DrawMesh(staticCube, staticMat, translated(1.5))
    EndMode3D())
  check(pixelAt(img, 250, 225).r > 200 and
        pixelAt(img, 250, 225).g < 60,
        "static custom shader left draw red: " &
        $pixelAt(img, 250, 225))
  check(pixelAt(img, 550, 225).g > 200 and
        pixelAt(img, 550, 225).r < 60,
        "static custom shader right draw green (uniform+matrix " &
        "per draw): " & $pixelAt(img, 550, 225))
  check(backend.frameVertexUploadBytes == 0,
        "static custom shader uploads no vertices/frame")
  check(backend.staticMeshBuffer(staticCube.vaoId).fullBuf == nil,
        "basic-attrib shader stays on the 32-byte layout")
  # BeginShaderMode wins over the material shader, also static.
  var staticModel = LoadModelFromMesh(GenMeshCube(2, 2, 2))
  img = runFrame(proc() =
    ClearBackground(BLACK)
    BeginMode3D(staticCam)
    BeginShaderMode(basicShader)
    SetShaderValue(basicShader, tintLoc, vec4(0, 0, 1, 1))
    DrawModel(staticModel, vec3(0, 0, 0), 1, WHITE)
    EndShaderMode()
    EndMode3D())
  check(pixelAt(img, 400, 225).b > 200 and
        backend.frameVertexUploadBytes == 0,
        "BeginShaderMode DrawModel static blue: " &
        $pixelAt(img, 400, 225))
  UnloadModel(staticModel)
  # Wires keep the CPU path under a custom shader.
  img = runFrame(proc() =
    ClearBackground(BLACK)
    BeginMode3D(staticCam)
    BeginShaderMode(basicShader)
    SetShaderValue(basicShader, tintLoc, vec4(1, 1, 1, 1))
    DrawModelWires(LoadModelFromMesh(staticCube), vec3(0, 0, 0),
                   1, WHITE)
    EndShaderMode()
    EndMode3D())
  check(backend.frameVertexUploadBytes > 0,
        "wires under custom shader keep CPU path (upload > 0)")
else:
  echo "  SKIP: static custom shader (no glslc on this machine)"

# Fragment-only shader: passthrough static VS, raw vertex color,
# colDiffuse from the material.
var fragOnlyShader = LoadShaderFromMemory("", basicFs)
if IsShaderValid(fragOnlyShader):
  staticMat.shaderId = fragOnlyShader.id.int
  staticMat.maps[MATERIAL_MAP_DIFFUSE.ord].color = RED
  img = runFrame(proc() =
    ClearBackground(BLACK)
    BeginMode3D(staticCam)
    DrawMesh(staticCube, staticMat, ident)
    EndMode3D())
  check(pixelAt(img, 400, 225).r > 200 and
        pixelAt(img, 400, 225).g < 60 and
        backend.frameVertexUploadBytes == 80, # auto-instanced
        "fragment-only shader static red via colDiffuse: " &
        $pixelAt(img, 400, 225))
  staticMat.maps[MATERIAL_MAP_DIFFUSE.ord].color = WHITE
  UnloadShader(fragOnlyShader)
else:
  echo "  SKIP: fragment-only static (no glslc on this machine)"

# Extra sampler through a material map (texture1 = metalness map).
let extraFs = """
#version 330
in vec2 fragTexCoord;
in vec4 fragColor;
uniform sampler2D texture0;
uniform sampler2D texture1;
out vec4 finalColor;
void main() { finalColor = texture(texture1, fragTexCoord); }
"""
var extraShader = LoadShaderFromMemory(basicVs, extraFs)
if IsShaderValid(extraShader):
  staticMat.shaderId = extraShader.id.int
  staticMat.maps[MATERIAL_MAP_DIFFUSE.ord].texture = whiteTex
  staticMat.maps[MATERIAL_MAP_METALNESS.ord].texture = greenTex
  img = runFrame(proc() =
    ClearBackground(BLACK)
    BeginMode3D(staticCam)
    DrawMesh(staticCube, staticMat, ident)
    EndMode3D())
  check(pixelAt(img, 400, 225).g > 150 and
        pixelAt(img, 400, 225).r < 80 and
        backend.frameVertexUploadBytes == 0,
        "static custom shader extra texture (material map): " &
        $pixelAt(img, 400, 225))
  staticMat.maps[MATERIAL_MAP_DIFFUSE.ord].texture = Texture2D()
  staticMat.maps[MATERIAL_MAP_METALNESS.ord].texture = Texture2D()
  UnloadShader(extraShader)
else:
  echo "  SKIP: extra-texture static (no glslc on this machine)"

# Full layout: tangent / uv2 / bone ids / bone weights.
var fullCube = GenMeshCube(2, 2, 2)
fullCube.tangents = newSeq[float32](fullCube.vertexCount * 4)
fullCube.texcoords2 = newSeq[float32](fullCube.vertexCount * 2)
fullCube.boneIds = newSeq[uint8](fullCube.vertexCount * 4)
fullCube.boneWeights = newSeq[float32](fullCube.vertexCount * 4)
for i in 0 ..< fullCube.vertexCount:
  fullCube.tangents[i * 4 + 1] = 1
  fullCube.tangents[i * 4 + 3] = -1
  fullCube.texcoords2[i * 2] = 0.25
  fullCube.texcoords2[i * 2 + 1] = 0.5
  fullCube.boneIds[i * 4] = 3
  fullCube.boneWeights[i * 4] = 1
let fullVs = """
#version 330
in vec3 vertexPosition;
in vec4 vertexTangent;
in vec2 vertexTexCoord2;
in vec4 vertexBoneIds;
in vec4 vertexBoneWeights;
uniform mat4 mvp;
out vec4 fragColor;
out vec2 fragTexCoord;
void main() {
    fragTexCoord = vertexTexCoord2;
    fragColor = vec4(vertexTangent.y,
                     -vertexTangent.w * 0.5 + 0.5,
                     vertexBoneIds.x / 3.0 * vertexBoneWeights.x,
                     1.0);
    gl_Position = mvp * vec4(vertexPosition, 1.0);
}
"""
let fullFs = """
#version 330
in vec4 fragColor;
in vec2 fragTexCoord;
out vec4 finalColor;
void main() {
    finalColor = vec4(fragColor.rgb, 1.0) *
        vec4(fragTexCoord.x * 4.0, fragTexCoord.y * 2.0, 1.0, 1.0);
}
"""
var fullShader = LoadShaderFromMemory(fullVs, fullFs)
if IsShaderValid(fullShader):
  staticMat.shaderId = fullShader.id.int
  img = runFrame(proc() =
    ClearBackground(BLACK)
    BeginMode3D(staticCam)
    DrawMesh(fullCube, staticMat, ident)
    EndMode3D())
  let fp = pixelAt(img, 400, 225)
  check(fp.r > 240 and fp.g > 240 and fp.b > 240,
        "full-layout tangent/uv2/bone ids/weights: " & $fp)
  let fsb = backend.staticMeshBuffer(fullCube.vaoId)
  check(fsb.fullBuf != nil and
        fsb.fullBytes == 24 * 48 + 36 * 2 and
        backend.frameVertexUploadBytes == 0,
        "full layout buffers: " & $fsb.fullBytes & " bytes " &
        "(24 verts x 48 + 36 u16 indices)")
  # UpdateMeshBuffer repacks the full layout too.
  var newTangents = newSeq[float32](fullCube.vertexCount * 4)
  for i in 0 ..< fullCube.vertexCount:
    newTangents[i * 4 + 3] = -1 # tangent xyz now zero
  UpdateMeshBuffer(fullCube, 4, addr newTangents[0],
                   newTangents.len * 4, 0)
  img = runFrame(proc() =
    ClearBackground(BLACK)
    BeginMode3D(staticCam)
    DrawMesh(fullCube, staticMat, ident)
    EndMode3D())
  check(pixelAt(img, 400, 225).r < 60 and
        pixelAt(img, 400, 225).g > 240,
        "UpdateMeshBuffer repacks full layout (tangent.y=0): " &
        $pixelAt(img, 400, 225))
  UnloadShader(fullShader)
else:
  echo "  SKIP: full-layout static (no glslc on this machine)"
UnloadMesh(fullCube)

# No mvp declared: gl_Position preset + instanceTransform read
# the draw transform (internal static uniforms).
let presetVs = """
#version 330
in vec3 vertexPosition;
in mat4 instanceTransform;
out vec4 fragColor;
out vec2 fragTexCoord;
void main() {
    fragTexCoord = vec2(0.0);
    fragColor = instanceTransform[3].x < 0.0
        ? vec4(1.0, 0.0, 0.0, 1.0) : vec4(0.0, 1.0, 0.0, 1.0);
}
"""
let presetFs = """
#version 330
in vec4 fragColor;
in vec2 fragTexCoord;
out vec4 finalColor;
void main() { finalColor = fragColor; }
"""
var presetShader = LoadShaderFromMemory(presetVs, presetFs)
if IsShaderValid(presetShader):
  staticMat.shaderId = presetShader.id.int
  img = runFrame(proc() =
    ClearBackground(BLACK)
    BeginMode3D(staticCam)
    DrawMesh(staticCube, staticMat, translated(-1.5))
    DrawMesh(staticCube, staticMat, translated(1.5))
    EndMode3D())
  check(pixelAt(img, 250, 225).r > 200 and
        pixelAt(img, 550, 225).g > 200 and
        backend.frameVertexUploadBytes == 0,
        "no-mvp preset + instanceTransform static: " &
        $pixelAt(img, 250, 225) & " " & $pixelAt(img, 550, 225))
  # Instancing: real GPU instancing through the generated
  # instanced variant. The preset gl_Position applies the
  # instance transform (the body never sets it) and
  # instanceTransform reads the per-instance matrix; only the
  # two instance matrices upload.
  img = runFrame(proc() =
    ClearBackground(BLACK)
    BeginMode3D(staticCam)
    DrawMeshInstanced(staticCube, staticMat,
                      [translated(-1.5), translated(1.5)])
    EndMode3D())
  check(pixelAt(img, 250, 225).r > 200 and
        pixelAt(img, 550, 225).g > 200 and
        backend.frameVertexUploadBytes == 2 * 80 and
        backend.frameDrawCalls == 1,
        "DrawMeshInstanced GPU preset+instanceTransform: " &
        $pixelAt(img, 250, 225) & " " & $pixelAt(img, 550, 225) &
        " upload " & $backend.frameVertexUploadBytes)
  UnloadShader(presetShader)
else:
  echo "  SKIP: preset/instance static (no glslc on this machine)"

# GPU skinning from the static buffers: animVertices are shifted
# off-screen, so a visible cube proves bind-pose + boneMatrices.
var skinCube = GenMeshCube(2, 2, 2)
skinCube.boneIds = newSeq[uint8](skinCube.vertexCount * 4)
skinCube.boneWeights = newSeq[float32](skinCube.vertexCount * 4)
skinCube.animVertices = skinCube.vertices
for i in 0 ..< skinCube.vertexCount:
  skinCube.boneWeights[i * 4] = 1
  skinCube.animVertices[i * 3] += 20
skinCube.boneMatrices = @[ident]
skinCube.boneCount = 1
let skinVs = """
#version 330
in vec3 vertexPosition;
in vec4 vertexBoneIds;
in vec4 vertexBoneWeights;
uniform mat4 mvp;
uniform mat4 boneMatrices[4];
out vec4 fragColor;
out vec2 fragTexCoord;
void main() {
    fragTexCoord = vec2(0.0);
    fragColor = vec4(0.0, 1.0, 0.0, 1.0);
    vec4 pos = boneMatrices[int(vertexBoneIds.x)] *
               vec4(vertexPosition, 1.0) * vertexBoneWeights.x;
    gl_Position = mvp * vec4(pos.xyz, 1.0);
}
"""
var skinShader = LoadShaderFromMemory(skinVs, presetFs)
if IsShaderValid(skinShader):
  staticMat.shaderId = skinShader.id.int
  img = runFrame(proc() =
    ClearBackground(BLACK)
    BeginMode3D(staticCam)
    DrawMesh(skinCube, staticMat, ident)
    EndMode3D())
  check(pixelAt(img, 400, 225).g > 200 and
        backend.frameVertexUploadBytes == 0,
        "GPU skinning static (boneMatrices, bind pose): " &
        $pixelAt(img, 400, 225))
  UnloadShader(skinShader)
else:
  echo "  SKIP: skinning static (no glslc on this machine)"
UnloadMesh(skinCube)

# --- Phase 4: custom-shader GPU instancing + skinning -----------
echo "== custom shader instancing + skinning =="
# Shader that uses instanceTransform explicitly (raylib
# mesh_instancing style), 1000 instances: one draw call, only
# the instance matrices upload.
let instVs = """
#version 330
in vec3 vertexPosition;
in mat4 instanceTransform;
uniform mat4 mvp;
out vec4 fragColor;
out vec2 fragTexCoord;
void main() {
    fragTexCoord = vec2(0.0);
    fragColor = instanceTransform[3].x < 0.0
        ? vec4(1.0, 0.0, 0.0, 1.0) : vec4(0.0, 0.0, 1.0, 1.0);
    gl_Position = mvp * instanceTransform *
                  vec4(vertexPosition, 1.0);
}
"""
var instShader = LoadShaderFromMemory(instVs, presetFs)
if IsShaderValid(instShader):
  staticMat.shaderId = instShader.id.int
  var gridMats: seq[Matrix]
  for gy in 0 ..< 25:
    for gx in 0 ..< 40:
      gridMats.add Matrix(m0: 0.09, m5: 0.09, m10: 0.09,
                          m12: -5 + gx.float32 * 0.256,
                          m13: -3 + gy.float32 * 0.25, m15: 1)
  img = runFrame(proc() =
    ClearBackground(BLACK)
    BeginMode3D(staticCam)
    DrawMeshInstanced(staticCube, staticMat, gridMats)
    EndMode3D())
  check(backend.frameVertexUploadBytes == 1000 * 80 and
        backend.frameDrawCalls == 1,
        "custom shader 1000 instances: upload " &
        $backend.frameVertexUploadBytes & " bytes, " &
        $backend.frameDrawCalls & " draw call")
  check(pixelAt(img, 100, 225).r > 200 and
        pixelAt(img, 700, 225).b > 200,
        "custom instancing colors by instance: " &
        $pixelAt(img, 100, 225) & " " & $pixelAt(img, 700, 225))
  UnloadShader(instShader)
else:
  echo "  SKIP: custom instancing (no glslc on this machine)"

# Shader that never reads instanceTransform and overwrites
# gl_Position from mvp (proj*view when instancing): instances
# overlap at the origin, exactly like the CPU path.
if IsShaderValid(basicShader):
  staticMat.shaderId = basicShader.id.int
  let tintLoc3 = GetShaderLocation(basicShader, "tint")
  img = runFrame(proc() =
    ClearBackground(BLACK)
    BeginMode3D(staticCam)
    SetShaderValue(basicShader, tintLoc3, vec4(1, 0, 0, 1))
    DrawMeshInstanced(staticCube, staticMat,
                      [translated(-1.5), translated(1.5)])
    EndMode3D())
  check(pixelAt(img, 400, 225).r > 200 and
        pixelAt(img, 250, 225).r < 60 and
        backend.frameVertexUploadBytes == 2 * 80,
        "instancing shader ignoring instanceTransform overlaps " &
        "at origin (CPU semantics): " & $pixelAt(img, 400, 225))

# Skinning + instancing under a boneMatrices shader: bone shifts
# +1X, instances at -2.5/+0.5 land at -1.5/+1.5.
var skinInstCube = GenMeshCube(2, 2, 2)
skinInstCube.boneIds = newSeq[uint8](skinInstCube.vertexCount * 4)
skinInstCube.boneWeights =
  newSeq[float32](skinInstCube.vertexCount * 4)
skinInstCube.animVertices = skinInstCube.vertices
for i in 0 ..< skinInstCube.vertexCount:
  skinInstCube.boneWeights[i * 4] = 1
skinInstCube.boneMatrices = @[translated(1)]
skinInstCube.boneCount = 1
skinInstCube.internalAnimDirty = true
let skinInstVs = """
#version 330
in vec3 vertexPosition;
in vec4 vertexBoneIds;
in vec4 vertexBoneWeights;
in mat4 instanceTransform;
uniform mat4 mvp;
uniform mat4 boneMatrices[4];
out vec4 fragColor;
out vec2 fragTexCoord;
void main() {
    fragTexCoord = vec2(0.0);
    fragColor = vec4(0.0, 1.0, 0.0, 1.0);
    vec4 pos = boneMatrices[int(vertexBoneIds.x)] *
               vec4(vertexPosition, 1.0) * vertexBoneWeights.x;
    gl_Position = mvp * instanceTransform * vec4(pos.xyz, 1.0);
}
"""
var skinInstShader = LoadShaderFromMemory(skinInstVs, presetFs)
if IsShaderValid(skinInstShader):
  staticMat.shaderId = skinInstShader.id.int
  img = runFrame(proc() =
    ClearBackground(BLACK)
    BeginMode3D(staticCam)
    DrawMeshInstanced(skinInstCube, staticMat,
                      [translated(-2.5), translated(0.5)])
    EndMode3D())
  check(pixelAt(img, 300, 225).g > 200 and
        pixelAt(img, 500, 225).g > 200 and
        pixelAt(img, 400, 225).g < 60 and
        backend.frameVertexUploadBytes == 2 * 80 and
        backend.frameDrawCalls == 1,
        "custom skinning+instancing: " & $pixelAt(img, 300, 225) &
        " " & $pixelAt(img, 500, 225))
  # More bones than the declared array: CPU skinning fallback.
  skinInstCube.boneMatrices =
    @[translated(2), ident, ident, ident, ident]
  skinInstCube.boneCount = 5
  img = runFrame(proc() =
    ClearBackground(BLACK)
    BeginMode3D(staticCam)
    DrawMesh(skinInstCube, staticMat, ident)
    EndMode3D())
  check(pixelAt(img, 535, 225).g > 200 and
        backend.frameVertexUploadBytes > 0,
        "bones beyond declared array keep CPU skinning: " &
        $pixelAt(img, 535, 225))
  UnloadShader(skinInstShader)
else:
  echo "  SKIP: custom skinning+instancing (no glslc)"
UnloadMesh(skinInstCube)

# Fragment-only shader instancing (embedded passthrough variant)
# and fragment-only GPU skinning.
var fragInstShader = LoadShaderFromMemory("", basicFs)
if IsShaderValid(fragInstShader):
  staticMat.shaderId = fragInstShader.id.int
  staticMat.maps[MATERIAL_MAP_DIFFUSE.ord].color = RED
  img = runFrame(proc() =
    ClearBackground(BLACK)
    BeginMode3D(staticCam)
    DrawMeshInstanced(staticCube, staticMat,
                      [translated(-1.5), translated(1.5)])
    EndMode3D())
  check(pixelAt(img, 250, 225).r > 200 and
        pixelAt(img, 550, 225).r > 200 and
        backend.frameVertexUploadBytes == 2 * 80,
        "fragment-only instancing passthrough: " &
        $pixelAt(img, 250, 225) & " " & $pixelAt(img, 550, 225))
  var fragSkinCube = GenMeshCube(2, 2, 2)
  fragSkinCube.boneIds =
    newSeq[uint8](fragSkinCube.vertexCount * 4)
  fragSkinCube.boneWeights =
    newSeq[float32](fragSkinCube.vertexCount * 4)
  fragSkinCube.animVertices = fragSkinCube.vertices
  for i in 0 ..< fragSkinCube.vertexCount:
    fragSkinCube.boneWeights[i * 4] = 1
  fragSkinCube.boneMatrices = @[translated(2)]
  fragSkinCube.boneCount = 1
  fragSkinCube.internalAnimDirty = true
  img = runFrame(proc() =
    ClearBackground(BLACK)
    BeginMode3D(staticCam)
    DrawMesh(fragSkinCube, staticMat, ident)
    EndMode3D())
  check(pixelAt(img, 535, 225).r > 200 and
        pixelAt(img, 400, 225).r < 60 and
        backend.frameVertexUploadBytes == 0 and
        backend.frameBoneUploadBytes == 128 * 64,
        "fragment-only GPU skinning passthrough: " &
        $pixelAt(img, 535, 225))
  UnloadMesh(fragSkinCube)
  staticMat.maps[MATERIAL_MAP_DIFFUSE.ord].color = WHITE
  UnloadShader(fragInstShader)
else:
  echo "  SKIP: fragment-only instancing/skinning (no glslc)"

# Dynamic mesh under a custom shader: CPU fallback still works.
if IsShaderValid(basicShader):
  var dynMesh = Mesh(vertexCount: 4, triangleCount: 2,
    vertices: @[-2'f32, -2, 0, 2, -2, 0, 2, 2, 0, -2, 2, 0],
    normals: @[0'f32, 0, 1, 0, 0, 1, 0, 0, 1, 0, 0, 1],
    texcoords: @[0'f32, 1, 1, 1, 1, 0, 0, 0],
    indices: @[0'u32, 1, 2, 0, 2, 3])
  UploadMesh(dynMesh, true)
  staticMat.shaderId = basicShader.id.int
  let tintLoc2 = GetShaderLocation(basicShader, "tint")
  img = runFrame(proc() =
    ClearBackground(BLACK)
    BeginMode3D(staticCam)
    SetShaderValue(basicShader, tintLoc2, vec4(1, 0, 0, 1))
    DrawMesh(dynMesh, staticMat, ident)
    EndMode3D())
  check(pixelAt(img, 400, 225).r > 200 and
        backend.frameVertexUploadBytes > 0,
        "dynamic mesh custom shader CPU fallback: " &
        $pixelAt(img, 400, 225))
  UnloadMesh(dynMesh)
  UnloadShader(basicShader)
UnloadMesh(staticCube)

UnloadShader(spvShader)
check(not IsShaderValid(spvShader), "UnloadShader invalidates")
UnloadTexture(whiteTex)
UnloadTexture(redTex)
UnloadTexture(greenTex)
CloseWindow()
echo fmt"result: {checks - failures}/{checks} checks passed"
quit(if failures == 0: 0 else: 1)
