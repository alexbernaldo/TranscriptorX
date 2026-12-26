import Foundation

/// The notes that the AI takes of a document. Each one says when it was said.
struct MeetingNotes: Codable, Equatable {
    struct Item: Codable, Equatable, Identifiable {
        var id = UUID()
        let text: String
        /// Who has to do it or said it.
        let person: String?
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
