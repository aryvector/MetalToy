import Foundation

/// The MSL prelude we prepend to every user shader. Translates Shadertoy-flavoured
/// GLSL into compileable Metal Shading Language without invoking a real transpiler.
///
/// The clever bit is how we expose Shadertoy's "globals" (iTime, iResolution, …)
/// to user code. MSL has no file-scope mutable globals, so we use a preprocessor
/// trick:
///
///   1. The user writes `void mainImage(out vec4 fragColor, in vec2 fragCoord)`
///      and references `iTime`, `iResolution`, etc. as if they were globals.
///   2. We wrap user code in `struct _Shader { ... }` so all members (uniforms,
///      channels) are accessible from any user-defined function.
///   3. We `#define iTime _u.iTime` (and so on for each uniform). User references
///      to `iTime` inside any function transparently become `_u.iTime`.
///   4. fragment_main builds a _Shader instance, assigns uniforms + textures,
///      and calls mainImage(u, color, coord).
///
/// User code looks identical to Shadertoy, but it compiles to MSL with no
/// globals and no hidden state. Helper functions defined *outside* mainImage
/// don't get the implicit `_u` parameter — if they need uniforms, the user
/// passes them explicitly. That's the same constraint Shadertoy has via its
/// "common" tab pattern.
enum ShaderShim {
    static let prelude: String = """
    #include <metal_stdlib>
    using namespace metal;

    // --- GLSL type aliases ---
    #define vec2 float2
    #define vec3 float3
    #define vec4 float4
    #define ivec2 int2
    #define ivec3 int3
    #define ivec4 int4
    #define uvec2 uint2
    #define uvec3 uint3
    #define uvec4 uint4
    #define bvec2 bool2
    #define bvec3 bool3
    #define bvec4 bool4
    #define mat2 float2x2
    #define mat3 float3x3
    #define mat4 float4x4

    // --- Uniform block (matches the Swift Uniforms struct exactly) ---
    struct ShaderToyUniforms {
        float3 iResolution;
        float  iTime;
        float  iTimeDelta;
        float  iFrameRate;
        int    iFrame;
        float4 iMouse;
        float4 iDate;
        float  iSampleRate;
        float  _pad0, _pad1, _pad2;
        float3 iChannelResolution[4];
    };

    // --- Helpers for builtins that differ in MSL ---

    // GLSL mod(x, y) = x - y * floor(x/y); MSL fmod truncates toward zero.
    template<typename T> inline T glsl_mod(T x, T y) { return x - y * floor(x / y); }
    #define mod(a, b) glsl_mod((a), (b))

    // GLSL atan(y, x) -> MSL atan2(y, x). Single-arg atan still works.
    inline float  glsl_atan(float y, float x)  { return atan2(y, x); }
    inline float2 glsl_atan(float2 y, float2 x){ return atan2(y, x); }
    inline float3 glsl_atan(float3 y, float3 x){ return atan2(y, x); }
    inline float4 glsl_atan(float4 y, float4 x){ return atan2(y, x); }
    #define atan(...) glsl_atan(__VA_ARGS__)

    // --- Texture sampling (Shadertoy-compatible) ---
    //
    // iChannel0..3 are texture2d<float> members of the _Shader struct.
    // We overload `texture()` and `textureLod()` so user code like
    //   vec4 col = texture(iChannel0, uv);
    // compiles to a real Metal texture sample.
    //
    // V-flip (1-uv.y): Shadertoy/OpenGL use bottom-left origin for both
    // fragCoord and texture UV. Metal uses top-left. Our epilogue already
    // flips fragCoord.y, so shaders compute UV in bottom-left space. We
    // flip V here so the sample hits the correct texel for both buffer
    // feedback reads and loaded images.
    inline float4 texture(texture2d<float> tex, float2 uv) {
        constexpr sampler _s(filter::linear, address::repeat);
        return tex.sample(_s, float2(uv.x, 1.0 - uv.y));
    }
    inline float4 textureLod(texture2d<float> tex, float2 uv, float lod) {
        constexpr sampler _s(filter::linear, mip_filter::linear, address::repeat);
        return tex.sample(_s, float2(uv.x, 1.0 - uv.y), level(lod));
    }
    inline float4 texelFetch(texture2d<float> tex, int2 coord, int lod) {
        uint h = tex.get_height(uint(lod));
        return tex.read(uint2(coord.x, h - 1 - coord.y), uint(lod));
    }
    inline int2 textureSize(texture2d<float> tex, int lod) {
        return int2(tex.get_width(uint(lod)), tex.get_height(uint(lod)));
    }

    // --- Uniform access macros ---
    //
    // User code is wrapped in `struct _Shader { ShaderToyUniforms _u; ... };`
    // so `_u` is a member accessible from every user function — not just
    // mainImage. The macros below let user code write `iTime` instead of
    // `_u.iTime`.
    #define iResolution _u.iResolution
    #define iTime       _u.iTime
    #define iTimeDelta  _u.iTimeDelta
    #define iFrameRate  _u.iFrameRate
    #define iFrame      _u.iFrame
    #define iMouse      _u.iMouse
    #define iDate       _u.iDate
    #define iSampleRate _u.iSampleRate
    #define iChannelResolution _u.iChannelResolution

    // GLSL parameter qualifiers (`in`, `out`, `inout`) are rewritten in Swift
    // before this prelude is reached — `out T name` → `thread T& name`,
    // `in T name` → `T name`, `inout T name` → `thread T& name`. We can't do
    // this with the C preprocessor: function parameters with a `thread`
    // address-space qualifier require an explicit `&` or `*`, and macros
    // can't insert tokens after a type they don't see.

    // --- User code begins below ---
    """

