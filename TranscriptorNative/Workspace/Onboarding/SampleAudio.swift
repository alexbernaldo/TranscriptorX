import AVFoundation

/// A short conversation between two system voices, made on this Mac for those who have no file at hand.
enum SampleAudio {
    enum Failure: Error { case noVoice, noSound }

    private static let sampleRate = 22_050.0

    static func turns(language: String) -> [String] {
        language == "es"
            ? ["Buenos días, Marta. ¿Cómo va la migración de los datos?",
               "Muy bien. Terminamos ayer por la tarde y hoy revisamos los permisos.",
               "Perfecto. ¿Necesitas algo más para cerrarla esta semana?",
               "Solo una cosa: que alguien apruebe el informe antes del viernes.",
               "Yo me encargo. Mañana por la mañana lo tienes firmado."]
            : ["Good morning, Martha. How is the data migration going?",
               "Very well. We finished yesterday afternoon and today we are checking the permissions.",
               "Perfect. Do you need anything else to close it this week?",
               "Just one thing: someone has to approve the report before Friday.",
               "I will take care of it. You will have it signed tomorrow morning."]
    }

    @MainActor
    static func make(language: String) async throws -> URL {
        let voices = pair(language: language)
        guard !voices.isEmpty else { throw Failure.noVoice }
        var sound: [Float] = []
        for (index, text) in turns(language: language).enumerated() {
            let utterance = AVSpeechUtterance(string: text)
            utterance.voice = voices[index % voices.count]
            // With one voice, the other speaker is the same one, lower.
            if voices.count == 1, index % 2 == 1 { utterance.pitchMultiplier = 0.7 }
            sound += try await speak(utterance)
            sound += [Float](repeating: 0, count: Int(sampleRate * 0.35))
        }
        return try write(sound)
    }

    /// Eloquence voices do not say their gender.
    private static let men = ["Reed", "Eddy", "Rocko"]

    /// A man and a woman. Two Eloquence voices sound alike and the app would hear one person, so the woman is another one.
    private static func pair(language: String) -> [AVSpeechSynthesisVoice] {
        let country = language == "es" ? "es-ES" : "en-US"
        func rank(_ voice: AVSpeechSynthesisVoice) -> (Int, Int) { (voice.language == country ? 0 : 1, -voice.quality.rawValue) }
        let voices = AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix(language) && !$0.voiceTraits.contains(.isNoveltyVoice) }
            .sorted { rank($0) < rank($1) }
        let man = voices.first { voice in voice.gender == .male || men.contains { voice.identifier.contains($0) } }
        let woman = voices.first { $0.gender == .female }
        let pair = [man, woman].compactMap { $0 }
        return pair.isEmpty ? Array(voices.prefix(1)) : pair
    }

    @MainActor
    private static func speak(_ utterance: AVSpeechUtterance) async throws -> [Float] {
        let synthesizer = AVSpeechSynthesizer()
        let stream = AsyncStream<[Float]> { continuation in
            synthesizer.write(utterance) { buffer in
                guard let buffer = buffer as? AVAudioPCMBuffer, buffer.frameLength > 0 else { return continuation.finish() }
                continuation.yield(samples(of: buffer))
            }
            // The system does not always say that it has ended.
            DispatchQueue.global().asyncAfter(deadline: .now() + 15) { continuation.finish() }
        }
        var sound: [Float] = []
        for await part in stream { sound += part }
        withExtendedLifetime(synthesizer) {}
        guard !sound.isEmpty else { throw Failure.noSound }
        return sound
    }

    /// First channel at the rate of the file, whatever the voice gives.
    private static func samples(of buffer: AVAudioPCMBuffer) -> [Float] {
        let count = Int(buffer.frameLength), step = buffer.stride
        let source: [Float]
        if let data = buffer.floatChannelData?[0] {
            source = (0..<count).map { data[$0 * step] }
        } else if let data = buffer.int16ChannelData?[0] {
            source = (0..<count).map { Float(data[$0 * step]) / Float(Int16.max) }
        } else {
            return []
        }
        let ratio = buffer.format.sampleRate / sampleRate
        guard ratio != 1 else { return source }
        return (0..<Int(Double(count) / ratio)).map { index in
            let position = Double(index) * ratio, low = Int(position), high = min(low + 1, count - 1)
            return source[low] + (source[high] - source[low]) * Float(position - Double(low))
        }
    }

    private static func write(_ sound: [Float]) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("transcriptor-x-ejemplo-\(UUID().uuidString).wav")
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(sound.count)) else { throw Failure.noSound }
        buffer.frameLength = AVAudioFrameCount(sound.count)
        sound.withUnsafeBufferPointer { buffer.floatChannelData?[0].update(from: $0.baseAddress!, count: sound.count) }
        let file = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sampleRate,
                                                               AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16])
        try file.write(from: buffer)
        return url
    }
}
