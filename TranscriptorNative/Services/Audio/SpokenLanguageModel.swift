import Accelerate
import CoreML
import Foundation

/// How likely each language is in a recording. The codes are the ones of `SpokenLanguages`.
struct HeardLanguages: Equatable {
    let probabilities: [String: Float]
    /// Pieces of ten seconds with a voice.
    let pieces: Int

    init(probabilities: [String: Float], pieces: Int) {
        self.probabilities = probabilities
        self.pieces = pieces
    }

    /// The mean of the windows that sound like one language; the others are noise, music or two people at once.
    init?(windows: [[Float]]) {
        let clear = windows.filter { ($0.max() ?? 0) >= 0.5 }
        guard !clear.isEmpty else { return nil }
        var total = [String: Float]()
        for window in clear {
            for (code, value) in zip(SpokenLanguageListener.labels, window) { total[code, default: 0] += value }
        }
        self.init(probabilities: total.mapValues { $0 / Float(clear.count) }, pieces: clear.count)
    }

    private var top: (code: String, probability: Float)? {
        probabilities.max { $0.value < $1.value }.map { ($0.key, $0.value) }
    }

    /// The language, when there is little doubt: half a minute of voice that sounds like it.
    var certain: String? {
        top.flatMap { $0.probability >= 0.8 && pieces >= 3 ? $0.code : nil }
    }

    /// The language, or one that is written with the same letters: Hindi and Urdu sound alike, and are not.
    var sameLetters: String? {
        guard let top, let script = SpokenLanguages.language(top.code)?.script else { return nil }
        let share = probabilities.reduce(Float(0)) { SpokenLanguages.language($1.key)?.script == script ? $0 + $1.value : $0 }
        return share >= 0.8 ? top.code : nil
    }

    /// Whether it does not seem to be any of these languages.
    func seemsOutside(_ codes: Set<String>) -> Bool {
        guard let top, top.probability >= 0.5, !codes.contains(top.code) else { return false }
        return probabilities.reduce(Float(0)) { codes.contains($1.key) ? $0 + $1.value : $0 } < 0.3
    }
}

/// VoxLingua107: tells which of 107 languages is spoken in ten seconds of audio.
final class SpokenLanguageListener {
    static let windowSeconds = 10
    /// In the order of the output of the model.
    static let labels = [
        "ab", "af", "am", "ar", "as", "az", "ba", "be", "bg", "bn", "bo", "br", "bs", "ca", "ceb", "cs", "cy", "da", "de", "el",
        "en", "eo", "es", "et", "eu", "fa", "fi", "fo", "fr", "gl", "gn", "gu", "gv", "ha", "haw", "hi", "hr", "ht", "hu", "hy",
        "ia", "id", "is", "it", "he", "ja", "jv", "ka", "kk", "km", "kn", "ko", "la", "lb", "ln", "lo", "lt", "lv", "mg", "mi",
        "mk", "ml", "mn", "mr", "ms", "mt", "my", "ne", "nl", "nn", "no", "oc", "pa", "pl", "ps", "pt", "ro", "ru", "sa", "sco",
        "sd", "si", "sk", "sl", "sn", "so", "sq", "sr", "su", "sv", "sw", "ta", "te", "tg", "th", "tk", "tl", "tr", "tt", "uk",
        "ur", "uz", "vi", "war", "yi", "yo", "zh",
    ]
    private static let windowSamples = windowSeconds * 16_000

    private let model: MLModel

    init(model url: URL) throws {
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .cpuOnly
        model = try MLModel(contentsOf: url, configuration: configuration)
    }

    /// The probability of each language in up to ten seconds of 16 kHz mono audio.
    func listen(to samples: ArraySlice<Float>) throws -> [Float] {
        guard !samples.isEmpty else { return [] }
        let input = try MLMultiArray(shape: [1, NSNumber(value: Self.windowSamples)], dataType: .float32)
        input.withUnsafeMutableBufferPointer(ofType: Float.self) { target, _ in
            // A shorter piece is repeated: silence would sound like another language.
            guard let out = target.baseAddress else { return }
            samples.withUnsafeBufferPointer { source in
                guard let base = source.baseAddress else { return }
                var lowest: Float = -1
                var highest: Float = 1
                for start in stride(from: 0, to: target.count, by: source.count) {
                    vDSP_vclip(base, 1, &lowest, &highest, out + start, 1, vDSP_Length(min(source.count, target.count - start)))
                }
            }
        }
        let output = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: ["samples": input]))
        guard let logarithms = output.featureValue(for: "logprobs")?.multiArrayValue else { throw CocoaError(.coderValueNotFound) }
        return (0..<logarithms.count).map { exp(logarithms[$0].floatValue) }
    }
}
