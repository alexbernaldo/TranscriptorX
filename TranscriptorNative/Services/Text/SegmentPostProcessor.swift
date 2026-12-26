import Foundation

public struct SegmentPostProcessor: Sendable {
    public var ignored: [String]
    public var replacements: [GlobalReplaceItem]
    public var caseSensitive: Bool
    public var wholeWords: Bool
    public var removeLeadingDash: Bool
    /// Whisper repeats a phrase when it gets stuck; literal text keeps what was said.
    var collapsesRepetitions = true
    var dropsTwins = true
    /// Whisper describes the sounds: «[Music]», «(footsteps)». The ones that the user wants to keep are in `keptSounds`.
    var dropsSounds = false
    var keptSounds: Set<String> = []

    public init(
        ignored: [String] = [],
        replacements: [GlobalReplaceItem] = [],
        caseSensitive: Bool = false,
        wholeWords: Bool = true,
        removeLeadingDash: Bool = true
    ) {
        self.ignored = ignored
        self.replacements = replacements
        self.caseSensitive = caseSensitive
        self.wholeWords = wholeWords
        self.removeLeadingDash = removeLeadingDash
    }

    /// The list of invented phrases exists for Whisper; the other engines only drop what the user added.
    static func current(engine: ModelEngineKind = .whisper, style: TranscriptStyle = .clean) -> SegmentPostProcessor? {
        guard TextCleanupPreferences.enabled else { return nil }
        let isWhisper = engine == .whisper
        let isLiteral = !isWhisper && style == .literal
        var processor = SegmentPostProcessor(
            ignored: isWhisper ? TextCleanupPreferences.effectiveIgnored : isLiteral ? [] : TextCleanupPreferences.userIgnored,
            replacements: TextCleanupPreferences.replacements,
            caseSensitive: TextCleanupPreferences.caseSensitive,
            wholeWords: TextCleanupPreferences.wholeWords,
            removeLeadingDash: TextCleanupPreferences.removeLeadingDash && !isLiteral
        )
        processor.collapsesRepetitions = !isLiteral
        processor.dropsTwins = isWhisper
        processor.dropsSounds = isWhisper
        processor.keptSounds = Set(TextCleanupPreferences.rejectedDefaults.map(Self.key))
        return processor
    }

    public func applyReplacements(to text: String) -> String {
        var result = text
        for item in replacements where !item.original.isEmpty {
            let escapedPattern = NSRegularExpression.escapedPattern(for: item.original)
            let pattern = wholeWords ? "\\b\(escapedPattern)\\b" : escapedPattern
            var options: NSRegularExpression.Options = []
            if !caseSensitive {
                options.insert(.caseInsensitive)
            }
            guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else {
                continue
            }
            let escapedTemplate = NSRegularExpression.escapedTemplate(for: item.replacement)
            let range = NSRange(result.startIndex..<result.endIndex, in: result)
            result = regex.stringByReplacingMatches(in: result, options: [], range: range, withTemplate: escapedTemplate)
        }
        return result
    }

    /// The same phrase with other marks is the same: «Thanks for watching» and «Thanks for watching!». Between brackets it is another one.
    static func key(_ text: String) -> String {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let first = text.first, !"([*\u{266A}".contains(first) else { return text }
        let words = text.split { !$0.isLetter && !$0.isNumber && $0 != "'" }
        return words.isEmpty ? text : words.joined(separator: " ")
    }

    /// A segment that is only the name of a sound, or the credit of a television: «(C) TV 2020».
    static func isSound(_ text: String) -> Bool {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.wholeMatch(of: /(?:©|[(\[]\s?[cC]\s?[)\]])\s.{1,40}\s(?:19|20)\d\d\.?/) != nil { return true }
        guard let inside = text.wholeMatch(of: /\[([^\[\]]+)\]|\(([^()]+)\)|\*([^*]+)\*|[\u{266A}\u{266B}\s]+/)?.output else { return false }
        let words = (inside.1 ?? inside.2 ?? inside.3 ?? "").split(whereSeparator: \.isWhitespace)
        return words.count <= 5 && !words.contains { $0.contains(where: \.isNumber) }
    }

    func process(_ segments: [TranscriptionSegment]) -> [TranscriptionSegment] {
        // Pass 1: Leading dash, replacements, trimming, and word timestamp validation
        var transformed: [TranscriptionSegment] = []
        for seg in segments {
            var currentText = seg.text
            var removedDash = false
            if removeLeadingDash && currentText.hasPrefix("- ") {
                currentText = String(currentText.dropFirst(2))
                removedDash = true
            }

            currentText = applyReplacements(to: currentText)
            currentText = currentText.trimmingCharacters(in: .whitespacesAndNewlines)

            var updatedWords = seg.words
            let textChanged = (currentText != seg.text)
            if textChanged, let words = updatedWords {
                if !EditorOperations.wordsMatch(words, text: currentText) {
                    if removedDash, let first = words.first,
                       first.text.trimmingCharacters(in: .whitespacesAndNewlines) == "-" {
                        let remainingWords = Array(words.dropFirst())
                        if EditorOperations.wordsMatch(remainingWords, text: currentText) {
                            updatedWords = remainingWords
                        } else {
                            updatedWords = nil
                        }
                    } else {
                        updatedWords = nil
                    }
                }
            }

            var updated = seg
            updated.text = currentText
            updated.words = updatedWords
            transformed.append(updated)
        }

        // Pass 2: Filter empty, ignored hallucinations, collapse runs >= 3, and filter duplicates with same duration
        let ignoredSet = Set(ignored.map(Self.key))

        var nonIgnored: [TranscriptionSegment] = []
        for seg in transformed {
            let norm = Self.key(seg.text)
            guard !norm.isEmpty else { continue }
            if ignoredSet.contains(norm) { continue }
            if dropsSounds, Self.isSound(seg.text), !keptSounds.contains(norm) { continue }
            nonIgnored.append(seg)
        }

        // Collapse runs of >= 3 consecutive segments with identical normalized text
        var collapsed: [TranscriptionSegment] = []
        var i = 0
        while i < nonIgnored.count {
            let currentNorm = nonIgnored[i].text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            var runEnd = i + 1
            while runEnd < nonIgnored.count {
                let nextNorm = nonIgnored[runEnd].text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if nextNorm == currentNorm {
                    runEnd += 1
                } else {
                    break
                }
            }
            let count = runEnd - i
            if collapsesRepetitions, count >= 3 {
                var first = nonIgnored[i]
                first.endTime = nonIgnored[runEnd - 1].endTime
                collapsed.append(first)
            } else {
                for j in i..<runEnd {
                    collapsed.append(nonIgnored[j])
                }
            }
            i = runEnd
        }

        // Filter consecutive duplicates with identical text AND abs(durA - durB) < 0.001
        var result: [TranscriptionSegment] = []
        for seg in collapsed {
            if dropsTwins, let prev = result.last {
                let sameText = (prev.text == seg.text)
                let durA = prev.endTime - prev.startTime
                let durB = seg.endTime - seg.startTime
                if sameText && abs(durA - durB) < 0.001 {
                    continue
                }
            }
            result.append(seg)
        }

        return result
    }

    func process(_ result: TranscriptionResult) -> TranscriptionResult {
        var copy = result
        if result.segments.isEmpty {
            copy.plainText = applyReplacements(to: result.plainText)
            return copy
        }
        let processed = process(result.segments)
        copy.segments = processed
        copy.plainText = processed.map(\.text).joined(separator: " ")
        return copy
    }
}
