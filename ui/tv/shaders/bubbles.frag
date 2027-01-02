#version 440
// Soft coloured bubbles that drift upwards.
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float time;
    float aspect;
};
float hash(float n) { return fract(sin(n * 91.345) * 47453.5453); }
void main() {
    vec2 p = qt_TexCoord0 * vec2(aspect, 1.0);
    vec3 c = mix(vec3(0.02, 0.03, 0.09), vec3(0.04, 0.10, 0.20), qt_TexCoord0.y);
    for (int i = 0; i < 11; i++) {
        float k = float(i), r = 0.06 + 0.14 * hash(k + 1.0), speed = 0.012 + 0.02 * hash(k + 2.0);
        float y = 1.0 + r - fract(time * speed + hash(k + 3.0)) * (1.0 + 2.0 * r);
        vec2 at = vec2(hash(k + 4.0) * aspect + 0.05 * sin(time * 0.2 + k * 2.0), y);
        vec2 away = p - at;
        if (dot(away, away) > r * r * 1.08) continue;
        float d = length(away) / r;
        vec3 tone = 0.55 + 0.45 * cos(6.2832 * (hash(k + 5.0) + vec3(0.0, 0.33, 0.67)) + d * 1.5 + time * 0.1);
        float rim = smoothstep(0.55, 0.98, d) * smoothstep(1.03, 0.98, d);
        vec2 s = (p - at) / r - vec2(-0.38, -0.42);
        c += tone * (rim * 0.55 + 0.07 * smoothstep(1.02, 0.9, d)) + vec3(0.55) * exp(-dot(s, s) * 42.0) + tone * 0.20 * exp(-dot(s + vec2(-0.75, -0.85), s + vec2(-0.75, -0.85)) * 14.0);
    }
    c += (fract(52.9829189 * fract(dot(gl_FragCoord.xy, vec2(0.06711056, 0.00583715)))) - 0.5) / 128.0;
    fragColor = vec4(c, 1.0) * qt_Opacity;
}
