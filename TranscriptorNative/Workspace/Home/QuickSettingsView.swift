import SwiftUI

/// One name for each option, in Inicio, Ajustes and the summaries.
enum OptionName {
    static var cleanText: String { TXL.t("option.clean", "Texto limpio") }
    static var skipSilences: String { TXL.t("option.skipSilences", "Saltar silencios") }
    static var speakers: String { TXL.t("option.speakers", "Quién habla") }
    static var translate: String { TXL.t("option.translate", "Traducir al inglés") }
    static var improveAudio: String { TXL.t("option.improve", "Mejorar el audio") }
    static var reduceNoise: String { TXL.t("option.noise", "Reducir ruido") }
    static var isolateVoice: String { TXL.t("option.voice", "Aislar la voz") }
    static var evenVolume: String { TXL.t("option.volume", "Igualar volumen") }
}

/// Language, model and preset, on one line.
struct QuickSettingsRow: View {
    @ObservedObject var model: QuickSettingsModel

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: TX.Space.s24) { controls }
            HStack(spacing: TX.Space.s8) { pickers }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var controls: some View {
        labeled(TXL.t("language.a11y", "Idioma")) { LanguagePicker(model: model) }
        labeled(TXL.t("ai.model", "Modelo")) { ModelPicker(model: model) }
        labeled(TXL.t("preset.a11y", "Perfil")) { PresetPicker(model: model) }
    }

    /// Where there is no room for the labels.
    @ViewBuilder private var pickers: some View {
        LanguagePicker(model: model)
        ModelPicker(model: model)
        PresetPicker(model: model)
    }

    private func labeled(_ label: String, @ViewBuilder control: () -> some View) -> some View {
        HStack(spacing: TX.Space.s8) {
            Text(label)
                .font(TX.Typography.ui)
                .foregroundStyle(TX.Colors.textSecondary)
                .accessibilityHidden(true)
            control()
        }
        .fixedSize()
    }
}

struct PresetPicker: View {
    @ObservedObject var model: QuickSettingsModel

    private var title: String {
        model.presetTitle ?? (model.isCustom ? TXL.t("preset.custom", "Personalizado") : TXL.t("preset.none", "Ninguno"))
    }

    var body: some View {
        Menu(title) {
            Toggle(TXL.t("preset.none", "Ninguno"), isOn: Binding(get: { model.presetId == nil }, set: { _ in model.clearPreset() }))
            Divider()
            ForEach(QuickSettingsModel.presetIds, id: \.self) { id in
                Toggle(QuickSettingsModel.presetTitle(id) ?? id, isOn: Binding(get: { model.presetId == id }, set: { _ in model.apply(preset: id) }))
            }
        }
        .fixedSize()
        .help(TXL.t("preset.help", "Configuración para clases, podcasts o entrevistas"))
        .accessibilityLabel(TXL.t("preset.a11y", "Perfil"))
        .accessibilityValue(title)
    }
}

/// Clean or literal text, for the models that can choose.
struct TranscriptStylePicker: View {
    @Binding var style: TranscriptStyle?

    var body: some View {
        Picker("", selection: Binding(get: { style ?? .clean }, set: { style = $0 })) {
            Text(TXL.t("style.clean", "Limpio")).tag(TranscriptStyle.clean)
            Text(TXL.t("style.literal", "Literal")).tag(TranscriptStyle.literal)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        .accessibilityLabel(TXL.t("settings.style", "Estilo del texto"))
        .help(TXL.t("settings.style.help", "Limpio quita los «eh» y «mmm». Literal los conserva."))
    }
}

struct LanguagePicker: View {
    @ObservedObject var model: QuickSettingsModel

    private var title: String? {
        model.settings.language == "auto" ? TXL.t("language.auto.short", "Detectar") : nil
    }

