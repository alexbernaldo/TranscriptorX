import Foundation

/// The notes of a document as Markdown, to copy them or keep them in another app.
enum NotesMarkdown {
    static func text(of document: Transcription, withTranscript: Bool = false) -> String {
        var parts: [String] = []
        if let notes = document.meetingNotes, !notes.isEmpty {
            if let summary = notes.summary { parts.append(summary) }
            for section in notes.sections where !section.items.isEmpty {
                parts.append("## \(section.title)\n\n" + section.items.map { item in
                    "- \(item.person.map { "**\($0)**: " } ?? "")\(item.text) (\(time(item.time, in: document)))"
                }.joined(separator: "\n"))
            }
        } else if let summary = document.aiSummary?.nonEmpty {
            parts.append("## \(TXL.t("ai.summary", "Resumen"))\n\n\(summary)")
        }
        if let own = document.ownNotes?.nonEmpty { parts.append("## \(TXL.t("notes.own", "Tus notas"))\n\n\(own)") }
        if withTranscript {
            parts.append("## \(TXL.t("menu.transcription", "Transcripción"))\n\n" + transcript(of: document))
        }
        return parts.joined(separator: "\n\n") + "\n"
    }

    private static func transcript(of document: Transcription) -> String {
        let lines = NotesWriter.lines(of: document)
        guard !lines.isEmpty else { return document.text }
        var text = "", speaker: String?
        for line in lines {
            if let name = line.speaker, name != speaker {
                text += (text.isEmpty ? "" : "\n\n") + "**\(name)** (\(time(line.time, in: document)))\n\n"
            } else if !text.isEmpty {
                text += " "
            }
            speaker = line.speaker
            text += line.text
        }
        return text
    }

    private static func time(_ time: TimeInterval, in document: Transcription) -> String {
        TXFormat.timestamp(time, documentDuration: document.duration)
    }
}
