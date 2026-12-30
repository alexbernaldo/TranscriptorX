import SwiftUI

/// Whether the user has already answered about the AI that can be downloaded. It is only asked once.
@MainActor
enum QwenChoice {
    static let isAnsweredKey = "ai.qwen.answered"

    /// Nothing to offer: it is here, it is coming, or it does not fit.
    static var isPossible: Bool {
        guard QwenModel.fitsInThisMac else { return false }
        switch QwenDownload.shared.state {
        case .none, .paused, .failed: return true
        case .downloading, .ready: return false
        }
    }

    static func download() {
        UserDefaults.standard.set(true, forKey: isAnsweredKey)
        // Who downloads it wants to use it.
        QwenDownload.shared.start { AIController.shared.provider = .qwen }
    }

    static func useApple() {
        UserDefaults.standard.set(true, forKey: isAnsweredKey)
        AIController.shared.provider = .appleFoundation
    }

    static func notNow() { UserDefaults.standard.set(true, forKey: isAnsweredKey) }

    static func delete() async throws {
        await QwenServer.shared.stop()
        try await QwenDownload.shared.delete()
        let ai = AIController.shared
        if ai.provider == .qwen { ai.provider = AppleFoundationClient.isReady ? .appleFoundation : .ollama }
    }
}

/// What it is, with an example. The same in the chat and in the first launch.
struct QwenPresentation: View {
    var body: some View {
        VStack(alignment: .leading, spacing: TX.Space.s16) {
            Text(TXL.f("ai.qwen.offer.text", "%@ saca más de una reunión que Apple Intelligence. Trabaja en tu Mac, sin internet, y se descarga una sola vez: %@.",
                       QwenModel.name, TXFormat.bytes(QwenModel.bytes)))
                .foregroundStyle(TX.Colors.textSecondary)
            VStack(alignment: .leading, spacing: TX.Space.s4) {
                Text(TXL.t("ai.qwen.example.question", "¿Qué queda pendiente y quién lo hace?"))
                    .font(TX.Typography.uiMedium).foregroundStyle(TX.Colors.textPrimary)
                Text(TXL.t("ai.qwen.example.answer", "Marta pasa las cifras de octubre esta tarde. Con ellas, Lucía termina el informe para dirección mañana a primera hora."))
                    .foregroundStyle(TX.Colors.textPrimary)
            }
            .padding(.leading, TX.Space.s16)
            .overlay(alignment: .leading) { Rectangle().fill(TX.Colors.accentFill).frame(width: 2) }
            .accessibilityElement(children: .combine)
        }
        .font(TX.Typography.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Above the field of a chat, the first time that the user writes in it.
struct QwenOffer: View {
    var body: some View {
        VStack(alignment: .leading, spacing: TX.Space.s16) {
            Text(TXL.t("ai.qwen.offer.title", "Hay una IA mejor para tus grabaciones"))
                .font(TX.Typography.uiSemibold).foregroundStyle(TX.Colors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            QwenPresentation()
            FlowLayout(spacing: TX.Space.s8) {
                Button(TXL.t("model.download", "Descargar"), action: QwenChoice.download).buttonStyle(TXPrimaryButtonStyle(size: .small))
                Button(TXL.t("ai.qwen.notNow", "Ahora no"), action: QwenChoice.notNow).buttonStyle(TXSecondaryButtonStyle(size: .small))
                if AppleFoundationClient.isReady {
                    Button(TXL.t("ai.qwen.useApple", "Usar Apple Intelligence"), action: QwenChoice.useApple)
                        .buttonStyle(TXSecondaryButtonStyle(size: .small))
                }
            }
        }
        .padding(TX.Space.s16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(TX.Colors.bgSurface, in: RoundedRectangle(cornerRadius: TX.Radius.row, style: .continuous))
        .accessibilityElement(children: .contain)
    }
}

/// The offer when it is time for it, and then how the download goes.
struct QwenChatNotice: View {
    /// The user has begun to write, or cannot because there is no AI.
    let isNeeded: Bool
    @ObservedObject private var ai = AIController.shared
    @ObservedObject private var download = QwenDownload.shared
    @AppStorage(QwenChoice.isAnsweredKey) private var isAnswered = false

    var body: some View {
        if isNeeded, !isAnswered, ai.provider != .qwen, QwenChoice.isPossible {
            QwenOffer()
        } else if download.isRunning || (ai.provider == .qwen && download.state != .ready) || isFailed {
            QwenDownloadLine(state: download.state)
        }
    }

    private var isFailed: Bool {
        if case .failed = download.state { return true }
        return false
    }
}

/// «Descargando Qwen 3.5: 1,2 GB de 6,5 GB», with what can be done.
struct QwenDownloadLine: View {
    let state: QwenDownload.State

    var body: some View {
        VStack(alignment: .leading, spacing: TX.Space.s8) {
            switch state {
            case .none:
                Button(TXL.f("ai.qwen.download", "Descargar %@ · %@", QwenModel.name, TXFormat.bytes(QwenModel.bytes)), action: QwenChoice.download)
                    .buttonStyle(TXSecondaryButtonStyle(size: .small))
            case .downloading(let received):
                text(TXL.f("wizard.model.progress", "Descargando %@: %@ de %@", QwenModel.name, TXFormat.bytes(received), TXFormat.bytes(QwenModel.bytes)))
                bar(received)
                Button(TXL.t("ai.qwen.pause", "Pausar")) { QwenDownload.shared.pause() }.buttonStyle(TXSecondaryButtonStyle(size: .small))
            case .paused(let received):
                text(TXL.f("ai.qwen.paused", "%@, en pausa: %@ de %@", QwenModel.name, TXFormat.bytes(received), TXFormat.bytes(QwenModel.bytes)))
                bar(received)
                Button(TXL.t("ai.qwen.resume", "Seguir descargando"), action: QwenChoice.download).buttonStyle(TXSecondaryButtonStyle(size: .small))
            case .failed(let message):
                Text(TXL.f("model.downloadFailed.title", "No se pudo descargar %@", QwenModel.name) + " · " + message)
                    .foregroundStyle(TX.Colors.error).fixedSize(horizontal: false, vertical: true)
                Button(TXL.t("common.retry", "Reintentar"), action: QwenChoice.download).buttonStyle(TXSecondaryButtonStyle(size: .small))
            case .ready:
                EmptyView()
            }
        }
        .font(TX.Typography.secondary.digits)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func text(_ text: String) -> some View {
        Text(text).foregroundStyle(TX.Colors.textSecondary).fixedSize(horizontal: false, vertical: true)
    }

    private func bar(_ received: Int64) -> some View {
        TXProgressLine(kind: .determinate(min(1, Double(received) / Double(QwenModel.bytes))))
    }
}

/// «Generando con Qwen 3.5…», or what it is waiting for.
struct GeneratingText: View {
    @ObservedObject private var ai = AIController.shared
    @ObservedObject private var turns = ModelTurns.shared

    var body: some View {
        Text(turns.explanation ?? TXL.f("ai.generating", "Generando con %@…", ai.providerName))
            .font(TX.Typography.secondary)
            .foregroundStyle(TX.Colors.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Only while there is something to say: the chat has its own sign of work.
struct WaitingReason: View {
    @ObservedObject private var turns = ModelTurns.shared

    var body: some View {
        if let explanation = turns.explanation {
            Text(explanation).font(TX.Typography.secondary).foregroundStyle(TX.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// In Ajustes › IA and in Ajustes › Modelos: to download it, to see how it goes and to delete it.
struct QwenSettingsGroup: View {
    @ObservedObject private var download = QwenDownload.shared
    @State private var isDeleting = false
    @State private var error: String?

    var body: some View {
        if QwenModel.fitsInThisMac {
            SettingsGroup(title: TXL.t("ai.qwen.group", "IA descargable")) {
                SettingsRow(label: QwenModel.name, help: help) { control(download.state) }
            }
            .alert(TXL.f("models.delete.confirm", "¿Eliminar %@?", QwenModel.name), isPresented: $isDeleting) {
                Button(TXL.t("common.cancel", "Cancelar"), role: .cancel) {}
                Button(TXL.t("common.delete", "Eliminar"), role: .destructive, action: delete)
            } message: {
                Text(TXL.t("models.delete.message", "Los archivos del modelo se eliminarán del disco. Podrás volver a descargarlo en cualquier momento."))
            }
        }
    }

    private var help: String {
        if let error { return error }
        if case .failed(let message) = download.state { return message }
        return TXL.f("ai.qwen.help", "Resume, toma apuntes y contesta en tu Mac, sin internet. Ocupa %@ en el disco y unos 8 GB de memoria mientras trabaja.",
                     TXFormat.bytes(QwenModel.bytes))
    }

    @ViewBuilder private func control(_ state: QwenDownload.State) -> some View {
        switch state {
        case .none:
            Button(TXL.f("models.state.download", "Descargar · %@", TXFormat.bytes(QwenModel.bytes)), action: QwenChoice.download)
                .buttonStyle(TXSecondaryButtonStyle(size: .small))
        case .downloading(let received):
            ProgressView(value: min(1, Double(received) / Double(QwenModel.bytes))).frame(width: 80)
            Button(TXL.t("ai.qwen.pause", "Pausar")) { download.pause() }.buttonStyle(TXSecondaryButtonStyle(size: .small))
        case .paused(let received):
            Text(TXFormat.bytes(received)).font(TX.Typography.secondary.digits).foregroundStyle(TX.Colors.textSecondary)
            Button(TXL.t("ai.qwen.resume", "Seguir descargando"), action: QwenChoice.download).buttonStyle(TXSecondaryButtonStyle(size: .small))
            deleteButton
        case .failed:
            Button(TXL.t("common.retry", "Reintentar"), action: QwenChoice.download).buttonStyle(TXSecondaryButtonStyle(size: .small))
            deleteButton
        case .ready:
            Text(TXL.t("models.downloaded", "Descargado")).font(TX.Typography.secondary).foregroundStyle(TX.Colors.textSecondary)
            deleteButton
        }
    }

    private var deleteButton: some View {
        Button(TXL.t("models.delete.menu", "Eliminar…")) { isDeleting = true }.buttonStyle(TXSecondaryButtonStyle(size: .small))
    }

    private func delete() {
        error = nil
        Task {
            do { try await QwenChoice.delete() } catch { self.error = error.localizedDescription }
        }
    }
}
