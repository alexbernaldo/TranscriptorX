import Foundation

/// A piece of a document, some lines long, with the moment in which it starts.
struct Passage: Equatable {
    let document: UUID
    let time: TimeInterval
    let text: String
    /// What it means; nil without the model.
    var vector: [Float]?

    private static let length = 700

    /// The whole text in pieces that end where a sentence of the document does.
    static func all(of document: Transcription) -> [Passage] {
        let lines = NotesWriter.lines(of: document)
        guard !lines.isEmpty else {
            return AISummaryService.parts(of: document.text, limit: length).map { Passage(document: document.id, time: 0, text: $0) }
        }
        var passages: [Passage] = [], text = "", time: TimeInterval = 0, speaker: String?
        func close() {
            if !text.isEmpty { passages.append(Passage(document: document.id, time: time, text: text)) }
            (text, speaker) = ("", nil)
        }
        for line in lines {
            if text.count + line.text.count > length { close() }
            if text.isEmpty { time = line.time }
            if let name = line.speaker, name != speaker { text += (text.isEmpty ? "" : "\n") + name + ": " } else if !text.isEmpty { text += " " }
            speaker = line.speaker
            text += line.text
        }
        close()
        return passages
    }
}

/// Which passages answer a question.
enum PassageRanking {
    /// It only leaves out what is far: texts of other subjects reach 0.75, and the right ones start at 0.72.
    static let minimumLikeness: Float = 0.65

    /// Both lists count the same: the one of the meaning and the one of the words.
    static func best(_ count: Int, for question: String, vector: [Float]?, in passages: [Passage], titles: [UUID: String] = [:]) -> [Passage] {
        var points: [Int: Double] = [:]
        for list in [byMeaning(vector, passages), byWords(question, passages, titles)] {
            for (position, index) in list.prefix(30).enumerated() { points[index, default: 0] += 1 / Double(20 + position) }
        }
        let sorted = points.sorted { one, other in one.value == other.value ? one.key < other.key : one.value > other.value }
        return sorted.prefix(count).map { passages[$0.key] }
    }

    private static func byMeaning(_ vector: [Float]?, _ passages: [Passage]) -> [Int] {
        guard let vector else { return [] }
        var scores: [(index: Int, score: Float)] = []
        for (index, passage) in passages.enumerated() {
            guard let other = passage.vector else { continue }
            let score = HeardVoice.likeness(vector, other)
            if score >= minimumLikeness { scores.append((index, score)) }
        }
        return scores.sorted { $0.score > $1.score }.map(\.index)
    }

    /// A word that few passages have says more than one that is in all of them.
    private static func byWords(_ question: String, _ passages: [Passage], _ titles: [UUID: String]) -> [Int] {
        let wanted = NoteEvidence.keys(of: question)
        guard !wanted.isEmpty else { return [] }
        let named = titles.mapValues { NoteEvidence.keys(of: $0).intersection(wanted) }
        let found = passages.map { NoteEvidence.keys(of: $0.text).intersection(wanted).union(named[$0.document] ?? []) }
        var times: [String: Int] = [:]
        for keys in found { for key in keys { times[key, default: 0] += 1 } }
        let total = Double(passages.count)
        var scores: [(index: Int, score: Double)] = []
        for (index, keys) in found.enumerated() where !keys.isEmpty {
            let score = keys.reduce(0.0) { sum, key in sum + log(1 + total / Double(times[key] ?? 1)) }
            scores.append((index, score))
        }
        return scores.sorted { ($0.score, $1.index) > ($1.score, $0.index) }.map(\.index)
    }
}
