import SwiftUI
import UniformTypeIdentifiers

/// Historial (spec 4.2, 6.6, 6.13): search, «En proceso» and the history grouped by date
/// in one list. Jobs and documents are representations of `JobManager` and `LibraryStore`.
struct SidebarView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject var workspace: WorkspaceState
    @ObservedObject var library = LibraryStore.shared
    @ObservedObject var jobs = JobManager.shared
    @ObservedObject var models = ModelDownloadCenter.shared
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @FocusState private var searchFocused: Bool
    @FocusState private var listFocused: Bool
    @State private var dragging: UUID?

    private var inProcess: [TranscriptionJob] { jobs.inProcessJobs }
    private var isEmpty: Bool { library.items.isEmpty && inProcess.isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            if !HistorySearch.isNative, !isEmpty || !library.query.isEmpty {
                searchField
                    .padding(.horizontal, TX.Space.s16)
                    .padding(.top, TX.Space.s8)
                    .padding(.bottom, TX.Space.s8)
            }
            content
            footer
        }
        .background { sidebarBackground }
        .modifier(HistorySearch(query: $library.query, focusToken: workspace.focusHistorySearchToken, onSubmit: openFirstResult))
        .txOnChange(of: workspace.focusHistorySearchToken) { _ in searchFocused = true }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(TXL.t("region.history", "Historial"))
    }

    @ViewBuilder private var sidebarBackground: some View {
        if #available(macOS 26.0, *) {
            // The system draws it.
            EmptyView()
        } else if reduceTransparency {
            TX.Colors.bgSidebarSolid.ignoresSafeArea()
        } else {
            TX.Colors.bgSidebarTint.ignoresSafeArea()
        }
    }

    // MARK: Search

    private var searchField: some View {
        HStack(spacing: TX.Space.s8) {
            Image(systemName: "magnifyingglass")
                .font(TX.Typography.secondary)
                .foregroundStyle(TX.Colors.textTertiary)
                .accessibilityHidden(true)
            TextField(TXL.t("history.search.placeholder", "Buscar"), text: $library.query)
                .textFieldStyle(.plain)
                .font(TX.Typography.ui)
                .focused($searchFocused)
                .onSubmit { openFirstResult() }
                .onExitCommand { library.query = ""; searchFocused = false }
                .accessibilityLabel(TXL.t("history.search.a11y", "Buscar en el historial"))
            if !library.query.isEmpty {
                Button { library.query = "" } label: {
                    Image(systemName: "xmark.circle.fill").font(TX.Typography.secondary)
                        .frame(width: TX.Size.controlSmall, height: TX.Size.controlSmall)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(TX.Colors.textTertiary)
                .help(TXL.t("history.search.clear", "Borrar búsqueda"))
                .accessibilityLabel(TXL.t("history.search.clear", "Borrar búsqueda"))
            }
        }
        .padding(.horizontal, TX.Space.s8)
        .frame(height: TX.Size.control)
        .background(RoundedRectangle(cornerRadius: TX.Radius.control, style: .continuous).fill(TX.Colors.bgControl.opacity(0.6)))
        .help(TXL.t("history.search.help", "Buscar en el historial ⇧⌘F"))
    }

    // MARK: Content

    @ViewBuilder private var content: some View {
        if library.state == .migrating {
            migrationState
        } else if let results = library.searchResults, !library.query.isEmpty {
            searchList(results)
        } else if isEmpty && library.state == .ready {
            VStack(spacing: TX.Space.s16) {
                Text(TXL.t("history.empty", "Aquí aparecerán tus transcripciones"))
                    .font(TX.Typography.ui)
                    .foregroundStyle(TX.Colors.textSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, TX.Space.s16)
                    .padding(.top, TX.Space.s64)
                SampleButton()
                Spacer()
            }
            .frame(maxWidth: .infinity)
        } else {
            mainList
        }
    }

    private var migrationState: some View {
        VStack(alignment: .leading, spacing: TX.Space.s8) {
            Text(TXL.t("history.migrating", "Actualizando el historial…"))
                .font(TX.Typography.ui)
                .foregroundStyle(TX.Colors.textSecondary)
            TXProgressLine(kind: .indeterminate)
            Spacer()
        }
        .padding(TX.Space.s16)
        .accessibilityElement(children: .combine)
    }

    private var mainList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: []) {
                    if !inProcess.isEmpty {
                        TXGroupHeader(title: TXL.t("history.group.inProcess", "En proceso"), trailing: "\(inProcess.count)")
                            .padding(.horizontal, TX.Space.s16)
                            .padding(.top, TX.Space.s8)
                            .padding(.bottom, TX.Space.s4)
                        ForEach(inProcess) { job in
                            QueueRow(job: job, isSelected: workspace.selection.contains(.job(job.id)), listFocused: listFocused)
                                .id(SidebarID.job(job.id))
                                .padding(.horizontal, TX.Space.s8)
                                .contentShape(Rectangle())
                                .onTapGesture { tap(.job(job.id)) }
                                .accessibilityAction { workspace.select([.job(job.id)]) }
                                .contextMenu { QueueContextMenu(job: job) }
                                .onDrag {
                                    dragging = job.id
                                    return NSItemProvider(object: job.id.uuidString as NSString)
                                }
                                .onDrop(of: [.text], delegate: QueueDropDelegate(target: job.id, dragging: $dragging))
                        }
                    }
                    ForEach(library.sections) { section in
                        TXGroupHeader(title: section.title)
                            .padding(.horizontal, TX.Space.s16)
                            .padding(.top, TX.Space.s16)
                            .padding(.bottom, TX.Space.s4)
                        ForEach(section.items) { item in
                            HistoryRow(item: item,
                                       isSelected: workspace.selection.contains(.document(item.id)),
                                       listFocused: listFocused,
                                       isNew: workspace.recentlyCompleted.contains(item.id))
                                .id(SidebarID.document(item.id))
                                .padding(.horizontal, TX.Space.s8)
                                .contentShape(Rectangle())
                                .onTapGesture { tap(.document(item.id)) }
                                .accessibilityAction { workspace.select([.document(item.id)]) }
                                .contextMenu { HistoryContextMenu(itemId: item.id) }
                        }
                    }
                }
                .padding(.bottom, TX.Space.s8)
                .animation(TX.Motion.respecting(reduceMotion, TX.Motion.jobCompleted), value: inProcess.map(\.id))
            }
            .contextMenu {
                Button(TXL.t("history.exportAll", "Exportar todo el historial…")) {
                    workspace.sheet = .export(ExportRequest(documentIds: library.items.map(\.id), wholeHistory: true))
                }
                .disabled(library.items.isEmpty)
            }
            .focusable()
            .txCustomFocusRing()
            .focused($listFocused)
            .onMoveCommand { direction in move(direction, proxy: proxy) }
            .onKeyDown(active: listFocused) { event in
                switch (event.keyCode, event.txModifiers) {
                case (KeyCode.returnKey, []), (KeyCode.enter, []):
                    return openSelection()
                case (KeyCode.delete, .command):
                    trashSelection(); return true
                default:
                    return false
                }
            }
            .accessibilityLabel(TXL.t("history.list.a11y", "Lista del historial"))
        }
    }

    private func searchList(_ results: SearchResults) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if results.hits.isEmpty {
                    VStack(spacing: TX.Space.s8) {
                        Text(TXL.f("history.search.none", "Nada coincide con «%@»", results.query))
                            .font(TX.Typography.ui)
                            .foregroundStyle(TX.Colors.textSecondary)
                            .multilineTextAlignment(.center)
                        Button(TXL.t("history.search.clear", "Borrar búsqueda")) { library.query = "" }
                            .buttonStyle(TXBorderlessButtonStyle())
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, TX.Space.s64)
                } else {
                    Text(TXL.f("history.search.count", "%@ en %@",
                               TXL.n("history.search.matches", "%d coincidencia", "%d coincidencias", results.totalMatches),
                               TXL.n("history.search.docs", "%d transcripción", "%d transcripciones", results.hits.count)))
                        .font(TX.Typography.meta)
                        .foregroundStyle(TX.Colors.textTertiary)
                        .padding(.horizontal, TX.Space.s16)
                        .padding(.vertical, TX.Space.s8)
                    ForEach(results.hits) { hit in
                        SearchResultRow(hit: hit, isSelected: workspace.selection.contains(.document(hit.id)))
                            .padding(.horizontal, TX.Space.s8)
                            .contentShape(Rectangle())
                            .onTapGesture { openResult(hit) }
                            .accessibilityAction { openResult(hit) }
                            .contextMenu { HistoryContextMenu(itemId: hit.id) }
                    }
                }
            }
        }
    }

    // MARK: Footer

    private var footer: some View {
        VStack(spacing: 0) {
            TXSeparator()
            Button { workspace.route = .ask } label: {
                HStack(spacing: TX.Space.s8) {
                    Image(systemName: "text.magnifyingglass").font(TX.Typography.ui).frame(width: 16).accessibilityHidden(true)
                    Text(TXL.t("ask.title", "Preguntar al historial")).font(TX.Typography.ui).lineLimit(1)
                    Spacer()
                }
                .foregroundStyle(TX.Colors.textPrimary)
                .padding(.horizontal, TX.Space.s8)
                .frame(height: TX.Size.control)
            }
            .buttonStyle(TXRowButtonStyle(isSelected: workspace.route == .ask))
            .padding(.horizontal, TX.Space.s8)
            .padding(.top, TX.Space.s8)
            Button { workspace.showTrash() } label: {
                HStack(spacing: TX.Space.s8) {
                    Image(systemName: "trash").font(TX.Typography.ui).frame(width: 16).accessibilityHidden(true)
                    Text(TXL.t("trash.title", "Eliminados recientemente"))
                        .font(TX.Typography.ui)
                        .lineLimit(1)
                    Spacer()
                    if !library.trash.isEmpty {
                        Text("\(library.trash.count)")
                            .font(TX.Typography.meta)
                            .foregroundStyle(TX.Colors.textTertiary)
                    }
                }
                .foregroundStyle(TX.Colors.textPrimary)
                .padding(.horizontal, TX.Space.s8)
                .frame(height: TX.Size.control)
            }
            .buttonStyle(TXRowButtonStyle(isSelected: workspace.route == .trash))
            .padding(.horizontal, TX.Space.s8)
            .padding(.top, TX.Space.s8)
            .accessibilityValue(library.trash.isEmpty ? "" : "\(library.trash.count)")

            ModelStatusLine()
                .padding(.horizontal, TX.Space.s16)
                .padding(.vertical, TX.Space.s8)
        }
    }

    // MARK: Interaction

    private func tap(_ id: SidebarID) {
        let flags = NSEvent.modifierFlags
        listFocused = true
        if flags.contains(.command) {
            var s = workspace.selection
            if s.contains(id) { s.remove(id) } else { s.insert(id) }
            workspace.select(s)
        } else if flags.contains(.shift), let anchor = workspace.selection.first {
            let order = orderedIds
            if let a = order.firstIndex(of: anchor), let b = order.firstIndex(of: id) {
                workspace.select(Set(order[min(a, b)...max(a, b)]))
            }
        } else {
            workspace.select([id])
        }
    }

    private var orderedIds: [SidebarID] {
        inProcess.map { .job($0.id) } + library.sections.flatMap { $0.items.map { SidebarID.document($0.id) } }
    }

    private func move(_ direction: MoveCommandDirection, proxy: ScrollViewProxy) {
        let order = orderedIds
        guard !order.isEmpty else { return }
        let flags = NSEvent.modifierFlags
        // ⌥⌘↑ / ⌥⌘↓: priority, only with the queue focused.
        if flags.contains(.option) && flags.contains(.command),
           workspace.selection.count == 1, case .job(let id)? = workspace.selection.first {
            if direction == .up, jobs.canMove(id, .up) { jobs.move(id, .up) }
            if direction == .down, jobs.canMove(id, .down) { jobs.move(id, .down) }
            return
        }
        let current = workspace.selection.compactMap { order.firstIndex(of: $0) }
        let index: Int
        switch direction {
        case .up: index = max((current.min() ?? order.count) - 1, 0)
        case .down: index = min((current.max() ?? -1) + 1, order.count - 1)
        default: return
        }
        if flags.contains(.shift), let anchor = current.first {
            workspace.select(Set(order[min(anchor, index)...max(anchor, index)]))
        } else {
            workspace.selectWithKeys([order[index]])
        }
        proxy.scrollTo(order[index])
    }

    private func openSelection() -> Bool {
        guard workspace.selection.count == 1, let only = workspace.selection.first else { return false }
        workspace.select([only])
        return true
    }

    private func trashSelection() {
        let ids = workspace.selectedDocumentIds
        guard !ids.isEmpty else { return }
        HistoryActions.moveToTrash(ids)
    }

    private func openFirstResult() {
        if let hit = library.searchResults?.hits.first { openResult(hit) }
    }

    private func openResult(_ hit: SearchHit) {
        workspace.open(document: hit.id)
        // Jump to the first match and leave the editor's find bar open with the term.
        PendingFind.shared.request(document: hit.id, query: library.searchResults?.query ?? library.query)
    }
}

