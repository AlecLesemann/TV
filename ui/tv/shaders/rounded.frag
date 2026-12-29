#version 440
// Image cropped to fill, with rounded antialiased corners, in one pass.
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec2 size;
    vec2 pictureSize;
    float radius;
    float zoom;
};
// "imageSize" would clash with a GLSL function and silently read as zero.
layout(binding = 1) uniform sampler2D source;
void main() {
    vec2 r = size / max(pictureSize, vec2(1.0));
    vec2 uv = (qt_TexCoord0 - 0.5) * r / max(r.x, r.y) / zoom + 0.5;
    vec4 c = texture(source, uv);
    vec2 p = abs(qt_TexCoord0 * size - size * 0.5) - (size * 0.5 - radius);
    float d = length(max(p, 0.0)) + min(max(p.x, p.y), 0.0) - radius;
    float aa = max(fwidth(d), 0.0001);
    fragColor = c * (1.0 - smoothstep(-aa, 0.0, d)) * qt_Opacity;
}