    /// The fragment-main wrapper that calls the user's mainImage and produces the
    /// final color. We append this after the user code so they can declare helpers
    /// freely above it.
    static let epilogue: String = """

    // Close the _Shader struct that wraps user code.
    };

    // Turn off the uniform macros so our own epilogue code isn't rewritten.
    #undef iResolution
    #undef iTime
    #undef iTimeDelta
    #undef iFrameRate
    #undef iFrame
    #undef iMouse
    #undef iDate
    #undef iSampleRate
    #undef iChannelResolution

    // --- Fragment entry point ---
    struct ShaderToyVOut {
        float4 position [[position]];
    };

    fragment float4 fragment_main(
        ShaderToyVOut vin [[stage_in]],
        constant ShaderToyUniforms& uni [[buffer(0)]],
        texture2d<float> _tex0 [[texture(0)]],
        texture2d<float> _tex1 [[texture(1)]],
        texture2d<float> _tex2 [[texture(2)]],
        texture2d<float> _tex3 [[texture(3)]]
    ) {
        _Shader s;
        s._u = uni;
        s.iChannel0 = _tex0;
        s.iChannel1 = _tex1;
        s.iChannel2 = _tex2;
        s.iChannel3 = _tex3;

        // Convert MSL's top-left fragment position to Shadertoy's bottom-left.
        float2 fragCoord = float2(vin.position.x, s._u.iResolution.y - vin.position.y);

        float4 outCol = float4(0.0);
        s.mainImage(outCol, fragCoord);
        return outCol;
    }

    // --- Vertex entry point: a fullscreen triangle, no vertex buffer needed ---
    vertex ShaderToyVOut vertex_main(uint vid [[vertex_id]]) {
        // Three verts cover the screen via the standard "fullscreen triangle"
        // trick — cheaper than a quad (no shared edge, no overdraw) and needs
        // zero vertex inputs.
        float2 p = float2((vid << 1) & 2, vid & 2);
        ShaderToyVOut o;
        o.position = float4(p * 2.0 - 1.0, 0.0, 1.0);
        return o;
    }
    """

    static let structOpen = "struct _Shader {\nShaderToyUniforms _u;\ntexture2d<float> iChannel0;\ntexture2d<float> iChannel1;\ntexture2d<float> iChannel2;\ntexture2d<float> iChannel3;\n"

    /// Wrap user GLSL with prelude + struct wrapper + epilogue.
    static func wrap(_ userSource: String) -> String {
        return prelude + "\n" + structOpen + rewriteParamQualifiers(userSource) + "\n" + epilogue
    }

    /// Rewrite GLSL parameter qualifiers into MSL-compatible forms before the
    /// source hits the Metal compiler. Only matches `qualifier <type> <name>`
    /// triples, so the `in` keyword inside a `for` header or identifiers like
    /// `inversesqrt` are left alone.
    ///
    ///   `out  T name` → `thread T& name`
    ///   `inout T name` → `thread T& name`
    ///   `in   T name` → `T name`
    static func rewriteParamQualifiers(_ src: String) -> String {
        // `inout` first — otherwise the `in` rule would chew off its prefix.
        var s = src
        s = s.replacing(#/\binout\s+([A-Za-z_]\w*)\s+([A-Za-z_]\w*)\b/#) {
            "thread \($0.1)& \($0.2)"
        }
        s = s.replacing(#/\bout\s+([A-Za-z_]\w*)\s+([A-Za-z_]\w*)\b/#) {
            "thread \($0.1)& \($0.2)"
        }
        s = s.replacing(#/\bin\s+([A-Za-z_]\w*)\s+([A-Za-z_]\w*)\b/#) {
            "\($0.1) \($0.2)"
        }
        return s
    }
}
