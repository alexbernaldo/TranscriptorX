import AVFoundation

/// A short meeting between three system voices, made on this Mac, with its text, its people and its summary: what the app gives
/// back, without waiting for a model or having a file at hand.
enum SampleAudio {
    enum Failure: Error { case noVoice, noSound }

    struct Turn {
        let speaker: Int
        let text: String
    }

    private static let sampleRate = 22_050.0
    private static let pause = 0.35

    static func turns(language: String) -> [Turn] {
        let texts = language == "es"
            ? [(0, "Buenos días. Hoy cerramos la fecha del lanzamiento. Luis, ¿cómo va la web?"),
               (1, "Casi lista. Solo falta la página de precios."),
               (2, "Yo tengo los textos. Se los paso a Luis esta tarde."),
               (0, "Gracias, Ana. Entonces lanzamos el lunes."),
               (1, "De acuerdo, el lunes."),
               (2, "¿Y quién avisa a los clientes?"),
               (0, "Alguien tiene que escribirles mañana.")]
            : [(0, "Good morning. Today we set the launch date. Lewis, how is the website going?"),
               (1, "Almost ready. Only the pricing page is missing."),
               (2, "I have the texts. I will send them to Lewis this afternoon."),
               (0, "Thanks, Ann. So we launch on Monday."),
               (1, "Agreed, on Monday."),
               (2, "And who tells the customers?"),
               (0, "Someone has to write to them tomorrow.")]
        return texts.map(Turn.init)
    }

    /// The document, with a name missing and a task without anyone: what the app asks for.
    @MainActor
    static func document(language: String) async throws -> (document: Transcription, audio: URL) {
        let (audio, segments) = try await make(language: language)
        let isSpanish = language == "es"
        let time = { (turn: Int) in segments[turn].startTime }
        var document = Transcription(
            title: TXL.t("wizard.sample.name", "Conversación de ejemplo"), text: segments.map(\.text).joined(separator: " "), language: language,
            duration: segments.last?.endTime ?? 0, segments: segments, speakerNames: isSpanish ? ["0": "Marta", "1": "Luis"] : ["0": "Martha", "1": "Lewis"])
        document.guests = [isSpanish ? "Ana" : "Ann"]
        let sections = NotesTemplate.builtIn[0].sections
        let third = TXL.f("speaker.default", "Hablante %d", 3)
        document.meetingNotes = MeetingNotes(
            template: "meeting",
            summary: isSpanish ? "El equipo lanza el lunes. Falta la página de precios y avisar a los clientes."
                : "The team launches on Monday. The pricing page is missing, and the customers have to be told.",
            sections: [
                .init(title: sections[0], items: [.init(text: isSpanish ? "Se lanza el lunes" : "The launch is on Monday", person: nil, time: time(3))]),
                .init(title: sections[1], items: [
                    .init(text: isSpanish ? "Terminar la página de precios" : "Finish the pricing page", person: isSpanish ? "Luis" : "Lewis", time: time(1)),
                    .init(text: isSpanish ? "Pasarle los textos a Luis esta tarde" : "Send the texts to Lewis this afternoon", person: third, time: time(2)),
                    .init(text: isSpanish ? "Escribir a los clientes mañana" : "Write to the customers tomorrow", person: nil, time: time(6)),
                ]),
                .init(title: sections[2], items: []),
            ])
        return (document, audio)
    }

    /// Saves it in the history and opens it by its summary.
    @MainActor
    static func open() async throws {
        let language = TXL.locale.language.languageCode?.identifier == "es" ? "es" : "en"
        var (document, audio) = try await document(language: language)
        defer { try? FileManager.default.removeItem(at: audio) }
        document.sourceURL = TranscriptionStorage.shared.persistAudioFile(from: audio, for: document.id)
        TranscriptionStorage.shared.saveTranscription(document)
        LibraryStore.shared.didSave(document)
        WorkspaceState.shared.open(document: document.id)
        WorkspaceState.shared.showInspector(tab: .ai)
    }

