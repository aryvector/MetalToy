#import "ShaderTranspiler.h"
#include <TargetConditionals.h>
#include <glslang/Public/ShaderLang.h>
#include <glslang/Public/ResourceLimits.h>
#include <SPIRV/GlslangToSpv.h>
#include <spirv_cross/spirv_msl.hpp>
#include <vector>
#include <string>

@implementation ShaderTranspiler

static bool glslangInitialized = false;

+ (void)initializeGlslang {
    if (!glslangInitialized) {
        glslang::InitializeProcess();
        glslangInitialized = true;
    }
}

+ (NSArray<NSNumber *> *)detectTextureChannels:(NSString *)shadertoyGLSL {
    NSMutableArray *channels = [NSMutableArray arrayWithCapacity:4];
    for (int i = 0; i < 4; i++) {
        NSString *channelName = [NSString stringWithFormat:@"iChannel%d", i];
        BOOL used = [shadertoyGLSL containsString:channelName];
        [channels addObject:@(used)];
    }
    return channels;
}

+ (nullable NSString *)compileShadertoyToMSL:(NSString *)shadertoyGLSL
                                       error:(NSString * _Nullable * _Nullable)errorOut {
    [self initializeGlslang];
    
    NSArray<NSNumber *> *usedChannels = [self detectTextureChannels:shadertoyGLSL];
    
    // Build Vulkan-compatible GLSL wrapper
    NSMutableString *vulkanGLSL = [NSMutableString string];
    [vulkanGLSL appendString:@"#version 450\n\n"];
    
    // Fragment coordinate input from vertex shader
    [vulkanGLSL appendString:@"layout(location = 0) in vec2 vFragCoord;\n"];
    [vulkanGLSL appendString:@"layout(location = 0) out vec4 outColor;\n\n"];
    
    // Uniform block with Shadertoy uniforms (std140 layout)
    // Using vec4 padding for proper alignment
    [vulkanGLSL appendString:@"layout(std140, set = 0, binding = 0) uniform ShadertoyUniforms {\n"];
    [vulkanGLSL appendString:@"    vec3 iResolution; float _pad0;\n"];
    [vulkanGLSL appendString:@"    float iTime; float _pad1; float _pad2; float _pad3;\n"];
    [vulkanGLSL appendString:@"    vec4 iMouse;\n"];
    [vulkanGLSL appendString:@"    vec2 iOffset; float _pad4; float _pad5;\n"];
    [vulkanGLSL appendString:@"    int iFrame; float _pad6; float _pad7; float _pad8;\n"];
    [vulkanGLSL appendString:@"    float iTimeDelta; float _pad9; float _pad10; float _pad11;\n"];
    [vulkanGLSL appendString:@"    vec4 iDate;\n"];
    [vulkanGLSL appendString:@"    float iSampleRate; float _pad12; float _pad13; float _pad14;\n"];
    [vulkanGLSL appendString:@"    vec4 iChannelResolution[4];\n"];
    [vulkanGLSL appendString:@"    vec4 iChannelTime;\n"];
    [vulkanGLSL appendString:@"};\n\n"];
    
    // Texture samplers
    for (int i = 0; i < 4; i++) {
        if ([usedChannels[i] boolValue]) {
            [vulkanGLSL appendFormat:@"layout(set = 0, binding = %d) uniform sampler2D iChannel%d;\n", i + 1, i];
        }
    }
    [vulkanGLSL appendString:@"\n"];
    
    // User shader code
    [vulkanGLSL appendString:shadertoyGLSL];
    [vulkanGLSL appendString:@"\n\n"];
    
    // Main entry point that calls mainImage
    [vulkanGLSL appendString:@"void main() {\n"];
    [vulkanGLSL appendString:@"    vec4 fragColor;\n"];
    [vulkanGLSL appendString:@"    mainImage(fragColor, vFragCoord);\n"];
    [vulkanGLSL appendString:@"    outColor = fragColor;\n"];
    [vulkanGLSL appendString:@"}\n"];
    
    std::string glslSource = [vulkanGLSL UTF8String];
    
    // Compile GLSL to SPIR-V
    EShLanguage stage = EShLangFragment;
    glslang::TShader shader(stage);
    
    const char* shaderStrings[1] = { glslSource.c_str() };
    shader.setStrings(shaderStrings, 1);
    
    // Set up environment
    shader.setEnvInput(glslang::EShSourceGlsl, stage, glslang::EShClientVulkan, 100);
    shader.setEnvClient(glslang::EShClientVulkan, glslang::EShTargetVulkan_1_1);
    shader.setEnvTarget(glslang::EShTargetSpv, glslang::EShTargetSpv_1_3);
    
    // Get default resource limits
    const TBuiltInResource* resources = GetDefaultResources();
    
    // Parse
    EShMessages messages = (EShMessages)(EShMsgSpvRules | EShMsgVulkanRules);
    if (!shader.parse(resources, 100, false, messages)) {
        if (errorOut) {
            NSMutableString *errorMsg = [NSMutableString string];
            [errorMsg appendString:@"GLSL compilation failed:\n"];
            [errorMsg appendFormat:@"%s\n", shader.getInfoLog()];
            [errorMsg appendFormat:@"%s", shader.getInfoDebugLog()];
            *errorOut = errorMsg;
        }
        return nil;
    }
    
    // Link
    glslang::TProgram program;
    program.addShader(&shader);
    
    if (!program.link(messages)) {
        if (errorOut) {
            NSMutableString *errorMsg = [NSMutableString string];
            [errorMsg appendString:@"GLSL linking failed:\n"];
            [errorMsg appendFormat:@"%s\n", program.getInfoLog()];
            [errorMsg appendFormat:@"%s", program.getInfoDebugLog()];
            *errorOut = errorMsg;
        }
        return nil;
    }
    
    // Generate SPIR-V
    std::vector<uint32_t> spirv;
    glslang::SpvOptions spvOptions;
    spvOptions.generateDebugInfo = false;
    spvOptions.optimizeSize = true;
    spvOptions.disableOptimizer = false;
    
    glslang::GlslangToSpv(*program.getIntermediate(stage), spirv, &spvOptions);
    
    if (spirv.empty()) {
        if (errorOut) {
            *errorOut = @"Failed to generate SPIR-V";
        }
        return nil;
    }
    
    // Convert SPIR-V to MSL using SPIRV-Cross
    try {
        spirv_cross::CompilerMSL msl(std::move(spirv));
        
        // Configure MSL options
        spirv_cross::CompilerMSL::Options mslOptions;
#if TARGET_OS_IPHONE
        mslOptions.platform = spirv_cross::CompilerMSL::Options::iOS;
#else
        mslOptions.platform = spirv_cross::CompilerMSL::Options::macOS;
#endif
        mslOptions.msl_version = spirv_cross::CompilerMSL::Options::make_msl_version(2, 1);
        mslOptions.enable_decoration_binding = true;
        msl.set_msl_options(mslOptions);
        
        // Force specific resource bindings
        // Uniform buffer at buffer(0)
        spirv_cross::MSLResourceBinding uboBinding;
        uboBinding.stage = spv::ExecutionModelFragment;
        uboBinding.desc_set = 0;
        uboBinding.binding = 0;
        uboBinding.msl_buffer = 0;
        msl.add_msl_resource_binding(uboBinding);
        
        // Textures and samplers at texture(0-3) and sampler(0-3)
        for (int i = 0; i < 4; i++) {
            if ([usedChannels[i] boolValue]) {
                spirv_cross::MSLResourceBinding texBinding;
                texBinding.stage = spv::ExecutionModelFragment;
                texBinding.desc_set = 0;
                texBinding.binding = i + 1;
                texBinding.msl_texture = i;
                texBinding.msl_sampler = i;
                msl.add_msl_resource_binding(texBinding);
            }
        }
        
        // Compile to MSL
        std::string fragmentMSL = msl.compile();
        
        // Build complete shader with vertex shader
        NSMutableString *completeMSL = [NSMutableString string];
        
        // Standard Metal includes
        [completeMSL appendString:@"#include <metal_stdlib>\n"];
        [completeMSL appendString:@"using namespace metal;\n\n"];
        
        // Uniforms structure matching std140 layout with padding
        [completeMSL appendString:@"struct Uniforms {\n"];
        [completeMSL appendString:@"    packed_float3 iResolution; float _pad0;\n"];
        [completeMSL appendString:@"    float iTime; float _pad1; float _pad2; float _pad3;\n"];
        [completeMSL appendString:@"    float4 iMouse;\n"];
        [completeMSL appendString:@"    float2 iOffset; float _pad4; float _pad5;\n"];
        [completeMSL appendString:@"    int iFrame; float _pad6; float _pad7; float _pad8;\n"];
        [completeMSL appendString:@"    float iTimeDelta; float _pad9; float _pad10; float _pad11;\n"];
        [completeMSL appendString:@"    float4 iDate;\n"];
        [completeMSL appendString:@"    float iSampleRate; float _pad12; float _pad13; float _pad14;\n"];
        [completeMSL appendString:@"    float4 iChannelResolution[4];\n"];
        [completeMSL appendString:@"    float4 iChannelTime;\n"];
        [completeMSL appendString:@"};\n\n"];
        
        // Vertex output / Fragment input structure - must match SPIRV-Cross's expected input
        [completeMSL appendString:@"struct VertexOut {\n"];
        [completeMSL appendString:@"    float4 position [[position]];\n"];
        [completeMSL appendString:@"    float2 vFragCoord [[user(locn0)]];\n"];
        [completeMSL appendString:@"};\n\n"];
        
        // Vertex shader
        [completeMSL appendString:@"vertex VertexOut vertexShader(uint vertexID [[vertex_id]],\n"];
        [completeMSL appendString:@"                               constant float2 *vertices [[buffer(0)]],\n"];
        [completeMSL appendString:@"                               constant Uniforms &uniforms [[buffer(1)]]) {\n"];
        [completeMSL appendString:@"    VertexOut out;\n"];
        [completeMSL appendString:@"    float2 pos = vertices[vertexID];\n"];
        [completeMSL appendString:@"    out.position = float4(pos, 0.0, 1.0);\n"];
        [completeMSL appendString:@"    out.vFragCoord = (pos * 0.5 + 0.5) * float2(uniforms.iResolution.x, uniforms.iResolution.y) + uniforms.iOffset;\n"];
        [completeMSL appendString:@"    return out;\n"];
        [completeMSL appendString:@"}\n\n"];
        
        // GLSL compatibility helpers
        [completeMSL appendString:@"// GLSL compatibility helpers\n"];
        [completeMSL appendString:@"inline float mod(float x, float y) { return x - y * floor(x / y); }\n"];
        [completeMSL appendString:@"inline float2 mod(float2 x, float2 y) { return x - y * floor(x / y); }\n"];
        [completeMSL appendString:@"inline float2 mod(float2 x, float y) { return x - y * floor(x / y); }\n"];
        [completeMSL appendString:@"inline float3 mod(float3 x, float3 y) { return x - y * floor(x / y); }\n"];
        [completeMSL appendString:@"inline float3 mod(float3 x, float y) { return x - y * floor(x / y); }\n"];
        [completeMSL appendString:@"inline float4 mod(float4 x, float4 y) { return x - y * floor(x / y); }\n"];
        [completeMSL appendString:@"inline float4 mod(float4 x, float y) { return x - y * floor(x / y); }\n\n"];
        
        // Append SPIRV-Cross generated code
        [completeMSL appendFormat:@"// --- SPIRV-Cross generated fragment shader ---\n%s\n", fragmentMSL.c_str()];
        
        // Rename main0 to fragmentShader
        NSString *finalMSL = [completeMSL stringByReplacingOccurrencesOfString:@"fragment main0_out main0(" 
                                                                    withString:@"fragment main0_out fragmentShader("];
        
        return finalMSL;
        
    } catch (const spirv_cross::CompilerError& e) {
        if (errorOut) {
            *errorOut = [NSString stringWithFormat:@"SPIRV-Cross error: %s", e.what()];
        }
        return nil;
    } catch (const std::exception& e) {
        if (errorOut) {
            *errorOut = [NSString stringWithFormat:@"Exception: %s", e.what()];
        }
        return nil;
    }
}

@end
