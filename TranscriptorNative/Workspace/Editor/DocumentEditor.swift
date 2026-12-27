import SwiftUI
import Combine

/// The segment that sounds. Apart from the editor, so that the document is not redrawn when it changes.
@MainActor
final class PlayingSegment: ObservableObject {
    @Published fileprivate(set) var id: UUID?
}

/// The word that sounds, inside its segment. Only the text of the row that sounds follows it.
@MainActor
final class ActiveWord: ObservableObject {
    /// For the rows that do not sound.
    static let none = ActiveWord()
    @Published var index: Int?
}

/// State and operations of the open document (spec 7). One instance per open document,
/// owned by `DocumentSession`; views never create services or reload the document.
@MainActor
final class DocumentEditor: ObservableObject {

    enum Mode: Equatable {
        case reading
        case editing(UUID)
    }

    struct FindState: Equatable {
        var query = ""
        var replacement = ""
        var showReplace = false
        var caseSensitive = false
        var wholeWord = false
        var current = 0
    }

    // MARK: Published state

    @Published private(set) var document: Transcription
    /// Non-deleted segments in order (the editor never shows soft-deleted ones).
    @Published private(set) var visible: [TranscriptionSegment] = []
    /// `visible` as the list shows it.
    private(set) var rows: [Row] = []
    private var positions: [UUID: Int] = [:]
    private var cachedParagraphs: [Bool: [TextParagraph]] = [:]
    /// Who talks and when, for the player.
    private(set) var turnRuns: [TurnRun] = []
    private(set) var turnMarks = TurnMapMarks()
    private(set) var speakerStats: [Int: SpeakerStats] = [:]
    @Published private(set) var mode: Mode = .reading
    @Published var selection: Set<UUID> = []
    /// Only for what is chosen with the keyboard or a menu: a click needs no box.
    @Published private(set) var showsSelection = false
    @Published private(set) var anchor: UUID? {
        // A new anchor starts a new ⇧↑/⇧↓ extension.
        didSet { lastExtended = nil }
    }
    @Published var favoritesOnly = false {
        didSet { rebuildVisible() }
    }
    @Published var find: FindState? {
        didSet { if find?.query != oldValue?.query || find?.caseSensitive != oldValue?.caseSensitive || find?.wholeWord != oldValue?.wholeWord { recomputeMatches() } }
    }
    @Published private(set) var matches: [EditorOperations.Match] = []
    private(set) var matchesBySegment: [UUID: [EditorOperations.Match]] = [:]
    /// Follow playback (on by default). Suspended when the user navigates (spec 7.7).
    @Published var followPlayback = true
    let playing = PlayingSegment()
    let activeWord = ActiveWord()
    var playingSegmentId: UUID? { playing.id }
    /// The words of the segment that sounds, if they still match its text.
    private var trackedWords: (segment: UUID, words: [TranscriptionSegment.WordTimestamp])?
    /// Segments whose start was estimated after a split without word timestamps («≈»).
    @Published private(set) var estimatedStarts: Set<UUID> = []
    /// Segments whose last save failed (error icon in the margin).
    @Published private(set) var failedSaves: Set<UUID> = []
    private var underlining: Task<Void, Never>?
    /// Timestamp that flashes once after applying new times.
    @Published private(set) var flashTimestamp: UUID?
    /// The sentence of a mark, underlined for a moment to see where it is.
    @Published private(set) var underlined: UUID?
    /// Scroll requests for the view (segment id + anchor).
    @Published var scrollRequest: ScrollRequest?
    @Published private(set) var selectedSpeaker: Int?
    @Published private(set) var isListeningToVoices = false
    /// «¿Quién es quién?» is open.
    @Published var isNaming = false
    /// How much is done of separating the voices again; nil when it is not being done.
    @Published private(set) var separation: Double?
    private var separating: Task<Void, Never>?
    /// More pieces that sound like the person that the user has just put in one.
    @Published private(set) var similarPieces: SimilarPieces?

    struct SimilarPieces: Equatable {
        let speaker: Int
        let ids: Set<UUID>
    }
    /// The other version (clean or literal) is being transcribed.
    @Published private(set) var isTranscribingAlternate = false

    struct Row: Identifiable, Equatable {
        let segment: TranscriptionSegment
        let isFirst: Bool
        /// Someone else starts to speak.
        let startsTurn: Bool
        var id: UUID { segment.id }
    }

    struct SpeakerStats: Equatable {
        var segments = 0
        var seconds: TimeInterval = 0
        /// Part of all the time with someone talking.
        var share = 0.0
    }

    struct ScrollRequest: Equatable {
        let id: UUID
        let anchor: UnitPoint
        let animated: Bool
        let token = UUID()
    }

    weak var undoManager: UndoManager?
    private var cancellables = Set<AnyCancellable>()
    private let storage = TranscriptionStorage.shared
    private let playback = PlaybackController.shared

    var id: UUID { document.id }
    var isEditing: Bool { if case .editing = mode { return true }; return false }
    var editingId: UUID? { if case .editing(let id) = mode { return id }; return nil }
    var hasSegments: Bool { !(document.segments ?? []).isEmpty }
    var hasWordTimestamps: Bool { (document.segments ?? []).contains { $0.words?.isEmpty == false } }

    var speakers: [Int] { speakerStats.keys.sorted() }

    init(document: Transcription) {
        self.document = document
        rebuildVisible()
        playback.clock.$time
            .removeDuplicates()
            .sink { [weak self] in self?.trackPlayback(at: $0) }
            .store(in: &cancellables)
    }

    // MARK: Lookups

    func segment(_ id: UUID) -> TranscriptionSegment? { index(of: id).map { visible[$0] } }
    func index(of id: UUID) -> Int? { positions[id] }

    func speakerName(_ index: Int) -> String {
        if let name = document.speakerNames?["\(index)"], !name.isEmpty { return name }
        return TXL.f("speaker.default", "Hablante %d", index + 1)
    }

    func segmentCount(for speaker: Int) -> Int {
        speakerStats[speaker]?.segments ?? 0
    }

    var hasUnnamedSpeakers: Bool {
        speakers.contains { (document.speakerNames?["\($0)"] ?? "").isEmpty }
    }

