import Foundation
import NaturalLanguage

/// The name of a speaker because somebody says it, and where.
struct SpokenName: Codable, Equatable {
    let name: String
    let quote: String
    let time: TimeInterval
}

/// Puts names to the speakers with what is said in the conversation: who introduces himself, and whom the others call by
/// the name before that person answers. It would rather leave a speaker without a name than give a wrong one.
@MainActor
struct SpokenNames {
    nonisolated static let key = "names.spoken"
    /// On until the user turns it off.
    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    private struct Turn {
        let speaker: Int
        var end: TimeInterval
        var sentences: [(text: String, time: TimeInterval)]
        let start: TimeInterval
    }

    private struct Proof {
        let speaker: Int
        let name: String
        let weight: Double
        let quote: SpokenName
    }

    /// To say «I am Ana» is enough. To be called Ana, twice.
    private static let introduction = 4.0, called = 1.0, enough = 2.0
    /// How many times more than any other name, and than any other person with the same one.
    private static let margin = 2.0
    /// Whoever answers later than this may not be the one who was called.
    private static let longestWait: TimeInterval = 8

    private let isSpanish: Bool
    /// Whether the dictionary knows it in small letters: «bueno», but also «marta».
    private let isWord: (String) -> Bool
    /// People who appear in the middle of a sentence and never in small letters.
    private var properNames = Set<String>()
    private var smallWords = Set<String>()

    init(language: String, isWord: @escaping (String) -> Bool) {
        isSpanish = language.hasPrefix("es")
        self.isWord = isWord
    }

    /// For the speakers of the document that have no name yet.
    static func names(in document: Transcription) -> [String: SpokenName] {
        guard isOn, let segments = document.segments else { return [:] }
        var language = document.language
        if language == "auto" { language = NLLanguageRecognizer.dominantLanguage(for: document.text)?.rawValue ?? language }
        guard ["es", "en"].contains(String(language.prefix(2))) else { return [:] }
        let taken = document.speakerNames ?? [:]
        let present = Set(taken.values.map(key(of:)))
        let found = SpokenNames(language: language) { CorrectionFinder.isWord($0, language: language) }.names(in: segments)
        return Dictionary(uniqueKeysWithValues: found.map { ("\($0)", $1) })
            .filter { (taken[$0.key] ?? "").isEmpty && !present.contains(key(of: $0.value.name)) }
    }

    func names(in segments: [TranscriptionSegment]) -> [Int: SpokenName] {
        let turns = Self.turns(of: segments)
        let speakers = Set(turns.map(\.speaker))
        guard speakers.count > 1 else { return [:] }
        var reader = self
        reader.learn(turns.flatMap(\.sentences).map(\.text))
        return reader.names(in: turns, speakers: speakers.count)
    }

    private func names(in turns: [Turn], speakers: Int) -> [Int: SpokenName] {
        var proofs: [Proof] = []
        var calls: [Int: Set<String>] = [:]
        for (index, turn) in turns.enumerated() {
            for (position, sentence) in turn.sentences.enumerated() {
                if let name = introducedName(in: sentence.text) {
                    proofs.append(proof(of: name, by: turn.speaker, weight: Self.introduction, in: sentence))
                }
                for call in calledNames(in: sentence.text) {
                    calls[turn.speaker, default: []].insert(Self.key(of: call.name))
                    guard let other = whoIsCalled(call, at: position, of: index, in: turns) else { continue }
                    let weight = speakers == 2 ? Self.enough : Self.called
                    proofs.append(proof(of: call.name, by: other, weight: weight, in: sentence))
                }
            }
        }
        return decide(proofs, calls: calls)
    }

    private func proof(of name: String, by speaker: Int, weight: Double, in sentence: (text: String, time: TimeInterval)) -> Proof {
        Proof(speaker: speaker, name: name, weight: weight, quote: SpokenName(name: name, quote: sentence.text, time: sentence.time))
    }

    // MARK: - Decide

