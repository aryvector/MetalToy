import AppKit

/// VS Code-ish dark theme colors. Roughly matching Dark+ for familiarity.
enum EditorTheme {
    static let background  = NSColor(red: 0.118, green: 0.118, blue: 0.118, alpha: 1.0)  // #1e1e1e
    static let foreground  = NSColor(red: 0.831, green: 0.831, blue: 0.831, alpha: 1.0)  // #d4d4d4
    static let lineNumber  = NSColor(red: 0.521, green: 0.521, blue: 0.521, alpha: 1.0)  // #858585
    static let gutter      = NSColor(red: 0.118, green: 0.118, blue: 0.118, alpha: 1.0)
    static let selection   = NSColor(red: 0.149, green: 0.298, blue: 0.475, alpha: 1.0)  // #264f78

    static let comment     = NSColor(red: 0.416, green: 0.604, blue: 0.353, alpha: 1.0)  // #6a9955
    static let keyword     = NSColor(red: 0.776, green: 0.525, blue: 0.753, alpha: 1.0)  // #c586c0
    static let type        = NSColor(red: 0.337, green: 0.612, blue: 0.839, alpha: 1.0)  // #569cd6
    static let number      = NSColor(red: 0.710, green: 0.808, blue: 0.659, alpha: 1.0)  // #b5cea8
    static let string      = NSColor(red: 0.808, green: 0.569, blue: 0.471, alpha: 1.0)  // #ce9178
    static let function    = NSColor(red: 0.863, green: 0.863, blue: 0.667, alpha: 1.0)  // #dcdcaa
    static let builtin     = NSColor(red: 0.310, green: 0.757, blue: 1.000, alpha: 1.0)  // #4fc1ff
    static let preprocessor = NSColor(red: 0.776, green: 0.525, blue: 0.753, alpha: 1.0)
}

/// Repaints color attributes whenever text changes. Runs synchronously in
/// processEditing, which Cocoa already runs on the main thread, so we don't
/// need to dispatch back. The regex passes are cheap on shader-sized files
/// (< 10k lines) — no need for incremental retokenization.
final class GLSLSyntaxHighlighter: NSObject, NSTextStorageDelegate {

    func textStorage(_ textStorage: NSTextStorage,
                     didProcessEditing editedMask: NSTextStorageEditActions,
                     range editedRange: NSRange,
                     changeInLength delta: Int) {
        guard editedMask.contains(.editedCharacters) else { return }
        // Highlight the paragraph(s) containing the edit, not the whole file.
        // For multi-line pastes we expand to the surrounding paragraphs so
        // multi-line constructs like /* */ comments still pick up their tail.
        let nsString = textStorage.string as NSString
        let extended = nsString.paragraphRange(for: editedRange)
        // For block comments and string literals to behave correctly across
        // edit boundaries, we still need the first edit on a file to colour
        // everything once. We detect that by checking whether attributes are
        // missing for non-edited regions on first use, but in practice we
        // just rehighlight the whole file when the edit covers >50% of it
        // (typical of "load file" or large paste).
        let range: NSRange
        if delta == 0 || editedRange.length > textStorage.length / 2 {
            range = NSRange(location: 0, length: textStorage.length)
        } else {
            range = extended
        }
        highlight(textStorage, range: range)
    }

    func highlightAll(_ textStorage: NSTextStorage) {
        highlight(textStorage, range: NSRange(location: 0, length: textStorage.length))
    }

    // MARK: - Token tables

    private static let keywords: Set<String> = [
        "if", "else", "for", "while", "do", "return", "break", "continue",
        "switch", "case", "default", "discard", "in", "out", "inout",
        "const", "uniform", "varying", "attribute", "layout", "precision",
        "highp", "mediump", "lowp", "true", "false"
    ]
    private static let types: Set<String> = [
        "void", "bool", "int", "uint", "float", "double",
        "vec2", "vec3", "vec4", "ivec2", "ivec3", "ivec4",
        "uvec2", "uvec3", "uvec4", "bvec2", "bvec3", "bvec4",
        "mat2", "mat3", "mat4", "mat2x2", "mat2x3", "mat2x4",
        "mat3x2", "mat3x3", "mat3x4", "mat4x2", "mat4x3", "mat4x4",
        "sampler2D", "sampler3D", "samplerCube", "struct"
    ]
    /// Shadertoy uniforms + a slice of the GLSL builtins worth highlighting.
    private static let builtins: Set<String> = [
        "iTime", "iTimeDelta", "iFrame", "iFrameRate", "iResolution",
        "iMouse", "iDate", "iSampleRate", "iChannelResolution",
        "iChannel0", "iChannel1", "iChannel2", "iChannel3",
        "gl_FragCoord", "gl_FragColor", "gl_Position",
        "PI", "TAU"
    ]
    /// Built-in functions get the "function call" color when followed by '('.
    private static let functions: Set<String> = [
        "sin", "cos", "tan", "asin", "acos", "atan", "sinh", "cosh", "tanh",
        "pow", "exp", "log", "exp2", "log2", "sqrt", "inversesqrt",
        "abs", "sign", "floor", "ceil", "fract", "mod", "min", "max",
        "clamp", "mix", "step", "smoothstep",
        "length", "distance", "dot", "cross", "normalize", "reflect", "refract",
        "matrixCompMult", "transpose", "inverse", "determinant",
        "lessThan", "lessThanEqual", "greaterThan", "greaterThanEqual",
        "equal", "notEqual", "any", "all", "not",
        "texture", "texture2D", "textureLod", "textureGrad", "texelFetch", "textureSize",
        "dFdx", "dFdy", "fwidth",
        "mainImage"
    ]

