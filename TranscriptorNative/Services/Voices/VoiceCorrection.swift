import Foundation

/// Finds more pieces that are of the person that the user has just put in one of them.
enum VoiceCorrection {
    /// How much more a piece has to sound like that person than like the one it has now.
    static let margin: Float = 0.15
    /// Two voices that are more alike cannot be told apart.
    static let maximumLikeness: Float = 0.6
    /// Less does not say whose voice it is.
    private static let shortestPiece: TimeInterval = 1.5
    private static let longestPiece: TimeInterval = 6
    private static let referencePieces = 8
    private static let maximumPieces = 300

    /// The pieces of `old` that sound like `speaker`, who already has the `corrected` ones.
    static func similar(
        to speaker: Int, among old: Int, corrected: Set<UUID>, in segments: [TranscriptionSegment], audio: URL
    ) async throws -> Set<UUID> {
        guard SpeakerDiarizationService.areModelsDownloaded, AudioLoader.canDecode(audio) else { return [] }
        let long = segments.filter { !$0.isDeleted && $0.endTime - $0.startTime >= shortestPiece }
            .sorted { $0.endTime - $0.startTime > $1.endTime - $1.startTime }
        let own = long.filter { $0.speaker == speaker }
        // What the user has just said is the best example.
        let references = (own.filter { corrected.contains($0.id) } + own.filter { !corrected.contains($0.id) }).prefix(referencePieces)
        let others = long.filter { $0.speaker == old }.prefix(maximumPieces)
        guard !references.isEmpty, !others.isEmpty else { return [] }
        let pieces = (references + others).map { segment in
            (id: segment.id, range: segment.startTime..<min(segment.endTime, segment.startTime + longestPiece))
        }
        let heard = try await VoiceListener.vectors(of: pieces, audio: audio)
        let ids = Set(references.map(\.id))
        return similar(to: heard.filter { ids.contains($0.id) }, among: heard.filter { !ids.contains($0.id) })
    }

    static func similar(to voice: [VoiceListener.Piece<UUID>], among others: [VoiceListener.Piece<UUID>]) -> Set<UUID> {
        let sounds = { (pieces: [VoiceListener.Piece<UUID>]) in HeardVoice.mainVoice(of: pieces.map { (seconds: $0.seconds, vector: $0.vector) }) }
        guard let new = sounds(voice), let old = sounds(others), HeardVoice.likeness(new, old) < maximumLikeness else { return [] }
        return Set(others.filter { piece in
            let likeness = HeardVoice.likeness(piece.vector, new)
            return likeness >= HeardVoice.samePerson && likeness - HeardVoice.likeness(piece.vector, old) >= margin
        }.map(\.id))
    }
}
