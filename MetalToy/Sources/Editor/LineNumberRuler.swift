import AppKit

/// Custom ruler view that draws line numbers down the left gutter, matching
/// the editor's font and scrolling. Implementation adapted from Apple's
/// docs on NSRulerView; the trick is using the text container's line
/// fragment rects so wrapped lines don't double-count.
final class LineNumberRuler: NSRulerView {

    weak var textView: NSTextView?

    init(textView: NSTextView) {
        self.textView = textView
        super.init(scrollView: textView.enclosingScrollView, orientation: .verticalRuler)
        self.clientView = textView
        self.ruleThickness = 44
    }

    required init(coder: NSCoder) { fatalError() }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        guard let textView = textView,
              let layoutManager = textView.layoutManager,
              let textContainer = textView.textContainer else { return }

        // Paint the gutter background.
        EditorTheme.gutter.setFill()
        rect.fill()

        let content = textView.string as NSString
        let visibleRect = scrollView?.contentView.bounds ?? .zero
        let visibleGlyphRange = layoutManager.glyphRange(forBoundingRect: visibleRect, in: textContainer)
        let visibleCharRange = layoutManager.characterRange(forGlyphRange: visibleGlyphRange, actualGlyphRange: nil)

        // Count newlines preceding the first visible character to know which
        // line number to start at.
        var lineNumber = 1
        if visibleCharRange.location > 0 {
            content.enumerateSubstrings(
                in: NSRange(location: 0, length: visibleCharRange.location),
                options: [.byLines, .substringNotRequired]
            ) { _, _, _, _ in lineNumber += 1 }
        }

        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .regular),
            .foregroundColor: EditorTheme.lineNumber,
        ]

        // Walk the visible character range one line at a time. For each line,
        // ask the layout manager for the rect of its first glyph and render
        // the number at that y. This handles soft-wrapped lines correctly
        // because we only draw on hard line breaks.
        var charIndex = visibleCharRange.location
        let endIndex = NSMaxRange(visibleCharRange)
        while charIndex < endIndex {
            let lineRange = content.lineRange(for: NSRange(location: charIndex, length: 0))
            let glyphRange = layoutManager.glyphRange(forCharacterRange: lineRange, actualCharacterRange: nil)
            if glyphRange.length > 0 {
                var effective = NSRange()
                let lineRect = layoutManager.lineFragmentRect(forGlyphAt: glyphRange.location,
                                                              effectiveRange: &effective)
                let yInTextView = lineRect.origin.y + textView.textContainerInset.height
                let yInRuler = convert(NSPoint(x: 0, y: yInTextView), from: textView).y

                let str = "\(lineNumber)" as NSString
                let size = str.size(withAttributes: attrs)
                let drawRect = NSRect(
                    x: ruleThickness - size.width - 8,
                    y: yInRuler + (lineRect.height - size.height) / 2,
                    width: size.width,
                    height: size.height
                )
                str.draw(in: drawRect, withAttributes: attrs)
            }
            lineNumber += 1
            charIndex = NSMaxRange(lineRange)
        }
    }
}