/// The search field of the system, where it can be focused with ⇧⌘F.
/// For whoever has nothing yet and wants to see how it ends.
private struct SampleButton: View {
    @State private var isPreparing = false

    var body: some View {
        Button(TXL.t("wizard.sample", "Ver un ejemplo")) {
            isPreparing = true
            Task {
                defer { isPreparing = false }
                do {
                    try await SampleAudio.open()
                } catch {
                    AppLogger.shared.logError(error, context: "Sample failed", category: .app)
                    WorkspaceState.shared.showToast(ToastItem(
                        icon: .error, text: TXL.t("wizard.sample.failed", "No se pudo crear el ejemplo. Prueba con un archivo tuyo.")))
                }
            }
        }
        .buttonStyle(TXSecondaryButtonStyle())
        .disabled(isPreparing)
    }
}

private struct HistorySearch: ViewModifier {
    static var isNative: Bool { if #available(macOS 15.0, *) { return true } else { return false } }

    @Binding var query: String
    let focusToken: Int
    let onSubmit: () -> Void
    @FocusState private var focused: Bool

    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content
                .searchable(text: $query, placement: .sidebar, prompt: TXL.t("history.search.placeholder", "Buscar"))
                .searchFocused($focused)
                .onSubmit(of: .search, onSubmit)
                .txOnChange(of: focusToken) { _ in focused = true }
        } else {
            content
        }
    }
}

