import SwiftUI
import UniformTypeIdentifiers

/// One window, three regions (spec 4): Historial, work area, inspector on request.
struct MainWindowView: View {
    @EnvironmentObject var workspace: WorkspaceState
    @EnvironmentObject var localizationManager: LocalizationManager
    @ObservedObject private var library = LibraryStore.shared
    @ObservedObject private var jobs = JobManager.shared
    @ObservedObject private var onboarding = OnboardingState.shared
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @Environment(\.undoManager) private var undoManager
    @State private var dropState: DropState = .none
    /// Only what the screens ask about the size: with the size itself, everything would be made again with each point of a resize.
    @State private var isCompactHeight = false
    @State private var isNarrow = false

    enum DropState { case none, valid, invalid }

    var body: some View {
        Group {
            if onboarding.isShowingWizard {
                WizardView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(TX.Colors.bgWindow)
            } else {
                splitView
            }
        }
        .frame(minWidth: TX.Window.minimum.width, minHeight: TX.Window.minimum.height - TX.Size.toolbar)
        .background(GeometryReader { geo in
            Color.clear
                .onAppear { windowResized(geo.size) }
                .txOnChange(of: geo.size) { windowResized($0) }
        })
        .environment(\.isCompactHeight, isCompactHeight)
        .environment(\.isNarrowWorkArea, isNarrow)
        .environment(\.isDropTargeted, dropState == .valid)
        .sheet(item: $workspace.sheet) { sheet in sheetView(sheet) }
        .onAppear {
            WindowCoordinator.openMainWindowAction = { openWindow(id: WindowCoordinator.mainWindowID) }
            SettingsNavigator.shared.openAction = { openSettings() }
        }
    }

    // MARK: Split view

    private var splitView: some View {
        NavigationSplitView(columnVisibility: $workspace.columnVisibility) {
            SidebarView()
                .navigationSplitViewColumnWidth(min: TX.Size.sidebarMin, ideal: TX.Size.sidebar, max: TX.Size.sidebarMax)
        } detail: {
            workArea
                .frame(minWidth: TX.Size.workspaceMin)
                .onGeometryChange(for: Bool.self) { $0.size.width < TX.Size.narrowWorkArea } action: { isNarrow = $0 }
                .inspector(isPresented: Binding(get: { workspace.inspectorVisible }, set: { workspace.inspectorRequested = $0 })) {
                    if let id = workspace.currentDocumentId, let session = DocumentSessions.shared.session(for: id) {
                        InspectorView(editor: session.editor)
                            .inspectorColumnWidth(min: TX.Size.inspectorMin, ideal: TX.Size.inspector, max: TX.Size.inspectorMax)
                    }
                }
            .background(TX.Colors.bgWindow)
            .navigationTitle(title)
            .navigationSubtitle(subtitle)
            .toolbar { MainToolbar(selectedDocuments: workspace.selectedDocumentIds.count, isTitleHidden: showsItsTitle) }
            .modifier(ToolbarTitle(isHidden: showsItsTitle))
        }
        .navigationSplitViewStyle(.balanced)
        .onDrop(of: [.fileURL], delegate: WindowDropDelegate(state: $dropState))
    }

    /// Below 1040 pt the inspector closes first, and returns with the width (spec 4.4).
    private func windowResized(_ size: CGSize) {
        let isCompact = size.height < TX.Window.compactHeight
        if isCompact != isCompactHeight { isCompactHeight = isCompact }
        let collapse = size.width < TX.Size.inspectorCollapseWidth
        if collapse != workspace.inspectorCollapsedByWidth { workspace.inspectorCollapsedByWidth = collapse }
    }

    // MARK: Work area