    private func rebuildVisible() {
        let all = (document.segments ?? []).filter { !$0.isDeleted }
        let shown = favoritesOnly ? all.filter(\.isFavorite) : all
        rows = shown.enumerated().map { index, segment in
            Row(segment: segment, isFirst: index == 0,
                startsTurn: segment.speaker != nil && (index == 0 || segment.speaker != shown[index - 1].speaker))
        }
        positions = Dictionary(shown.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        trackedWords = nil
        cachedParagraphs = [:]
        turnRuns = TurnRunBuilder.runs(from: all)
        turnMarks.gaps = (document.unheardSpans ?? []).map { $0.start...max($0.start, $0.end) }
        turnMarks.favorites = all.filter(\.isFavorite).map(\.startTime)
        speakerStats = Self.stats(of: all)
        hasDoubtfulWords = shown.contains { !DoubtfulWords.indices(in: $0).isEmpty }
        visible = shown
        recomputeMatches()
    }

    /// The text without times: one paragraph, or one for each turn when there are speakers.
    func paragraphs(isSplit: Bool) -> [TextParagraph] {
        if let cached = cachedParagraphs[isSplit] { return cached }
        let breaks = isSplit ? ParagraphBreaks.breakIDs(for: visible, language: document.language) : []
        var groups: [[TranscriptionSegment]] = []
        for row in rows {
            if row.isFirst || row.startsTurn || breaks.contains(row.id) { groups.append([]) }
            groups[groups.count - 1].append(row.segment)
        }
        var speaker: Int?
        let paragraphs = groups.map { segments in
            defer { speaker = segments[0].speaker }
            return TextParagraph(segments: segments, showsSpeaker: segments[0].speaker != nil && segments[0].speaker != speaker)
        }
        cachedParagraphs[isSplit] = paragraphs
        return paragraphs
    }

    /// The whole text, as it is shown.
    func textToCopy(_ display: TranslationDisplay = .original) -> String {
        let defaults = UserDefaults.standard
        var language: String?
        if case .translated(let code) = display { language = code }
        guard hasSegments else { return language.flatMap { document.fullTextTranslations?[$0] } ?? document.text }
        func text(_ segment: TranscriptionSegment) -> String {
            if case .bilingual(let code) = display, let translation = segment.translations?[code], !translation.isEmpty {
                return segment.text + "\n" + translation
            }
            return language.flatMap { segment.translations?[$0] } ?? segment.text
        }
        guard DocumentFormat.showsTimes(defaults) else {
            return paragraphs(isSplit: defaults.bool(forKey: DocumentFormat.splitKey)).map { paragraph in
                let name = paragraph.showsSpeaker ? paragraph.speaker.map { speakerName($0) + ": " } ?? "" : ""
                return name + TextParagraph(segments: paragraph.segments, showsSpeaker: false, text: text).text
            }.joined(separator: "\n\n")
        }
        return rows.map { row in
            let name = row.startsTurn ? row.segment.speaker.map { (row.isFirst ? "" : "\n") + speakerName($0) + "\n" } ?? "" : ""
            return name + "[" + TXFormat.timestamp(row.segment.startTime, documentDuration: documentDuration) + "] " + text(row.segment)
        }.joined(separator: "\n")
    }

    private static func stats(of segments: [TranscriptionSegment]) -> [Int: SpeakerStats] {
        var stats: [Int: SpeakerStats] = [:]
        for segment in segments {
            guard let speaker = segment.speaker else { continue }
            stats[speaker, default: SpeakerStats()].segments += 1
            stats[speaker]?.seconds += max(0, segment.endTime - segment.startTime)
        }
        let total = stats.values.reduce(0) { $0 + $1.seconds }
        guard total > 0 else { return stats }
        return stats.mapValues { SpeakerStats(segments: $0.segments, seconds: $0.seconds, share: $0.seconds / total) }
    }

    // MARK: Selection and navigation (Reading mode)

    func select(_ id: UUID, extend: Bool = false, toggle: Bool = false, isShown: Bool = true) {
        showsSelection = isShown
        if toggle {
            if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
            anchor = id
            return
        }
        if extend, let anchor, let a = index(of: anchor), let b = index(of: id) {
            selection = Set(visible[min(a, b)...max(a, b)].map(\.id))
        } else {
            selection = [id]
            anchor = id
        }
    }

    var primarySelection: UUID? {
        if let editingId { return editingId }
        if let anchor, selection.contains(anchor) { return anchor }
        return visible.first { selection.contains($0.id) }?.id
    }

    /// ↑/↓ and ⇧↑/⇧↓. Moving with arrows suspends playback following when audio plays.
    func moveSelection(_ delta: Int, extend: Bool) {
        guard !visible.isEmpty else { return }
        // ⇧↑/⇧↓ continue from the last extended end, or start at the selection.
        let current = ((extend ? lastExtended : nil) ?? primarySelection).flatMap { index(of: $0) }
        let next = current.map { min(max($0 + delta, 0), visible.count - 1) } ?? (delta > 0 ? 0 : visible.count - 1)
        let id = visible[next].id
        if extend {
            lastExtended = id
            if let anchor, let a = index(of: anchor) {
                selection = Set(visible[min(a, next)...max(a, next)].map(\.id))
            } else {
                select(id)
                lastExtended = id
            }
        } else {
            lastExtended = nil
            select(id)
        }
        userNavigated()
        scrollRequest = ScrollRequest(id: id, anchor: .center, animated: false)
    }
    private var lastExtended: UUID?

    /// The user scrolled or moved with the keyboard while audio plays.
    func userNavigated() {
        if playback.isPlaying { followPlayback = false }
    }

    func resumeFollowing() {
        followPlayback = true
        if let id = playingSegmentId { scrollRequest = ScrollRequest(id: id, anchor: UnitPoint(x: 0.5, y: 0.35), animated: true) }
    }

    /// Click on a word in Reading mode: selects the segment and moves the audio there.
    func clicked(segment id: UUID, wordIndex: Int?) {
        select(id, isShown: false)
        guard let seg = segment(id) else { return }
        if let wordIndex, let words = seg.words, wordIndex < words.count, EditorOperations.wordsMatch(words, text: seg.text) {
            playback.seek(to: words[wordIndex].start)
        } else {
            playback.seek(to: seg.startTime)
        }
    }

    /// Click on a timestamp: moves playback without changing its state; reactivates following.
    func clickedTimestamp(_ id: UUID) {
        guard let seg = segment(id) else { return }
        playback.seek(to: seg.startTime)
        followPlayback = true
    }

    /// Click on the map of the player: the text goes there too, unless the reader is somewhere else.
    func seek(to time: TimeInterval) {
        if let gap = turnMarks.gaps.first(where: { $0.contains(time) }) { return goToGap(gap) }
        playback.seek(to: time)
        guard followPlayback, let index = EditorOperations.segmentIndex(at: time, in: visible) else { return }
        scrollRequest = ScrollRequest(id: visible[index].id, anchor: UnitPoint(x: 0.5, y: 0.35), animated: false)
    }

    /// Plays from the speech without text, and shows the segment that comes after it.
    func goToGap(_ gap: ClosedRange<TimeInterval>) {
        playback.seek(to: gap.lowerBound)
        guard let next = visible.first(where: { $0.startTime >= gap.upperBound - 0.5 }) ?? visible.last else { return }
        scrollRequest = ScrollRequest(id: next.id, anchor: .center, animated: true)
    }

    func go(toMark time: TimeInterval) {
        playback.seek(to: time)
        guard let index = document.segmentIndex(at: time), let id = document.segments?[index].id else { return }
        if !visible.contains(where: { $0.id == id }) { favoritesOnly = false }
        scrollRequest = ScrollRequest(id: id, anchor: UnitPoint(x: 0.5, y: 0.35), animated: true)
        underlined = nil
        underlining?.cancel()
        underlining = Task { [weak self] in
            // When the text has arrived.
            try? await Task.sleep(for: .seconds(0.35))
            guard !Task.isCancelled else { return }
            self?.underlined = id
            try? await Task.sleep(for: .seconds(0.5))
            if !Task.isCancelled { self?.underlined = nil }
        }
    }

    func remove(mark: TimeInterval) {
        mutate(actionName: TXL.t("marks.remove", "Quitar la marca")) { doc in
            doc.marks?.removeAll { $0 == mark }
            guard let index = doc.segmentIndex(at: mark), !(doc.marks ?? []).contains(where: { doc.segmentIndex(at: $0) == index }) else { return }
            doc.segments?[index].isFavorite = false
        }
    }

    func turnLabel(at time: TimeInterval) -> TurnMapLabel? {
        let clock = TXFormat.timestamp(time, documentDuration: documentDuration)
        if turnMarks.gaps.contains(where: { $0.contains(time) }) {
            return TurnMapLabel(time: clock, speaker: nil, name: nil, text: TXL.t("player.gap", "Voz sin transcribir"))
        }
        guard let index = EditorOperations.segmentIndex(at: time, in: visible) else { return nil }
        let segment = visible[index]
        return TurnMapLabel(time: clock, speaker: segment.speaker, name: segment.speaker.map(speakerName),
                            text: segment.text.split(separator: " ").prefix(8).joined(separator: " "))
    }

    func nextFavorite(_ forward: Bool) {
        let favorites = visible.filter(\.isFavorite)
        guard !favorites.isEmpty else { return }
        let current = primarySelection.flatMap { index(of: $0) } ?? (forward ? -1 : visible.count)
        let target = forward
            ? favorites.first { index(of: $0.id)! > current } ?? favorites.first!
            : favorites.last { index(of: $0.id)! < current } ?? favorites.last!
        select(target.id)
        scrollRequest = ScrollRequest(id: target.id, anchor: .center, animated: false)
    }

    /// Selects the next segment with doubtful words and moves the audio there.
    func nextDoubtful() {
        let current = primarySelection.flatMap { index(of: $0) } ?? -1
        let order = Array(visible[(current + 1)...]) + Array(visible[..<(current + 1)])
        guard let target = order.first(where: { !DoubtfulWords.indices(in: $0).isEmpty }),
              let word = DoubtfulWords.indices(in: target).first else { return }
        select(target.id)
        playback.seek(to: target.words?[word].start ?? target.startTime)
        scrollRequest = ScrollRequest(id: target.id, anchor: .center, animated: false)
    }

    private(set) var hasDoubtfulWords = false

    func jumpToSpeaker(_ speaker: Int, forward: Bool) {
        selectedSpeaker = speaker
        let segs = visible.filter { $0.speaker == speaker }
        guard !segs.isEmpty else { return }
        let current = primarySelection.flatMap { index(of: $0) } ?? (forward ? -1 : visible.count)
        let target = forward
            ? segs.first { index(of: $0.id)! > current } ?? segs.first!
            : segs.last { index(of: $0.id)! < current } ?? segs.last!
        select(target.id)
        scrollRequest = ScrollRequest(id: target.id, anchor: .center, animated: false)
    }

    func selectSpeaker(_ speaker: Int?) { selectedSpeaker = speaker }

    // MARK: Editing mode (spec 7.6)

    func beginEditing(_ id: UUID) {
        guard segment(id) != nil else { return }
        if let current = editingId, current != id { return }
        selection = [id]
        showsSelection = false
        anchor = id
        mode = .editing(id)
    }

    /// Ends editing and saves (Esc or click outside). Returns true if text changed.
    @discardableResult
    func commitEditing(_ id: UUID, text: String) -> Bool {
        guard editingId == id else { return false }
        mode = .reading
        guard let idx = documentIndex(of: id) else { return false }
        let old = document.segments![idx]
        let updated = EditorOperations.applyTextEdit(old, newText: text)
        guard updated.text != old.text else { return false }
        mutate(actionName: TXL.t("undo.editText", "Editar texto")) { doc in
            doc.segments![idx] = updated
        }
        VocabularySuggestions.offer(VocabularySuggestions.terms(from: old.text, to: updated.text, language: document.language))
        return true
    }

    /// ⌘Return: save and open the next segment in editing.
    func commitAndEditNext(_ id: UUID, text: String) {
        guard editingId == id, let i = index(of: id) else { return }
        commitEditing(id, text: text)
        if i + 1 < visible.count {
            let next = visible[i + 1].id
            beginEditing(next)
            scrollRequest = ScrollRequest(id: next, anchor: .center, animated: false)
        }
    }

    /// ⌥↑/⌥↓ at the edge of the segment while editing.
    func commitAndMove(_ id: UUID, text: String, delta: Int) {
        guard editingId == id, let i = index(of: id) else { return }
        commitEditing(id, text: text)
        let target = i + delta
        guard visible.indices.contains(target) else { return }
        beginEditing(visible[target].id)
        scrollRequest = ScrollRequest(id: visible[target].id, anchor: .center, animated: false)
    }

    // MARK: Structure operations

    /// ⌥Return in Editing: splits at the cursor. `utf16Offset` is the NSTextView location
    /// (UTF-16), converted to a character offset so accented text splits where the cursor is.
    func splitEditing(_ id: UUID, text: String, at utf16Offset: Int) {
        guard editingId == id, let idx = documentIndex(of: id) else { return }
        let offset = EditorOperations.characterOffset(utf16Offset: utf16Offset, in: text)
        // Split the text exactly as edited; words survive only if the edit kept them.
        let original = document.segments![idx]
        var source = original.withText(text)
        if let words = original.words, !EditorOperations.wordsMatch(words, text: text) { source.words = nil }
        guard let result = EditorOperations.split(source, atCharacterOffset: offset) else { return }
        mode = .reading
        mutate(actionName: TXL.t("undo.split", "Dividir segmento")) { doc in
            doc.segments![idx] = result.left
            doc.segments!.insert(result.right, at: idx + 1)
        }
        if result.estimated { estimatedStarts.insert(result.right.id) }
        selection = [result.right.id]
        anchor = result.right.id
        let time = TXFormat.timestamp(result.right.startTime, documentDuration: documentDuration)
        WorkspaceState.shared.showToast(ToastItem(icon: .success,
            text: TXL.f("toast.split", "Segmento dividido en %@", time),
            actionTitle: TXL.t("common.undo", "Deshacer"),
            action: { [weak self] in self?.undoManager?.undo() }))
    }

    var canMergeSelection: Bool {
        EditorOperations.areConsecutive(selection, in: visible)
    }

    /// Whether merging needs the different-speakers confirmation.
    var mergeNeedsConfirmation: Bool { EditorOperations.hasMixedSpeakers(selection, in: visible) }

    func mergeSelection() {
        guard canMergeSelection else { return }
        let ordered = visible.filter { selection.contains($0.id) }
        guard let merged = EditorOperations.merge(ordered), let firstIdx = documentIndex(of: ordered[0].id) else { return }
        let removeIds = Set(ordered.dropFirst().map(\.id))
        mutate(actionName: TXL.t("undo.merge", "Unir segmentos")) { doc in
            doc.segments![firstIdx] = merged
            doc.segments!.removeAll { removeIds.contains($0.id) }
        }
        selection = [merged.id]
        anchor = merged.id
    }

    func mergeWithNext(_ id: UUID) {
        guard let i = index(of: id), i + 1 < visible.count else { return }
        selection = [id, visible[i + 1].id]
        mergeSelection()
    }

    func setTimes(_ id: UUID, start: TimeInterval, end: TimeInterval) {
        guard let idx = documentIndex(of: id) else { return }
        mutate(actionName: TXL.t("undo.times", "Ajustar tiempos")) { doc in
            doc.segments![idx].startTime = start
            doc.segments![idx].endTime = end
        }
        estimatedStarts.remove(id)
        flashTimestamp = id
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            if self?.flashTimestamp == id { self?.flashTimestamp = nil }
        }
    }

