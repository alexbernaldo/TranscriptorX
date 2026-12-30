import Foundation
import Combine
import AVFoundation

/// A job that just moved from «En proceso» to the history.
struct JobCompletion: Identifiable, Equatable {
    let id: UUID          // job id == history id
    let title: String
    let date: Date
}

/// Undo information for a cancelled job («Trabajo cancelado · Deshacer»).
struct CancelledJob {
    let job: TranscriptionJob
    let index: Int
}

/// Manages the queue of transcription jobs.
/// Processes jobs serially (one at a time) to avoid GPU/memory overload.
/// The sidebar section «En proceso», the job view and the menu-bar summary
/// are all representations of `jobs` (single source of truth, spec 4.2).
@MainActor
final class JobManager: ObservableObject {

    // MARK: - Singleton
    static let shared = JobManager()

    // MARK: - Published State
    @Published private(set) var jobs: [TranscriptionJob] = []
    @Published private(set) var isProcessing = false
    /// Completions of this session, newest first (menu bar «Última», «Lista» tag for 4 s).
    @Published private(set) var completions: [JobCompletion] = []

    /// Emits when a job finishes and its document is in the history.
    let completed = PassthroughSubject<JobCompletion, Never>()
    /// Emits phase changes worth announcing to VoiceOver («Clase_04, transcribiendo»).
    let phaseAnnouncements = PassthroughSubject<String, Never>()
    /// Live captions and other listeners of streamed segments.
    var onStreamSegment: ((UUID, StreamSegment) -> Void)?
    var onJobFinished: ((UUID) -> Void)?

    // MARK: - Services
    private let transcriptionService = TranscriptionService.shared
    private let storage = TranscriptionStorage.shared
    private let urlService = URLTranscriptionService.shared

    // MARK: - Worker State
    private var workerTask: Task<Void, Never>?
    /// The job in progress: cancelling it stops the model, the filters and the downloads.
    private var currentWork: Task<Void, Never>?
    /// Audio of the link in progress.
    private var downloadedFile: URL?
    private var cancellationRequested = false
    private var linkObservers = Set<AnyCancellable>()

    private var isSpanishUI: Bool {
        UserDefaults.standard.string(forKey: "app_ui_language") == "es"
    }

    private func localized(_ es: String, _ en: String) -> String { isSpanishUI ? es : en }

    // MARK: - Computed Properties

    var currentJob: TranscriptionJob? {
        jobs.first { $0.status == .processing }
    }

    var queuedJobs: [TranscriptionJob] {
        jobs.filter { $0.status == .queued }
    }

    var completedJobs: [TranscriptionJob] {
        jobs.filter { $0.status == .completed }
    }

    var failedJobs: [TranscriptionJob] {
        jobs.filter { $0.status == .failed }
    }

    /// Jobs shown in «En proceso»: the active one first, then the waiting order.
    var inProcessJobs: [TranscriptionJob] {
        let visible = jobs.filter { $0.status.isInProcessSection }
        return visible.filter { $0.status == .processing } + visible.filter { $0.status != .processing }
    }

    /// Number of jobs waiting or running (toolbar «2 en cola», menu bar state).
    var activeCount: Int {
        jobs.filter { $0.status == .processing || $0.status == .queued || $0.status == .waitingModel }.count
    }

    var recoverableJobs: [TranscriptionJob] { jobs.filter { $0.status == .recoverable } }

    /// 1-based position among jobs waiting for their turn («En cola · 2.º»).
    func queuePosition(of id: UUID) -> Int? {
        let waiting = jobs.filter { $0.status == .queued || $0.status == .processing }
        guard let idx = waiting.firstIndex(where: { $0.id == id }) else { return nil }
        return idx + (waiting.contains { $0.status == .processing } ? 0 : 1)
    }

    /// Model actually loaded or retained in memory (sidebar footer, spec 8.6).
    var modelInUse: String? {
        if let memoryModel = ModelMemoryManager.shared.activeModelId {
            return memoryModel
        }
        guard let job = currentJob else { return nil }
        switch job.phase {
        case .loadingModel, .transcribing: return job.settings.selectedModelId
        default: return nil
        }
    }

    func job(_ id: UUID) -> TranscriptionJob? { jobs.first { $0.id == id } }

    // MARK: - Initialization

    /// The documents as they were before being improved, until the app is closed.
    @Published private(set) var beforeImproving: [UUID: Transcription] = [:]

    private init() {
        AppLogger.shared.log("JobManager initialized", category: .transcription)
    }

    // MARK: - Public API

    /// Add a single file to the queue.
    /// - Parameters:
    ///   - atFront: «Transcribir antes que los demás» (right after the active job).
    ///   - userInitiated: only explicit user actions start a missing model download.
    @discardableResult
    func enqueue(
        id: UUID = UUID(),
        fileURL: URL,
        fileName: String,
        fileDuration: TimeInterval? = nil,
        settings: TranscriptionSettings,
        source: JobSource = .file,
        presetName: String? = nil,
        atFront: Bool = false,
        userInitiated: Bool = false
    ) -> UUID {
        let task: ModelTask
        if case .recording = source { task = .recording } else { task = .files }
        var job = TranscriptionJob(
            id: id,
            fileURL: fileURL,
            fileName: fileName,
            fileDuration: fileDuration,
            settings: settings,
            source: source,
            presetName: presetName
        )
        applyModelSelection(to: &job, task: task)
        applyModelAvailability(to: &job, userInitiated: userInitiated)
        insert(job, atFront: atFront)
        AppLogger.shared.log("Job enqueued: \(fileName) (ID: \(job.id))", category: .transcription)
        if job.fileDuration == nil { loadDuration(for: job.id, url: fileURL) }
        startWorkerIfNeeded()
        return job.id
    }

