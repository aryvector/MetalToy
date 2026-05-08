// Plasma — classic demoscene effect, ported as Shadertoy mainImage.
// Drag the mouse to shift the palette.

#define PI 3.14159265

void mainImage(out vec4 fragColor, in vec2 fragCoord) {
    vec2 uv = (fragCoord - 0.5 * iResolution.xy) / iResolution.y;
    float t = iTime * 0.5;

    float v = 0.0;
    v += sin(uv.x * 10.0 + t);
    v += sin(10.0 * (uv.x * sin(t * 0.5) + uv.y * cos(t * 0.3)) + t);
    v += sin(sqrt(uv.x * uv.x + uv.y * uv.y + 1.0) * 8.0 + t);

    float mouseShift = (iMouse.z > 0.0) ? iMouse.x / iResolution.x : 0.0;

    vec3 col = vec3(
        sin(v * PI + mouseShift * PI * 2.0),
        sin(v * PI + 2.0),
        cos(v * PI + 4.0)
    );
    col = 0.5 + 0.5 * col;
    fragColor = vec4(col, 1.0);
}