    private var workArea: some View {
        VStack(spacing: 0) {
            BannerStack()
            ZStack {
                route
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if showsDropOverlay { dropOverlay }
                ToastHost()
            }
        }
        .background(translationDriver)
        .onReceive(NotificationCenter.default.publisher(for: .adjustTimesRequested)) { note in
            guard let id = note.object as? UUID, let editor = CommandRouter.shared.editor else { return }
            editor.scrollRequest = .init(id: id, anchor: .center, animated: false)
            AdjustTimesRequest.shared.segmentId = id
        }
        .accessibilityElement(children: .contain)
    }

    /// Apple Translation sessions only exist inside `.translationTask`; kept at the window root so
    /// a translation continues when the inspector tab changes.
    @ViewBuilder private var translationDriver: some View {
        if #available(macOS 15.0, *) {
            AppleTranslationDriver(controller: TranslationController.shared)
        }
    }

    @ViewBuilder private var route: some View {
        switch workspace.route {
        case .home:
            // The last document is about to open: Inicio would only blink.
            if library.state != .ready, UserDefaults.standard.string(forKey: "restore.documentId") != nil {
                Color.clear
            } else {
                HomeView()
            }
        case .job(let id):
            if let job = jobs.job(id), job.status != .completed {
                JobView(job: job)
            } else if library.contains(id) {
                DocumentView(documentId: id).onAppear { workspace.open(document: id) }
            } else {
                HomeView()
            }
        case .live:
            LiveRecordingView()
        case .document(let id):
            if library.contains(id) {
                DocumentView(documentId: id).id(id)
            } else if library.state != .ready {
                Color.clear
            } else {
                HomeView().onAppear { workspace.goHome() }
            }
        case .ask:
            AskView()
        case .trash:
            TrashView()
        }
    }

    /// Inicio lights its own zone.
    private var showsDropOverlay: Bool {
        dropState == .invalid || (dropState == .valid && workspace.route != .home)
    }

    private var dropOverlay: some View {
        ZStack {
            TX.Colors.bgWindow.opacity(0.85)
            RoundedRectangle(cornerRadius: TX.Radius.dropZone, style: .continuous)
                .strokeBorder(dropState == .valid ? TX.Colors.accentFill : TX.Colors.border,
                              style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                .padding(TX.Space.s8)
            Text(dropState == .valid
                 ? TXL.t("drop.valid", "Suelta para añadir")
                 : TXL.t("drop.invalid", "Este tipo de archivo no se puede transcribir"))
                .font(TX.Typography.sectionTitle)
                .foregroundStyle(dropState == .valid ? TX.Colors.textPrimary : TX.Colors.textSecondary)
        }
        .allowsHitTesting(false)
    }

    // MARK: Title

    /// The view starts with its own title, so the bar does not say it again.
    private var showsItsTitle: Bool {
        guard workspace.selectedDocumentIds.count < 2 else { return false }
        switch workspace.route {
        case .document, .job, .ask, .trash: return true
        case .home, .live: return false
        }
    }

    private var title: String {
        let selected = workspace.selectedDocumentIds
        if selected.count > 1 { return TXL.f("toolbar.selectedCount", "%d seleccionadas", selected.count) }
        switch workspace.route {
        case .home: return TXL.t("toolbar.newTranscription", "Nueva transcripción")
        case .job(let id): return jobs.job(id)?.displayTitle ?? "Transcriptor X"
        case .live: return TXL.t("live.title", "Grabación")
        case .document(let id): return DocumentSessions.shared.session(for: id)?.editor.document.title ?? library.item(id)?.title ?? ""
        case .ask: return TXL.t("ask.title", "Preguntar al historial")
        case .trash: return TXL.t("trash.title", "Eliminados recientemente")
        }
    }

    private var subtitle: String {
        var parts: [String] = []
        if case .document(let id) = workspace.route, let item = library.item(id) {
            parts.append(TXFormat.longDateTime(item.createdAt).components(separatedBy: ",").first ?? "")
            if item.duration > 0 { parts.append(TXFormat.shortDuration(item.duration)) }
        }
        // «2 en cola» when the current view is not the queue (spec 4.2).
        let active = jobs.activeCount
        if active > 0, !isOnQueue {
            parts.append(TXL.f("toolbar.queueCount", "%d en cola", active))
        }
        return parts.joined(separator: " · ")
    }

    private var isOnQueue: Bool {
        if case .job = workspace.route { return true }
        return false
    }

    // MARK: Sheets

    @ViewBuilder private func sheetView(_ sheet: WorkspaceSheet) -> some View {
        switch sheet {
        case .url(let prefill, let fromScheme, let jobId):
            LinkSheet(prefill: prefill, fromScheme: fromScheme, existingJobId: jobId)
                .environmentObject(workspace)
        case .export(let request):
            ExportSheet(request: request)
                .environmentObject(workspace)
        case .diagnostics:
            DiagnosticsSheet()
        case .accessibilityPermission:
            AccessibilityPermissionSheet()
        case .recordOptions:
            VStack(alignment: .trailing, spacing: 0) {
                RecordPopover()
                Button(TXL.t("common.close", "Cerrar")) { workspace.sheet = nil }
                    .buttonStyle(TXBorderlessButtonStyle())
                    .keyboardShortcut(.cancelAction)
                    .padding([.horizontal, .bottom], TX.Space.s16)
            }
        }
    }
}

