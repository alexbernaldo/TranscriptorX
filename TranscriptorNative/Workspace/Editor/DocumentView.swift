import SwiftUI
import AppKit
import Combine

/// One open document: its editor. Sessions are cached so navigating does not reload or reset
/// anything (spec: no duplicated services, no restarted tasks when navigating).
@MainActor
final class DocumentSession {
    let editor: DocumentEditor
    init(document: Transcription) { editor = DocumentEditor(document: document) }
}

@MainActor
final class DocumentSessions: ObservableObject {
    static let shared = DocumentSessions()
    private var sessions: [UUID: DocumentSession] = [:]
    private var order: [UUID] = []
    private var observer: AnyCancellable?

    private init() {
        // Services (AI, translation) write to the store: refresh those fields in open editors.
        observer = LibraryStore.shared.documentChanged
            .sink { [weak self] id in
                guard let editor = self?.sessions[id]?.editor, let document = LibraryStore.shared.document(id) else { return }
                editor.refreshFromStore(document)
            }
    }

    /// Returns the session for a document, creating it (cheap, synchronous) when needed.
    func session(for id: UUID) -> DocumentSession? {
        if let s = sessions[id] { touch(id); return s }
        guard let document = LibraryStore.shared.document(id) else { return nil }
        let s = DocumentSession(document: document)
        sessions[id] = s
        touch(id)
        return s
    }

    /// The next time it is read again: its text is another one.
    func close(_ id: UUID) {
        sessions[id] = nil
        order.removeAll { $0 == id }
        objectWillChange.send()
    }

    private func touch(_ id: UUID) {
        order.removeAll { $0 == id }
        order.append(id)
        while order.count > 3 {
            let old = order.removeFirst()
            sessions[old] = nil
        }
    }
}

public enum TranslationDisplay: Equatable {
    case original
    case translated(String)
    case bilingual(String)
}

// MARK: - Document view

struct DocumentView: View {
    let documentId: UUID
    @ObservedObject private var sessions = DocumentSessions.shared

    var body: some View {
        if let session = sessions.session(for: documentId) {
            DocumentContent(editor: session.editor).id(ObjectIdentifier(session))
        }
    }
}

/// ⇧⌘T from the menu: which segment's time popover to open.
@MainActor
final class AdjustTimesRequest: ObservableObject {
    static let shared = AdjustTimesRequest()
    @Published var segmentId: UUID?
}

private struct PlayingRowFrameKey: PreferenceKey {
    static var defaultValue: CGRect?
    static func reduce(value: inout CGRect?, nextValue: () -> CGRect?) { value = value ?? nextValue() }
}

/// Remembers the segment at the top of the window once the scroll has stopped.
@MainActor
final class ReadingPosition {
    private static let delay: Duration = .seconds(1)
    private var unsaved: (document: UUID, segment: UUID)?
    private var last: UUID?
    private var task: Task<Void, Never>?

    func update(_ rows: [UUID: CGFloat], document: UUID) {
        guard let top = rows.filter({ $0.value >= -40 }).min(by: { $0.value < $1.value })?.key, top != last else { return }
        last = top
        unsaved = (document, top)
        task?.cancel()
        task = Task { [weak self] in
            try? await Task.sleep(for: Self.delay)
            if !Task.isCancelled { self?.save() }
        }
    }

    func save() {
        task?.cancel()
        guard let unsaved else { return }
        UserDefaults.standard.set(unsaved.segment.uuidString, forKey: "restore.segment.\(unsaved.document.uuidString)")
        self.unsaved = nil
    }
}

struct VisibleRowsKey: PreferenceKey {
    static var defaultValue: [UUID: CGFloat] = [:]
    static func reduce(value: inout [UUID: CGFloat], nextValue: () -> [UUID: CGFloat]) {
        value.merge(nextValue(), uniquingKeysWith: { a, _ in a })
    }
}