/// Passes a search from the history to the editor that is about to open.
@MainActor
final class PendingFind: ObservableObject {
    static let shared = PendingFind()
    @Published private(set) var request: (UUID, String)?
    func request(document: UUID, query: String) { request = (document, query) }
    func consume(for document: UUID) -> String? {
        guard let r = request, r.0 == document else { return nil }
        request = nil
        return r.1
    }
}

// MARK: - Rows

struct QueueRow: View {
    let job: TranscriptionJob
    let isSelected: Bool
    let listFocused: Bool
    @ObservedObject private var models = ModelDownloadCenter.shared
    @State private var hovering = false

    var body: some View {
        let p = JobPresentation(job)
        HStack(alignment: .center, spacing: TX.Space.s8) {
            ZStack {
                Image(systemName: job.source.systemImage)
                    .font(TX.Typography.ui)
                    .foregroundStyle(TX.Colors.textSecondary)
                    .opacity(hovering && canDrag ? 0 : 1)
                if hovering && canDrag {
                    Image(systemName: "line.3.horizontal")
                        .font(TX.Typography.meta)
                        .foregroundStyle(TX.Colors.textTertiary)
                }
            }
            .frame(width: 16)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: TX.Space.s4) {
                HStack(spacing: TX.Space.s8) {
                    Text(p.title)
                        .font(TX.Typography.uiMedium)
                        .foregroundStyle(TX.Colors.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let tag = p.tag, job.status == .recoverable {
                        TXStatusTag(text: tag.0, kind: tag.1)
                    }
                }
                Text(p.statusLine)
                    .font(TX.Typography.meta)
                    .foregroundStyle(job.status == .failed ? TX.Colors.error : TX.Colors.textSecondary)
                    .lineLimit(1)
                if let kind = p.progress {
                    TXProgressLine(kind: kind)
                        .padding(.top, TX.Space.s4)
                }
            }
            Spacer(minLength: 0)
            if hovering, job.canCancel {
                Button {
                    WorkspaceState.shared.cancel(job: job.id)
                } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(TXIconButtonStyle(iconSize: 13))
                    .help(TXL.t("job.cancel", "Cancelar trabajo"))
                    .accessibilityLabel(TXL.t("job.cancel", "Cancelar trabajo"))
            }
        }
        .padding(.horizontal, TX.Space.s8)
        .frame(minHeight: TX.Size.queueRow)
        .background(
            RoundedRectangle(cornerRadius: TX.Radius.row, style: .continuous)
                .fill(isSelected ? (listFocused ? TX.Colors.selectionRow : TX.Colors.selectionRowInactive) : (hovering ? TX.Colors.bgHover : .clear))
        )
        .onHover { hovering = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(p.accessibilityLabel)
        .accessibilityValue(p.accessibilityValue ?? "")
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
        .accessibilityAction(named: TXL.t("job.priority.up", "Subir prioridad")) { JobManager.shared.move(job.id, .up) }
        .accessibilityAction(named: TXL.t("job.priority.down", "Bajar prioridad")) { JobManager.shared.move(job.id, .down) }
        .accessibilityAction(named: TXL.t("job.cancel", "Cancelar trabajo")) { WorkspaceState.shared.cancel(job: job.id) }
    }

    /// The first row (active job) cannot move.
    private var canDrag: Bool { job.status != .processing }
}

struct QueueContextMenu: View {
    let job: TranscriptionJob
    var body: some View {
        let jobs = JobManager.shared
        if job.status == .recoverable {
            Button(TXL.t("recovery.resume", "Reanudar")) { jobs.retry(jobId: job.id) }
            Button(TXL.t("recovery.discard", "Descartar…")) { RecoveryActions.confirmDiscard(job) }
            Divider()
        }
        if job.status == .failed {
            Button(TXL.t("common.retry", "Reintentar")) { jobs.retry(jobId: job.id) }
            Button(TXL.t("job.removeFromQueue", "Quitar de la cola")) { jobs.remove(jobId: job.id) }
            Divider()
        }
        if job.status != .processing {
            Button(TXL.t("job.move.top", "Mover al principio")) { jobs.move(job.id, .top) }.disabled(!jobs.canMove(job.id, .top))
            Button(TXL.t("job.move.up", "Subir")) { jobs.move(job.id, .up) }.disabled(!jobs.canMove(job.id, .up))
            Button(TXL.t("job.move.down", "Bajar")) { jobs.move(job.id, .down) }.disabled(!jobs.canMove(job.id, .down))
            Button(TXL.t("job.move.bottom", "Mover al final")) { jobs.move(job.id, .bottom) }.disabled(!jobs.canMove(job.id, .bottom))
        }
        if job.canCancel {
            Divider()
            Button(TXL.t("job.cancel", "Cancelar trabajo")) { WorkspaceState.shared.cancel(job: job.id) }
        }
        if job.fileURL.isFileURL {
            Divider()
            Button(TXL.t("common.showInFinder", "Mostrar en Finder")) {
                NSWorkspace.shared.activateFileViewerSelecting([job.fileURL])
            }
        }
    }
}

private struct QueueDropDelegate: DropDelegate {
    let target: UUID
    @Binding var dragging: UUID?

