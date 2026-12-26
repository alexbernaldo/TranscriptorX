import Foundation

/// Installs FFmpeg with Homebrew.
@MainActor
final class DependencyManager: ObservableObject {
    @Published private(set) var isInstalling = false
    @Published private(set) var failure: String?

    func installFFmpeg() async {
        isInstalling = true
        failure = nil
        defer { isInstalling = false }
        guard let brew = ProcessRunner.find("brew") else {
            failure = TXL.t("tools.install.needsBrew", "Primero hace falta Homebrew.")
            return
        }
        do {
            let output = try await ProcessRunner.run(brew, ["install", "ffmpeg"])
            guard output.status != 0 else { return }
            AppLogger.shared.log("Could not install FFmpeg: \(output.standardError)", level: .error, category: .app)
        } catch {
            AppLogger.shared.logError(error, context: "Could not install FFmpeg", category: .app)
        }
        failure = TXL.t("tools.install.failed", "No se pudo instalar FFmpeg. Prueba con la orden en Terminal.")
    }
}
