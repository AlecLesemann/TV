#version 440
// Artwork that fades into the page on the left and at the bottom, and darkens under the top bar.
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec2 size;
    vec2 pictureSize;
};
// "imageSize" would clash with a GLSL function and silently read as zero.
layout(binding = 1) uniform sampler2D source;
void main() {
    vec2 r = size / max(pictureSize, vec2(1.0));
    vec2 uv = (qt_TexCoord0 - 0.5) * r / max(r.x, r.y) + 0.5;
    float a = smoothstep(0.0, 0.62, qt_TexCoord0.x) * (1.0 - smoothstep(0.38, 0.98, qt_TexCoord0.y));
    float shade = 0.55 + 0.45 * smoothstep(0.0, 0.3, qt_TexCoord0.y);
    fragColor = vec4(texture(source, uv).rgb * shade, 1.0) * a * qt_Opacity;
}
