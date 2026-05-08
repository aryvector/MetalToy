// Value noise field with smooth interpolation. A good "is the engine working
// at all" sanity check.

float hash(vec2 p) {
    return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453);
}

float noise(vec2 p) {
    vec2 i = floor(p);
    vec2 f = fract(p);
    f = f * f * (3.0 - 2.0 * f);
    return mix(
        mix(hash(i + vec2(0.0, 0.0)), hash(i + vec2(1.0, 0.0)), f.x),
        mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), f.x),
        f.y
    );
}

void mainImage(out vec4 fragColor, in vec2 fragCoord) {
    vec2 uv = fragCoord / iResolution.xy;
    float n = 0.0;
    float amp = 0.5;
    vec2 p = uv * 4.0;
    for (int i = 0; i < 5; i++) {
        n += amp * noise(p + iTime * 0.3);
        p *= 2.0;
        amp *= 0.5;
    }
    vec3 col = vec3(n);
    col = mix(vec3(0.05, 0.1, 0.2), vec3(1.0, 0.85, 0.6), col);
    fragColor = vec4(col, 1.0);
}