    @MainActor
    static func make(language: String) async throws -> (audio: URL, segments: [TranscriptionSegment]) {
        let voices = cast(language: language)
        guard !voices.isEmpty else { throw Failure.noVoice }
        var sound: [Float] = []
        var segments: [TranscriptionSegment] = []
        let turns = turns(language: language)
        // All at once: one after another takes several seconds.
        let sounds = try await withThrowingTaskGroup(of: (Int, [Float]).self) { group in
            for (index, turn) in turns.enumerated() {
                group.addTask { @MainActor in
                    let utterance = AVSpeechUtterance(string: turn.text)
                    utterance.voice = voices[turn.speaker % voices.count]
                    // Who has the voice of another one speaks higher or lower.
                    if turn.speaker >= voices.count { utterance.pitchMultiplier = turn.speaker == 1 ? 0.7 : 1.35 }
                    return (index, try await speak(utterance))
                }
            }
            return try await group.reduce(into: [Int: [Float]]()) { $0[$1.0] = $1.1 }
        }
        for (index, turn) in turns.enumerated() {
            let start = Double(sound.count) / sampleRate
            sound += sounds[index] ?? []
            segments.append(TranscriptionSegment(startTime: start, endTime: Double(sound.count) / sampleRate, text: turn.text, speaker: turn.speaker))
            sound += [Float](repeating: 0, count: Int(sampleRate * pause))
        }
        return (try write(sound), segments)
    }

    /// Eloquence voices do not say their gender.
    private static let men = ["Reed", "Eddy", "Rocko"]

    /// A woman, a man and a third one, each with a different voice if there are enough.
    private static func cast(language: String) -> [AVSpeechSynthesisVoice] {
        let country = language == "es" ? "es-ES" : "en-US"
        func rank(_ voice: AVSpeechSynthesisVoice) -> (Int, Int) { (voice.language == country ? 0 : 1, -voice.quality.rawValue) }
        let voices = AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix(language) && !$0.voiceTraits.contains(.isNoveltyVoice) }
            .sorted { rank($0) < rank($1) }
        let woman = voices.first { $0.gender == .female }
        let man = voices.first { voice in voice.gender == .male || men.contains { voice.identifier.contains($0) } }
        let known = [woman, man].compactMap { $0 }
        let other = voices.first { voice in !known.contains { $0.name == voice.name } && voice.gender == .female }
            ?? voices.first { voice in !known.contains { $0.name == voice.name } }
        return (known + [other].compactMap { $0 }).nonEmpty ?? Array(voices.prefix(1))
    }

    /// What a voice has said until now. The system gives it in another thread.
    private final class Speech: @unchecked Sendable {
        private let lock = NSLock()
        private var sound: [Float] = []
        private var lastPart = Date()
        private var hasEnded = false

        /// - Parameter part: nil when there is no more
        func add(_ part: [Float]?) {
            lock.withLock {
                sound += part ?? []
                lastPart = Date()
                hasEnded = hasEnded || part == nil
            }
        }

        /// The whole sentence, once it has ended. The system does not always say so, and then a silence tells it.
        func whole() -> [Float]? {
            lock.withLock { hasEnded || (!sound.isEmpty && Date().timeIntervalSince(lastPart) > 1) ? sound : nil }
        }
    }

    @MainActor
    private static func speak(_ utterance: AVSpeechUtterance) async throws -> [Float] {
        let synthesizer = AVSpeechSynthesizer(), speech = Speech(), started = Date()
        synthesizer.write(utterance) { buffer in
            guard let buffer = buffer as? AVAudioPCMBuffer, buffer.frameLength > 0 else { return speech.add(nil) }
            speech.add(samples(of: buffer))
        }
        defer { withExtendedLifetime(synthesizer) {} }
        while Date().timeIntervalSince(started) < 15 {
            if let sound = speech.whole() {
                guard !sound.isEmpty else { break }
                return sound
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw Failure.noSound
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
