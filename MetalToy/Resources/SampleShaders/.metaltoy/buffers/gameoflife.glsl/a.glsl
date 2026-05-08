// Buffer A — Game of Life simulation.
// iChannel0 = Buffer A (self-feedback). Advances one step every 6 frames.

void mainImage(out vec4 fragColor, in vec2 fragCoord) {
    float cellSize = 16.0;
    vec2 cell = floor(fragCoord / cellSize);
    vec2 cellUV = (cell * cellSize + cellSize * 0.5) / iResolution.xy;

    // Seed on first frame — ~12% density for clear structures.
    if (iFrame < 2) {
        float r = fract(sin(dot(cell, vec2(127.1, 311.7))) * 43758.5453);
        float alive = step(0.88, r);
        fragColor = vec4(alive, alive, alive, 1.0);
        return;
    }

    // Only advance simulation every 6 frames so evolution is visible.
    if (mod(float(iFrame), 6.0) > 0.5) {
        fragColor = texture(iChannel0, cellUV);
        return;
    }

    float me = step(0.5, texture(iChannel0, cellUV).r);

    vec2 cellPx = cellSize / iResolution.xy;
    float n = 0.0;
    for (int dy = -1; dy <= 1; dy++) {
        for (int dx = -1; dx <= 1; dx++) {
            if (dx == 0 && dy == 0) continue;
            vec2 nuv = cellUV + vec2(float(dx), float(dy)) * cellPx;
            n += step(0.5, texture(iChannel0, nuv).r);
        }
    }

    float alive = 0.0;
    if (me > 0.5) {
        alive = (n > 1.5 && n < 3.5) ? 1.0 : 0.0;
    } else {
        alive = (n > 2.5 && n < 3.5) ? 1.0 : 0.0;
    }

    fragColor = vec4(alive, alive, alive, 1.0);
}
