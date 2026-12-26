import Foundation

/// Which steps run at the same time.
enum PipelinePolicy {
    /// Only for measuring.
    static var override: Bool?

    /// Finding out who speaks while the text is written. In a 92-minute meeting it saves more than a tenth
    /// of the time with Parakeet, Cohere and Whisper. Nemotron, for live captions, was not measured.
    static func identifiesSpeakersMeanwhile(_ engine: ModelEngineKind) -> Bool {
        override ?? (engine != .nemotron)
    }
}
