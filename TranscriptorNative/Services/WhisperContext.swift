import Foundation
import os
import whisper

enum WhisperError: LocalizedError {
    case loadFailed(String)
    case failed(Int32)

    var errorDescription: String? {
        switch self {
        case .loadFailed(let name):
            return TXL.f("error.whisper.load", "No se pudo cargar el modelo %@. Bórralo en Ajustes › Modelos y descárgalo de nuevo.", name)
        case .failed(let code):
            return TXL.f("error.whisper.failed", "Whisper no pudo transcribir el audio (código %d).", Int(code))
        }
    }
}

/// Stops a call that is already running; whisper.cpp reads it from its own threads.
final class WhisperCancellation: Sendable {
    private let state = OSAllocatedUnfairLock(initialState: false)

    var isCancelled: Bool { state.withLock { $0 } }
    func cancel() { state.withLock { $0 = true } }
}

/// One piece of text as whisper.cpp gives it. A letter with an accent can come split in two tokens.
struct WhisperToken: Equatable {
    let bytes: [UInt8]
    let start: TimeInterval
    let end: TimeInterval
    let probability: Float
}

struct WhisperOptions {
    /// «auto» lets whisper.cpp choose in each call.
    var language: String
    var translate = false
    var prompt = ""
    var temperature: Float = 0
    var beamSize = 5
    var bestOf = 5
    var entropyThreshold: Float = 2.4
    var noSpeechThreshold: Float = 0.6
    var suppressNonSpeech = true
}

/// A loaded whisper.cpp model. Its calls run one at a time, on their own queue.
final class WhisperContext: @unchecked Sendable {
    /// whisper.cpp rejects audio shorter than this.
    private static let minimumSamples = AudioLoader.speechSampleRate * 11 / 10
    /// The models still loaded and the queue that uses each one.
    private static let live = OSAllocatedUnfairLock(uncheckedState: [OpaquePointer: DispatchQueue]())

    private static let isClosing = OSAllocatedUnfairLock(initialState: false)

    let isMultilingual: Bool
    private let context: OpaquePointer
    private let queue = DispatchQueue(label: "transcriptor.whisper", qos: .userInitiated)
    private let threads: Int32

    private init(context: OpaquePointer) {
        self.context = context
        isMultilingual = whisper_is_multilingual(context) != 0
        threads = Self.performanceCores
        Self.live.withLockUnchecked { [queue] in $0[context] = queue }
        Self.freesOnExit
    }

    deinit {
        let context = context
        if Self.live.withLockUnchecked({ $0.removeValue(forKey: context) }) != nil { whisper_free(context) }
    }