    /// Saves a recording to transcribe it another day, with what goes beside it to tell the voices apart.
    @discardableResult
    /// The text that was written while it recorded is the one of the document.
    func keep(recording: URL, name: String, duration: TimeInterval, settings: TranscriptionSettings, live: LiveText) -> UUID {
        let id = UUID()
        let audio = storage.persistAudioFile(from: recording, for: id)
        if let audio { RecordingCompanions.move(from: recording, to: audio) }
        var document = Transcription(
            id: id, title: Self.title(ofMeeting: settings.recording?.title) ?? name, text: "", language: Transcription.noLanguage,
            duration: duration, sourceURL: audio ?? recording)
        document.recordingURL = recording
        document.ownNotes = settings.notes
        document.guests = settings.recording?.guests.nonEmpty
        document.pendingSettings = settings
        document.write(live, energy: audio.flatMap { RecordingCompanions.profile(of: $0) })
        storage.saveTranscription(document)
        LibraryStore.shared.didSave(document)
        finishDocument(document)
        return id
    }

    /// What comes after there is a text: its summary, and its copy in the notes of the user.
    private func finishDocument(_ transcription: Transcription) {
        guard AIController.summarisesAlways else { return NotesDestination.documentIsReady(transcription) }
        // The note is saved with its summary.
        Task {
            await AIController.shared.summarise(newDocument: transcription)
            if let document = LibraryStore.shared.document(transcription.id) { NotesDestination.documentIsReady(document) }
        }
    }

    /// Hears the whole recording again. The new text takes the place of the one of the document.
    /// - Parameters:
    ///   - people: how many speak; nil to find it out, and with one nobody is told apart
    ///   - preset: empty for the settings of the recording
    func improve(_ document: Transcription, context: String, people: Int?, preset: String) {
        let before = document.pendingSettings
        var settings = preset.isEmpty ? before ?? RecordingController.settings(forPreset: "") : RecordingController.settings(forPreset: preset)
        if preset.isEmpty, before == nil { settings.language = document.language }
        settings.context = context.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
        settings.enableDiarization = people != 1
        settings.speakerCount = people
        settings.notes = document.ownNotes
        settings.recording = RecordingDetails(title: document.title, guests: document.guests ?? [], marks: document.marks ?? [])
        transcribe(kept: document, with: settings)
    }

    /// The text of before, with its changes, its speakers and its marks. It can be improved again.
    func undoImprovement(of id: UUID) {
        guard var document = beforeImproving.removeValue(forKey: id) else { return }
        // Otherwise a change that is waiting would bring the improved text back.
        DocumentSaver.shared.flush()
        if let improved = storage.find(id: id) { (document.title, document.ownNotes) = (improved.title, improved.ownNotes) }
        if let audio = document.sourceURL {
            if FileManager.default.fileExists(atPath: audio.path) { RecordingCompanions.keep(of: audio) } else { document.sourceURL = nil }
        }
        jobs.removeAll { $0.id == id }
        storage.saveTranscription(document)
        LibraryStore.shared.didSave(document)
        DocumentSessions.shared.close(id)
        AppLogger.shared.log("Improvement undone: \(id)", category: .transcription)
        AccessibilityAnnouncer.announce(TXL.t("improve.undone", "Mejora revertida"))
    }

    /// For a recording of before that has no text.
    func transcribe(kept document: Transcription) {
        if let settings = document.pendingSettings { transcribe(kept: document, with: settings) }
    }

    private func transcribe(kept document: Transcription, with settings: TranscriptionSettings) {
        guard let audio = document.sourceURL else { return }
        if let job = job(document.id) {
            guard ![.queued, .waitingModel, .processing].contains(job.status) else { return WorkspaceState.shared.open(job: job.id) }
            jobs.removeAll { $0.id == job.id }
        }
        let id = enqueue(
            id: document.id, fileURL: audio, fileName: document.title, fileDuration: document.duration, settings: settings,
            source: .recording(microphone: true), userInitiated: true)
        WorkspaceState.shared.open(job: id)
    }

    private static func title(ofMeeting title: String?) -> String? {
        title?.nonEmpty.map { String($0.replacingOccurrences(of: "/", with: "-").prefix(60)) }
    }

    /// Add multiple files to the queue (CLI, legacy callers).
    @discardableResult
    func enqueue(
        files: [(url: URL, name: String, duration: TimeInterval?)],
        settings: TranscriptionSettings,
        source: JobSource = .file,
        userInitiated: Bool = false
    ) -> [UUID] {
        files.map { file in
            enqueue(fileURL: file.url, fileName: file.name, fileDuration: file.duration,
                    settings: settings, source: source, userInitiated: userInitiated)
        }
    }

    /// Add a link. The audio (or the YouTube subtitles) is fetched when the job reaches the front.
    @discardableResult
    func enqueueLink(
        _ link: String,
        method: URLJobMethod,
        settings: TranscriptionSettings,
        presetName: String? = nil
    ) -> UUID {
        let url = URL(string: link) ?? URL(fileURLWithPath: "/")
        var job = TranscriptionJob(
            fileURL: url,
            fileName: url.host ?? link,
            settings: settings,
            source: .url(link),
            urlMethod: method,
            presetName: presetName
        )
        applyModelSelection(to: &job, task: .files)
        if method == .audio { applyModelAvailability(to: &job, userInitiated: true) }
        insert(job, atFront: false)
        startWorkerIfNeeded()
        return job.id
    }

    /// Cancel a job. Returns undo information when the job can be queued again.
    @discardableResult
    func cancel(jobId: UUID) -> CancelledJob? {
        guard let index = jobs.firstIndex(where: { $0.id == jobId }) else { return nil }
        let job = jobs[index]
        let snapshot = CancelledJob(job: job, index: index)

        switch job.status {
        case .queued, .waitingModel, .recoverable:
            jobs.remove(at: index)
            AppLogger.shared.log("Queued job removed: \(job.fileName)", category: .transcription)
        case .processing:
            cancellationRequested = true
            if job.isLink { urlService.cancel() }
            currentWork?.cancel()
            jobs[index].markCancelled()
            AppLogger.shared.log("Processing job cancelled: \(job.fileName)", category: .transcription)
        default:
            return nil
        }
        return job.canRequeueAfterCancel ? snapshot : nil
    }

