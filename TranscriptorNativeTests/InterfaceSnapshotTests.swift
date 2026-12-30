import SwiftUI
import XCTest
@testable import TranscriptorNative

/// Draws every screen with sample data, in dark and light: `TX_SNAPSHOTS=<folder>`, `TX_SCREENS=home,job` for some.
@MainActor
final class InterfaceSnapshotTests: XCTestCase {
    private static let work = CGSize(width: 1020, height: 768)
    private static let ids = (0..<5).map { _ in UUID() }
    private static let bundle = Bundle.main.bundleIdentifier!
    private var folder: URL!
    private var savedPreferences: [String: Any]?

    override func setUp() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment["TX_SNAPSHOTS"] else { throw XCTSkip("needs TX_SNAPSHOTS") }
        // The samples are saved in the history, so it must never be the real one.
        let storage = TranscriptionStorage.storageDirectory.standardizedFileURL.path
        try XCTSkipUnless(storage.hasPrefix(FileManager.default.temporaryDirectory.standardizedFileURL.path), "not a temporary history")
        folder = URL(fileURLWithPath: path)
        savedPreferences = UserDefaults.standard.persistentDomain(forName: Self.bundle) ?? [:]
        // The preferences of this Mac do not change the pictures, and the pictures do not change them.
        UserDefaults.standard.setVolatileDomain([
            "onboarding.completed": true, "workspace.inspectorOpen": false, "app_ui_language": environment["TX_LANGUAGE"] ?? "es", "defaults.preset": "", "transcriptSize": "normal", "export.lastFormat": "srt",
            "transcription_settings": try JSONEncoder().encode(TranscriptionSettings.default)
        ], forName: UserDefaults.argumentDomain)
        if let model = environment["TX_AI_MODEL"] {
            let preferences = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
            UserDefaults.standard.setVolatileDomain(
                preferences.merging(["ai.provider": "ollama", "ai.model.ollama": model]) { $1 }, forName: UserDefaults.argumentDomain)
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        UserDefaults.standard.removeVolatileDomain(forName: UserDefaults.argumentDomain)
        if let savedPreferences { UserDefaults.standard.setPersistentDomain(savedPreferences, forName: Self.bundle) }
    }

