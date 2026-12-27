import SwiftUI
import AppKit
import Combine

/// Text of one segment. Reading mode: selectable, click → word, double click → edit.
/// Editing mode: editable with the editor shortcuts (spec 7.6, 7.8). Active word and search
/// matches are drawn as layers behind the glyphs so the word highlight can move (spec 7.5).
struct SegmentTextView: NSViewRepresentable {
    struct Highlights: Equatable {
        var matches: [NSRange] = []
        var currentMatch: NSRange?
        /// Words the engine was not sure about: dotted underline.
        var doubtful: [NSRange] = []
        /// Segments chosen with the keyboard, in a paragraph.
        var selected: [NSRange] = []
        /// Where a mark takes to: orange underline.
        var underlined: NSRange?
    }

    let text: String
    let style: TX.TextStyle
    let isEditing: Bool
    var highlights = Highlights()
    /// The text follows it by itself: passing each word through SwiftUI would lay out the whole document.
    var activeWord = ActiveWord.none
    var reduceMotion = false
    var accessibilityLabel: String = ""
    /// Called on a single click with the word index under the pointer (nil between words).
    var onClick: (Int?) -> Void = { _ in }
    /// Instead of `onClick`, where one text has several segments.
    var onClickCharacter: ((Int) -> Void)?
    /// To ask where a character is.
    var lines: TextLines?
    /// Double click: enter editing with the caret at that character.
    var onDoubleClick: (Int) -> Void = { _ in }
    var onCommit: (String) -> Void = { _ in }
    var onCommitNext: (String) -> Void = { _ in }
    var onSplit: (String, Int) -> Void = { _, _ in }
    var onMoveEdge: (String, Int) -> Void = { _, _ in }
    /// Caret position requested when editing starts.
    var initialCaret: Int?

    func makeNSView(context: Context) -> SegmentTextContainer {
        let view = SegmentTextContainer()
        view.textView.coordinator = context.coordinator
        lines?.container = view
        return view
    }

    func updateNSView(_ view: SegmentTextContainer, context: Context) {
        context.coordinator.parent = self
        view.configure(text: text, style: style, editing: isEditing, caret: initialCaret, label: accessibilityLabel)
        view.update(highlights: highlights)
        view.follow(activeWord, animated: !reduceMotion)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: SegmentTextContainer, context: Context) -> CGSize? {
        let width = proposal.width ?? 600
        return CGSize(width: width, height: nsView.height(forWidth: width))
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    final class Coordinator {
        var parent: SegmentTextView
        init(parent: SegmentTextView) { self.parent = parent }
    }
}

/// Where the characters of a text are.
final class TextLines {
    fileprivate weak var container: SegmentTextContainer?

    func top(ofCharacter index: Int) -> CGFloat? { container?.top(ofCharacter: index) }
}

final class SegmentTextContainer: NSView {
    let textView = SegmentNSTextView()
    private let wordLayer = CALayer()
    private let underlineLayer = CALayer()
    private var matchLayers: [CALayer] = []
    private var currentText = ""
    private var currentStyle: TX.TextStyle?
    private var lastHighlights = SegmentTextView.Highlights()
    private var wasEditing = false
    private var activeWord: ActiveWord?
    private var activeWordObservation: AnyCancellable?
    private var wordRanges: [Range<String.Index>] = []
    private var measured: (width: CGFloat, height: CGFloat)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
        wordLayer.cornerRadius = 3
        wordLayer.opacity = 0
        underlineLayer.opacity = 0
        layer?.addSublayer(wordLayer)
        layer?.addSublayer(underlineLayer)
        textView.drawsBackground = false
        textView.isRichText = false
        textView.textContainerInset = .zero
        textView.textContainer?.lineFragmentPadding = 0
        textView.isVerticallyResizable = false
        textView.isHorizontallyResizable = false
        textView.allowsUndo = true
        textView.usesFindBar = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.focusRingType = .none
        addSubview(textView)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    func configure(text: String, style: TX.TextStyle, editing: Bool, caret: Int?, label: String) {
        let styleChanged = currentStyle?.size != style.size || currentStyle?.lineHeight != style.lineHeight
        if styleChanged || (!editing && text != currentText) || (editing && !wasEditing) {
            currentText = text
            currentStyle = style
            let attributes = Self.attributes(style, isRightToLeft: WritingScript.isRightToLeft(text))
            textView.textStorage?.setAttributedString(NSAttributedString(string: text, attributes: attributes))
            textView.typingAttributes = attributes
            wordRanges = EditorOperations.wordRanges(in: text)
            measured = nil
            needsLayout = true
            invalidateIntrinsicContentSize()
        }
        textView.selectedTextAttributes = [.backgroundColor: NSColor.selectedTextBackgroundColor]
        textView.isEditable = editing
        textView.isSelectable = true
        textView.setAccessibilityLabel(label)
        if editing && !wasEditing {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.window?.makeFirstResponder(self.textView)
                let length = (self.textView.string as NSString).length
                self.textView.setSelectedRange(NSRange(location: min(caret ?? length, length), length: 0))
            }
        } else if !editing && wasEditing, window?.firstResponder === textView {
            window?.makeFirstResponder(nil)
        }
        if editing != wasEditing { needsLayout = true }
        // What is typed changes the height.
        if editing || wasEditing { measured = nil }
        wasEditing = editing
    }

