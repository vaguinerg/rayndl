#version 330
in vec3 fragPosition;
in vec2 fragTexCoord;
in vec3 fragNormal;
in vec4 fragColor;
uniform sampler2D texture0;
uniform vec4 colDiffuse;
uniform vec3 colAmbient;
uniform vec4 lightPos[8];   // xyz position, w type (-1 off)
uniform vec4 lightDir[8];   // xyz direction, w energy
uniform vec4 lightColor[8]; // rgb color, w specular
out vec4 finalColor;
void main()
{
    vec3 albedo = fragColor.rgb * colDiffuse.rgb *
                  texture(texture0, fragTexCoord).rgb;
    vec3 col = albedo * colAmbient;
    for (int i = 0; i < %i; i++) {
        if (lightPos[i].w < -0.5) continue;
        vec3 L = lightPos[i].w < 0.5
            ? normalize(-lightDir[i].xyz)
            : normalize(lightPos[i].xyz - fragPosition);
        float ndl = max(dot(normalize(fragNormal), L), 0.0);
        col += albedo * ndl * lightColor[i].rgb * lightDir[i].w;
    }
    finalColor = vec4(col, 1.0);
}
