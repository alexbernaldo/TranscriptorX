import AVFoundation
import FluidAudio

/// Decodes audio with AVFoundation, without ffmpeg or temporary files.
enum AudioLoader {
    static let speechSampleRate = 16_000

    /// Whether AVFoundation can read the file; mkv, webm and ogg need ffmpeg.
    static func canDecode(_ url: URL) -> Bool {
        guard let file = try? AVAudioFile(forReading: url) else { return false }
        return file.length > 0
    }

    /// The whole file as 16 kHz mono samples.
    static func samples(from url: URL) throws -> [Float] {
        let samples = try AudioConverter().resampleAudioFile(url)
        guard !samples.isEmpty else { throw PreprocessorError.emptyAudioFile }
        return samples
    }

    /// Up to `count` pieces spread evenly over the file, as 16 kHz mono samples, without decoding the rest.
    static func excerpts(from url: URL, seconds: Int, count: Int) throws -> [[Float]] {
        let file = try AVAudioFile(forReading: url)
        let size = AVAudioFramePosition(Double(seconds) * file.processingFormat.sampleRate)
        guard file.length > 0, size > 0 else { return [] }
        let number = max(1, min(count, Int(file.length / size)))
        return try read(file, at: (0..<number).map { index in
            let start = number == 1 ? 0 : (file.length - size) * AVAudioFramePosition(index) / AVAudioFramePosition(number - 1)
            return start..<min(start + size, file.length)
        })
    }

    /// These moments of the file as 16 kHz mono samples, without decoding the rest. The ones after its end are empty.
    static func pieces(of url: URL, at moments: [Range<TimeInterval>]) throws -> [[Float]] {
        let file = try AVAudioFile(forReading: url)
        let rate = file.processingFormat.sampleRate
        return try read(file, at: moments.map { moment in
            let start = min(AVAudioFramePosition(moment.lowerBound * rate), file.length)
            return start..<max(start, min(AVAudioFramePosition(moment.upperBound * rate), file.length))
        })
    }

    private static func read(_ file: AVAudioFile, at ranges: [Range<AVAudioFramePosition>]) throws -> [[Float]] {
        let converter = AudioConverter()
        return try ranges.map { range in
            guard !range.isEmpty else { return [] }
            let length = AVAudioFrameCount(range.count)
            file.framePosition = range.lowerBound
            guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: length) else {
                throw PreprocessorError.emptyAudioFile
            }
            try file.read(into: buffer, frameCount: length)
            return try converter.resampleBuffer(buffer)
        }
    }
}
