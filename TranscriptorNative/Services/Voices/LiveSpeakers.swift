import FluidAudio
import Foundation

/// Tells who speaks while it is recorded. It is only to follow the conversation: the final transcript separates the voices again
/// with the whole recording.
actor LiveSpeakers {
    static let shared = LiveSpeakers()

    /// On until the user turns it off, once the model is on the Mac.
    static let key = "live.speakers"
    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true && TurnsModel.isDownloaded }

    /// More is not needed to know who says a word.
    private static let stepSeconds = 0.1

    /// One for each track: in a meeting, the microphone and the Mac, and each of them can have several people.
    private var diarizers: [Nemotron3Diarizer] = []
    private var timelines: [SpeakerTimeline] = []

    /// - Returns: whether it can hear
    func start(tracks: Int) async -> Bool {
        stop()
        guard Self.isOn else { return false }
        do {
            diarizers = try await TurnsModel.load(tracks: tracks)
            timelines = Array(repeating: SpeakerTimeline(stepSeconds: Self.stepSeconds), count: tracks)
            return true
        } catch {
            AppLogger.shared.logError(error, context: "Live speakers", category: .recording)
            return false
        }
    }

    /// 16 kHz mono samples of each track.
    func hear(_ tracks: [[Float]]) -> [SpeakerTimeline] {
        read { index, diarizer in
            diarizer.appendAudio(tracks[index])
            return try diarizer.processBufferedAudio()
        }
    }

    /// The last seconds, which wait for more sound.
    func finish() -> [SpeakerTimeline] { read { try $1.finishStream() } }

    private func read(_ chunks: (Int, Nemotron3Diarizer) throws -> [Nemotron3ChunkResult]) -> [SpeakerTimeline] {
        do {
            for (index, diarizer) in diarizers.enumerated() {
                for chunk in try chunks(index, diarizer) {
                    timelines[index].add(
                        chunk.probabilities, speakers: chunk.numSpeakers, frameSeconds: TurnsModel.frameSeconds, minimum: TurnsModel.minimumProbability)
                }
            }
        } catch {
            AppLogger.shared.logError(error, context: "Live speakers stopped", category: .recording)
            diarizers = []
        }
        return timelines
    }

    func stop() { (diarizers, timelines) = ([], []) }
}

/// Who speaks at each moment.
struct SpeakerTimeline: Equatable {
    /// How far to look for a voice when a word falls in a pause.
    private static let reach: TimeInterval = 1

    let stepSeconds: TimeInterval
    /// The one who speaks most in each step; nil in silence.
    private(set) var steps: [Int?] = []

    init(stepSeconds: TimeInterval) { self.stepSeconds = stepSeconds }

    var end: TimeInterval { Double(steps.count) * stepSeconds }

    mutating func add(_ probabilities: [Float], speakers: Int, frameSeconds: TimeInterval, minimum: Float) {
        guard speakers > 0 else { return }
        let framesInStep = max(1, Int((stepSeconds / frameSeconds).rounded()))
        let frames = probabilities.count / speakers
        for first in stride(from: 0, to: frames, by: framesInStep) {
            let range = first..<min(first + framesInStep, frames)
            let sums = (0..<speakers).map { speaker in range.reduce(Float(0)) { $0 + probabilities[$1 * speakers + speaker] } / Float(range.count) }
            steps.append(sums.indices.max { sums[$0] < sums[$1] }.flatMap { sums[$0] >= minimum ? $0 : nil })
        }
    }

    func speaker(at time: TimeInterval) -> Int? {
        let center = Int(time / stepSeconds)
        for distance in 0...Int(Self.reach / stepSeconds) {
            for step in [center - distance, center + distance] where steps.indices.contains(step) {
                if let speaker = steps[step] { return speaker }
            }
        }
        return nil
    }
}

