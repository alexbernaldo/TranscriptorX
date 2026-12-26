import SwiftUI
import UniformTypeIdentifiers

/// The files that the app can transcribe.
enum FileInputService {
    
    /// All audio/video types the app supports for transcription
    static let supportedTypes: [UTType] = {
        var types: [UTType] = [
            .audio,
            .movie,
            .mp3,
            .mpeg4Audio,
            .wav,
            .mpeg4Movie,
            .quickTimeMovie,
            .aiff,
        ]
        if let m4a = UTType(filenameExtension: "m4a") {
            types.append(m4a)
        }
        return Array(Set(types))
    }()
    
    /// Validate whether a URL has a supported media type
    static func isSupported(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return supportedTypes.contains(where: { type.conforms(to: $0) })
    }
}
