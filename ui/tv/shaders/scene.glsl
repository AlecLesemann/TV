// Drawn landscapes for backgrounds and screensavers: scene-<name>.frag includes this with its KIND. Each has a shader of its
// own because a processor that stands in for a graphics chip would work through every branch of a shared one.
//   KIND  0 mountains, 1 dunes, 2 ocean, 3 stars, 4 northern lights, 5 city, 6 hills, 7 waves, 8 snow, 9 fire, 10 flight through stars
//   hour  time of day, 0 to 24
//   time  seconds; a still picture leaves it at 0
//   seed  another arrangement of the same scene
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float hour;
    float time;
    float seed;
    float aspect;
};
float hash(vec2 p) { p = fract(p * vec2(123.34, 456.21)); p += dot(p, p + 45.32); return fract(p.x * p.y); }
float noise(vec2 p) {
    vec2 i = floor(p), f = fract(p); f = f * f * (3.0 - 2.0 * f);
    return mix(mix(hash(i), hash(i + vec2(1, 0)), f.x), mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), f.x), f.y);
}
float ridge(float x, float rough, int n) {
    float v = 0.0, a = 0.5;
    for (int i = 0; i < n; i++) { v += a * (noise(vec2(x, float(i) * 7.3 + seed)) - 0.5); x *= 2.1; a *= rough; }
    return v;
}
// Weights of night, dawn or dusk, and day.
vec3 light() {
    float h = mod(hour, 24.0);
    float day = smoothstep(6.5, 9.0, h) * (1.0 - smoothstep(16.5, 19.0, h));
    float low = smoothstep(4.5, 6.5, h) * (1.0 - smoothstep(7.0, 9.5, h)) + smoothstep(16.5, 18.8, h) * (1.0 - smoothstep(19.5, 21.5, h));
    low = clamp(low, 0.0, 1.0 - day);
    return vec3(1.0 - day - low, low, day);
}
vec3 mood(vec3 w, vec3 night, vec3 low, vec3 day) { return night * w.x + low * w.y + day * w.z; }
float starfield(vec2 p, float size) {
    vec2 g = p * size, i = floor(g), f = fract(g) - 0.5;
    float h = hash(i + seed);
    vec2 o = vec2(hash(i + 3.1), hash(i + 8.7)) - 0.5;
    float tw = 0.75 + 0.25 * sin(time * (0.6 + h) + h * 40.0);
    return step(0.86, h) * smoothstep(0.10 * h, 0.0, length(f - o * 0.7)) * tw * (h - 0.8) * 5.0;
}
vec3 sky(vec2 p, vec3 w) {
    vec3 top = mood(w, vec3(0.015, 0.03, 0.09), vec3(0.13, 0.14, 0.36), vec3(0.16, 0.40, 0.72));
    vec3 low = mood(w, vec3(0.07, 0.11, 0.24), vec3(0.96, 0.50, 0.30), vec3(0.66, 0.83, 0.93));
    vec3 c = mix(top, low, smoothstep(0.0, 0.72, p.y));
    c += vec3(0.5, 0.15, 0.25) * w.y * exp(-pow((p.y - 0.45) * 4.0, 2.0)) * 0.35;
    if (w.x > 0.01 && p.y < 0.6) c += (starfield(p * vec2(aspect, 1.0), 26.0) + starfield(p * vec2(aspect, 1.0) + 5.0, 48.0) * 0.6) * w.x * (1.0 - p.y * 1.5);
    return c;
}
// Sun by day, moon by night. It crosses the sky from left to right.
vec3 disc(vec2 p, vec3 w, vec3 c, float horizon) {
    float h = mod(hour, 24.0);
    bool sun = h > 5.0 && h < 20.5;
    float t = sun ? (h - 5.0) / 15.5 : mod(h + 3.5, 24.0) / 8.5;
    vec2 at = vec2(0.14 + 0.72 * t, horizon - 0.02 - 0.44 * sin(3.1416 * t));
    float d = length((p - at) * vec2(aspect, 1.0));
    vec3 tone = sun ? mix(vec3(1.0, 0.95, 0.82), vec3(1.0, 0.84, 0.62), w.y) : vec3(0.88, 0.92, 1.0);
    c += tone * exp(-d * (sun ? 5.0 : 11.0)) * (sun ? 0.35 : 0.22);
    return mix(c, tone, smoothstep(sun ? 0.046 : 0.034, sun ? 0.042 : 0.031, d));
}
vec3 mountains(vec2 p, vec3 w) {
    vec3 c = disc(p, w, sky(p, w), 0.66);
    vec3 haze = mood(w, vec3(0.10, 0.15, 0.30), vec3(0.86, 0.47, 0.38), vec3(0.62, 0.77, 0.88));
    vec3 deep = mood(w, vec3(0.012, 0.025, 0.06), vec3(0.11, 0.06, 0.16), vec3(0.07, 0.20, 0.24));
    for (int i = 0; i < 5; i++) {
        float f = float(i) / 4.0;
        float x = p.x * aspect * (1.5 - f * 0.4) + float(i) * 9.7 + time * 0.0015 * (1.0 + 4.0 * f);
        float y = 0.46 + f * 0.36 - ridge(x, 0.48, i < 2 ? 6 : 5) * (0.50 - f * 0.22);
        if (p.y > y) {
            vec3 body = mix(haze, deep, 0.22 + 0.78 * f);
            if (i < 2) body = mix(body, mood(w, vec3(0.30, 0.38, 0.58), vec3(1.0, 0.76, 0.66), vec3(0.96)), smoothstep(0.10, 0.0, p.y - y + noise(vec2(x * 22.0, p.y * 30.0)) * 0.05) * (0.50 - 0.25 * f) * smoothstep(0.52, 0.34, y));
            c = mix(body, haze, smoothstep(0.0, 0.30, p.y - y) * 0.28 * (1.0 - f));
        }
    }
    return c;
}
vec3 dunes(vec2 p, vec3 w) {
    vec3 c = disc(p, w, sky(p, w), 0.60);
    vec3 lit = mood(w, vec3(0.16, 0.18, 0.32), vec3(0.98, 0.56, 0.30), vec3(0.95, 0.76, 0.50));
    vec3 dark = mood(w, vec3(0.03, 0.04, 0.10), vec3(0.33, 0.12, 0.17), vec3(0.62, 0.40, 0.24));
    for (int i = 0; i < 4; i++) {
        float f = float(i) / 3.0, x = p.x * aspect * (0.9 - f * 0.25) + float(i) * 5.3;
        float n = noise(vec2(x + seed, float(i) * 3.0));
        float y = 0.56 + f * 0.25 - (n - 0.4) * 0.22 - 0.03 * sin(x * 3.0 + n * 4.0);
        if (p.y > y) {
            float side = noise(vec2(x * 1.3 + (p.y - y) * 2.2 + seed, float(i) * 3.0 + 1.0));
            float s = smoothstep(0.42, 0.58, side);
            c = mix(lit, dark, s * 0.75 + (p.y - y) * 0.9);
            c *= 1.0 - 0.05 * sin((p.y - y) * (260.0 - 120.0 * f) + side * 26.0) * (1.0 - s);
            c = mix(c, lit, (1.0 - f) * 0.30);
        }
    }
    return c;
}
vec3 ocean(vec2 p, vec3 w) {
    const float H = 0.52;
    if (p.y < H) {
        vec3 c = disc(p, w, sky(vec2(p.x, p.y * 1.3), w), H + 0.03);
        float cloud = noise(vec2(p.x * 5.0 + time * 0.01 + seed, p.y * 22.0)) * noise(vec2(p.x * 2.0 + seed, p.y * 9.0));
        return mix(c, mood(w, vec3(0.10, 0.13, 0.24), vec3(1.0, 0.66, 0.52), vec3(1.0)), smoothstep(0.25, 0.7, cloud) * 0.5 * smoothstep(0.05, 0.4, p.y));
    }
    float z = 1.0 / (p.y - H + 0.018), x = (p.x - 0.5) * aspect * z;
    float a = noise(vec2(x * 0.55, z * 1.6 + time * 0.35)) + 0.5 * noise(vec2(x * 1.4 + time * 0.12, z * 3.6 + time * 0.55));
    a = mix(0.75, a, smoothstep(H, H + 0.05, p.y));
    vec3 deep = mood(w, vec3(0.01, 0.03, 0.08), vec3(0.12, 0.10, 0.24), vec3(0.02, 0.22, 0.36));
    vec3 tone = mood(w, vec3(0.12, 0.19, 0.34), vec3(0.95, 0.52, 0.38), vec3(0.42, 0.72, 0.82));
    vec3 c = mix(deep, tone, smoothstep(0.5, 1.25, a) * (0.85 - 0.6 * smoothstep(H, 1.0, p.y)) + 0.35 * smoothstep(H + 0.1, H, p.y));
    float h = mod(hour, 24.0);
    bool sun = h > 5.0 && h < 20.5;
    float t = sun ? (h - 5.0) / 15.5 : mod(h + 3.5, 24.0) / 8.5;
    float path = exp(-pow((p.x - 0.14 - 0.72 * t) * aspect / (0.05 + (p.y - H) * 0.55), 2.0));
    return c + (sun ? mix(vec3(0.8), vec3(1.0, 0.60, 0.32), w.y) : vec3(0.6, 0.7, 0.9)) * path * smoothstep(0.78, 1.25, a) * 0.8;
}
vec3 night(vec2 p) {
    vec2 q = p * vec2(aspect, 1.0);
    vec3 c = mix(vec3(0.012, 0.015, 0.05), vec3(0.03, 0.05, 0.12), p.y);
    float along = dot(q - vec2(0.9, 0.5), normalize(vec2(1.0, -0.62))), off = dot(q - vec2(0.9, 0.5), normalize(vec2(0.62, 1.0)));
    float dust = noise(q * 3.0 + seed) * 0.55 + noise(q * 7.0 + seed) * 0.30 + noise(q * 16.0) * 0.15;
    float band = exp(-pow(off * 2.6 + (dust - 0.5) * 0.7, 2.0));
    c += mix(vec3(0.20, 0.16, 0.42), vec3(0.62, 0.42, 0.44), exp(-along * along * 2.0)) * band * dust * 0.85;
    c *= 1.0 - 0.5 * band * smoothstep(0.5, 0.75, noise(q * 5.0 + 9.0 + seed));
    c += starfield(q, 22.0) * vec3(1.0, 0.95, 0.88) + starfield(q + 5.0, 42.0) * 0.8 + starfield(q + 9.0, 80.0) * (0.35 + band) * vec3(0.8, 0.9, 1.0);
    float y = 0.90 - ridge(p.x * aspect * 1.6, 0.5, 5) * 0.20;
    return mix(c, vec3(0.006, 0.01, 0.022), smoothstep(y, y + 0.003, p.y));
}
vec3 lights(vec2 p) {
    vec2 q = p * vec2(aspect, 1.0);
    vec3 c = mix(vec3(0.01, 0.02, 0.07), vec3(0.03, 0.09, 0.13), p.y);
    c += starfield(q, 26.0) * 0.8 + starfield(q + 5.0, 48.0) * 0.4;
    for (int i = 0; i < 3; i++) {
        float f = float(i), x = q.x * (0.9 + f * 0.25) + f * 4.0 + seed;
        float base = 0.60 - f * 0.11 + 0.18 * (noise(vec2(x * 0.9 + time * 0.022, time * 0.035 + f)) - 0.5) + 0.05 * sin(x * 2.2 + time * 0.10 + f);
        float d = base - p.y;
        float rays = 0.45 + 0.55 * noise(vec2(x * 15.0 + time * 0.16, f + time * 0.06)) * noise(vec2(x * 3.5 - time * 0.07, f * 3.0)) * 2.0;
        float s = smoothstep(-0.02, 0.025, d) * exp(-max(d, 0.0) * (4.6 - f)) * rays;
        c += mix(vec3(0.10, 0.95, 0.52), vec3(0.45, 0.20, 0.85), smoothstep(0.02, 0.36, d)) * s * (0.62 - f * 0.13);
    }
    float y = 0.84 - ridge(p.x * aspect * 1.3 + 3.0, 0.5, 5) * 0.34;
    return mix(c, vec3(0.008, 0.018, 0.03), smoothstep(y, y + 0.003, p.y));
}
vec3 city(vec2 p, vec3 w) {
    vec3 c = disc(p, w, sky(p, w), 0.72);
    vec3 far = mood(w, vec3(0.09, 0.11, 0.24), vec3(0.60, 0.32, 0.38), vec3(0.52, 0.66, 0.78));
    vec3 near = mood(w, vec3(0.015, 0.02, 0.05), vec3(0.10, 0.06, 0.14), vec3(0.14, 0.24, 0.34));
    for (int i = 0; i < 4; i++) {
        float f = float(i) / 3.0, size = 15.0 - f * 7.0;
        float x = p.x * aspect * size + float(i) * 31.0 + seed * 17.0, b = floor(x), u = fract(x);
        float top = 0.80 - f * 0.02 - (0.10 + 0.34 * pow(hash(vec2(b, float(i))), 1.6)) * (1.05 - f * 0.30) + f * 0.06;
        if (hash(vec2(b, 5.0)) > 0.8 && abs(u - 0.5) < 0.02) top -= 0.05;
        else if (u < 0.04 || u > 0.96) top += 0.04;
        if (p.y > top) {
            c = mix(far, near, f * 0.9 + 0.1);
            vec2 g = vec2(u * 7.0, (p.y - top) * (84.0 - f * 32.0)), id = floor(g), e = fract(g);
            float on = step(0.62, hash(id + b * 3.7 + float(i) * 11.0)) * step(0.22, e.x) * step(e.x, 0.78) * step(0.25, e.y) * step(e.y, 0.75);
            if (id.x > 0.5 && id.x < 5.5 && id.y > 0.5) c += mix(vec3(1.0, 0.76, 0.42), vec3(0.70, 0.84, 1.0), step(0.85, hash(id.yx + b))) * on * (w.x * 0.9 + w.y * 0.55) * (0.35 + 0.65 * f);
        }
    }
    return c;
}
vec3 hills(vec2 p, vec3 w) {
    vec3 c = disc(p, w, sky(p, w), 0.64);
    float cl = noise(vec2(p.x * 4.0 + time * 0.012 + seed, p.y * 12.0)) * 0.6 + noise(vec2(p.x * 9.0 + time * 0.02, p.y * 26.0)) * 0.4;
    c = mix(c, mood(w, vec3(0.12, 0.16, 0.28), vec3(1.0, 0.72, 0.60), vec3(1.0)), smoothstep(0.55, 0.82, cl) * 0.55 * smoothstep(0.5, 0.2, p.y));
    vec3 far = mood(w, vec3(0.07, 0.14, 0.20), vec3(0.62, 0.45, 0.30), vec3(0.55, 0.76, 0.52));
    vec3 near = mood(w, vec3(0.01, 0.04, 0.04), vec3(0.14, 0.14, 0.08), vec3(0.12, 0.38, 0.16));
    for (int i = 0; i < 5; i++) {
        float f = float(i) / 4.0, x = p.x * aspect * (1.1 - f * 0.3) + float(i) * 4.1 + seed;
        float y = 0.54 + f * 0.34 - 0.09 * sin(x * 1.7 + float(i)) * (1.0 - f * 0.4) - 0.07 * (noise(vec2(x * 1.4, float(i))) - 0.5);
        if (i > 1) { float t = fract(x * 9.0), k = hash(vec2(floor(x * 9.0), float(i))); if (k > 0.72) y -= 0.05 * k * max(0.0, 1.0 - abs(t - 0.5) * 2.6) * (0.5 + f * 0.5); }
        if (p.y > y) c = mix(far, near, f) * (1.0 - 0.35 * smoothstep(0.0, 0.25, p.y - y)) * (1.06 - 0.12 * noise(vec2(x * 30.0, p.y * 60.0)));
    }
    return c;
}
vec3 waves(vec2 p, vec3 w) {
    vec3 a = mood(w, vec3(0.04, 0.05, 0.16), vec3(0.96, 0.46, 0.36), vec3(0.24, 0.64, 0.80));
    vec3 b = mood(w, vec3(0.10, 0.07, 0.30), vec3(0.34, 0.12, 0.38), vec3(0.06, 0.20, 0.50));
    vec3 c = mix(a, b, 0.15 * p.y);
    for (int i = 0; i < 7; i++) {
        float f = float(i) / 6.0;
        float y = 0.24 + f * 0.68 + 0.075 * sin(p.x * (3.2 + f * 1.6) + seed + float(i) * 1.7 + time * 0.10 * (1.0 + f)) + 0.03 * sin(p.x * 7.0 - float(i) - time * 0.13);
        float d = p.y - y;
        c *= 1.0 - 0.32 * exp(-max(-d, 0.0) * 34.0) * step(d, 0.0);
        if (d > 0.0) c = mix(a, b, 0.15 + 0.85 * f) * (1.0 + 0.18 * exp(-d * 26.0));
    }
    return c;
}
vec3 snow(vec2 p) {
    vec2 q = p * vec2(aspect, 1.0);
    vec3 c = mix(vec3(0.03, 0.05, 0.12), vec3(0.16, 0.22, 0.36), p.y);
    for (int i = 0; i < 2; i++) {
        float x = q.x * (5.0 - float(i) * 2.0) + float(i) * 9.0 + seed, t = fract(x), k = hash(vec2(floor(x), float(i) + 2.0));
        float top = 0.70 + float(i) * 0.08 - 0.20 * k, h = p.y - top, half_ = (h * 0.55 + 0.02 * fract(h * 14.0)) * (5.0 - float(i) * 2.0) * 0.42;
        if (h > 0.0 && abs(t - 0.5) < half_ && half_ < 0.6) c = mix(vec3(0.07, 0.11, 0.20), vec3(0.03, 0.05, 0.10), float(i)) + 0.10 * smoothstep(0.5, 0.0, fract(h * 14.0)) * (1.0 - float(i) * 0.5);
    }
    float ground = 0.90 - 0.03 * sin(q.x * 2.0 + seed);
    c = mix(c, vec3(0.45, 0.53, 0.70) * (1.1 - (p.y - ground) * 3.0), smoothstep(ground, ground + 0.01, p.y));
    for (int i = 0; i < 6; i++) {
        float f = float(i), s = 22.0 - f * 3.0;
        vec2 g = q * s; g.y -= time * (1.1 + f * 0.25); g.x += 0.5 * sin(time * 0.35 + g.y * 0.35 + f) + f * 3.3;
        vec2 id = floor(g); float h = hash(id + f * 19.0);
        float d = length(fract(g) - 0.5 - (vec2(hash(id + 1.7), hash(id + 4.9)) - 0.5) * 0.6);
        c += step(0.72, h) * smoothstep(0.06 + 0.07 * h, 0.0, d) * (0.45 + 0.1 * f);
    }
    return c;
}
vec3 fire(vec2 p) {
    vec2 q = vec2((p.x - 0.5) * aspect, 1.0 - p.y);
    vec3 c = vec3(0.045, 0.018, 0.010) * (1.0 - length(q - vec2(0.0, 0.25)) * 0.5);
    float flicker = 0.9 + 0.1 * noise(vec2(time * 2.5, 1.0));
    c += vec3(0.55, 0.18, 0.04) * exp(-length((q - vec2(0.0, 0.22)) * vec2(0.9, 1.4)) * 2.6) * flicker;
    float n = noise(vec2(q.x * 4.0, q.y * 3.2 - time * 1.5)) * 0.55 + noise(vec2(q.x * 9.0 + 3.0, q.y * 7.0 - time * 2.6)) * 0.30 + noise(vec2(q.x * 19.0, q.y * 14.0 - time * 4.0)) * 0.15;
    float width_ = 0.62 - q.y * 0.52;
    float body = clamp(1.0 - abs(q.x) / max(width_, 0.02), 0.0, 1.0) * smoothstep(0.02, 0.24, width_);
    float f = clamp(body * 1.5 + n * 1.25 - 0.55 - (q.y - 0.12) * 1.65, 0.0, 1.6) * smoothstep(0.08, 0.17, q.y);
    c += vec3(1.5, 0.52, 0.10) * f * f + vec3(0.9, 0.8, 0.35) * pow(f, 5.0) * 0.28;
    for (int i = 0; i < 3; i++) {
        float s = float(i) - 1.0; vec2 r = q - vec2(s * 0.30, 0.13 - abs(s) * 0.02);
        float a = s * 0.16; r = vec2(r.x * cos(a) + r.y * sin(a), -r.x * sin(a) + r.y * cos(a));
        float d = max(abs(r.x) - 0.34, abs(r.y) - 0.045);
        vec3 wood = mix(vec3(0.05, 0.022, 0.012), vec3(0.85, 0.22, 0.03), smoothstep(0.55, 0.85, noise(r * vec2(16.0, 40.0) + s + vec2(0.0, time * 0.10))) * flicker);
        c = mix(c, wood, smoothstep(0.006, 0.0, d));
    }
    for (int i = 0; i < 10; i++) {
        float k = float(i) * 1.37, t = fract(time * (0.10 + 0.05 * hash(vec2(k, 1.0))) + hash(vec2(k, 2.0)));
        vec2 at = vec2((hash(vec2(k, floor(time * 0.1))) - 0.5) * 0.7 + 0.05 * sin(time + k), 0.25 + t * 0.75);
        c += vec3(1.0, 0.55, 0.15) * smoothstep(0.006, 0.0, length(q - at)) * (1.0 - t);
    }
    return c;
}
vec3 flight(vec2 p) {
    vec2 q = (p - 0.5) * vec2(aspect, 1.0);
    vec3 c = vec3(0.01, 0.012, 0.035) + vec3(0.06, 0.03, 0.10) * noise(q * 2.0 + time * 0.01 + seed);
    for (int i = 0; i < 9; i++) {
        float z = fract(float(i) / 9.0 - time * 0.035), fade = smoothstep(1.0, 0.75, z) * smoothstep(0.0, 0.06, z);
        vec2 g = q * z * 13.0 + float(i) * 17.3 + seed, id = floor(g);
        float h = hash(id);
        vec2 at = (vec2(hash(id + 2.3), hash(id + 7.1)) - 0.5) * 0.7;
        float d = length(fract(g) - 0.5 - at);
        c += step(0.62, h) * smoothstep(0.02 + 0.10 * z * h, 0.0, d) * fade * mix(vec3(0.75, 0.85, 1.0), vec3(1.0, 0.88, 0.74), hash(id + 1.0)) * (1.35 - z);
    }
    return c;
}
void main() {
    vec2 p = qt_TexCoord0;
    vec3 w = light(), c;
#if KIND == 0
    c = mountains(p, w);
#elif KIND == 1
    c = dunes(p, w);
#elif KIND == 2
    c = ocean(p, w);
#elif KIND == 3
    c = night(p);
#elif KIND == 4
    c = lights(p);
#elif KIND == 5
    c = city(p, w);
#elif KIND == 6
    c = hills(p, w);
#elif KIND == 7
    c = waves(p, w);
#elif KIND == 8
    c = snow(p);
#elif KIND == 9
    c = fire(p);
#elif KIND == 10
    c = flight(p);
#endif
    c += (fract(52.9829189 * fract(dot(gl_FragCoord.xy, vec2(0.06711056, 0.00583715)))) - 0.5) / 128.0;
    fragColor = vec4(clamp(c, 0.0, 1.0), 1.0) * qt_Opacity;
}
