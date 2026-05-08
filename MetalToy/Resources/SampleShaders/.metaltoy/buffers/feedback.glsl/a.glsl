// Buffer A — feedback accumulation with decay.
// iChannel0 = Buffer A (self), reads previous frame's color and fades it,
// then paints a moving shape on top.

void mainImage(out vec4 fragColor, in vec2 fragCoord) {
    vec2 uv = fragCoord / iResolution.xy;

    // Read previous frame with a slight UV warp for swirl.
    vec2 center = vec2(0.5);
    vec2 d = uv - center;
    float angle = 0.003;
    vec2 warped = center + vec2(
        d.x * cos(angle) - d.y * sin(angle),
        d.x * sin(angle) + d.y * cos(angle)
    );
    vec3 prev = texture(iChannel0, warped).rgb;

    // Decay toward black.
    prev *= 0.985;

    // Paint a moving circle.
    float t = iTime;
    vec2 p = vec2(0.5 + 0.3 * sin(t * 1.1), 0.5 + 0.3 * cos(t * 0.7));
    float dist = length(uv - p);
    float spot = smoothstep(0.06, 0.02, dist);

    // Cycle hue over time.
    vec3 hue = 0.5 + 0.5 * cos(t * 0.5 + vec3(0.0, 2.1, 4.2));
    vec3 col = prev + spot * hue;

    // Second orbiting dot for variety.
    vec2 p2 = vec2(0.5 + 0.2 * cos(t * 0.8 + 2.0), 0.5 + 0.2 * sin(t * 1.3 + 1.0));
    float spot2 = smoothstep(0.04, 0.01, length(uv - p2));
    vec3 hue2 = 0.5 + 0.5 * cos(t * 0.3 + vec3(2.0, 4.0, 6.0));
    col += spot2 * hue2;

    fragColor = vec4(col, 1.0);
}
