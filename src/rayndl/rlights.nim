## rlights.nim — lighting system for rayndl: directional, omni and
## spot lights with PBR (Burley diffuse + Schlick-GGX specular),
## normal/parallax mapping, shadow mapping and skyboxes.
##
## This is a reimplementation of the rlights.h single-header library
## for raylib, adapted to rayndl's SDL_GPU backend (no OpenGL):
##
##   rlights.h — Copyright (c) 2024 Le Juez Victor (Bigfoot71)
##   https://github.com/Bigfoot71/rlights
##   MIT License (see the LICENSE file of that repository; the
##   embedded shaders below are adapted from its shaders, with the
##   same lighting math, flattened as described next).
##
## ## How it maps onto SDL_GPU
##
## The public API and the visual behaviour match rlights.h, but the
## internals differ where OpenGL assumptions do not hold:
##
## - Context state (lights, maps, ambient, view position, parallax
##   layers) is authoritative on the CPU and is pushed to the model
##   shader's uniforms on every RLG_DrawMesh/RLG_DrawModel call, so
##   several contexts can coexist and setters work before InitWindow
##   (shaders load lazily on first use). RLG_CreateContext does not
##   make the context active, exactly like the original: call
##   RLG_SetContext.
## - The model shader is the original GLSL with the sampler-bearing
##   structs flattened, because rayndl's GLSL transpiler does not
##   support structs containing samplers or sampler arrays:
##   material maps bind to `texture0`..`texture6` (albedo, metalness,
##   normal, roughness, occlusion, emission, height), cubemaps to
##   `texture7` (cubemap), `texture8` (irradiance), `texture9`
##   (prefilter) and `texture10` (BRDF); per-map color/value/active
##   live in `uniform RLGMapData mapsData[11]` (`color`, `value`,
##   `isActive` — `active` is a reserved word in GLSL 450); lights
##   are `uniform Light lights[8]` with the original field names
##   minus the two shadow samplers; light view-projection matrices
##   are `uniform mat4 matLights[8]` in the fragment shader.
## - Shadow maps are packed into two atlases instead of 16 sampler
##   slots (8 shadow maps + 8 shadow cubemaps would exceed the
##   16-sampler fragment budget of Vulkan/Mali-class GPUs):
##   `shadowAtlas` holds one tile per directional/spot shadow light
##   and `shadowCubeAtlas` holds a 3x2 block of faces per omni
##   shadow light, in light-index order. Depth is stored as color
##   (R32_FLOAT when the device supports it as a color target, else
##   R16_FLOAT, else RGBA8) and sampled with a nearest/clamp
##   sampler; the model shader does the same 3x3 PCF as the
##   original for 2D shadows and a face/UV lookup for omni shadows.
##   Total fragment samplers: 13. Tiles are sized by the largest
##   shadow resolution of their kind; a light with a smaller
##   resolution renders into the top-left sub-rectangle of its tile.
##   Enabling/disabling a shadow light can move other lights' tiles,
##   so call RLG_UpdateShadowMap after such changes (the usual
##   per-frame update already does). RLG_GetShadowMap returns the
##   whole atlas texture, not a per-light view.
## - RLG_UpdateShadowMap renders the casters into the light's atlas
##   tile with the depth shader (directional: orthographic
##   [-10, 10]^2, near 0.01, far 1000, as in the original; spot and
##   omni: 90-degree perspective, near 0.01, far = light distance).
##   Omni depth is stored as distance/farPlane where farPlane is the
##   largest distance among omni shadow lights (the original used a
##   fixed 1000, which wastes precision in a color-stored depth).
## - Skyboxes are real SDL_GPU cubemaps. RLG_LoadSkybox loads a
##   cubemap-layout image and convolves an irradiance cubemap by
##   rendering the 6 faces; RLG_LoadSkyboxHDR renders an
##   equirectangular panorama into the cubemap first, then the
##   irradiance. `format` selects the cubemap storage format
##   (PIXELFORMAT_UNCOMPRESSED_R8G8B8A8, R16G16B16A16 or
##   R32G32B32A32); note the panorama itself is decoded through
##   rayndl's texture path, which clamps HDR values to RGBA8, so
##   values above 1.0 are lost. RLG_DrawSkybox draws a cube with
##   depth test on, depth write off and clip z pushed to the far
##   plane, so it can be drawn before or after the scene.
## - RLG_SetCustomShaderCode stores code for the next
##   RLG_CreateContext (the original workflow, e.g. the external
##   shader example) and also replaces the shader of the currently
##   active context, if any. Original rlights-style model shaders
##   (struct MaterialMap/MaterialCubemap/Light with sampler fields,
##   `maps[i].texture`, `lights[i].shadowMap`,
##   `fragPosLightSpace[i]`, ...) are adapted automatically to the
##   flattened form above; the adaptation only rewrites constant
##   map/cubemap indices, which is what the original shader uses.
##   A NUM_LIGHTS below 8 is expanded to 8 (the context always
##   syncs 8 lights; the extra ones stay disabled).
##   Depth shaders that only write gl_FragDepth (or nothing) get a
##   color output carrying the depth, since shadow depth is stored
##   as color here. EXT_LoadShaderEx concatenates code chunks and
##   returns a rayndl Shader.id.
##
## ## Differences from rlights.h (deliberate)
##
## - Out-of-range light/map indices are ignored instead of reading
##   out of bounds; calls with no active context are no-ops
##   returning defaults instead of crashing.
## - The original's RLG_SetCustomShaderCode swaps the vertex and
##   fragment code for RLG_SHADER_MODEL, and its light rotation
##   helpers reuse an already-updated component; both bugs are not
##   replicated (rotation sign conventions are kept).
## - A material map is only sampled when RLG_UseMap enabled it AND
##   the effective (material or default) map has a texture.
## - RLG_DrawMesh/RLG_DrawModel override any BeginShaderMode shader,
##   like the original's rlEnableShader; the previous shader is
##   restored afterwards.
## - RLG_DrawMeshInstanced is a rayndl extension (rlights.h has no
##   instanced draw): it mirrors raylib's DrawMeshInstanced through
##   the instanceTransform attribute, gated by a useInstancing
##   uniform in the embedded model vertex shader.
## - On the Metal backend the model shader's helper functions
##   reference uniforms/samplers, which rayndl's GLSL->MSL
##   transpiler does not support in helpers; rlights is verified on
##   Vulkan (Linux/Android/Windows). GLSL loading itself needs a
##   glslc/glslangValidator on the machine, as with all rayndl
##   custom shaders; without one the context shaders fail to load
##   and RLG_DrawModel falls back to rayndl's CPU-lit DrawModel.
##
## Defaults match the original: ambient (0.1, 0.1, 0.1), only the
## albedo map used, lights disabled directional with white color,
## energy/specular/attenuation 1, size 0, inner/outer cutoff 180
## degrees, distance 8, shadow bias 0.0002 (0.05 for omni, set by
## RLG_EnableShadow), default maps metalness/roughness value 0.5,
## occlusion value 0, height value 0.05, emission color black.

import std/[math, strutils, tables]
import sdl3 except Color, GamepadButton, GamepadAxis, Texture, BlendMode,
  PixelFormat
import ./types
import ./backend
import ./images
import ./textures
import ./models
import ./customshaders
import ./rlightsshaders

# ------------------------------------------------------------------ types
const RLG_MAX_LIGHTS_PER_MATERIAL* = 8
  ## Total number of lights that can illuminate a mesh.

type RLG_LightType* = enum
  RLG_DIRLIGHT = 0    ## Directional light.
  RLG_OMNILIGHT       ## Omni-directional (point) light.
  RLG_SPOTLIGHT       ## Spotlight.

type RLG_Shader* = enum
  RLG_SHADER_MODEL = 0               ## Main lighting shader.
  RLG_SHADER_DEPTH                   ## Depth shader for shadow maps.
  RLG_SHADER_DEPTH_CUBEMAP           ## Depth shader for shadow cubemaps.
  RLG_SHADER_EQUIRECTANGULAR_TO_CUBEMAP ## Equirectangular -> cubemap.
  RLG_SHADER_IRRADIANCE_CONVOLUTION  ## Irradiance convolution.
  RLG_SHADER_SKYBOX                  ## Skybox rendering.

type RLG_LightProperty* = enum
  RLG_LIGHT_POSITION = 0  ## Position of the light.
  RLG_LIGHT_DIRECTION     ## Direction of the light.
  RLG_LIGHT_COLOR         ## Diffuse color of the light.
  RLG_LIGHT_ENERGY        ## Energy factor of the light.
  RLG_LIGHT_SPECULAR      ## Specular amount of the light.
  RLG_LIGHT_SIZE          ## Light size (spot/omni only).
  RLG_LIGHT_INNER_CUTOFF  ## Inner cutoff angle of a spotlight (degrees).
  RLG_LIGHT_OUTER_CUTOFF  ## Outer cutoff angle of a spotlight (degrees).
  RLG_LIGHT_DISTANCE      ## Max distance spot/omni lights shine.
  RLG_LIGHT_ATTENUATION   ## Attenuation factor along the distance.

type RLG_ShaderLocationIndex* = enum
  RLG_LOC_VERTEX_POSITION = 0
  RLG_LOC_VERTEX_TEXCOORD01
  RLG_LOC_VERTEX_TEXCOORD02
  RLG_LOC_VERTEX_NORMAL
  RLG_LOC_VERTEX_TANGENT
  RLG_LOC_VERTEX_COLOR
  RLG_LOC_MATRIX_MVP
  RLG_LOC_MATRIX_VIEW
  RLG_LOC_MATRIX_PROJECTION
  RLG_LOC_MATRIX_MODEL
  RLG_LOC_MATRIX_NORMAL
  RLG_LOC_VECTOR_VIEW
  RLG_LOC_COLOR_DIFFUSE
  RLG_LOC_COLOR_SPECULAR
  RLG_LOC_COLOR_AMBIENT
  RLG_LOC_MAP_ALBEDO
  RLG_LOC_MAP_METALNESS
  RLG_LOC_MAP_NORMAL
  RLG_LOC_MAP_ROUGHNESS
  RLG_LOC_MAP_OCCLUSION
  RLG_LOC_MAP_EMISSION
  RLG_LOC_MAP_HEIGHT
  RLG_LOC_MAP_CUBEMAP
  RLG_LOC_MAP_IRRADIANCE
  RLG_LOC_MAP_PREFILTER
  RLG_LOC_MAP_BRDF
  RLG_LOC_COLOR_EMISSION
  RLG_LOC_METALNESS_SCALE
  RLG_LOC_ROUGHNESS_SCALE
  RLG_LOC_AO_LIGHT_AFFECT
  RLG_LOC_HEIGHT_SCALE
  RLG_COUNT_LOCS

type RLG_Skybox* = object
  ## Skybox with its cubemap and irradiance cubemap textures.
  cubemap*: TextureCubemap
  irradiance*: TextureCubemap
  isHDR*: bool ## True when loaded with RLG_LoadSkyboxHDR (gamma in
               ## RLG_DrawSkybox).

type RLG_DrawFunc* = proc(shader: Shader) {.closure.}
  ## Rendering callback for RLG_UpdateShadowMap: draw the shadow
  ## casters with RLG_CastMesh/RLG_CastModel using the given shader.

# ------------------------------------------------------------- internals
type
  LightState = object
    enabled: bool
    typ: RLG_LightType
    position, direction, color: Vector3
    energy, specular, size: float32
    innerCutOff, outerCutOff: float32 ## degrees
    distance, attenuation: float32
    shadow: bool
    shadowRes: int
    depthBias: float32
    vpMatrix: Matrix ## light view-projection (2D shadows)
    hasVp: bool
  Atlas = object
    tex: Texture2D
    depthTex: pointer
    w, h, tile, cols, rows: int
    format: GPUTextureFormat
  RLG_ContextObj = object
    shaders: array[6, Shader]
    shadersTried: bool
    lights: array[RLG_MAX_LIGHTS_PER_MATERIAL, LightState]
    useMaps: array[MAX_MATERIAL_MAPS, bool]
    defaultMaps: array[MAX_MATERIAL_MAPS, MaterialMap]
    usedDefaultMaps: array[MAX_MATERIAL_MAPS, bool]
    colAmbient: Vector3
    viewPos: Vector3
    parallaxMin, parallaxMax: int
    atlas2d, atlasCube: Atlas
    retired: seq[tuple[tex, depth: pointer, id: uint32]]
    locCache: Table[string, int]
    destroyed: bool
  RLG_Context* = ref RLG_ContextObj
    ## Opaque lighting context handle (see RLG_CreateContext).

var activeCtx: RLG_Context
var pendingCustom: array[6, tuple[vs, fs: string, set: bool]]
var sharedWhiteTex: Texture2D

proc ctx(): RLG_Context = activeCtx
proc validLight(light: int): bool =
  light >= 0 and light < RLG_MAX_LIGHTS_PER_MATERIAL
proc validMap(mapIndex: int): bool =
  mapIndex >= 0 and mapIndex < MAX_MATERIAL_MAPS

proc matFromArray(a: Mat4): Matrix =
  Matrix(m0: a[0], m1: a[1], m2: a[2], m3: a[3],
         m4: a[4], m5: a[5], m6: a[6], m7: a[7],
         m8: a[8], m9: a[9], m10: a[10], m11: a[11],
         m12: a[12], m13: a[13], m14: a[14], m15: a[15])
proc matToArray(m: Matrix): Mat4 =
  [m.m0, m.m1, m.m2, m.m3, m.m4, m.m5, m.m6, m.m7,
   m.m8, m.m9, m.m10, m.m11, m.m12, m.m13, m.m14, m.m15]
proc matMul(a, b: Matrix): Matrix =
  ## a * b (apply b first, then a), column-major.
  matFromArray(mulMat(matToArray(a), matToArray(b)))
