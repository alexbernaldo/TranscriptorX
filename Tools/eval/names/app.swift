import AppKit

/// What SpokenNames.swift uses of the app.
struct TranscriptionSegment {
    var startTime: TimeInterval, endTime: TimeInterval, text: String, speaker: Int?, isDeleted = false
}

struct Transcription {
    var segments: [TranscriptionSegment]?, language = "en", text = "", speakerNames: [String: String]?
}

enum CorrectionFinder {
    @MainActor static func isWord(_ word: String, language: String?) -> Bool {
        NSSpellChecker.shared.checkSpelling(
            of: word, startingAt: 0, language: language, wrap: false, inSpellDocumentWithTag: 0, wordCount: nil).location == NSNotFound
    }
}