struct DocumentContent: View {
    @ObservedObject var editor: DocumentEditor
    @ObservedObject private var playback = PlaybackController.shared
    @EnvironmentObject var workspace: WorkspaceState
    @Environment(\.undoManager) private var undoManager
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isCompactHeight) private var compactHeight
    @Environment(\.isNarrowWorkArea) private var isNarrow
    @AppStorage(DocumentFormat.timesKey) private var showsTimes = true
    @AppStorage(DocumentFormat.splitKey) private var splitsParagraphs = false
    @State private var lineTarget: LineTarget?
    @State private var reachedLine: UUID?
    @AppStorage("transcriptSize") private var transcriptSizeRaw = TX.TranscriptSize.normal.rawValue
    @State private var viewportHeight: CGFloat = 600
    @State private var scrollFrame: CGRect = .zero
    @State private var playingFrame: CGRect?
    @State private var headerCompact = false
    @State private var scrollMonitor: Any?
    @State private var translationDisplay: TranslationDisplay = .original
    @State private var restored = false
    @State private var readingPosition = ReadingPosition()
    @State private var timesPopoverFor: UUID?
    @FocusState private var listFocused: Bool

    private var transcriptSize: TX.TranscriptSize { TX.TranscriptSize(rawValue: transcriptSizeRaw) ?? .normal }
    /// Timestamp moves above the segment when the work area is narrow or the text is Very Large (spec 10.4).
    private var stackedTimestamps: Bool { isNarrow || transcriptSize == .extraLarge }

    var body: some View {
        VStack(spacing: 0) {
            if editor.find != nil {
                FindBar(editor: editor)
                TXSeparator()
            }
            ZStack(alignment: .top) {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            DocumentHeader(editor: editor, display: $translationDisplay, compactHeight: compactHeight)
                                .background(GeometryReader { geo in
                                    Color.clear.preference(key: HeaderOffsetKey.self, value: geo.frame(in: .named("docScroll")).maxY)
                                })
                            if case .translated(let lang) = translationDisplay, !editor.hasSegments, let text = editor.document.fullTextTranslations?[lang] {
                                TranslationReadingView(text: text, language: lang, style: transcriptSize.style)
                            } else if editor.document.pendingSettings != nil, editor.document.text.isEmpty {
                                TXEmptyState(title: TXL.t("kept.title", "Esta grabación no está transcrita")) {
                                    Button(TXL.t("home.transcribe", "Transcribir")) { JobManager.shared.transcribe(kept: editor.document) }
                                        .buttonStyle(TXPrimaryButtonStyle(size: .large))
                                }
                                .padding(.top, TX.Space.s64)
                            } else if !editor.hasSegments {
                                PlainTextReadingView(text: editor.document.text, language: editor.document.language, style: transcriptSize.style)
                            } else if editor.visible.isEmpty {
                                TXEmptyState(systemImage: "star", title: TXL.t("editor.noFavorites", "No hay segmentos favoritos"),
                                             message: TXL.t("editor.noFavorites.text", "Marca segmentos con ⌘D para verlos aquí."))
                                    .padding(.top, TX.Space.s64)
                            } else if !showsTimes {
                                ParagraphList(editor: editor, isSplit: splitsParagraphs, style: transcriptSize.style,
                                              display: translationDisplay, target: lineTarget) { target, top in reach(target, top: top, proxy: proxy) }
                            } else {
                                SegmentList(editor: editor, playing: editor.playing, stackedTimestamps: stackedTimestamps,
                                            style: transcriptSize.style, listFocused: listFocused, display: translationDisplay,
                                            timesPopoverFor: $timesPopoverFor)
                            }
                        }
                        .padding(.horizontal, TX.Space.s32)
                        .padding(.bottom, TX.Space.s48)
                        .frame(maxWidth: transcriptSize.style.columnWidth(withTimes: showsTimes && !stackedTimestamps))
                        .frame(maxWidth: .infinity)
                    }
                    .coordinateSpace(name: "docScroll")
                    .background(GeometryReader { geo in
                        Color.clear
                            .onAppear { viewportHeight = geo.size.height; scrollFrame = geo.frame(in: .global) }
                            .txOnChange(of: geo.size.height) { viewportHeight = $0; scrollFrame = geo.frame(in: .global) }
                    })
                    .onPreferenceChange(PlayingRowFrameKey.self) { playingFrame = $0 }
                    .onPreferenceChange(HeaderOffsetKey.self) { maxY in
                        let compact = maxY < 0
                        if compact != headerCompact { headerCompact = compact }
                    }
                    .onPreferenceChange(VisibleRowsKey.self) { readingPosition.update($0, document: editor.id) }
                    .txOnChange(of: showsTimes) { _ in
                        CommandRouter.shared.update()
                        // The place where the segments were left, in both directions.
                        guard let id = savedSegment else { return }
                        DispatchQueue.main.async { editor.scrollRequest = .init(id: id, anchor: .top, animated: false) }
                    }
                    .txOnChange(of: editor.scrollRequest) { request in
                        guard let request else { return }
                        guard showsTimes else {
                            return look(for: LineTarget(segment: request.id, anchor: request.anchor, isAnimated: request.animated, onlyIfAway: false), proxy)
                        }
                        withAnimation(request.animated && !reduceMotion ? TX.Motion.followPlayback : nil) {
                            proxy.scrollTo(request.id, anchor: request.anchor)
                        }
                    }
                    // After the change: scrolling during it draws the list with the sentence of before.
                    .onReceive(editor.playing.$id.removeDuplicates().receive(on: DispatchQueue.main)) { id in followPlayback(id, proxy: proxy) }
                    .onAppear { restore(proxy) }
                }
                if headerCompact || compactHeight { CompactDocumentBar(editor: editor, display: $translationDisplay) }
                if !editor.followPlayback && playback.isPlaying {
                    VStack {
                        Spacer()
                        Button {
                            editor.resumeFollowing()
                        } label: {
                            Text(TXL.t("editor.backToPlayback", "Volver a la reproducción ⌘L"))
                                .font(TX.Typography.secondaryMedium)
                        }
                        .buttonStyle(PillButtonStyle())
                        .padding(.bottom, TX.Space.s16)
                    }
                    .transition(.opacity)
                }
            }
            if hasPlayer { PlayerBar(editor: editor) }
        }
        .background(TX.Colors.bgWindow)
        .focusable()
            .txCustomFocusRing()
        .focused($listFocused)
        .onKeyDown(active: workspace.sheet == nil && !editor.isEditing) { handleReadingKey($0) }
        .onAppear {
            editor.undoManager = undoManager
            CommandRouter.shared.activeEditor = editor
            loadMedia()
            installScrollMonitor()
            if let query = PendingFind.shared.consume(for: editor.id) {
                editor.openFind(replace: false)
                editor.find?.query = query
                if let m = editor.matches.first { editor.select(m.segmentId); editor.scrollRequest = .init(id: m.segmentId, anchor: .center, animated: false) }
            }
            if DocumentFocus.shared.pendingFocusFirstSegment == editor.id, let first = editor.visible.first {
                DocumentFocus.shared.pendingFocusFirstSegment = nil
                editor.select(first.id, isShown: false)
                listFocused = true
            }
        }
        .onDisappear {
            removeScrollMonitor()
            readingPosition.save()
            DocumentSaver.shared.flushSoon()
            if CommandRouter.shared.activeEditor === editor { CommandRouter.shared.activeEditor = nil }
        }
        .onReceive(playback.playhead.$time.dropFirst()) { time in savePosition(time) }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in readingPosition.save() }
        .onReceive(AdjustTimesRequest.shared.$segmentId) { id in
            guard let id, editor.segment(id) != nil else { return }
            timesPopoverFor = id
            AdjustTimesRequest.shared.segmentId = nil
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(TXL.t("region.document", "Documento"))
    }

    private var hasPlayer: Bool { playback.hasMedia || playback.missingMediaPath != nil || editor.document.sourceURL != nil }

    // MARK: Follow playback (spec 7.7)

    private func followPlayback(_ id: UUID?, proxy: ScrollViewProxy) {
        guard let id, editor.followPlayback, playback.isPlaying else { return }
        guard showsTimes else {
            return look(for: LineTarget(segment: id, anchor: UnitPoint(x: 0.5, y: 0.35), isAnimated: true, onlyIfAway: true), proxy)
        }
        if let f = playingFrame, band.contains(f.minY) { return }
        withAnimation(reduceMotion ? nil : TX.Motion.followPlayback) {
            proxy.scrollTo(id, anchor: UnitPoint(x: 0.5, y: 0.35))
        }
    }

    /// Between these heights the text that sounds does not move.
    private var band: ClosedRange<CGFloat> { (viewportHeight * 0.20)...(viewportHeight * 0.70) }

    /// Asks its paragraph for the line. One that is not drawn yet has to be brought first.
    private func look(for target: LineTarget, _ proxy: ScrollViewProxy) {
        lineTarget = target
        Task {
            try? await Task.sleep(for: .milliseconds(80))
            // The box of the segment that is edited is a view of its own.
            if editor.editingId == target.segment { return proxy.scrollTo(target.segment, anchor: target.anchor) }
            guard lineTarget == target, reachedLine != target.token,
                  let paragraph = editor.paragraphs(isSplit: splitsParagraphs).first(where: { $0.position(of: target.segment) != nil }) else { return }
            proxy.scrollTo(paragraph.id, anchor: .top)
        }
    }

    private func reach(_ target: LineTarget, top: CGFloat, proxy: ScrollViewProxy) {
        guard reachedLine != target.token else { return }
        reachedLine = target.token
        if target.onlyIfAway, band.contains(top) { return }
        withAnimation(target.isAnimated && !reduceMotion ? TX.Motion.followPlayback : nil) {
            proxy.scrollTo(LineTarget.anchorId, anchor: target.anchor)
        }
    }

    /// Wheel/trackpad scrolling while audio plays suspends following.
    private func installScrollMonitor() {
        guard scrollMonitor == nil else { return }
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            if let window = event.window, window === WindowCoordinator.mainWindow, let content = window.contentView {
                let p = content.convert(event.locationInWindow, from: nil)
                let point = CGPoint(x: p.x, y: content.isFlipped ? p.y : content.bounds.height - p.y)
                if scrollFrame.contains(point) { editor.userNavigated() }
            }
            return event
        }
    }

    private func removeScrollMonitor() {
        if let scrollMonitor { NSEvent.removeMonitor(scrollMonitor) }
        scrollMonitor = nil
    }

    // MARK: Keyboard (Reading mode, spec 7.8)

    private func handleReadingKey(_ event: NSEvent) -> Bool {
        guard workspace.currentDocumentId == editor.id else { return false }
        let mods = event.txModifiers
        switch (event.keyCode, mods) {
        case (KeyCode.space, []):
            playback.togglePlayPause()
            if playback.isPlaying { editor.followPlayback = true }
            return true
        case (KeyCode.left, []):
            playback.skip(-5); return true
        case (KeyCode.right, []):
            playback.skip(5); return true
        case (KeyCode.up, []):
            editor.moveSelection(-1, extend: false); listFocused = true; return true
        case (KeyCode.down, []):
            editor.moveSelection(1, extend: false); listFocused = true; return true
        case (KeyCode.up, .shift):
            editor.moveSelection(-1, extend: true); return true
        case (KeyCode.down, .shift):
            editor.moveSelection(1, extend: true); return true
        case (KeyCode.returnKey, []), (KeyCode.enter, []):
            if let id = editor.primarySelection { editor.beginEditing(id); return true }
            return false
        case (KeyCode.escape, []):
            if editor.find != nil { editor.closeFind(); return true }
            if !editor.selection.isEmpty { editor.selection = []; return true }
            return false
        default:
            return false
        }
    }

    // MARK: Media and restoration (spec 4.5)

    private func loadMedia() {
        let position = UserDefaults.standard.double(forKey: "restore.position.\(editor.id.uuidString)")
        PlaybackController.shared.load(documentId: editor.id, url: editor.document.sourceURL,
                                       fallbackDuration: editor.documentDuration, position: position)
    }

    private func restore(_ proxy: ScrollViewProxy) {
        guard !restored, showsTimes else { return }
        restored = true
        guard let id = savedSegment else { return }
        DispatchQueue.main.async { proxy.scrollTo(id, anchor: .top) }
    }

    private var savedSegment: UUID? {
        guard let id = UserDefaults.standard.string(forKey: "restore.segment.\(editor.id.uuidString)").flatMap(UUID.init),
              editor.segment(id) != nil, editor.visible.first?.id != id else { return nil }
        return id
    }

    @State private var lastPositionSave = Date.distantPast
    private func savePosition(_ time: TimeInterval) {
        guard Date().timeIntervalSince(lastPositionSave) > 2 || !playback.isPlaying else { return }
        lastPositionSave = Date()
        UserDefaults.standard.set(time, forKey: "restore.position.\(editor.id.uuidString)")
    }
}

