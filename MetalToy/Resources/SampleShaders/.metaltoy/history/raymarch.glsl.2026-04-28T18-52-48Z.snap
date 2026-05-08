// Tiny raymarcher: a single sphere with soft lighting. Demonstrates that
// the GLSL shim handles loops, structs of vectors, and the standard
// distance-field idiom.

float sdSphere(vec3 p, float r) { return length(p) - r; }

float map(vec3 p) {
    p.x += sin(iTime) * 0.5;
    return sdSphere(p, 1.0);
}

vec3 normal(vec3 p) {
    vec2 e = vec2(0.001, 0.0);
    return normalize(vec3(
        map(p + e.xyy) - map(p - e.xyy),
        map(p + e.yxy) - map(p - e.yxy),
        map(p + e.yyx) - map(p - e.yyx)
    ));
}

void mainImage(out vec4 fragColor, in vec2 fragCoord) {
    vec2 uv = (fragCoord - 0.5 * iResolution.xy) / iResolution.y;

    vec3 ro = vec3(0.0, 0.0, -3.0);
    vec3 rd = normalize(vec3(uv, 1.0));

    float t = 0.0;
    vec3 col = vec3(0.05, 0.07, 0.12);
    for (int i = 0; i < 64; i++) {
        vec3 p = ro + rd * t;
        float d = map(p);
        if (d < 0.001) {
            vec3 n = normal(p);
            vec3 lightDir = normalize(vec3(0.6, 0.8, -0.4));
            float diff = max(dot(n, lightDir), 0.0);
            float spec = pow(max(dot(reflect(-lightDir, n), -rd), 0.0), 32.0);
            col = vec3(0.9, 0.4, 0.6) * diff + vec3(1.0) * spec * 0.6;
            break;
        }
        t += d;
        if (t > 30.0) break;
    }

    fragColor = vec4(col, 1.0);
}
