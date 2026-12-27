import SwiftUI

/// Configuration of the jobs created from one view (Inicio, link sheet, record popover), spec 6.5.
///
/// A preset fixes language, model, preprocessing and transcription options; everything else
/// comes from the defaults edited in Ajustes › Idioma. Changing a value the preset fixed
/// turns the configuration into «Personalizado».
@MainActor
final class QuickSettingsModel: ObservableObject {
    static let presetIds = ["lecture", "podcast", "interview"]
    /// No default preset unless the user chooses one in Ajustes › Idioma (keeps the previous behaviour).
    static let defaultPresetId = ""

    @Published var settings: TranscriptionSettings
    /// Preset currently applied and unchanged, or nil when custom.
    @Published private(set) var presetId: String?
    /// Last preset applied (for «Volver a Entrevista»).
    @Published private(set) var lastPresetId: String?

    /// Inicio and Ajustes › Idioma show the same configuration: every change here is
    /// saved as the default, and a change in Ajustes is reflected here at once.
    private let syncsWithDefaults: Bool
    private var isPulling = false
    private var observers: [NSObjectProtocol] = []

    init(defaults: TranscriptionSettings = QuickSettingsModel.defaultSettings(), syncsWithDefaults: Bool = false) {
        self.syncsWithDefaults = syncsWithDefaults
        settings = defaults
        let preset = UserDefaults.standard.string(forKey: "defaults.preset") ?? Self.defaultPresetId
        if Self.presetIds.contains(preset) { apply(preset: preset) }
        sanitize()
        guard syncsWithDefaults else { return }
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: .defaultSettingsChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.pullDefaults() }
        })
        observers.append(center.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.pullPreset() }
        })
    }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    /// Saves this configuration as the default (Ajustes › Idioma).
    private func pushDefaults() {
        guard syncsWithDefaults, !isPulling else { return }
        isPulling = true
        defer { isPulling = false }
        saveDefaults()
        let preset = presetId ?? ""
        if UserDefaults.standard.string(forKey: "defaults.preset") ?? "" != preset {
            UserDefaults.standard.set(preset, forKey: "defaults.preset")
        }
    }

    private func saveDefaults() {
        let saved = settings.withoutOwnDetails
        if DefaultsModel.shared.settings != saved { DefaultsModel.shared.settings = saved }
    }

    /// Ajustes changed a default: take it, and recompute whether a preset still applies.
    private func pullDefaults() {
        guard !isPulling else { return }
        var saved = DefaultsModel.shared.settings
        saved.speakerCount = settings.speakerCount
        guard saved != settings else { return }
        isPulling = true
        defer { isPulling = false }
        settings = saved
        sanitize()
        if let id = presetId, !matches(preset: id) { presetId = nil }
    }

    /// The «Preset por defecto» picker in Ajustes.
    private func pullPreset() {
        guard !isPulling else { return }
        let preset = UserDefaults.standard.string(forKey: "defaults.preset") ?? ""
        guard preset != (presetId ?? "") else { return }
        isPulling = true
        defer { isPulling = false }
        if Self.presetIds.contains(preset) {
            apply(preset: preset)
            saveDefaults()
        } else {
            presetId = nil
        }
    }

    nonisolated static func defaultSettings() -> TranscriptionSettings {
        guard let data = UserDefaults.standard.data(forKey: "transcription_settings"),
              var saved = try? JSONDecoder().decode(TranscriptionSettings.self, from: data) else {
            var new = TranscriptionSettings.default
            if SimpleModels.isOn { new.selectedModelId = SimpleModels.ids[0] }
            return new
        }
        // The lecture preset of earlier versions left this in the settings; it pushes Spanish towards English.
        if saved.initialPrompt == "Academic lecture. Technical vocabulary." { saved.initialPrompt = "" }
        return saved
    }

    static func presetSettings(_ id: String) -> TranscriptionSettings {
        switch id {
        case "lecture": return .lecture
        case "podcast": return .podcast
        default: return .interview
        }
    }

    static func presetTitle(_ id: String?) -> String? {
        switch id {
        case "lecture": return TXL.t("preset.lecture", "Clase")
        case "podcast": return TXL.t("preset.podcast", "Podcast")
        case "interview": return TXL.t("preset.interview", "Entrevista")
        default: return nil
        }
    }

    /// Modelo asignado a cada preset mostrado con su nombre amigable (6.6).
    static func presetModelName(_ id: String?) -> String? {
        guard let id, presetIds.contains(id), !SimpleModels.isOn else { return nil }
        return ModelCatalog.formattedName(for: presetSettings(id).selectedModelId)
    }

    /// Settings for a preset id on top of the user's defaults (record popover).
    static func settings(forPreset id: String) -> TranscriptionSettings {
        let model = QuickSettingsModel()
        if presetIds.contains(id) { model.apply(preset: id) }
        model.sanitize()
        return model.settings
    }

    var presetTitle: String? { Self.presetTitle(presetId) }
    var isCustom: Bool { presetId == nil && lastPresetId != nil }

    func apply(preset id: String) {
        let p = Self.presetSettings(id)
        settings.language = p.language
        if !SimpleModels.isOn { settings.selectedModelId = p.selectedModelId }
        settings.useVAD = p.useVAD
        settings.vadThreshold = p.vadThreshold
        settings.vadMinSilenceDuration = p.vadMinSilenceDuration
        settings.enableDiarization = p.enableDiarization
        settings.deepfilter = p.deepfilter
        settings.isolateVoice = p.isolateVoice
        settings.normalize = p.normalize
        settings.suppressNonSpeech = p.suppressNonSpeech
        settings.translate = p.translate
        settings.initialPrompt = p.initialPrompt
        presetId = id
        lastPresetId = id
        sanitize()
        pushDefaults()
    }

    func clearPreset() {
        presetId = nil
        lastPresetId = nil
        pushDefaults()
    }

    /// Call after any manual change: a value differing from the preset makes it «Personalizado».
    func userChanged() {
        sanitize()
        if let id = presetId, !matches(preset: id) { presetId = nil }
        pushDefaults()
    }

    /// The values a preset fixes are still the preset's.
    private func matches(preset id: String) -> Bool {
        let p = Self.presetSettings(id)
        let presetDiarization = p.enableDiarization && ModelCapabilities.supportsDiarization(settings.selectedModelId)
        return settings.language == p.language
            && (SimpleModels.isOn || settings.selectedModelId == p.selectedModelId)
            && settings.useVAD == p.useVAD
            && settings.deepfilter == p.deepfilter
            && settings.isolateVoice == p.isolateVoice
            && settings.normalize == p.normalize
            && settings.translate == p.translate
            && settings.enableDiarization == presetDiarization
    }

    /// Removes options the chosen model cannot honour (spec 6.5 compatibility notes).
    func sanitize() {
        if !ModelCapabilities.supportsDiarization(settings.selectedModelId) { settings.enableDiarization = false }
        if ModelCapabilities.isEnglishOnly(settings.selectedModelId) {
            settings.language = "en"
            settings.translate = false
        }
    }

    /// Noise reduction as one choice: No · Reducir ruido (DeepFilter) · Aislar la voz (HTDemucs).
    enum NoiseReduction: String, CaseIterable, Identifiable {
        case off, deepFilter, demucs
        var id: String { rawValue }
        var title: String {
            switch self {
            case .off: return TXL.t("common.no", "No")
            case .deepFilter: return OptionName.reduceNoise
            case .demucs: return OptionName.isolateVoice
            }
        }
    }

    var noiseReduction: NoiseReduction {
        get { settings.isolateVoice ? .demucs : (settings.deepfilter ? .deepFilter : .off) }
        set {
            settings.deepfilter = newValue == .deepFilter
            settings.isolateVoice = newValue == .demucs
            userChanged()
        }
    }

    /// Short summary for job views and chips: preset, model, language, active options.
    var summaryTags: [String] { Self.summaryTags(for: settings, presetName: presetTitle) }

    static func summaryTags(for s: TranscriptionSettings, presetName: String?) -> [String] {
        var tags: [String] = []
        if let presetName { tags.append(presetName) }
        let modelDesc = ModelCatalog.descriptor(id: s.selectedModelId)
        let showTech = TaskModelPreferences.shared.showTechnicalNames
        let modelName = modelDesc.map { ModelCatalog.formattedName(for: $0.id, showTechnical: showTech) } ?? s.selectedModelId
        tags.append([modelName, modelDesc?.engine.badge].compactMap { $0 }.joined(separator: " · "))
        tags.append(TXFormat.languageName(s.language))
        if s.isolateVoice { tags.append(OptionName.isolateVoice) } else if s.deepfilter { tags.append(OptionName.reduceNoise) }
        if s.normalize { tags.append(OptionName.evenVolume) }
        if s.useVAD { tags.append(OptionName.skipSilences) }
        if s.enableDiarization { tags.append(s.speakerCount.map(SpeakerCountPicker.title) ?? OptionName.speakers) }
        if s.translate { tags.append(OptionName.translate) }
        return tags
    }
}

