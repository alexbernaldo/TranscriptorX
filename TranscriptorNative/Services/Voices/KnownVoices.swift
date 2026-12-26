import Foundation

/// The people that the user has named, to propose their name when they sound in another recording.
/// Off until the user turns it on. Only the voices with a name are kept, in this Mac, until the user deletes them.
@MainActor
final class KnownVoices: ObservableObject {
    static let shared = KnownVoices()

    nonisolated static let key = "voices.recognise"
    /// The last recordings of a person say enough of how it sounds.
    static let maximumPrints = 10

    static var isOn: Bool { UserDefaults.standard.bool(forKey: key) }

    struct Person: Identifiable, Equatable {
        /// As it was written the last time.
        let name: String
        let prints: [VoicePrint]
        var id: String { KnownVoices.key(of: name) }
    }

    @Published private(set) var people: [Person] = []
    /// Documents already heard: who is still not saved talks too little in them.
    private var withoutVoice = Set<UUID>()

    private let database: TranscriptionDatabase
    private var lastWork: Task<Void, Never>?

    init(database: TranscriptionDatabase = .shared) {
        self.database = database
        reload()
    }

    /// «marta» and «Marta» are the same person.
    nonisolated static func key(of name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).folding(options: .caseInsensitive, locale: nil)
    }

    // MARK: - Learn

    /// After a change in the names of a document: learns the ones that the user has just given and forgets the ones that are
    /// no longer there. The rest stays as it was, so a voice that the user has deleted does not come back.
    func follow(_ document: Transcription, before old: Transcription) {
        let saved = prints(of: document)
        guard Self.isOn || !saved.isEmpty else { return }
        let known = Set(saved.map { Self.key(of: $0.name) })
        let old = Set(Self.names(in: old).values.map(Self.key))
        withoutVoice.remove(document.id)
        let new = Self.names(in: document).filter { known.contains(Self.key(of: $0.value)) || !old.contains(Self.key(of: $0.value)) }
        enqueue { await self.update(document, learning: new) }
    }

    /// Learns every name of a document from before turning this on.
    func learn(_ document: Transcription) async {
        enqueue { await self.update(document, learning: Self.names(in: document)) }
        await finishLearning()
        withoutVoice.insert(document.id)
    }

    /// The speakers of the document whose voice is saved.
    func savedSpeakers(of document: Transcription) -> Set<Int> { Set(prints(of: document).map(\.speaker)) }

    /// Whether there are names in the document whose voice is not saved and has not been looked for.
    func canLearn(_ document: Transcription) -> Bool {
        Self.isOn && !withoutVoice.contains(document.id)
            && !Set(Self.names(in: document).keys).subtracting(savedSpeakers(of: document)).isEmpty
    }

    /// Until everything that has been named is learnt.
    func finishLearning() async { await lastWork?.value }

    private func enqueue(_ work: @escaping @MainActor () async -> Void) {
        lastWork = Task { [lastWork] in
            await lastWork?.value
            await work()
        }
    }

    private func prints(of document: Transcription) -> [VoicePrint] {
        people.flatMap(\.prints).filter { $0.document == document.id }
    }

    private func update(_ document: Transcription, learning new: [Int: String]) async {
        let names = Self.names(in: document)
        let saved = prints(of: document)
        let isSaved = { (speaker: Int, name: String) in saved.contains { $0.speaker == speaker && Self.key(of: $0.name) == Self.key(of: name) } }
        database.remove(saved.filter { names[$0.speaker].map(Self.key) != Self.key(of: $0.name) })
        let missing = new.filter { !isSaved($0.key, $0.value) }
        if Self.isOn, !missing.isEmpty, let audio = document.sourceURL {
            for (speaker, voice) in await Self.listen(to: missing.keys.sorted(), in: document.segments ?? [], audio: audio) {
                guard let name = missing[speaker] else { continue }
                database.save(VoicePrint(
                    document: document.id, speaker: speaker, name: name, seconds: voice.seconds, vector: voice.vector), model: VoiceListener.model)
            }
        }
        reload()
        let old = people.flatMap { $0.prints.dropLast(Self.maximumPrints) }
        if !old.isEmpty {
            database.remove(old)
            reload()
        }
    }

    /// The names of one person: «Los demás» are several.
    static func names(in document: Transcription) -> [Int: String] {
        let several = Set(TXL.inEveryLanguage("speakers.others", "Los demás").map(key))
        var names: [Int: String] = [:]
        for (speaker, name) in document.speakerNames ?? [:] where !key(of: name).isEmpty && !several.contains(key(of: name)) {
            if let speaker = Int(speaker) { names[speaker] = name }
        }
        return names
    }

    // MARK: - Recognise

    /// A name for each speaker without one that sounds like a known person.
    func names(for document: Transcription, audio: URL?) async -> [String: String]? {
        guard Self.isOn, !people.isEmpty, let audio, let segments = document.segments else { return nil }
        let named = document.speakerNames ?? [:]
        let unnamed = Set(segments.compactMap(\.speaker)).filter { (named["\($0)"] ?? "").isEmpty }
        guard !unnamed.isEmpty else { return nil }
        let voices = await Self.listen(to: unnamed.sorted(), in: segments, audio: audio)
        let names = VoiceMatcher.names(of: voices, among: people.flatMap(\.prints), present: Set(named.values.map(Self.key)))
        AppLogger.shared.log("Voices: \(voices.count) heard, \(names.count) known", category: .transcription)
        return names.isEmpty ? nil : Dictionary(uniqueKeysWithValues: names.map { ("\($0)", $1) })
    }

    private nonisolated static func listen(to speakers: [Int], in segments: [TranscriptionSegment], audio: URL) async -> [Int: HeardVoice] {
        do {
            return try await VoiceListener.voices(of: speakers, in: segments, audio: audio)
        } catch {
            AppLogger.shared.logError(error, context: "Voices not heard", category: .transcription)
            return [:]
        }
    }

    // MARK: - Forget

    func forget(_ person: Person) {
        database.remove(person.prints)
        reload()
    }

    func forgetEveryone() {
        database.remove(people.flatMap(\.prints))
        reload()
    }

    private func reload() {
        people = Dictionary(grouping: database.voicePrints(model: VoiceListener.model)) { Self.key(of: $0.name) }.values
            .compactMap { prints in prints.last.map { Person(name: $0.name, prints: prints) } }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
