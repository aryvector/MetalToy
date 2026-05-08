// Color feedback trails — multi-buffer demo.
// Buffer A accumulates trails with decay (iChannel0 = self-feedback).
// This Image pass tone-maps Buffer A for display.

void mainImage(out vec4 fragColor, in vec2 fragCoord) {
    vec2 uv = fragCoord / iResolution.xy;
    vec3 col = texture(iChannel0, uv).rgb;

    // Boost contrast and add a subtle glow.
    col = pow(col, vec3(0.85));
    col = clamp(col, 0.0, 1.0);

    fragColor = vec4(col, 1.0);
}
