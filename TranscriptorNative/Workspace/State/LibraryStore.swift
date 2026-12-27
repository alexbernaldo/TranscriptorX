import Foundation
import Combine

/// Lightweight row model for the history list (no segments).
struct HistoryItem: Identifiable, Equatable {
    let id: UUID
    var title: String
    var createdAt: Date
    var duration: TimeInterval
    var speakerCount: Int
    var hasFavorites: Bool
    /// Only when it says something: a link, a video or a recording.
    let symbol: String?
    var language: String
    /// Who speaks, without «Yo» nor «Los demás», which say nothing in the list.
    var speakerNames: [String] = []

    init(_ t: Transcription) {
        id = t.id
        title = t.title
        createdAt = t.createdAt
        duration = t.duration
        let segments = t.segments ?? []
        let speakers = Set(segments.filter { !$0.isDeleted }.compactMap(\.speaker))
        speakerCount = speakers.count
        hasFavorites = t.isFavorite || segments.contains { $0.isFavorite && !$0.isDeleted }
        symbol = Self.symbol(of: t.sourceURL, title: t.title)
        language = t.language
        let names = t.speakerNames ?? [:]
        speakerNames = speakers.sorted().compactMap { names["\($0)"]?.nonEmpty }
            .filter { !Self.nobody.contains($0) }
            .map { $0.replacingOccurrences(of: "\n", with: " ") }
    }

    private static let nobody = TXL.inEveryLanguage("speakers.me", "Yo").union(TXL.inEveryLanguage("speakers.others", "Los demás"))

    init(id: UUID, title: String, createdAt: Date, duration: TimeInterval, speakerCount: Int, hasFavorites: Bool,
         sourceURL: URL?, language: String, speakerNames: [String] = []) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.duration = duration
        self.speakerCount = speakerCount
        self.hasFavorites = hasFavorites
        symbol = Self.symbol(of: sourceURL, title: title)
        self.language = language
        self.speakerNames = speakerNames
    }

    private static let videoExtensions: Set<String> = ["mp4", "mov", "m4v", "mkv", "webm", "avi"]
    /// How the app names its recordings, in both languages.
    private static let recordingPrefixes = ["Grabación ", "Recording "]

    private static func symbol(of source: URL?, title: String) -> String? {
        if let source, !source.isFileURL { return "link" }
        if recordingPrefixes.contains(where: title.hasPrefix) { return "mic" }
        return source.map { videoExtensions.contains($0.pathExtension.lowercased()) } == true ? "film" : nil
    }

    var isTranscribed: Bool { language != Transcription.noLanguage }

    /// «Marta, Luis +1» or «3 hablantes».
    private var people: String? {
        guard speakerCount > 0 else { return nil }
        guard !speakerNames.isEmpty else { return TXL.n("history.speakers", "%d hablante", "%d hablantes", speakerCount) }
        let shown = speakerNames.prefix(2)
        let others = speakerCount - shown.count
        return shown.joined(separator: ", ") + (others > 0 ? " +\(others)" : "")
    }

    /// «10:42 · 42 min · Marta, Luis +1»: the group already says the day.
    var metadataLine: String {
        var parts = [TXFormat.shortMoment(createdAt)]
        if duration > 0 { parts.append(TXFormat.shortDuration(duration)) }
        if let people { parts.append(people) }
        if !isTranscribed { parts.append(TXL.t("history.notTranscribed", "Sin transcribir")) }
        return parts.joined(separator: " · ")
    }

    /// «Entrevista con Marta, 12 de octubre, 42 minutos, 3 hablantes»
    var accessibilityLabel: String {
        var parts = [title, TXFormat.spokenDate(createdAt)]
        if duration > 0 { parts.append(TXFormat.spokenDuration(duration)) }
        if speakerCount > 0 { parts.append(TXL.n("history.speakers", "%d hablante", "%d hablantes", speakerCount)) }
        parts += speakerNames
        if !isTranscribed { parts.append(TXL.t("history.notTranscribed", "Sin transcribir")) }
        return parts.joined(separator: ", ")
    }
}

struct HistorySection: Identifiable, Equatable {
    let id: String
    let title: String
    let items: [HistoryItem]
}