    /// Undo of a cancellation: the job goes back to its previous place, from the start.
    func requeue(_ cancelled: CancelledJob) {
        var job = cancelled.job
        jobs.removeAll { $0.id == job.id }
        job.status = .queued
        job.phase = .queued
        job.progress = 0
        job.hasMeasuredProgress = false
        job.streamingText = ""
        job.streamSegments = []
        job.startedAt = nil
        job.completedAt = nil
        let waitingStart = jobs.firstIndex { $0.status != .processing } ?? jobs.count
        jobs.insert(job, at: min(max(cancelled.index, waitingStart), jobs.count))
        startWorkerIfNeeded()
    }

    /// Retry a failed job, or resume a recoverable one.
    func retry(jobId: UUID) {
        guard let index = jobs.firstIndex(where: { $0.id == jobId }),
              jobs[index].canRetry else { return }
        forgetRecovery(of: jobs[index])
        jobs[index].prepareForRetry()
        var job = jobs[index]
        applyModelAvailability(to: &job, userInitiated: true)
        jobs[index] = job
        AppLogger.shared.log("Job queued for retry: \(jobs[index].fileName) (attempt \(jobs[index].retryCount))", category: .transcription)
        startWorkerIfNeeded()
    }

    /// Retry with another model («Probar con otro modelo»).
    func retry(jobId: UUID, modelId: String) {
        guard let index = jobs.firstIndex(where: { $0.id == jobId }) else { return }
        jobs[index].settings.selectedModelId = modelId
        jobs[index].presetName = nil
        jobs[index].modelWasAutomatic = false
        jobs[index].modelNotice = nil
        retry(jobId: jobId)
    }

    /// Replace the link of a failed link job («Cambiar enlace»).
    func changeLink(jobId: UUID, to link: String) {
        guard let index = jobs.firstIndex(where: { $0.id == jobId }), let url = URL(string: link) else { return }
        jobs[index].source = .url(link)
        jobs[index].fileURL = url
        jobs[index].fileName = url.host ?? link
        jobs[index].retryCount = 0
        if jobs[index].status == .failed { retry(jobId: jobId) }
    }

    func resumeAllRecoverable() {
        for job in recoverableJobs { retry(jobId: job.id) }
    }

    /// Remove a finished/failed/recoverable job from the list («Quitar de la cola», «Descartar»).
    func remove(jobId: UUID) {
        guard let index = jobs.firstIndex(where: { $0.id == jobId }),
              jobs[index].status.isFinished || jobs[index].status == .recoverable else { return }
        let job = jobs.remove(at: index)
        forgetRecovery(of: job)
        AppLogger.shared.log("Job removed: \(job.fileName)", category: .transcription)
    }

    /// A failed job that is removed or tried again does not come back the next time as «Recuperable».
    private func forgetRecovery(of job: TranscriptionJob) {
        guard let session = job.recoverySession else { return }
        Task { try? await RecoveryManager.shared.completeTranscriptionSession(sessionId: session) }
    }

    /// Clear all finished jobs
    func clearFinished() {
        jobs.filter { $0.status.isFinished }.forEach(forgetRecovery)
        jobs.removeAll { $0.status.isFinished }
        AppLogger.shared.log("Cleared all finished jobs", category: .transcription)
    }

    // MARK: Priority (the active job cannot move)

    enum Move { case top, up, down, bottom }

    func canMove(_ id: UUID, _ move: Move) -> Bool {
        let waiting = waitingIndices
        guard let pos = waiting.firstIndex(where: { jobs[$0].id == id }) else { return false }
        switch move {
        case .top, .up: return pos > 0
        case .down, .bottom: return pos < waiting.count - 1
        }
    }

    func move(_ id: UUID, _ move: Move) {
        var order = waitingIndices.map { jobs[$0] }
        guard let pos = order.firstIndex(where: { $0.id == id }) else { return }
        let job = order.remove(at: pos)
        let target: Int
        switch move {
        case .top: target = 0
        case .up: target = max(0, pos - 1)
        case .down: target = min(order.count, pos + 1)
        case .bottom: target = order.count
        }
        order.insert(job, at: target)
        applyWaitingOrder(order)
    }

    /// Drag and drop reorder within the waiting jobs.
    func moveWaiting(fromOffsets source: IndexSet, toOffset destination: Int) {
        var order = waitingIndices.map { jobs[$0] }
        let moving = source.map { order[$0] }
        let adjusted = destination - source.filter { $0 < destination }.count
        order.remove(atOffsets: source)
        order.insert(contentsOf: moving, at: min(max(adjusted, 0), order.count))
        applyWaitingOrder(order)
    }

    private var waitingIndices: [Int] {
        jobs.indices.filter { jobs[$0].status == .queued || jobs[$0].status == .waitingModel || jobs[$0].status == .recoverable || jobs[$0].status == .failed }
    }

    private func applyWaitingOrder(_ order: [TranscriptionJob]) {
        let fixed = jobs.filter { !(order.map(\.id).contains($0.id)) }
        jobs = fixed.filter { $0.status == .processing } + order + fixed.filter { $0.status != .processing }
    }

    // MARK: Models

