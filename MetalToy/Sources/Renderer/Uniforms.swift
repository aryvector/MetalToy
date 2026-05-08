import Foundation
import simd

/// Mirrors the MSL ShaderToyUniforms struct in ShaderShim.swift exactly.
/// Layout matters — Metal does the same alignment as C, so float3 is 16-byte
/// aligned. We use SIMD3<Float> which Swift pads to 16 bytes to match.
struct Uniforms {
    var iResolution: SIMD3<Float> = .zero  // 16 bytes (padded)
    var iTime: Float = 0                   // 4
    var iTimeDelta: Float = 0              // 4
    var iFrameRate: Float = 60             // 4
    var iFrame: Int32 = 0                  // 4
    var iMouse: SIMD4<Float> = .zero       // 16
    var iDate: SIMD4<Float> = .zero        // 16  (year, month, day, secondsInDay)
    var iSampleRate: Float = 44100         // 4
    var _pad0: Float = 0
    var _pad1: Float = 0
    var _pad2: Float = 0
    // iChannelResolution[0..3] — each is float3 (16 bytes with padding).
    var iChannelResolution0: SIMD3<Float> = .zero  // 16
    var iChannelResolution1: SIMD3<Float> = .zero  // 16
    var iChannelResolution2: SIMD3<Float> = .zero  // 16
    var iChannelResolution3: SIMD3<Float> = .zero  // 16
}