struct SearchHit: Identifiable, Equatable {
    let id: UUID
    let item: HistoryItem
    /// Two-line excerpt and the ranges of the matches inside it.
    let snippet: String
    let matchRanges: [Range<String.Index>]
    let matchCount: Int
    /// The person who was looked for, when he speaks in it.
    var speaker: String?
}

struct SearchResults: Equatable {
    let query: String
    let hits: [SearchHit]
    var totalMatches: Int { hits.reduce(0) { $0 + $1.matchCount } }
}

struct TrashItem: Identifiable, Equatable {
    let id: UUID
    let title: String
    let deletedAt: Date
    let retentionDays: Int

    var daysLeft: Int {
        let purgeDate = deletedAt.addingTimeInterval(TimeInterval(retentionDays) * 86_400)
        return max(0, Int(ceil(purgeDate.timeIntervalSinceNow / 86_400)))
    }
}

/// History, search and Recently Deleted. Loads off the main thread (spec: never block the UI).
@MainActor
final class LibraryStore: ObservableObject {
    static let shared = LibraryStore()

    enum LoadState: Equatable {
        case loading
        /// First launch after updating from a version with transcriptions.json.
        case migrating
        case ready
    }

    @Published private(set) var state: LoadState = .loading
    @Published private(set) var items: [HistoryItem] = []
    @Published private(set) var sections: [HistorySection] = []
    @Published private(set) var trash: [TrashItem] = []
    @Published private(set) var searchResults: SearchResults?
    @Published private(set) var isSearching = false
    @Published var query: String = "" {
        didSet { scheduleSearch() }
    }
    /// Set once per launch when the legacy JSON was migrated (or failed to).
    @Published private(set) var migrationOutcome: TranscriptionDatabase.MigrationOutcome = .none

    /// A document whose content has changed outside the editor.
    let documentChanged = PassthroughSubject<UUID, Never>()

    /// The last documents used, the most recent at the end.
    private var recent: [Transcription] = []
    private static let recentLimit = 8
    private var reloadNumber = 0
    /// Saved while the list was being read: the list may have an older version.
    private var savedMeanwhile: Set<UUID> = []
    private var searchTask: Task<Void, Never>?
    private var observer: Any?
    private let storage = TranscriptionStorage.shared

    private init() {
        if TranscriptionDatabase.needsLegacyMigration { state = .migrating }
        observer = NotificationCenter.default.addObserver(
            forName: .transcriptionsDidChange, object: nil, queue: .main
        ) { [weak self] notification in
            let ids = notification.userInfo?[TranscriptionStorage.changedIds] as? [UUID]
            Task { @MainActor in self?.contentChanged(ids) }
        }
        reload()
        Task.detached(priority: .utility) { [storage] in
            if storage.completeOldRows() { await MainActor.run { self.reload() } }
        }
    }

    // MARK: Loading

    func reload() {
        let storage = self.storage
        reloadNumber += 1
        savedMeanwhile = []
        let number = reloadNumber
        Task.detached(priority: .userInitiated) {
            DocumentSaver.shared.flush()
            let items = storage.loadItems()
            let trash = storage.loadTrash()
            let outcome = storage.migrationOutcome
            await MainActor.run {
                guard number == self.reloadNumber else { return }
                self.apply(items, trash: trash)
                if self.state != .ready {
                    self.state = .ready
                    self.migrationOutcome = outcome
                }
            }
        }
    }

    private func contentChanged(_ ids: [UUID]?) {
        if let ids { recent.removeAll { ids.contains($0.id) } } else { recent = [] }
        reload()
        ids?.forEach(documentChanged.send)
    }

    func retryMigration() {
        state = TranscriptionDatabase.needsLegacyMigration ? .migrating : .loading
        reload()
    }