    /// «Automático» (o un modelo que no admite el idioma) pasa a un modelo concreto antes de
    /// entrar en la cola. Si el modelo cambia, un banner lo explica (nunca una alerta modal).
    private func applyModelSelection(to job: inout TranscriptionJob, task: ModelTask) {
        // Tx, Shortcuts and the watched folders ask for «auto»: in the simple mode, the one that the user has chosen.
        if SimpleModels.isOn { job.settings.selectedModelId = SimpleModels.id(for: job.settings.selectedModelId, chosen: TaskModelPreferences.shared.filesAssignment) }
        let prepared = ModelSelection.prepare(job.settings, task: task,
                                              filesAssignment: TaskModelPreferences.shared.filesAssignment)
        job.settings = prepared.settings
        job.modelWasAutomatic = prepared.wasAutomatic
        job.modelNotice = prepared.notice
        if case .incompatible(let requested, let used, let reason)? = prepared.notice {
            WorkspaceState.shared.post(BannerItem(
                key: "model-switch:\(job.id)", kind: .info,
                title: ModelNoticeText.switched(requested: requested, used: used, reason: reason, language: job.settings.language),
                message: nil, details: nil))
        }
    }

    private func applyModelAvailability(to job: inout TranscriptionJob, userInitiated: Bool) {
        if job.isLink && job.urlMethod == .subtitles { return }
        let modelId = job.settings.selectedModelId
        guard !transcriptionService.isModelDownloaded(modelId) else { return }
        job.status = .waitingModel
        job.phase = .waitingModel
        // Lanzar una función sin modelo descarga el elegido, o el de Automático (decisión del usuario).
        if userInitiated { ModelDownloadCenter.shared.download(modelId) }
    }

    func modelBecameAvailable(_ modelId: String) {
        for i in jobs.indices where jobs[i].status == .waitingModel && jobs[i].settings.selectedModelId == modelId {
            jobs[i].status = .queued
            jobs[i].phase = .queued
        }
        startWorkerIfNeeded()
    }

    func modelDownloadCancelled(_ modelId: String) {
        // Jobs keep waiting; their row offers «Descargar» again.
        objectWillChange.send()
    }

    // MARK: Recovery

    /// Adds jobs that did not finish the last time (crash recovery, spec 6.26).
    func restoreRecoverable(_ items: [RecoveryManager.RecoveredItem], defaults: TranscriptionSettings) {
        // Notes are only left when the app closed while recording: they are of the last one.
        let recorded = items.filter { $0.type == .audio }.max { $0.date < $1.date }?.id
        for item in items {
            guard !jobs.contains(where: { $0.id == item.id }) else { continue }
            let input: URL
            switch item.type {
            case .audio: input = item.fileURL
            case .transcription:
                guard let source = item.sourceAudioURL, FileManager.default.fileExists(atPath: source.path) else { continue }
                input = source
            }
            var settings = defaults
            if let model = item.modelId { settings.selectedModelId = model }
            if item.id == recorded { settings.notes = RecordingController.shared.notes.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty }
            var job = TranscriptionJob(id: item.id, fileURL: input, fileName: input.lastPathComponent,
                                       fileDuration: item.duration, settings: settings, source: .recovered)
            job.status = .recoverable
            job.phase = .queued
            jobs.append(job)
        }
    }

    // MARK: - Worker

    private func insert(_ job: TranscriptionJob, atFront: Bool) {
        if atFront {
            let index = jobs.firstIndex { $0.status != .processing } ?? jobs.count
            jobs.insert(job, at: index)
        } else {
            jobs.append(job)
        }
    }

    private func loadDuration(for id: UUID, url: URL) {
        guard url.isFileURL else { return }
        Task {
            let asset = AVURLAsset(url: url)
            guard let d = try? await asset.load(.duration) else { return }
            let seconds = CMTimeGetSeconds(d)
            guard seconds.isFinite, seconds > 0, let i = jobs.firstIndex(where: { $0.id == id }) else { return }
            jobs[i].fileDuration = seconds
        }
    }

    private func startWorkerIfNeeded() {
        guard workerTask == nil || workerTask?.isCancelled == true else { return }
        guard jobs.contains(where: { $0.status == .queued }) else { return }

        workerTask = Task {
            await processQueue()
        }
    }

    private func processQueue() async {
        isProcessing = true

        while let nextJob = jobs.first(where: { $0.status == .queued }) {
            if Task.isCancelled { break }
            let work = Task { await processJob(id: nextJob.id) }
            currentWork = work
            await work.value
            currentWork = nil
            pruneCompleted()
        }

        isProcessing = false
        workerTask = nil
        AppLogger.shared.log("Queue processing complete", category: .transcription)
    }

    /// Completed jobs stay briefly so `tx` can read the result, then leave the list.
    private func pruneCompleted() {
        let cutoff = Date().addingTimeInterval(-120)
        jobs.removeAll { ($0.status == .completed || $0.status == .cancelled) && ($0.completedAt ?? .distantPast) < cutoff }
    }

    private func setPhase(_ id: UUID, _ phase: JobPhase) {
        guard let i = jobs.firstIndex(where: { $0.id == id }), jobs[i].phase != phase else { return }
        let announce: Bool
        switch (jobs[i].phase, phase) {
        case (.downloading, .downloading),
             (.preprocessing, .preprocessing),
             (.downloadingLanguageModel, .downloadingLanguageModel),
             (.downloadingVoiceModel, .downloadingVoiceModel),
             (.downloadingSpeakerModels, .downloadingSpeakerModels),
             (.detectingSpeakers, .detectingSpeakers): announce = false
        default: announce = true
        }
        jobs[i].phase = phase
        if announce, let text = Self.announcement(for: jobs[i]) {
            phaseAnnouncements.send(text)
        }
    }

    private static func announcement(for job: TranscriptionJob) -> String? {
        let es = UserDefaults.standard.string(forKey: "app_ui_language") == "es"
        let state: String
        switch job.phase {
        case .downloading: state = es ? "descargando" : "downloading"
        case .loadingModel: state = es ? "cargando modelo" : "loading model"
        case .preprocessing: state = es ? "preprocesando audio" : "preprocessing audio"
        case .transcribing: state = es ? "transcribiendo" : "transcribing"
        case .detectingSpeakers: state = es ? "identificando hablantes" : "identifying speakers"
        default: return nil
        }
        return "\(job.displayTitle), \(state)"
    }

