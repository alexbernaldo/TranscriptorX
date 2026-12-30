import SwiftUI

/// Every option of Ajustes, to find it by its name or by other words for the same.
struct SettingsEntry: Identifiable, Hashable {
    let section: SettingsSection
    let title: String
    /// Other ways to call it.
    var words = ""

    var id: String { section.rawValue + title }

    static var all: [SettingsEntry] {
        [
            SettingsEntry(section: .behavior, title: TXL.t("settings.appearance", "Apariencia"), words: TXL.t("settings.words.appearance", "oscuro claro tema color")),
            SettingsEntry(section: .behavior, title: TXL.t("settings.transcriptSize", "Tamaño del texto"), words: TXL.t("settings.words.size", "letra fuente grande zoom")),
            SettingsEntry(section: .behavior, title: TXL.t("settings.retention", "Conservar eliminados"), words: TXL.t("settings.words.trash", "papelera borrar días")),
            SettingsEntry(section: .behavior, title: TXL.t("settings.uiLanguage", "Idioma de la interfaz"), words: TXL.t("settings.words.language", "español inglés")),
            SettingsEntry(section: .behavior, title: TXL.t("settings.hideDock", "Ocultar del Dock"), words: TXL.t("settings.words.background", "cerrar segundo plano icono")),
            SettingsEntry(section: .behavior, title: TXL.t("settings.menubar", "Mostrar en la barra de menús"), words: TXL.t("settings.words.background", "cerrar segundo plano icono")),
            SettingsEntry(section: .behavior, title: TXL.t("settings.keepRunning", "Seguir funcionando al cerrar la ventana"), words: TXL.t("settings.words.background", "cerrar segundo plano icono")),
            SettingsEntry(section: .behavior, title: TXL.t("settings.announceSegments", "Leer los segmentos que llegan con VoiceOver")),
            SettingsEntry(section: .behavior, title: TXL.t("settings.updates", "Actualizaciones"), words: TXL.t("settings.words.updates", "versión nueva")),
            SettingsEntry(section: .privacy, title: TXL.t("privacy.connections", "Cuándo se conecta a internet"), words: TXL.t("settings.words.privacy", "internet datos conexión")),
            SettingsEntry(section: .language, title: TXL.t("settings.defaultLanguage", "Idioma de transcripción por defecto"), words: TXL.t("settings.words.language", "español inglés")),
            SettingsEntry(section: .language, title: TXL.t("settings.defaultPreset", "Perfil por defecto")),
            SettingsEntry(section: .language, title: TXL.t("settings.keepAudio", "Guardar el audio con la transcripción")),
            SettingsEntry(section: .language, title: TXL.t("option.improve", "Mejorar el audio"), words: TXL.t("settings.words.noise", "ruido voz música calidad")),
            SettingsEntry(section: .language, title: TXL.t("option.volume", "Igualar volumen"), words: TXL.t("settings.words.noise", "ruido voz música calidad")),
            SettingsEntry(section: .language, title: TXL.t("option.skipSilences", "Saltar silencios")),
            SettingsEntry(section: .language, title: TXL.t("option.speakers", "Quién habla"), words: TXL.t("settings.words.speakers", "hablantes personas voces nombres reconocer")),
            SettingsEntry(section: .language, title: TXL.t("option.translate", "Traducir al inglés")),
            SettingsEntry(section: .language, title: TXL.t("settings.style", "Estilo del texto"), words: TXL.t("settings.words.fillers", "limpio literal muletillas")),
            SettingsEntry(section: .language, title: TXL.t("settings.suppressFillers", "Suprimir sonidos que no son voz")),
            SettingsEntry(section: .language, title: TXL.t("names.spoken.toggle", "Poner los nombres que se dicen"), words: TXL.t("settings.words.speakers", "hablantes personas voces nombres reconocer")),
            SettingsEntry(section: .language, title: TXL.t("voices.toggle", "Reconocer a personas de otras grabaciones"), words: TXL.t("settings.words.speakers", "hablantes personas voces nombres reconocer")),
            SettingsEntry(section: .language, title: TXL.t("settings.advanced", "Avanzado")),
            SettingsEntry(section: .models, title: TXL.t("models.mode", "Modo")),
            SettingsEntry(section: .models, title: TXL.t("models.tasks.title", "Modelo por tarea")),
            SettingsEntry(section: .models, title: TXL.t("models.memory.title", "Memoria"), words: TXL.t("settings.words.memory", "ram rendimiento liberar")),
            SettingsEntry(section: .models, title: TXL.t("models.memory.keepReady", "Mantener el modelo listo"), words: TXL.t("settings.words.memory", "ram rendimiento liberar")),
            SettingsEntry(section: .models, title: TXL.t("models.storage.title", "Almacenamiento"), words: TXL.t("settings.words.trash", "papelera borrar días")),
            SettingsEntry(section: .text, title: TXL.t("settings.text.enabled", "Limpiar las transcripciones"), words: TXL.t("settings.words.fillers", "limpio literal muletillas")),
            SettingsEntry(section: .text, title: TXL.t("settings.text.vocabulary", "Vocabulario"), words: TXL.t("settings.words.vocabulary", "nombres palabras siglas")),
            SettingsEntry(section: .text, title: TXL.t("settings.text.suggest", "Proponer las palabras que corriges"), words: TXL.t("settings.words.vocabulary", "nombres palabras siglas")),
            SettingsEntry(section: .text, title: TXL.t("settings.text.doubtful", "Subrayar las palabras dudosas")),
            SettingsEntry(section: .text, title: TXL.t("settings.text.ignored.group", "Frases que se ignoran")),
            SettingsEntry(section: .text, title: TXL.t("settings.text.replacements.title", "Reemplazos"), words: TXL.t("settings.words.vocabulary", "nombres palabras siglas")),
            SettingsEntry(section: .ai, title: TXL.t("settings.ai.provider", "Proveedor por defecto"), words: TXL.t("settings.words.ai", "ollama lm studio apple intelligence resumen")),
            SettingsEntry(section: .ai, title: TXL.t("ai.summary.always", "Resumir siempre al terminar"), words: TXL.t("settings.words.ai", "ollama lm studio apple intelligence resumen")),
            SettingsEntry(section: .ai, title: QwenModel.name, words: TXL.t("settings.words.ai", "ollama lm studio apple intelligence resumen")),
            SettingsEntry(section: .recording, title: TXL.t("settings.defaultSource", "Fuente por defecto")),
            SettingsEntry(section: .recording, title: TXL.t("settings.defaultMic", "Micrófono por defecto")),
            SettingsEntry(section: .recording, title: TXL.t("settings.recordingPanel", "Panel flotante al grabar"), words: TXL.t("settings.words.panel", "barra ventana ocultar mover")),
            SettingsEntry(section: .recording, title: TXL.t("settings.meetings", "Avisar cuando empieza una llamada"), words: TXL.t("settings.words.meetings", "reunión zoom teams meet calendario aviso invitados")),
            SettingsEntry(section: .recording, title: TXL.t("settings.live.speakers", "Separar las voces"), words: TXL.t("settings.words.speakers", "hablantes personas voces nombres reconocer")),
            SettingsEntry(section: .recording, title: TXL.t("settings.captions.toggle", "Mostrar mientras grabas"), words: TXL.t("settings.words.subtitles", "en vivo pantalla")),
            SettingsEntry(section: .dictation, title: TXL.t("settings.dictation.enable", "Activar el dictado")),
            SettingsEntry(section: .dictation, title: TXL.t("settings.dictation.shortcut", "Atajo"), words: TXL.t("settings.words.shortcut", "tecla teclado")),
            SettingsEntry(section: .dictation, title: TXL.t("settings.dictation.activation", "Modo del atajo"), words: TXL.t("settings.words.shortcut", "tecla teclado")),
            SettingsEntry(section: .dictation, title: TXL.t("settings.dictation.keepReady", "Mantener listo el dictado"), words: TXL.t("settings.words.memory", "ram rendimiento liberar")),
            SettingsEntry(section: .dictation, title: TXL.t("settings.dictation.accessibility", "Permiso de Accesibilidad")),
            SettingsEntry(section: .dictation, title: TXL.t("settings.dictation.microphone", "Micrófono")),
            SettingsEntry(section: .dictation, title: TXL.t("settings.dictation.sounds", "Sonido al empezar y al terminar")),
            SettingsEntry(section: .dictation, title: TXL.t("settings.dictation.mute", "Silenciar los altavoces mientras dictas")),
            SettingsEntry(section: .dictation, title: TXL.t("settings.dictation.language", "Idioma"), words: TXL.t("settings.words.language", "español inglés")),
            SettingsEntry(section: .dictation, title: TXL.t("settings.dictation.model", "Modelo")),
            SettingsEntry(section: .dictation, title: TXL.t("settings.dictation.translate", "Traducir al inglés")),
            SettingsEntry(section: .dictation, title: TXL.t("settings.dictation.fillers", "Quitar muletillas")),
            SettingsEntry(section: .dictation, title: TXL.t("settings.dictation.spoken_punctuation", "Puntuación dictada")),
            SettingsEntry(section: .dictation, title: TXL.t("settings.dictation.polish_ai", "Pulir con IA"), words: TXL.t("settings.words.ai", "ollama lm studio apple intelligence resumen")),
            SettingsEntry(section: .dictation, title: TXL.t("edit.toggle", "Editar por voz lo que seleccionas")),
            SettingsEntry(section: .dictation, title: TXL.t("settings.dictation.insertion", "Cómo llega el texto")),
            SettingsEntry(section: .dictation, title: TXL.t("settings.dictation.keepClipboard", "Dejar el dictado en el portapapeles")),
            SettingsEntry(section: .dictation, title: TXL.t("settings.dictation.autoSubmit", "Enviar al terminar")),
            SettingsEntry(section: .dictation, title: TXL.t("settings.dictation.trailingSpace", "Añadir un espacio al final")),
            SettingsEntry(section: .dictation, title: TXL.t("settings.dictation.retention", "Guardar los dictados"), words: TXL.t("settings.words.trash", "papelera borrar días")),
            SettingsEntry(section: .dictation, title: TXL.t("settings.dictation.overlay", "Dónde aparece")),
            SettingsEntry(section: .dictation, title: TXL.t("dictation.styles.toggle", "Escribir según la app")),
            SettingsEntry(section: .automation, title: TXL.t("automation.folders", "Carpetas vigiladas"), words: TXL.t("settings.words.connect", "obsidian notion slack atajos automatizar")),
            SettingsEntry(section: .automation, title: TXL.t("notes.folder", "Carpeta de las notas"), words: TXL.t("settings.words.connect", "obsidian notion slack atajos automatizar")),
            SettingsEntry(section: .automation, title: TXL.t("notes.shortcut", "Atajo al terminar"), words: TXL.t("settings.words.connect", "obsidian notion slack atajos automatizar")),
            SettingsEntry(section: .automation, title: TXL.t("shortcut.example", "Atajos de ejemplo"), words: TXL.t("settings.words.connect", "obsidian notion slack atajos automatizar")),
            SettingsEntry(section: .automation, title: TXL.t("notes.folder.transcript", "Incluir la transcripción entera"), words: TXL.t("settings.words.connect", "obsidian notion slack atajos automatizar")),
            SettingsEntry(section: .automation, title: TXL.t("automation.cli.tool", "Herramienta tx")),
            SettingsEntry(section: .automation, title: TXL.t("mcp.toggle", "Dejar que los agentes lean el historial")),
        ]
    }

