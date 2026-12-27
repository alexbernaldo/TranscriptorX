import Foundation

/// How the voice of a person that the user has named sounds in one document.
struct VoicePrint: Equatable {
    /// Of length 1, so the product of two says how alike they are.
    typealias Vector = [Float]

    let document: UUID
    let speaker: Int
    let name: String
    /// How much voice it comes from.
    let seconds: TimeInterval
    let vector: Vector
}

/// The voice of one speaker of a recording.
struct HeardVoice: Equatable {
    /// Two pieces of a person are above it, and almost no piece of another one is.
    static let samePerson: Float = 0.45
    /// With less in common, the text gives this speaker the words of someone else too.
    private static let minimumShare = 0.85

    let seconds: TimeInterval
    let vector: VoicePrint.Vector

    /// The mean of the pieces, each one with the weight of its length. Nil when they are not of one person.
    init?(pieces: [(seconds: TimeInterval, vector: [Float])]) {
        let pieces = pieces.compactMap { piece in Self.unit(piece.vector).map { (seconds: piece.seconds, vector: $0) } }
        guard let center = Self.mainVoice(of: pieces) else { return nil }
        let own = pieces.filter { Self.likeness($0.vector, center) >= Self.samePerson }
        let total = pieces.reduce(0) { $0 + $1.seconds }
        seconds = own.reduce(0) { $0 + $1.seconds }
        guard seconds >= total * Self.minimumShare, let vector = Self.mean(of: own) else { return nil }
        self.vector = vector
    }

    /// The voice of most of the pieces, although there are some of other people.
    static func mainVoice(of pieces: [(seconds: TimeInterval, vector: [Float])]) -> VoicePrint.Vector? {
        // The piece that is most like the other ones says whose voice it is.
        let likeOthers = pieces.map { one in pieces.reduce(Float(0)) { $0 + Float($1.seconds) * likeness(one.vector, $1.vector) } }
        guard let most = likeOthers.max(), let main = likeOthers.firstIndex(of: most) else { return nil }
        return mean(of: pieces.filter { likeness($0.vector, pieces[main].vector) >= samePerson })
    }

    /// 1 for the same voice; around 0 for two that have nothing in common.
    static func likeness(_ one: VoicePrint.Vector, _ other: VoicePrint.Vector) -> Float {
        guard one.count == other.count else { return 0 }
        return zip(one, other).reduce(0) { $0 + $1.0 * $1.1 }
    }

    private static func mean(of pieces: [(seconds: TimeInterval, vector: [Float])]) -> VoicePrint.Vector? {
        guard var sum = pieces.first.map({ [Float](repeating: 0, count: $0.vector.count) }) else { return nil }
        for piece in pieces {
            for index in sum.indices { sum[index] += piece.vector[index] * Float(piece.seconds) }
        }
        return unit(sum)
    }

    static func unit(_ vector: [Float]) -> VoicePrint.Vector? {
        let length = vector.reduce(0) { $0 + $1 * $1 }.squareRoot()
        return length > 0 ? vector.map { $0 / length } : nil
    }
}

/// Where to listen to a speaker: the longest pieces in which nobody else talks.
enum VoiceSpans {
    /// With less voice nothing is said nor learnt: there have to be two pieces to know that they are of one person.
    static let minimum: TimeInterval = 10
    /// More voice does not make it better.
    static let enough: TimeInterval = 60
    private static let longestPiece: TimeInterval = 6
    private static let shortestPiece: TimeInterval = 2
    /// Two sentences with a shorter pause are heard as one.
    private static let pause: TimeInterval = 0.5

    /// Empty when there is not enough voice.
    static func pieces(of speaker: Int, in segments: [TranscriptionSegment]) -> [Range<TimeInterval>] {
        let spoken = segments.filter { !$0.isDeleted && $0.endTime > $0.startTime }.sorted { $0.startTime < $1.startTime }
        let others = spoken.filter { $0.speaker != speaker }.map { $0.startTime..<$0.endTime }
        var turns: [Range<TimeInterval>] = []
        for segment in spoken where segment.speaker == speaker {
            if let last = turns.last, segment.startTime - last.upperBound < pause {
                turns[turns.count - 1] = last.lowerBound..<max(last.upperBound, segment.endTime)
            } else {
                turns.append(segment.startTime..<segment.endTime)
            }
        }
        let pieces = turns.flatMap { alone($0, among: others) }.flatMap(cut)
        var chosen: [Range<TimeInterval>] = []
        var total: TimeInterval = 0
        for piece in pieces.sorted(by: { length($0) > length($1) }) where total < enough {
            chosen.append(piece)
            total += length(piece)
        }
        return total < minimum ? [] : chosen.sorted { $0.lowerBound < $1.lowerBound }
    }

    static func length(_ range: Range<TimeInterval>) -> TimeInterval { range.upperBound - range.lowerBound }

    /// What is left of a turn without the moments in which another person talks at once.
    private static func alone(_ turn: Range<TimeInterval>, among others: [Range<TimeInterval>]) -> [Range<TimeInterval>] {
        var free: [Range<TimeInterval>] = []
        var start = turn.lowerBound
        for other in others where other.overlaps(turn) {
            if other.lowerBound > start { free.append(start..<other.lowerBound) }
            start = max(start, other.upperBound)
        }
        if start < turn.upperBound { free.append(start..<turn.upperBound) }
        return free
    }

    private static func cut(_ range: Range<TimeInterval>) -> [Range<TimeInterval>] {
        stride(from: range.lowerBound, to: range.upperBound, by: longestPiece)
            .map { $0..<min($0 + longestPiece, range.upperBound) }
            .filter { length($0) >= shortestPiece }
    }
}