    private func apply(_ rows: [HistoryItem], trash rowsInTrash: [(id: UUID, title: String, deletedAt: Date)]) {
        let newer = items.filter { savedMeanwhile.contains($0.id) }
        let updated = (rows.filter { !savedMeanwhile.contains($0.id) } + newer).sorted { $0.createdAt > $1.createdAt }
        if updated != items {
            items = updated
            sections = Self.group(items)
        }
        let retention = UserDefaults.standard.object(forKey: "trashRetentionDays") as? Int ?? 30
        trash = rowsInTrash.map { TrashItem(id: $0.id, title: $0.title, deletedAt: $0.deletedAt, retentionDays: retention) }
        if !query.isEmpty { scheduleSearch(immediate: true) }
    }

    /// Hoy, Ayer, Últimos 7 días, then month and year (spec 4.2).
    static func group(_ items: [HistoryItem], now: Date = Date(), calendar: Calendar = .current) -> [HistorySection] {
        var buckets: [(key: String, title: String, items: [HistoryItem])] = []
        func append(_ key: String, _ title: String, _ item: HistoryItem) {
            if let i = buckets.firstIndex(where: { $0.key == key }) { buckets[i].items.append(item) }
            else { buckets.append((key, title, [item])) }
        }
        let startToday = calendar.startOfDay(for: now)
        let startYesterday = calendar.date(byAdding: .day, value: -1, to: startToday)!
        let startWeek = calendar.date(byAdding: .day, value: -7, to: startToday)!
        for item in items.sorted(by: { $0.createdAt > $1.createdAt }) {
            if item.createdAt >= startToday {
                append("today", TXL.t("history.group.today", "Hoy"), item)
            } else if item.createdAt >= startYesterday {
                append("yesterday", TXL.t("history.group.yesterday", "Ayer"), item)
            } else if item.createdAt >= startWeek {
                append("week", TXL.t("history.group.week", "Últimos 7 días"), item)
            } else {
                let comps = calendar.dateComponents([.year, .month], from: item.createdAt)
                append("m\(comps.year ?? 0)-\(comps.month ?? 0)", TXFormat.monthYear(item.createdAt), item)
            }
        }
        return buckets.map { HistorySection(id: $0.key, title: $0.title, items: $0.items) }
    }

    // MARK: Documents

    /// The document, read from the history if it was not used lately; nil when it is not in the active history.
    func document(_ id: UUID) -> Transcription? {
        guard contains(id) else { return nil }
        let document = DocumentSaver.shared.pending(id) ?? recent.first { $0.id == id } ?? storage.find(id: id)
        if let document { remember(document) }
        return document
    }

    /// The same without stopping the interface, for many documents in a row.
    func loadDocument(_ id: UUID) async -> Transcription? {
        guard contains(id) else { return nil }
        if let document = DocumentSaver.shared.pending(id) ?? recent.first(where: { $0.id == id }) { return document }
        let storage = self.storage
        return await Task.detached(priority: .userInitiated) { storage.find(id: id) }.value
    }

    func contains(_ id: UUID) -> Bool { item(id) != nil }

    func item(_ id: UUID) -> HistoryItem? { items.first { $0.id == id } }

    private func remember(_ document: Transcription) {
        recent.removeAll { $0.id == document.id }
        recent.append(document)
        if recent.count > Self.recentLimit { recent.removeFirst() }
    }

    /// Editor saves update the in-memory list without reloading everything.
    func didSave(_ t: Transcription) {
        remember(t)
        savedMeanwhile.insert(t.id)
        let item = HistoryItem(t)
        if let i = items.firstIndex(where: { $0.id == t.id }) {
            guard items[i] != item else { return }
            items[i] = item
        } else {
            items.insert(item, at: 0)
        }
        sections = Self.group(items)
    }

    // MARK: Recently Deleted

    func moveToTrash(_ ids: [UUID]) {
        let storage = self.storage
        Task.detached { ids.forEach { storage.deleteTranscription(id: $0) } }
    }

    func restore(_ ids: [UUID]) {
        let storage = self.storage
        Task.detached { ids.forEach { storage.restoreTranscription(id: $0) } }
    }

    // MARK: People

    /// Everyone with a name in the history, first the ones who appear the most.
    var peopleNames: [String] {
        var times: [String: Int] = [:]
        for name in items.flatMap(\.speakerNames) { times[name, default: 0] += 1 }
        return times.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.map(\.key)
    }