/// What is written of a recording while it is heard. In a meeting, the microphone and the Mac are written apart, so nobody covers
/// the other when they speak at once, and then they are put in order.
actor LiveConversation {
    struct Snapshot {
        var turns: [LiveTurns.Turn] = []
        var segments: [TranscriptionSegment] = []
        /// By number of speaker; nil when there is only one track.
        var names: [String: String]?
    }

    private var voices: [LiveTurns]
    private var texts: [String]
    private var timelines: [SpeakerTimeline]
    /// Whether someone is telling the voices of each track apart.
    private var areToldApart = false

    init(voices count: Int) {
        voices = Array(repeating: LiveTurns(), count: count)
        texts = Array(repeating: "", count: count)
        timelines = Array(repeating: SpeakerTimeline(stepSeconds: 0.1), count: count)
    }

    /// - Returns: whether there is something new
    func update(_ voice: Int, with said: NemotronStreamingEngine.LiveVoice, at time: TimeInterval) -> Bool {
        let text = said.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text != texts[voice] else { return false }
        texts[voice] = text
        voices[voice].update(text, at: time)
        voices[voice].settle(said.words)
        return true
    }

    /// Who speaks in each track.
    func speak(_ timelines: [SpeakerTimeline]) {
        guard timelines.count == voices.count else { return }
        (self.timelines, areToldApart) = (timelines, true)
    }

    func snapshot(marks: [TimeInterval]) -> Snapshot {
        guard voices.count > 1 else {
            return Snapshot(turns: voices[0].turns(with: timelines[0], marks: marks), segments: voices[0].segments(with: timelines[0]))
        }
        let merged = MeetingTranscriptMerger.merge(
            microphone: voices[0].segments(with: timelines[0]), system: voices[1].segments(with: timelines[1], namesOne: true))
        var names = merged.names
        // It is one person until another one speaks.
        if areToldApart, let others = merged.others { names["\(others)"] = nil }
        return Snapshot(turns: LiveTurns.turns(of: merged.segments, marks: marks), segments: merged.segments, names: names)
    }
}

/// The text of a recording that is going on, by turns.
struct LiveTurns: Equatable {
    struct Turn: Identifiable, Equatable {
        let id: Int
        /// Nil while only one is heard.
        let speaker: Int?
        var text: String
        /// Where the marked moments are: how many characters go before each star.
        var stars: [Int] = []
    }

    /// With the space before it. In Chinese or Japanese, a character.
    private struct Word: Equatable {
        let text: String
        var time: TimeInterval
        /// Known when the model says when it was said.
        var end: TimeInterval?

        var endsSentence: Bool { text.last.map(".?!…。？！".contains) ?? false }
    }

    /// How many words can fall on the wrong side of a change of voice.
    private static let looseWords = 2
    /// One word alone in the middle of others is a mistake of a moment.
    private static let shortestRun = 2
    private var words: [Word] = []
    private var heard: TimeInterval = 0

    /// The whole text until now. What is new has been said since the last time.
    mutating func update(_ text: String, at time: TimeInterval) {
        let pieces = Self.pieces(of: text)
        let same = zip(words, pieces).prefix { $0.text == $1 }.count
        let start = same < words.count ? words[same].time : heard
        let new = pieces.count - same
        words = Array(words.prefix(same)) + pieces.dropFirst(same).enumerated().map { index, piece in
            Word(text: piece, time: start + (time - start) * (Double(index) + 0.5) / Double(new))
        }
        if new > 0 { heard = time }
    }

    /// The times that the model gives, which are exact.
    mutating func settle(_ timed: [WordSentenceGrouping.TimedWord]) {
        let reach = 5
        var next = 0
        for index in words.indices {
            let word = words[index].text.trimmingCharacters(in: .whitespaces)
            guard let match = (next..<min(next + reach, timed.count)).first(where: { timed[$0].text.trimmingCharacters(in: .whitespaces) == word }) else { continue }
            (words[index].time, words[index].end) = (timed[match].start, timed[match].end)
            next = match + 1
        }
    }

    /// Speakers are numbered as they appear.
    /// - Parameter marks: each one has its star after the word that was being said
    func turns(with timeline: SpeakerTimeline, marks: [TimeInterval] = []) -> [Turn] {
        var runs = numbered(with: timeline)
        if Set(runs.compactMap(\.speaker)).count < 2 { runs = runs.isEmpty ? [] : [(nil, runs.flatMap(\.words))] }
        var marks = marks.sorted()[...]
        var turns: [Turn] = []
        for (index, run) in runs.enumerated() {
            var text = "", stars: [Int] = []
            for word in run.words {
                while let mark = marks.first, mark < word.time {
                    marks.removeFirst()
                    // Before the first word, it is of who was speaking.
                    if text.isEmpty, let last = turns.last { turns[index - 1].stars.append(last.text.count) } else { stars.append(text.count) }
                }
                text += text.isEmpty ? String(word.text.drop(while: \.isWhitespace)) : word.text
            }
            if index == runs.count - 1 { stars += marks.map { _ in text.count } }
            turns.append(Turn(id: index, speaker: run.speaker, text: text, stars: stars))
        }
        return turns
    }

    /// The same, sentence by sentence and with its times, for the document.
    /// - Parameter namesOne: whether one voice alone is also a speaker
    func segments(with timeline: SpeakerTimeline, namesOne: Bool = false) -> [TranscriptionSegment] {
        let runs = numbered(with: timeline)
        let isConversation = namesOne || Set(runs.compactMap(\.speaker)).count > 1
        var last: TimeInterval = 0
        return runs.flatMap { run in
            Self.sentences(run.words).compactMap { sentence in
                let text = sentence.map(\.text).joined().trimmingCharacters(in: .whitespaces)
                guard !text.isEmpty, let first = sentence.first, let final = sentence.last else { return nil }
                let start = first.end == nil ? last : max(last, first.time), end = max(start, final.end ?? final.time)
                last = end
                let timed = sentence.compactMap { word in word.end.map { TranscriptionSegment.WordTimestamp(start: word.time, end: $0, text: word.text) } }
                return TranscriptionSegment(
                    startTime: start, endTime: end, text: text, speaker: isConversation ? run.speaker : nil,
                    words: timed.count == sentence.count ? timed : nil)
            }
        }
    }

