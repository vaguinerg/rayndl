## shaders_basic — custom fragment shader with a time uniform
## (equivalent to raylib's shaders_basic_* examples). The shader is
## written in raylib-style GLSL and loaded with LoadShaderFromMemory.
##
## Note: SDL_GPU has no GLSL compiler. On Metal the GLSL is
## transpiled to MSL at runtime; on Vulkan it is compiled with an
## external glslc/glslangValidator when one is found (development
## machines). If no compiler is available (e.g. on a phone), the
## shader fails to load, this example says so on screen and draws
## without it — ship precompiled .spv shaders in that case (see
## README, "Known limitations").
import rayndl

const fragShader = """
#version 330
in vec2 fragTexCoord;
in vec4 fragColor;
uniform sampler2D texture0;
uniform vec4 colDiffuse;
uniform float time;
out vec4 finalColor;
void main() {
    vec4 texel = texture(texture0, fragTexCoord);
    float wave = 0.5 + 0.5 * sin(fragTexCoord.x * 20.0 - time * 4.0);
    vec3 tint = mix(vec3(0.2, 0.4, 1.0), vec3(1.0, 0.3, 0.5), wave);
    finalColor = vec4(texel.rgb * tint, texel.a) * fragColor * colDiffuse;
}
"""

proc run() =
  InitWindow(800, 450, "rayndl [shaders] example - basic shader")
  var image = GenImageChecked(256, 256, 8, 8, RAYWHITE, LIGHTGRAY)
  var texture = LoadTextureFromImage(image)
  UnloadImage(image)

  var shader = LoadShaderFromMemory("", fragShader)
  let shaderOk = IsShaderValid(shader)
  let timeLoc = if shaderOk: GetShaderLocation(shader, "time") else: -1

  SetTargetFPS(60)
  while not WindowShouldClose():
    BeginDrawing()
    ClearBackground(RAYWHITE)
    if shaderOk:
      BeginShaderMode(shader)
      SetShaderValue(shader, timeLoc, GetTime().float32)
      DrawTexture(texture, 272, 97, WHITE)
      EndShaderMode()
      DrawText("Custom GLSL fragment shader, time uniform",
               190, 40, 20, DARKGRAY)
    else:
      DrawTexture(texture, 272, 97, WHITE)
      DrawText("Shader did not load: no glslc/glslangValidator found.",
               130, 40, 20, MAROON)
      DrawText("Install shaderc/glslang, or ship a precompiled .spv.",
               150, 65, 20, DARKGRAY)
    EndDrawing()

  if shaderOk: UnloadShader(shader)
  UnloadTexture(texture)
  CloseWindow()

rayndlMain: run()