    private func decide(_ proofs: [Proof], calls: [Int: Set<String>]) -> [Int: SpokenName] {
        var scores: [Int: [String: Double]] = [:]
        for proof in proofs {
            let key = Self.key(of: proof.name)
            // Nobody calls himself.
            if proof.weight < Self.introduction, calls[proof.speaker]?.contains(key) == true { continue }
            scores[proof.speaker, default: [:]][key, default: 0] += proof.weight
        }
        var names: [Int: SpokenName] = [:]
        for (speaker, own) in scores {
            let ranked = own.sorted { $0.value > $1.value }
            guard let best = ranked.first, best.value >= Self.enough, ranked.count < 2 || best.value >= ranked[1].value * Self.margin else { continue }
            let rival = scores.filter { $0.key != speaker }.compactMap { $0.value[best.key] }.max() ?? 0
            guard best.value >= rival * Self.margin else { continue }
            let own = proofs.filter { $0.speaker == speaker && Self.key(of: $0.name) == best.key }
            guard let proof = own.max(by: { $0.weight < $1.weight }) else { continue }
            // «Ana García» says more than «Ana».
            let name = own.map(\.name).max { $0.count < $1.count } ?? proof.name
            names[speaker] = SpokenName(name: name, quote: proof.quote.quote, time: proof.quote.time)
        }
        return names
    }