    private func processJob(id: UUID) async {
        guard let index = jobs.firstIndex(where: { $0.id == id }) else { return }

        cancellationRequested = false
        jobs[index].markProcessing()
        await ModelTurns.shared.beforeTranscribing()
        guard let index = jobs.firstIndex(where: { $0.id == id }), jobs[index].status == .processing else { return }
        // The history keeps its own copy, and a retry downloads the link again.
        defer {
            if let downloadedFile { try? FileManager.default.removeItem(at: downloadedFile) }
            downloadedFile = nil
        }

        // Links: fetch subtitles or audio first.
        if jobs[index].isLink {
            let handled = await processLinkStage(id: id)
            if handled { return }
            guard let i = jobs.firstIndex(where: { $0.id == id }), jobs[i].status == .processing else { return }
        }

        // Sin idioma elegido: se escucha cuál es, por si el modelo no lo conoce o hay otro mejor para él.
        await hearLanguage(id: id)

        guard let jobIndex = jobs.firstIndex(where: { $0.id == id }), jobs[jobIndex].status == .processing else { return }
        let job = jobs[jobIndex]

        // The model could have been removed after queueing.
        if !transcriptionService.isModelDownloaded(job.settings.selectedModelId) {
            jobs[jobIndex].status = .waitingModel
            jobs[jobIndex].phase = .waitingModel
            return
        }

        AppLogger.shared.log("Processing job: \(job.fileName)", category: .transcription)

        let walSessionId = try? await RecoveryManager.shared.beginTranscriptionSession(
            audioURL: job.fileURL,
            modelId: job.settings.selectedModelId
        )
        if let i = jobs.firstIndex(where: { $0.id == id }) { jobs[i].recoverySession = walSessionId }
        /// Saves the text so far, in case the app closes before the end.
        @Sendable func remember(_ segments: [TranscriptionService.LiveSegment], as status: RecoveryManager.TranscriptionManifest.Status) async {
            guard let walSessionId else { return }
            let partial = segments.map {
                RecoveryManager.TranscriptionManifest.PartialSegment(startTime: $0.startTime, endTime: $0.endTime, text: $0.text, speaker: nil)
            }
            try? await RecoveryManager.shared.updateTranscriptionProgress(sessionId: walSessionId, status: status, newSegments: partial)
        }
        let batcher = SegmentBatcher { [weak self] segments in
            Task { @MainActor in self?.appendStreamSegments(id: id, segments) }
            Task { await remember(segments, as: .processing) }
        }

        // «Más idiomas» uses the letters of the language that was heard.
        var settings = job.settings
        if settings.language == "auto", let heard = job.detectedLanguage,
           ModelCatalog.descriptor(id: settings.selectedModelId)?.engine == .omnilingual {
            settings.language = heard
        }

        do {
            let result = try await transcriptionService.transcribe(
                file: job.fileURL,
                modelId: job.settings.selectedModelId,
                settings: settings,
                onProgress: { [weak self] progress in
                    Task { @MainActor in
                        self?.updateJobProgress(id: id, overall: progress)
                    }
                },
                onSegment: { batcher.add($0) },
                onPhase: { [weak self] phase in
                    Task { @MainActor in self?.setPhase(id, phase) }
                }
            )

            appendStreamSegments(id: id, batcher.drain())
            if cancellationRequested {
                if let idx = jobs.firstIndex(where: { $0.id == id }) {
                    jobs[idx].markCancelled()
                    if let walSessionId { try? await RecoveryManager.shared.completeTranscriptionSession(sessionId: walSessionId) }
                }
            } else if let idx = jobs.firstIndex(where: { $0.id == id }) {
                if let speakerError = result.speakerDetectionError {
                    // The text is kept; only the speakers are missing.
                    WorkspaceState.shared.post(BannerItem(
                        key: "speakers:\(id)", kind: .warning,
                        title: TXL.f("speakers.failed.title", "No se pudieron identificar los hablantes de %@", jobs[idx].displayTitle),
                        message: TXL.t("speakers.failed.message", "La transcripción se ha guardado sin hablantes. La primera vez hace falta conexión para descargar el modelo de hablantes."),
                        details: speakerError))
                }
                if !result.failedFilters.isEmpty {
                    WorkspaceState.shared.post(BannerItem(
                        key: "filters:\(id)", kind: .warning,
                        title: result.failedFilters.map(\.failureText).joined(separator: " "),
                        message: TXL.f("filters.failed.message", "%@ se ha transcrito con el audio original.", jobs[idx].displayTitle)))
                }
                // The engine has read it all: it knows the language better than who heard some pieces.
                if job.settings.language == "auto", let language = result.language { jobs[idx].detectedLanguage = language }
                jobs[idx].markCompleted(with: result)
                await saveJobToHistory(job: jobs[idx])
                if let walSessionId { try? await RecoveryManager.shared.completeTranscriptionSession(sessionId: walSessionId) }
            }

        } catch {
            if let idx = jobs.firstIndex(where: { $0.id == id }) {
                if cancellationRequested || error is CancellationError {
                    jobs[idx].markCancelled()
                    if let walSessionId { try? await RecoveryManager.shared.completeTranscriptionSession(sessionId: walSessionId) }
                } else {
                    jobs[idx].markFailed(error: error.localizedDescription, info: Self.classify(error))
                    await remember(batcher.drain(), as: .interrupted)
                    AppLogger.shared.logError(error, context: "Job failed: \(job.fileName)", category: .transcription)
                }
            }
        }

        onJobFinished?(id)
    }