    static func load(_ url: URL) async throws -> WhisperContext {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                whisper_log_set({ _, _, _ in }, nil)
                var parameters = whisper_context_default_params()
                parameters.use_gpu = true
                parameters.flash_attn = true
                guard let context = whisper_init_from_file_with_params(url.path, parameters) else {
                    return continuation.resume(throwing: WhisperError.loadFailed(url.lastPathComponent))
                }
                continuation.resume(returning: WhisperContext(context: context))
            }
        }
    }

    /// Metal aborts if the app quits with a model loaded. This runs before the closing code of whisper.cpp
    /// because it is registered later, once the first model is loaded.
    private static let freesOnExit: Void = {
        atexit {
            isClosing.withLock { $0 = true }
            let contexts = live.withLockUnchecked { contexts -> [OpaquePointer: DispatchQueue] in
                defer { contexts.removeAll() }
                return contexts
            }
            for (context, queue) in contexts { queue.sync { whisper_free(context) } }
        }
    }()

    // MARK: - Calls

    /// The tokens of each segment, with times from the start of the samples.
    func transcribe(
        _ samples: [Float], options: WhisperOptions, cancellation: WhisperCancellation
    ) async throws -> [[WhisperToken]] {
        try await onQueue { try self.run(samples, options: options, cancellation: cancellation) }
    }

    /// How likely each language is in the first 30 seconds.
    func languageProbabilities(_ samples: [Float]) async throws -> [String: Float] {
        try await onQueue {
            let samples = Self.padded(samples)
            var status = whisper_pcm_to_mel(self.context, samples, Int32(samples.count), self.threads)
            guard status == 0 else { throw WhisperError.failed(status) }
            var probabilities = [Float](repeating: 0, count: Int(whisper_lang_max_id()) + 1)
            status = whisper_lang_auto_detect(self.context, 0, self.threads, &probabilities)
            guard status >= 0 else { throw WhisperError.failed(status) }
            return Dictionary(uniqueKeysWithValues: probabilities.enumerated().compactMap { id, probability in
                whisper_lang_str(Int32(id)).map { (String(cString: $0), probability) }
            })
        }
    }

    private func onQueue<T>(_ work: @escaping () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { continuation.resume(with: Result(catching: work)) }
        }
    }

    private func run(
        _ samples: [Float], options: WhisperOptions, cancellation: WhisperCancellation
    ) throws -> [[WhisperToken]] {
        guard !cancellation.isCancelled else { throw CancellationError() }
        var parameters = whisper_full_default_params(
            options.beamSize > 1 ? WHISPER_SAMPLING_BEAM_SEARCH : WHISPER_SAMPLING_GREEDY)
        parameters.n_threads = threads
        parameters.print_progress = false
        parameters.print_realtime = false
        parameters.print_timestamps = false
        parameters.translate = options.translate
        // Each block stands alone: an error does not pass on to the next one.
        parameters.no_context = true
        parameters.carry_initial_prompt = true
        parameters.token_timestamps = true
        parameters.suppress_nst = options.suppressNonSpeech
        parameters.temperature = options.temperature
        parameters.entropy_thold = options.entropyThreshold
        parameters.no_speech_thold = options.noSpeechThreshold
        parameters.greedy.best_of = Int32(options.bestOf)
        parameters.beam_search.beam_size = Int32(options.beamSize)
        parameters.abort_callback = { data in
            let isCancelled = data.map { Unmanaged<WhisperCancellation>.fromOpaque($0).takeUnretainedValue().isCancelled }
            return isCancelled ?? false || WhisperContext.isClosing.withLock { $0 }
        }
        parameters.abort_callback_user_data = Unmanaged.passUnretained(cancellation).toOpaque()

        let samples = Self.padded(samples)
        let status = withExtendedLifetime(cancellation) {
            options.language.withCString { language in
                options.prompt.withCString { prompt in
                    parameters.language = language
                    parameters.initial_prompt = options.prompt.isEmpty ? nil : prompt
                    return whisper_full(context, parameters, samples, Int32(samples.count))
                }
            }
        }
        guard !cancellation.isCancelled else { throw CancellationError() }
        guard status == 0 else { throw WhisperError.failed(status) }
        return (0..<whisper_full_n_segments(context)).map(tokens(ofSegment:))
    }

    private func tokens(ofSegment segment: Int32) -> [WhisperToken] {
        let end = whisper_token_eot(context)
        return (0..<whisper_full_n_tokens(context, segment)).compactMap { index in
            let data = whisper_full_get_token_data(context, segment, index)
            // From this one on they are marks, not text.
            guard data.id < end, let text = whisper_full_get_token_text(context, segment, index) else { return nil }
            return WhisperToken(
                bytes: Array(UnsafeRawBufferPointer(start: text, count: strlen(text))),
                start: Double(data.t0) / 100, end: Double(data.t1) / 100, probability: data.p)
        }
    }

    private static func padded(_ samples: [Float]) -> [Float] {
        samples + [Float](repeating: 0, count: max(0, minimumSamples - samples.count))
    }

    private static let performanceCores: Int32 = {
        var count: Int32 = 0
        var size = MemoryLayout<Int32>.size
        let status = sysctlbyname("hw.perflevel0.physicalcpu", &count, &size, nil, 0)
        return status == 0 && count > 0 ? count : Int32(max(1, ProcessInfo.processInfo.activeProcessorCount / 2))
    }()
}