proc matTranslate(x, y, z: float32): Matrix =
  result = Matrix(m0: 1, m5: 1, m10: 1, m15: 1)
  result.m12 = x; result.m13 = y; result.m14 = z
proc matScale(x, y, z: float32): Matrix =
  Matrix(m0: x, m5: y, m10: z, m15: 1)
proc matRotateAxis(axis: Vector3, angleDeg: float32): Matrix =
  let a = normalize(axis)
  let t = angleDeg * DEG2RAD
  let c = cos(t); let s = sin(t); let ic = 1 - c
  result = Matrix(m0: 1, m5: 1, m10: 1, m15: 1)
  result.m0 = c + a.x * a.x * ic
  result.m1 = a.y * a.x * ic + a.z * s
  result.m2 = a.z * a.x * ic - a.y * s
  result.m4 = a.x * a.y * ic - a.z * s
  result.m5 = c + a.y * a.y * ic
  result.m6 = a.z * a.y * ic + a.x * s
  result.m8 = a.x * a.z * ic + a.y * s
  result.m9 = a.y * a.z * ic - a.x * s
  result.m10 = c + a.z * a.z * ic
proc perspMat(fovyDeg, aspect, near, far: float32): Mat4 =
  ## Vulkan-clip perspective (z in [0, w]), like backend.projMatrix.
  let f = 1.0'f32 / tan(fovyDeg * DEG2RAD / 2)
  result[0] = f / aspect
  result[5] = f
  result[10] = far / (near - far)
  result[11] = -1
  result[14] = near * far / (near - far)
proc orthoMat(left, right, bottom, top, near, far: float32): Mat4 =
  result[0] = 2 / (right - left)
  result[5] = 2 / (top - bottom)
  result[10] = -1 / (far - near)
  result[12] = -(right + left) / (right - left)
  result[13] = -(top + bottom) / (top - bottom)
  result[14] = -near / (far - near)
  result[15] = 1
proc lookAtMat(eye, target, up: Vector3): Mat4 =
  viewMatrix(Camera3D(position: eye, target: target, up: up,
                      fovy: 45, projection: 0))

# -------------------------------------------------------- embedded shaders
# Adapted from rlights.h (MIT, Copyright Le Juez Victor / Bigfoot71),
# flattened as documented in the module header. The lighting math is
# the original's: Burley diffuse, Schlick-GGX specular, parallax
# mapping, 3x3 PCF shadows, irradiance ambient, cubemap reflection.
const ModelVS = """
#version 330
in vec3 vertexPosition;
in vec2 vertexTexCoord;
in vec4 vertexTangent;
in vec3 vertexNormal;
in vec4 vertexColor;
in mat4 instanceTransform;
uniform int useNormalMap;
uniform int useInstancing;
uniform mat4 matNormal;
uniform mat4 matModel;
uniform mat4 mvp;
out vec3 fragPosition;
out vec2 fragTexCoord;
out vec3 fragNormal;
out vec4 fragColor;
out mat3 TBN;
void main()
{
    // RLG_DrawMeshInstanced (rayndl extension, no rlights.h
    // equivalent) feeds each instance transform through the
    // instanceTransform attribute with mvp = proj*view, exactly
    // like raylib's DrawMeshInstanced; regular draws use
    // matModel/mvp as in the original shader.
    mat4 model = matModel;
    if (useInstancing != 0) model = instanceTransform;
    fragPosition = vec3(model * vec4(vertexPosition, 1.0));
    if (useInstancing != 0) {
        fragNormal = mat3(instanceTransform) * vertexNormal;
    } else {
        fragNormal = (matNormal * vec4(vertexNormal, 0.0)).xyz;
    }
    fragTexCoord = vertexTexCoord;
    fragColor = vertexColor;
    vec3 T = normalize(vec3(model * vec4(vertexTangent.xyz, 0.0)));
    vec3 B = cross(fragNormal, T) * vertexTangent.w;
    TBN = mat3(T, B, fragNormal);
    if (useInstancing != 0) {
        gl_Position = mvp * instanceTransform *
                      vec4(vertexPosition, 1.0);
    } else {
        gl_Position = mvp * vec4(vertexPosition, 1.0);
    }
}
"""

const ModelFS = """
#version 330
#define NUM_LIGHTS 8
#define PI 3.1415926535897932384626433832795028
in vec3 fragPosition;
in vec2 fragTexCoord;
in vec3 fragNormal;
in vec4 fragColor;
in mat3 TBN;
out vec4 finalColor;
struct RLGMapData { vec4 color; float value; int isActive; };
struct Light {
    vec3 position;
    vec3 direction;
    vec3 color;
    float energy;
    float specular;
    float size;
    float innerCutOff;
    float outerCutOff;
    float distance;
    float attenuation;
    float shadowMapTxlSz;
    float depthBias;
    int type;
    int shadow;
    int enabled;
};
uniform sampler2D texture0;
uniform sampler2D texture1;
uniform sampler2D texture2;
uniform sampler2D texture3;
uniform sampler2D texture4;
uniform sampler2D texture5;
uniform sampler2D texture6;
uniform samplerCube texture7;
uniform samplerCube texture8;
uniform samplerCube texture9;
uniform sampler2D texture10;
uniform sampler2D shadowAtlas;
uniform sampler2D shadowCubeAtlas;
uniform RLGMapData mapsData[11];
uniform Light lights[NUM_LIGHTS];
uniform mat4 matLights[NUM_LIGHTS];
uniform vec4 shadowTiles[NUM_LIGHTS];
uniform vec4 shadowCubeTiles[NUM_LIGHTS];
uniform int parallaxMinLayers;
uniform int parallaxMaxLayers;
uniform float farPlane;
uniform vec3 colAmbient;
uniform vec3 viewPos;

vec2 shadowTileUV(int i, vec2 uv)
{
    // uv is in light NDC space mapped to [0,1] (y up); atlas texture
    // v grows downwards, hence the flip.
    return shadowTiles[i].xy + vec2(uv.x, 1.0 - uv.y) * shadowTiles[i].zw;
}
float shadowOmniDepth(int i, vec3 dir)
{
    vec3 a = abs(dir);
    float ma;
    vec2 uv;
    float face;
    if (a.x >= a.y && a.x >= a.z) {
        ma = a.x;
        if (dir.x > 0.0) { face = 0.0; uv = vec2(-dir.z, dir.y); }
        else             { face = 1.0; uv = vec2( dir.z, dir.y); }
    } else if (a.y >= a.z) {
        ma = a.y;
        if (dir.y > 0.0) { face = 2.0; uv = vec2(dir.x, -dir.z); }
        else             { face = 3.0; uv = vec2(dir.x,  dir.z); }
    } else {
        ma = a.z;
        if (dir.z > 0.0) { face = 4.0; uv = vec2( dir.x, dir.y); }
        else             { face = 5.0; uv = vec2(-dir.x, dir.y); }
    }
    uv = uv / max(ma, 0.0001) * 0.5 + 0.5;
    vec2 origin = shadowCubeTiles[i].xy +
        vec2(mod(face, 3.0), floor(face / 3.0)) * shadowCubeTiles[i].zw;
    return textureLod(shadowCubeAtlas, origin + uv * shadowCubeTiles[i].zw, 0.0).r;
}
float DistributionGGX(float cosTheta, float alpha)
{
    float a = cosTheta * alpha;
    float k = alpha / (1.0 - cosTheta * cosTheta + a * a);
    return k * k * (1.0 / PI);
}
float GeometrySmith(float NdotL, float NdotV, float alpha)
{
    return 0.5 / mix(2.0 * NdotL * NdotV, NdotL + NdotV, alpha);
}
float SchlickFresnel(float u)
{
    float m = 1.0 - u;
    float m2 = m * m;
    return m2 * m2 * m;
}
vec3 ComputeF0(float metallic, float specular, vec3 albedo)
{
    float dielectric = 0.16 * specular * specular;
    return mix(vec3(dielectric), albedo, vec3(metallic));
}
vec2 Parallax(vec2 uv, vec3 V)
{
    float height = 1.0 - texture(texture6, uv).r;
    return uv - vec2(V.xy / V.z) * height * mapsData[6].value;
}
vec2 DeepParallax(vec2 uv, vec3 V)
{
    float numLayers = mix(float(parallaxMaxLayers),
                          float(parallaxMinLayers),
                          abs(dot(vec3(0.0, 0.0, 1.0), V)));
    float layerDepth = 1.0 / numLayers;
    float currentLayerDepth = 0.0;
    vec2 P = V.xy / V.z * mapsData[6].value;
    vec2 deltaTexCoord = P / numLayers;
    vec2 currentUV = uv;
    float currentDepthMapValue = 1.0 - texture(texture6, currentUV).y;
    while (currentLayerDepth < currentDepthMapValue) {
        currentUV += deltaTexCoord;
        currentLayerDepth += layerDepth;
        currentDepthMapValue = 1.0 - texture(texture6, currentUV).y;
    }
    vec2 prevTexCoord = currentUV - deltaTexCoord;
    float afterDepth = currentDepthMapValue + currentLayerDepth;
    float beforeDepth = 1.0 - texture(texture6, prevTexCoord).y -
                        currentLayerDepth - layerDepth;
    float weight = afterDepth / (afterDepth - beforeDepth);
    return prevTexCoord * weight + currentUV * (1.0 - weight);
}
float ShadowOmni(int i, float cNdotL)
{
    vec3 fragToLight = fragPosition - lights[i].position;
    float closestDepth = shadowOmniDepth(i, fragToLight) * farPlane;
    float currentDepth = length(fragToLight);
    float bias = lights[i].depthBias * max(1.0 - cNdotL, 0.05);
    return currentDepth - bias > closestDepth ? 0.0 : 1.0;
}
float Shadow(int i, float cNdotL)
{
    vec4 p = matLights[i] * vec4(fragPosition, 1.0);
    vec3 projCoords = p.xyz / p.w;
    // matLights uses Vulkan clip space: xy in [-1, 1], z in [0, 1]
    // (the OpenGL original remapped z from [-1, 1] as well).
    projCoords.xy = projCoords.xy * 0.5 + 0.5;
    projCoords.y = 1.0 - projCoords.y; // Vulkan framebuffer Y
    float bias = max(lights[i].depthBias * (1.0 - cNdotL), 0.00002) +
                 0.00001;
    projCoords.z -= bias;
    if (projCoords.z > 1.0 || projCoords.x > 1.0 ||
        projCoords.y > 1.0 || projCoords.x < 0.0 ||
        projCoords.y < 0.0) {
        return 1.0;
    }
    float depth = projCoords.z;
    float shadow = 0.0;
    for (int x = -1; x <= 1; x++) {
        for (int y = -1; y <= 1; y++) {
            float pcfDepth = textureLod(shadowAtlas,
                shadowTileUV(i, projCoords.xy +
                    vec2(x, y) * lights[i].shadowMapTxlSz), 0.0).r;
            shadow += step(depth, pcfDepth);
        }
    }
    return shadow / 9.0;
}
void main()
{
    vec3 V = normalize(viewPos - fragPosition);
    vec2 uv = fragTexCoord;
    if (mapsData[6].isActive != 0) {
        uv = (parallaxMinLayers > 0 && parallaxMaxLayers > 1)
            ? DeepParallax(uv, V) : Parallax(uv, V);
        if (uv.x < 0.0 || uv.y < 0.0 || uv.x > 1.0 || uv.y > 1.0) {
            discard;
        }
    }
    vec3 albedo = mapsData[0].color.rgb * fragColor.rgb;
    if (mapsData[0].isActive != 0)
        albedo *= texture(texture0, uv).rgb;
    float metalness = mapsData[1].value;
    if (mapsData[1].isActive != 0)
        metalness *= texture(texture1, uv).b;
    float roughness = mapsData[3].value;
    if (mapsData[3].isActive != 0)
        roughness *= texture(texture3, uv).g;
    vec3 F0 = ComputeF0(metalness, 0.5, albedo);
    vec3 N = (mapsData[2].isActive == 0) ? normalize(fragNormal)
        : normalize(TBN * (texture(texture2, uv).rgb * 2.0 - 1.0));
    float NdotV = dot(N, V);
    float cNdotV = max(NdotV, 1e-4);
    vec3 diffLighting = vec3(0.0);
    vec3 specLighting = vec3(0.0);
    for (int i = 0; i < NUM_LIGHTS; i++) {
        if (lights[i].enabled != 0) {
            float size_A = 0.0;
            vec3 L = vec3(0.0);
            if (lights[i].type != 0) {
                vec3 LV = lights[i].position - fragPosition;
                L = normalize(LV);
                if (lights[i].size > 0.0) {
                    float t = lights[i].size / max(0.001, length(LV));
                    size_A = max(0.0, 1.0 - 1.0 / sqrt(1.0 + t * t));
                }
            } else {
                L = normalize(-lights[i].direction);
            }
            float NdotL = min(size_A + dot(N, L), 1.0);
            float cNdotL = max(NdotL, 0.0);
            vec3 H = normalize(V + L);
            float cNdotH = clamp(size_A + dot(N, H), 0.0, 1.0);
            float cLdotH = clamp(size_A + dot(L, H), 0.0, 1.0);
            vec3 lightColE = lights[i].color * lights[i].energy;
            vec3 diffLight = vec3(0.0);
            if (metalness < 1.0) {
                float FD90_minus_1 = 2.0 * cLdotH * cLdotH * roughness - 0.5;
                float FdV = 1.0 + FD90_minus_1 * SchlickFresnel(cNdotV);
                float FdL = 1.0 + FD90_minus_1 * SchlickFresnel(cNdotL);
                float diffBRDF = (1.0 / PI) * FdV * FdL * cNdotL;
                diffLight = diffBRDF * lightColE;
            }
            vec3 specLight = vec3(0.0);
            if (roughness > 0.0) {
                float alphaGGX = roughness * roughness;
                float D = DistributionGGX(cNdotH, alphaGGX);
                float G = GeometrySmith(cNdotL, cNdotV, alphaGGX);
                float cLdotH5 = SchlickFresnel(cLdotH);
                float F90 = clamp(50.0 * F0.g, 0.0, 1.0);
                vec3 F = F0 + (F90 - F0) * cLdotH5;
                vec3 specBRDF = cNdotL * D * F * G;
                specLight = specBRDF * lightColE * lights[i].specular;
            }
            float shadow = 1.0;
            if (lights[i].shadow != 0) {
                shadow = (lights[i].type == 1)
                    ? ShadowOmni(i, cNdotL) : Shadow(i, cNdotL);
            }
            if (lights[i].type != 0) {
                float distance = length(lights[i].position - fragPosition);
                float atten = 1.0 - clamp(
                    distance / max(lights[i].distance, 0.0001), 0.0, 1.0);
                shadow *= atten * lights[i].attenuation;
            }
            if (lights[i].type == 2) {
                float theta = dot(L, normalize(-lights[i].direction));
                float epsilon = max(
                    lights[i].innerCutOff - lights[i].outerCutOff, 0.0001);
                shadow *= smoothstep(0.0, 1.0,
                    (theta - lights[i].outerCutOff) / epsilon);
            }
            diffLighting += diffLight * shadow;
            specLighting += specLight * shadow;
        }
    }
    vec3 ambient = colAmbient;
    if (mapsData[8].isActive != 0) {
        vec3 kS = F0 + (1.0 - F0) * SchlickFresnel(cNdotV);
        vec3 kD = (1.0 - kS) * (1.0 - metalness);
        ambient = kD * texture(texture8, N).rgb;
    }
    if (mapsData[4].isActive != 0) {
        float ao = texture(texture4, uv).r;
        ambient *= ao;
        float lightAffect = mix(1.0, ao, mapsData[4].value);
        diffLighting *= lightAffect;
        specLighting *= lightAffect;
    }
    if (mapsData[7].isActive != 0) {
        vec3 reflectCol = texture(texture7, reflect(-V, N)).rgb;
        specLighting = mix(specLighting, reflectCol, 1.0 - roughness);
    }
    if (mapsData[9].isActive != 0) {
        // Prefilter map: declared so material binding has a home;
        // the original does not sample it either.
        specLighting += texture(texture9, reflect(-V, N)).rgb * 0.0;
    }
    if (mapsData[10].isActive != 0) {
        specLighting += texture(texture10, uv).rgb * 0.0;
    }
    vec3 diffuse = albedo * (ambient + diffLighting);
    vec3 emission = mapsData[5].color.rgb;
    if (mapsData[5].isActive != 0) {
        emission *= texture(texture5, uv).rgb;
    }
    finalColor = vec4(diffuse + specLighting + emission, 1.0);
}
"""