/// Segment list (lazy: only visible rows plus a margin are built, spec 7.14). While the audio plays only this view
/// is evaluated, once per segment, and only the rows that change are redrawn.
private struct SegmentList: View {
    @ObservedObject var editor: DocumentEditor
    @ObservedObject var playing: PlayingSegment
    let stackedTimestamps: Bool
    let style: TX.TextStyle
    let listFocused: Bool
    let display: TranslationDisplay
    @Binding var timesPopoverFor: UUID?

    var body: some View {
        let duration = editor.documentDuration
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(editor.rows) { row in
                SegmentRow(editor: editor, model: model(of: row, duration: duration), timesPopoverFor: $timesPopoverFor)
                    .equatable()
                    .id(row.id)
                    .padding(.top, row.isFirst ? TX.Space.s16 : (row.startsTurn ? TX.Space.s24 : TX.Space.s8))
                    .background(GeometryReader { geo in
                        let frame = geo.frame(in: .named("docScroll"))
                        Color.clear
                            .preference(key: PlayingRowFrameKey.self, value: playing.id == row.id ? frame : nil)
                            .preference(key: VisibleRowsKey.self, value: [row.id: frame.minY])
                    })
            }
        }
    }

    private func model(of row: DocumentEditor.Row, duration: TimeInterval) -> SegmentRowModel {
        let id = row.id
        let isEditing = editor.editingId == id
        let isSelected = editor.showsSelection && editor.selection.contains(id) && !isEditing
        let current = editor.currentMatch
        return SegmentRowModel(
            segment: row.segment, showsSpeaker: row.startsTurn, speakerName: row.segment.speaker.map(editor.speakerName),
            stackedTimestamp: stackedTimestamps, style: style, display: display, documentDuration: duration,
            isSelected: isSelected, hasFocus: isSelected && listFocused, isEditing: isEditing, isPlaying: playing.id == id,
            matches: (editor.matchesBySegment[id] ?? []).map(\.range), currentMatch: current?.segmentId == id ? current?.range : nil,
            saveFailed: editor.failedSaves.contains(id), isStartEstimated: editor.estimatedStarts.contains(id),
            flashes: editor.flashTimestamp == id, isUnderlined: editor.underlined == id, showsTimes: timesPopoverFor == id)
    }
}

