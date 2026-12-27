import Combine
import SwiftUI

/// How the documents are shown, the same for all.
enum DocumentFormat {
    static let timesKey = "document.showsTimes"
    static let splitKey = "document.splitsParagraphs"

    static func showsTimes(_ defaults: UserDefaults = .standard) -> Bool { defaults.object(forKey: timesKey) as? Bool ?? true }
}

/// Segments joined in one text. It knows where each one starts.
struct TextParagraph: Identifiable, Equatable {
    let segments: [TranscriptionSegment]
    let showsSpeaker: Bool
    let text: String
    /// Characters (UTF-16) and words before each segment.
    private let starts: [Int]
    private let firstWords: [Int]

    var id: UUID { segments[0].id }
    var speaker: Int? { segments[0].speaker }

    init(segments: [TranscriptionSegment], showsSpeaker: Bool, text: (TranscriptionSegment) -> String = \.text) {
        self.segments = segments
        self.showsSpeaker = showsSpeaker
        var joined = "", starts: [Int] = [], firstWords: [Int] = [], length = 0, words = 0
        for segment in segments {
            let piece = text(segment)
            // Chinese, Japanese and Thai have no spaces.
            let isTight = [joined.last, piece.first].contains { $0.map(WordSentenceGrouping.isCJKOrThaiOrFullWidth) ?? false }
            if !joined.isEmpty, !isTight { joined += " "; length += 1 }
            starts.append(length)
            firstWords.append(words)
            joined += piece
            length += piece.utf16.count
            words += EditorOperations.wordRanges(in: piece).count
        }
        self.text = joined
        self.starts = starts
        self.firstWords = firstWords
    }

    func position(of segment: UUID) -> Int? { segments.firstIndex { $0.id == segment } }
    func start(at position: Int) -> Int { starts[position] }
    func firstWord(at position: Int) -> Int { firstWords[position] }

    /// The segment of a character, and the character in it.
    func place(ofCharacter index: Int) -> (segment: TranscriptionSegment, character: Int) {
        let position = max(0, (starts.firstIndex { $0 > index } ?? starts.count) - 1)
        return (segments[position], min(index - starts[position], segments[position].text.utf16.count))
    }

    func range(_ range: NSRange, at position: Int) -> NSRange { NSRange(location: range.location + starts[position], length: range.length) }

    func part(_ positions: Range<Int>) -> TextParagraph? {
        positions.isEmpty ? nil : TextParagraph(segments: Array(segments[positions]), showsSpeaker: false)
    }
}

/// A line of a paragraph that has to be seen.
struct LineTarget: Equatable {
    static let anchorId = "line"
    let segment: UUID
    let anchor: UnitPoint
    let isAnimated: Bool
    /// The one that sounds only moves the text when it leaves the middle.
    let onlyIfAway: Bool
    let token = UUID()
}

/// The document without times.
struct ParagraphList: View {
    @ObservedObject var editor: DocumentEditor
    let isSplit: Bool
    let style: TX.TextStyle
    let display: TranslationDisplay
    let target: LineTarget?
    /// The line is ready, at that distance from the top of the window.
    let onLine: (LineTarget, CGFloat) -> Void
    @AppStorage(DoubtfulWords.enabledKey) private var marksDoubtful = true

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(editor.paragraphs(isSplit: isSplit)) { paragraph in
                ParagraphRow(editor: editor, model: model(of: paragraph), onLine: onLine)
                    .equatable()
                    .id(paragraph.id)
                    .padding(.top, paragraph.showsSpeaker ? TX.Space.s24 : TX.Space.s16)
            }
        }
    }

    private func model(of paragraph: TextParagraph) -> ParagraphRow.Model {
        ParagraphRow.Model(
            paragraph: paragraph, style: style, display: display,
            speakerName: paragraph.speaker.map(editor.speakerName),
            editing: editor.editingId.flatMap(paragraph.position),
            matches: editor.matchesBySegment.isEmpty ? [:] : editor.matchesBySegment.filter { paragraph.position(of: $0.key) != nil },
            currentMatch: editor.currentMatch.flatMap { paragraph.position(of: $0.segmentId) == nil ? nil : $0 },
            selected: editor.showsSelection ? paragraph.segments.indices.filter { editor.selection.contains(paragraph.segments[$0].id) } : [],
            underlined: editor.underlined.flatMap { paragraph.position(of: $0) == nil ? nil : $0 },
            marksDoubtful: marksDoubtful,
            target: target.flatMap { paragraph.position(of: $0.segment) == nil ? nil : $0 })
    }
}

/// One paragraph. The segment that is edited opens its box between the text before and after it.
struct ParagraphRow: View, Equatable {
    struct Model: Equatable {
        let paragraph: TextParagraph
        let style: TX.TextStyle
        let display: TranslationDisplay
        let speakerName: String?
        let editing: Int?
        let matches: [UUID: [EditorOperations.Match]]
        let currentMatch: EditorOperations.Match?
        let selected: [Int]
        let underlined: UUID?
        let marksDoubtful: Bool
        let target: LineTarget?
    }