const DepthVS = """
#version 330
in vec3 vertexPosition;
uniform mat4 mvp;
void main()
{
    gl_Position = mvp * vec4(vertexPosition, 1.0);
}
"""
const DepthFS = """
#version 330
out vec4 finalColor;
void main()
{
    // Shadow depth is stored as color in the atlas (see header).
    finalColor = vec4(gl_FragCoord.z, gl_FragCoord.z,
                      gl_FragCoord.z, 1.0);
}
"""
const DepthCubemapVS = """
#version 330
in vec3 vertexPosition;
out vec3 fragPosition;
uniform mat4 matModel;
uniform mat4 mvp;
void main()
{
    fragPosition = vec3(matModel * vec4(vertexPosition, 1.0));
    gl_Position = mvp * vec4(vertexPosition, 1.0);
}
"""
const DepthCubemapFS = """
#version 330
in vec3 fragPosition;
out vec4 finalColor;
uniform vec3 lightPos;
uniform float farPlane;
void main()
{
    float lightDistance = length(fragPosition - lightPos) / farPlane;
    gl_FragDepth = lightDistance;
    finalColor = vec4(lightDistance, lightDistance, lightDistance, 1.0);
}
"""
const CubemapVS = """
#version 330
in vec3 vertexPosition;
out vec3 fragPosition;
uniform mat4 matProjection;
uniform mat4 matView;
void main()
{
    fragPosition = vertexPosition;
    gl_Position = matProjection * matView * vec4(vertexPosition, 1.0);
}
"""
const EquirectFS = """
#version 330
in vec3 fragPosition;
out vec4 finalColor;
uniform sampler2D equirectangularMap;
vec2 SampleSphericalMap(vec3 v)
{
    vec2 uv = vec2(atan(v.z, v.x), asin(v.y));
    uv *= vec2(0.1591, -0.3183);
    uv += 0.5;
    return uv;
}
void main()
{
    vec2 uv = SampleSphericalMap(normalize(fragPosition));
    vec3 color = texture(equirectangularMap, uv).rgb;
    finalColor = vec4(color, 1.0);
}
"""
const IrradianceFS = """
#version 330
#define PI 3.14159265359
in vec3 fragPosition;
out vec4 finalColor;
uniform samplerCube environmentMap;
void main()
{
    vec3 N = normalize(fragPosition);
    vec3 irradiance = vec3(0.0);
    vec3 up = vec3(0.0, 1.0, 0.0);
    vec3 right = normalize(cross(up, N));
    up = normalize(cross(N, right));
    float sampleDelta = 0.025;
    float nrSamples = 0.0;
    for (float phi = 0.0; phi < 2.0 * PI; phi += sampleDelta) {
        for (float theta = 0.0; theta < 0.5 * PI; theta += sampleDelta) {
            vec3 tangentSample = vec3(sin(theta) * cos(phi),
                                      sin(theta) * sin(phi),
                                      cos(theta));
            vec3 sampleVec = tangentSample.x * right +
                             tangentSample.y * up +
                             tangentSample.z * N;
            irradiance += texture(environmentMap, sampleVec).rgb *
                          cos(theta) * sin(theta);
            nrSamples++;
        }
    }
    irradiance = PI * irradiance * (1.0 / float(nrSamples));
    finalColor = vec4(irradiance, 1.0);
}
"""
const SkyboxVS = """
#version 330
in vec3 vertexPosition;
out vec3 fragPosition;
uniform mat4 matProjection;
uniform mat4 matView;
void main()
{
    fragPosition = vertexPosition;
    mat4 rotView = mat4(mat3(matView));
    vec4 clipPos = matProjection * rotView * vec4(vertexPosition, 1.0);
    // Push to the far plane (depth write is off): the skybox can be
    // drawn before or after the scene.
    gl_Position = vec4(clipPos.xy, clipPos.w * 0.99999, clipPos.w);
}
"""
const SkyboxFS = """
#version 330
in vec3 fragPosition;
out vec4 finalColor;
uniform samplerCube environmentMap;
uniform bool doGamma;
void main()
{
    vec3 color = texture(environmentMap, fragPosition).rgb;
    if (doGamma) {
        color = color / (color + vec3(1.0));
        color = pow(color, vec3(1.0 / 2.2));
    }
    finalColor = vec4(color, 1.0);
}
"""

proc embeddedShader(kind: RLG_Shader): tuple[vs, fs: string]
  # forward (defined with the embedded sources below)

proc rlgEmbeddedShaderSource*(kind: RLG_Shader):
    tuple[vs, fs: string] =
  ## Embedded GLSL source of a context shader (build-time tooling:
  ## tools/build_rlights_shaders.sh precompiles these to SPIR-V).
  embeddedShader(kind)

proc embeddedShader(kind: RLG_Shader): tuple[vs, fs: string] =
  case kind
  of RLG_SHADER_MODEL: (ModelVS, ModelFS)
  of RLG_SHADER_DEPTH: (DepthVS, DepthFS)
  of RLG_SHADER_DEPTH_CUBEMAP: (DepthCubemapVS, DepthCubemapFS)
  of RLG_SHADER_EQUIRECTANGULAR_TO_CUBEMAP: (CubemapVS, EquirectFS)
  of RLG_SHADER_IRRADIANCE_CONVOLUTION: (CubemapVS, IrradianceFS)
  of RLG_SHADER_SKYBOX: (SkyboxVS, SkyboxFS)

# ------------------------------------------- custom shader adaptation
# Original rlights-style GLSL uses structs containing samplers, which
# the rayndl transpiler rejects. Rewrite the known patterns to the
# flattened form of the embedded shader (see module header).
proc isIdent(c: char): bool = c.isAlphaNumeric or c == '_'

proc parseDefines(code: string): Table[string, int] =
  for line in code.splitLines():
    let s = line.strip()
    if s.startsWith("#define "):
      let parts = s[8 .. ^1].strip().splitWhitespace()
      if parts.len >= 2:
        try: result[parts[0]] = parseInt(parts[1])
        except ValueError: discard

proc resolveIndex(expr: string, defines: Table[string, int]): int =
  let e = expr.strip()
  try: return parseInt(e)
  except ValueError: discard
  defines.getOrDefault(e, -1)

proc removeStruct(code, name: string): string =
  ## Remove `struct name { ... };` (first occurrence).
  let start = code.find("struct " & name)
  if start < 0: return code
  let close = code.find("};", start)
  if close < 0: return code
  code[0 ..< start] & code[close + 2 .. ^1]

proc removeLinesContaining(code, needle: string): string =
  for line in code.splitLines():
    if needle notin line:
      result.add line & "\n"

proc replaceMapAccess(code, base: string, texBase, dataBase: int,
                      defines: Table[string, int]): string =
  ## maps[EXPR].field / cubemaps[EXPR].field -> flattened names.
  var i = 0
  while i < code.len:
    let j = code.find(base & "[", i)
    if j < 0:
      result.add code[i .. ^1]
      break
    if j > 0 and isIdent(code[j - 1]):
      result.add code[i ..< j + base.len]
      i = j + base.len
      continue
    let close = code.find(']', j)
    if close < 0 or close + 1 >= code.len or code[close + 1] != '.':
      result.add code[i ..< j + base.len]
      i = j + base.len
      continue
    var k = close + 2
    while k < code.len and isIdent(code[k]): inc k
    let field = code[close + 2 ..< k]
    let idx = resolveIndex(code[j + base.len + 1 ..< close], defines)
    if idx < 0:
      logMsg("rlights: cannot adapt " & base & "[...]." & field &
             " with a non-constant index")
      result.add code[i ..< k]
      i = k
      continue
    result.add code[i ..< j]
    if field == "texture":
      result.add "texture" & $(texBase + idx)
    else:
      let f = if field == "active": "isActive" else: field
      result.add "mapsData[" & $(dataBase + idx) & "]." & f
    i = k

proc replaceShadowSample(code, field, replacement: string): string =
  ## texture(lights[EXPR].<field>, ARGS) -> replacement with
  ## $i = index expression and $args = the remaining argument text.
  var i = 0
  while i < code.len:
    let j = code.find("." & field, i)
    if j < 0:
      result.add code[i .. ^1]
      break
    # Find the enclosing texture call start before j.
    var callStart = -1
    var callNameLen = 0
    for name in ["textureCube", "texture2D", "texture", "TEXCUBE",
                 "TEX"]:
      var s = i
      while true:
        let p = code.find(name & "(", s)
        if p < 0 or p >= j: break
        if p == 0 or not isIdent(code[p - 1]):
          callStart = p
          callNameLen = name.len
        s = p + name.len
    if callStart < 0:
      result.add code[i ..< j + field.len + 1]
      i = j + field.len + 1
      continue
    # Index expression inside lights[...] just before .field.
    let bracket = code.rfind('[', callStart, j)
    let bracketClose = code.rfind(']', callStart, j)
    let indexExpr =
      if bracket >= 0 and bracketClose > bracket:
        code[bracket + 1 ..< bracketClose].strip()
      else: "0"
    # Balanced-paren scan of the whole call.
    var depth = 0
    var k = callStart + callNameLen
    var comma = -1
    while k < code.len:
      case code[k]
      of '(':
        inc depth
      of ')':
        dec depth
        if depth == 0: break
      of ',':
        if depth == 1 and comma < 0: comma = k
      else: discard
      inc k
    if k >= code.len or comma < 0:
      result.add code[i ..< j + field.len + 1]
      i = j + field.len + 1
      continue
    let args = code[comma + 1 ..< k].strip()
    result.add code[i ..< callStart]
    result.add replacement.replace("$i", indexExpr)
                          .replace("$args", args)
    i = k + 1

const AdaptDecls = """
struct RLGMapData { vec4 color; float value; int isActive; };
uniform sampler2D texture0;
uniform sampler2D texture1;
uniform sampler2D texture2;
uniform sampler2D texture3;
uniform sampler2D texture4;
uniform sampler2D texture5;
uniform sampler2D texture6;
uniform samplerCube texture7;
uniform samplerCube texture8;
uniform samplerCube texture9;
uniform sampler2D texture10;
uniform sampler2D shadowAtlas;
uniform sampler2D shadowCubeAtlas;
uniform RLGMapData mapsData[11];
uniform vec4 shadowTiles[8];
uniform vec4 shadowCubeTiles[8];
vec2 shadowTileUV(int i, vec2 uv)
{
    return shadowTiles[i].xy + vec2(uv.x, 1.0 - uv.y) * shadowTiles[i].zw;
}
float shadowOmniDepth(int i, vec3 dir)
{
    vec3 a = abs(dir);
    float ma;
    vec2 uv;
    float face;
    if (a.x >= a.y && a.x >= a.z) {
        ma = a.x;
        if (dir.x > 0.0) { face = 0.0; uv = vec2(-dir.z, dir.y); }
        else             { face = 1.0; uv = vec2( dir.z, dir.y); }
    } else if (a.y >= a.z) {
        ma = a.y;
        if (dir.y > 0.0) { face = 2.0; uv = vec2(dir.x, -dir.z); }
        else             { face = 3.0; uv = vec2(dir.x,  dir.z); }
    } else {
        ma = a.z;
        if (dir.z > 0.0) { face = 4.0; uv = vec2( dir.x, dir.y); }
        else             { face = 5.0; uv = vec2(-dir.x, dir.y); }
    }
    uv = uv / max(ma, 0.0001) * 0.5 + 0.5;
    vec2 origin = shadowCubeTiles[i].xy +
        vec2(mod(face, 3.0), floor(face / 3.0)) * shadowCubeTiles[i].zw;
    return textureLod(shadowCubeAtlas, origin + uv * shadowCubeTiles[i].zw, 0.0).r;
}
"""