    func neighbours(of id: UUID) -> (previous: TranscriptionSegment?, next: TranscriptionSegment?) {
        let all = (document.segments ?? []).filter { !$0.isDeleted }
        guard let i = all.firstIndex(where: { $0.id == id }) else { return (nil, nil) }
        return (i > 0 ? all[i - 1] : nil, i + 1 < all.count ? all[i + 1] : nil)
    }

    /// ⌘D: on the edited segment or the selection.
    func toggleFavorite(_ ids: Set<UUID>? = nil) {
        let targets = ids ?? (editingId.map { [$0] } ?? selection)
        guard !targets.isEmpty else { return }
        let allFavorite = visible.filter { targets.contains($0.id) }.allSatisfy(\.isFavorite)
        mutate(actionName: TXL.t("undo.favorite", "Favorito")) { doc in
            for i in doc.segments!.indices where targets.contains(doc.segments![i].id) {
                doc.segments![i].isFavorite = !allFavorite
            }
        }
    }

    func setSpeaker(_ speaker: Int, for ids: Set<UUID>) {
        let old = Set((document.segments ?? []).filter { ids.contains($0.id) }.map(\.speaker))
        changeSpeaker(to: speaker, for: ids)
        similarPieces = nil
        if old.count == 1, let old = old.first ?? nil, old != speaker { lookForSimilar(to: speaker, among: old, corrected: ids) }
    }