    let editor: DocumentEditor
    let model: Model
    let onLine: (LineTarget, CGFloat) -> Void
    @State private var caret: Int?

    static func == (first: ParagraphRow, second: ParagraphRow) -> Bool {
        first.editor === second.editor && first.model == second.model
    }

    private var paragraph: TextParagraph { model.paragraph }

    var body: some View {
        VStack(alignment: .leading, spacing: TX.Space.s4) {
            if let speaker = paragraph.speaker, paragraph.showsSpeaker { SpeakerLabel(editor: editor, speaker: speaker) }
            switch model.display {
            case .original: original
            case .translated(let language): translation(language, color: TX.Colors.textPrimary)
            case .bilingual(let language):
                original
                translation(language, color: TX.Colors.textSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var original: some View {
        if let editing = model.editing {
            if let before = paragraph.part(0..<editing) { text(before) }
            SegmentEditBox(editor: editor, segment: paragraph.segments[editing], style: model.style, caret: caret)
            if let after = paragraph.part(editing + 1..<paragraph.segments.count) { text(after) }
        } else {
            text(paragraph)
        }
    }

    private func text(_ part: TextParagraph) -> some View {
        ParagraphText(editor: editor, paragraph: part, model: model, onLine: onLine) { caret = $0 }.id(part.id)
    }

    private func translation(_ language: String, color: Color) -> some View {
        Text(TextParagraph(segments: paragraph.segments, showsSpeaker: false) { $0.translations?[language] ?? $0.text }.text)
            .txStyle(model.style)
            .foregroundStyle(color)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ParagraphText: View {
    let editor: DocumentEditor
    let paragraph: TextParagraph
    let model: ParagraphRow.Model
    let onLine: (LineTarget, CGFloat) -> Void
    let onEdit: (Int) -> Void
    @State private var playback = ParagraphPlayback()
    @State private var lines = TextLines()
    @State private var position = Position()
    @State private var lineTop: CGFloat?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Not observed: it changes with every scroll.
    private final class Position { var top: CGFloat = 0 }

    var body: some View {
        SegmentTextView(
            text: paragraph.text, style: model.style, isEditing: false, highlights: highlights, activeWord: playback.word,
            reduceMotion: reduceMotion, accessibilityLabel: model.speakerName ?? TXL.t("menu.transcription", "Transcripción"),
            onClickCharacter: { index in
                let place = paragraph.place(ofCharacter: index)
                let word = EditorOperations.wordRanges(in: place.segment.text).firstIndex { range in
                    let found = NSRange(range, in: place.segment.text)
                    return found.location <= place.character && place.character <= NSMaxRange(found)
                }
                editor.clicked(segment: place.segment.id, wordIndex: word)
            },
            lines: lines,
            onDoubleClick: { index in
                let place = paragraph.place(ofCharacter: index)
                onEdit(place.character)
                editor.beginEditing(place.segment.id)
            })
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .top) {
                // What the scroll looks for: it only finds views that take their place in the layout.
                if let lineTop {
                    VStack(spacing: 0) {
                        Color.clear.frame(height: lineTop)
                        Color.clear.frame(height: model.style.lineHeight).id(LineTarget.anchorId)
                        Spacer(minLength: 0)
                    }
                    .allowsHitTesting(false)
                }
            }
            .background(GeometryReader { geometry in
                let top = geometry.frame(in: .named("docScroll")).minY
                Color.clear.onAppear { position.top = top }.txOnChange(of: top) { position.top = $0 }
            })
            .onAppear {
                playback.follow(editor, paragraph)
                DispatchQueue.main.async(execute: find)
            }
            .txOnChange(of: paragraph) { playback.follow(editor, $0) }
            .txOnChange(of: model.target) { _ in find() }
    }

    private func find() {
        guard let target = model.target, let index = paragraph.position(of: target.segment),
              let top = lines.top(ofCharacter: paragraph.start(at: index)) else { lineTop = nil; return }
        lineTop = top
        DispatchQueue.main.async { onLine(target, position.top + top) }
    }

    private var highlights: SegmentTextView.Highlights {
        var highlights = SegmentTextView.Highlights()
        highlights.selected = model.selected.compactMap { index in
            paragraph.position(of: model.paragraph.segments[index].id).map { position in
                paragraph.range(NSRange(location: 0, length: paragraph.segments[position].text.utf16.count), at: position)
            }
        }
        highlights.underlined = model.underlined.flatMap(paragraph.position).map { position in
            paragraph.range(NSRange(location: 0, length: paragraph.segments[position].text.utf16.count), at: position)
        }
        for (position, segment) in paragraph.segments.enumerated() {
            let matches = model.matches[segment.id] ?? []
            highlights.matches += matches.map { paragraph.range(NSRange($0.range, in: segment.text), at: position) }
            if let current = model.currentMatch, current.segmentId == segment.id {
                highlights.currentMatch = paragraph.range(NSRange(current.range, in: segment.text), at: position)
            }
            guard model.marksDoubtful else { continue }
            let doubtful = DoubtfulWords.indices(in: segment)
            guard !doubtful.isEmpty else { continue }
            let words = EditorOperations.wordRanges(in: segment.text)
            highlights.doubtful += doubtful.filter { $0 < words.count }.map { paragraph.range(NSRange(words[$0], in: segment.text), at: position) }
        }
        return highlights
    }
}

/// The word that sounds, counted from the start of the paragraph.
@MainActor
private final class ParagraphPlayback {
    let word = ActiveWord()
    private var observation: AnyCancellable?

    func follow(_ editor: DocumentEditor, _ paragraph: TextParagraph) {
        let positions = Dictionary(paragraph.segments.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        observation = editor.playing.$id.combineLatest(editor.activeWord.$index).sink { [weak self] segment, index in
            let found = segment.flatMap { positions[$0] }.flatMap { position in index.map { paragraph.firstWord(at: position) + $0 } }
            if self?.word.index != found { self?.word.index = found }
        }
    }
}

/// The box of the segment that is edited.
private struct SegmentEditBox: View {
    let editor: DocumentEditor
    let segment: TranscriptionSegment
    let style: TX.TextStyle
    let caret: Int?

    var body: some View {
        SegmentTextView(
            text: segment.text, style: style, isEditing: true,
            onCommit: { editor.commitEditing(segment.id, text: $0) },
            onCommitNext: { editor.commitAndEditNext(segment.id, text: $0) },
            onSplit: { editor.splitEditing(segment.id, text: $0, at: $1) },
            onMoveEdge: { editor.commitAndMove(segment.id, text: $0, delta: $1) },
            initialCaret: caret)
            .id(segment.id)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, TX.Space.s8)
            .padding(.horizontal, TX.Space.s16)
            .background(EditingOutline())
    }
}

/// The only orange outline of the text: what is being written.
struct EditingOutline: View {
    var body: some View {
        RoundedRectangle(cornerRadius: TX.Radius.row, style: .continuous)
            .fill(TX.Colors.bgSurface)
            .overlay(RoundedRectangle(cornerRadius: TX.Radius.row, style: .continuous).strokeBorder(TX.Colors.accentFill, lineWidth: 2))
    }
}

/// «Formato»: times, paragraphs and size of the text.
struct FormatMenu: View {
    @ObservedObject var editor: DocumentEditor
    var isIcon = false
    @AppStorage(DocumentFormat.timesKey) private var showsTimes = true
    @AppStorage(DocumentFormat.splitKey) private var isSplit = false
    @AppStorage(DoubtfulWords.enabledKey) private var marksDoubtful = true
    @AppStorage("transcriptSize") private var size = TX.TranscriptSize.normal.rawValue

    var body: some View {
        Menu {
            if let style = editor.document.transcriptStyle {
                Picker(TXL.t("settings.style", "Estilo del texto"), selection: Binding(get: { style }, set: { editor.showStyle($0) })) {
                    Text(TXL.t("format.clean", "Limpio, sin «eh» ni «mmm»")).tag(TranscriptStyle.clean)
                    Text(TXL.t("format.literal", "Literal, palabra por palabra")).tag(TranscriptStyle.literal)
                }
                .pickerStyle(.inline)
                .disabled(editor.alternateUnavailableReason != nil || editor.isTranscribingAlternate || editor.isEditing)
                if let reason = editor.alternateUnavailableReason { Text(reason) }
                Divider()
            }
            Toggle(TXL.t("format.times", "Marcas de tiempo"), isOn: $showsTimes)
            Toggle(TXL.t("format.split", "Separar en párrafos"), isOn: $isSplit)
                .disabled(showsTimes)
            Toggle(TXL.t("settings.text.doubtful", "Subrayar las palabras dudosas"), isOn: $marksDoubtful)
            Divider()
            Picker(TXL.t("format.size", "Tamaño del texto"), selection: $size) {
                ForEach(TX.TranscriptSize.allCases) { Text($0.title).tag($0.rawValue) }
            }
            .pickerStyle(.inline)
        } label: {
            if isIcon {
                Image(systemName: "textformat.size").accessibilityLabel(TXL.t("format.menu", "Formato"))
            } else {
                Label(TXL.t("format.menu", "Formato"), systemImage: "textformat.size").labelStyle(.titleAndIcon)
            }
        }
        .fixedSize()
        .help(TXL.t("format.help", "Texto limpio o literal, marcas de tiempo, párrafos y tamaño"))
    }
}
