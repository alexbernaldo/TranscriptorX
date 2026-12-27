import Foundation

/// The summary and the notes of a document as lines that every export format can write.
struct SummaryOutline: Equatable {
    struct Line: Equatable {
        enum Kind: Equatable { case title, heading, item(level: Int), text }
        let kind: Kind
        var person: String?
        let text: String
        /// When it was said, as it is written.
        var time: String?
    }

    var lines: [Line] = []
    var isEmpty: Bool { lines.isEmpty }

    init() {}

    init(of document: Transcription) {
        if let notes = document.meetingNotes, !notes.isEmpty {
            lines.append(Line(kind: .title, text: Self.title))
            if let summary = notes.summary { lines += Self.lines(of: summary) }
            for section in notes.sections where !section.items.isEmpty {
                lines.append(Line(kind: .heading, text: section.title))
                lines += section.items.map { item in
                    Line(kind: .item(level: 0), person: item.person, text: item.text, time: TXFormat.timestamp(item.time, documentDuration: document.duration))
                }
            }
        } else if let summary = document.aiSummary?.nonEmpty {
            lines.append(Line(kind: .title, text: Self.title))
            lines += Self.lines(of: summary)
        }
        if let own = document.ownNotes?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty {
            lines.append(Line(kind: .title, text: TXL.t("notes.own", "Tus notas")))
            lines += Self.lines(of: own)
        }
    }

    static var title: String { TXL.t("ai.summary", "Resumen") }
    static var transcript: String { TXL.t("menu.transcription", "Transcripción") }

    private static func lines(of markdown: String) -> [Line] {
        SummaryText.lines(of: markdown).map { line in
            let text = String(line.text.characters)
            switch line.kind {
            case .heading: return Line(kind: .heading, text: text)
            case .item(let level): return Line(kind: .item(level: level), text: text)
            case .text: return Line(kind: .text, text: text)
            }
        }
    }

    /// For a plain text file, with the transcript that follows.
    func text(before transcript: String) -> String {
        guard !isEmpty else { return transcript }
        var text = ""
        for (index, line) in lines.enumerated() {
            switch line.kind {
            case .title: text += (index == 0 ? "" : "\n") + line.text.localizedUppercase + "\n\n"
            case .heading: text += (index == 0 || lines[index - 1].kind == .title ? "" : "\n") + line.text + "\n"
            case .item(let level): text += String(repeating: "  ", count: level) + "- " + line.sentence + "\n"
            case .text: text += line.text + "\n"
            }
        }
        return text + "\n" + Self.transcript.localizedUppercase + "\n\n" + transcript
    }
}

extension SummaryOutline.Line {
    /// «Marta: avisar al cliente (12:04)»
    var sentence: String { (person.map { $0 + ": " } ?? "") + text + (time.map { " (\($0))" } ?? "") }
}