private struct HeaderOffsetKey: PreferenceKey {
    static var defaultValue: CGFloat = 100
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

struct PillButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(TX.Colors.textPrimary)
            .padding(.horizontal, TX.Space.s16)
            .frame(height: 28)
            .background(Capsule().fill(configuration.isPressed ? TX.Colors.bgPressed : .clear))
            .txFloatingSurface(in: Capsule())
            .contentShape(Capsule())
    }
}

// MARK: - Header (spec 7.1)

struct DocumentHeader: View {
    @ObservedObject var editor: DocumentEditor
    @Binding var display: TranslationDisplay
    var compactHeight = false

    var body: some View {
        VStack(alignment: .leading, spacing: TX.Space.s8) {
            if compactHeight {
                // The title and the view options are in the bar.
                Color.clear.frame(height: TX.Size.compactBar)
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .center, spacing: TX.Space.s16) {
                        DocumentTitle(editor: editor).fixedSize(horizontal: true, vertical: false)
                        Spacer(minLength: 0)
                        DocumentViewOptions(editor: editor, display: $display)
                    }
                    VStack(alignment: .leading, spacing: TX.Space.s8) {
                        DocumentTitle(editor: editor)
                        DocumentViewOptions(editor: editor, display: $display)
                    }
                }
                Text(metadata)
                    .font(TX.Typography.meta)
                    .foregroundStyle(TX.Colors.textSecondary)
            }
            MarkedMoments(editor: editor).padding(.top, TX.Space.s8)
            AnomalyCallout(editor: editor).padding(.top, TX.Space.s4)
            SpokenNamesCallout(editor: editor).padding(.top, TX.Space.s4)
            VoiceCallout(editor: editor).padding(.top, TX.Space.s4)
            SimilarPiecesCallout(editor: editor).padding(.top, TX.Space.s4)
        }
        .padding(.top, compactHeight ? 0 : TX.Space.s24)
        .padding(.bottom, TX.Space.s8)
    }

    /// «12 oct 2026, 10:42 · 42 min 10 s · 3 hablantes». The rest is in Detalles.
    private var metadata: String {
        var parts = [TXFormat.longDateTime(editor.document.createdAt)]
        if editor.documentDuration > 0 { parts.append(TXFormat.longDuration(editor.documentDuration)) }
        let speakers = editor.speakers.count
        if speakers > 0 { parts.append(TXL.n("history.speakers", "%d hablante", "%d hablantes", speakers)) }
        return parts.joined(separator: " · ")
    }
}