    /// All the words, in any order, at the start of some word of the option.
    static func find(_ query: String) -> [SettingsEntry] {
        let wanted = pieces(of: query)
        guard !wanted.isEmpty else { return [] }
        let found = all.filter { entry in
            let words = pieces(of: "\(entry.title) \(entry.words) \(entry.section.title)")
            return wanted.allSatisfy { piece in words.contains { $0.hasPrefix(piece) } }
        }
        // First the ones that say it in their name.
        return found.filter { $0.matches(wanted) } + found.filter { !$0.matches(wanted) }
    }

    private func matches(_ wanted: [String]) -> Bool {
        let words = Self.pieces(of: title)
        return wanted.allSatisfy { piece in words.contains { $0.hasPrefix(piece) } }
    }

    private static func pieces(of text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }
}

/// The options that match, in the place of the sections.
struct SettingsResults: View {
    let query: String
    @ObservedObject private var navigator = SettingsNavigator.shared

    var body: some View {
        let found = SettingsEntry.find(query)
        if found.isEmpty {
            Text(TXL.f("settings.search.none", "Nada con «%@»", query))
                .foregroundStyle(TX.Colors.textSecondary)
        } else {
            ForEach(found) { entry in
                VStack(alignment: .leading, spacing: 0) {
                    Text(entry.title).fixedSize(horizontal: false, vertical: true)
                    Text(entry.section.title).font(TX.Typography.secondary).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, TX.Space.s4)
                .contentShape(Rectangle())
                .tag(entry.id)
                .accessibilityElement(children: .combine)
            }
        }
    }
}