    func dropEntered(info: DropInfo) {
        guard let dragging, dragging != target else { return }
        let jobs = JobManager.shared
        guard let from = jobs.inProcessJobs.firstIndex(where: { $0.id == dragging }),
              let to = jobs.inProcessJobs.firstIndex(where: { $0.id == target }),
              jobs.job(target)?.status != .processing, jobs.job(dragging)?.status != .processing else { return }
        let steps = to - from
        for _ in 0..<abs(steps) { jobs.move(dragging, steps > 0 ? .down : .up) }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
    func performDrop(info: DropInfo) -> Bool { dragging = nil; return true }
}

struct HistoryRow: View {
    let item: HistoryItem
    let isSelected: Bool
    let listFocused: Bool
    var isNew = false
    @State private var hovering = false

    var body: some View {
        HStack(spacing: TX.Space.s8) {
            Group {
                // As the mail that has not been read.
                if isNew {
                    Circle().fill(TX.Colors.success).frame(width: 8, height: 8).transition(.opacity)
                } else if let symbol = item.symbol { Image(systemName: symbol) } else { Color.clear }
            }
            .font(TX.Typography.ui)
            .foregroundStyle(TX.Colors.textSecondary)
            .frame(width: 16)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: TX.Space.s4) {
                HStack(spacing: TX.Space.s8) {
                    Text(item.title)
                        .font(TX.Typography.uiMedium)
                        .foregroundStyle(TX.Colors.textPrimary)
                        .lineLimit(1)
                        // Recordings share how they start.
                        .truncationMode(.middle)
                        .help(item.title)
                }
                Text(item.metadataLine)
                    .font(TX.Typography.meta)
                    .foregroundStyle(isSelected ? TX.Colors.textSecondary : TX.Colors.textTertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if item.hasFavorites {
                Image(systemName: "star.fill")
                    .font(TX.Typography.meta)
                    .foregroundStyle(TX.Colors.textPrimary)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, TX.Space.s8)
        .frame(minHeight: TX.Size.historyRow)
        .background(
            RoundedRectangle(cornerRadius: TX.Radius.row, style: .continuous)
                .fill(isSelected ? (listFocused ? TX.Colors.selectionRow : TX.Colors.selectionRowInactive) : (hovering ? TX.Colors.bgHover : .clear))
        )
        .onHover { hovering = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.accessibilityLabel + (isNew ? ", " + TXL.t("job.status.ready", "Lista") : "") + (item.hasFavorites ? ", " + TXL.t("a11y.hasFavorites", "con favoritos") : ""))
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
        .accessibilityAction(named: TXL.t("history.export", "Exportar…")) { HistoryActions.export([item.id]) }
        .accessibilityAction(named: TXL.t("history.saveProject", "Guardar como proyecto…")) { HistoryActions.saveProject(item.id) }
        .accessibilityAction(named: TXL.t("history.moveToTrash", "Mover a Eliminados recientemente")) { HistoryActions.moveToTrash([item.id]) }
    }
}

struct SearchResultRow: View {
    let hit: SearchHit
    let isSelected: Bool
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: TX.Space.s4) {
            Text(hit.item.title)
                .font(TX.Typography.uiMedium)
                .foregroundStyle(TX.Colors.textPrimary)
                .lineLimit(1)
            Text(highlighted)
                .font(TX.Typography.secondary)
                .foregroundStyle(TX.Colors.textSecondary)
                .lineLimit(2)
        }
        .padding(.horizontal, TX.Space.s8)
        .padding(.vertical, TX.Space.s8)
        .frame(minHeight: TX.Size.historyRowSearch, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: TX.Radius.row, style: .continuous)
                .fill(isSelected ? TX.Colors.selectionRow : (hovering ? TX.Colors.bgHover : .clear))
        )
        .onHover { hovering = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    private var highlighted: AttributedString {
        var a = AttributedString(hit.snippet)
        for r in hit.matchRanges {
            guard let lower = AttributedString.Index(r.lowerBound, within: a),
                  let upper = AttributedString.Index(r.upperBound, within: a) else { continue }
            a[lower..<upper].font = TX.Typography.secondaryMedium.font.weight(.semibold)
            a[lower..<upper].foregroundColor = TX.Colors.textPrimary
        }
        return a
    }
}

/// The model that is loading, working or kept ready. Nothing when there is none (spec 6.3).
struct ModelStatusLine: View {
    @ObservedObject private var jobs = JobManager.shared
    @ObservedObject private var memory = ModelMemoryManager.shared
    @State private var showsDetails = false