/// Title that is edited where it is.
private struct DocumentTitle: View {
    @ObservedObject var editor: DocumentEditor
    @State private var isEditing = false
    @State private var draft = ""
    @State private var hovering = false
    @FocusState private var focused: Bool

    var body: some View {
        Group {
            if isEditing {
                TextField("", text: $draft)
                    .textFieldStyle(.plain)
                    .focused($focused)
                    .onSubmit { editor.rename(draft); isEditing = false }
                    .onExitCommand { isEditing = false }
                    .onAppear { focused = true }
                    .frame(minWidth: 280)
                    .accessibilityLabel(TXL.t("editor.title.a11y", "Título del documento"))
            } else {
                Text(editor.document.title)
                    .lineLimit(2)
                    .onTapGesture(perform: edit)
                    .onContinuousHover { phase in
                        if case .active = phase { hovering = true; NSCursor.iBeam.set() } else { hovering = false; NSCursor.arrow.set() }
                    }
                    .help(TXL.t("editor.title.help", "Haz clic para cambiar el título"))
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityAction(named: TXL.t("editor.title.rename", "Cambiar título"), edit)
            }
        }
        .txStyle(TX.Typography.documentTitle)
        .foregroundStyle(TX.Colors.textPrimary)
        .background(
            RoundedRectangle(cornerRadius: TX.Radius.control, style: .continuous)
                .fill(hovering || isEditing ? TX.Colors.bgHover : .clear)
                .padding(.horizontal, -6)
                .padding(.vertical, -2)
        )
    }

