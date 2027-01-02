#version 440
// Soft two-light backdrop. Dithered so that dark gradients do not band on a TV.
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec4 base;
    vec4 tint;
    vec4 tint2;
    float strength;
    float aspect;
    float shade;
};
float light(vec2 p, vec2 c, float r) {
    float d = length((p - c) * vec2(aspect, 1.0)) / r;
    return exp(-d * d * 2.2);
}
void main() {
    vec2 p = qt_TexCoord0;
    vec3 c = base.rgb;
    c = mix(c, tint.rgb, light(p, vec2(0.86, 0.10), 1.05) * strength);
    c = mix(c, tint2.rgb, light(p, vec2(0.38, -0.12), 0.80) * strength * 0.55);
    c *= 1.0 - shade * smoothstep(0.45, 1.1, p.y);
    float n = fract(52.9829189 * fract(dot(gl_FragCoord.xy, vec2(0.06711056, 0.00583715))));
    c += (n - 0.5) / 128.0;
    fragColor = vec4(c, 1.0) * qt_Opacity;
}