    /// Escucha el idioma de un trabajo que no lo tiene elegido y, si su modelo no lo conoce, lo cambia por otro que sí.
    private func hearLanguage(id: UUID) async {
        // Un Whisper elegido a mano conoce casi todos y dice él mismo cuál es.
        guard let job = self.job(id), job.settings.language == "auto",
              let model = ModelCatalog.descriptor(id: job.settings.selectedModelId), !model.isEnglishOnly,
              model.engine != .whisper || job.modelWasAutomatic else { return }
        var heard: HeardLanguages?
        do {
            heard = try await SpokenLanguageDetector.shared.languages(in: job.fileURL) { [weak self] fraction in
                Task { @MainActor in self?.setPhase(id, .downloadingLanguageModel(fraction: fraction)) }
            }
        } catch {
            // Sin conexión la primera vez, o un audio que solo el motor sabe abrir.
            AppLogger.shared.logError(error, context: "Language detector", category: .transcription)
        }
        if model.engine == .omnilingual {
            // It hears them all, and the language only decides the letters.
            if let i = jobs.firstIndex(where: { $0.id == id }) { jobs[i].detectedLanguage = heard?.sameLetters }
            return
        }
        guard let language = await language(of: job, heard: heard, model: model),
              let i = jobs.firstIndex(where: { $0.id == id }), jobs[i].status == .processing else { return }

        let task: ModelTask
        if case .recording = job.source { task = .recording } else { task = .files }
        var asked = job.settings
        if job.modelWasAutomatic { asked.selectedModelId = ModelSelection.autoToken }
        let prepared = ModelSelection.prepare(asked, task: task, detectedLanguage: language)
        let used = prepared.settings.selectedModelId
        // With a model that already hears it, the better one is only used if it is here.
        guard !model.languages.contains(language) || ModelStorageService.shared.isDownloaded(used) else { return }
        jobs[i].detectedLanguage = language
        jobs[i].languageNotice = TXL.f("job.languageDetected", "Idioma detectado: %@", TXFormat.languageName(language))
        if case .incompatible(let requested, let used, let reason)? = prepared.notice {
            WorkspaceState.shared.post(BannerItem(
                key: "model-switch:\(id)", kind: .info,
                title: ModelNoticeText.switched(requested: requested, used: used, reason: reason, language: language),
                message: nil, details: nil))
        }
        guard used != model.id else { return }
        AppLogger.shared.log("Language heard: \(language), \(model.id) → \(used)", category: .transcription)
        jobs[i].settings.selectedModelId = used
        await releaseWhisper(before: used)
    }

    /// The language, when it asks for another model. A mistake would cost the whole transcription, so Whisper,
    /// if there is one, confirms what is not certain.
    private func language(of job: TranscriptionJob, heard: HeardLanguages?, model: ModelDescriptor) async -> String? {
        if model.engine == .whisper {
            if let certain = heard?.certain { return certain }
            return await askWhisper(about: job)
        }
        guard let heard, heard.seemsOutside(model.languages) else { return nil }
        let hasWhisper = ModelStorageService.shared.installedModelIds().contains { ModelCatalog.descriptor(id: $0)?.engine == .whisper }
        let language = hasWhisper ? await askWhisper(about: job) : heard.certain
        return language.flatMap { model.languages.contains($0) ? nil : $0 }
    }

    /// Tarda más que el detector y se equivoca menos entre idiomas parecidos.
    private func askWhisper(about job: TranscriptionJob) async -> String? {
        let installed = ModelStorageService.shared.installedModelIds()
        guard let whisper = ModelResolver.languageProbeOrder.first(where: { installed.contains($0) }) else { return nil }
        let code = try? await WhisperEngine.shared.detectLanguage(file: job.fileURL, modelId: whisper)
        return code.flatMap { $0 }.flatMap(SpokenLanguages.base)
    }

    /// The two models at once would not fit in a Mac with little memory.
    private func releaseWhisper(before modelId: String) async {
        guard ModelCatalog.descriptor(id: modelId)?.engine != .whisper else { return }
        await WhisperEngine.shared.cleanup(keeping: ModelMemoryManager.shared.pinnedModelId)
    }

    /// Rápido no dice qué idioma oye: se deduce del texto en cuanto llegan los segmentos.
    private func noteDetectedLanguage(id: UUID) {
        guard let i = jobs.firstIndex(where: { $0.id == id }), jobs[i].languageNotice == nil,
              jobs[i].settings.language == "auto",
              let engine = ModelCatalog.descriptor(id: jobs[i].settings.selectedModelId)?.engine,
              engine == .parakeet || engine == .cohere,
              let code = engine == .cohere
                  ? CohereEngine.detectLanguage(of: jobs[i].streamingText)?.rawValue
                  : ParakeetEngine.detectLanguage(of: jobs[i].streamingText) else { return }
        jobs[i].languageNotice = TXL.f("job.languageDetected", "Idioma detectado: %@", TXFormat.languageName(code))
        jobs[i].detectedLanguage = code
    }

    /// Maps engine errors to the user-facing kinds of spec 8.4.
    static func classify(_ error: Error) -> JobError {
        let es = UserDefaults.standard.string(forKey: "app_ui_language") == "es"
        if let pre = error as? PreprocessorError {
            switch pre {
            case .ffmpegNotFound:
                return JobError(kind: .missingDependency("FFmpeg"), message: es ? "Falta FFmpeg" : "FFmpeg is missing",
                                technicalDetails: pre.errorDescription)
            case .conversionFailed(let detail):
                return JobError(kind: .unreadableFile, message: pre.errorDescription ?? "", technicalDetails: detail)
            default:
                return JobError(kind: .engine, message: pre.errorDescription ?? "", technicalDetails: nil)
            }
        }
        if let te = error as? TranscriptionError {
            return JobError(kind: .engine, message: te.errorDescription ?? "", technicalDetails: te.errorDescription)
        }
        if let whisper = error as? WhisperError {
            return JobError(kind: .engine, message: whisper.errorDescription ?? "", technicalDetails: String(describing: whisper))
        }
        return JobError(kind: .other, message: error.localizedDescription, technicalDetails: String(describing: error))
    }