    private func edit() {
        draft = editor.document.title
        isEditing = true
        hovering = false
    }
}

/// How the document is seen: version of the text, translation and favorites.
struct DocumentViewOptions: View {
    /// What gives way when there is no room: first the names of the buttons, and then the versions of the text go to a menu.
    enum Room { case full, icons, menu }

    @ObservedObject var editor: DocumentEditor
    @Binding var display: TranslationDisplay
    var room = Room.full

    var body: some View {
        HStack(spacing: TX.Space.s8) {
            if room == .menu {
                if !editor.document.translationLanguages.isEmpty {
                    Menu {
                        TranslationToggle(editor: editor, display: $display)
                    } label: {
                        Image(systemName: "text.badge.checkmark")
                    }
                    .fixedSize()
                    .help(TXL.t("editor.translationToggle", "Versión del texto"))
                    .accessibilityLabel(TXL.t("editor.translationToggle", "Versión del texto"))
                }
            } else {
                TranslationToggle(editor: editor, display: $display)
            }
            if editor.isTranscribingAlternate {
                ProgressView().controlSize(.small).accessibilityHidden(true)
                if room == .full {
                    Text(TXL.t("editor.style.working", "Creando la otra versión…"))
                        .font(TX.Typography.secondary)
                        .foregroundStyle(TX.Colors.textSecondary)
                }
            }
            if editor.document.canImprove {
                ImproveButton(editor: editor, isShort: room != .full)
            } else {
                UndoImprovementButton(id: editor.document.id, isShort: room != .full)
            }
            if editor.hasSegments { FormatMenu(editor: editor, isIcon: room != .full) }
            if editor.document.pendingSettings == nil || !editor.document.text.isEmpty {
                CopyButton(icon: room == .full ? nil : "doc.on.doc") { editor.textToCopy(display) }
                    .buttonStyle(TXSecondaryButtonStyle(size: .small))
                    .help(TXL.t("editor.copyAll.help", "Copiar todo el texto, como se ve ⇧⌘C"))
            }
            if editor.hasSegments {
                Button { editor.favoritesOnly.toggle() } label: { Image(systemName: editor.favoritesOnly ? "star.fill" : "star") }
                    .buttonStyle(TXIconButtonStyle(isActive: editor.favoritesOnly))
                    .background(RoundedRectangle(cornerRadius: TX.Radius.control, style: .continuous)
                        .fill(editor.favoritesOnly ? TX.Colors.selectionRow : .clear))
                    .help(TXL.t("editor.favoritesOnly", "Solo favoritos"))
                    .accessibilityLabel(TXL.t("editor.favoritesOnly", "Solo favoritos"))
                    .accessibilityAddTraits(editor.favoritesOnly ? .isSelected : [])
            }
        }
        .fixedSize()
    }
}