/// What each whisper model can do, from the catalogue (spec 12.1 #7).
enum ModelCapabilities {
    /// Speakers are identified after whisper (SpeakerDiarizationService), so every
    /// model supports it, in any language.
    static func supportsDiarization(_ modelId: String) -> Bool { true }

    /// Whether the files model writes clean or literal text (Cohere and Parakeet).
    @MainActor
    static func supportsTranscriptStyle(_ settings: TranscriptionSettings) -> Bool {
        let context = ModelSelection.context(language: settings.language, translate: settings.translate)
        let resolution = ModelResolver.resolve(
            task: .files, assignment: ModelAssignment(storage: settings.selectedModelId), in: context)
        return resolution.model.map { writesStyles($0.id) } ?? false
    }

    /// Whisper is the one that translates, from the languages that it knows.
    static func canTranslate(_ settings: TranscriptionSettings) -> Bool {
        guard !isEnglishOnly(settings.selectedModelId) else { return false }
        return SpokenLanguages.language(settings.language).map { $0.whisperCode != nil } ?? true
    }

    static func writesStyles(_ modelId: String) -> Bool {
        let engine = ModelCatalog.descriptor(id: modelId)?.engine
        return engine == .cohere || engine == .parakeet
    }

    /// Help under «Identificar hablantes»: what happens the first time.
    static var speakersHelp: String {
        TurnsModel.isDownloaded
            ? TXL.t("options.speakers.help", "Detecta quién habla en este Mac. Funciona en cualquier idioma.")
            : TXL.f("options.speakers.helpDownload", "Detecta quién habla en este Mac. La primera vez descarga %@.", TXFormat.bytes(TurnsModel.downloadSize))
    }

    /// Help of voice isolation: what it is for and what happens the first time.
    static var voiceIsolationHelp: String {
        VoiceIsolationModel.isDownloaded
            ? TXL.t("options.voice.help", "Separa la voz de la música. Tarda más.")
            : TXL.f("options.voice.helpDownload", "Separa la voz de la música. Tarda más. La primera vez descarga %@.",
                    TXFormat.bytes(VoiceIsolationModel.downloadSize))
    }

    /// English-only models end in «.en»; none of the catalogue models is one.
    static func isEnglishOnly(_ modelId: String) -> Bool {
        ModelCatalog.descriptor(id: modelId)?.isEnglishOnly ?? (modelId.hasSuffix(".en") || modelId.contains(".en-"))
    }
}
