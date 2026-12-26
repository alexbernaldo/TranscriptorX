import SwiftUI

/// «Transcripción: en este Mac». The same line wherever something is captured, transcribed or given to an AI.
struct ProcessingLine: View {
    enum Work {
        case recording, transcription, translation, ai

        var name: String {
            switch self {
            case .recording: return TXL.t("place.work.recording", "Grabación y transcripción")
            case .transcription: return TXL.t("place.work.transcription", "Transcripción")
            case .translation: return TXL.t("place.work.translation", "Traducción")
            case .ai: return TXL.t("place.work.ai", "IA")
            }
        }
    }

    let work: Work
    var place = ProcessingPlace.thisMac

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: place.isThisMac ? "desktopcomputer" : "cloud")
                .foregroundStyle(place.isThisMac ? TX.Colors.textSecondary : TX.Colors.warning)
                .accessibilityHidden(true)
            Text("\(work.name): \(place.text)")
                .foregroundStyle(place.isThisMac ? TX.Colors.textSecondary : TX.Colors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(TX.Typography.secondary)
        .accessibilityElement(children: .combine)
    }
}

/// Before the first text goes to a model of the cloud: nothing is sent until the user allows it.
struct CloudPermissionNotice: View {
    @ObservedObject private var ai = AIController.shared

    var body: some View {
        if case .cloud(let host) = ai.place, let model = ai.selectedModel {
            VStack(alignment: .leading, spacing: 6) {
                if ai.needsPermission {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(TX.Colors.warning).accessibilityHidden(true)
                        Text(TXL.f("cloud.notice", "%@ trabaja en la nube: el texto saldría de tu Mac hacia %@. La app no le envía nada hasta que lo permitas.",
                                   model, host))
                            .foregroundStyle(TX.Colors.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Button(TXL.t("cloud.allow", "Permitir con este modelo")) { ai.setCloudAllowed(true) }
                        .buttonStyle(TXSecondaryButtonStyle(size: .small))
                } else {
                    Button(TXL.t("cloud.stop", "Dejar de enviarle texto")) { ai.setCloudAllowed(false) }
                        .buttonStyle(TXBorderlessButtonStyle())
                }
            }
            .font(TX.Typography.secondary)
        }
    }
}

/// A text ready to paste in the chat of a meeting, so that everyone knows that it is being recorded.
struct MeetingNoticeMenu: View {
    /// Only the icon, where there is no room.
    var isShort = false

    var body: some View {
        Menu {
            Button(TXL.t("meeting.notice.es", "Copiar en español")) { copy("es") }
            Button(TXL.t("meeting.notice.en", "Copiar en inglés")) { copy("en") }
        } label: {
            if isShort {
                Image(systemName: "megaphone")
            } else {
                Text(TXL.t("meeting.notice", "Avisar de que grabas"))
            }
        }
        .fixedSize()
        .help(TXL.t("meeting.notice.help", "Copia un aviso para pegarlo en el chat de la reunión"))
        .accessibilityLabel(TXL.t("meeting.notice", "Avisar de que grabas"))
    }

    private func copy(_ language: String) {
        let ai = AIController.shared
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(Self.text(in: language, ai: ai.needsPermission ? .thisMac : ai.place), forType: .string)
        WorkspaceState.shared.showToast(ToastItem(icon: .success, text: TXL.t("meeting.notice.copied", "Aviso copiado")))
    }

    /// It is for other people, so its language is chosen each time and is not the one of the app.
    static func text(in language: String, ai: ProcessingPlace) -> String {
        let isSpanish = language == "es"
        let start = isSpanish
            ? "Voy a grabar el audio de esta reunión para tener la transcripción."
            : "I am going to record the audio of this meeting to have a transcript."
        let place: String
        switch ai {
        case .thisMac:
            place = isSpanish
                ? "Se procesa en mi ordenador y no se sube a ningún servicio."
                : "It is processed on my computer and is not uploaded to any service."
        case .cloud(let host):
            place = isSpanish
                ? "El audio se procesa en mi ordenador. El texto puede pasar por una IA en la nube (\(host))."
                : "The audio is processed on my computer. The text may go through an AI in the cloud (\(host))."
        }
        let end = isSpanish ? "Si prefieres que no grabe, dímelo." : "If you would rather I did not record, please tell me."
        return [start, place, end].joined(separator: " ")
    }
}
