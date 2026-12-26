import Foundation

/// The version of a document that is not shown: the literal text of a clean one, or the other way round.
struct TranscriptVersion: Codable, Equatable {
    var style: TranscriptStyle
    var segments: [TranscriptionSegment]

    /// Gives every segment the speaker it shares most time with, to avoid detecting speakers again.
    static func copySpeakers(from source: [TranscriptionSegment], to target: [TranscriptionSegment]) -> [TranscriptionSegment] {
        let spoken = source.filter { $0.speaker != nil && !$0.isDeleted }
        guard !spoken.isEmpty else { return target }
        return target.map { segment in
            func shared(_ other: TranscriptionSegment) -> TimeInterval {
                min(segment.endTime, other.endTime) - max(segment.startTime, other.startTime)
            }
            var segment = segment
            let near = spoken.filter { shared($0) > 0 }
            let shares = Dictionary(grouping: near) { $0.speaker }.mapValues { $0.reduce(0) { $0 + shared($1) } }
            // Without shared time, the closest one.
            segment.speaker = shares.max { $0.value < $1.value }?.key ?? spoken.max { shared($0) < shared($1) }?.speaker
            return segment
        }
    }
}

extension Transcription {
    /// Shows the other version and keeps this one, with its edits.
    mutating func swapVersions() {
        guard let alternate, let style = transcriptStyle, let segments else { return }
        self.alternate = TranscriptVersion(style: style, segments: segments)
        transcriptStyle = alternate.style
        self.segments = alternate.segments
        text = alternate.segments.filter { !$0.isDeleted }.map(\.text).joined(separator: " ")
    }
}
