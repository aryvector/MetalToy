import Foundation

enum SPIRVTranslator {

    static func compileToMSL(_ shadertoyGLSL: String) -> (msl: String?, error: String?) {
        var errorPtr: NSString?
        if let msl = ShaderTranspiler.compileShadertoy(toMSL: shadertoyGLSL, error: &errorPtr) {
            return (msl, nil)
        }
        return (nil, errorPtr as String? ?? "Unknown compilation error")
    }

    static func detectUsedChannels(in source: String) -> [Bool] {
        ShaderTranspiler.detectTextureChannels(source).map { $0.boolValue }
    }
}
