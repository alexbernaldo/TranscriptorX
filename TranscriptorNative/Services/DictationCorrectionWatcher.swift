import ApplicationServices
import Carbon

/// The text of a field where a dictation was pasted.
struct PastedText: Equatable {
    /// The whole field, when the text had just arrived.
    let field: String

    /// Longer fields are documents: comparing them would take too long.
    static let maximumLength = 20_000

    /// Nil when the field does not have the text, or is too long.
    init?(field: String, pasted: String) {
        let pasted = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !pasted.isEmpty, field.count <= Self.maximumLength, field.contains(pasted) else { return nil }
        self.field = field
    }

    enum Change: Equatable {
        /// The message was sent, or the field is another one.
        case gone
        case same
        case edited(String)
    }

    func change(to now: String?) -> Change {
        guard let now, now.count * 2 > field.count, now.count <= Self.maximumLength else { return .gone }
        return now == field ? .same : .edited(now)
    }
}

/// After a dictation, looks for a minute at the field where it was pasted, in case the user fixes a word, and offers to
/// save it. It only reads that field, keeps nothing of it, and never looks at one for passwords.
@MainActor
final class DictationCorrectionWatcher {
    static let shared = DictationCorrectionWatcher()

    private static let interval: Duration = .milliseconds(1_500)
    private static let looks = 40

    private var task: Task<Void, Never>?

    func stop() {
        task?.cancel()
        task = nil
    }

    func watch(_ text: String, language: String?) {
        stop()
        guard VocabularySuggestions.isOn, AXIsProcessTrusted() else { return }
        task = Task {
            // The other app needs a moment to show what was pasted.
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled, let field = await Self.focusedField(),
                  let pasted = PastedText(field: field.text, pasted: text) else { return }
            var last: [String] = []
            for _ in 0..<Self.looks {
                try? await Task.sleep(for: Self.interval)
                guard !Task.isCancelled else { return }
                switch pasted.change(to: await field.element.text()) {
                case .same:
                    last = []
                case .gone:
                    return Self.offer(last)
                case .edited(let now):
                    let terms = VocabularySuggestions.terms(from: pasted.field, to: now, language: language)
                    // The same twice: the user is not in the middle of the word.
                    if !terms.isEmpty, terms == last { return Self.offer(terms) }
                    last = terms
                }
            }
        }
    }

    private static func offer(_ terms: [String]) {
        guard !terms.isEmpty else { return }
        DictationManager.shared.offer(terms)
    }

    // MARK: - Accessibility

    /// Talking to another app can take time, so it is done outside the main thread.
    private struct Element: @unchecked Sendable {
        let element: AXUIElement

        func text() async -> String? {
            await Task.detached {
                guard !IsSecureEventInputEnabled() else { return nil }
                return attribute(kAXValueAttribute) as? String
            }.value
        }

        func attribute(_ name: String) -> CFTypeRef? {
            var value: CFTypeRef?
            return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
        }
    }

    private static func focusedField() async -> (element: Element, text: String)? {
        let focused: Element? = await Task.detached {
            let system = Element(element: AXUIElementCreateSystemWide())
            AXUIElementSetMessagingTimeout(system.element, 0.5)
            guard !IsSecureEventInputEnabled(), let value = system.attribute(kAXFocusedUIElementAttribute),
                  CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
            let element = Element(element: unsafeDowncast(value, to: AXUIElement.self))
            AXUIElementSetMessagingTimeout(element.element, 0.5)
            guard let role = element.attribute(kAXRoleAttribute) as? String,
                  [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole].contains(role),
                  element.attribute(kAXSubroleAttribute) as? String != kAXSecureTextFieldSubrole else { return nil }
            var process: pid_t = 0
            AXUIElementGetPid(element.element, &process)
            // The editor of the app has its own way to offer them.
            return process == ProcessInfo.processInfo.processIdentifier ? nil : element
        }.value
        guard let focused, let text = await focused.text() else { return nil }
        return (focused, text)
    }
}
