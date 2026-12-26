import AVFoundation
import SwiftUI
import XCTest
@testable import TranscriptorNative

/// Opens every screen of the whole app and measures the main thread: `scripts/check_app.sh`.
@MainActor
final class FullAppTests: XCTestCase {
    private static let documents = 200
    private static var lines: [String] = []
    private let workspace = WorkspaceState.shared
    private let library = LibraryStore.shared
    private var folder: URL!
    private var only: Set<String> = []

    override func setUp() async throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(FullAppCheck.isOn && FullAppCheck.isIsolated, "needs scripts/check_app.sh")
        folder = URL(fileURLWithPath: environment["TX_REPORT"]!).deletingLastPathComponent()
        only = Set((environment["TX_ONLY"] ?? "").split(separator: ",").map(String.init))
        try await wait(20) { self.library.state == .ready }
        guard library.items.count < Self.documents else { return }
        let storage = TranscriptionStorage.shared
        for index in 0..<Self.documents {
            storage.saveTranscription(Self.document(minutes: index == 0 ? 180 : 75, index: index, audio: index == 0 ? environment["TX_SILENCE"] : nil))
        }
        library.items.suffix(5).forEach { storage.deleteTranscription(id: $0.id) }
        library.reload()
        try await wait(60) { self.library.items.count >= Self.documents - 5 }
        library.items.suffix(5).forEach { storage.deleteTranscription(id: $0.id) }
        try await Task.sleep(for: .seconds(2))
    }

    private static func document(minutes: Int, index: Int, audio: String?) -> Transcription {
        var document = HistoryPerformanceTests.document(minutes: minutes, index: index)
        document.sourceURL = audio.map(URL.init(fileURLWithPath:))
        if index == 1 {
            document.segments = document.segments?.map { segment in
                var segment = segment
                segment.translations = ["en": "translated " + segment.text]
                return segment
            }
        }
        return document
    }

    private func wait(_ seconds: Double, until isDone: () -> Bool) async throws {
        let end = Date().addingTimeInterval(seconds)
        while !isDone() {
            guard Date() < end else { return XCTFail("waited \(seconds) s") }
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    // MARK: Measures

    /// Opens a screen, and then leaves it alone. `limit`: share of a core that the main thread can use at rest.
    private func screen(_ name: String, limit: Double = 1, longest: Double = 250, rest: Double = 2.5, open: () async throws -> Void = {}) async throws {
        guard isWanted(name) else { return }
        let opening = MainThreadProbe()
        try await open()
        try await Task.sleep(for: .seconds(1.2))
        let block = opening.stop()
        await Self.sample(name)
        let use = MainThreadProbe.Use()
        try await Task.sleep(for: .seconds(rest))
        let (main, process) = use.percent()
        note(name, "abrir \(Self.text(block)) ms · reposo \(Self.text(main)) % principal, \(Self.text(process)) % total")
        XCTAssertLessThan(main, limit, "\(name) works while nothing happens")
        XCTAssertLessThan(block, longest, "\(name) stops the interface when it opens")
    }

    /// Something that goes on for some seconds, such as a scroll or a job.
    private func activity(_ name: String, limit: Double = 100, longest: Double = 100, steps: Int? = nil, _ work: () async throws -> Void) async throws {
        guard isWanted(name) else { return }
        await Self.sample(name)
        let probe = MainThreadProbe(), use = MainThreadProbe.Use()
        try await work()
        let elapsed = use.elapsed
        let (main, process) = use.percent()
        let block = probe.stop()
        let perStep = steps.map { " · \(Self.text(main / 100 * elapsed * 1000 / Double($0))) ms por paso" } ?? ""
        note(name, "principal \(Self.text(main)) %, total \(Self.text(process)) % · bloqueo más largo \(Self.text(block)) ms\(perStep)")
        XCTAssertLessThan(main, limit, name)
        XCTAssertLessThan(block, longest, name)
    }

    /// `TX_PROFILE=<folder>`: where the time goes. The measures are worse with it.
    private static func sample(_ name: String) async {
        guard let folder = ProcessInfo.processInfo.environment["TX_PROFILE"], !folder.isEmpty else { return }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sample")
        process.arguments = ["\(getpid())", "3", "1", "-mayDie", "-file", "\(folder)/\(name.replacingOccurrences(of: ":", with: "")).txt"]
        try? process.run()
        try? await Task.sleep(for: .seconds(0.4))
    }

    private func isWanted(_ name: String) -> Bool { only.isEmpty || only.contains { name.hasPrefix($0) } }

    private static func text(_ value: Double) -> String { String(format: "%.1f", value) }

    private func note(_ name: String, _ result: String) {
        Self.lines.append("\(name) | \(result)")
        try? Self.lines.joined(separator: "\n").write(toFile: ProcessInfo.processInfo.environment["TX_REPORT"]!, atomically: true, encoding: .utf8)
    }

    // MARK: Screens

    /// The menus do not follow the workspace directly: this is what tells them.
    func testMenusFollowTheDocument() async throws {
        let router = CommandRouter.shared
        workspace.goHome()
        try await wait(2) { !router.state.hasDocument && !router.state.hasEditor }
        workspace.open(document: library.items[3].id)
        try await wait(3) { router.state.hasDocument && router.state.hasEditor }
        let editor = try XCTUnwrap(router.editor)
        XCTAssertFalse(router.state.canMerge)
        editor.selection = Set(editor.visible.prefix(3).map(\.id))
        try await wait(2) { router.state.canMerge && router.state.selectedSegments == 3 }
        editor.beginEditing(editor.visible[0].id)
        try await wait(2) { router.state.isEditing }
        editor.commitEditing(editor.visible[0].id, text: editor.visible[0].text)
        try await wait(2) { !router.state.isEditing }
        workspace.inspectorRequested = true
        try await wait(2) { router.state.isInspectorVisible }
        workspace.inspectorRequested = false
        RecordingController.shared.phase = .recording
        try await wait(2) { router.state.isRecording && MenuBarState.shared.isRecording }
        RecordingController.shared.phase = .idle
        workspace.goHome()
        try await wait(2) { !MenuBarState.shared.isRecording }
        try await wait(2) { !router.state.hasDocument && !router.state.isRecording && !router.state.isInspectorVisible }
    }

    func testScreens() async throws {
        continueAfterFailure = true
        WindowCoordinator.showMainWindow()
        try await wait(5) { WindowCoordinator.mainWindow != nil }
        let window = try XCTUnwrap(WindowCoordinator.mainWindow)
        window.setContentSize(NSSize(width: 1280, height: 780))
        try await screen("inicio") { workspace.goHome() }
        try await resize("inicio: cambiar el tamaño", window)
        try await history(window)
        try await chips()
        try await sheets()
        try await documents(window)
        try await inspector()
        try await screen("eliminados") { workspace.showTrash() }
        workspace.goHome()
        try await notices()
        try await settings()
        try await wizard()
        try await jobs()
        try await recording()
        try await dictation()
    }

    private func resize(_ name: String, _ window: NSWindow) async throws {
        let size = window.frame.size
        try await activity(name, steps: 60) {
            for step in 0..<60 {
                window.setContentSize(NSSize(width: 1280 - Double(step % 30) * 10, height: 780 - Double(step % 30) * 5))
                try await Task.sleep(for: .milliseconds(12))
            }
        }
        window.setFrame(NSRect(origin: window.frame.origin, size: size), display: true)
    }

    private func scroll(_ name: String, _ window: NSWindow, x: Double, steps: Int = 120, by distance: Double = 60) async throws {
        try await activity(name, longest: 60, steps: steps) {
            guard let scroll = Self.scrollView(at: x, in: window) else { return XCTFail("\(name): no scroll view") }
            for step in 0..<steps {
                scroll.contentView.scroll(to: NSPoint(x: 0, y: Double(step) * distance))
                scroll.reflectScrolledClipView(scroll.contentView)
                try await Task.sleep(for: .milliseconds(8))
            }
        }
    }

    /// The tallest scroll view that covers that point of the width.
    private static func scrollView(at x: Double, in window: NSWindow) -> NSScrollView? {
        func all(_ view: NSView) -> [NSScrollView] { ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap(all) }
        return all(window.contentView!).filter {
            let frame = $0.convert($0.bounds, to: nil)
            return frame.minX <= x && x <= frame.maxX && $0.documentView != nil
        }.max { $0.documentView!.frame.height < $1.documentView!.frame.height }
    }

    private func history(_ window: NSWindow) async throws {
        try await scroll("historial: desplazar", window, x: 100)
        try await activity("historial: elegir con las flechas", longest: 200, steps: 12) {
            for item in library.items.dropFirst(2).prefix(12) {
                workspace.selectWithKeys([.document(item.id)])
                try await Task.sleep(for: .milliseconds(80))
            }
        }
        try await Task.sleep(for: .seconds(1))
        if isWanted("historial: elegir con las flechas") {
            XCTAssertEqual(workspace.route, .document(library.items[13].id), "the last one opens")
        }
        try await activity("historial: abrir documentos de 75 min", longest: 200, steps: 6) {
            for item in library.items.dropFirst(20).prefix(6) {
                workspace.select([.document(item.id)])
                try await Task.sleep(for: .milliseconds(400))
            }
        }
        try await activity("historial: selección múltiple", steps: 28) {
            for count in 2..<30 {
                workspace.selection = Set(library.items.prefix(count).map { .document($0.id) })
                try await Task.sleep(for: .milliseconds(30))
            }
        }
        workspace.goHome()
        try await activity("historial: buscar") {
            for text in ["p", "pr", "pre", "presu", "presupuesto"] {
                library.query = text
                try await Task.sleep(for: .milliseconds(180))
            }
            let start = Date()
            try await wait(20) { !self.library.isSearching }
            note("historial: esperar los resultados", "\(Self.text(Date().timeIntervalSince(start) * 1000)) ms")
            try await Task.sleep(for: .seconds(0.5))
        }
        try await screen("historial: resultados")
        library.query = ""
    }

    private func chips() async throws {
        let audio = URL(fileURLWithPath: ProcessInfo.processInfo.environment["TX_SPEECH"]!)
        try await screen("inicio con archivos") { workspace.addImports([audio]) }
        try await activity("inicio con archivos: escribir el contexto", steps: 52) {
            guard !workspace.importChips.isEmpty else { return XCTFail("no file") }
            for letter in "Reunión de Conlumen con Andrés Molina sobre Tramio" {
                workspace.importChips[0].context.append(letter)
                try await Task.sleep(for: .milliseconds(30))
            }
        }
        workspace.importChips = []
    }

    /// macOS itself keeps the main thread for about 330 ms to slide a sheet, even an empty one.
    private func sheet(_ name: String, rest: Double = 2.5, open: () async throws -> Void) async throws {
        try await screen(name, longest: 450, rest: rest, open: open)
        workspace.sheet = nil
        try await Task.sleep(for: .seconds(0.7))
    }

    private func sheets() async throws {
        let id = library.items[0].id
        try await sheet("enlace") { workspace.sheet = .url(prefill: "https://www.youtube.com/watch?v=dQw4w9WgXcQ", fromScheme: false, jobId: nil) }
        try await sheet("opciones de grabación") { workspace.sheet = .recordOptions }
        for kind in ["srt", "docx", "pdf", "project"] {
            UserDefaults.standard.set(kind, forKey: "export.lastFormat")
            try await sheet("exportar \(kind)", rest: 1.5) { workspace.sheet = .export(ExportRequest(documentIds: [id])) }
        }
        UserDefaults.standard.set("srt", forKey: "export.lastFormat")
        try await sheet("exportar todo") { workspace.sheet = .export(ExportRequest(documentIds: library.items.map(\.id), wholeHistory: true)) }
        try await sheet("diagnóstico") { workspace.sheet = .diagnostics }
        try await sheet("permiso para pegar") { workspace.sheet = .accessibilityPermission }
    }

    private func documents(_ window: NSWindow) async throws {
        let long = try XCTUnwrap(library.items.max { $0.duration < $1.duration }).id
        let translated = library.items[1].id
        let playback = PlaybackController.shared
        try await screen("documento de 3 h", longest: 400) { workspace.open(document: long) }
        guard workspace.currentDocumentId == long || only.contains(where: { $0.hasPrefix("documento") }) || only.isEmpty else { return }
        workspace.open(document: long)
        try await Task.sleep(for: .seconds(1))
        try await scroll("documento: desplazar", window, x: 800)
        try await resize("documento: cambiar el tamaño", window)
        let editor = try XCTUnwrap(DocumentSessions.shared.session(for: long)?.editor)
        try await activity("documento: elegir con las flechas", steps: 40) {
            for _ in 0..<40 { editor.moveSelection(1, extend: false); try await Task.sleep(for: .milliseconds(40)) }
        }
        try await activity("documento: buscar", longest: 200, steps: 25) {
            editor.openFind(replace: false)
            for text in ["c", "cl", "cli", "clien", "cliente"] { editor.find?.query = text; try await Task.sleep(for: .milliseconds(150)) }
            for _ in 0..<20 { editor.stepMatch(1); try await Task.sleep(for: .milliseconds(40)) }
        }
        editor.closeFind()
        try await activity("documento: editar una frase", longest: 200, steps: 12) {
            for index in 0..<6 {
                let segment = editor.visible[index * 3]
                editor.beginEditing(segment.id)
                try await Task.sleep(for: .milliseconds(120))
                editor.commitEditing(segment.id, text: segment.text + " más")
                try await Task.sleep(for: .milliseconds(200))
            }
        }
        try await activity("reproductor: empezar", limit: 60, longest: 100) {
            playback.seek(to: 3600)
            playback.play()
            try await Task.sleep(for: .seconds(1.5))
        }
        try await activity("reproductor: sonando de seguido", limit: 20) { try await Task.sleep(for: .seconds(6)) }
        playback.pause()
        UserDefaults.standard.set(false, forKey: DocumentFormat.timesKey)
        try await screen("documento sin marcas de tiempo", longest: 400)
        try await activity("documento sin marcas: sonando", limit: 20, longest: 150) {
            playback.play()
            try await Task.sleep(for: .seconds(6))
            playback.pause()
        }
        UserDefaults.standard.set(true, forKey: DocumentFormat.timesKey)
        try await screen("documento traducido", longest: 400) { workspace.open(document: translated) }
    }

    private func inspector() async throws {
        let id = library.items[2].id
        workspace.open(document: id)
        try await Task.sleep(for: .seconds(1))
        workspace.inspectorRequested = true
        for tab in InspectorTab.allCases {
            try await screen("inspector: \(tab.rawValue)") { workspace.setInspectorTab(tab, for: id) }
        }
        workspace.inspectorRequested = false
        workspace.goHome()
    }

    private func notices() async throws {
        try await screen("aviso en banda") { workspace.post(BannerItem(key: "check", kind: .warning, title: "Aviso", message: "Texto del aviso")) }
        workspace.dismissBanner(key: "check")
        try await screen("aviso breve", rest: 1.5) { workspace.showToast(ToastItem(icon: .success, text: "Listo", duration: 4)) }
        workspace.dismissToast()
    }

    private func settings() async throws {
        for section in SettingsSection.allCases {
            try await screen("ajustes: \(section.rawValue)", rest: 1.5) { SettingsNavigator.open(section) }
        }
        NSApp.windows.filter { $0 !== WindowCoordinator.mainWindow && $0.isVisible && $0.styleMask.contains(.titled) }.forEach { $0.close() }
        try await Task.sleep(for: .seconds(0.5))
    }

    private func wizard() async throws {
        let state = OnboardingState.shared
        for step in OnboardingState.Step.allCases {
            try await screen("asistente: \(step)") { state.step = step; state.isShowingWizard = true }
        }
        state.isShowingWizard = false
        try await Task.sleep(for: .seconds(0.5))
    }

    // MARK: Jobs

    private func jobs() async throws {
        let manager = JobManager.shared
        let audio = URL(fileURLWithPath: ProcessInfo.processInfo.environment["TX_SPEECH"]!)
        func enqueue(_ url: URL, _ model: String) -> UUID {
            var settings = TranscriptionSettings.default
            settings.selectedModelId = model
            settings.language = "es"
            let id = manager.enqueue(fileURL: url, fileName: "Prueba \(model).m4a", settings: settings)
            workspace.open(job: id)
            return id
        }
        for model in ["parakeet-ultra", "base"] where isWanted("trabajo en proceso (\(model))") && ModelStorageService.shared.isDownloaded(model) {
            // The faster the model, the more text there is each second. Parakeet ends in about two, and half a second goes
            // in opening the job and its document.
            try await activity("trabajo en proceso (\(model))", limit: model == "base" ? 35 : 70, longest: 250) {
                let id = enqueue(audio, model)
                try await wait(240) { manager.job(id)?.status == .completed || manager.job(id)?.status == .failed }
                XCTAssertEqual(manager.job(id)?.status, .completed)
            }
            try await screen("trabajo terminado (\(model))", rest: 1.5)
        }
        let waiting = enqueue(audio, "small")
        // One redraw of about 40 ms, however long it rests: not a loop.
        try await screen("trabajo sin modelo", limit: 2, rest: 5)
        _ = manager.cancel(jobId: waiting)
        let broken = FileManager.default.temporaryDirectory.appendingPathComponent("broken.m4a")
        try Data(repeating: 7, count: 4096).write(to: broken)
        let failed = enqueue(broken, "parakeet-ultra")
        if isWanted("trabajo con error") { try await wait(30) { manager.job(failed)?.status == .failed } }
        try await screen("trabajo con error")
        manager.remove(jobId: failed)
        workspace.goHome()
    }

    // MARK: Audio

    /// The same changes that the microphone makes: the level with each buffer, and the time.
    private func feedRecorder(seconds: Double, buffers: Double) async throws {
        let recorder = SystemAudioRecorder.shared
        let start = Date()
        let samples = AVAudioFrameCount(16_000 / buffers)
        let buffer = AVAudioPCMBuffer(pcmFormat: AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)!, frameCapacity: samples)!
        buffer.frameLength = samples
        for number in 1...Int(seconds * buffers) {
            let volume = Float.random(in: 0.05...0.4)
            for index in 0..<Int(samples) { buffer.floatChannelData![0][index] = index % 2 == 0 ? volume : -volume }
            recorder.show(buffer)
            let elapsed = Date().timeIntervalSince(start)
            if elapsed - recorder.recordingDuration >= 0.1 || elapsed < recorder.recordingDuration { recorder.recordingDuration = elapsed }
            try await Task.sleep(for: .seconds(max(0.001, Double(number) / buffers - elapsed)))
        }
    }

    private func recording() async throws {
        let controller = RecordingController.shared, recorder = SystemAudioRecorder.shared
        controller.phase = .recording
        workspace.route = .live
        for (name, buffers) in [("micrófono", 12.0), ("reunión", 50.0)] {
            try await activity("grabando (\(name))", limit: 25) { try await feedRecorder(seconds: 5, buffers: buffers) }
        }
        workspace.goHome()
        try await activity("menú de la barra: reloj de la grabación", steps: 15) {
            for second in 1...15 {
                recorder.recordingDuration = 600 + Double(second)
                try await Task.sleep(for: .milliseconds(200))
            }
        }
        FloatingRecordingPanelController.shared.update()
        try await activity("grabando con Inicio delante y el panel flotante", limit: 25) { try await feedRecorder(seconds: 5, buffers: 12) }
        workspace.open(document: library.items[0].id)
        try await Task.sleep(for: .seconds(1))
        try await activity("grabando con un documento delante", limit: 25) { try await feedRecorder(seconds: 5, buffers: 12) }
        controller.phase = .processing
        try await screen("procesando la grabación", limit: 6) { workspace.route = .live }
        controller.phase = .idle
        recorder.recordingDuration = 0
        FloatingRecordingPanelController.shared.update()
        workspace.goHome()
        UserDefaults.standard.set(true, forKey: "liveCaptionEnabled")
        try await activity("subtítulos en pantalla", limit: 25) {
            for index in 0..<25 { LiveCaptionCenter.shared.showLive("Una frase que va creciendo \(index)"); try await Task.sleep(for: .milliseconds(200)) }
        }
        LiveCaptionCenter.shared.hideNow()
        UserDefaults.standard.set(false, forKey: "liveCaptionEnabled")
    }

    private func dictation() async throws {
        let dictation = DictationManager.shared
        dictation.phase = .listening
        DictationOverlayController.shared.show()
        try await activity("dictado: escuchando", limit: 40) { try await feedRecorder(seconds: 5, buffers: 12) }
        try await activity("dictado: transcribiendo", limit: 25) {
            dictation.phase = .transcribing
            try await Task.sleep(for: .seconds(3))
        }
        DictationOverlayController.shared.hide()
        dictation.phase = .idle
        try await Task.sleep(for: .seconds(1))
        try await screen("reposo final", limit: 0.6, rest: 6)
    }
}

