import Foundation
import NaturalLanguage

/// The notes that the AI takes of a document. Each one says when it was said.
struct MeetingNotes: Codable, Equatable {
    struct Item: Codable, Equatable, Identifiable {
        var id = UUID()
        var text: String
        /// Who has to do it or said it.
        var person: String?
        let time: TimeInterval
    }

    struct Section: Codable, Equatable {
        let title: String
        var items: [Item]
    }

    let template: String
    var summary: String?
    var sections: [Section]

    var isEmpty: Bool { sections.allSatisfy(\.items.isEmpty) }

    /// Whether what is in a section has to be done by someone.
    func isTasks(_ section: Section) -> Bool { template == "meeting" && sections.count > 1 && sections[1].title == section.title }
}

extension Transcription {
    /// What was known of the meeting when it was recorded.
    mutating func add(_ details: RecordingDetails) {
        guests = details.guests.nonEmpty
        marks = details.marks.nonEmpty
        favor(details.marks)
        // In a meeting of two, the other one is who was invited.
        guard details.guests.count == 1, let guest = details.guests.first else { return }
        let me = TXL.inEveryLanguage("speakers.me", "Yo")
        let speakers = Set((segments ?? []).filter { !$0.isDeleted }.compactMap(\.speaker))
        let others = speakers.filter { !me.contains(speakerNames?["\($0)"] ?? "") }
        guard speakers.count == 2, others.count == 1, let other = others.first else { return }
        speakerNames = (speakerNames ?? [:]).merging(["\(other)": guest]) { $1 }
    }

    /// It has the text that was written while it recorded, and its audio is here to hear it again.
    var canImprove: Bool { pendingSettings != nil && sourceURL != nil && !text.isEmpty }

    /// The text that was written while it recorded, with who speaks.
    @MainActor mutating func write(_ live: LiveText, energy: EnergyProfile?) {
        segments = live.segments
        text = live.segments.map(\.text).joined(separator: " ")
        modelId = live.modelId
        engine = ModelCatalog.descriptor(id: live.modelId)?.engine.rawValue
        let known = pendingSettings?.language ?? "auto"
        language = known == "auto" ? NLLanguageRecognizer.dominantLanguage(for: text)?.rawValue ?? known : known
        speakerNames = live.names?.isEmpty == false ? live.names : nil
        if live.names == nil, let energy, let me = MeetingSpeakerLabeler.meSpeaker(segments: live.segments, frames: energy.frames, frameSeconds: energy.frameSeconds) {
            speakerNames = ["\(me)": TXL.t("speakers.me", "Yo")]
        }
        if let details = pendingSettings?.recording { add(details) }
        let spoken = SpokenNames.names(in: self)
        guard !spoken.isEmpty else { return }
        spokenNames = spoken
        speakerNames = (speakerNames ?? [:]).merging(spoken.mapValues(\.name)) { own, _ in own }
    }

    /// What was being said in each moment is a favourite.
    mutating func favor(_ moments: [TimeInterval]) {
        for moment in moments { if let index = segmentIndex(at: moment) { segments?[index].isFavorite = true } }
    }

    /// The segment of a moment, or the last one before it.
    func segmentIndex(at moment: TimeInterval) -> Int? {
        segments?.lastIndex { $0.startTime <= moment && !$0.isDeleted } ?? segments?.firstIndex { !$0.isDeleted }
    }

    /// Writes the new name of a speaker in the summary and the notes, which had the one of before.
    mutating func renamePerson(_ old: String, to new: String) {
        guard old != new, !old.isEmpty, !new.isEmpty else { return }
        // «Hablante 1» is not «Hablante 12», and «Ana» is not «Anabel».
        guard let regex = try? NSRegularExpression(pattern: #"(?<![\p{L}\d])"# + NSRegularExpression.escapedPattern(for: old) + #"(?![\p{L}\d])"#) else { return }
        let template = NSRegularExpression.escapedTemplate(for: new)
        func renamed(_ text: String) -> String {
            regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: template)
        }
        aiSummary = aiSummary.map(renamed)
        guard var notes = meetingNotes else { return }
        notes.summary = notes.summary.map(renamed)
        for section in notes.sections.indices {
            for item in notes.sections[section].items.indices {
                if notes.sections[section].items[item].person == old { notes.sections[section].items[item].person = new }
                notes.sections[section].items[item].text = renamed(notes.sections[section].items[item].text)
            }
        }
        meetingNotes = notes
    }
}

/// What to look for in a kind of recording.
struct NotesTemplate: Codable, Hashable, Identifiable {
    var id = UUID().uuidString
    var name: String
    var sections: [String]

    static var builtIn: [NotesTemplate] {
        [
            NotesTemplate(id: "meeting", name: TXL.t("notes.template.meeting", "Reunión"), sections: [
                TXL.t("notes.section.decisions", "Decisiones"), TXL.t("notes.section.tasks", "Tareas"), TXL.t("notes.section.open", "Pendiente de decidir")]),
            NotesTemplate(id: "class", name: TXL.t("notes.template.class", "Clase"), sections: [
                TXL.t("notes.section.ideas", "Ideas principales"), TXL.t("notes.section.definitions", "Definiciones"), TXL.t("notes.section.homework", "Entregas y fechas")]),
            NotesTemplate(id: "interview", name: TXL.t("notes.template.interview", "Entrevista"), sections: [
                TXL.t("notes.section.topics", "Temas"), TXL.t("notes.section.answers", "Respuestas clave")]),
        ]
    }

    /// What goes in each section, for the AI. The ones of a template of the user say it with their names.
    var meanings: [String?] {
        switch id {
        case "meeting": return [
            "what the group agreed in the end", "what a person will do, with the name of who does it", "what nobody has settled yet",
        ]
        case "class": return [
            "the most important things that the class explains", "a term and what it means", "what has to be handed in, exams and dates",
        ]
        case "interview": return ["the subjects that are talked about, each in a few words", "the most important things that the interviewed person says"]
        default: return sections.map { _ in nil }
        }
    }

    private static let key = "notes.templates"
    private static let lastKey = "notes.template.last"

    static var own: [NotesTemplate] {
        get { UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode([NotesTemplate].self, from: $0) } ?? [] }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: key) }
    }

    /// Only the ones that say what to look for.
    static var all: [NotesTemplate] { builtIn + own.filter { !$0.name.isEmpty && !$0.sections.isEmpty } }

    /// The last one that was used.
    static var preferred: NotesTemplate {
        get { all.first { $0.id == UserDefaults.standard.string(forKey: lastKey) } ?? builtIn[0] }
        set { UserDefaults.standard.set(newValue.id, forKey: lastKey) }
    }
}