    // MARK: Link stage

    /// Returns true when the job was fully handled here (subtitles document or failure).
    private func processLinkStage(id: UUID) async -> Bool {
        guard let job = job(id), case .url(let link) = job.source else { return false }
        linkObservers.removeAll()

        if job.urlMethod == .subtitles {
            setPhase(id, .fetchingSubtitles)
            let subtitles = await urlService.subtitles(of: link, language: job.settings.language)
            guard !cancellationRequested else { markCancelled(id); return true }
            if let subtitles {
                saveSubtitlesDocument(id: id, link: link, subtitles: subtitles)
                return true
            }
            // No subtitles: the audio is transcribed on this Mac instead (spec 8.3).
            guard urlService.error == .subtitlesDisabled else {
                failLink(id, error: urlService.error ?? .subtitlesDisabled)
                return true
            }
            if let i = jobs.firstIndex(where: { $0.id == id }) {
                jobs[i].urlMethod = .audio
                jobs[i].subtitlesFallback = true
            }
            if !transcriptionService.isModelDownloaded(job.settings.selectedModelId) {
                if let i = jobs.firstIndex(where: { $0.id == id }) {
                    jobs[i].status = .waitingModel
                    jobs[i].phase = .waitingModel
                }
                ModelDownloadCenter.shared.download(job.settings.selectedModelId)
                return true
            }
        }

        // Audio method: download with yt-dlp.
        setPhase(id, .downloading(received: nil, total: nil, fraction: nil))
        urlService.$progress.combineLatest(urlService.$downloadedBytes, urlService.$totalBytes)
            .sink { [weak self] progress, received, total in
                let fraction = progress > 0.1 ? min(max((progress - 0.1) / 0.8, 0), 1) : nil
                self?.setPhase(id, .downloading(received: received, total: total, fraction: fraction))
            }
            .store(in: &linkObservers)
        let downloaded = await urlService.downloadAudio(of: link)
        downloadedFile = downloaded?.file
        linkObservers.removeAll()
        guard !cancellationRequested else { markCancelled(id); return true }
        guard let downloaded, let i = jobs.firstIndex(where: { $0.id == id }) else {
            failLink(id, error: urlService.error ?? .downloadFailed(""))
            return true
        }
        jobs[i].fileURL = downloaded.file
        jobs[i].fileName = Self.cleanDownloadedName(downloaded.file.lastPathComponent)
        jobs[i].linkTitle = downloaded.title
        if let d = try? await AVURLAsset(url: downloaded.file).load(.duration), CMTimeGetSeconds(d).isFinite {
            jobs[i].fileDuration = CMTimeGetSeconds(d)
        }
        return false
    }

    /// yt-dlp writes «url_audio_<token>_<videoId>.mp3»; keep the video id.
    static func cleanDownloadedName(_ name: String) -> String {
        guard name.hasPrefix("url_audio_") else { return name }
        let parts = name.split(separator: "_", maxSplits: 3)
        return parts.count == 4 ? String(parts[3]) : name
    }

    private func markCancelled(_ id: UUID) {
        if let i = jobs.firstIndex(where: { $0.id == id }) {
            jobs[i].markCancelled()
        }
    }

    private func failLink(_ id: UUID, error: URLTranscriptionService.TranscriptionError) {
        guard let i = jobs.firstIndex(where: { $0.id == id }) else { return }
        let details = urlService.lastToolOutput.isEmpty ? nil : urlService.lastToolOutput
        jobs[i].markFailed(error: error.errorDescription ?? "",
                           info: JobError(kind: .link(error), message: error.errorDescription ?? "", technicalDetails: details))
    }

    private func saveSubtitlesDocument(id: UUID, link: String, subtitles: URLTranscriptionService.Subtitles) {
        guard let i = jobs.firstIndex(where: { $0.id == id }) else { return }
        let segments = SegmentPostProcessor.current()?.process(subtitles.segments) ?? subtitles.segments
        jobs[i].linkTitle = subtitles.title
        jobs[i].markCompleted(with: TranscriptionResult(segments: segments))

        let title = subtitles.title ?? URL(string: link)?.host ?? link
        let transcription = Transcription(
            id: id,
            title: title,
            text: segments.map(\.text).joined(separator: " "),
            language: subtitles.language,
            duration: segments.last?.endTime ?? 0,
            createdAt: Date(),
            sourceURL: URL(string: link),
            segments: segments,
            modelId: nil,
            engine: "youtube"
        )
        storage.saveTranscription(transcription)
        LibraryStore.shared.didSave(transcription)
        publishCompletion(id: id, title: title)
    }

    // MARK: - Helpers

    private func updateJobProgress(id: UUID, overall: Double) {
        guard let index = jobs.firstIndex(where: { $0.id == id }) else { return }
        let progress = Int((min(max(overall, 0), 1) * 100).rounded())
        // The engines report many times for each percent, and each change draws the window and the menus again.
        guard jobs[index].progress != progress || !jobs[index].hasMeasuredProgress, jobs[index].phase == .transcribing else { return }
        jobs[index].measure(progress)
    }

    private func appendStreamSegments(id: UUID, _ segments: [TranscriptionService.LiveSegment]) {
        guard !segments.isEmpty, let index = jobs.firstIndex(where: { $0.id == id }) else { return }
        let new = segments.map { StreamSegment(start: $0.startTime, end: $0.endTime, text: $0.text) }
        var job = jobs[index]
        job.streamSegments += new
        // The two tracks of a meeting are transcribed one after the other.
        if job.source.isRecording || job.source == .recovered { job.streamSegments.sort { $0.start < $1.start } }
        job.appendStreamingText(new.map { $0.text + " " }.joined())
        jobs[index] = job
        noteDetectedLanguage(id: id)
        new.forEach { onStreamSegment?(id, $0) }
    }