    private func changeSpeaker(to speaker: Int, for ids: Set<UUID>) {
        mutate(actionName: TXL.t("undo.speaker", "Cambiar hablante")) { doc in
            for i in doc.segments!.indices where ids.contains(doc.segments![i].id) {
                doc.segments![i].speaker = speaker
            }
        }
    }

    // MARK: More pieces of the same person

    private func lookForSimilar(to speaker: Int, among old: Int, corrected ids: Set<UUID>) {
        guard hasAudio, let audio = document.sourceURL, let segments = document.segments else { return }
        Task {
            do {
                let found = try await VoiceCorrection.similar(to: speaker, among: old, corrected: ids, in: segments, audio: audio)
                // The user may have changed something else meanwhile.
                let still = Set((document.segments ?? []).filter { found.contains($0.id) && $0.speaker == old && !$0.isDeleted }.map(\.id))
                if !still.isEmpty { similarPieces = SimilarPieces(speaker: speaker, ids: still) }
            } catch {
                AppLogger.shared.logError(error, context: "Similar pieces", category: .app)
            }
        }
    }

    func correctSimilar() {
        guard let similarPieces else { return }
        changeSpeaker(to: similarPieces.speaker, for: similarPieces.ids)
        self.similarPieces = nil
    }

    /// Takes the reader to the first one, to check it.
    func showSimilar() {
        guard let similarPieces, let first = visible.first(where: { similarPieces.ids.contains($0.id) }) else { return }
        select(first.id)
        selection = similarPieces.ids
        scrollRequest = ScrollRequest(id: first.id, anchor: .center, animated: false)
    }

    func dismissSimilar() { similarPieces = nil }

    // MARK: Separate the voices again

    /// Whether the voices of this document can be told apart.
    var canSeparateVoices: Bool { hasAudio && hasSegments }

    /// Hears the recording again to say who speaks. The names stay with their voices.
    func separateVoices(count: Int?) {
        guard separation == nil, let audio = document.sourceURL else { return }
        separation = 0
        separating = Task {
            defer { (separation, separating) = (nil, nil) }
            do {
                let samples = try await Task.detached(priority: .userInitiated) { try AudioLoader.samples(from: audio) }.value
                let turns = try await SpeakerDiarizationService.shared.diarize(samples, speakers: count) { progress in
                    guard case .analysing(let fraction?) = progress else { return }
                    Task { @MainActor [weak self] in if self?.separation != nil { self?.separation = fraction } }
                }
                try Task.checkCancellation()
                put(turns, isCounted: count != nil)
            } catch is CancellationError {
            } catch {
                AppLogger.shared.logError(error, context: "Voices not separated", category: .transcription)
                WorkspaceState.shared.showToast(ToastItem(icon: .error, text: error.localizedDescription, duration: 8))
            }
        }
    }

