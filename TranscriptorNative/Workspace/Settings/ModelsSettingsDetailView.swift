import SwiftUI
import AppKit

/// Ajustes › Modelos (spec 6.21): model of each task, catalogue and advanced options.
struct ModelsSettingsDetailView: View {
    @ObservedObject private var prefs = TaskModelPreferences.shared
    @ObservedObject private var storage = ModelStorageService.shared
    @ObservedObject private var jobs = JobManager.shared
    @ObservedObject private var downloads = ModelDownloadCenter.shared
    @ObservedObject private var defaults = DefaultsModel.shared
    @ObservedObject private var manager = ModelMemoryManager.shared

    @State private var showsAdvanced = false
    @State private var showsLicences = false
    @State private var toDelete: DeletableModel?
    @State private var notice: Notice?

    private struct DeletableModel {
        let name: String
        let delete: () throws -> Void
    }

    private struct Notice {
        let title: String
        let text: String
    }

    var body: some View {
        SettingsForm {
            SettingsGroup {
                SettingsRow(label: TXL.t("models.mode", "Modo"),
                            help: prefs.isSimple
                                ? TXL.t("models.mode.simple.help", "Tres modelos. La app se ocupa del dictado y de los subtítulos.")
                                : TXL.t("models.mode.advanced.help", "Todos los modelos, uno para cada tarea, y las opciones de cada motor.")) {
                    Picker("", selection: $prefs.isSimple) {
                        Text(TXL.t("models.mode.simple", "Simple")).tag(true)
                        Text(TXL.t("models.mode.advanced", "Avanzado")).tag(false)
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                    .accessibilityLabel(TXL.t("models.mode", "Modo"))
                }
            }
            if prefs.isSimple { simple } else { everything }
            QwenSettingsGroup()
        }
        .sheet(isPresented: $showsLicences) { ModelLicencesSheet() }
        .alert(TXL.f("models.delete.confirm", "¿Eliminar %@?", toDelete?.name ?? ""),
               isPresented: Binding(get: { toDelete != nil }, set: { if !$0 { toDelete = nil } }),
               presenting: toDelete) { model in
            Button(TXL.t("common.cancel", "Cancelar"), role: .cancel) {}
            Button(TXL.t("common.delete", "Eliminar"), role: .destructive) { delete(model) }
        } message: { _ in
            Text(TXL.t("models.delete.message", "Los archivos del modelo se eliminarán del disco. Podrás volver a descargarlo en cualquier momento."))
        }
        .alert(notice?.title ?? "", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } }), presenting: notice) { _ in
            Button(TXL.t("common.ok", "Aceptar"), role: .cancel) {}
        } message: {
            Text($0.text)
        }
    }

    // MARK: - Simple

    private var simple: some View {
        SettingsGroup(footer: TXL.t("models.simple.footer", "Si el modelo no admite el idioma del audio, se usa Universal (Whisper large-v3) o Más idiomas (Omnilingual, de Meta), y la app te avisa.")) {
            SimpleModelList(assignment: $prefs.filesAssignment) { model in
                actions(model, isDownloaded: storage.isDownloaded(model.id))
            }
        }
    }

    // MARK: - Advanced

    @ViewBuilder private var everything: some View {
        if let renameNotice = prefs.renameNoticeText {
            SettingsGroup {
                LabeledContent {
                    Button(TXL.t("common.understood", "Entendido")) { prefs.dismissRenameNotice() }
                        .buttonStyle(TXSecondaryButtonStyle(size: .small))
                } label: {
                    Text(renameNotice).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        taskModels
        catalogue(.recommended, title: TXL.t("models.group.recommended", "Recomendados"))
        catalogue(.advanced, title: TXL.t("models.group.advanced", "Avanzados"))
        if prefs.showExperimental {
            catalogue(.experimental, title: TXL.t("models.group.experimental", "Experimentales"))
        }
        SettingsGroup {
            Button {
                showsAdvanced.toggle()
            } label: {
                HStack {
                    Text(TXL.t("models.advanced.toggle", "Opciones avanzadas"))
                    Spacer()
                    Image(systemName: showsAdvanced ? "chevron.down" : "chevron.right")
                        .font(TX.Typography.meta).foregroundStyle(TX.Colors.textSecondary).accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(showsAdvanced ? TXL.t("a11y.expanded", "Desplegado") : TXL.t("a11y.collapsed", "Plegado"))
            Button(TXL.t("models.licenses.open", "Licencias de los modelos…")) { showsLicences = true }
                .buttonStyle(.link)
        }
        if showsAdvanced { advanced }
    }

    private func delete(_ model: DeletableModel) {
        do {
            try model.delete()
        } catch {
            // The alert that asked is still closing.
            DispatchQueue.main.async {
                notice = Notice(title: TXL.f("models.delete.failed", "No se pudo eliminar %@", model.name), text: error.localizedDescription)
            }
        }
    }

    // MARK: - Model of each task

    private var taskModels: some View {
        SettingsGroup(title: TXL.t("models.tasks.title", "Modelo por tarea"), footer: advice) {
            taskRow(.files, title: TXL.t("models.task.files", "Archivos"), assignment: $prefs.filesAssignment)
            taskRow(.recording, title: TXL.t("models.task.recording", "Grabación"), assignment: $prefs.recordingAssignment)
            taskRow(.liveCaptions, title: TXL.t("models.task.liveCaptions", "Subtítulos en vivo"), assignment: $prefs.liveCaptionsAssignment)
            taskRow(.dictation, title: TXL.t("models.task.dictation", "Dictado"), assignment: $prefs.dictationAssignment)
        }
    }

    private var advice: String {
        let language = defaults.settings.language
        guard language != "auto" else { return TXL.t("models.advice.auto", "Usa Automático: elige el modelo según el idioma.") }
        return TXL.f("models.advice", "Para %@, usa Automático.", TXL.locale.localizedString(forLanguageCode: language) ?? language)
    }

    private func taskRow(_ task: ModelTask, title: String, assignment: Binding<ModelAssignment>) -> some View {
        SettingsRow(label: title) {
            ModelPickerView(task: task, showsManage: false, assignment: assignment)
        }
    }

    // MARK: - Catalogue

    @ViewBuilder private func catalogue(_ group: ModelGroup, title: String) -> some View {
        let models = ModelCatalog.visible(showExperimental: prefs.showExperimental).filter { $0.group == group }
        if !models.isEmpty {
            SettingsGroup(title: title) { ForEach(models) { row($0) } }
        }
    }

    private func row(_ model: ModelDescriptor) -> some View {
        let isDownloaded = storage.isDownloaded(model.id)
        return HStack(spacing: TX.Space.s8) {
            VStack(alignment: .leading, spacing: TX.Space.s4) {
                HStack(spacing: TX.Space.s8) {
                    Text(ModelCatalog.formattedName(for: model.id, showTechnical: prefs.showTechnicalNames))
                        .font(TX.Typography.uiMedium)
                        .foregroundStyle(TX.Colors.textPrimary)
                    if let badge = badge(model, isDownloaded: isDownloaded) {
                        Text(badge)
                            .font(TX.Typography.meta)
                            .foregroundStyle(TX.Colors.textSecondary)
                            .padding(.horizontal, TX.Space.s8)
                            .padding(.vertical, TX.Space.s4)
                            .background(Capsule().fill(TX.Colors.bgControl))
                    }
                }
                Text(model.subtitle)
                    .font(TX.Typography.secondary)
                    .foregroundStyle(TX.Colors.textPrimary)
                Text(facts(of: model))
                    .font(TX.Typography.secondary)
                    .foregroundStyle(TX.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .help(ModelMeasure.all[model.id] == nil ? "" : TXL.t("models.measure.help", "Palabras correctas en frases leídas y tiempo para transcribir una hora de reunión, medidos en un Mac con M4 Pro."))
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: TX.Space.s8)
            actions(model, isDownloaded: isDownloaded)
        }
    }

    private func badge(_ model: ModelDescriptor, isDownloaded: Bool) -> String? {
        if jobs.modelInUse == model.id { return TXL.t("models.inUse", "En uso") }
        return isDownloaded ? TXL.t("models.downloaded", "Descargado") : nil
    }

    /// Languages and, where there are, the measures.
    private func facts(of model: ModelDescriptor) -> String {
        let measure = ModelMeasure.all[model.id]
        return [model.languagesText, measure?.accuracyText, measure?.speedText].compactMap { $0 }.joined(separator: " · ")
    }

    @ViewBuilder private func actions(_ model: ModelDescriptor, isDownloaded: Bool) -> some View {
        switch downloads.state(for: model.id) {
        case .downloading(let received, let total):
            ProgressView(value: total > 0 ? min(1, Double(received) / Double(total)) : 0)
                .frame(width: 80)
            Button(TXL.t("common.cancel", "Cancelar")) { downloads.cancel(model.id) }
                .buttonStyle(TXSecondaryButtonStyle(size: .small))
        case .failed(let message):
            Text(TXL.t("models.downloadFailed", "No se pudo descargar"))
                .font(TX.Typography.secondary).foregroundStyle(TX.Colors.error)
                .help(message)
            Button(TXL.t("common.retry", "Reintentar")) { downloads.download(model.id) }
                .buttonStyle(TXSecondaryButtonStyle(size: .small))
        case .pending:
            Text(TXL.t("models.download.pending", "En cola…"))
                .font(TX.Typography.secondary).foregroundStyle(TX.Colors.textSecondary)
        case nil:
            if isDownloaded {
                Text(storage.displaySize(for: model.id))
                    .font(TX.Typography.secondary.digits).foregroundStyle(TX.Colors.textSecondary)
                Menu {
                    Button(TXL.t("common.showInFinder", "Mostrar en Finder")) { storage.revealInFinder(for: model.id) }
                    Divider()
                    Button(TXL.t("models.delete.menu", "Eliminar…"), role: .destructive) {
                        toDelete = DeletableModel(name: model.displayName) { try storage.deleteModel(id: model.id) }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .tint(TX.Colors.textSecondary)
                .fixedSize()
                .help(TXL.t("models.actions", "Más acciones"))
                .accessibilityLabel(TXL.f("models.actions.a11y", "Más acciones de %@", model.displayName))
            } else {
                Button(TXL.f("models.state.download", "Descargar · %@", storage.downloadSize(of: model.id))) { downloads.download(model.id) }
                    .buttonStyle(TXSecondaryButtonStyle(size: .small))
            }
        }
    }

    @ViewBuilder private var advanced: some View {
        SettingsGroup {
            SettingsRow(
                label: TXL.t("models.adv.technicalNames", "Mostrar nombres técnicos en toda la app"),
                help: TXL.t("models.adv.technicalNames.help", "Muestra el ID técnico junto al nombre visible en selectores y cabeceras.")
            ) {
                Toggle("", isOn: $prefs.showTechnicalNames).toggleStyle(.switch).labelsHidden()
            }
            SettingsRow(
                label: TXL.t("models.adv.experimental", "Mostrar modelos experimentales"),
                help: TXL.t("models.adv.experimental.help", "Muestra los modelos en pruebas, como Mini (Parakeet Redux).")
            ) {
                Toggle("", isOn: $prefs.showExperimental).toggleStyle(.switch).labelsHidden()
            }
        }

        SettingsGroup(title: TXL.t("models.adv.engines", "Motores")) {
            SettingsRow(
                label: TXL.t("models.adv.fastVersion", "Versión de Rápido"),
                help: TXL.t("models.adv.fastVersion.help", "Qué modelo de Parakeet usa «Rápido» en Automático. Ultra es más preciso y ocupa más.")
            ) {
                Picker("", selection: $prefs.fastModelId) {
                    Text(verbatim: "v3").tag(ModelResolver.fast)
                    Text(verbatim: "Ultra").tag("parakeet-ultra")
                }
                .labelsHidden().pickerStyle(.segmented).fixedSize()
            }
            SettingsRow(
                label: TXL.t("models.adv.latency", "Latencia de En vivo"),
                help: TXL.t("models.adv.latency.help", "Menos milisegundos, texto más rápido pero con menos puntuación. Cada tramo se descarga por separado. 4480 ms solo en el modelo multilingüe.")
            ) {
                Picker("", selection: $prefs.nemotronChunkMs) {
                    ForEach(NemotronStreamingEngine.supportedChunks(modelId: NemotronStreamingEngine.multilingualId), id: \.self) { ms in
                        Text("\(ms) ms").tag(ms)
                    }
                }
                .labelsHidden().fixedSize()
            }
        }

        SettingsGroup(title: "Whisper") {
            SettingsRow(
                label: TXL.t("models.whisper.neuralEngine", "Usar acelerador CoreML (Neural Engine) si existe"),
                help: TXL.t("models.whisper.neuralEngine.help", "Usa el encoder compilado en Neural Engine si está disponible.")
            ) {
                Toggle("", isOn: $defaults.settings.useCoreML).toggleStyle(.switch).labelsHidden()
            }
        }

        SettingsGroup(title: TXL.t("models.memory.title", "Memoria")) {
            SettingsRow(
                label: TXL.t("models.memory.keepReady", "Mantener el modelo listo"),
                help: TXL.t("models.memory.keepReady.help", "Un modelo en reposo libera memoria y tarda unos segundos en volver a cargarse.")
            ) {
                Picker("", selection: $manager.retention) {
                    ForEach(ModelRetention.allCases) { r in
                        Text(r.title).tag(r)
                    }
                }
                .labelsHidden()
                .fixedSize()
            }

            let inUse = jobs.modelInUse
            let inUseDesc = inUse.flatMap { ModelCatalog.descriptor(id: $0) }
            let details = inUseDesc.map { "\($0.displayName) · \($0.engine.badge) (\($0.capabilities.computeUnits.title))" }

            SettingsRow(
                label: details ?? inUse ?? TXL.t("models.memory.none", "Ningún modelo en memoria"),
                help: TXL.t("models.memory.help", "whisper se carga en cada trabajo. Los modelos Rápido y Tiempo real quedan en reposo según la opción de arriba.")
            ) {
                if inUse != nil {
                    FreeMemoryButton()
                } else {
                    EmptyView()
                }
            }
        }

        SettingsGroup(title: TXL.t("models.storage.title", "Almacenamiento")) {
            SettingsRow(
                label: TXL.f("models.storage.total", "Espacio total usado: %@", storage.formattedTotalStorageUsed()),
                help: TXL.t("models.storage.help", "Carpeta local con los archivos binarios y modelos compilados.")
            ) {
                HStack(spacing: TX.Space.s8) {
                    Menu(TXL.t("common.showInFinder", "Mostrar en Finder")) {
                        Button { storage.revealStorageFolder(engine: .whisper) } label: { Text(verbatim: "Whisper") }
                        Button { storage.revealStorageFolder(engine: .parakeet) } label: { Text(verbatim: "Parakeet · Nemotron · Cohere") }
                    }
                    .buttonStyle(TXSecondaryButtonStyle(size: .small))

                    Button(TXL.t("models.storage.checkIntegrity", "Comprobar integridad")) {
                        checkAllIntegrity()
                    }
                    .buttonStyle(TXSecondaryButtonStyle(size: .small))
                }
            }
        }

        if VoiceIsolationModel.isDownloaded || SpokenLanguageDetector.isDownloaded || TextEmbedder.isDownloaded || TurnsModel.isDownloaded {
            SettingsGroup {
                if TextEmbedder.isDownloaded {
                    smallModel(TXL.t("models.meaning.title", "Modelo para preguntar al historial"), bytes: TextEmbedder.downloadSize, delete: TextEmbedder.delete)
                }
                if VoiceIsolationModel.isDownloaded {
                    smallModel(TXL.t("models.voice.title", "Modelo para aislar la voz"), bytes: VoiceIsolationModel.downloadSize,
                               delete: VoiceIsolationModel.delete)
                }
                if TurnsModel.isDownloaded {
                    smallModel(TXL.t("models.speakers.title", "Modelo para saber quién habla"), bytes: TurnsModel.downloadSize, delete: TurnsModel.delete)
                }
                if SpokenLanguageDetector.isDownloaded {
                    smallModel(TXL.t("models.language.title", "Modelo para detectar el idioma"), bytes: SpokenLanguageDetector.downloadSize,
                               delete: SpokenLanguageDetector.delete)
                }
            }
        }
    }

    /// One that the app downloads by itself when it needs it.
    private func smallModel(_ name: String, bytes: Int64, delete: @escaping () throws -> Void) -> some View {
        SettingsRow(
            label: name,
            help: TXL.f("models.voice.help", "Ocupa %@. Si lo borras, se descarga otra vez cuando haga falta.", TXFormat.bytes(bytes))
        ) {
            Button(TXL.t("models.delete.menu", "Eliminar…")) { toDelete = DeletableModel(name: name, delete: delete) }
                .buttonStyle(TXSecondaryButtonStyle(size: .small))
        }
    }

    private func checkAllIntegrity() {
        let downloaded = storage.installedModelIds()
        var allOK = true
        let result: String
        for id in downloaded {
            if !storage.checkIntegrity(for: id) {
                allOK = false
            }
        }
        if downloaded.isEmpty {
            result = TXL.t("models.integrity.none", "No hay modelos descargados en este Mac.")
        } else if allOK {
            result = TXL.f("models.integrity.ok", "Todos los modelos (%d) están íntegros y listos para usar.", downloaded.count)
        } else {
            result = TXL.t("models.integrity.corrupt", "Se han detectado archivos potencialmente incompletos o corruptos.")
        }
        notice = Notice(title: TXL.t("models.integrity.title", "Comprobación de integridad"), text: result)
    }
}

/// The three models of the simple mode, to choose one. `trailing` is what goes at the end of each one.
struct SimpleModelList<Trailing: View>: View {
    @Binding var assignment: ModelAssignment
    @ViewBuilder let trailing: (ModelDescriptor) -> Trailing

    private static var osVersion: Int { ProcessInfo.processInfo.operatingSystemVersion.majorVersion }

    var body: some View {
        VStack(spacing: TX.Space.s8) {
            ForEach(SimpleModels.all) { model in
                let isMissingOS = model.minOS > Self.osVersion
                TXChoiceRow(isSelected: assignment == .model(model.id), action: { assignment = .model(model.id) }) {
                    VStack(alignment: .leading, spacing: TX.Space.s4) {
                        Text(model.displayName).font(TX.Typography.uiMedium).foregroundStyle(TX.Colors.textPrimary)
                        Text(isMissingOS ? ModelIncompatibility.needsOS(model.minOS).reason : model.subtitle)
                            .font(TX.Typography.secondary).foregroundStyle(TX.Colors.textPrimary)
                        Text(facts(of: model))
                            .font(TX.Typography.secondary.digits).foregroundStyle(TX.Colors.textSecondary)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                } trailing: {
                    trailing(model)
                }
                .disabled(isMissingOS)
            }
        }
    }

    /// «Parakeet Ultra · 25 idiomas · 1 h en unos 16 s».
    private func facts(of model: ModelDescriptor) -> String {
        [SimpleModels.originalName(of: model.id), model.languagesText, ModelMeasure.all[model.id]?.speedText]
            .compactMap { $0 }.joined(separator: " · ")
    }
}

/// Opened from the link at the end of Modelos.
private struct ModelLicencesSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: TX.Space.s16) {
            Text(TXL.t("models.licenses.title", "Licencias de los modelos")).txStyle(TX.Typography.sectionTitle)
            VStack(alignment: .leading, spacing: TX.Space.s16) {
                licence("Whisper (tiny, base, small, medium, large)", license: "MIT", author: "OpenAI / ggerganov", url: URL(string: "https://github.com/openai/whisper/blob/main/LICENSE"))
                licence("Parakeet TDT (v3, v2, Ultra, Redux)", license: "CC-BY-4.0", author: "NVIDIA / FluidInference / moondream", url: URL(string: "https://creativecommons.org/licenses/by/4.0/"))
                licence("Nemotron 3.5 ASR Streaming", license: "OpenMDW 1.1", author: "NVIDIA / FluidInference", url: URL(string: "https://openmdw.ai/license/1-1/"))
                licence("Nemotron Speech Streaming (EN)", license: "NVIDIA Open Model License", author: "NVIDIA / FluidInference", url: URL(string: "https://www.nvidia.com/en-us/agreements/enterprise-software/nvidia-open-model-license/"))
                licence("Cohere Transcribe 2.0, Cohere Transcribe 2.0 Nano", license: "Apache-2.0", author: "Cohere / FluidInference", url: URL(string: "https://www.apache.org/licenses/LICENSE-2.0"))
                licence("Omnilingual ASR", license: "Apache-2.0", author: "Meta / mahadegg / aufklarer", url: URL(string: "https://github.com/facebookresearch/omnilingual-asr/blob/main/LICENSE"))
                licence("VoxLingua107 ECAPA", license: "Apache-2.0", author: "SpeechBrain / ronyfadel", url: URL(string: "https://huggingface.co/speechbrain/lang-id-voxlingua107-ecapa"))
                licence("Qwen 3.5 9B", license: "Apache-2.0", author: "Alibaba / Nace AI", url: URL(string: "https://huggingface.co/Qwen/Qwen3.5-9B"))
                licence("Silero VAD", license: "MIT", author: "Silero Team", url: URL(string: "https://github.com/snakers4/silero-vad/blob/master/LICENSE"))
                licence("HTDemucs", license: "MIT", author: "Meta / dexxdean", url: URL(string: "https://huggingface.co/adefossez/HTDemucs"))
                licence(TXL.t("models.licenses.speakers", "Identificar hablantes: pyannote audio"), license: "CC-BY-4.0", author: "pyannote / FluidAudio", url: URL(string: "https://github.com/FluidInference/FluidAudio/blob/main/LICENSE"))
            }
            HStack {
                // The texts that the licences ask to give with the app.
                if let texts = Bundle.main.url(forResource: "licenses", withExtension: nil) {
                    Button(TXL.t("models.licenses.software", "Licencias del software…")) { NSWorkspace.shared.activateFileViewerSelecting([texts]) }
                        .buttonStyle(.link)
                }
                Spacer()
                Button(TXL.t("common.done", "Hecho")) { dismiss() }
                    .buttonStyle(TXPrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(TX.Space.s24)
        .frame(width: 520)
    }

    private func licence(_ name: String, license: String, author: String, url: URL?) -> some View {
        VStack(alignment: .leading, spacing: TX.Space.s4) {
            Text(name).font(TX.Typography.uiMedium).foregroundStyle(TX.Colors.textPrimary)
            HStack(spacing: TX.Space.s4) {
                Text(author).foregroundStyle(TX.Colors.textSecondary)
                if let url { Link(license, destination: url) }
            }
            .font(TX.Typography.secondary)
        }
    }
}
