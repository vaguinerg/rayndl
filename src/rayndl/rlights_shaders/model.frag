#version 450
// rayndl rlights (lean) model fragment shader: diffuse + Blinn
// specular + ambient, up to 8 lights, one shadow atlas (depth in
// the R channel), PCF 3x3. Samplers: texture0 albedo, texture2
// normal, texture4 occlusion, texture5 emission, texture11
// shadow atlas. FS samplers set=2, FS uniforms set=3.
layout(location = 0) in vec4 fragColor;
layout(location = 1) in vec2 fragUV;
layout(location = 2) in vec3 fragPos;
layout(location = 3) in vec3 fragNormal;
layout(location = 4) in vec3 fragTangent;
layout(location = 0) out vec4 outColor;
layout(set = 2, binding = 0) uniform sampler2D texture0;
layout(set = 2, binding = 2) uniform sampler2D texture2;
layout(set = 2, binding = 4) uniform sampler2D texture4;
layout(set = 2, binding = 5) uniform sampler2D texture5;
layout(set = 2, binding = 11) uniform sampler2D texture11;
layout(set = 3, binding = 0) uniform U {
  vec4 colDiffuse;
  vec3 colAmbient;
  vec3 viewPos;
  vec4 mapsUsed;      // albedo, normal, occlusion, emission
  vec4 emission;      // rgb color, a = value scale
  vec4 material;      // roughness, metalness, aoLightAffect, -
  vec4 lightPos[8];   // xyz position, w type (-1 off, 0 dir, 1 omni, 2 spot)
  vec4 lightDir[8];   // xyz direction (toward target), w energy
  vec4 lightColor[8]; // rgb color, w specular amount
  vec4 lightParams[8];// distance, attenuation, innerCos, outerCos
  vec4 shadowTile[8]; // atlas uv origin xy, tile size zw (0 = no shadow)
  vec4 shadowParams[8]; // bias, farPlane, texelSize, omniFlag
  mat4 matLights[8];
} u;

float shadowFactor(int i, vec3 N, vec3 L) {
  vec4 tile = u.shadowTile[i];
  if (tile.z <= 0.0) return 1.0;
  float bias = u.shadowParams[i].x;
  float texel = u.shadowParams[i].z;
  vec2 uv;
  float depth;
  if (u.shadowParams[i].w > 0.5) {
    // Omni: depth stored as distance/farPlane in a 3x2 face block.
    vec3 d = fragPos - u.lightPos[i].xyz;
    float dist = length(d);
    vec3 ad = abs(d);
    float ma = max(ad.x, max(ad.y, ad.z));
    vec2 fuv;
    float face;
    if (ma == ad.x) {
      if (d.x > 0.0) { face = 0.0; fuv = vec2(-d.z, -d.y); }
      else           { face = 1.0; fuv = vec2( d.z, -d.y); }
    } else if (ma == ad.y) {
      if (d.y > 0.0) { face = 2.0; fuv = vec2(d.x,  d.z); }
      else           { face = 3.0; fuv = vec2(d.x, -d.z); }
    } else {
      if (d.z > 0.0) { face = 4.0; fuv = vec2( d.x, -d.y); }
      else           { face = 5.0; fuv = vec2(-d.x, -d.y); }
    }
    fuv = fuv / max(ma, 0.0001) * 0.5 + 0.5;
    vec2 origin = tile.xy + vec2(mod(face, 3.0), floor(face / 3.0)) * tile.zw;
    uv = origin + fuv * tile.zw;
    depth = dist / u.shadowParams[i].y;
  } else {
    vec4 p = u.matLights[i] * vec4(fragPos, 1.0);
    vec3 pc = p.xyz / p.w;
    pc.xy = pc.xy * 0.5 + 0.5;
    pc.y = 1.0 - pc.y; // Vulkan framebuffer Y
    if (pc.x < 0.0 || pc.x > 1.0 || pc.y < 0.0 || pc.y > 1.0 ||
        pc.z < 0.0 || pc.z > 1.0)
      return 1.0;
    uv = tile.xy + pc.xy * tile.zw;
    depth = pc.z;
  }
  float slopeBias = bias + 0.002 * (1.0 - max(dot(N, L), 0.0));
  float sum = 0.0;
  for (int x = -1; x <= 1; x++)
    for (int y = -1; y <= 1; y++) {
      float d = texture(texture11, uv + vec2(x, y) * texel).r;
      sum += step(depth - slopeBias, d);
    }
  return sum / 9.0;
}

void main() {
  vec3 albedo = fragColor.rgb * u.colDiffuse.rgb;
  if (u.mapsUsed.x > 0.5)
    albedo *= texture(texture0, fragUV).rgb;
  vec3 N = normalize(fragNormal);
  if (u.mapsUsed.y > 0.5) {
    vec3 T = normalize(fragTangent - N * dot(N, fragTangent));
    vec3 B = cross(N, T);
    vec3 tn = texture(texture2, fragUV).rgb * 2.0 - 1.0;
    N = normalize(T * tn.x + B * tn.y + N * tn.z);
  }
  float ao = 1.0;
  if (u.mapsUsed.z > 0.5)
    ao = texture(texture4, fragUV).r;
  vec3 V = normalize(u.viewPos - fragPos);
  float roughness = clamp(u.material.x, 0.05, 1.0);
  float shininess = mix(128.0, 4.0, roughness);
  vec3 col = albedo * u.colAmbient * ao;
  for (int i = 0; i < 8; i++) {
    float typ = u.lightPos[i].w;
    if (typ < -0.5) continue;
    vec3 L;
    float atten = 1.0;
    if (typ < 0.5) {
      L = normalize(-u.lightDir[i].xyz);
    } else {
      vec3 toLight = u.lightPos[i].xyz - fragPos;
      float dist = length(toLight);
      L = toLight / max(dist, 0.0001);
      float range = max(u.lightParams[i].x, 0.001);
      atten = clamp(1.0 - dist / range, 0.0, 1.0);
      atten = pow(atten, max(u.lightParams[i].y, 0.0));
      if (typ > 1.5) {
        float cosA = dot(-L, normalize(u.lightDir[i].xyz));
        float spot = smoothstep(u.lightParams[i].w,
                                u.lightParams[i].z, cosA);
        atten *= spot;
      }
    }
    float ndl = max(dot(N, L), 0.0);
    if (ndl <= 0.0 || atten <= 0.0) continue;
    float shadow = shadowFactor(i, N, L);
    vec3 H = normalize(L + V);
    float spec = pow(max(dot(N, H), 0.0), shininess) *
                 u.lightColor[i].w * (1.0 - roughness * 0.7);
    vec3 lightCol = u.lightColor[i].rgb * u.lightDir[i].w;
    float metalness = clamp(u.material.y, 0.0, 1.0);
    vec3 diffuse = albedo * (1.0 - metalness * 0.9) * ndl;
    vec3 specular = spec * mix(vec3(1.0), albedo, metalness);
    col += (diffuse + specular) * lightCol * atten * shadow *
           mix(1.0, ao, u.material.z);
  }
  if (u.mapsUsed.w > 0.5)
    col += texture(texture5, fragUV).rgb * u.emission.rgb * u.emission.a;
  else
    col += u.emission.rgb * u.emission.a;
  outColor = vec4(col, fragColor.a * u.colDiffuse.a);
}