proc adaptModelFs(fs: string): string =
  if "MaterialMap" notin fs and ".shadowMap" notin fs and
     ".shadowCubemap" notin fs and "fragPosLightSpace" notin fs:
    return fs
  let defines = parseDefines(fs)
  result = fs
  # The context always syncs RLG_MAX_LIGHTS_PER_MATERIAL lights.
  # A custom shader compiled for fewer (the external example uses
  # NUM_LIGHTS 1) is expanded to 8: a 1-element struct array would
  # flatten to scalar uniforms that lights[i] accesses cannot use.
  # The extra lights stay disabled unless the user enables them.
  if defines.getOrDefault("NUM_LIGHTS", 8) < RLG_MAX_LIGHTS_PER_MATERIAL:
    var lines = result.splitLines()
    for line in lines.mitems:
      let stripped = line.strip()
      if stripped.startsWith("#define") and
         "NUM_LIGHTS" in stripped:
        line = "#define NUM_LIGHTS " & $RLG_MAX_LIGHTS_PER_MATERIAL
    result = lines.join("\n")
  result = removeStruct(result, "MaterialMap")
  result = removeStruct(result, "MaterialCubemap")
  result = removeLinesContaining(result, "samplerCube shadowCubemap")
  result = removeLinesContaining(result, "sampler2D shadowMap")
  result = removeLinesContaining(result, "uniform MaterialCubemap")
  result = removeLinesContaining(result, "uniform MaterialMap")
  # Drop only the fragPosLightSpace declaration; reads such as
  # `vec4 p = fragPosLightSpace[i];` are rewritten below.
  result = removeLinesContaining(result, "in vec4 fragPosLightSpace")
  result = removeLinesContaining(result, "varying vec4 fragPosLightSpace")
  result = replaceMapAccess(result, "cubemaps", 7, 7, defines)
  result = replaceMapAccess(result, "maps", 0, 0, defines)
  result = replaceShadowSample(result, "shadowCubemap",
    "vec4(shadowOmniDepth($i, $args), 0.0, 0.0, 1.0)")
  result = replaceShadowSample(result, "shadowMap",
    "textureLod(shadowAtlas, shadowTileUV($i, $args), 0.0)")
  # matLights is Vulkan clip space (z already in [0, 1]); the
  # original's projCoords remap must only touch xy.
  for variant in ["projCoords = projCoords * 0.5 + 0.5;",
                  "projCoords = projCoords*0.5 + 0.5;",
                  "projCoords = projCoords * 0.5 + 0.5",
                  "projCoords = projCoords*0.5 + 0.5"]:
    result = result.replace(variant,
      "projCoords.xy = projCoords.xy * 0.5 + 0.5;")
  # fragPosLightSpace[i] reads -> matLights[i] * fragPosition.
  var i = 0
  var rebuilt = ""
  while i < result.len:
    let j = result.find("fragPosLightSpace[", i)
    if j < 0:
      rebuilt.add result[i .. ^1]
      break
    let close = result.find(']', j)
    if close < 0:
      rebuilt.add result[i .. ^1]
      break
    rebuilt.add result[i ..< j]
    rebuilt.add "(matLights[" &
      result[j + "fragPosLightSpace[".len ..< close] &
      "] * vec4(fragPosition, 1.0))"
    i = close + 1
  result = rebuilt
  # Inject flattened declarations after the #version/#define block.
  var decls = AdaptDecls
  if "uniform mat4 matLights" notin result:
    decls.add "uniform mat4 matLights[8];\n"
  var lines = result.splitLines()
  var insertAt = 0
  for n, line in lines:
    let s = line.strip()
    if s.startsWith("#version") or s.startsWith("#define") or
       s.len == 0:
      insertAt = n + 1
    else:
      break
  lines.insert(decls, insertAt)
  result = lines.join("\n")

proc adaptModelVs(vs: string): string =
  if "fragPosLightSpace" notin vs:
    return vs
  result = removeLinesContaining(vs, "fragPosLightSpace")
  # The fragment shader owns matLights in the flattened form.
  result = removeLinesContaining(result, "uniform mat4 matLights")

proc adaptDepthFs(fs: string): string =
  ## Shadow depth is stored as color: make sure the fragment shader
  ## writes it, even if the original only wrote gl_FragDepth/nothing.
  if "finalColor" in fs or "outColor" in fs:
    return fs
  result = fs
  if "gl_FragDepth" in result:
    let j = result.find("gl_FragDepth")
    let eq = result.find('=', j)
    let semi = result.find(';', eq)
    if eq >= 0 and semi > eq:
      let expr = result[eq + 1 ..< semi].strip()
      result = result[0 ..< j] &
        "float rlgDepth = " & expr & ";\n" &
        "    gl_FragDepth = rlgDepth;\n" &
        "    finalColor = vec4(rlgDepth, rlgDepth, rlgDepth, 1.0)" &
        result[semi .. ^1]
  else:
    let mainPos = result.find("void main")
    if mainPos >= 0:
      let brace = result.find('{', mainPos)
      if brace >= 0:
        result = result[0 .. brace] &
          "\n    finalColor = vec4(gl_FragCoord.z, gl_FragCoord.z," &
          " gl_FragCoord.z, 1.0);" & result[brace + 1 .. ^1]
  # Declare the output after a leading #version line.
  if result.strip().startsWith("#version"):
    let nl = result.find('\n')
    result = result[0 .. nl] & "out vec4 finalColor;\n" &
             result[nl + 1 .. ^1]
  else:
    result = "out vec4 finalColor;\n" & result

proc adaptShader(kind: RLG_Shader, vs, fs: string):
    tuple[vs, fs: string] =
  case kind
  of RLG_SHADER_MODEL:
    (adaptModelVs(vs), adaptModelFs(fs))
  of RLG_SHADER_DEPTH, RLG_SHADER_DEPTH_CUBEMAP:
    (vs, adaptDepthFs(fs))
  else:
    (vs, fs)

# ------------------------------------------------------------ shader mgmt
proc fillModelLocs(c: RLG_Context) =
  ## RLG_ShaderLocationIndex mapping for the model shader, so
  ## shader.locs[RLG_LOC_...] works as in the original.
  var sh = c.shaders[RLG_SHADER_MODEL.ord]
  if sh.locs.len < RLG_COUNT_LOCS.ord:
    sh.locs.setLen(RLG_COUNT_LOCS.ord)
  for i in 0 ..< sh.locs.len: sh.locs[i] = -1
  sh.locs[RLG_LOC_VERTEX_POSITION.ord] =
    GetShaderLocationAttrib(sh, "vertexPosition")
  sh.locs[RLG_LOC_VERTEX_TEXCOORD01.ord] =
    GetShaderLocationAttrib(sh, "vertexTexCoord")
  sh.locs[RLG_LOC_VERTEX_TEXCOORD02.ord] =
    GetShaderLocationAttrib(sh, "vertexTexCoord2")
  sh.locs[RLG_LOC_VERTEX_NORMAL.ord] =
    GetShaderLocationAttrib(sh, "vertexNormal")
  sh.locs[RLG_LOC_VERTEX_TANGENT.ord] =
    GetShaderLocationAttrib(sh, "vertexTangent")
  sh.locs[RLG_LOC_VERTEX_COLOR.ord] =
    GetShaderLocationAttrib(sh, "vertexColor")
  sh.locs[RLG_LOC_MATRIX_MVP.ord] = GetShaderLocation(sh, "mvp")
  sh.locs[RLG_LOC_MATRIX_VIEW.ord] = GetShaderLocation(sh, "matView")
  sh.locs[RLG_LOC_MATRIX_PROJECTION.ord] =
    GetShaderLocation(sh, "matProjection")
  sh.locs[RLG_LOC_MATRIX_MODEL.ord] = GetShaderLocation(sh, "matModel")
  sh.locs[RLG_LOC_MATRIX_NORMAL.ord] =
    GetShaderLocation(sh, "matNormal")
  sh.locs[RLG_LOC_VECTOR_VIEW.ord] = GetShaderLocation(sh, "viewPos")
  sh.locs[RLG_LOC_COLOR_DIFFUSE.ord] =
    GetShaderLocation(sh, "mapsData[0].color")
  sh.locs[RLG_LOC_COLOR_SPECULAR.ord] =
    GetShaderLocation(sh, "mapsData[1].color")
  sh.locs[RLG_LOC_COLOR_AMBIENT.ord] =
    GetShaderLocation(sh, "colAmbient")
  for i in 0 .. 10:
    sh.locs[RLG_LOC_MAP_ALBEDO.ord + i] =
      GetShaderLocation(sh, "texture" & $i)
  sh.locs[RLG_LOC_COLOR_EMISSION.ord] =
    GetShaderLocation(sh, "mapsData[5].color")
  sh.locs[RLG_LOC_METALNESS_SCALE.ord] =
    GetShaderLocation(sh, "mapsData[1].value")
  sh.locs[RLG_LOC_ROUGHNESS_SCALE.ord] =
    GetShaderLocation(sh, "mapsData[3].value")
  sh.locs[RLG_LOC_AO_LIGHT_AFFECT.ord] =
    GetShaderLocation(sh, "mapsData[4].value")
  sh.locs[RLG_LOC_HEIGHT_SCALE.ord] =
    GetShaderLocation(sh, "mapsData[6].value")
  c.shaders[RLG_SHADER_MODEL.ord] = sh

proc loadContextShader(c: RLG_Context, kind: RLG_Shader) =
  let (vs0, fs0) =
    if pendingCustom[kind.ord].set:
      (pendingCustom[kind.ord].vs, pendingCustom[kind.ord].fs)
    else:
      embeddedShader(kind)
  # Only user-supplied code goes through the adapter; the embedded
  # shaders are already in the flattened form.
  let (vs, fs) = if pendingCustom[kind.ord].set:
                   adaptShader(kind, vs0, fs0)
                 elif driverName != "metal":
                   # Precompiled SPIR-V: devices (Android) have no
                   # GLSL compiler, so the embedded GLSL would fail
                   # to load there and lighting/shadows silently
                   # fell back to unlit drawing.
                   rlgSpirv[kind.ord]
                 else:
                   (vs0, fs0)
  c.shaders[kind.ord] = LoadShaderFromMemory(vs, fs)
  if kind == RLG_SHADER_MODEL:
    c.locCache.clear()
    fillModelLocs(c)

proc ensureShaders(c: RLG_Context) =
  if c == nil or c.destroyed or not ready or c.shadersTried:
    return
  c.shadersTried = true
  for kind in RLG_Shader:
    loadContextShader(c, kind)

proc loc(c: RLG_Context, shader: Shader, name: string): int =
  let key = $shader.id & ":" & name
  if key in c.locCache:
    return c.locCache[key]
  result = GetShaderLocation(shader, name)
  c.locCache[key] = result

proc setF(c: RLG_Context, shader: Shader, name: string,
          value: float32) =
  let l = c.loc(shader, name)
  if l >= 0: SetShaderValue(shader, l, value)
proc setI(c: RLG_Context, shader: Shader, name: string, value: int) =
  let l = c.loc(shader, name)
  if l >= 0: SetShaderValue(shader, l, value.int32)
proc setV3(c: RLG_Context, shader: Shader, name: string,
           value: Vector3) =
  let l = c.loc(shader, name)
  if l >= 0: SetShaderValue(shader, l, value)
proc setV4(c: RLG_Context, shader: Shader, name: string,
           value: Vector4) =
  let l = c.loc(shader, name)
  if l >= 0: SetShaderValue(shader, l, value)
proc setMat(c: RLG_Context, shader: Shader, name: string,
            value: Matrix) =
  # SetShaderValueMatrix copies the Matrix object memory, whose
  # field order (m0, m4, m8, m12, m1, ...) is the transpose of the
  # column-major Mat4 layout used here; transpose back so the
  # shader receives the matrix itself.
  let l = c.loc(shader, name)
  if l >= 0:
    let t = Matrix(m0: value.m0, m1: value.m4, m2: value.m8,
                   m3: value.m12, m4: value.m1, m5: value.m5,
                   m6: value.m9, m7: value.m13, m8: value.m2,
                   m9: value.m6, m10: value.m10, m11: value.m14,
                   m12: value.m3, m13: value.m7, m14: value.m11,
                   m15: value.m15)
    SetShaderValueMatrix(shader, l, t)

proc ensureWhiteTexture(): Texture2D =
  if sharedWhiteTex.internalTex == nil and ready:
    var img = GenImageColor(1, 1, WHITE)
    sharedWhiteTex = LoadTextureFromImage(img)
    UnloadImage(img)
  sharedWhiteTex

# ------------------------------------------------------------- shadow atlas
proc shadowKind(c: RLG_Context, light: int): int =
  ## 0 = 2D atlas (dir/spot), 1 = cube atlas (omni).
  if c.lights[light].typ == RLG_OMNILIGHT: 1 else: 0

proc atlasLayout(c: RLG_Context, kind: int):
    tuple[count, tile, cols, rows: int] =
  ## Tiles for the currently shadow-enabled lights of this kind, in
  ## light-index order. Omni lights occupy a 3x2 block of faces.
  var count = 0
  var tile = 0
  for i in 0 ..< RLG_MAX_LIGHTS_PER_MATERIAL:
    let l = c.lights[i]
    if l.shadow and c.shadowKind(i) == kind:
      inc count
      tile = max(tile, l.shadowRes)
  if count == 0:
    return (0, 0, 0, 0)
  if kind == 0:
    let cols = min(count, 4)
    (count, tile, cols, (count + cols - 1) div cols)
  else:
    let blockCols = int(ceil(sqrt(count.float32)))
    let blockRows = (count + blockCols - 1) div blockCols
    (count, tile, blockCols * 3, blockRows * 2)

