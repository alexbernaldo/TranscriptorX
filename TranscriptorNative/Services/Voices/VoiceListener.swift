import FluidAudio
import Foundation

/// Hears how a voice sounds, with the same model that separates the speakers.
enum VoiceListener {
    /// Saved with each voice: another model would give other numbers.
    static let model = "wespeaker-community-1"

    /// The voices of some speakers of a recording. Whoever talks too little is left out.
    /// It downloads nothing: a recording with speakers has already needed the model.
    static func voices(of speakers: [Int], in segments: [TranscriptionSegment], audio: URL) async throws -> [Int: HeardVoice] {
        let pieces = speakers.flatMap { speaker in VoiceSpans.pieces(of: speaker, in: segments).map { (id: speaker, range: $0) } }
        guard !pieces.isEmpty, SpeakerDiarizationService.areModelsDownloaded, AudioLoader.canDecode(audio) else { return [:] }
        let heard = try await vectors(of: pieces, audio: audio)
        let bySpeaker = Dictionary(grouping: heard, by: \.id)
        return bySpeaker.compactMapValues { pieces in
            HeardVoice(pieces: pieces.map { (seconds: $0.seconds, vector: $0.vector) })
        }
    }

    struct Piece<ID> {
        let id: ID
        let seconds: TimeInterval
        let vector: VoicePrint.Vector
    }

    /// How each piece of a recording sounds. Only the pieces are read, one after another.
    static func vectors<ID>(of pieces: [(id: ID, range: Range<TimeInterval>)], audio: URL) async throws -> [Piece<ID>] {
        var samples: [Float] = []
        var spans: [Range<TimeInterval>] = []
        var heard: [ID] = []
        for (piece, sound) in zip(pieces, try AudioLoader.pieces(of: audio, at: pieces.map(\.range))) where !sound.isEmpty {
            let start = Double(samples.count) / Double(AudioLoader.speechSampleRate)
            samples += sound
            spans.append(start..<Double(samples.count) / Double(AudioLoader.speechSampleRate))
            heard.append(piece.id)
        }
        guard !spans.isEmpty else { return [] }
        let manager = OfflineDiarizerManager(config: SpeakerDiarizationService.configuration)
        manager.initialize(models: try await SpeakerDiarizationService.loadModels { _ in })
        let vectors = try await manager.embedSpans(audioSource: ArrayAudioSampleSource(samples: samples), spans: spans)
        return zip(heard, zip(spans, vectors)).compactMap { id, sound in
            HeardVoice.unit(sound.1).map { Piece(id: id, seconds: VoiceSpans.length(sound.0), vector: $0) }
        }
    }
}
