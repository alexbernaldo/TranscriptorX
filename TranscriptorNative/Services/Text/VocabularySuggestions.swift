import Foundation

/// Offers to save in the vocabulary what the user has just fixed or named. It never saves anything by itself.
@MainActor
enum VocabularySuggestions {
    nonisolated static let key = "vocabulary.suggests"
    nonisolated static let offeredKey = "vocabulary.offered"
    /// Who does not want a word twice does not want it.
    static let maximumOffers = 2

    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    // MARK: - What is offered

    /// A text that the user has edited.
    static func terms(from written: String, to corrected: String, language: String?) -> [String] {
        guard isOn else { return [] }
        return pending(CorrectionFinder.terms(from: written, to: corrected) { CorrectionFinder.isWord($0, language: language) })
    }

    /// The name of a speaker, but not «Profesor» or «Hablante 2».
    static func terms(named name: String) -> [String] {
        guard isOn, ContextTerms.isPerson(name) else { return [] }
        return pending([name])
    }

    /// Without the ones that are already saved and the ones that the user has let pass.
    private static func pending(_ terms: [String]) -> [String] {
        let known = Set(Vocabulary.words.map { $0.lowercased() })
        let offered = UserDefaults.standard.dictionary(forKey: offeredKey) as? [String: Int] ?? [:]
        return Array(terms.filter { !known.contains($0.lowercased()) && offered[$0.lowercased(), default: 0] < maximumOffers }.prefix(2))
    }

    // MARK: - Offer

    static func question(_ terms: [String]) -> String {
        let quoted = terms.map { TXL.isSpanish ? "«\($0)»" : "“\($0)”" }.joined(separator: ", ")
        return TXL.f("vocabulary.offer", "¿Guardar %@ en el vocabulario?", quoted)
    }

    /// In the window, after an edit. `delay` leaves time to another message.
    static func offer(_ terms: [String], after delay: TimeInterval = 0) {
        guard !terms.isEmpty else { return }
        Task {
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            noteOffer(of: terms)
            WorkspaceState.shared.showToast(ToastItem(
                icon: .info, text: question(terms), actionTitle: TXL.t("vocabulary.save", "Guardar"),
                // The message that asks is still closing.
                action: { DispatchQueue.main.async { save(terms) } }, duration: 10))
        }
    }

    static func noteOffer(of terms: [String]) {
        var offered = UserDefaults.standard.dictionary(forKey: offeredKey) as? [String: Int] ?? [:]
        for term in terms { offered[term.lowercased(), default: 0] += 1 }
        UserDefaults.standard.set(offered, forKey: offeredKey)
    }

    static func save(_ terms: [String]) {
        let before = Vocabulary.words
        let known = Set(before.map { $0.lowercased() })
        Vocabulary.words = before + terms.filter { !known.contains($0.lowercased()) }
        WorkspaceState.shared.showToast(ToastItem(
            icon: .success, text: TXL.t("vocabulary.saved", "Guardado en Ajustes › Texto › Vocabulario"),
            actionTitle: TXL.t("common.undo", "Deshacer"), action: { Vocabulary.words = before }))
    }
}
