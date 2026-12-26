import Foundation
import Translation

/// Local translation via the system Translation framework (macOS 15+).
/// Falls back to a local LLM; never calls a cloud translation API.
@MainActor
final class TranslationService: ObservableObject {
    static let shared = TranslationService()
    @Published var isTranslating = false
    @Published var lastError: String?

    nonisolated static var isSystemTranslationAvailable: Bool {
        if #available(macOS 15.0, *) { return true }
        return false
    }

    /// Configuration for `.translationTask` (macOS 15+); callers below that use the LLM path.
    @available(macOS 15.0, *)
    static func systemConfiguration(for language: String) -> TranslationSession.Configuration? {
        TranslationSession.Configuration(target: Locale.Language(identifier: language))
    }
}