    // MARK: - Highlight pass

    private func highlight(_ storage: NSTextStorage, range: NSRange) {
        let nsString = storage.string as NSString
        // Clamp into the storage's valid byte range. Range can drift out of
        // bounds during multi-edit transactions where storage.length already
        // updated but the edited range reflects the pre-edit position.
        let loc = max(0, min(range.location, nsString.length))
        let len = max(0, min(range.length, nsString.length - loc))
        let safeRange = NSRange(location: loc, length: len)
        guard safeRange.length > 0 else { return }

        // Reset to default color first so old highlighting doesn't leak through.
        let baseAttrs: [NSAttributedString.Key: Any] = [
            .foregroundColor: EditorTheme.foreground,
            .font: NSFont.monospacedSystemFont(ofSize: 13, weight: .regular),
        ]
        storage.setAttributes(baseAttrs, range: safeRange)

        let text = nsString.substring(with: safeRange)
        let baseLoc = safeRange.location

        // Order matters: comments swallow keywords inside them, so colour
        // comments LAST (they overwrite everything underneath).
        applyRegex(text, baseLoc: baseLoc, in: storage,
                   pattern: #"#\w+"#, color: EditorTheme.preprocessor)

        // Numbers
        applyRegex(text, baseLoc: baseLoc, in: storage,
                   pattern: #"\b\d+\.?\d*([eE][+-]?\d+)?[fFuU]?\b"#,
                   color: EditorTheme.number)

        // Identifiers — we walk the text once and classify each word against
        // our token tables. Faster than four separate regex passes for the
        // identifier categories.
        let identRegex = try! NSRegularExpression(pattern: #"\b[A-Za-z_][A-Za-z0-9_]*\b"#)
        identRegex.enumerateMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length)) { m, _, _ in
            guard let m = m else { return }
            let word = (text as NSString).substring(with: m.range)
            let absRange = NSRange(location: baseLoc + m.range.location, length: m.range.length)
            if Self.keywords.contains(word) {
                storage.addAttribute(.foregroundColor, value: EditorTheme.keyword, range: absRange)
            } else if Self.types.contains(word) {
                storage.addAttribute(.foregroundColor, value: EditorTheme.type, range: absRange)
            } else if Self.builtins.contains(word) {
                storage.addAttribute(.foregroundColor, value: EditorTheme.builtin, range: absRange)
            } else if Self.functions.contains(word) {
                // Color as function only if followed by '(' — otherwise it's
                // a variable reference, leave it default.
                let after = m.range.location + m.range.length
                let ns = text as NSString
                if after < ns.length, ns.character(at: after) == 0x28 /* ( */ {
                    storage.addAttribute(.foregroundColor, value: EditorTheme.function, range: absRange)
                }
            }
        }

        // Strings (rare in shaders but cheap to support).
        applyRegex(text, baseLoc: baseLoc, in: storage,
                   pattern: #""(?:[^"\\]|\\.)*""#, color: EditorTheme.string)

        // Comments come last so they win.
        applyRegex(text, baseLoc: baseLoc, in: storage,
                   pattern: #"//[^\n]*"#, color: EditorTheme.comment)
        applyRegex(text, baseLoc: baseLoc, in: storage,
                   pattern: #"/\*[\s\S]*?\*/"#, color: EditorTheme.comment)
    }

    private func applyRegex(_ text: String, baseLoc: Int, in storage: NSTextStorage,
                            pattern: String, color: NSColor) {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return }
        let ns = text as NSString
        re.enumerateMatches(in: text, range: NSRange(location: 0, length: ns.length)) { m, _, _ in
            guard let m = m else { return }
            let absRange = NSRange(location: baseLoc + m.range.location, length: m.range.length)
            storage.addAttribute(.foregroundColor, value: color, range: absRange)
        }
    }
}
