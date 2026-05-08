import SwiftUI
import AppKit

struct CodeEditor: NSViewControllerRepresentable {
    @Binding var text: String
    var externalReplaceToken: Int = 0
    var onCursorChange: ((Int, Int) -> Void)? = nil

    func makeNSViewController(context: Context) -> CodeEditorController {
        let vc = CodeEditorController()
        vc.onTextChange = { newText in
            text = newText
        }
        vc.onCursorChange = onCursorChange
        vc.initialText = text
        return vc
    }

    func updateNSViewController(_ vc: CodeEditorController, context: Context) {
        vc.onTextChange = { newText in
            text = newText
        }
        vc.onCursorChange = onCursorChange

        if context.coordinator.lastReplaceToken != externalReplaceToken {
            context.coordinator.lastReplaceToken = externalReplaceToken
            vc.setText(text)
        } else if vc.currentText != text {
            vc.setText(text)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        var lastReplaceToken: Int = 0
    }
}

// MARK: - Multi-cursor text view

/// NSTextView subclass that adds Option+Click to place additional cursors
/// and draws secondary cursor carets visually.
final class MultiCursorTextView: NSTextView {

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.option) && !event.modifierFlags.contains(.command) {
            let point = convert(event.locationInWindow, from: nil)
            let clickIndex = characterIndexForInsertion(at: point)
            guard clickIndex != NSNotFound else {
                super.mouseDown(with: event)
                return
            }
            var ranges = selectedRanges.map { $0.rangeValue }
            let newRange = NSRange(location: clickIndex, length: 0)
            if !ranges.contains(newRange) {
                ranges.append(newRange)
            }
            setSelectedRanges(ranges.map { NSValue(range: $0) },
                              affinity: .downstream, stillSelecting: false)
            return
        }
        super.mouseDown(with: event)
    }

    override func keyDown(with event: NSEvent) {
        // Escape collapses multi-cursor to single cursor
        if event.keyCode == 53 { // Escape
            let ranges = selectedRanges.map { $0.rangeValue }
            if ranges.count > 1 {
                setSelectedRange(ranges[0])
                return
            }
        }
        super.keyDown(with: event)
    }
}

// MARK: - Line number gutter (sibling view, outside scroll view)

private let gutterWidth: CGFloat = 44

private final class LineGutterView: NSView {
    weak var textView: NSTextView?

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let textView = textView,
              let layoutManager = textView.layoutManager,
              let textContainer = textView.textContainer else {
            EditorTheme.gutter.setFill()
            dirtyRect.fill()
            return
        }

        EditorTheme.gutter.setFill()
        bounds.fill()

        let content = textView.string as NSString
        guard content.length > 0 else { return }

