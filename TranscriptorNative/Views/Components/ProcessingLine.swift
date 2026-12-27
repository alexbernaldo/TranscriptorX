import SwiftUI

/// «Transcripción: en este Mac». The same line wherever something is captured, transcribed or given to an AI.
struct ProcessingLine: View {
    enum Work {
        case transcription, translation, ai

        var name: String {
            switch self {
            case .transcription: return TXL.t("place.work.transcription", "Transcripción")
            case .translation: return TXL.t("place.work.translation", "Traducción")
            case .ai: return TXL.t("place.work.ai", "IA")
            }
        }
    }

    let work: Work
    var place = ProcessingPlace.thisMac

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: TX.Space.s8) {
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
            VStack(alignment: .leading, spacing: TX.Space.s8) {
                if ai.needsPermission {
                    HStack(alignment: .firstTextBaseline, spacing: TX.Space.s8) {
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