    func stopSeparating() { separating?.cancel() }

    private func put(_ turns: [SpeakerTurn], isCounted: Bool) {
        guard let old = document.segments else { return }
        let (segments, kept) = SpeakerAssignment.keepNumbers(SpeakerAssignment.assign(old, turns: turns, isCounted: isCounted), of: old)
        similarPieces = nil
        selectedSpeaker = nil
        mutate(actionName: TXL.t("undo.separateVoices", "Separar las voces")) { doc in
            doc.segments = segments
            let isKept = { (number: String) in Int(number).map(kept.contains) ?? false }
            doc.speakerNames = doc.speakerNames?.filter { isKept($0.key) }
            doc.suggestedNames = doc.suggestedNames?.filter { isKept($0.key) }
            doc.spokenNames = doc.spokenNames?.filter { isKept($0.key) }
            if let other = doc.alternate { doc.alternate?.segments = TranscriptVersion.copySpeakers(from: segments, to: other.segments) }
        }
        WorkspaceState.shared.showToast(ToastItem(icon: .success, text: TXL.n("speakers.separated", "%d persona", "%d personas", speakers.count)))
    }

    // MARK: Speakers (spec 6.11)

    func renameSpeaker(_ index: Int, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let old = speakerName(index)
        mutate(actionName: TXL.t("undo.renameSpeaker", "Renombrar hablante")) { doc in
            doc.renamePerson(old, to: trimmed)
            var names = doc.speakerNames ?? [:]
            if trimmed.isEmpty { names.removeValue(forKey: "\(index)") } else { names["\(index)"] = trimmed }
            doc.speakerNames = names.isEmpty ? nil : names
            doc.suggestedNames?["\(index)"] = nil
        }
        VocabularySuggestions.offer(VocabularySuggestions.terms(named: trimmed))
        offerToRemember(index, named: trimmed)
    }