    func testDocument() async throws {
        let editor = try sampleEditor()
        defer { PlaybackController.shared.unload() }
        try await draw("document", DocumentContent(editor: editor))
        PlaybackController.shared.seek(to: 20)
        editor.select(editor.visible[2].id)
        try await draw("document-selected", DocumentContent(editor: editor))
        try await draw("document-compact", DocumentContent(editor: editor)
            .environment(\.isCompactHeight, true), size: CGSize(width: 720, height: 480))
        editor.beginEditing(editor.visible[1].id)
        try await draw("document-editing", DocumentContent(editor: editor))
        editor.commitEditing(editor.visible[1].id, text: editor.visible[1].text)
        let preferences = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        UserDefaults.standard.setVolatileDomain(preferences.merging([DocumentFormat.timesKey: false]) { $1 }, forName: UserDefaults.argumentDomain)
        try await draw("document-paragraphs", DocumentContent(editor: editor))
        editor.beginEditing(editor.visible[1].id)
        try await draw("document-paragraphs-editing", DocumentContent(editor: editor))
        editor.commitEditing(editor.visible[1].id, text: editor.visible[1].text)
        UserDefaults.standard.setVolatileDomain(preferences, forName: UserDefaults.argumentDomain)
        editor.openFind(replace: false)
        editor.find?.query = "de"
        try await draw("document-find", DocumentContent(editor: editor), size: CGSize(width: 720, height: 600))
        editor.closeFind()
        for tab in InspectorTab.allCases {
            WorkspaceState.shared.setInspectorTab(tab, for: editor.id)
            try await draw("inspector-\(tab.rawValue)", InspectorView(editor: editor), size: CGSize(width: 300, height: 768))
        }
        try await draw("export", ExportSheet(request: ExportRequest(documentIds: [editor.id])), size: CGSize(width: 760, height: 560), settle: 2)
        for kind in ["txt", "docx", "project"] {
            UserDefaults.standard.setVolatileDomain(
                UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain).merging(["export.lastFormat": kind]) { $1 },
                forName: UserDefaults.argumentDomain)
            try await draw("export-\(kind)", ExportSheet(request: ExportRequest(documentIds: [editor.id])), size: CGSize(width: 760, height: 560), settle: 3)
        }
        LibraryStore.shared.reload()
        try await Task.sleep(for: .seconds(1))
        let workspace = WorkspaceState.shared
        workspace.open(document: editor.id)
        workspace.setInspectorTab(.speakers, for: editor.id)
        workspace.inspectorRequested = true
        try await draw("window", MainWindowView(), size: TX.Window.initial, settle: 2, isWindow: true)
        workspace.inspectorRequested = false
        workspace.goHome()
        try await draw("window-home", MainWindowView(), size: TX.Window.minimum, settle: 2, isWindow: true)
    }

    func testHomeAndSidebar() async throws {
        let editor = try sampleEditor()
        try await draw("home", HomeView())
        try await draw("home-narrow", HomeView(), size: CGSize(width: 480, height: 520))
        WorkspaceState.shared.importChips = [
            ImportChip(url: URL(fileURLWithPath: "/x/Entrevista con el equipo de datos.m4a"), duration: 2520, size: 41_000_000, state: .ready),
            ImportChip(url: URL(fileURLWithPath: "/x/Weekly_meeting_1920x1080.mp4"), duration: 5530, size: 812_000_000, state: .ready),
            ImportChip(url: URL(fileURLWithPath: "/x/notas.xyz"), duration: nil, size: 12_000, state: .unreadable("Invalid data"))
        ]
        try await draw("home-files", HomeView())
        WorkspaceState.shared.importChips[0].context = "Reunión de Conlumen con Andrés Molina. Hablamos de SLURM, Docker y Kubernetes."
        try await draw("home-files-context", HomeView())
        try await draw("home-files-narrow", HomeView(), size: CGSize(width: 480, height: 520))
        for (name, model) in [("terms", "parakeet-ultra"), ("whisper", "large-v3")] {
            var settings = TranscriptionSettings.default
            settings.selectedModelId = model
            try await draw("context-\(name)", ContextEditor(
                context: .constant(WorkspaceState.shared.importChips[0].context), audioName: "Entrevista con el equipo de datos.m4a",
                settings: settings, useInAll: {}).background(TX.Colors.bgElevated), size: CGSize(width: 360, height: 330), settle: 1)
        }
        WorkspaceState.shared.importChips = []
        LibraryStore.shared.reload()
        try await Task.sleep(for: .seconds(1))
        let sidebar = CGSize(width: 300, height: 700)
        try await draw("sidebar", SidebarView(), size: sidebar)
        WorkspaceState.shared.selection = [.document(editor.id)]
        try await draw("sidebar-selected", SidebarView(), size: sidebar)
        WorkspaceState.shared.selection = []
    }

    func testLanguages() async throws {
        try await draw("languages", SpokenLanguageList(selection: "es") { _ in }.background(TX.Colors.bgElevated), size: CGSize(width: 320, height: 380))
        let segments = [
            TranscriptionSegment(startTime: 0, endTime: 6, text: "مرحبا بكم في الاجتماع. سنتحدث اليوم عن خطة العمل الجديدة وعن المواعيد التي علينا أن نلتزم بها قبل نهاية السنة.", speaker: 1),
            TranscriptionSegment(startTime: 7, endTime: 10, text: "شكرا، لدي سؤال واحد عن الميزانية.", speaker: 2),
        ]
        let arabic = Transcription(title: "اجتماع", text: segments.map(\.text).joined(separator: " "), language: "ar", duration: 10, segments: segments)
        try await draw("document-arabic", DocumentContent(editor: DocumentEditor(document: arabic)), size: CGSize(width: 760, height: 420))
        let document = ExportDocument.from(transcription: arabic, result: nil, settings: .default, fileName: nil)
        try PDFExportGenerator().generate(from: document).write(to: folder.appendingPathComponent("arabic.pdf"))
        try HTMLExportGenerator().generate(from: document).write(to: folder.appendingPathComponent("arabic.html"))
        try await DOCXExportGenerator().generate(from: document).write(to: folder.appendingPathComponent("arabic.docx"))
    }

    func testWorkInProgress() async throws {
        try await draw("job", JobView(job: Self.job))
        var failed = Self.job
        failed.markFailed(error: "", info: JobError(kind: .engine, message: "exit 1", technicalDetails: "ggml_metal: out of memory"))
        try await draw("job-failed", JobView(job: failed))
        try await draw("live", LiveRecordingView())
        try await draw("dictation", DictationOverlay().background(TX.Colors.bgWindow), size: CGSize(width: 260, height: 70))
        DictationManager.shared.phase = .suggestion(["Kubernetes"])
        try await draw("dictation-suggestion", DictationOverlay().background(TX.Colors.bgWindow), size: DictationOverlayController.size)
        DictationManager.shared.phase = .suggestion(["Andrés Molina", "Conlumen"])
        try await draw("dictation-suggestions", DictationOverlay().background(TX.Colors.bgWindow), size: DictationOverlayController.size)
        DictationManager.shared.phase = .idle
        try await draw("record", RecordPopover(), size: CGSize(width: 340, height: 420))
        let workspace = WorkspaceState.shared
        defer { ["a", "b"].forEach(workspace.dismissBanner); workspace.dismissToast() }
        workspace.post(BannerItem(key: "a", kind: .meeting, title: "Reunión de datos", message: "Empieza en 5 minutos",
                                  actions: [BannerAction(title: "Grabar ahora", isPrimary: true) {}]))
        workspace.post(BannerItem(key: "b", kind: .error, title: "No se pudo guardar", message: "El disco está lleno",
                                  actions: [BannerAction(title: "Reintentar", isPrimary: true) {}]))
        workspace.showToast(ToastItem(icon: .success, text: "Exportado en Descargas", actionTitle: "Mostrar en Finder", action: {}))
        try await draw("feedback", ZStack(alignment: .top) { TX.Colors.bgWindow; BannerStack(); ToastHost() }, size: CGSize(width: 760, height: 240))
        workspace.showToast(ToastItem(icon: .info, text: VocabularySuggestions.question(["Kubernetes"]), actionTitle: TXL.t("vocabulary.save", "Guardar"), action: {}))
        try await draw("feedback-vocabulary", ZStack(alignment: .top) { TX.Colors.bgWindow; ToastHost() }, size: CGSize(width: 520, height: 80))
        workspace.dismissBanner(key: "b")
        try await draw("feedback-meeting", ZStack(alignment: .top) { TX.Colors.bgWindow; BannerStack() }, size: CGSize(width: 760, height: 120))
    }

    func testSettingsAndWizard() async throws {
        for section in SettingsSection.allCases {
            SettingsNavigator.shared.section = section
            try await draw("settings-\(section.rawValue)", SettingsView(), size: CGSize(width: 776, height: 640), isWindow: true)
        }
        try await draw("settings-list", SettingsList(), size: CGSize(width: 200, height: 540))
        for step in OnboardingState.Step.allCases {
            OnboardingState.shared.step = step
            try await draw("wizard-\(step)", WizardView().background(TX.Colors.bgWindow), size: CGSize(width: 1020, height: 700), settle: 2)
        }
        OnboardingState.shared.step = .welcome
    }

    func testDownloadableAI() async throws {
        let states: [QwenDownload.State] = [
            .none, .downloading(1_300_000_000), .paused(2_100_000_000), .failed(QwenDownload.NoSpace(needed: 8_900_000_000, free: 3_200_000_000).localizedDescription)]
        for width in [300.0, 720] {
            try await draw("qwen-\(Int(width))", VStack(alignment: .leading, spacing: TX.Space.s24) {
                QwenOffer()
                ForEach(states.indices, id: \.self) { QwenDownloadLine(state: states[$0]) }
            }.padding(TX.Space.s16).background(TX.Colors.bgWindow), size: CGSize(width: width, height: 800))
        }
    }

    // MARK: Drawing

    private func draw(_ name: String, _ view: some View, size: CGSize = InterfaceSnapshotTests.work, settle: Double = 0.7,
                      isWindow: Bool = false) async throws {
        if let screens = ProcessInfo.processInfo.environment["TX_SCREENS"]?.split(separator: ","), !screens.contains(where: name.hasPrefix) { return }
        for (mode, appearance) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
            let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: isWindow ? [.titled, .resizable, .fullSizeContentView] : [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: appearance)
            window.contentView = NSHostingView(rootView: view.frame(width: size.width, height: size.height)
                .environmentObject(WorkspaceState.shared).environmentObject(LocalizationManager()).tint(TX.Colors.accentFill))
            window.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
            window.orderFrontRegardless()
            defer { window.close() }
            try await Task.sleep(for: .seconds(settle))
            try write(isWindow ? window.contentView?.superview : window.contentView, in: window, to: folder.appendingPathComponent("\(name)-\(mode).png"))
        }
    }

    private func write(_ view: NSView?, in window: NSWindow, to url: URL) throws {
        let view = try XCTUnwrap(view)
        let size = view.bounds.size, scale = 2.0
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale), bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let context = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: bitmap)).cgContext
        window.effectiveAppearance.performAsCurrentDrawingAppearance {
            context.setFillColor(NSColor.windowBackgroundColor.cgColor)
            context.fill(CGRect(x: 0, y: 0, width: size.width * scale, height: size.height * scale))
        }
        if view.isFlipped { context.translateBy(x: 0, y: size.height * scale) }
        context.scaleBy(x: scale, y: view.isFlipped ? -scale : scale)
        view.layer?.render(in: context)
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: url)
    }

    // MARK: Samples

    private static let lines: [(speaker: Int, start: Double, end: Double, text: String)] = [
        (0, 0, 8.6, "Buenos días a todos. Antes de empezar, quería repasar lo que quedó pendiente de la semana pasada con el equipo de datos."),
        (0, 9, 17.4, "Lo primero es la migración del almacén, que según Marta debería cerrarse antes del viernes si no aparece nada raro."),
        (1, 18, 24.5, "Sí, por nuestra parte está casi todo. Falta validar los permisos de Kubernetis en el entorno de pruebas."),
        (0, 25, 28, "Perfecto. ¿Y el informe para dirección?"),
        (2, 29, 41, "Lo tengo a medias. Me faltan las cifras de octubre, porque el panel no cuadraba con lo que nos pasó finanzas y preferí no enviarlo hasta entender de dónde salía la diferencia."),
        (1, 42, 47, "Te las paso esta tarde, creo que es un problema de zona horaria."),
        (0, 48, 55, "Vale, entonces lo dejamos para mañana a primera hora y así lo revisamos juntos.")
    ]

    private static func words(_ text: String, from start: Double, to end: Double) -> [TranscriptionSegment.WordTimestamp] {
        let parts = text.split(separator: " ").map(String.init)
        let step = (end - start) / Double(parts.count)
        return parts.enumerated().map { index, word in
            let begins = start + Double(index) * step
            return .init(start: begins, end: begins + step * 0.9, text: word, confidence: ["Marta", "Kubernetis"].contains(word) ? 0.4 : nil)
        }
    }

    private func sampleEditor() throws -> DocumentEditor {
        let audio = FileManager.default.temporaryDirectory.appendingPathComponent("sample.wav")
        try Self.silence(seconds: 90).write(to: audio)
        let segments = Self.lines.enumerated().map { index, line in
            TranscriptionSegment(startTime: line.start, endTime: line.end, text: line.text, speaker: line.speaker, isFavorite: index == 2,
                                 words: Self.words(line.text, from: line.start, to: line.end))
        }
        var document = Transcription(
            id: Self.ids[4], title: "Seguimiento semanal de datos", text: segments.map(\.text).joined(separator: " "), duration: 90, sourceURL: audio,
            segments: segments, aiSummary: "El equipo cierra la migración esta semana. Falta el informe para dirección, pendiente de las cifras de octubre.",
            aiTags: ["datos", "migración"], speakerNames: ["0": "Lucía", "1": "Marta"], modelId: ModelResolver.fastPlus, engine: "parakeet",
            unheardSpans: [TimeSpan(start: 56, end: 78)])
        document.transcriptStyle = .clean
        let old: [(String, Double, Double, Int)] = [
            ("Entrevista con Marta sobre la migración", 26, 2520, 2), ("Weekly_meeting_1920x1080", 74, 5530, 8),
            ("Project_review_1920x1080", 75, 3100, 5), ("Clase de aprendizaje automático", 700, 6600, 0)
        ]
        for (id, (title, hours, duration, speakers)) in zip(Self.ids, old) {
            let parts = (0..<speakers).map { TranscriptionSegment(startTime: Double($0), endTime: Double($0) + 1, text: "hola", speaker: $0) }
            TranscriptionStorage.shared.saveTranscription(Transcription(
                id: id, title: title, text: "hola", duration: duration, createdAt: Date(timeIntervalSinceNow: -hours * 3600), segments: parts))
        }
        TranscriptionStorage.shared.saveTranscription(document)
        LibraryStore.shared.didSave(document)
        let editor = DocumentEditor(document: document)
        PlaybackController.shared.load(documentId: editor.id, url: audio, fallbackDuration: 90)
        return editor
    }

    private static func silence(seconds: Int) -> Data {
        let rate: UInt32 = 8000, size = UInt32(seconds) * rate
        var data = Data("RIFF".utf8)
        func add(_ value: some FixedWidthInteger) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        add(36 + size); data.append(Data("WAVEfmt ".utf8)); add(UInt32(16)); add(UInt16(1)); add(UInt16(1)); add(rate); add(rate)
        add(UInt16(1)); add(UInt16(8)); data.append(Data("data".utf8)); add(size)
        return data + Data(repeating: 128, count: Int(size))
    }

    private static var job: TranscriptionJob {
        var settings = TranscriptionSettings.default
        settings.selectedModelId = ModelResolver.fastPlus
        var job = TranscriptionJob(fileURL: URL(fileURLWithPath: "/Users/x/Grabaciones/entrevista.m4a"), fileName: "entrevista.m4a",
                                   fileDuration: 90, settings: settings)
        job.markProcessing()
        job.phase = .transcribing
        job.measure(10, at: Date(timeIntervalSinceNow: -120))
        job.measure(42)
        job.streamSegments = lines.prefix(4).map { StreamSegment(start: $0.start, end: $0.end, text: $0.text) }
        return job
    }
}
