#version 440
// Three colours flowing into each other from the top left. Dithered so that it does not band on a TV.
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec4 from;
    vec4 middle;
    vec4 to;
};
void main() {
    vec2 p = qt_TexCoord0;
    float t = clamp(p.x * 0.55 + p.y * 0.45 + 0.09 * sin(p.x * 3.4 + p.y * 2.1) - 0.02, 0.0, 1.0);
    vec3 c = t < 0.5 ? mix(from.rgb, middle.rgb, smoothstep(0.0, 1.0, t * 2.0)) : mix(middle.rgb, to.rgb, smoothstep(0.0, 1.0, t * 2.0 - 1.0));
    c += (fract(52.9829189 * fract(dot(gl_FragCoord.xy, vec2(0.06711056, 0.00583715)))) - 0.5) / 128.0;
    fragColor = vec4(c, 1.0) * qt_Opacity;
}