    /// All the names at once, so that one ⌘Z takes them away.
    func nameSpeakers(_ names: [Int: String]) {
        let new = names.mapValues { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard new.contains(where: { $0.value != document.speakerNames?["\($0.key)"] ?? "" }) else { return }
        let old = Dictionary(uniqueKeysWithValues: new.keys.map { ($0, speakerName($0)) })
        mutate(actionName: TXL.t("undo.renameSpeakers", "Poner nombres")) { doc in
            for (speaker, name) in new {
                doc.renamePerson(old[speaker] ?? "", to: name)
                var names = doc.speakerNames ?? [:]
                names["\(speaker)"] = name.nonEmpty
                doc.speakerNames = names.isEmpty ? nil : names
                if !name.isEmpty { doc.suggestedNames?["\(speaker)"] = nil }
            }
        }
        VocabularySuggestions.offer(new.values.flatMap(VocabularySuggestions.terms(named:)))
    }

    /// Asked once in a life: afterwards it is in Ajustes and in «¿Quién es quién?».
    private func offerToRemember(_ speaker: Int, named name: String) {
        let key = "voices.offered"
        guard !name.isEmpty, !KnownVoices.isOn, !UserDefaults.standard.bool(forKey: key), hasAudio,
              !VoiceSpans.pieces(of: speaker, in: document.segments ?? []).isEmpty else { return }
        UserDefaults.standard.set(true, forKey: key)
        WorkspaceState.shared.showToast(ToastItem(
            icon: .info, text: TXL.f("voices.offer", "¿Reconocer la voz de %@ en otras grabaciones? Se guarda solo en este Mac.", name),
            actionTitle: TXL.t("voices.offer.accept", "Reconocer"),
            action: { [weak self] in
                UserDefaults.standard.set(true, forKey: KnownVoices.key)
                self?.learnVoices()
            }, duration: 12))
    }

    /// Names to propose for a speaker. Without a letter, only the ones that this recording suggests.
    func nameSuggestions(for speaker: Int, typed: String, taken: Set<String>) -> [String] {
        let own = [document.suggestedNames?["\(speaker)"]].compactMap { $0 } + (document.guests ?? [])
        let typed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        let everyone = typed.isEmpty ? own : own + KnownVoices.shared.people.map(\.name) + LibraryStore.shared.peopleNames
        let taken = Set(taken.map(KnownVoices.key))
        var seen = Set<String>()
        return Array(everyone.filter { name in
            let key = KnownVoices.key(of: name)
            guard !taken.contains(key), key != KnownVoices.key(of: typed), seen.insert(key).inserted else { return false }
            return typed.isEmpty || name.split(separator: " ").contains {
                $0.range(of: typed, options: [.anchored, .caseInsensitive, .diacriticInsensitive]) != nil
            } || name.range(of: typed, options: [.anchored, .caseInsensitive, .diacriticInsensitive]) != nil
        }.prefix(3))
    }

    /// The pieces in which a speaker is best heard: the longest one first.
    func pieces(of speaker: Int) -> [Range<TimeInterval>] {
        let segments = document.segments ?? []
        let alone = VoiceSpans.pieces(of: speaker, in: segments)
        let pieces = alone.isEmpty ? segments.filter { $0.speaker == speaker && !$0.isDeleted && $0.endTime > $0.startTime }
            .map { $0.startTime..<min($0.endTime, $0.startTime + 6) } : alone
        return pieces.sorted { VoiceSpans.length($0) > VoiceSpans.length($1) }
    }

    func mergeSpeaker(_ from: Int, into target: Int) {
        mutate(actionName: TXL.t("undo.mergeSpeaker", "Fusionar hablantes")) { doc in
            let suggested = EditorOperations.mergeSpeaker(from, into: target, segments: doc.segments ?? [], names: doc.suggestedNames ?? [:]).1
            let (segs, names) = EditorOperations.mergeSpeaker(from, into: target, segments: doc.segments ?? [], names: doc.speakerNames ?? [:])
            doc.segments = segs
            doc.speakerNames = names.isEmpty ? nil : names
            doc.suggestedNames = suggested.isEmpty ? nil : suggested
        }
        if selectedSpeaker == from { selectedSpeaker = nil }
    }

    /// Clears the names given in this document (merges can be undone with ⌘Z in the session).
    func restoreSpeakerLabels() {
        mutate(actionName: TXL.t("undo.restoreSpeakers", "Quitar todos los nombres")) { doc in
            doc.speakerNames = nil
        }
    }

    // MARK: Known voices

    /// Names of voices that the user knows, for the speakers that still have none.
    var suggestedNames: [Int: String] {
        var names: [Int: String] = [:]
        for speaker in speakers where (document.speakerNames?["\(speaker)"] ?? "").isEmpty {
            names[speaker] = document.suggestedNames?["\(speaker)"]
        }
        return names
    }

    func acceptSuggestedNames(of speakers: [Int]) {
        let accepted = suggestedNames.filter { speakers.contains($0.key) }
        guard !accepted.isEmpty else { return }
        let old = Dictionary(uniqueKeysWithValues: accepted.keys.map { ($0, speakerName($0)) })
        mutate(actionName: TXL.t("undo.renameSpeaker", "Renombrar hablante")) { doc in
            for (speaker, name) in accepted {
                doc.renamePerson(old[speaker] ?? "", to: name)
                doc.speakerNames = (doc.speakerNames ?? [:]).merging(["\(speaker)": name]) { $1 }
                doc.suggestedNames?["\(speaker)"] = nil
            }
        }
    }

    /// The names that the app has put because of what is said, while the user has not changed them.
    var spokenNames: [Int: SpokenName] {
        var names: [Int: SpokenName] = [:]
        for speaker in speakers {
            if let spoken = document.spokenNames?["\(speaker)"], document.speakerNames?["\(speaker)"] == spoken.name { names[speaker] = spoken }
        }
        return names
    }

    func removeSpokenNames() {
        let names = spokenNames
        mutate(actionName: TXL.t("undo.renameSpeaker", "Renombrar hablante")) { doc in
            for speaker in names.keys { doc.speakerNames?["\(speaker)"] = nil }
            if doc.speakerNames?.isEmpty == true { doc.speakerNames = nil }
        }
    }

    /// The user has seen them.
    func keepSpokenNames() {
        document.spokenNames = nil
        save()
    }

    /// It is not that person: nothing is learnt.
    func rejectSuggestedNames(of speakers: [Int]) {
        for speaker in speakers { document.suggestedNames?["\(speaker)"] = nil }
        save()
    }

    /// For the documents from before knowing the voices.
    func lookForKnownVoices() {
        guard !isListeningToVoices else { return }
        isListeningToVoices = true
        Task {
            defer { isListeningToVoices = false }
            let names = await KnownVoices.shared.names(for: document, audio: document.sourceURL)
            guard let names else {
                WorkspaceState.shared.showToast(ToastItem(icon: .info, text: TXL.t("voices.none", "Ninguna voz suena como las que conoces")))
                return
            }
            document.suggestedNames = names
            save()
        }
    }

    /// For the names from before turning this on.
    /// - Parameter isAsked: says how it has gone
    func learnVoices(isAsked: Bool = true) {
        guard !isListeningToVoices else { return }
        isListeningToVoices = true
        Task {
            defer { isListeningToVoices = false }
            await KnownVoices.shared.learn(document)
            guard isAsked else { return }
            let saved = KnownVoices.shared.savedSpeakers(of: document)
            let missing = KnownVoices.names(in: document).filter { !saved.contains($0.key) }.sorted { $0.key < $1.key }.map(\.value)
            WorkspaceState.shared.showToast(missing.isEmpty
                ? ToastItem(icon: .success, text: TXL.n("voices.saved", "%d voz guardada", "%d voces guardadas", saved.count))
                : ToastItem(icon: .info, text: TXL.f(
                    "voices.tooLittle", "No hay bastante voz clara de %@", missing.formatted(.list(type: .and).locale(TXL.locale))), duration: 8))
        }
    }

    var canLookForKnownVoices: Bool {
        KnownVoices.isOn && !KnownVoices.shared.people.isEmpty && hasUnnamedSpeakers && suggestedNames.isEmpty && hasAudio
    }

    var canLearnVoices: Bool { hasAudio && KnownVoices.shared.canLearn(document) }

    var hasAudio: Bool {
        document.sourceURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
    }

    // MARK: Title and AI metadata

    func rename(_ title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != document.title else { return }
        mutate(actionName: TXL.t("undo.rename", "Cambiar título")) { $0.title = trimmed }
    }

    func setAITags(_ tags: [String]) {
        mutate(actionName: TXL.t("undo.tags", "Guardar etiquetas")) { $0.aiTags = tags }
    }

    /// Keeps an AI suggestion/summary with the document (existing fields aiTitle/aiSummary).
    func storeAIResult(title: String? = nil, summary: String? = nil) {
        if let title { document.aiTitle = title }
        if let summary { document.aiSummary = summary }
        save()
    }

    func storeNotes(_ notes: MeetingNotes) {
        document.meetingNotes = notes
        save()
    }

    func setOwnNotes(_ text: String) {
        document.ownNotes = text.isEmpty ? nil : text
        save()
    }

    /// Who has to do a task of the notes; nil leaves it without anyone.
    func setOwner(_ person: String?, of item: UUID) {
        mutate(actionName: TXL.t("undo.taskOwner", "Cambiar quién lo hace")) { doc in
            guard var notes = doc.meetingNotes else { return }
            for section in notes.sections.indices {
                for index in notes.sections[section].items.indices where notes.sections[section].items[index].id == item {
                    notes.sections[section].items[index].person = person
                }
            }
            doc.meetingNotes = notes
        }
    }

    /// Whoever can have a task: the ones who speak, the guests and the ones who already have one.
    var possibleOwners: [String] {
        let people = speakers.map(speakerName) + (document.guests ?? []) + (document.meetingNotes?.sections.flatMap(\.items).compactMap(\.person) ?? [])
        var seen = Set<String>()
        return people.filter { seen.insert(KnownVoices.key(of: $0)).inserted }
    }

    /// Takes the reader and the player to a moment.
    func show(time: TimeInterval) {
        goToGap(time...time)
    }

    /// «Restaurar texto original» (kept from the previous editor).
    func restoreOriginalText(_ id: UUID) {
        guard let idx = documentIndex(of: id), let original = document.segments![idx].originalText,
              original != document.segments![idx].text else { return }
        mutate(actionName: TXL.t("undo.restoreOriginal", "Restaurar texto original")) { doc in
            doc.segments![idx] = EditorOperations.applyTextEdit(doc.segments![idx], newText: original)
        }
    }

    // MARK: Cleanup

    func applyCleanup() {
        guard let processor = SegmentPostProcessor.current(
            engine: document.engine.flatMap { ModelEngineKind(rawValue: $0.lowercased()) } ?? .whisper) else { return }
        mutate(actionName: TXL.t("undo.cleanup", "Limpiar el texto")) { doc in
            if let segments = doc.segments {
                let active = segments.filter { !$0.isDeleted }
                let processed = processor.process(active)
                let keptById = Dictionary(uniqueKeysWithValues: processed.map { ($0.id, $0) })
                for i in doc.segments!.indices {
                    if !doc.segments![i].isDeleted {
                        if let kept = keptById[doc.segments![i].id] {
                            doc.segments![i].text = kept.text
                            doc.segments![i].words = kept.words
                            doc.segments![i].endTime = kept.endTime
                        } else {
                            doc.segments![i].isDeleted = true
                        }
                    }
                }
            } else {
                doc.text = processor.applyReplacements(to: doc.text)
            }
        }
    }

    /// Stores a translation (full text per language, the existing format).
    func storeTranslation(_ text: String, language: String) {
        var translations = document.fullTextTranslations ?? [:]
        translations[language] = text
        document.fullTextTranslations = translations
        save()
    }

    /// Stores translations per segment by UUID, updates fullTextTranslations, and saves without undo.
    func storeSegmentTranslations(_ byId: [UUID: String], language: String) {
        guard let segs = document.segments else { return }
        var updatedSegments = segs
        var hasChanges = false
        for i in 0..<updatedSegments.count {
            let id = updatedSegments[i].id
            if let trans = byId[id] {
                var tMap = updatedSegments[i].translations ?? [:]
                tMap[language] = trans
                updatedSegments[i].translations = tMap
                hasChanges = true
            }
        }
        guard hasChanges else { return }
        document.segments = updatedSegments
        rebuildVisible()
        if document.fullTextTranslations == nil { document.fullTextTranslations = [:] }
        let visibleActive = updatedSegments.filter { !$0.isDeleted }
        document.fullTextTranslations?[language] = visibleActive.compactMap { $0.translations?[language] }.joined(separator: "\n")
        save()
    }

    /// Updates fields written by services (AI summary, translations) without an undo step.
    func refreshFromStore(_ t: Transcription) {
        guard t.id == document.id else { return }
        document.aiTitle = t.aiTitle
        document.aiSummary = t.aiSummary
        document.aiTags = t.aiTags
        document.fullTextTranslations = t.fullTextTranslations
        document.meetingNotes = t.meetingNotes
    }

    // MARK: Anomalies

    private var cachedAnomalyReport: (segments: [TranscriptionSegment]?, duration: TimeInterval, report: AnomalyReport)?

    var anomalyReport: AnomalyReport {
        let segs = document.segments ?? []
        let dur = documentDuration
        if let cached = cachedAnomalyReport,
           cached.duration == dur,
           cached.segments == document.segments {
            return cached.report
        }
        let report = TranscriptionAnomalyDetector.analyze(segs, duration: dur, unheard: document.unheardSpans)
        cachedAnomalyReport = (document.segments, dur, report)
        return report
    }

    func dismissAnomaly() {
        document.anomalyDismissed = true
        save()
    }

    func retranscribe(modelId: String) {
        guard let url = document.sourceURL, url.isFileURL, FileManager.default.fileExists(atPath: url.path) else { return }
        var settings = QuickSettingsModel.defaultSettings()
        settings.selectedModelId = modelId
        settings.language = document.language
        settings.context = document.context
        let ext = url.pathExtension.isEmpty ? "m4a" : url.pathExtension
        let fileName = "\(document.title).\(ext)"
        let id = JobManager.shared.enqueue(fileURL: url, fileName: fileName, settings: settings, source: .file, userInitiated: true)
        WorkspaceState.shared.showToast(ToastItem(
            icon: .info,
            text: TXL.t("translation.whisper.queued", "Trabajo añadido a la cola"),
            actionTitle: TXL.t("common.show", "Ver"),
            action: { WorkspaceState.shared.open(job: id) }
        ))
    }

    // MARK: Clean and literal versions

    /// Shows the other version; the first time it transcribes the saved audio again.
    func showStyle(_ style: TranscriptStyle) {
        guard document.transcriptStyle != nil, document.transcriptStyle != style, !isTranscribingAlternate else { return }
        if document.alternate?.style == style {
            mutate(actionName: TXL.t("undo.style", "Cambiar de versión")) { $0.swapVersions() }
            return
        }
        guard let url = document.sourceURL, let modelId = document.modelId else { return }
        guard !JobManager.shared.isProcessing else {
            WorkspaceState.shared.showToast(ToastItem(
                icon: .info, text: TXL.t("editor.style.busy", "Espera a que termine la transcripción en curso")))
            return
        }
        var settings = TranscriptionSettings.default
        settings.language = document.language
        settings.selectedModelId = modelId
        settings.transcriptStyle = style
        settings.context = document.context
        isTranscribingAlternate = true
        Task {
            defer { isTranscribingAlternate = false }
            do {
                let result = try await TranscriptionService.shared.transcribe(
                    file: url, modelId: modelId, settings: settings, onProgress: { _ in })
                mutate(actionName: TXL.t("undo.style", "Cambiar de versión")) { doc in
                    doc.alternate = TranscriptVersion(
                        style: style, segments: TranscriptVersion.copySpeakers(from: doc.segments ?? [], to: result.segments))
                    doc.swapVersions()
                }
            } catch {
                AppLogger.shared.logError(error, context: "Alternate version failed", category: .transcription)
                WorkspaceState.shared.showToast(ToastItem(
                    icon: .info, text: TXL.t("editor.style.failed", "No se pudo crear la otra versión")))
            }
        }
    }

    /// Why the other version cannot be created; nil when it can be shown.
    var alternateUnavailableReason: String? {
        if document.alternate != nil { return nil }
        guard let url = document.sourceURL, url.isFileURL, FileManager.default.fileExists(atPath: url.path) else {
            return TXL.t("editor.style.needsAudio", "Necesita el audio, que no se guardó con esta transcripción")
        }
        guard let modelId = document.modelId, TranscriptionService.shared.isModelDownloaded(modelId) else {
            return TXL.t("editor.style.needsModel", "Necesita el modelo con el que se transcribió, que ya no está descargado")
        }
        return nil
    }

    // MARK: Find and replace (spec 7.9)

    func openFind(replace: Bool) {
        if find == nil { find = FindState() }
        find?.showReplace = replace || (find?.showReplace ?? false)
    }

    func closeFind() {
        if let m = currentMatch { select(m.segmentId) }
        find = nil
    }

    private func recomputeMatches() {
        guard let f = find, !f.query.isEmpty else {
            matchesBySegment = [:]
            turnMarks.matches = []
            if !matches.isEmpty { matches = [] }
            return
        }
        let found = EditorOperations.findMatches(f.query, in: visible, caseSensitive: f.caseSensitive, wholeWord: f.wholeWord)
        matchesBySegment = Dictionary(grouping: found, by: \.segmentId)
        turnMarks.matches = visible.filter { matchesBySegment[$0.id] != nil }.map(\.startTime)
        matches = found
        if let current = find?.current, current >= matches.count { find?.current = 0 }
    }

    var currentMatch: EditorOperations.Match? {
        guard let f = find, matches.indices.contains(f.current) else { return nil }
        return matches[f.current]
    }

    func stepMatch(_ delta: Int) {
        guard !matches.isEmpty, find != nil else { return }
        find!.current = (find!.current + delta + matches.count) % matches.count
        if let m = currentMatch {
            scrollRequest = ScrollRequest(id: m.segmentId, anchor: .center, animated: false)
        }
    }

    func replaceCurrent() {
        guard let f = find, let m = currentMatch, let idx = documentIndex(of: m.segmentId) else { return }
        let seg = document.segments![idx]
        let newText = EditorOperations.replacing([m], in: seg.text, with: f.replacement)
        mutate(actionName: TXL.t("undo.replace", "Reemplazar")) { doc in
            doc.segments![idx] = EditorOperations.applyTextEdit(seg, newText: newText)
        }
    }

    func replaceAll() {
        guard let f = find, let first = matches.first else { return }
        let example = segment(first.segmentId)?.text ?? ""
        let terms = VocabularySuggestions.terms(
            from: example, to: EditorOperations.replacing([first], in: example, with: f.replacement), language: document.language)
        let grouped = Dictionary(grouping: matches, by: \.segmentId)
        let count = matches.count
        mutate(actionName: TXL.t("undo.replaceAll", "Reemplazar todo")) { doc in
            for (segId, ms) in grouped {
                guard let idx = doc.segments!.firstIndex(where: { $0.id == segId }) else { continue }
                let seg = doc.segments![idx]
                doc.segments![idx] = EditorOperations.applyTextEdit(seg, newText: EditorOperations.replacing(ms, in: seg.text, with: f.replacement))
            }
        }
        WorkspaceState.shared.showToast(ToastItem(icon: .success,
            text: TXL.f("toast.replaceAll", "%@ en %@", TXL.n("toast.replacements", "%d reemplazo", "%d reemplazos", count),
                        TXL.n("toast.segments", "%d segmento", "%d segmentos", grouped.count)),
            actionTitle: TXL.t("common.undo", "Deshacer"),
            action: { [weak self] in self?.undoManager?.undo() }))
        VocabularySuggestions.offer(terms, after: 4.5)
    }

    // MARK: Playback tracking

    var documentDuration: TimeInterval {
        max(document.duration, (document.segments ?? []).last?.endTime ?? 0)
    }

    private func trackPlayback(at time: TimeInterval) {
        guard playback.documentId == document.id else {
            if playing.id != nil { playing.id = nil; activeWord.index = nil }
            return
        }
        let idx = EditorOperations.segmentIndex(at: time, in: visible)
        let word = idx.flatMap { EditorOperations.wordIndex(at: time, in: wordsToTrack(in: visible[$0])) }
        let newId = idx.map { visible[$0].id }
        // The word goes first when the segment changes, so the new one never shows a word of the old one.
        if newId != playing.id { activeWord.index = nil; playing.id = newId }
        if word != activeWord.index { activeWord.index = word }
    }

    private func wordsToTrack(in segment: TranscriptionSegment) -> [TranscriptionSegment.WordTimestamp] {
        if let trackedWords, trackedWords.segment == segment.id { return trackedWords.words }
        let words = segment.words ?? []
        let usable = EditorOperations.wordsMatch(words, text: segment.text) ? words : []
        trackedWords = (segment.id, usable)
        return usable
    }

    // MARK: Mutation, undo and persistence

    private func documentIndex(of id: UUID) -> Int? {
        document.segments?.firstIndex { $0.id == id }
    }

    /// Applies a change with an undo step (snapshot) and saves in the background.
    private func mutate(actionName: String, _ change: (inout Transcription) -> Void) {
        let before = document
        var after = document
        change(&after)
        apply(after, undoFrom: before, actionName: actionName)
    }

    private func apply(_ new: Transcription, undoFrom old: Transcription, actionName: String) {
        document = recomputedText(new)
        rebuildVisible()
        undoManager?.registerUndo(withTarget: self) { target in
            target.apply(old, undoFrom: target.document, actionName: actionName)
        }
        undoManager?.setActionName(actionName)
        save()
        if document.speakerNames != old.speakerNames { KnownVoices.shared.follow(document, before: old) }
    }

    private func recomputedText(_ t: Transcription) -> Transcription {
        var t = t
        if let segs = t.segments {
            t.text = segs.filter { !$0.isDeleted }.map(\.text).joined(separator: " ")
        }
        return t
    }

    func save() {
        let snapshot = document
        let editedId = selection.first
        LibraryStore.shared.didSave(snapshot)
        DocumentSaver.shared.schedule(snapshot) { [weak self] saved in
            Task { @MainActor in self?.saveFinished(saved, segmentId: editedId) }
        }
    }

    private func saveFinished(_ saved: Bool, segmentId: UUID?) {
        guard saved else { return reportSaveFailure(segmentId: segmentId) }
        guard !failedSaves.isEmpty else { return }
        failedSaves.removeAll()
        WorkspaceState.shared.dismissBanner(key: "save:\(id)")
    }

    private func reportSaveFailure(segmentId: UUID?) {
        if let segmentId { failedSaves.insert(segmentId) }
        let time = segmentId.flatMap { segment($0) }.map { TXFormat.timestamp($0.startTime, documentDuration: documentDuration) } ?? ""
        WorkspaceState.shared.post(BannerItem(
            key: "save:\(document.id)", kind: .error,
            title: TXL.f("banner.saveFailed", "No se pudo guardar el cambio en %@", time),
            actions: [BannerAction(title: TXL.t("common.retry", "Reintentar"), isPrimary: true) { [weak self] in self?.save() }]))
    }
}