    private func publishCompletion(id: UUID, title: String) {
        let completion = JobCompletion(id: id, title: title, date: Date())
        completions.insert(completion, at: 0)
        if completions.count > 10 { completions.removeLast() }
        completed.send(completion)
        AppLogger.shared.log("Job saved to history: \(title)", category: .transcription)
    }

    /// webm, ogg and mkv are kept as M4A, which the app can play.
    private func persistPlayableAudio(of job: TranscriptionJob) async -> URL? {
        guard !AudioLoader.canDecode(job.fileURL), let workspace = try? JobWorkspace() else {
            return storage.persistAudioFile(from: job.fileURL, for: job.id)
        }
        defer { workspace.remove() }
        let copy = try? await AudioPreprocessor.playableCopy(of: job.fileURL, in: workspace)
        return storage.persistAudioFile(from: copy ?? job.fileURL, for: job.id)
    }

    private func saveJobToHistory(job: TranscriptionJob) async {
        guard let result = job.result else { return }

        // Title: meeting event for recordings made during a meeting, otherwise the file name.
        var title: String
        let cleanedTitle = job.fileName
            .replacingOccurrences(of: "\\.[^.]+$", with: "", options: .regularExpression)
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
            .trimmingCharacters(in: .whitespaces)
        title = job.linkTitle ?? (cleanedTitle.isEmpty ? localized("Transcripción", "Transcription") : String(cleanedTitle.prefix(50)))
        title = Self.title(ofMeeting: job.settings.recording?.title) ?? title

        let transcriptionId = job.id
        // The document that is being improved, with the changes of the user.
        let kept = storage.find(id: transcriptionId)
        title = kept?.title ?? title
        let persistedAudioURL: URL?
        if job.settings.keepAudioFileInHistory {
            persistedAudioURL = await persistPlayableAudio(of: job)
        } else {
            persistedAudioURL = nil
            storage.deleteAudioFile(for: transcriptionId)
        }

        var speakerNames = result.speakerNames
        if job.source.isRecording || job.source == .recovered {
            // Without separate tracks, the loudness of the microphone says who is at it.
            if speakerNames == nil, let profile = RecordingCompanions.profile(of: job.fileURL),
               let me = MeetingSpeakerLabeler.meSpeaker(
                   segments: result.segments, frames: profile.frames, frameSeconds: profile.frameSeconds) {
                speakerNames = ["\(me)": TXL.t("speakers.me", "Yo")]
            }
            if kept?.canImprove == true, persistedAudioURL != nil {
                RecordingCompanions.removeNextTime(of: job.fileURL)
            } else {
                RecordingCompanions.remove(of: job.fileURL)
            }
        }
        // The two sides of a meeting are two speakers without looking for them.
        let hidesSpeakers = kept != nil && !job.settings.enableDiarization
        let segments = hidesSpeakers ? result.segments.map { segment in
            var segment = segment
            segment.speaker = nil
            return segment
        } : result.segments
        if hidesSpeakers { speakerNames = nil }

        var transcription = Transcription(
            id: transcriptionId,
            title: title,
            text: result.plainText,
            language: job.settings.language == "auto" ? (job.detectedLanguage ?? job.settings.language) : job.settings.language,
            duration: job.fileDuration ?? result.segments.last?.endTime ?? 0,
            createdAt: kept?.createdAt ?? Date(),
            sourceURL: persistedAudioURL,
            segments: segments.isEmpty ? nil : segments,
            speakerNames: speakerNames,
            modelId: job.settings.selectedModelId,
            engine: ModelCatalog.descriptor(id: job.settings.selectedModelId)?.engine.rawValue,
            unheardSpans: result.unheardSpans
        )

        if ModelCapabilities.writesStyles(job.settings.selectedModelId), transcription.segments != nil {
            transcription.transcriptStyle = job.settings.transcriptStyle ?? .clean
        }
        transcription.context = job.settings.context
        transcription.ownNotes = kept?.ownNotes ?? job.settings.notes
        if job.source.isRecording || job.source == .recovered { transcription.recordingURL = kept?.recordingURL ?? job.fileURL }
        if let details = job.settings.recording { transcription.add(details) }
        transcription.favor(kept?.segments?.filter { $0.isFavorite && !$0.isDeleted }.map { ($0.startTime + $0.endTime) / 2 } ?? [])

        let spokenNames = SpokenNames.names(in: transcription)
        if !spokenNames.isEmpty {
            transcription.spokenNames = spokenNames
            transcription.speakerNames = (transcription.speakerNames ?? [:]).merging(spokenNames.mapValues(\.name)) { own, _ in own }
        }
        transcription.suggestedNames = await KnownVoices.shared.names(for: transcription, audio: persistedAudioURL ?? job.fileURL)

        storage.saveTranscription(transcription)

        let anomalyReport = TranscriptionAnomalyDetector.analyze(
            result.segments, duration: transcription.duration, unheard: result.unheardSpans)
        if anomalyReport.hasAnomalies {
            AppLogger.shared.log("Anomalies: \(anomalyReport)", level: .warning, category: .transcription)
        }

        // The history learns about the document before the completion is announced, so
        // opening it from the job view does not race the asynchronous reload.
        LibraryStore.shared.didSave(transcription)
        if let kept {
            if kept.canImprove { beforeImproving[transcriptionId] = kept }
            DocumentSessions.shared.close(transcriptionId)
        }
        publishCompletion(id: transcriptionId, title: title)
        finishDocument(transcription)

        // Watch folders: auto-export next to the source file when enabled
        if WatchedFoldersManager.shared.autoExport,
           WatchedFoldersManager.shared.folders.contains(where: { $0.path == job.fileURL.deletingLastPathComponent().path }) {
            AutoExporter.export(transcription: transcription,
                                settings: job.settings,
                                format: .srt,
                                destination: job.fileURL.deletingLastPathComponent())
        }
    }
}