        let scrollOriginY = textView.enclosingScrollView?.contentView.bounds.origin.y ?? 0
        let visibleHeight = textView.enclosingScrollView?.contentView.bounds.height ?? bounds.height
        let visibleRect = NSRect(x: 0, y: scrollOriginY,
                                 width: textView.bounds.width, height: visibleHeight)
        let glyphRange = layoutManager.glyphRange(forBoundingRect: visibleRect, in: textContainer)
        let charRange = layoutManager.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)

        var lineNumber = 1
        if charRange.location > 0 {
            content.enumerateSubstrings(
                in: NSRange(location: 0, length: charRange.location),
                options: [.byLines, .substringNotRequired]
            ) { _, _, _, _ in lineNumber += 1 }
        }

        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .regular),
            .foregroundColor: EditorTheme.lineNumber,
        ]

        let insetY = textView.textContainerInset.height
        var charIndex = charRange.location
        let endIndex = NSMaxRange(charRange)
        while charIndex < endIndex {
            let lineRange = content.lineRange(for: NSRange(location: charIndex, length: 0))
            let glyphs = layoutManager.glyphRange(forCharacterRange: lineRange, actualCharacterRange: nil)
            if glyphs.length > 0 {
                var effective = NSRange()
                let lineRect = layoutManager.lineFragmentRect(forGlyphAt: glyphs.location, effectiveRange: &effective)
                let yInGutter = lineRect.origin.y + insetY - scrollOriginY

                let str = "\(lineNumber)" as NSString
                let size = str.size(withAttributes: attrs)
                let drawRect = NSRect(
                    x: gutterWidth - size.width - 8,
                    y: yInGutter + (lineRect.height - size.height) / 2,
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

// MARK: - View Controller

final class CodeEditorController: NSViewController, NSTextViewDelegate {
    private var scrollView: NSScrollView!
    private var textView: MultiCursorTextView!
    private var gutterView: LineGutterView!
    private let highlighter = GLSLSyntaxHighlighter()
    private var scrollObserver: NSObjectProtocol?
    private var editObserver: NSObjectProtocol?
    private var keyMonitor: Any?
    private var currentLineHighlightRange: NSRange?

    var onTextChange: ((String) -> Void)?
    var onCursorChange: ((Int, Int) -> Void)?
    var initialText: String = ""
    private var suppressCallbacks = false

    var currentText: String { textView?.string ?? "" }

    override func loadView() {
        let editorBG = EditorTheme.background
        let monoFont = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)

        let container = NSView()

        // Build text system manually so we can use our MultiCursorTextView subclass
        let textStorage = NSTextStorage()
        let layoutManager = NSLayoutManager()
        textStorage.addLayoutManager(layoutManager)
        let textContainer = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        textContainer.widthTracksTextView = true
        textContainer.heightTracksTextView = false
        layoutManager.addTextContainer(textContainer)

        textView = MultiCursorTextView(frame: .zero, textContainer: textContainer)
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]

        scrollView = NSScrollView()
        scrollView.documentView = textView
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = true
        scrollView.backgroundColor = editorBG
        scrollView.contentView.postsBoundsChangedNotifications = true

        textView.font = monoFont
        textView.textColor = EditorTheme.foreground
        textView.backgroundColor = editorBG
        textView.drawsBackground = true
        textView.insertionPointColor = .white
        textView.selectedTextAttributes = [
            .backgroundColor: EditorTheme.selection,
            .foregroundColor: NSColor.white,
        ]
        textView.isEditable = true
        textView.isSelectable = true
        textView.isRichText = false
        textView.textContainerInset = NSSize(width: 4, height: 8)
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.delegate = self
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true

        textView.typingAttributes = [
            .foregroundColor: EditorTheme.foreground,
            .font: monoFont,
        ]

        textView.textStorage?.delegate = highlighter

        // Gutter view (left side, sibling of scroll view)
        gutterView = LineGutterView()
        gutterView.textView = textView

        container.addSubview(gutterView)
        container.addSubview(scrollView)

        scrollObserver = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification,
            object: scrollView.contentView,
            queue: .main
        ) { [weak self] _ in
            self?.gutterView.needsDisplay = true
        }
        editObserver = NotificationCenter.default.addObserver(
            forName: NSText.didChangeNotification,
            object: textView,
            queue: .main
        ) { [weak self] _ in
            self?.gutterView.needsDisplay = true
        }

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self = self,
                  self.view.window?.firstResponder === self.textView else {
                return event
            }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let cmd      = flags.contains(.command)
            let shift    = flags.contains(.shift)
            let option   = flags.contains(.option)
            let key      = event.charactersIgnoringModifiers

            // Cmd only
            if cmd && !shift && !option {
                switch key {
                case "f":
                    let item = NSMenuItem()
                    item.tag = Int(NSTextFinder.Action.showFindInterface.rawValue)
                    self.textView.performTextFinderAction(item)
                    return nil
                case "g":
                    self.showGoToLine()
                    return nil
                case "d":
                    self.selectNextOccurrence()
                    return nil
                case "l":
                    self.selectCurrentLine()
                    return nil
                case "/":
                    self.toggleComment()
                    return nil
                case "u":
                    self.undoLastCursor()
                    return nil
                default: break
                }
            }
            // Cmd+Shift
            if cmd && shift && !option {
                switch key {
                case "d", "D":
                    self.duplicateLine()
                    return nil
                case "l", "L":
                    self.selectAllOccurrences()
                    return nil
                case "k", "K":
                    self.deleteLine()
                    return nil
                default: break
                }
            }
            // Option only (no Cmd)
            if option && !cmd {
                if event.keyCode == 126 { // up arrow
                    self.moveLineUp()
                    return nil
                } else if event.keyCode == 125 { // down arrow
                    self.moveLineDown()
                    return nil
                }
            }
            return event
        }

        self.view = container

        if !initialText.isEmpty {
            setText(initialText)
        }
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        let bounds = view.bounds
        gutterView.frame = NSRect(x: 0, y: 0, width: gutterWidth, height: bounds.height)
        scrollView.frame = NSRect(x: gutterWidth, y: 0, width: bounds.width - gutterWidth, height: bounds.height)
        gutterView.needsDisplay = true
    }

    deinit {
        if let o = scrollObserver { NotificationCenter.default.removeObserver(o) }
        if let o = editObserver { NotificationCenter.default.removeObserver(o) }
        if let m = keyMonitor { NSEvent.removeMonitor(m) }
    }

    func setText(_ newText: String) {
        guard let storage = textView.textStorage else { return }
        suppressCallbacks = true
        let attrs: [NSAttributedString.Key: Any] = [
            .foregroundColor: EditorTheme.foreground,
            .font: NSFont.monospacedSystemFont(ofSize: 13, weight: .regular),
        ]
        let full = NSRange(location: 0, length: storage.length)
        if textView.shouldChangeText(in: full, replacementString: newText) {
            storage.replaceCharacters(in: full, with: NSAttributedString(string: newText, attributes: attrs))
            textView.didChangeText()
        }
        highlighter.highlightAll(storage)
        suppressCallbacks = false
    }

    // MARK: - NSTextViewDelegate

    func textDidChange(_ notification: Notification) {
        guard !suppressCallbacks else { return }
        onTextChange?(textView.string)
        reportCursor()
        highlightCurrentLine()
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        reportCursor()
        highlightCurrentLine()
    }

    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.insertNewline(_:)) {
            let ns = textView.string as NSString
            let sel = textView.selectedRange()
            let lineRange = ns.lineRange(for: NSRange(location: sel.location, length: 0))
            let line = ns.substring(with: lineRange)
            let lead = line.prefix { $0 == " " || $0 == "\t" }
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            let extra = trimmed.hasSuffix("{") ? "    " : ""
            textView.insertText("\n\(lead)\(extra)", replacementRange: sel)
            return true
        }
        if selector == #selector(NSResponder.insertTab(_:)) {
            textView.insertText("    ", replacementRange: textView.selectedRange())
            return true
        }
        return false
    }

    func textView(_ textView: NSTextView, shouldChangeTextIn affectedCharRange: NSRange, replacementString: String?) -> Bool {
        // Skip auto-pairing when there are multiple cursors to avoid conflicts
        let ranges = textView.selectedRanges.map { $0.rangeValue }
        if ranges.count > 1 { return true }

        guard let str = replacementString, str.count == 1 else { return true }
        let pairs: [String: String] = ["{": "}", "(": ")", "[": "]", "\"": "\""]
        guard let closing = pairs[str] else { return true }
        let insert = str + closing
        textView.insertText(insert, replacementRange: affectedCharRange)
        let cursorPos = affectedCharRange.location + 1
        textView.setSelectedRange(NSRange(location: cursorPos, length: 0))
        return false
    }

    // MARK: - Go to line

    private func showGoToLine() {
        let alert = NSAlert()
        alert.messageText = "Go to Line"
        alert.informativeText = "Enter a line number:"
        alert.addButton(withTitle: "Go")
        alert.addButton(withTitle: "Cancel")

        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 200, height: 24))
        field.placeholderString = "Line number"
        alert.accessoryView = field
        alert.window.initialFirstResponder = field

        guard alert.runModal() == .alertFirstButtonReturn,
              let target = Int(field.stringValue), target > 0 else { return }
        goToLine(target)
    }

    private func goToLine(_ target: Int) {
        let ns = textView.string as NSString
        var line = 1
        var charIndex = 0
        while charIndex < ns.length && line < target {
            let lineRange = ns.lineRange(for: NSRange(location: charIndex, length: 0))
            charIndex = NSMaxRange(lineRange)
            line += 1
        }
        let location = min(charIndex, ns.length)
        textView.setSelectedRange(NSRange(location: location, length: 0))
        textView.scrollRangeToVisible(NSRange(location: location, length: 0))
        textView.window?.makeFirstResponder(textView)
        reportCursor()
    }

    // MARK: - Current line highlight

    private func highlightCurrentLine() {
        guard let storage = textView.textStorage else { return }
        if let oldRange = currentLineHighlightRange,
           oldRange.location + oldRange.length <= storage.length {
            storage.removeAttribute(.backgroundColor, range: oldRange)
            highlighter.highlightAll(storage)
        }
        let ns = textView.string as NSString
        guard ns.length > 0 else {
            currentLineHighlightRange = nil
            return
        }
        let sel = textView.selectedRange()
        let loc = min(sel.location, ns.length)
        let lineRange = ns.lineRange(for: NSRange(location: loc, length: 0))
        storage.addAttribute(.backgroundColor, value: NSColor(white: 0.16, alpha: 1.0), range: lineRange)
        currentLineHighlightRange = lineRange
    }

    // MARK: - Toggle comment (Cmd+/)

    private func toggleComment() {
        let ns = textView.string as NSString
        let sel = textView.selectedRange()
        let lineRange = ns.lineRange(for: sel)
        let lines = ns.substring(with: lineRange)
        let lineArray = lines.components(separatedBy: "\n")

        let nonEmpty = lineArray.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        let allCommented = nonEmpty.allSatisfy {
            let trimmed = $0.trimmingCharacters(in: .init(charactersIn: " \t"))
            return trimmed.hasPrefix("//")
        }

        let result: [String]
        if allCommented {
            result = lineArray.map { line in
                guard let range = line.range(of: "// ", options: []) ?? line.range(of: "//", options: []) else { return line }
                let before = line[line.startIndex..<range.lowerBound]
                if before.allSatisfy({ $0 == " " || $0 == "\t" }) {
                    return String(before) + String(line[range.upperBound...])
                }
                return line
            }
        } else {
            let indents = nonEmpty.map { line -> Int in
                line.prefix(while: { $0 == " " || $0 == "\t" }).count
            }
            let minIndent = indents.min() ?? 0
            result = lineArray.map { line in
                if line.trimmingCharacters(in: .whitespaces).isEmpty { return line }
                let idx = line.index(line.startIndex, offsetBy: minIndent)
                return String(line[line.startIndex..<idx]) + "// " + String(line[idx...])
            }
        }

        let newText = result.joined(separator: "\n")
        textView.insertText(newText, replacementRange: lineRange)
        textView.setSelectedRange(NSRange(location: lineRange.location, length: (newText as NSString).length))
    }

    // MARK: - Select next occurrence (Cmd+D)

    private func selectNextOccurrence() {
        let ns = textView.string as NSString
        guard ns.length > 0 else { return }
        var ranges = textView.selectedRanges.map { $0.rangeValue }

        guard let last = ranges.last else { return }

        if last.length == 0 {
            let wordRange = textView.selectionRange(forProposedRange: last, granularity: .selectByWord)
            textView.setSelectedRange(wordRange)
            return
        }

        let searchText = ns.substring(with: ranges[0])
        let searchStart = NSMaxRange(last)

        var found = ns.range(of: searchText, options: [], range: NSRange(location: searchStart, length: ns.length - searchStart))
        if found.location == NSNotFound {
            found = ns.range(of: searchText, options: [], range: NSRange(location: 0, length: searchStart))
        }
        guard found.location != NSNotFound else { return }
        if ranges.contains(where: { $0.location == found.location && $0.length == found.length }) { return }

        ranges.append(found)
        textView.setSelectedRanges(ranges.map { NSValue(range: $0) }, affinity: .downstream, stillSelecting: false)
        textView.scrollRangeToVisible(found)
    }

    // MARK: - Select all occurrences (Cmd+Shift+L)

    private func selectAllOccurrences() {
        let ns = textView.string as NSString
        let sel = textView.selectedRange()
        guard sel.length > 0 else { return }
        let searchText = ns.substring(with: sel)

        var ranges: [NSRange] = []
        var start = 0
        while start < ns.length {
            let found = ns.range(of: searchText, options: [], range: NSRange(location: start, length: ns.length - start))
            if found.location == NSNotFound { break }
            ranges.append(found)
            start = NSMaxRange(found)
        }
        guard !ranges.isEmpty else { return }
        textView.setSelectedRanges(ranges.map { NSValue(range: $0) }, affinity: .downstream, stillSelecting: false)
    }

    // MARK: - Undo last cursor (Cmd+U)

    private func undoLastCursor() {
        var ranges = textView.selectedRanges.map { $0.rangeValue }
        guard ranges.count > 1 else { return }
        ranges.removeLast()
        textView.setSelectedRanges(ranges.map { NSValue(range: $0) }, affinity: .downstream, stillSelecting: false)
        if let last = ranges.last {
            textView.scrollRangeToVisible(last)
        }
    }

    // MARK: - Select current line (Cmd+L)

    private func selectCurrentLine() {
        let ns = textView.string as NSString
        guard ns.length > 0 else { return }
        let sel = textView.selectedRange()
        let lineRange = ns.lineRange(for: sel)
        textView.setSelectedRange(lineRange)
    }

    // MARK: - Duplicate line (Cmd+Shift+D)

    private func duplicateLine() {
        let ns = textView.string as NSString
        let sel = textView.selectedRange()
        let lineRange = ns.lineRange(for: sel)
        let lineText = ns.substring(with: lineRange)
        let insert = lineText.hasSuffix("\n") ? lineText : lineText + "\n"
        textView.insertText(insert, replacementRange: NSRange(location: NSMaxRange(lineRange), length: 0))
        textView.setSelectedRange(NSRange(location: NSMaxRange(lineRange), length: sel.length))
    }

    // MARK: - Delete line (Cmd+Shift+K)

    private func deleteLine() {
        let ns = textView.string as NSString
        guard ns.length > 0 else { return }
        let sel = textView.selectedRange()
        let lineRange = ns.lineRange(for: sel)
        textView.insertText("", replacementRange: lineRange)
        let newLoc = min(lineRange.location, (textView.string as NSString).length)
        textView.setSelectedRange(NSRange(location: newLoc, length: 0))
    }

    // MARK: - Move line up/down (Option+Up/Down)

    private func moveLineUp() {
        let ns = textView.string as NSString
        let sel = textView.selectedRange()
        let lineRange = ns.lineRange(for: sel)
        guard lineRange.location > 0 else { return }
        let prevLineRange = ns.lineRange(for: NSRange(location: lineRange.location - 1, length: 0))
        let currentLine = ns.substring(with: lineRange)
        let prevLine = ns.substring(with: prevLineRange)
        let combinedRange = NSRange(location: prevLineRange.location, length: NSMaxRange(lineRange) - prevLineRange.location)
        let newText: String
        if currentLine.hasSuffix("\n") {
            newText = currentLine + prevLine
        } else {
            let prev = prevLine.hasSuffix("\n") ? String(prevLine.dropLast()) : prevLine
            newText = currentLine + "\n" + prev
        }
        textView.insertText(newText, replacementRange: combinedRange)
        let newCursorLoc = prevLineRange.location + sel.location - lineRange.location
        textView.setSelectedRange(NSRange(location: newCursorLoc, length: sel.length))
    }

    private func moveLineDown() {
        let ns = textView.string as NSString
        let sel = textView.selectedRange()
        let lineRange = ns.lineRange(for: sel)
        guard NSMaxRange(lineRange) < ns.length else { return }
        let nextLineRange = ns.lineRange(for: NSRange(location: NSMaxRange(lineRange), length: 0))
        let currentLine = ns.substring(with: lineRange)
        let nextLine = ns.substring(with: nextLineRange)
        let combinedRange = NSRange(location: lineRange.location, length: NSMaxRange(nextLineRange) - lineRange.location)
        let newText: String
        if nextLine.hasSuffix("\n") {
            newText = nextLine + currentLine
        } else {
            let curr = currentLine.hasSuffix("\n") ? String(currentLine.dropLast()) : currentLine
            newText = nextLine + "\n" + curr
        }
        textView.insertText(newText, replacementRange: combinedRange)
        let newCursorLoc = lineRange.location + nextLineRange.length + sel.location - lineRange.location
        textView.setSelectedRange(NSRange(location: newCursorLoc, length: sel.length))
    }

    // MARK: - Cursor reporting

    private func reportCursor() {
        let ns = textView.string as NSString
        let loc = textView.selectedRange().location
        let prefix = ns.substring(to: min(loc, ns.length))
        let line = prefix.components(separatedBy: "\n").count
        let lastNL = prefix.range(of: "\n", options: .backwards)?.upperBound ?? prefix.startIndex
        let column = prefix.distance(from: lastNL, to: prefix.endIndex) + 1
        onCursorChange?(line, column)
    }
}