    /// «Ana» and «Ana García» are one person.
    private static func key(of name: String) -> String {
        String(name.split(separator: " ").first ?? "").folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    // MARK: - Who is called

    private struct Call {
        let name: String
        /// «Thanks, Ana»: Ana has just spoken.
        let isThanks: Bool
    }

    private func whoIsCalled(_ call: Call, at position: Int, of index: Int, in turns: [Turn]) -> Int? {
        let turn = turns[index]
        if call.isThanks {
            guard position < 2, index > 0, turn.start - turns[index - 1].end < Self.longestWait else { return nil }
            return turns[index - 1].speaker
        }
        // The one who answers is the one who was called only when nothing else comes between.
        guard position >= turn.sentences.count - 2, index + 1 < turns.count, turns[index + 1].start - turn.end < Self.longestWait else { return nil }
        return turns[index + 1].speaker
    }

    // MARK: - Read a sentence

    private static let name = #"\p{Lu}[\p{L}’'-]*\p{Ll}(?: \p{Lu}[\p{L}’'-]*\p{Ll}){0,2}"#
    /// What may follow a name, so that «I'm Wiki mad» is not one.
    private static let nameEnds = #"(?=\s*(?:[.,;:!?…]|$)|\s+(?i:and|from|the|with|here|your|by|uh|um|speaking|y|e|de|del|el|la|desde|tu|vuestro|vuestra|encantad[oa])\b)"#
    private static let spanishIntroductions = [
        #"(?<![Nn]o )(?<![Nn]i )(?<!que )\b(?i:soy|me llamo|mi nombre es)\s+(\#(name))\#(nameEnds)"#,
        #"^(?i:aquí|os habla|te habla|les habla|le habla),?\s+(\#(name))\s*[.,!]"#,
    ].map(regex)
    private static let englishIntroductions = [
        #"\b(?i:i['’]m|i am|my name is|my name['’]s)\s+(?i:uh,? |um,? )?(\#(name))\#(nameEnds)"#,
        #"^(?i:(?:hi|hello|hey|yeah|yes)[,.]? )?(?i:this is|it['’]s)\s+(\#(name)) (?i:here|speaking)\b"#,
    ].map(regex)
    /// Said by someone who tells what another person said.
    private static let reported = regex(#"\b(?i:dijo|dice|decía|said|says|goes|like)\s*[,:]?\s*[«“"]?\s*(?i:soy|me llamo|i['’]m|i am|my name)"#)

    private static let thanks = #"(?i:muchas gracias|gracias|muy bien|perfecto|genial|estupendo|thank you very much|thank you|thanks a lot|thanks|great|good job|well done)"#
    private static let filler = #"(?i:(?:y|bueno|vale|oye|a ver|entonces|pues|hola|buenos días|buenas tardes|venga|adelante|and|so|okay|ok|well|right|hi|hello|hey|good morning|good afternoon|now|alright|um|uh)[,.]? )*"#
    private static let thanksCall = regex(#"^\#(filler)\#(thanks),?\s+(\#(name))\s*(?:[.,!?…]|$)"#)
    private static let calls = [
        #"^[¿¡]?(?i:hola|oye|adelante|venga|buenos días|buenas tardes|buenas|hi|hello|hey|go ahead|good morning|good afternoon),?\s+(\#(name))\s*[.?!…]*$"#,
        #"^[¿¡]?\#(filler)[¿¡]?(\#(name)),\s+(?!\p{Lu}[\p{L}’'-]*\p{Ll}\b(?:,| y | and ))"#,
        #"(?<!\p{Lu}\p{Ll}{1,14}),\s+(\#(name))\s*[.?!…]*$"#,
        #"(?i:opinas|crees|parece|piensas|dices|think|say|about you|to you|ahead|turno|adelante|toca)\s+(\#(name))\s*[.?!…]*$"#,
    ].map(regex)

    private static func regex(_ pattern: String) -> NSRegularExpression {
        // They are written here, so one that does not compile is a mistake of the code.
        try! NSRegularExpression(pattern: pattern)
    }

    private func introducedName(in sentence: String) -> String? {
        guard Self.reported.firstMatch(in: sentence, range: sentence.wholeRange) == nil else { return nil }
        for regex in isSpanish ? Self.spanishIntroductions : Self.englishIntroductions {
            if let name = Self.first(regex, in: sentence).flatMap({ personName($0, in: sentence, isCertain: true) }) { return name }
        }
        return nil
    }

    private func calledNames(in sentence: String) -> [Call] {
        if let name = Self.first(Self.thanksCall, in: sentence).flatMap({ personName($0, in: sentence, isCertain: true) }) { return [Call(name: name, isThanks: true)] }
        return Self.calls.lazy.compactMap { Self.first($0, in: sentence) }.compactMap { personName($0, in: sentence, isCertain: false) }.prefix(1)
            .map { Call(name: $0, isThanks: false) }
    }

    private static func first(_ regex: NSRegularExpression, in sentence: String) -> String? {
        regex.firstMatch(in: sentence, range: sentence.wholeRange).flatMap { Range($0.range(at: 1), in: sentence) }.map { String(sentence[$0]) }
    }

    // MARK: - Is it a person?

    /// Peoples, places and other words with a capital letter that follow «I'm».
    private static let notNames: Set<String> = [
        "american", "australian", "british", "canadian", "catholic", "chinese", "christian", "dutch", "english", "european", "french",
        "german", "greek", "indian", "irish", "italian", "japanese", "jewish", "mexican", "muslim", "polish", "portuguese", "russian",
        "scottish", "spanish", "swedish", "swiss", "turkish", "welsh", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday",
        "sunday", "january", "february", "april", "june", "july", "august", "september", "october", "november", "december", "god", "jesus",
        "dios", "internet", "google", "zoom", "teams", "meet", "slack", "whatsapp", "excel", "youtube", "speaker", "hablante",
        "chief", "design", "designer", "director", "directora", "doctor", "doctora", "engineer", "head", "industrial", "jefa", "jefe", "manager",
        "marketing", "product", "professor", "profesor", "profesora", "project", "responsable", "sales", "senior", "user", "ventas",
        "ah", "eh", "ehm", "em", "er", "erm", "hm", "hmm", "huh", "mm", "mmm", "nah", "oh", "ok", "okay", "oops", "sorry", "ugh", "uh", "um",
        "ups", "vale", "wow", "yeah", "yep", "yup",
    ]

    /// The words of `found` that are a name, when they are the one of a person.
    private func personName(_ found: String, in sentence: String, isCertain: Bool) -> String? {
        let words = found.split(separator: " ").map(String.init)
        guard let first = words.first, first.count > 1, !Self.notNames.contains(first.lowercased()) else { return nil }
        let kind = Self.kind(of: first, in: sentence)
        // «Omar» is also a place. Who says «I am» or is thanked is a person.
        guard kind != .organizationName, kind != .placeName || isCertain else { return nil }
        let isKnownWord = isWord(first.lowercased())
        guard !isKnownWord || !isCertain || kind == .placeName || (isPerson(first, in: sentence) && !smallWords.contains(first.lowercased())) else { return nil }
        // «Luis» at the start of a sentence could be a word, like «Bueno», unless it is a name in another place.
        guard isCertain || !isKnownWord || properNames.contains(first) else { return nil }
        return ([first] + words.dropFirst().prefix { !Self.notNames.contains($0.lowercased()) }).joined(separator: " ")
    }

    private static let inTheMiddle = regex(#"(?<=[\p{Ll}\d],? )\p{Lu}[\p{L}’'-]*\p{Ll}"#)

    private mutating func learn(_ sentences: [String]) {
        let isSeparator = { (character: Character) in !character.isLetter && !"'’-".contains(character) }
        smallWords = Set(sentences.flatMap { $0.split(whereSeparator: isSeparator).map(String.init) }.filter { $0.first?.isLowercase == true })
        for sentence in sentences {
            for match in Self.inTheMiddle.matches(in: sentence, range: sentence.wholeRange) {
                guard let range = Range(match.range, in: sentence) else { continue }
                let word = String(sentence[range])
                if !properNames.contains(word), !smallWords.contains(word.lowercased()), isPerson(word, in: sentence) { properNames.insert(word) }
            }
        }
    }

    /// The tagger misses names in some sentences and not in a plain one.
    private func isPerson(_ word: String, in sentence: String) -> Bool {
        Self.kind(of: word, in: sentence) == .personalName
            || Self.kind(of: word, in: isSpanish ? "Ayer hablé con \(word)." : "I'm \(word), from the design team.") == .personalName
    }

    private static func kind(of word: String, in sentence: String) -> NLTag? {
        let tagger = NLTagger(tagSchemes: [.nameType])
        tagger.string = sentence
        var kind: NLTag?
        tagger.enumerateTags(in: sentence.startIndex..<sentence.endIndex, unit: .word, scheme: .nameType, options: [.omitPunctuation, .omitWhitespace]) { tag, range in
            guard sentence[range] == word else { return true }
            if let tag, [.personalName, .placeName, .organizationName].contains(tag) { kind = tag }
            return false
        }
        return kind
    }

    // MARK: - Turns

    private static func turns(of segments: [TranscriptionSegment]) -> [Turn] {
        var turns: [Turn] = []
        for segment in segments.filter({ !$0.isDeleted }).sorted(by: { $0.startTime < $1.startTime }) {
            guard let speaker = segment.speaker else { continue }
            let sentences = sentences(in: segment.text).map { (text: $0, time: segment.startTime) }
            if let last = turns.last, last.speaker == speaker {
                turns[turns.count - 1].sentences += sentences
                turns[turns.count - 1].end = max(last.end, segment.endTime)
            } else {
                turns.append(Turn(speaker: speaker, end: segment.endTime, sentences: sentences, start: segment.startTime))
            }
        }
        return turns
    }

    private static func sentences(in text: String) -> [String] {
        var sentences: [String] = []
        text.enumerateSubstrings(in: text.startIndex..., options: .bySentences) { sentence, _, _, _ in
            if let sentence = sentence?.trimmingCharacters(in: .whitespacesAndNewlines), !sentence.isEmpty { sentences.append(sentence) }
        }
        return sentences
    }
}

private extension String {
    var wholeRange: NSRange { NSRange(startIndex..., in: self) }
}
