import AppKit
import SwiftUI

struct SourceEditor: NSViewRepresentable {
    let file: DockerFile

    func makeNSView(context: Context) -> NSScrollView {
        file.editor.scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        file.editor.updateLanguage(file.format)
    }
}

@MainActor
final class SourcePane: NSObject, NSTextViewDelegate {
    let scroll = NSScrollView()
    let view: CodeText
    private weak var file: DockerFile?
    private let history = UndoManager()
    private var language: DockerFormat
    private var pendingHighlight: Task<Void, Never>?

    init(file: DockerFile) {
        self.file = file
        language = file.format
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: 650, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        container.lineFragmentPadding = 0
        storage.addLayoutManager(layout)
        layout.addTextContainer(container)
        view = CodeText(frame: NSRect(x: 0, y: 0, width: 650, height: 460), textContainer: container)
        super.init()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = true
        scroll.backgroundColor = .textBackgroundColor
        view.minSize = .zero
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.autoresizingMask = [.width]
        view.isRichText = false
        view.importsGraphics = false
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticLinkDetectionEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.isContinuousSpellCheckingEnabled = false
        view.isGrammarCheckingEnabled = false
        view.isAutomaticTextCompletionEnabled = false
        view.isAutomaticDataDetectionEnabled = false
        view.allowsUndo = true
        view.usesFindBar = true
        view.isIncrementalSearchingEnabled = true
        let font = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
        view.font = font
        view.textColor = .textColor
        view.insertionPointColor = .textColor
        view.textContainerInset = NSSize(width: 46, height: 10)
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 3
        view.defaultParagraphStyle = style
        view.typingAttributes = [.paragraphStyle: style, .font: font, .foregroundColor: NSColor.textColor]
        view.string = file.text
        view.updateLines()
        view.setSelectedRange(NSRange(location: 0, length: 0))
        view.setAccessibilityLabel(file.name)
        view.delegate = self
        scroll.documentView = view
        highlight()
    }

    func undoManager(for view: NSTextView) -> UndoManager? { history }

    func updateLanguage(_ format: DockerFormat) {
        guard language != format else { return }
        language = format
        highlight()
    }

    func focus() { view.window?.makeFirstResponder(view) }

    func find(replace: Bool) {
        focus()
        let item = NSMenuItem()
        item.tag = replace ? NSTextFinder.Action.showReplaceInterface.rawValue : NSTextFinder.Action.showFindInterface.rawValue
        view.performFindPanelAction(item)
    }

    func jump(to offset: Int) {
        focus()
        let range = NSRange(location: min(offset, view.string.utf16.count), length: 0)
        view.setSelectedRange(range)
        updateCursor()
        view.scrollRangeToVisible(range)
        view.showFindIndicator(for: (view.string as NSString).lineRange(for: range))
    }

    func restore(_ text: String) {
        focus()
        view.breakUndoCoalescing()
        view.insertText(text, replacementRange: NSRange(location: 0, length: view.string.utf16.count))
        view.breakUndoCoalescing()
        jump(to: 0)
    }

    func textDidChange(_ notification: Notification) {
        file?.text = view.string
        view.updateLines()
        updateCursor()
        pendingHighlight?.cancel()
        pendingHighlight = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(45))
            guard !Task.isCancelled else { return }
            self?.highlight()
        }
    }

    func textViewDidChangeSelection(_ notification: Notification) { updateCursor() }

    private func updateCursor() {
        guard let file else { return }
        let source = view.string as NSString
        let position = min(view.selectedRange().location, source.length)
        let range = source.lineRange(for: NSRange(location: position, length: 0))
        file.line = view.lineNumber(at: position)
        file.column = source.substring(with: NSRange(location: range.location, length: position - range.location)).count + 1
        file.currentLine = source.substring(with: range).trimmingCharacters(in: .newlines)
        view.needsDisplay = true
    }

    func textView(_ textView: NSTextView, doCommandBy command: Selector) -> Bool {
        if command == #selector(NSResponder.insertTab(_:)) {
            view.insertText("  ", replacementRange: view.selectedRange())
            return true
        }
        guard command == #selector(NSResponder.insertNewline(_:)) else { return false }
        let source = view.string as NSString
        let selection = view.selectedRange()
        let start = source.lineRange(for: selection).location
        let before = source.substring(with: NSRange(location: start, length: selection.location - start))
        var indent = String(before.prefix { $0 == " " || $0 == "\t" })
        if language == .compose && before.trimmingCharacters(in: .whitespaces).hasSuffix(":") { indent += "  " }
        view.insertText("\n" + indent, replacementRange: selection)
        return true
    }

    func toggleComment() {
        focus()
        let source = view.string as NSString
        let range = source.lineRange(for: view.selectedRange())
        let lines = source.substring(with: range).components(separatedBy: "\n")
        let uncomment = lines.allSatisfy { line in
            let body = line.drop(while: { $0.isWhitespace })
            return body.isEmpty || body.hasPrefix("#")
        }
        let result = lines.map { line -> String in
            let indent = line.prefix { $0.isWhitespace }
            let body = line.dropFirst(indent.count)
            if body.isEmpty { return line }
            if uncomment { return String(indent) + body.dropFirst(body.hasPrefix("# ") ? 2 : 1) }
            return String(indent) + "# " + body
        }.joined(separator: "\n")
        view.insertText(result, replacementRange: range)
        view.setSelectedRange(NSRange(location: range.location, length: result.utf16.count - (result.hasSuffix("\n") ? 1 : 0)))
    }

    private func highlight() {
        guard let layout = view.layoutManager else { return }
        let source = view.string
        let full = NSRange(location: 0, length: source.utf16.count)
        layout.removeTemporaryAttribute(.foregroundColor, forCharacterRange: full)
        for (regex, color) in TokenColors.patterns[language] ?? [] {
            regex.enumerateMatches(in: source, range: full) { match, _, _ in
                guard let match else { return }
                layout.addTemporaryAttribute(.foregroundColor, value: color, forCharacterRange: match.range)
            }
        }
        view.needsDisplay = true
    }
}

