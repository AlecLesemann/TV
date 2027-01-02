#version 440
// Columns of falling letters. `glyphs` holds 64 letters in an 8 by 8 grid, white on nothing.
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float time;
    vec2 cells;
    vec4 tint;
};
layout(binding = 1) uniform sampler2D glyphs;
float hash(vec2 p) { p = fract(p * vec2(123.34, 456.21)); p += dot(p, p + 45.32); return fract(p.x * p.y); }
void main() {
    vec2 g = qt_TexCoord0 * cells, id = floor(g), f = fract(g);
    vec3 c = vec3(0.0);
    for (int i = 0; i < 2; i++) {
        float k = hash(vec2(id.x, 3.0 + float(i) * 5.0));
        float span = cells.y * (1.5 + k), head = mod(time * (3.0 + 6.0 * k) + k * 400.0, span);
        float behind = head - id.y, tail = 8.0 + 16.0 * hash(vec2(id.x, 9.0 + float(i)));
        if (behind < 0.0 || behind > tail) continue;
        float swap = floor(time * (0.4 + hash(id) * 1.6) + hash(id + 2.0) * 50.0);
        float n = floor(hash(id + swap * 0.37) * 64.0);
        float a = texture(glyphs, (vec2(mod(n, 8.0), floor(n / 8.0)) + f) / 8.0).a;
        float fade = pow(1.0 - behind / tail, 1.4);
        c = max(c, mix(tint.rgb, vec3(0.9, 1.0, 0.94), smoothstep(1.2, 0.0, behind)) * a * fade);
    }
    fragColor = vec4(c, 1.0) * qt_Opacity;
}
