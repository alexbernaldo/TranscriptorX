import Foundation

/// Says whose voice each one may be. It would rather say nothing than a wrong name.
enum VoiceMatcher {
    /// Two recordings of a person have been at least 0.70 alike, and two persons at most 0.63: `docs/models-eval-results.md`.
    static let threshold: Float = 0.67
    /// How much more it has to sound like that person than like any other one.
    static let margin: Float = 0.1

    /// A name by number of speaker. A person is only proposed once, to the voice that is most like it, and not at all when it is
    /// one of the `present`, who already have their speaker.
    static func names(of voices: [Int: HeardVoice], among known: [VoicePrint], present: Set<String> = []) -> [Int: String] {
        let people = Dictionary(grouping: known) { KnownVoices.key(of: $0.name) }
        var candidates: [(speaker: Int, person: String, name: String, score: Float)] = []
        for (speaker, voice) in voices {
            let scores = people.compactMap { person, prints -> (person: String, name: String, score: Float)? in
                guard let score = prints.map({ HeardVoice.likeness($0.vector, voice.vector) }).max(), let name = prints.last?.name else { return nil }
                return (person, name, score)
            }.sorted { $0.score > $1.score }
            guard let best = scores.first, best.score >= threshold,
                  scores.count < 2 || best.score - scores[1].score >= margin else { continue }
            candidates.append((speaker, best.person, best.name, best.score))
        }
        var names: [Int: String] = [:]
        var taken = present
        for candidate in candidates.sorted(by: { $0.score > $1.score }) where taken.insert(candidate.person).inserted {
            names[candidate.speaker] = candidate.name
        }
        return names
    }
}