proc atlasRank(c: RLG_Context, light: int): int =
  ## Tile index of a shadow light within its atlas, -1 if none.
  let kind = c.shadowKind(light)
  result = -1
  var rank = 0
  for i in 0 ..< RLG_MAX_LIGHTS_PER_MATERIAL:
    if c.lights[i].shadow and c.shadowKind(i) == kind:
      if i == light: return rank
      inc rank

proc ensureAtlas(c: RLG_Context, kind: int): bool =
  ## (Re)allocate the atlas when the layout changed. Replaced
  ## textures are retired until DestroyContext: queued draw segments
  ## of the current frame may still reference them.
  if not ready:
    return false
  let layout = c.atlasLayout(kind)
  if layout.count == 0:
    return false
  var atlas = if kind == 0: addr c.atlas2d else: addr c.atlasCube
  let w = layout.cols * layout.tile
  let h = layout.rows * layout.tile
  if atlas.tex.internalTex != nil and atlas.w == w and atlas.h == h and
     atlas.tile == layout.tile:
    return true
  if atlas.tex.internalTex != nil:
    c.retired.add (atlas.tex.internalTex, atlas.depthTex, atlas.tex.id)
  let usage = GPU_TEXTUREUSAGE_COLOR_TARGET.uint32 or
              GPU_TEXTUREUSAGE_SAMPLER.uint32
  var format = GPU_TEXTUREFORMAT_R8G8B8A8_UNORM
  var pixelFormat = PIXELFORMAT_UNCOMPRESSED_R8G8B8A8.ord
  # RGBA8 on purpose: float color targets (R32F/R16F) left the atlas
  # black on Mali-G68 (cast pass wrote nothing readable), while
  # RGBA8 render+sample is universally supported. Depth precision
  # is recovered with the tight ortho range + caller bias.
  var info = GPUTextureCreateInfo(type: GPU_TEXTURETYPE_2D,
    format: format, usage: usage, width: w.uint32, height: h.uint32,
    layerCountOrDepth: 1, numLevels: 1,
    sampleCount: GPU_SAMPLECOUNT_1)
  let tex = createGPUTexture(device, addr info)
  if tex == nil:
    logMsg("rlights: shadow atlas creation failed: " & $getError())
    atlas.tex = Texture2D()
    return false
  let depth = createGpuTexture(w, h, depthFormat,
    GPU_TEXTUREUSAGE_DEPTH_STENCIL_TARGET.uint32)
  atlas.tex = Texture2D(id: nextTexId, width: w, height: h,
    mipmaps: 1, format: pixelFormat,
    internalTex: cast[pointer](tex),
    internalFilter: TEXTURE_FILTER_POINT.ord,
    internalWrap: TEXTURE_WRAP_CLAMP.ord)
  inc nextTexId
  atlas.tex.internalSampler = samplerFor(TEXTURE_FILTER_POINT.ord,
                                         TEXTURE_WRAP_CLAMP.ord)
  registerTextureId(atlas.tex.id, atlas.tex.internalTex,
                    atlas.tex.internalSampler, w, h, format)
  atlas.depthTex = cast[pointer](depth)
  atlas.w = w; atlas.h = h; atlas.tile = layout.tile
  atlas.cols = layout.cols; atlas.rows = layout.rows
  atlas.format = format
  true

proc tileRect(c: RLG_Context, light: int, face: int = 0):
    tuple[x, y, size: int] =
  ## Pixel rectangle of a light's shadow tile (face 0..5 for omni).
  let kind = c.shadowKind(light)
  let atlas = if kind == 0: c.atlas2d else: c.atlasCube
  let rank = c.atlasRank(light)
  let res = c.lights[light].shadowRes
  if rank < 0 or atlas.tile == 0:
    return (0, 0, res)
  if kind == 0:
    let col = rank mod atlas.cols
    let row = rank div atlas.cols
    (col * atlas.tile, row * atlas.tile, res)
  else:
    let blockCols = atlas.cols div 3
    let blockCol = rank mod blockCols
    let blockRow = rank div blockCols
    let faceCol = face mod 3
    let faceRow = face div 3
    ((blockCol * 3 + faceCol) * atlas.tile,
     (blockRow * 2 + faceRow) * atlas.tile, res)

proc tileUV(c: RLG_Context, light: int): Vector4 =
  ## (u0, v0, du, dv) of the light's tile in atlas UV space. For
  ## omni lights this is the origin of the 3x2 face block and du/dv
  ## are one face's size; the shader adds the face offset.
  let kind = c.shadowKind(light)
  let atlas = if kind == 0: c.atlas2d else: c.atlasCube
  if atlas.w == 0 or atlas.h == 0:
    return vec4(0, 0, 1, 1)
  let r = c.tileRect(light)
  vec4(r.x.float32 / atlas.w.float32, r.y.float32 / atlas.h.float32,
       r.size.float32 / atlas.w.float32,
       r.size.float32 / atlas.h.float32)

proc omniFar(c: RLG_Context): float32 =
  result = 0
  for i in 0 ..< RLG_MAX_LIGHTS_PER_MATERIAL:
    let l = c.lights[i]
    if l.shadow and l.typ == RLG_OMNILIGHT:
      result = max(result, l.distance)
  if result <= 0: result = 1000

