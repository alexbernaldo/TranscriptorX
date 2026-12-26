import AVFoundation

/// The two voices of a meeting, recorded apart in one file next to the mix: the microphone in the first channel
/// and the sound of the Mac in the second. In one file they cannot drift from each other.
enum MeetingTracks {
    /// A recording and its tracks may differ by this much; with more, the times of the text would be wrong.
    private static let lengthTolerance: TimeInterval = 1
    private static let framesPerRead: AVAudioFrameCount = 1 << 20

    /// The tracks are damaged; the mix is still there.
    struct Unreadable: LocalizedError {
        let cause: Error
        var errorDescription: String? { cause.localizedDescription }
    }

    static func url(beside recording: URL) -> URL {
        recording.deletingPathExtension().appendingPathExtension("tracks.caf")
    }

    /// Writes both tracks while the meeting is recorded. A CAF can be read even if the app closes before the end.
    final class Writer: @unchecked Sendable {
        private let queue = DispatchQueue(label: "transcriptor.meeting-tracks", qos: .userInitiated)
        private let format: AVAudioFormat
        private var file: AVAudioFile?

        init(url: URL, sampleRate: Double) throws {
            let file = try MeetingTracks.create(url, sampleRate: sampleRate, channels: 2)
            self.file = file
            format = file.processingFormat
        }

        func append(microphone: [Float], system: [Float]) {
            queue.async { [self] in
                guard let file, microphone.count == system.count,
                      let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(microphone.count)),
                      let channels = buffer.floatChannelData else { return }
                buffer.frameLength = buffer.frameCapacity
                for (channel, samples) in [microphone, system].enumerated() {
                    samples.withUnsafeBufferPointer { channels[channel].update(from: $0.baseAddress!, count: samples.count) }
                }
                do {
                    try file.write(from: buffer)
                } catch {
                    // The tracks end up shorter than the mix, so the mix is transcribed.
                    AppLogger.shared.logError(error, context: "Meeting tracks stopped", category: .recording)
                    self.file = nil
                }
            }
        }

        /// Waits for what is left to write and closes the file.
        func finish() {
            queue.sync { file = nil }
        }
    }

    /// Each track in its own file, or nil when the recording has none that can be used.
    static func split(beside recording: URL, into workspace: JobWorkspace) throws -> (microphone: URL, system: URL)? {
        let url = url(beside: recording)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        do {
            return try split(AVAudioFile(forReading: url), of: AVAudioFile(forReading: recording), into: workspace)
        } catch {
            throw Unreadable(cause: error)
        }
    }

    private static func split(
        _ tracks: AVAudioFile, of mix: AVAudioFile, into workspace: JobWorkspace
    ) throws -> (microphone: URL, system: URL)? {
        guard tracks.processingFormat.channelCount == 2, abs(seconds(tracks) - seconds(mix)) <= lengthTolerance else {
            AppLogger.shared.log(
                "Meeting tracks not used: \(seconds(tracks)) s against \(seconds(mix)) s of the mix", level: .warning, category: .transcription)
            return nil
        }
        let outputs = [workspace.file("microphone.wav"), workspace.file("system.wav")]
        try write(channelsOf: tracks, to: outputs)
        return (outputs[0], outputs[1])
    }

    private static func write(channelsOf tracks: AVAudioFile, to outputs: [URL]) throws {
        let format = tracks.processingFormat
        let files = try outputs.map { try create($0, sampleRate: format.sampleRate, channels: 1) }
        guard let both = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: framesPerRead),
              let mono = AVAudioFormat(standardFormatWithSampleRate: format.sampleRate, channels: 1),
              let one = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: framesPerRead),
              let source = both.floatChannelData, let target = one.floatChannelData else { return }
        while tracks.framePosition < tracks.length {
            try tracks.read(into: both)
            guard both.frameLength > 0 else { break }
            one.frameLength = both.frameLength
            for (channel, file) in files.enumerated() {
                target[0].update(from: source[channel], count: Int(both.frameLength))
                try file.write(from: one)
            }
        }
    }

    /// A 16-bit file that is written with float samples.
    private static func create(_ url: URL, sampleRate: Double, channels: Int) throws -> AVAudioFile {
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: channels,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
        ]
        return try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
    }

    private static func seconds(_ file: AVAudioFile) -> TimeInterval {
        Double(file.length) / file.processingFormat.sampleRate
    }
}

/// The files that go with a recording until it is transcribed.
enum RecordingCompanions {
    private static let suffixes = [".tracks.caf", ".energy.json"]
    private static let leftoverAge: TimeInterval = 24 * 3600

    static func energy(of recording: URL) -> URL {
        recording.deletingPathExtension().appendingPathExtension("energy.json")
    }

    static func isCompanion(_ file: URL) -> Bool {
        suffixes.contains { file.lastPathComponent.hasSuffix($0) }
    }

    static func remove(of recording: URL) {
        for file in urls(of: recording) { try? FileManager.default.removeItem(at: file) }
    }

    /// Follows a recording that has changed place.
    static func move(from recording: URL, to destination: URL) {
        for (file, target) in zip(urls(of: recording), urls(of: destination)) where FileManager.default.fileExists(atPath: file.path) {
            do {
                try FileManager.default.moveItem(at: file, to: target)
            } catch {
                AppLogger.shared.logError(error, context: "Could not move \(file.lastPathComponent)", category: .recovery)
            }
        }
    }

    /// Removes the ones of more than a day ago, except those of recordings that can still be transcribed.
    static func removeLeftovers(in folder: URL, keeping recordings: [URL], now: Date = Date()) {
        let kept = Set(recordings.flatMap(urls(of:)).map(\.lastPathComponent))
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for file in files where isCompanion(file) && !kept.contains(file.lastPathComponent) {
            let date = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            guard let date, now.timeIntervalSince(date) > leftoverAge else { continue }
            try? FileManager.default.removeItem(at: file)
        }
    }

    private static func urls(of recording: URL) -> [URL] {
        [MeetingTracks.url(beside: recording), energy(of: recording)]
    }
}
