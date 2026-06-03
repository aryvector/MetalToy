import Foundation
import Metal
import simd

/// std140 layout matching SPIRV-Cross / ShaderTranspiler generated MSL `Uniforms`.
struct Uniforms {
    var iResolution: (Float, Float, Float) = (0, 0, 0)
    var _pad0: Float = 0
    var iTime: Float = 0
    var _pad1: Float = 0
    var _pad2: Float = 0
    var _pad3: Float = 0
    var iMouse: SIMD4<Float> = .zero
    var iOffset: SIMD2<Float> = .zero
    var _pad4: Float = 0
    var _pad5: Float = 0
    var iFrame: Int32 = 0
    var _pad6: Float = 0
    var _pad7: Float = 0
    var _pad8: Float = 0
    var iTimeDelta: Float = 0
    var _pad9: Float = 0
    var _pad10: Float = 0
    var _pad11: Float = 0
    var iDate: SIMD4<Float> = .zero
    var iSampleRate: Float = 44100
    var _pad12: Float = 0
    var _pad13: Float = 0
    var _pad14: Float = 0
    var iChannelResolution: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>) = (.zero, .zero, .zero, .zero)
    var iChannelTime: SIMD4<Float> = .zero
}

extension Uniforms {
    static func channelResolution(for texture: MTLTexture) -> SIMD4<Float> {
        SIMD4(Float(texture.width), Float(texture.height), 1, 1)
    }
}
