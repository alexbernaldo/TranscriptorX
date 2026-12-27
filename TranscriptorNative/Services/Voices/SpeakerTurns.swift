import Foundation

/// From what the models hear to who speaks and when.
enum SpeakerTurns {
    /// One person at a time: in each frame, the one who is most likely.
    /// - Parameter people: with a number, only that many are left: the ones who speak the most
    static func turns(_ probabilities: [Float], speakers: Int, frameSeconds: TimeInterval, minimum: Float, people: Int? = nil) -> [SpeakerTurn] {
        let frames = probabilities.count / speakers
        var active = [Int](repeating: 0, count: speakers)
        for frame in 0..<frames { for speaker in 0..<speakers where probabilities[frame * speakers + speaker] >= minimum { active[speaker] += 1 } }
        let chosen = active.indices.filter { active[$0] > 0 }.sorted { active[$0] > active[$1] }.prefix(people ?? speakers)
        var turns: [SpeakerTurn] = []
        var current: Int?, start = 0
        for frame in 0...frames {
            let next = frame == frames ? nil : chosen.filter { probabilities[frame * speakers + $0] >= minimum }
                .max { probabilities[frame * speakers + $0] < probabilities[frame * speakers + $1] }
            guard next != current else { continue }
            if let current { turns.append(SpeakerTurn(start: Double(start) * frameSeconds, end: Double(frame) * frameSeconds, label: "S\(current + 1)")) }
            (current, start) = (next, frame)
        }
        return turns
    }

    /// Joins the voices that are most alike until there are `count`.
    /// - Returns: the label that each one takes
    static func join(_ voices: [String: [Float]], until count: Int?) -> [String: String] {
        guard let count, count > 0, voices.count > count else { return [:] }
        var groups = voices.sorted { $0.key < $1.key }.compactMap { label, vector in HeardVoice.unit(vector).map { (labels: [label], vector: $0) } }
        while groups.count > count {
            var best = (one: 0, other: 1, likeness: -Float.infinity)
            for one in groups.indices {
                for other in groups.indices where other > one {
                    let likeness = HeardVoice.likeness(groups[one].vector, groups[other].vector)
                    if likeness > best.likeness { best = (one, other, likeness) }
                }
            }
            let joined = groups.remove(at: best.other)
            let sum = zip(groups[best.one].vector, joined.vector).map(+)
            groups[best.one] = (groups[best.one].labels + joined.labels, HeardVoice.unit(sum) ?? joined.vector)
        }
        return Dictionary(uniqueKeysWithValues: groups.flatMap { group in group.labels.map { ($0, group.labels[0]) } })
    }
}