    var body: some View {
        if let id = jobs.modelInUse {
            let text = status(of: ModelCatalog.descriptor(id: id)?.displayName ?? id)
            Button { showsDetails.toggle() } label: {
                HStack(spacing: TX.Space.s8) {
                    Image(systemName: "memorychip").accessibilityHidden(true)
                    Text(text).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .font(TX.Typography.meta)
                .foregroundStyle(TX.Colors.textSecondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(text)
            .popover(isPresented: $showsDetails, arrowEdge: .top) { details(of: id) }
        }
    }

    private func status(of name: String) -> String {
        if jobs.currentJob?.phase == .loadingModel { return TXL.f("model.status.loading", "Cargando %@…", name) }
        return TXL.f("model.status.ready", "Modelo listo · %@", name)
    }

    private func details(of id: String) -> some View {
        VStack(alignment: .leading, spacing: TX.Space.s8) {
            Text(TXL.t("models.sidebar.detailsTitle", "Estado del modelo"))
                .font(TX.Typography.uiSemibold)
                .foregroundStyle(TX.Colors.textPrimary)
            infoRow(label: TXL.t("models.sidebar.model", "Modelo"), value: ModelCatalog.descriptor(id: id)?.displayName ?? id)
            if let descriptor = ModelCatalog.descriptor(id: id) {
                infoRow(label: TXL.t("models.sidebar.engine", "Motor"), value: descriptor.engine.badge)
                infoRow(label: TXL.t("models.sidebar.compute", "Unidades"), value: descriptor.capabilities.computeUnits.title)
            }
            infoRow(label: TXL.t("models.sidebar.technicalId", "ID técnico"), value: id)
            FreeMemoryButton()
        }
        .padding(TX.Space.s16)
        .frame(width: 280)
    }

    private func infoRow(label: String, value: String) -> some View {
        HStack {
            Text(label).font(TX.Typography.secondary).foregroundStyle(TX.Colors.textSecondary)
            Spacer()
            Text(value).font(TX.Typography.meta).foregroundStyle(TX.Colors.textPrimary)
        }
    }
}