struct TranslationToggle: View {
    @ObservedObject var editor: DocumentEditor
    @Binding var display: TranslationDisplay
    @State private var selectedLanguage: String = ""

    private var availableLanguages: [String] {
        editor.document.translationLanguages
    }

    private var currentLanguage: String {
        if !selectedLanguage.isEmpty && availableLanguages.contains(selectedLanguage) {
            return selectedLanguage
        }
        if case .translated(let lang) = display, availableLanguages.contains(lang) {
            return lang
        }
        if case .bilingual(let lang) = display, availableLanguages.contains(lang) {
            return lang
        }
        return availableLanguages.first ?? ""
    }

    private enum Mode: Hashable {
        case original
        case translated
        case bilingual
    }

    private var modeBinding: Binding<Mode> {
        Binding(
            get: {
                switch display {
                case .original:
                    return .original
                case .translated:
                    return .translated
                case .bilingual:
                    return .bilingual
                }
            },
            set: { newMode in
                let lang = currentLanguage
                switch newMode {
                case .original:
                    display = .original
                case .translated:
                    display = .translated(lang)
                case .bilingual:
                    display = .bilingual(lang)
                }
            }
        )
    }

    var body: some View {
        if !availableLanguages.isEmpty {
            let lang = currentLanguage
            HStack(spacing: TX.Space.s8) {
                if availableLanguages.count > 1 {
                    Menu(TXFormat.languageName(lang)) {
                        ForEach(availableLanguages, id: \.self) { code in
                            Button(TXFormat.languageName(code)) {
                                selectedLanguage = code
                                switch display {
                                case .original:
                                    break
                                case .translated:
                                    display = .translated(code)
                                case .bilingual:
                                    display = .bilingual(code)
                                }
                            }
                        }
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }

                Picker("", selection: modeBinding) {
                    Text(TXL.t("editor.original", "Original"))
                        .tag(Mode.original)
                    Text(TXFormat.languageName(lang))
                        .tag(Mode.translated)
                    if editor.hasSegments {
                        Text(TXL.t("editor.translation.both", "Ambos"))
                            .tag(Mode.bilingual)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .accessibilityLabel(TXL.t("editor.translationToggle", "Versión del texto"))
            }
            .onAppear {
                if selectedLanguage.isEmpty {
                    selectedLanguage = currentLanguage
                }
            }
        }
    }
}

/// 44 pt bar once the header scrolls away, and always in short windows.
struct CompactDocumentBar: View {
    @ObservedObject var editor: DocumentEditor
    @Binding var display: TranslationDisplay

    private static let titleWidth: CGFloat = 180

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(.full)
            row(.icons)
            row(.menu)
        }
        .padding(.horizontal, TX.Space.s32)
        .frame(height: TX.Size.compactBar)
        .background(TX.Colors.bgWindow.opacity(0.97))
        .overlay(alignment: .bottom) { TXSeparator() }
    }

    /// The title always has room for some words.
    private func row(_ room: DocumentViewOptions.Room) -> some View {
        HStack(spacing: TX.Space.s16) {
            Text(editor.document.title)
                .font(TX.Typography.uiSemibold)
                .foregroundStyle(TX.Colors.textPrimary)
                .lineLimit(1)
                .frame(minWidth: Self.titleWidth, idealWidth: Self.titleWidth, maxWidth: .infinity, alignment: .leading)
                .help(editor.document.title)
            DocumentViewOptions(editor: editor, display: $display, room: room)
        }
    }
}

/// Translation: read-only, copyable (spec 6.19). Stored as full text per language in this version.
struct TranslationReadingView: View {
    let text: String
    let language: String
    let style: TX.TextStyle