private enum TokenColors {
    // Keep syntax readable against both system editor backgrounds.
    private static func token(_ base: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return base.blended(withFraction: dark ? 0.23 : 0.32, of: dark ? .white : .black) ?? base
        }
    }

    static let patterns: [DockerFormat: [(NSRegularExpression, NSColor)]] = {
        let shared: [(String, NSColor)] = [
            (#"\b(?:true|false|null|[0-9]+)\b"#, .systemIndigo),
            (#""(?:\\.|[^"\\\n])*"|'[^'\n]*'"#, .systemRed),
            (#"\$\{?\w+\}?"#, .systemPurple),
            (#"(?:^|\s)#.*$"#, .secondaryLabelColor)
        ]
        let rules: [DockerFormat: [(String, NSColor)]] = [
            .compose: [(#"^[ \t]*[- ]?[\w.-]+(?=:\s|:$)"#, .systemTeal)] + shared,
            .docker: [(#"(?i)^[ \t]*[A-Z]+\b|\bAS\b"#, .systemPink),
                      (#"--[\w-]+"#, .systemTeal)] + shared,
            .environment: [(#"^[ \t]*[\w.]+(?==)"#, .systemTeal)] + shared,
            .ignore: [(#"^!.*$"#, .systemPurple), (#"^#.*$"#, .secondaryLabelColor)]
        ]
        return rules.mapValues { pairs in
            pairs.compactMap { regex, color in
                guard let pattern = try? NSRegularExpression(pattern: regex, options: .anchorsMatchLines) else { return nil }
                return (pattern, color == .secondaryLabelColor ? color : token(color))
            }
        }
    }()
}

// Logical line numbers stay aligned with TextKit even when a long instruction wraps.
final class CodeText: NSTextView {
    private var starts = [0]

    override func becomeFirstResponder() -> Bool {
        let result = super.becomeFirstResponder()
        needsDisplay = true
        return result
    }

    override func resignFirstResponder() -> Bool {
        let result = super.resignFirstResponder()
        needsDisplay = true
        return result
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateLines()
    }

    func updateLines() {
        starts = [0]
        for (offset, unit) in string.utf16.enumerated() where unit == 10 { starts.append(offset + 1) }
        needsDisplay = true
    }

    func lineNumber(at index: Int) -> Int {
        var low = 0, high = starts.count
        while low < high {
            let mid = (low + high) / 2
            if starts[mid] <= index { low = mid + 1 } else { high = mid }
        }
        return max(1, low)
    }

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        guard let layout = layoutManager, let container = textContainer else { return }
        let origin = textContainerOrigin
        let visible = rect.offsetBy(dx: -origin.x, dy: -origin.y)
        let glyphs = layout.glyphRange(forBoundingRect: visible, in: container)
        let first = lineNumber(at: layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil).location) - 1
        let selection = selectedRange()
        let active = lineNumber(at: selection.location) - 1
        let length = string.utf16.count
        for i in first..<starts.count {
            let fragment: NSRect
            if starts[i] >= length {
                fragment = layout.extraLineFragmentRect
            } else {
                let glyph = layout.glyphIndexForCharacter(at: starts[i])
                fragment = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            }
            let y = origin.y + fragment.minY
            if y > rect.maxY { break }
            if i == active && selection.length == 0 && window?.firstResponder === self {
                NSColor.labelColor.withAlphaComponent(0.045).setFill()
                NSRect(x: 0, y: y, width: bounds.width, height: max(18, fragment.height)).fill()
            }
            let label = "\(i + 1)" as NSString
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular),
                .foregroundColor: i == active ? NSColor.secondaryLabelColor : NSColor.tertiaryLabelColor
            ]
            label.draw(at: NSPoint(x: origin.x - 12 - label.size(withAttributes: attrs).width, y: y + 1), withAttributes: attrs)
        }
    }
}