    /// The documents in which someone called like this speaks.
    nonisolated static func items(_ items: [HistoryItem], with person: String) -> [(item: HistoryItem, name: String)] {
        items.compactMap { item in
            item.speakerNames.first { name in
                name.range(of: person, options: [.caseInsensitive, .diacriticInsensitive]).map { range in
                    range.lowerBound == name.startIndex || !name[name.index(before: range.lowerBound)].isLetter
                } ?? false
            }.map { (item, $0) }
        }
    }

    // MARK: Search (FTS5 with the same look for the fallback, spec 6.13)

    private func scheduleSearch(immediate: Bool = false) {
        searchTask?.cancel()
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        // One letter is in every document; one ideogram is a word.
        guard q.count > 1 || q.first?.isASCII == false else {
            searchResults = nil
            isSearching = false
            return
        }
        isSearching = true
        let storage = self.storage
        let speaking = Self.items(items, with: q)
        searchTask = Task { [weak self] in
            if !immediate { try? await Task.sleep(nanoseconds: 120_000_000) }
            guard !Task.isCancelled else { return }
            let search = Task.detached(priority: .userInitiated) {
                DocumentSaver.shared.flush()
                var hits: [SearchHit] = []
                for found in storage.searchTranscriptions(matching: q) {
                    // The first letters are in every document: the next key stops their search.
                    guard !Task.isCancelled else { return hits }
                    let (snippet, ranges, count) = LibraryStore.excerpt(text: found.text, title: found.item.title, query: q)
                    hits.append(SearchHit(id: found.item.id, item: found.item, snippet: snippet, matchRanges: ranges, matchCount: count))
                }
                // Whoever looks for a person wants first the ones in which that person speaks.
                let people = speaking.map { LibraryStore.hit($0.item, speaking: $0.name, query: q, count: hits.first { [id = $0.item.id] in $0.id == id }?.matchCount ?? 1) }
                let ids = Set(people.map(\.id))
                return people + hits.filter { !ids.contains($0.id) }.sorted { $0.matchCount > $1.matchCount }
            }
            let hits = await withTaskCancellationHandler { await search.value } onCancel: { search.cancel() }
            guard !Task.isCancelled, let self else { return }
            self.searchResults = SearchResults(query: q, hits: hits)
            self.isSearching = false
        }
    }

    /// «Habla Marta · 10:42 · 42 min»
    private nonisolated static func hit(_ item: HistoryItem, speaking name: String, query: String, count: Int) -> SearchHit {
        let snippet = TXL.f("search.speaks", "Habla %@", name) + " · " + item.metadataLine
        let range = snippet.range(of: query, options: [.caseInsensitive, .diacriticInsensitive])
        return SearchHit(id: item.id, item: item, snippet: snippet, matchRanges: range.map { [$0] } ?? [], matchCount: count, speaker: name)
    }

    /// Excerpt around the first match (≈ two lines) and the number of matches in title + text.
    nonisolated static func excerpt(text: String, title: String, query: String) -> (String, [Range<String.Index>], Int) {
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        func count(in s: String) -> Int {
            var n = 0
            var range = s.startIndex..<s.endIndex
            while let r = s.range(of: query, options: options, range: range) {
                n += 1
                range = r.upperBound..<s.endIndex
            }
            return n
        }
        let total = count(in: text) + count(in: title)
        guard let first = text.range(of: query, options: options) else {
            return (String(text.prefix(140)), [], max(total, 1))
        }
        let start = text.index(first.lowerBound, offsetBy: -50, limitedBy: text.startIndex) ?? text.startIndex
        let end = text.index(first.upperBound, offsetBy: 110, limitedBy: text.endIndex) ?? text.endIndex
        var snippet = String(text[start..<end]).replacingOccurrences(of: "\n", with: " ")
        if start > text.startIndex { snippet = "…" + snippet }
        if end < text.endIndex { snippet += "…" }
        var ranges: [Range<String.Index>] = []
        var range = snippet.startIndex..<snippet.endIndex
        while let r = snippet.range(of: query, options: options, range: range) {
            ranges.append(r)
            range = r.upperBound..<snippet.endIndex
        }
        return (snippet, ranges, max(total, 1))
    }
}
