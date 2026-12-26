import AVFoundation
import CoreML

/// Separates the voice from the music with HTDemucs on the GPU.
/// Works window by window, so a long recording needs the same memory as a short one.
struct VoiceIsolator {
    static let sampleRate = 44_100
    /// Fixed by the model: 10 seconds.
    static let windowLength = 441_000
    /// Neighbouring windows share a quarter, where one fades into the other.
    static let hopLength = windowLength * 3 / 4
    private static let channels = 2

    enum IsolationError: LocalizedError {
        case unsupportedAudio
        case unexpectedOutput

        var errorDescription: String? {
            switch self {
            case .unsupportedAudio: return TXL.t("error.voice.audio", "El audio tiene que ser estéreo a 44,1 kHz")
            case .unexpectedOutput: return TXL.t("error.voice.output", "El modelo de la voz ha dado un resultado inesperado")
            }
        }
    }

    private let model: MLModel

    init(modelURL: URL) throws {
        let configuration = MLModelConfiguration()
        // Its author warns that the Neural Engine gives wrong results.
        configuration.computeUnits = .cpuAndGPU
        model = try MLModel(contentsOf: modelURL, configuration: configuration)
    }

    /// Writes the voice of a 44.1 kHz stereo file as mono.
    func isolateVoice(of input: URL, to output: URL, onProgress: ((Double) -> Void)? = nil) async throws {
        let source = try AVAudioFile(forReading: input)
        let format = source.processingFormat
        guard Int(format.sampleRate) == Self.sampleRate, format.channelCount == Self.channels,
              let mono = AVAudioFormat(standardFormatWithSampleRate: format.sampleRate, channels: 1) else {
            throw IsolationError.unsupportedAudio
        }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: format.sampleRate, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
        ]
        let target = try AVAudioFile(forWriting: output, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        let total = Int(source.length)
        var blender = WindowBlender(windowLength: Self.windowLength, hopLength: Self.hopLength)
        for start in stride(from: 0, to: total, by: Self.hopLength) {
            try Task.checkCancellation()
            let voice = try await predict(try Self.window(of: source, at: start))
            let isLast = start + Self.windowLength >= total
            let ready = blender.add(voice, isLast: isLast)
            try Self.write(ready.prefix(total - start), to: target, format: mono)
            onProgress?(min(1, Double(start + Self.windowLength) / Double(total)))
            if isLast { break }
        }
    }

    /// Both channels one after the other; silence after the end of the file.
    private static func window(of file: AVAudioFile, at start: Int) throws -> MLMultiArray {
        let array = try MLMultiArray(shape: [1, channels as NSNumber, windowLength as NSNumber], dataType: .float32)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(windowLength)) else {
            throw IsolationError.unsupportedAudio
        }
        file.framePosition = AVAudioFramePosition(start)
        try file.read(into: buffer, frameCount: AVAudioFrameCount(min(windowLength, Int(file.length) - start)))
        guard let samples = buffer.floatChannelData else { throw IsolationError.unsupportedAudio }
        array.withUnsafeMutableBufferPointer(ofType: Float.self) { pointer, _ in
            pointer.update(repeating: 0)
            for channel in 0..<channels {
                pointer.baseAddress?.advanced(by: channel * windowLength).update(from: samples[channel], count: Int(buffer.frameLength))
            }
        }
        return array
    }

    /// The voice of one window, as mono. The model gives voice, drums, bass and the rest, in that order.
    private func predict(_ audio: MLMultiArray) async throws -> [Float] {
        let input = try MLDictionaryFeatureProvider(dictionary: ["audio": audio])
        let output = try await model.prediction(from: input)
        guard let sources = output.featureValue(for: "sources")?.multiArrayValue, sources.dataType == .float32,
              sources.shape.map(\.intValue) == [1, 4, Self.channels, Self.windowLength], sources.strides.last == 1 else {
            throw IsolationError.unexpectedOutput
        }
        let channelStride = sources.strides[2].intValue
        return sources.withUnsafeBufferPointer(ofType: Float.self) { pointer in
            (0..<Self.windowLength).map { (pointer[$0] + pointer[channelStride + $0]) / 2 }
        }
    }

    private static func write(_ samples: ArraySlice<Float>, to file: AVAudioFile, format: AVAudioFormat) throws {
        guard !samples.isEmpty, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = buffer.floatChannelData?[0] else { return }
        buffer.frameLength = buffer.frameCapacity
        samples.withUnsafeBufferPointer { channel.update(from: $0.baseAddress!, count: samples.count) }
        try file.write(from: buffer)
    }
}

/// Joins overlapping windows: each one counts more in its middle than at its edges.
struct WindowBlender {
    private let windowLength: Int
    private let hopLength: Int
    private let weights: [Float]
    /// What the last window left for the next one, already multiplied by its weight.
    private var pending: [Float] = []
    private var pendingWeights: [Float] = []

    init(windowLength: Int, hopLength: Int) {
        self.windowLength = windowLength
        self.hopLength = hopLength
        weights = (0..<windowLength).map { Float(min($0 + 1, windowLength - $0)) }
    }

    /// Returns the samples that no later window will change.
    mutating func add(_ window: [Float], isLast: Bool) -> [Float] {
        var sum = [Float](repeating: 0, count: windowLength)
        var total = weights
        for index in 0..<windowLength { sum[index] = window[index] * weights[index] }
        for index in pending.indices {
            sum[index] += pending[index]
            total[index] += pendingWeights[index]
        }
        let ready = isLast ? windowLength : hopLength
        pending = Array(sum[ready...])
        pendingWeights = Array(total[ready...])
        return (0..<ready).map { sum[$0] / total[$0] }
    }
}