proc lightViewProj(c: RLG_Context, light: int, face: int = 0):
    tuple[vp: Mat4, cam: Camera3D] =
  ## Light camera + view-projection for shadow rendering/sampling,
  ## following the original's projections.
  let l = c.lights[light]
  var dir = l.direction
  if dir.length < 1e-6:
    dir = vec3(0, -1, 0)
  case l.typ
  of RLG_DIRLIGHT:
    let cam = Camera3D(position: l.position,
      target: l.position + dir, up: vec3(0, 1, 0),
      fovy: 20, projection: CAMERA_ORTHOGRAPHIC.ord)
    # rayndl extension: for directional lights, RLG_LIGHT_SIZE is the
    # shadow ortho half-extent in world units (default 10, as in the
    # original); large scenes set it to cover their shadow area.
    let half = if l.size > 0: l.size else: 10'f32
    let dist = max(l.position.length, half)
    (mulMat(orthoMat(-half, half, -half, half,
                     max(dist - half * 2, 0.1'f32), dist + half * 2),
            lookAtMat(l.position, l.position + dir, vec3(0, 1, 0))),
     cam)
  of RLG_SPOTLIGHT:
    let cam = Camera3D(position: l.position,
      target: l.position + dir, up: vec3(0, 1, 0),
      fovy: 90, projection: CAMERA_PERSPECTIVE.ord)
    (mulMat(perspMat(90, 1, 0.01, max(l.distance, 0.02'f32)),
            lookAtMat(l.position, l.position + dir, vec3(0, 1, 0))),
     cam)
  of RLG_OMNILIGHT:
    const dirs: array[6, Vector3] = [
      vec3(1, 0, 0), vec3(-1, 0, 0), vec3(0, 1, 0),
      vec3(0, -1, 0), vec3(0, 0, 1), vec3(0, 0, -1)]
    const ups: array[6, Vector3] = [
      vec3(0, -1, 0), vec3(0, -1, 0), vec3(0, 0, 1),
      vec3(0, 0, -1), vec3(0, -1, 0), vec3(0, -1, 0)]
    let d = dirs[face]
    let cam = Camera3D(position: l.position,
      target: l.position + d, up: ups[face],
      fovy: 90, projection: CAMERA_PERSPECTIVE.ord)
    (mulMat(perspMat(90, 1, 0.01, max(l.distance, 0.02'f32)),
            lookAtMat(l.position, l.position + d, ups[face])),
     cam)

# --------------------------------------------------------- uniform sync
proc effectiveMap(c: RLG_Context, material: Material,
                  mapIndex: int): MaterialMap =
  if c.usedDefaultMaps[mapIndex]:
    c.defaultMaps[mapIndex]
  elif mapIndex < material.maps.len:
    material.maps[mapIndex]
  else:
    MaterialMap(color: BLACK)

proc syncModelUniforms(c: RLG_Context, material: Material) =
  ## Push context + material state into the model shader. Called
  ## before every mesh draw; the batch snapshots uniforms per draw.
  let sh = c.shaders[RLG_SHADER_MODEL.ord]
  if sh.id == 0:
    return
  c.setV3(sh, "colAmbient", c.colAmbient)
  c.setV3(sh, "viewPos", c.viewPos)
  c.setI(sh, "useInstancing", 0) # RLG_DrawMeshInstanced sets it
  c.setI(sh, "parallaxMinLayers", c.parallaxMin)
  c.setI(sh, "parallaxMaxLayers", c.parallaxMax)
  c.setF(sh, "farPlane", c.omniFar())
  for i in 0 .. 10:
    let map = c.effectiveMap(material, i)
    let prefix = "mapsData[" & $i & "]."
    c.setV4(sh, prefix & "color",
      vec4(map.color.r.float32 / 255, map.color.g.float32 / 255,
           map.color.b.float32 / 255, map.color.a.float32 / 255))
    c.setF(sh, prefix & "value", map.value)
    let hasTex = resolveTexture(map.texture).internalTex != nil
    c.setI(sh, prefix & "isActive",
           if c.useMaps[i] and hasTex: 1 else: 0)
  for i in 0 ..< RLG_MAX_LIGHTS_PER_MATERIAL:
    let l = c.lights[i]
    let prefix = "lights[" & $i & "]."
    c.setV3(sh, prefix & "position", l.position)
    c.setV3(sh, prefix & "direction", l.direction)
    c.setV3(sh, prefix & "color", l.color)
    c.setF(sh, prefix & "energy", l.energy)
    c.setF(sh, prefix & "specular", l.specular)
    c.setF(sh, prefix & "size", l.size)
    c.setF(sh, prefix & "innerCutOff", cos(l.innerCutOff * DEG2RAD))
    c.setF(sh, prefix & "outerCutOff", cos(l.outerCutOff * DEG2RAD))
    c.setF(sh, prefix & "distance", l.distance)
    c.setF(sh, prefix & "attenuation", l.attenuation)
    c.setF(sh, prefix & "shadowMapTxlSz",
           if l.shadowRes > 0: 1.0'f32 / l.shadowRes.float32
           else: 0)
    c.setF(sh, prefix & "depthBias", l.depthBias)
    c.setI(sh, prefix & "type", l.typ.ord)
    c.setI(sh, prefix & "shadow", if l.shadow: 1 else: 0)
    c.setI(sh, prefix & "enabled", if l.enabled: 1 else: 0)
    if l.hasVp:
      c.setMat(sh, "matLights[" & $i & "]", l.vpMatrix)
    c.setV4(sh, "shadowTiles[" & $i & "]", c.tileUV(i))
    c.setV4(sh, "shadowCubeTiles[" & $i & "]", c.tileUV(i))
  # Bind the shadow atlases (dummy white fills the slots otherwise).
  if c.atlas2d.tex.internalTex != nil:
    let l = c.loc(sh, "shadowAtlas")
    if l >= 0: SetShaderValueTexture(sh, l, c.atlas2d.tex)
  if c.atlasCube.tex.internalTex != nil:
    let l = c.loc(sh, "shadowCubeAtlas")
    if l >= 0: SetShaderValueTexture(sh, l, c.atlasCube.tex)

# ------------------------------------------------------------ context API
proc RLG_CreateContext*(): RLG_Context =
  ## Create a new lighting context with the original's defaults.
  ## Does not make it active (call RLG_SetContext). Shaders load
  ## immediately when the window is ready, otherwise on first use.
  result = RLG_Context()
  result.colAmbient = vec3(0.1, 0.1, 0.1)
  result.viewPos = vec3(0, 0, 0)
  result.useMaps[MATERIAL_MAP_ALBEDO.ord] = true
  for i in 0 ..< RLG_MAX_LIGHTS_PER_MATERIAL:
    result.lights[i] = LightState(
      typ: RLG_DIRLIGHT, color: vec3(1, 1, 1), energy: 1,
      specular: 1, size: 0, innerCutOff: 180, outerCutOff: 180,
      distance: 8, attenuation: 1)
  let white = ensureWhiteTexture()
  for i in 0 ..< MAX_MATERIAL_MAPS:
    result.defaultMaps[i] = MaterialMap(color: BLACK)
  result.defaultMaps[MATERIAL_MAP_ALBEDO.ord] =
    MaterialMap(texture: white, color: WHITE)
  result.defaultMaps[MATERIAL_MAP_METALNESS.ord] =
    MaterialMap(texture: white, color: BLACK, value: 0.5)
  result.defaultMaps[MATERIAL_MAP_ROUGHNESS.ord] =
    MaterialMap(texture: white, color: BLACK, value: 0.5)
  result.defaultMaps[MATERIAL_MAP_OCCLUSION.ord] =
    MaterialMap(texture: white, color: BLACK, value: 0)
  result.defaultMaps[MATERIAL_MAP_EMISSION.ord] =
    MaterialMap(texture: white, color: BLACK)
  result.defaultMaps[MATERIAL_MAP_HEIGHT.ord] =
    MaterialMap(texture: white, color: BLACK, value: 0.05)
  if ready:
    ensureShaders(result)

proc RLG_DestroyContext*(ctx: RLG_Context) =
  ## Destroy a context, releasing its shaders and shadow atlases.
  if ctx == nil or ctx.destroyed:
    return
  ctx.destroyed = true
  if activeCtx == ctx:
    activeCtx = nil
  for kind in RLG_Shader:
    if ctx.shaders[kind.ord].id != 0:
      UnloadShader(ctx.shaders[kind.ord])
      ctx.shaders[kind.ord] = Shader()
  if ready:
    for atlas in [ctx.atlas2d, ctx.atlasCube]:
      if atlas.tex.internalTex != nil:
        unregisterTextureId(atlas.tex.id, atlas.tex.internalTex)
        releaseGPUTexture(device,
          cast[GPUTexture](atlas.tex.internalTex))
      if atlas.depthTex != nil:
        releaseGPUTexture(device, cast[GPUTexture](atlas.depthTex))
    for r in ctx.retired:
      unregisterTextureId(r.id, r.tex)
      if r.tex != nil:
        releaseGPUTexture(device, cast[GPUTexture](r.tex))
      if r.depth != nil:
        releaseGPUTexture(device, cast[GPUTexture](r.depth))
  ctx.retired.setLen(0)

proc RLG_SetContext*(ctx: RLG_Context) =
  ## Set the active lighting context (nil clears it).
  activeCtx = ctx

proc RLG_GetContext*(): RLG_Context =
  ## The currently active lighting context, or nil.
  activeCtx

proc RLG_SetCustomShaderCode*(shader: RLG_Shader, vsCode,
                              fsCode: string) =
  ## Set custom shader code for a shader type. The code is used by
  ## the next RLG_CreateContext and, when a context is active, also
  ## replaces that context's shader immediately. Empty code selects
  ## the default stage, as in LoadShaderFromMemory. Original
  ## rlights-style model/depth GLSL is adapted automatically (see
  ## the module header).
  pendingCustom[shader.ord] = (vsCode, fsCode, true)
  let c = ctx()
  if c != nil and ready and not c.destroyed:
    ensureShaders(c)
    if c.shaders[shader.ord].id != 0:
      UnloadShader(c.shaders[shader.ord])
    loadContextShader(c, shader)

proc RLG_GetShader*(shader: RLG_Shader): ptr Shader =
  ## Pointer to the active context's shader of the given type, or
  ## nil when there is no active context / invalid type. The model
  ## shader's locs are indexed by RLG_ShaderLocationIndex.
  let c = ctx()
  if c == nil:
    return nil
  ensureShaders(c)
  addr c.shaders[shader.ord]

proc EXT_LoadShaderEx*(vsCodes, fsCodes: openArray[string],
                       vsCount: int = -1,
                       fsCount: int = -1): uint32 =
  ## Load a shader from concatenated code chunks (the first vsCount
  ## / fsCount chunks, all of them by default) and return its id,
  ## compatible with rayndl's Shader.id / Material.shaderId.
  var vs, fs = ""
  let nv = if vsCount < 0: vsCodes.len
           else: min(vsCount, vsCodes.len)
  let nf = if fsCount < 0: fsCodes.len
           else: min(fsCount, fsCodes.len)
  for i in 0 ..< nv: vs.add vsCodes[i]
  for i in 0 ..< nf: fs.add fsCodes[i]
  LoadShaderFromMemory(vs, fs).id

# ------------------------------------------------------ view / ambient
proc RLG_SetViewPosition*(x, y, z: float32) =
  ## Set the view position (your camera position).
  let c = ctx()
  if c != nil: c.viewPos = vec3(x, y, z)
proc RLG_SetViewPositionV*(position: Vector3) =
  let c = ctx()
  if c != nil: c.viewPos = position
proc RLG_GetViewPosition*(): Vector3 =
  let c = ctx()
  if c != nil: c.viewPos else: vec3(0, 0, 0)

proc RLG_SetAmbientColor*(color: Color) =
  ## Set the ambient color.
  let c = ctx()
  if c != nil:
    c.colAmbient = vec3(color.r.float32 / 255,
                        color.g.float32 / 255,
                        color.b.float32 / 255)
proc RLG_GetAmbientColor*(): Color =
  let c = ctx()
  if c == nil:
    return Color(r: 25, g: 25, b: 25, a: 255)
  Color(r: uint8(clamp(c.colAmbient.x, 0, 1) * 255),
        g: uint8(clamp(c.colAmbient.y, 0, 1) * 255),
        b: uint8(clamp(c.colAmbient.z, 0, 1) * 255), a: 255)

proc RLG_SetParallaxLayers*(min, max: int) =
  ## Set the minimum/maximum layers for parallax mapping
  ## (0/0 = simple parallax, as in the original).
  let c = ctx()
  if c != nil:
    c.parallaxMin = min
    c.parallaxMax = max
proc RLG_GetParallaxLayers*(min, max: var int) =
  let c = ctx()
  if c != nil:
    min = c.parallaxMin
    max = c.parallaxMax

# ------------------------------------------------------------- material maps
proc RLG_UseMap*(mapIndex: int, active: bool) =
  ## Activate/deactivate texture sampling for a material map.
  let c = ctx()
  if c != nil and validMap(mapIndex):
    c.useMaps[mapIndex] = active
proc RLG_UseMap*(mapIndex: MaterialMapIndex, active: bool) =
  RLG_UseMap(mapIndex.ord, active)
proc RLG_IsMapUsed*(mapIndex: int): bool =
  let c = ctx()
  c != nil and validMap(mapIndex) and c.useMaps[mapIndex]
proc RLG_IsMapUsed*(mapIndex: MaterialMapIndex): bool =
  RLG_IsMapUsed(mapIndex.ord)

proc RLG_UseDefaultMap*(mapIndex: int, active: bool) =
  ## Use the context's default map instead of the model's map.
  let c = ctx()
  if c != nil and validMap(mapIndex):
    c.usedDefaultMaps[mapIndex] = active
proc RLG_UseDefaultMap*(mapIndex: MaterialMapIndex, active: bool) =
  RLG_UseDefaultMap(mapIndex.ord, active)
proc RLG_SetDefaultMap*(mapIndex: int, map: MaterialMap) =
  let c = ctx()
  if c != nil and validMap(mapIndex):
    c.defaultMaps[mapIndex] = map
proc RLG_SetDefaultMap*(mapIndex: MaterialMapIndex,
                        map: MaterialMap) =
  RLG_SetDefaultMap(mapIndex.ord, map)
proc RLG_GetDefaultMap*(mapIndex: int): MaterialMap =
  let c = ctx()
  if c != nil and validMap(mapIndex):
    # Fill in the shared 1x1 white texture lazily (context may have
    # been created before InitWindow).
    if c.defaultMaps[mapIndex].texture.id == 0 and ready:
      c.defaultMaps[mapIndex].texture = ensureWhiteTexture()
    c.defaultMaps[mapIndex]
  else:
    MaterialMap()
proc RLG_GetDefaultMap*(mapIndex: MaterialMapIndex): MaterialMap =
  RLG_GetDefaultMap(mapIndex.ord)
proc RLG_IsDefaultMapUsed*(mapIndex: int): bool =
  let c = ctx()
  c != nil and validMap(mapIndex) and c.usedDefaultMaps[mapIndex]
proc RLG_IsDefaultMapUsed*(mapIndex: MaterialMapIndex): bool =
  RLG_IsDefaultMapUsed(mapIndex.ord)

# ------------------------------------------------------------------ lights
proc RLG_UseLight*(light: int, active: bool) =
  ## Activate/deactivate a light (0 ..< RLG_MAX_LIGHTS_PER_MATERIAL).
  let c = ctx()
  if c != nil and validLight(light):
    c.lights[light].enabled = active
proc RLG_IsLightUsed*(light: int): bool =
  let c = ctx()
  c != nil and validLight(light) and c.lights[light].enabled
proc RLG_ToggleLight*(light: int) =
  let c = ctx()
  if c != nil and validLight(light):
    c.lights[light].enabled = not c.lights[light].enabled

proc RLG_EnableShadow*(light: int, shadowMapResolution: int) # forward
proc RLG_DisableShadow*(light: int) # forward

proc RLG_SetLightType*(light: int, typ: RLG_LightType) =
  ## Set the type of a light. Changing the type of a shadow light
  ## recreates its shadow map at the same resolution (and resets
  ## the bias to the new type's default), as in the original.
  let c = ctx()
  if c == nil or not validLight(light):
    return
  if c.lights[light].typ != typ:
    let hadShadow = c.lights[light].shadow
    let res = c.lights[light].shadowRes
    if hadShadow:
      RLG_DisableShadow(light)
    c.lights[light].typ = typ
    if hadShadow:
      RLG_EnableShadow(light, res)
proc RLG_GetLightType*(light: int): RLG_LightType =
  let c = ctx()
  if c != nil and validLight(light):
    c.lights[light].typ
  else:
    RLG_DIRLIGHT

proc RLG_SetLightValue*(light: int, property: RLG_LightProperty,
                        value: float32) =
  ## Set a float light property (energy, specular, size, cutoffs in
  ## degrees, distance, attenuation; color sets a gray color).
  let c = ctx()
  if c == nil or not validLight(light):
    return
  case property
  of RLG_LIGHT_COLOR:
    c.lights[light].color = vec3(value, value, value)
  of RLG_LIGHT_ENERGY: c.lights[light].energy = value
  of RLG_LIGHT_SPECULAR: c.lights[light].specular = value
  of RLG_LIGHT_SIZE: c.lights[light].size = value
  of RLG_LIGHT_INNER_CUTOFF: c.lights[light].innerCutOff = value
  of RLG_LIGHT_OUTER_CUTOFF: c.lights[light].outerCutOff = value
  of RLG_LIGHT_DISTANCE: c.lights[light].distance = value
  of RLG_LIGHT_ATTENUATION: c.lights[light].attenuation = value
  else: discard

proc RLG_SetLightXYZ*(light: int, property: RLG_LightProperty,
                      x, y, z: float32) =
  ## Set a Vector3 light property (position, direction, color).
  let c = ctx()
  if c == nil or not validLight(light):
    return
  case property
  of RLG_LIGHT_POSITION: c.lights[light].position = vec3(x, y, z)
  of RLG_LIGHT_DIRECTION: c.lights[light].direction = vec3(x, y, z)
  of RLG_LIGHT_COLOR: c.lights[light].color = vec3(x, y, z)
  else: discard

proc RLG_SetLightVec3*(light: int, property: RLG_LightProperty,
                       value: Vector3) =
  RLG_SetLightXYZ(light, property, value.x, value.y, value.z)

proc RLG_SetLightColor*(light: int, color: Color) =
  let c = ctx()
  if c != nil and validLight(light):
    c.lights[light].color = vec3(color.r.float32 / 255,
                                 color.g.float32 / 255,
                                 color.b.float32 / 255)

proc RLG_GetLightValue*(light: int,
                        property: RLG_LightProperty): float32 =
  let c = ctx()
  if c == nil or not validLight(light):
    return 0
  case property
  of RLG_LIGHT_ENERGY: c.lights[light].energy
  of RLG_LIGHT_SPECULAR: c.lights[light].specular
  of RLG_LIGHT_SIZE: c.lights[light].size
  of RLG_LIGHT_INNER_CUTOFF: c.lights[light].innerCutOff
  of RLG_LIGHT_OUTER_CUTOFF: c.lights[light].outerCutOff
  of RLG_LIGHT_DISTANCE: c.lights[light].distance
  of RLG_LIGHT_ATTENUATION: c.lights[light].attenuation
  else: 0

proc RLG_GetLightVec3*(light: int,
                       property: RLG_LightProperty): Vector3 =
  let c = ctx()
  if c == nil or not validLight(light):
    return vec3(0, 0, 0)
  case property
  of RLG_LIGHT_POSITION: c.lights[light].position
  of RLG_LIGHT_DIRECTION: c.lights[light].direction
  of RLG_LIGHT_COLOR: c.lights[light].color
  else: vec3(0, 0, 0)

proc RLG_GetLightColor*(light: int): Color =
  let c = ctx()
  if c == nil or not validLight(light):
    return BLACK
  let col = c.lights[light].color
  Color(r: uint8(clamp(col.x, 0, 1) * 255),
        g: uint8(clamp(col.y, 0, 1) * 255),
        b: uint8(clamp(col.z, 0, 1) * 255), a: 255)

proc RLG_LightTranslate*(light: int, x, y, z: float32) =
  ## Translate the light position by the given offsets.
  let c = ctx()
  if c != nil and validLight(light):
    c.lights[light].position =
      c.lights[light].position + vec3(x, y, z)
proc RLG_LightTranslateV*(light: int, v: Vector3) =
  RLG_LightTranslate(light, v.x, v.y, v.z)

# Rotation sign conventions match the original (negative angle).
proc RLG_LightRotateX*(light: int, degrees: float32) =
  ## Rotate the light direction around the X axis.
  let c = ctx()
  if c == nil or not validLight(light): return
  let r = degrees * DEG2RAD
  let co = cos(r); let si = sin(r)
  let d = c.lights[light].direction
  c.lights[light].direction =
    vec3(d.x, d.y * co + d.z * si, -d.y * si + d.z * co)
proc RLG_LightRotateY*(light: int, degrees: float32) =
  let c = ctx()
  if c == nil or not validLight(light): return
  let r = degrees * DEG2RAD
  let co = cos(r); let si = sin(r)
  let d = c.lights[light].direction
  c.lights[light].direction =
    vec3(d.x * co - d.z * si, d.y, d.x * si + d.z * co)
proc RLG_LightRotateZ*(light: int, degrees: float32) =
  let c = ctx()
  if c == nil or not validLight(light): return
  let r = degrees * DEG2RAD
  let co = cos(r); let si = sin(r)
  let d = c.lights[light].direction
  c.lights[light].direction =
    vec3(d.x * co + d.y * si, -d.x * si + d.y * co, d.z)
proc RLG_LightRotate*(light: int, axis: Vector3, degrees: float32) =
  ## Rotate the light direction around an arbitrary axis.
  let c = ctx()
  if c == nil or not validLight(light): return
  let half = -degrees * DEG2RAD * 0.5'f32
  let s = sin(half)
  let q = vec4(axis.x * s, axis.y * s, axis.z * s, cos(half))
  let d = c.lights[light].direction
  # v' = q * v * q^-1, expanded (axis assumed normalized, as in the
  # original).
  let u = vec3(q.x, q.y, q.z)
  let rotated = d + cross(u, cross(u, d) + d * q.w) * 2.0'f32
  c.lights[light].direction = normalize(rotated)

proc RLG_SetLightTargetV*(light: int, targetPosition: Vector3) =
  ## Point the light at a target position (sets its direction).
  let c = ctx()
  if c != nil and validLight(light):
    c.lights[light].direction =
      normalize(targetPosition - c.lights[light].position)
proc RLG_SetLightTarget*(light: int, x, y, z: float32) =
  RLG_SetLightTargetV(light, vec3(x, y, z))
proc RLG_GetLightTarget*(light: int): Vector3 =
  ## Position + direction, as in the original.
  let c = ctx()
  if c != nil and validLight(light):
    c.lights[light].position + c.lights[light].direction
  else:
    vec3(0, 0, 0)

# ----------------------------------------------------------------- shadows
proc RLG_EnableShadow*(light: int, shadowMapResolution: int) =
  ## Enable shadow casting for a light at the given shadow map
  ## resolution (per tile/face in the atlas). Re-enabling at a
  ## different resolution resets the bias to the type default.
  let c = ctx()
  if c == nil or not validLight(light):
    return
  let res = max(shadowMapResolution, 1)
  if not c.lights[light].shadow or
     c.lights[light].shadowRes != res:
    c.lights[light].shadowRes = res
    c.lights[light].depthBias =
      if c.lights[light].typ == RLG_OMNILIGHT: 0.05'f32
      else: 0.0002'f32
  c.lights[light].shadow = true
  if ready:
    discard c.ensureAtlas(c.shadowKind(light))

proc RLG_DisableShadow*(light: int) =
  let c = ctx()
  if c != nil and validLight(light) and c.lights[light].shadow:
    c.lights[light].shadow = false
    c.lights[light].shadowRes = 0
    c.lights[light].hasVp = false

proc RLG_IsShadowEnabled*(light: int): bool =
  let c = ctx()
  c != nil and validLight(light) and c.lights[light].shadow

proc RLG_SetShadowBias*(light: int, value: float32) =
  let c = ctx()
  if c != nil and validLight(light):
    c.lights[light].depthBias = value
proc RLG_GetShadowBias*(light: int): float32 =
  let c = ctx()
  if c != nil and validLight(light):
    c.lights[light].depthBias
  else:
    0

proc RLG_GetShadowMap*(light: int): Texture =
  ## The shadow atlas texture containing this light's tile (see the
  ## module header for the layout), or an empty texture when the
  ## light has no shadow map.
  let c = ctx()
  if c == nil or not validLight(light) or
     not c.lights[light].shadow:
    return Texture()
  if c.shadowKind(light) == 0:
    c.atlas2d.tex
  else:
    c.atlasCube.tex

proc RLG_GetLightViewProj*(light: int): Matrix =
  ## Light view-projection matrix used for shadow sampling
  ## (rayndl extension; identity when unavailable).
  let c = ctx()
  if c == nil or not validLight(light):
    return Matrix(m0: 1, m5: 1, m10: 1, m15: 1)
  # Transposed like setMat does internally, so a plain
  # SetShaderValueMatrix delivers the matrix itself.
  let v = c.lights[light].vpMatrix
  Matrix(m0: v.m0, m1: v.m4, m2: v.m8, m3: v.m12,
         m4: v.m1, m5: v.m5, m6: v.m9, m7: v.m13,
         m8: v.m2, m9: v.m6, m10: v.m10, m11: v.m14,
         m12: v.m3, m13: v.m7, m14: v.m11, m15: v.m15)

proc RLG_ShadowDebugInfo*(): string =
  ## Diagnostic snapshot of the 2D shadow atlas (rayndl extension).
  let c = ctx()
  if c == nil: return "no ctx"
  let a = c.atlas2d
  "atlas fmt=" & $a.format & " " & $a.w & "x" & $a.h &
    " tex=" & $(a.tex.internalTex != nil) &
    " depth=" & $(a.depthTex != nil) &
    " id=" & $a.tex.id &
    " shadow=" & $c.lights[0].shadow &
    " hasVp=" & $c.lights[0].hasVp &
    " locMat=" & $c.loc(c.shaders[RLG_SHADER_MODEL.ord],
                        "matLights[0]") &
    " locAtlas=" & $c.loc(c.shaders[RLG_SHADER_MODEL.ord],
                          "shadowAtlas") &
    " locShadow=" & $c.loc(c.shaders[RLG_SHADER_MODEL.ord],
                           "lights[0].shadow") &
    " locTiles=" & $c.loc(c.shaders[RLG_SHADER_MODEL.ord],
                          "shadowTiles[0]") &
    " shIds=" & $c.shaders[0].id & "," & $c.shaders[1].id & "," &
    $c.shaders[2].id & "," & $c.shaders[3].id & "," &
    $c.shaders[4].id & "," & $c.shaders[5].id

proc clearTileQuad(tile: tuple[x, y, size: int],
                   color: Color = WHITE) =
  ## Fill the tile with `color` and depth 1 (color and depth
  ## buffer), without touching the rest of the target. A quad is
  ## used instead of a segment clear: SDL_GPU cycles cleared
  ## targets, which would drop the other faces/tiles.
  batchBeginEx(BatchState(prim: pkTri, texKind: tkNone,
    depthTest: false, depthWrite: true,
    scissor: [tile.x, tile.y, tile.size, tile.size]))
  batchVert([-1'f32, 1, 1, 1], color)
  batchVert([1'f32, 1, 1, 1], color)
  batchVert([1'f32, -1, 1, 1], color)
  batchVert([-1'f32, 1, 1, 1], color)
  batchVert([1'f32, -1, 1, 1], color)
  batchVert([-1'f32, -1, 1, 1], color)

proc RLG_UpdateShadowMap*(light: int, drawFunc: RLG_DrawFunc) =
  ## Render the shadow casters for a light: drawFunc receives the
  ## depth shader and should draw casters with RLG_CastMesh /
  ## RLG_CastModel / RLG_CastModelEx. Call inside BeginDrawing
  ## (before BeginMode3D) or before BeginDrawing, once per frame
  ## per shadow light, as in the original examples.
  let c = ctx()
  if c == nil or not validLight(light):
    return
  if drawFunc == nil:
    logMsg("rlights: RLG_UpdateShadowMap drawFunc is nil")
    return
  if not c.lights[light].shadow:
    logMsg("rlights: light " & $light &
           " does not support shadow casting (RLG_EnableShadow first)")
    return
  if not ready:
    return
  ensureShaders(c)
  let kind = c.shadowKind(light)
  if not c.ensureAtlas(kind):
    return
  let atlas = if kind == 0: c.atlas2d else: c.atlasCube
  let shaderKind = if kind == 1: RLG_SHADER_DEPTH_CUBEMAP
                   else: RLG_SHADER_DEPTH
  let shader = c.shaders[shaderKind.ord]
  if shader.id == 0:
    return
  if kind == 1:
    c.setV3(shader, "lightPos", c.lights[light].position)
    c.setF(shader, "farPlane", c.omniFar())
  # Save the state the cast pass overrides.
  let savedCam = cam3d
  let savedViewProj = viewProj
  let savedInMode3d = inMode3d
  let savedShader = activeShader
  let savedBlend = blendMode
  let savedTargetDepth = targetStack.len
  let savedScissorDepth = scissorStack.len
  activeShader = nil
  blendMode = 0
  inMode3d = true
  targetStack.add Target(tex: atlas.tex.internalTex,
    depth: atlas.depthTex, w: atlas.w, h: atlas.h,
    format: atlas.format, samples: GPU_SAMPLECOUNT_1,
    isScreen: false)
  pushSegmentForTarget()
  # Real GPU clear (white = far) on the atlas segment: this also
  # cycles the atlas texture, which SDL_GPU requires for a render
  # target reused every frame and sampled later in the same frame.
  # Without cycling, the previous frame's sampling is still in
  # flight on real GPUs (tile-based Mali returned a black atlas;
  # SwiftShader serializes and hid the hazard).
  requestClear(WHITE)
  let segIdx = segments.len - 1
  let iterations = if kind == 1: 6 else: 1
  for face in 0 ..< iterations:
    let (vp, cam) = c.lightViewProj(light, face)
    cam3d = cam
    viewProj = vp
    if kind == 0:
      c.lights[light].vpMatrix = matFromArray(vp)
      c.lights[light].hasVp = true
    let tile = c.tileRect(light, face)
    scissorStack.add [tile.x, tile.y, tile.size, tile.size]
    let cmdStart = segments[segIdx].cmds.len
    clearTileQuad(tile)
    drawFunc(shader)
    # Restrict everything the cast pass drew to the tile viewport
    # (the light projection maps NDC onto the whole atlas).
    for n in cmdStart ..< segments[segIdx].cmds.len:
      segments[segIdx].cmds[n].viewportOn = true
      segments[segIdx].cmds[n].viewport =
        [tile.x, tile.y, tile.size, tile.size]
    scissorStack.setLen(savedScissorDepth)
  targetStack.setLen(savedTargetDepth)
  pushSegmentForTarget()
  cam3d = savedCam
  viewProj = savedViewProj
  inMode3d = savedInMode3d
  activeShader = savedShader
  blendMode = savedBlend

# ------------------------------------------------------------ cast / draw
proc RLG_CastMesh*(shader: Shader, mesh: Mesh, transform: Matrix) =
  ## Draw a mesh into the shadow map with the depth shader passed
  ## to the RLG_UpdateShadowMap callback.
  if shader.id == 0:
    return
  var material = LoadMaterialDefault()
  material.shaderId = shader.id.int
  let saved = activeShader
  activeShader = nil
  DrawMesh(mesh, material, transform)
  activeShader = saved

proc modelTransform(model: Model, position, rotationAxis: Vector3,
                    rotationAngle: float32, scale: Vector3): Matrix =
  ## Same composition as rayndl's DrawModelEx (and the original's
  ## DrawModelEx): translation * rotation * scale * model.transform.
  result = matTranslate(position.x, position.y, position.z)
  if rotationAngle != 0 and rotationAxis.length > 1e-9:
    result = matMul(result, matRotateAxis(rotationAxis, rotationAngle))
  result = matMul(result, matScale(scale.x, scale.y, scale.z))
  result = matMul(result, model.transform)

proc RLG_CastModelEx*(shader: Shader, model: Model,
                      position, rotationAxis: Vector3,
                      rotationAngle: float32, scale: Vector3) =
  let transform = modelTransform(model, position, rotationAxis,
                                 rotationAngle, scale)
  for mesh in model.meshes:
    RLG_CastMesh(shader, mesh, transform)

proc RLG_CastModel*(shader: Shader, model: Model, position: Vector3,
                    scale: float32) =
  RLG_CastModelEx(shader, model, position, vec3(0, 1, 0), 0,
                  vec3(scale, scale, scale))

proc prepareDrawMaterial(c: RLG_Context,
                         material: Material): tuple[mat: Material,
                                                    ok: bool] =
  ## Shared RLG_DrawMesh/RLG_DrawMeshInstanced setup: default-map
  ## textures, shadow atlases, material maps and the uniform sync.
  ## ok is false when there is no usable model shader (no shader
  ## compiler on this machine), so callers fall back to CPU
  ## lighting and the scene still renders (see module header).
  ensureShaders(c)
  let sh = c.shaders[RLG_SHADER_MODEL.ord]
  if sh.id == 0:
    return (material, false)
  # Make sure default-map textures exist when used.
  for i in 0 ..< MAX_MATERIAL_MAPS:
    if c.usedDefaultMaps[i] and
       c.defaultMaps[i].texture.id == 0 and ready:
      c.defaultMaps[i].texture = ensureWhiteTexture()
  discard c.ensureAtlas(0)
  discard c.ensureAtlas(1)
  var mat = material
  if mat.maps.len < MAX_MATERIAL_MAPS:
    let oldLen = mat.maps.len
    mat.maps.setLen(MAX_MATERIAL_MAPS)
    for i in oldLen ..< MAX_MATERIAL_MAPS:
      mat.maps[i].color = BLACK
  for i in 0 ..< MAX_MATERIAL_MAPS:
    if c.usedDefaultMaps[i]:
      mat.maps[i] = c.defaultMaps[i]
  mat.shaderId = sh.id.int
  c.syncModelUniforms(mat)
  (mat, true)

proc RLG_DrawMesh*(mesh: Mesh, material: Material,
                   transform: Matrix) =
  ## Draw a mesh with the context's lighting shader. Material maps
  ## are taken from the material, or from the context's default
  ## maps where RLG_UseDefaultMap is on.
  let c = ctx()
  if c == nil:
    DrawMesh(mesh, material, transform)
    return
  let (mat, ok) = c.prepareDrawMaterial(material)
  if not ok:
    DrawMesh(mesh, material, transform)
    return
  let saved = activeShader
  activeShader = nil
  DrawMesh(mesh, mat, transform)
  activeShader = saved

proc RLG_DrawMeshInstanced*(mesh: Mesh, material: Material,
                            transforms: openArray[Matrix]) =
  ## Draw many instances of a mesh with the context's lighting
  ## shader, one transform per instance (rayndl extension: rlights.h
  ## has no instanced draw; this mirrors raylib's
  ## DrawMeshInstanced). The lighting uniforms are synced once for
  ## the whole batch. Instance normals use mat3(transform), so
  ## non-uniform instance scales skew the lighting. A custom model
  ## shader (RLG_SetCustomShaderCode) must declare
  ## `in mat4 instanceTransform;` and `uniform int useInstancing;`
  ## and apply them like the embedded shader does, or every
  ## instance lands on the same spot.
  let c = ctx()
  if c == nil:
    DrawMeshInstanced(mesh, material, transforms)
    return
  let (mat, ok) = c.prepareDrawMaterial(material)
  if not ok:
    DrawMeshInstanced(mesh, material, transforms)
    return
  # syncModelUniforms reset useInstancing to 0; the batch snapshots
  # uniforms per draw, so setting it now only affects this batch.
  c.setI(c.shaders[RLG_SHADER_MODEL.ord], "useInstancing", 1)
  let saved = activeShader
  activeShader = nil
  DrawMeshInstanced(mesh, mat, transforms)
  activeShader = saved

proc RLG_DrawModelEx*(model: Model, position, rotationAxis: Vector3,
                      rotationAngle: float32, scale: Vector3,
                      tint: Color) =
  ## Draw a model with the context's lighting shader; tint
  ## multiplies the albedo color, as in the original.
  let transform = modelTransform(model, position, rotationAxis,
                                 rotationAngle, scale)
  for i, mesh in model.meshes:
    let matIdx = if i < model.meshMaterial.len: model.meshMaterial[i]
                 else: 0
    var material =
      if matIdx >= 0 and matIdx < model.materials.len:
        model.materials[matIdx]
      elif model.materials.len > 0:
        model.materials[0]
      else:
        LoadMaterialDefault()
    if material.maps.len < MAX_MATERIAL_MAPS:
      let oldLen = material.maps.len
      material.maps.setLen(MAX_MATERIAL_MAPS)
      for n in oldLen ..< MAX_MATERIAL_MAPS:
        material.maps[n].color = BLACK
    let diffuse = material.maps[MATERIAL_MAP_ALBEDO.ord].color
    material.maps[MATERIAL_MAP_ALBEDO.ord].color = Color(
      r: uint8(diffuse.r.int * tint.r.int div 255),
      g: uint8(diffuse.g.int * tint.g.int div 255),
      b: uint8(diffuse.b.int * tint.b.int div 255),
      a: uint8(diffuse.a.int * tint.a.int div 255))
    RLG_DrawMesh(mesh, material, transform)

proc RLG_DrawModel*(model: Model, position: Vector3, scale: float32,
                    tint: Color) =
  RLG_DrawModelEx(model, position, vec3(0, 1, 0), 0,
                  vec3(scale, scale, scale), tint)

# ----------------------------------------------------------------- skybox
const CubeCorners: array[8, Vector3] = [
  vec3(-0.5, -0.5, 0.5), vec3(0.5, -0.5, 0.5),
  vec3(0.5, 0.5, 0.5), vec3(-0.5, 0.5, 0.5),
  vec3(-0.5, -0.5, -0.5), vec3(0.5, -0.5, -0.5),
  vec3(0.5, 0.5, -0.5), vec3(-0.5, 0.5, -0.5)]
const CubeIndices: array[36, int] = [
  0, 1, 2, 2, 3, 0,   # front
  1, 5, 6, 6, 2, 1,   # right
  5, 4, 7, 7, 6, 5,   # back
  4, 0, 3, 3, 7, 4,   # left
  3, 2, 6, 6, 7, 3,   # top
  4, 5, 1, 1, 0, 4]   # bottom

proc drawCubeWithShader(c: RLG_Context, shader: Shader,
                        tex: Texture2D, depthTest: bool) =
  ## Emit the unit cube with a context shader; the source texture
  ## binds to sampler slot 0 (and by name through extraTextures).
  let gpu = shaderById.getOrDefault(shader.id)
  if gpu == nil:
    return
  let resolved = resolveTexture(tex)
  batchBeginEx(BatchState(prim: pkTri, texKind: tkColor,
    tex: resolved.internalTex, sampler: resolved.internalSampler,
    depthTest: depthTest, depthWrite: false,
    scissor: if scissorStack.len > 0: scissorStack[^1]
             else: [-1, -1, -1, -1],
    shader: gpu, useShaderOverride: true))
  for idx in CubeIndices:
    let p = CubeCorners[idx]
    vert3dEx(p, WHITE, vec2(0, 0),
             VertAttrs(modelPos: p, hasModelPos: true,
                       normal: normalize(p)))

proc makeCubeTexture(size: int, format: GPUTextureFormat,
                     pixelFormat: int): TextureCubemap =
  var info = GPUTextureCreateInfo(type: GPU_TEXTURETYPE_CUBE,
    format: format,
    usage: GPU_TEXTUREUSAGE_COLOR_TARGET.uint32 or
           GPU_TEXTUREUSAGE_SAMPLER.uint32,
    width: size.uint32, height: size.uint32, layerCountOrDepth: 6,
    numLevels: 1, sampleCount: GPU_SAMPLECOUNT_1)
  let tex = createGPUTexture(device, addr info)
  if tex == nil:
    logMsg("rlights: cubemap creation failed: " & $getError())
    return TextureCubemap()
  result = TextureCubemap(id: nextTexId, width: size, height: size,
    mipmaps: 1, format: pixelFormat,
    internalTex: cast[pointer](tex),
    internalFilter: TEXTURE_FILTER_BILINEAR.ord,
    internalWrap: TEXTURE_WRAP_CLAMP.ord)
  inc nextTexId
  result.internalSampler = samplerFor(TEXTURE_FILTER_BILINEAR.ord,
                                      TEXTURE_WRAP_CLAMP.ord)
  registerTextureId(result.id, result.internalTex,
                    result.internalSampler, size, size, format,
                    isCube = true)

proc gpuFormatForPixelFormat(format: int):
    tuple[gpu: GPUTextureFormat, pixel: int] =
  case format
  of PIXELFORMAT_UNCOMPRESSED_R32G32B32A32.ord:
    (GPU_TEXTUREFORMAT_R32G32B32A32_FLOAT, format)
  of PIXELFORMAT_UNCOMPRESSED_R16G16B16A16.ord:
    (GPU_TEXTUREFORMAT_R16G16B16A16_FLOAT, format)
  of PIXELFORMAT_UNCOMPRESSED_R32.ord:
    (GPU_TEXTUREFORMAT_R32_FLOAT, format)
  of PIXELFORMAT_UNCOMPRESSED_R16.ord:
    (GPU_TEXTUREFORMAT_R16_FLOAT, format)
  else:
    (GPU_TEXTUREFORMAT_R8G8B8A8_UNORM,
     PIXELFORMAT_UNCOMPRESSED_R8G8B8A8.ord)

proc renderCubemapFaces(c: RLG_Context, shader: Shader,
                        source: Texture2D, dest: TextureCubemap,
                        destFormat: GPUTextureFormat) =
  ## Render the 6 faces of dest with shader (equirectangular
  ## conversion or irradiance convolution), queueing the passes in
  ## drawing order. The source texture must not be dest.
  if shader.id == 0 or dest.internalTex == nil:
    return
  let size = dest.width
  let depth = createGpuTexture(size, size, depthFormat,
    GPU_TEXTUREUSAGE_DEPTH_STENCIL_TARGET.uint32)
  const dirs: array[6, Vector3] = [
    vec3(1, 0, 0), vec3(-1, 0, 0), vec3(0, 1, 0),
    vec3(0, -1, 0), vec3(0, 0, 1), vec3(0, 0, -1)]
  # Camera ups matching Vulkan cubemap face orientation (image
  # top = +Y on side faces); the OpenGL original uses the opposite
  # ups because its framebuffer/texture origins are flipped.
  const ups: array[6, Vector3] = [
    vec3(0, 1, 0), vec3(0, 1, 0), vec3(0, 0, -1),
    vec3(0, 0, 1), vec3(0, 1, 0), vec3(0, 1, 0)]
  let savedCam = cam3d
  let savedViewProj = viewProj
  let savedInMode3d = inMode3d
  let savedShader = activeShader
  let savedBlend = blendMode
  let savedTargetDepth = targetStack.len
  activeShader = nil
  blendMode = 0
  inMode3d = true
  # Bind the source by sampler name as well as slot 0.
  for name in ["equirectangularMap", "environmentMap"]:
    let l = c.loc(shader, name)
    if l >= 0:
      SetShaderValueTexture(shader, l, source)
  for face in 0 .. 5:
    let cam = Camera3D(position: vec3(0, 0, 0), target: dirs[face],
      up: ups[face], fovy: 90, projection: CAMERA_PERSPECTIVE.ord)
    cam3d = cam
    viewProj = mulMat(perspMat(90, 1, 0.1, 10),
                      lookAtMat(vec3(0, 0, 0), dirs[face], ups[face]))
    targetStack.add Target(tex: dest.internalTex,
      depth: cast[pointer](depth), w: size, h: size,
      format: destFormat, samples: GPU_SAMPLECOUNT_1,
      isScreen: false, layer: face)
    pushSegmentForTarget()
    # No segment clear (SDL_GPU would cycle the cubemap and drop
    # the faces rendered before); paint the face black instead.
    clearTileQuad((0, 0, size), BLACK)
    c.drawCubeWithShader(shader, source, depthTest = false)
    targetStack.setLen(savedTargetDepth)
    pushSegmentForTarget()
  cam3d = savedCam
  viewProj = savedViewProj
  inMode3d = savedInMode3d
  activeShader = savedShader
  blendMode = savedBlend
  # The depth texture is only referenced by the queued segments;
  # retire it with the context (released in RLG_DestroyContext).
  c.retired.add (nil, cast[pointer](depth), 0'u32)

proc generateIrradiance(c: RLG_Context, skybox: var RLG_Skybox,
                        gpuFormat: GPUTextureFormat,
                        pixelFormat: int) =
  var size = skybox.cubemap.width div 16
  if size < 8: size = 8
  skybox.irradiance = makeCubeTexture(size, gpuFormat, pixelFormat)
  if skybox.irradiance.internalTex != nil:
    c.renderCubemapFaces(
      c.shaders[RLG_SHADER_IRRADIANCE_CONVOLUTION.ord],
      skybox.cubemap, skybox.irradiance, gpuFormat)

proc RLG_LoadSkybox*(skyboxFileName: string): RLG_Skybox =
  ## Load a skybox from a cubemap-layout image file (layout
  ## auto-detected) and generate its irradiance cubemap. Needs an
  ## active context for the irradiance pass.
  let c = ctx()
  var img = LoadImage(skyboxFileName)
  if not IsImageValid(img):
    return RLG_Skybox()
  result.cubemap = LoadTextureCubemap(img, CUBEMAP_LAYOUT_AUTO_DETECT)
  UnloadImage(img)
  if result.cubemap.internalTex == nil:
    return RLG_Skybox()
  SetTextureFilter(result.cubemap, TEXTURE_FILTER_BILINEAR)
  SetTextureWrap(result.cubemap, TEXTURE_WRAP_CLAMP)
  result.isHDR = false
  if c != nil and ready:
    ensureShaders(c)
    c.generateIrradiance(result, GPU_TEXTUREFORMAT_R8G8B8A8_UNORM,
                         PIXELFORMAT_UNCOMPRESSED_R8G8B8A8.ord)
  else:
    logMsg("rlights: RLG_LoadSkybox without active context; " &
           "irradiance not generated")

proc RLG_LoadSkyboxHDR*(skyboxFileName: string, size: int,
                        format: int): RLG_Skybox =
  ## Load a skybox from an equirectangular (HDR) panorama: renders
  ## it into a cubemap of the given face size and pixel format, then
  ## generates the irradiance cubemap. Note the panorama is decoded
  ## to RGBA8 by rayndl's texture path (values above 1.0 clamp);
  ## `format` controls the cubemap storage format.
  let c = ctx()
  if c == nil or not ready:
    logMsg("rlights: RLG_LoadSkyboxHDR needs an active context " &
           "and a ready window")
    return RLG_Skybox()
  ensureShaders(c)
  let panorama = LoadTexture(skyboxFileName)
  if panorama.internalTex == nil:
    return RLG_Skybox()
  let (gpuFormat, pixelFormat) = gpuFormatForPixelFormat(format)
  let faceSize = max(size, 1)
  result.cubemap = makeCubeTexture(faceSize, gpuFormat, pixelFormat)
  if result.cubemap.internalTex == nil:
    UnloadTexture(panorama)
    return RLG_Skybox()
  c.renderCubemapFaces(
    c.shaders[RLG_SHADER_EQUIRECTANGULAR_TO_CUBEMAP.ord],
    panorama, result.cubemap, gpuFormat)
  c.generateIrradiance(result, gpuFormat, pixelFormat)
  result.isHDR = true
  # The panorama is referenced by the queued face passes; retire it
  # with the context instead of unloading it now.
  c.retired.add (panorama.internalTex, nil, panorama.id)

proc RLG_UnloadSkybox*(skybox: RLG_Skybox) =
  ## Unload a skybox's cubemap and irradiance textures.
  if skybox.cubemap.internalTex != nil:
    UnloadTexture(skybox.cubemap)
  if skybox.irradiance.internalTex != nil:
    UnloadTexture(skybox.irradiance)

proc RLG_DrawSkybox*(skybox: RLG_Skybox) =
  ## Draw the skybox. Call inside BeginMode3D; depth test is on and
  ## depth write off, with clip z at the far plane, so it can be
  ## drawn before or after the scene.
  let c = ctx()
  if c == nil or not ready or skybox.cubemap.internalTex == nil:
    return
  ensureShaders(c)
  let sh = c.shaders[RLG_SHADER_SKYBOX.ord]
  if sh.id == 0:
    return
  let l = c.loc(sh, "environmentMap")
  if l >= 0:
    SetShaderValueTexture(sh, l, skybox.cubemap)
  let g = c.loc(sh, "doGamma")
  if g >= 0:
    SetShaderValue(sh, g, if skybox.isHDR: 1'i32 else: 0'i32)
  let saved = activeShader
  activeShader = nil
  c.drawCubeWithShader(sh, skybox.cubemap, depthTest = true)
  activeShader = saved