    var body: some View {
        let englishOnly = ModelCapabilities.isEnglishOnly(model.settings.selectedModelId)
        SpokenLanguagePicker(
            selection: Binding(get: { model.settings.language }, set: { model.settings.language = $0; model.userChanged() }),
            title: title)
        .disabled(englishOnly)
        .help(englishOnly ? TXL.t("language.englishOnly", "Este modelo solo transcribe inglés") : TXL.t("language.help", "Idioma del audio"))
        .accessibilityLabel(TXL.t("language.a11y", "Idioma"))
        .accessibilityValue(TXFormat.languageName(model.settings.language))
    }
}

/// Model menu grouped by Automático / Recomendados / Avanzados (spec 6.1).
struct ModelPicker: View {
    @ObservedObject var model: QuickSettingsModel

    var body: some View {
        ModelPickerView(
            task: .files,
            currentLanguage: model.settings.language,
            translate: model.settings.translate,
            isShort: true,
            assignment: Binding(
                get: { ModelAssignment(storage: model.settings.selectedModelId) },
                set: { model.settings.selectedModelId = $0.storage; model.userChanged() })
        )
    }
}

/// The options of a job: what each one does is in the row, so nobody has to know what «VAD» means.
struct OptionList: View {
    @ObservedObject var model: QuickSettingsModel
    @AppStorage("home.moreOptions") private var showsMore = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            TXSeparator().padding(.bottom, TX.Space.s4)
            row(OptionName.speakers, TXL.t("option.speakers.text", "Separa las voces")) {
                if model.settings.enableDiarization { SpeakerCountPicker(count: $model.settings.speakerCount) }
                switchControl(OptionName.speakers, isOn: $model.settings.enableDiarization)
                    .accessibilityHint(TXL.t("option.speakers.text", "Separa las voces"))
            }
            .help(ModelCapabilities.speakersHelp)
            TXFoldButton(title: TXL.t("common.moreOptions", "Más opciones"), detail: changes, isOpen: $showsMore)
                .font(TX.Typography.uiMedium)
                .foregroundStyle(TX.Colors.textPrimary)
                .frame(minHeight: TX.Size.settingsRow)
            if showsMore { more }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(TXL.t("tile.header", "Opciones"))
    }

    /// What is not as usual, to see it without opening the list.
    private var changes: String? {
        let settings = model.settings
        let names = [
            ModelCapabilities.supportsTranscriptStyle(settings) && settings.transcriptStyle == .literal ? TXL.t("option.literal", "Texto literal") : nil,
            settings.useVAD ? nil : TXL.t("option.keepSilences", "Sin saltar silencios"),
            settings.translate ? OptionName.translate : nil,
            model.noiseReduction == .off ? nil : model.noiseReduction.title,
            settings.normalize ? OptionName.evenVolume : nil,
        ].compactMap { $0 }
        return names.isEmpty ? nil : names.joined(separator: ", ")
    }

    private var more: some View {
        VStack(alignment: .leading, spacing: 0) {
            if ModelCapabilities.supportsTranscriptStyle(model.settings) {
                row(OptionName.cleanText, TXL.t("option.clean.text", "Quita los «eh» y «mmm»"), isOn: Binding(
                    get: { (model.settings.transcriptStyle ?? .clean) == .clean }, set: { model.settings.transcriptStyle = $0 ? .clean : .literal }))
            }
            row(OptionName.skipSilences, TXL.t("option.skipSilences.text", "Más rápido y sin frases inventadas"), isOn: $model.settings.useVAD)
            row(OptionName.translate, translateText, isOn: $model.settings.translate)
                .disabled(!ModelCapabilities.canTranslate(model.settings))
            row(OptionName.improveAudio, improveText) { ImproveAudioMenu(model: model) }
                .help(model.noiseReduction == .demucs ? ModelCapabilities.voiceIsolationHelp : "")
            Button(TXL.t("option.more", "Más ajustes…")) { SettingsNavigator.open(.language) }
                .buttonStyle(TXBorderlessButtonStyle(tint: TX.Colors.textSecondary))
                .padding(.leading, -6)
                .padding(.top, TX.Space.s4)
        }
    }