    /// The sentences of a meeting, already in order, by turns.
    static func turns(of segments: [TranscriptionSegment], marks: [TimeInterval]) -> [Turn] {
        var turns: [Turn] = []
        var marks = marks.sorted()[...]
        for (index, segment) in segments.enumerated() {
            let isSame = turns.last.map { $0.speaker == segment.speaker } ?? false
            if !isSame { turns.append(Turn(id: turns.count, speaker: segment.speaker, text: "")) }
            let last = turns.count - 1
            if isSame { turns[last].text = WordSentenceGrouping.join([turns[last].text, segment.text]) } else { turns[last].text = segment.text }
            let start = turns[last].text.count - segment.text.count
            // The marks until the next sentence are of this one, after the word that was being said.
            let next = index + 1 < segments.count ? segments[index + 1].startTime : .infinity
            while let mark = marks.first, mark < next {
                marks.removeFirst()
                let said = (segment.words ?? []).prefix { $0.start <= mark }.map(\.text).joined().trimmingCharacters(in: .whitespaces).count
                turns[last].stars.append(start + (segment.words == nil ? segment.text.count : min(said, segment.text.count)))
            }
        }
        return turns
    }

    private func numbered(with timeline: SpeakerTimeline) -> [(speaker: Int?, words: [Word])] {
        var runs: [(speaker: Int?, words: [Word])] = []
        for word in words {
            let speaker = word.time < timeline.end ? timeline.speaker(at: word.time) : nil
            if let last = runs.last, speaker == nil || speaker == last.speaker || last.speaker == nil {
                runs[runs.count - 1] = (last.speaker ?? speaker, last.words + [word])
            } else {
                runs.append((speaker, [word]))
            }
        }
        var joined: [(speaker: Int?, words: [Word])] = []
        for (index, run) in runs.enumerated() {
            let isShort = run.words.count < Self.shortestRun && index < runs.count - 1
            if let last = joined.last, isShort || last.speaker == run.speaker {
                joined[joined.count - 1].words += run.words
            } else {
                joined.append(run)
            }
        }
        for index in joined.indices.dropLast() { (joined[index].words, joined[index + 1].words) = Self.meetAtSentence(joined[index].words, joined[index + 1].words) }
        var numbers: [Int: Int] = [:]
        return joined.map { run in
            let number = run.speaker.map { speaker -> Int in
                if numbers[speaker] == nil { numbers[speaker] = numbers.count }
                return numbers[speaker] ?? 0
            }
            return (number, run.words)
        }
    }

    /// The time of a word is not exact: when a sentence ends just beside the change of voice, the change goes there.
    private static func meetAtSentence(_ before: [Word], _ after: [Word]) -> ([Word], [Word]) {
        guard before.last?.endsSentence == false else { return (before, after) }
        if let end = after.prefix(looseWords).firstIndex(where: \.endsSentence), end + 1 < after.count {
            return (before + after[...end], Array(after[(end + 1)...]))
        }
        if let end = before.suffix(looseWords + 1).lastIndex(where: \.endsSentence) {
            return (Array(before[...end]), before[(end + 1)...] + after)
        }
        return (before, after)
    }

    /// Without a full stop, a sentence ends at a pause or when it is too long to read at once.
    private static let longPause: TimeInterval = 2.5
    private static let longestSentence = 40

    private static func sentences(_ words: [Word]) -> [[Word]] {
        var sentences: [[Word]] = []
        for word in words {
            if let last = sentences.last, let before = last.last,
               !before.endsSentence, word.time - before.time < longPause, last.count < longestSentence {
                sentences[sentences.count - 1].append(word)
            } else {
                sentences.append([word])
            }
        }
        return sentences
    }

    private static func pieces(of text: String) -> [String] {
        var pieces: [String] = []
        var isOpen = false
        for character in text {
            if WordSentenceGrouping.isCJKOrThaiOrFullWidth(character) {
                pieces.append(String(character))
                isOpen = false
            } else if character.isWhitespace {
                pieces.append(" ")
                isOpen = true
            } else if isOpen {
                pieces[pieces.count - 1].append(character)
            } else {
                pieces.append(String(character))
                isOpen = true
            }
        }
        return pieces
    }
}