/// The window keeps its title for the Window menu and Mission Control.
private struct ToolbarTitle: ViewModifier {
    let isHidden: Bool

    func body(content: Content) -> some View {
        // Before macOS 26 nothing would keep the buttons at the end of the bar.
        if #available(macOS 26.0, *) {
            content.toolbar(removing: isHidden ? .title : nil)
        } else {
            content
        }
    }
}

// MARK: - Environment

private struct CompactHeightKey: EnvironmentKey { static let defaultValue = false }
private struct DropTargetedKey: EnvironmentKey { static let defaultValue = false }
private struct NarrowWorkAreaKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// Window shorter than 600 pt: compact document header and 44 pt player (spec 4.4).
    var isCompactHeight: Bool {
        get { self[CompactHeightKey.self] }
        set { self[CompactHeightKey.self] = newValue }
    }
    /// A file that can be transcribed is over the window.
    var isDropTargeted: Bool {
        get { self[DropTargetedKey.self] }
        set { self[DropTargetedKey.self] = newValue }
    }
    /// There is no room for the times beside the text.
    var isNarrowWorkArea: Bool {
        get { self[NarrowWorkAreaKey.self] }
        set { self[NarrowWorkAreaKey.self] = newValue }
    }
}

// MARK: - Drop anywhere in the window (spec 6.3)

struct WindowDropDelegate: DropDelegate {
    @Binding var state: MainWindowView.DropState

    static let accepted: [UTType] = [.audiovisualContent, .audio, .movie, UTType(filenameExtension: "transcriptor") ?? .data]

    func validateDrop(info: DropInfo) -> Bool {
        info.hasItemsConforming(to: Self.accepted)
    }

    func dropEntered(info: DropInfo) {
        state = validateDrop(info: info) ? .valid : .invalid
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: validateDrop(info: info) ? .copy : .forbidden)
    }

    func dropExited(info: DropInfo) { state = .none }

    func performDrop(info: DropInfo) -> Bool {
        state = .none
        guard validateDrop(info: info) else { return false }
        let providers = info.itemProviders(for: [.fileURL])
        Task { @MainActor in
            var urls: [URL] = []
            for provider in providers {
                if let url = await loadURL(provider), FileInputService.isSupported(url) || url.pathExtension == ProjectPackage.fileExtension {
                    urls.append(url)
                }
            }
            WorkspaceState.shared.addImports(urls)
        }
        return true
    }

    private func loadURL(_ provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            _ = provider.loadObject(ofClass: URL.self) { url, _ in continuation.resume(returning: url) }
        }
    }
}