    static func attributes(_ style: TX.TextStyle, isRightToLeft: Bool = false) -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        if isRightToLeft {
            paragraph.baseWritingDirection = .rightToLeft
            paragraph.alignment = .right
        }
        paragraph.minimumLineHeight = style.lineHeight
        paragraph.maximumLineHeight = style.lineHeight
        let font = NSFont.systemFont(ofSize: style.size, weight: .regular)
        let baselineOffset = (style.lineHeight - (font.ascender - font.descender)) / 4
        return [
            .font: font,
            .foregroundColor: TX.NSColors.textPrimary,
            .paragraphStyle: paragraph,
            .baselineOffset: baselineOffset
        ]
    }

    func height(forWidth width: CGFloat) -> CGFloat {
        if let measured, measured.width == width { return measured.height }
        guard let container = textView.textContainer, let manager = textView.layoutManager else { return 24 }
        container.containerSize = NSSize(width: width, height: .greatestFiniteMagnitude)
        manager.ensureLayout(for: container)
        let used = manager.usedRect(for: container).height
        let height = max(ceil(used), currentStyle?.lineHeight ?? 24)
        measured = (width, height)
        // The text is left as it was measured, which may not be how it is shown.
        if width != bounds.width { needsLayout = true }
        return height
    }

    func top(ofCharacter index: Int) -> CGFloat? {
        guard bounds.width > 0, let manager = textView.layoutManager, index < (textView.string as NSString).length else { return nil }
        return manager.lineFragmentRect(forGlyphAt: manager.glyphIndexForCharacter(at: index), effectiveRange: nil).minY
    }

    override func layout() {
        super.layout()
        textView.frame = bounds
        textView.textContainer?.containerSize = NSSize(width: bounds.width, height: .greatestFiniteMagnitude)
        drawMarks(lastHighlights)
        drawActiveWord(activeWord?.index, animated: false)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        drawMarks(lastHighlights)
        drawActiveWord(activeWord?.index, animated: false)
    }

    // MARK: Highlights

    func follow(_ word: ActiveWord, animated: Bool) {
        guard word !== activeWord else { return }
        activeWord = word
        activeWordObservation = word.$index.removeDuplicates().sink { [weak self] in self?.drawActiveWord($0, animated: animated) }
    }

    func update(highlights: SegmentTextView.Highlights) {
        let old = lastHighlights
        lastHighlights = highlights
        // The layout is about to draw everything.
        guard !needsLayout else { return }
        if highlights != old {
            drawMarks(highlights)
        }
    }

    /// Doubtful words and search matches.
    private func drawMarks(_ highlights: SegmentTextView.Highlights) {
        guard let manager = textView.layoutManager, let container = textView.textContainer else { return }
        let whole = NSRange(location: 0, length: (textView.string as NSString).length)
        manager.removeTemporaryAttribute(.underlineStyle, forCharacterRange: whole)
        manager.removeTemporaryAttribute(.underlineColor, forCharacterRange: whole)
        manager.removeTemporaryAttribute(.backgroundColor, forCharacterRange: whole)
        for range in highlights.selected where NSMaxRange(range) <= whole.length {
            manager.addTemporaryAttribute(.backgroundColor, value: NSColor(TX.Colors.selectionRow), forCharacterRange: range)
        }
        if !textView.isEditable {
            for range in highlights.doubtful where NSMaxRange(range) <= whole.length {
                manager.addTemporaryAttributes([
                    .underlineStyle: NSUnderlineStyle([.single, .patternDot]).rawValue,
                    .underlineColor: TX.NSColors.textSecondary
                ], forCharacterRange: range)
            }
        }

        if let range = highlights.underlined, NSMaxRange(range) <= whole.length {
            manager.addTemporaryAttributes([
                .underlineStyle: NSUnderlineStyle.thick.rawValue, .underlineColor: NSColor(TX.Colors.accentFill)
            ], forCharacterRange: range)
        }

        // Search matches (amber 30 %, current 60 % with 1 px outline).
        matchLayers.forEach { $0.removeFromSuperlayer() }
        matchLayers = highlights.matches.compactMap { range -> CALayer? in
            guard NSMaxRange(range) <= (textView.string as NSString).length else { return nil }
            let rect = manager.boundingRect(forGlyphRange: manager.glyphRange(forCharacterRange: range, actualCharacterRange: nil), in: container)
            let l = CALayer()
            let isCurrent = highlights.currentMatch == range
            l.backgroundColor = TX.NSColors.searchMatch.withAlphaComponent(isCurrent ? 0.6 : 0.3).resolved(in: self)
            if isCurrent {
                l.borderColor = TX.NSColors.searchMatch.resolved(in: self)
                l.borderWidth = 1
            }
            l.cornerRadius = 3
            l.frame = rect.insetBy(dx: -1, dy: 1)
            layer?.insertSublayer(l, below: wordLayer)
            return l
        }

    }

    /// Active word: background word.active + 2 pt underline orange.400; 80 ms linear between words.
    private func drawActiveWord(_ activeWord: Int?, animated: Bool) {
        guard let manager = textView.layoutManager, let container = textView.textContainer,
              let index = activeWord, index < wordRanges.count, !textView.isEditable else {
            wordLayer.opacity = 0
            underlineLayer.opacity = 0
            return
        }
        let nsRange = NSRange(wordRanges[index], in: currentText)
        let glyphs = manager.glyphRange(forCharacterRange: nsRange, actualCharacterRange: nil)
        let rect = manager.boundingRect(forGlyphRange: glyphs, in: container).insetBy(dx: -2, dy: 2)
        CATransaction.begin()
        CATransaction.setAnimationDuration(animated && wordLayer.opacity > 0 ? 0.08 : 0)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .linear))
        wordLayer.backgroundColor = TX.NSColors.wordActive.resolved(in: self)
        wordLayer.frame = rect
        wordLayer.opacity = 1
        underlineLayer.backgroundColor = TX.NSColors.accentText.resolved(in: self)
        underlineLayer.frame = CGRect(x: rect.minX + 2, y: rect.maxY - 2, width: rect.width - 4, height: 2)
        underlineLayer.opacity = 1
        CATransaction.commit()
    }
}