    var body: some View {
        VStack(alignment: .leading, spacing: TX.Space.s16) {
            Text(TXL.f("translation.readOnly", "Traducción al %@ · solo lectura", TXFormat.languageName(language).lowercased()))
                .font(TX.Typography.secondary)
                .foregroundStyle(TX.Colors.textSecondary)
            Text(text)
                .txStyle(style)
                .foregroundStyle(TX.Colors.textPrimary)
                .textSelection(.enabled)
                .frame(maxWidth: style.readingWidth, alignment: .leading)
        }
        .padding(.top, TX.Space.s16)
    }
}

/// Documents without segments (YouTube subtitles, old plain-text imports).
struct PlainTextReadingView: View {
    let text: String
    let language: String
    let style: TX.TextStyle

    var body: some View {
        let paragraphs = ParagraphBreaks.paragraphs(fromPlainText: text, language: language)
        VStack(alignment: .leading, spacing: TX.Space.s16) {
            Text(TXL.t("editor.plainText.note", "Este documento no tiene segmentos con tiempo: se muestra como texto continuo."))
                .font(TX.Typography.secondary)
                .foregroundStyle(TX.Colors.textSecondary)
            VStack(alignment: .leading, spacing: TX.Space.s16) {
                ForEach(Array(paragraphs.enumerated()), id: \.offset) { _, paragraph in
                    Text(paragraph)
                        .txStyle(style)
                        .foregroundStyle(TX.Colors.textPrimary)
                        .textSelection(.enabled)
                }
            }
            .frame(maxWidth: style.readingWidth, alignment: .leading)
            .txReadingDirection(of: text)
        }
        .padding(.top, TX.Space.s16)
    }
}