/// How long the main thread takes to answer, and what it uses.
final class MainThreadProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var longest = 0.0
    private let timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "probe", qos: .userInteractive))

    init() {
        timer.schedule(deadline: .now(), repeating: .milliseconds(5))
        timer.setEventHandler { [weak self] in
            let sent = DispatchTime.now().uptimeNanoseconds
            let answered = DispatchSemaphore(value: 0)
            DispatchQueue.main.async { answered.signal() }
            answered.wait()
            guard let self else { return }
            let delay = Double(DispatchTime.now().uptimeNanoseconds - sent) / 1e6
            self.lock.withLock { self.longest = max(self.longest, delay) }
        }
        timer.resume()
    }

    func stop() -> Double {
        timer.cancel()
        return lock.withLock { longest }
    }

    /// Share of a core since it was made: the main thread and the whole process.
    struct Use {
        private static let mainThread = pthread_mach_thread_np(pthread_self())
        private let start = Date()
        private let main = Use.mainSeconds()
        private let process = Use.processSeconds()

        @MainActor init() { _ = Self.mainThread }

        var elapsed: Double { Date().timeIntervalSince(start) }

        func percent() -> (main: Double, process: Double) {
            let elapsed = Date().timeIntervalSince(start)
            return ((Self.mainSeconds() - main) / elapsed * 100, (Self.processSeconds() - process) / elapsed * 100)
        }

        private static func mainSeconds() -> Double {
            var info = thread_basic_info()
            var count = mach_msg_type_number_t(MemoryLayout<thread_basic_info>.size / MemoryLayout<integer_t>.size)
            _ = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { thread_info(mainThread, thread_flavor_t(THREAD_BASIC_INFO), $0, &count) }
            }
            return Double(info.user_time.seconds + info.system_time.seconds) + Double(info.user_time.microseconds + info.system_time.microseconds) / 1e6
        }

        private static func processSeconds() -> Double {
            var usage = rusage()
            getrusage(RUSAGE_SELF, &usage)
            return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6
        }
    }
}