    private var translateText: String {
        SpokenLanguages.language(model.settings.language).map { $0.whisperCode == nil } ?? false
            ? TXL.t("option.translate.unknown", "No se puede desde este idioma")
            : TXL.t("option.translate.text", "Escribe el texto en inglés")
    }

    private var improveText: String {
        model.noiseReduction == .demucs
            ? TXL.t("option.voice.text", "Separa la voz de la música. Tarda más")
            : TXL.t("option.improve.text", "Solo si no se entiende")
    }

    private func row(_ title: String, _ text: String, isOn: Binding<Bool>) -> some View {
        row(title, text) { switchControl(title, isOn: isOn).accessibilityHint(text) }
    }

    private func switchControl(_ title: String, isOn: Binding<Bool>) -> some View {
        Toggle(title, isOn: Binding(get: { isOn.wrappedValue }, set: { isOn.wrappedValue = $0; model.userChanged() }))
            .toggleStyle(.switch)
            .controlSize(.mini)
            .labelsHidden()
    }

    private func row(_ title: String, _ text: String, @ViewBuilder control: () -> some View) -> some View {
        HStack(spacing: TX.Space.s8) {
            Text(title)
                .font(TX.Typography.uiMedium)
                .foregroundStyle(TX.Colors.textPrimary)
                .frame(width: 128, alignment: .leading)
                .accessibilityHidden(true)
            Text(text)
                .font(TX.Typography.secondary)
                .foregroundStyle(TX.Colors.textSecondary)
                .accessibilityHidden(true)
            Spacer(minLength: 0)
            control()
        }
        .lineLimit(1)
        .frame(minHeight: TX.Size.settingsRow)
    }
}

/// How many people speak. Who knows it gets better separated voices.
struct SpeakerCountPicker: View {
    static let counts = 2...15
    @Binding var count: Int?

    static func title(_ count: Int) -> String { TXL.n("speakers.count", "%d persona", "%d personas", count) }

    var body: some View {
        Picker("", selection: $count) {
            Text(TXL.t("speakers.count.auto", "Detectar cuántas")).tag(Int?.none)
            Divider()
            ForEach(Self.counts, id: \.self) { Text(Self.title($0)).tag(Optional($0)) }
        }
        .labelsHidden()
        .fixedSize()
        .help(TXL.t("speakers.count.help", "Si sabes cuántas personas hablan, las voces se separan mejor"))
        .accessibilityLabel(TXL.t("speakers.count.a11y", "Cuántas personas hablan"))
    }
}

/// Noise and volume can make the text worse, so they are together and off.
struct ImproveAudioMenu: View {
    @ObservedObject var model: QuickSettingsModel

    private var title: String {
        let names = [model.noiseReduction == .off ? nil : model.noiseReduction.title, model.settings.normalize ? OptionName.evenVolume : nil]
        let active = names.compactMap { $0 }
        return active.isEmpty ? TXL.t("common.no", "No") : active.joined(separator: " + ")
    }

    var body: some View {
        Menu(title) {
            Toggle(TXL.t("common.no", "No"), isOn: Binding(
                get: { model.noiseReduction == .off && !model.settings.normalize },
                set: { _ in model.settings.normalize = false; model.noiseReduction = .off }))
            Divider()
            noise(.deepFilter)
            noise(.demucs)
            Toggle(OptionName.evenVolume, isOn: Binding(get: { model.settings.normalize }, set: { model.settings.normalize = $0; model.userChanged() }))
        }
        .fixedSize()
        .accessibilityLabel(OptionName.improveAudio)
        .accessibilityValue(title)
    }

    private func noise(_ kind: QuickSettingsModel.NoiseReduction) -> some View {
        Toggle(kind.title, isOn: Binding(get: { model.noiseReduction == kind }, set: { model.noiseReduction = $0 ? kind : .off }))
    }
}
