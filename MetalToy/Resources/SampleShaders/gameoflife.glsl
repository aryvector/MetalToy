// Conway's Game of Life — multi-buffer demo.
// Buffer A runs the cellular automaton; this pass renders the grid.

void mainImage(out vec4 fragColor, in vec2 fragCoord) {
    float cellSize = 16.0;
    vec2 uv = fragCoord / iResolution.xy;

    // Snap to cell center for crisp readout (no interpolation across cells).
    vec2 cell = floor(fragCoord / cellSize);
    vec2 cellUV = (cell * cellSize + cellSize * 0.5) / iResolution.xy;
    float state = step(0.5, texture(iChannel0, cellUV).r);

    // Colors.
    vec3 aliveCol = vec3(0.15, 0.85, 0.55);
    vec3 deadCol  = vec3(0.06, 0.08, 0.1);
    vec3 col = mix(deadCol, aliveCol, state);

    // Grid lines — 1px dark border around each cell.
    vec2 cellPos = mod(fragCoord, vec2(cellSize));
    float grid = (step(cellPos.x, 1.0) + step(cellPos.y, 1.0));
    grid = clamp(grid, 0.0, 1.0);
    col = mix(col, vec3(0.02, 0.03, 0.04), grid);

    fragColor = vec4(col, 1.0);
}