final class SegmentNSTextView: NSTextView {
    weak var coordinator: SegmentTextView.Coordinator?

    convenience init() {
        let storage = NSTextStorage()
        let manager = NSLayoutManager()
        storage.addLayoutManager(manager)
        let container = NSTextContainer(size: NSSize(width: 600, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = false
        manager.addTextContainer(container)
        self.init(frame: .zero, textContainer: container)
    }

    override var acceptsFirstResponder: Bool { isEditable || super.acceptsFirstResponder }

    override func mouseDown(with event: NSEvent) {
        guard !isEditable, let parent = coordinator?.parent else { return super.mouseDown(with: event) }
        let point = convert(event.locationInWindow, from: nil)
        let charIndex = characterIndexForInsertion(at: point)
        if event.clickCount >= 2 {
            parent.onDoubleClick(charIndex)
            return
        }
        // A drag selects text for copying; a plain click selects the segment and moves the audio.
        let start = event.locationInWindow
        var dragged = false
        while let next = window?.nextEvent(matching: [.leftMouseUp, .leftMouseDragged]) {
            if next.type == .leftMouseDragged, hypot(next.locationInWindow.x - start.x, next.locationInWindow.y - start.y) > 3 {
                dragged = true
                window?.makeFirstResponder(self)
                super.mouseDown(with: event)
                break
            }
            if next.type == .leftMouseUp { break }
        }
        if !dragged, let onClickCharacter = parent.onClickCharacter {
            onClickCharacter(charIndex)
        } else if !dragged {
            let ranges = EditorOperations.wordRanges(in: string)
            let word = ranges.firstIndex { NSRange($0, in: string).contains(charIndex) || NSMaxRange(NSRange($0, in: string)) == charIndex }
            parent.onClick(word)
        }
    }

    override func doCommand(by selector: Selector) {
        guard isEditable, let parent = coordinator?.parent else { return super.doCommand(by: selector) }
        let flags = NSApp.currentEvent?.modifierFlags.intersection([.command, .option, .shift, .control]) ?? []
        switch selector {
        case #selector(cancelOperation(_:)):
            parent.onCommit(string)
        case #selector(insertNewline(_:)) where flags == .command:
            parent.onCommitNext(string)
        case #selector(insertNewlineIgnoringFieldEditor(_:)), #selector(insertLineBreak(_:)):
            // ⌥Return splits at the caret (never inserts a line break, spec 10.9).
            parent.onSplit(string, selectedRange().location)
        case #selector(insertNewline(_:)) where flags == .option:
            parent.onSplit(string, selectedRange().location)
        case #selector(insertNewline(_:)):
            // Return inside a segment keeps it as one paragraph: commit instead of breaking the line.
            parent.onCommit(string)
        case #selector(moveUp(_:)) where flags.contains(.option), #selector(moveParagraphBackwardAndModifySelection(_:)):
            if isOnFirstLine { parent.onMoveEdge(string, -1) } else { super.doCommand(by: selector) }
        case #selector(moveDown(_:)) where flags.contains(.option), #selector(moveParagraphForwardAndModifySelection(_:)):
            if isOnLastLine { parent.onMoveEdge(string, 1) } else { super.doCommand(by: selector) }
        default:
            super.doCommand(by: selector)
        }
    }

    override func keyDown(with event: NSEvent) {
        // ⌥↑ / ⌥↓ arrive as moveToBeginning/EndOfParagraph on macOS; handle at the edges here.
        if isEditable, event.modifierFlags.intersection([.command, .option, .shift, .control]) == .option,
           let parent = coordinator?.parent {
            if event.keyCode == KeyCode.up, isOnFirstLine { parent.onMoveEdge(string, -1); return }
            if event.keyCode == KeyCode.down, isOnLastLine { parent.onMoveEdge(string, 1); return }
            if event.keyCode == KeyCode.returnKey { parent.onSplit(string, selectedRange().location); return }
        }
        super.keyDown(with: event)
    }

    override func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder()
        // Click outside the segment: save and leave editing (spec 7.6).
        if ok, isEditable, let parent = coordinator?.parent {
            let text = string
            DispatchQueue.main.async { parent.onCommit(text) }
        }
        return ok
    }

    private var isOnFirstLine: Bool { lineRect(at: selectedRange().location).minY <= 1 }
    private var isOnLastLine: Bool {
        let r = lineRect(at: selectedRange().location)
        guard let manager = layoutManager, let container = textContainer else { return true }
        return r.maxY >= manager.usedRect(for: container).maxY - 1
    }

    private func lineRect(at location: Int) -> NSRect {
        guard let manager = layoutManager else { return .zero }
        let length = (string as NSString).length
        if length == 0 { return .zero }
        let glyph = manager.glyphIndexForCharacter(at: min(location, length - 1))
        return manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
    }
}

extension NSColor {
    /// CGColor resolved against a view's effective appearance (layers do not resolve dynamic colours).
    func resolved(in view: NSView) -> CGColor {
        var result = cgColor
        view.effectiveAppearance.performAsCurrentDrawingAppearance { result = self.cgColor }
        return result
    }
}
