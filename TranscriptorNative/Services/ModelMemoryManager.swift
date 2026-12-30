import Foundation
import AppKit

/// Política de retención de modelos en memoria tras terminar su uso o pasar a reposo.
enum ModelRetention: String, CaseIterable, Identifiable {
    case immediately = "immediately"
    case fiveMinutes = "fiveMinutes"
    case tenMinutes = "tenMinutes"
    case thirtyMinutes = "thirtyMinutes"
    case never = "never"

    var id: String { rawValue }

    var idleSeconds: TimeInterval? {
        switch self {
        case .immediately:
            return 0
        case .fiveMinutes:
            return 300
        case .tenMinutes:
            return 600
        case .thirtyMinutes:
            return 1800
        case .never:
            return nil
        }
    }

    var title: String {
        switch self {
        case .immediately:
            return TXL.t("models.retention.immediately", "No mantener")
        case .fiveMinutes:
            return TXL.t("models.retention.fiveMinutes", "5 min")
        case .tenMinutes:
            return TXL.t("models.retention.tenMinutes", "10 min")
        case .thirtyMinutes:
            return TXL.t("models.retention.thirtyMinutes", "30 min")
        case .never:
            return TXL.t("models.retention.never", "Siempre")
        }
    }
}

/// Gestor de memoria elástico para modelos locales en el proceso de la app (Parakeet, Nemotron, Cohere y Whisper).
///
/// Reglas de la especificación:
/// - Descarga configurable tras inactividad (inmediatamente, 5 min, 10 min, 30 min, nunca).
/// - 60 s en segundo plano (salvo si el modelo está en uso activo o la retención es .never).
/// - Notificaciones `NSApplication.willResignActiveNotification` y `didBecomeActiveNotification`.
/// - Permite liberar la memoria inmediatamente a petición del usuario («Liberar ahora»).
@MainActor
final class ModelMemoryManager: ObservableObject {
    static let shared = ModelMemoryManager()
    static let retentionKey = "models.retention"

    @Published private(set) var activeModelId: String?
    @Published private(set) var lastActivity: Date?
    /// Stays loaded after the idle and background timers; only «Liberar ahora» unloads it.
    @Published private(set) var pinnedModelId: String?
    /// Asked to free the memory while a model works: it is freed when the work ends.
    @Published private(set) var freesAfterUse = false
    /// Called when another model stops being used, in case it took the place of the pinned one.
    var onOtherModelReleased: (() -> Void)?

    @Published var retention: ModelRetention {
        didSet {
            defaults.set(retention.rawValue, forKey: Self.retentionKey)
            applyRetentionChange()
        }
    }

    private var activeUseCounts: [String: Int] = [:]

    func isAnyInUse(except id: String) -> Bool {
        activeUseCounts.contains { $0.key != id && $0.value > 0 }
    }

    var isAnyModelInUse: Bool {
        activeUseCounts.values.contains { $0 > 0 }
    }

    private var idleTimer: Task<Void, Never>?
    private var backgroundTimer: Task<Void, Never>?

    private let backgroundTimeout: TimeInterval = 60 // 60 segundos

    private let defaults: UserDefaults
    private let sleeper: (TimeInterval) async -> Void

    private var unregisterHooks: [() -> Void] = []
    private var unloadHandlers: [(owner: String?, unload: (_ keeping: String?) async -> Void)] = []
    /// Several answers in a row are about the same text: closing the AI between them would read it again.
    private static let shortestRetentionOfTheAI: TimeInterval = 10

    init(
        defaults: UserDefaults = .standard,
        sleeper: @escaping (TimeInterval) async -> Void = { try? await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) }
    ) {
        self.defaults = defaults
        self.sleeper = sleeper
        self.retention = defaults.string(forKey: Self.retentionKey).flatMap(ModelRetention.init(rawValue:)) ?? .fiveMinutes

        let center = NotificationCenter.default
        let resignObserver = center.addObserver(
            forName: NSApplication.willResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.handleWillResignActive()
        }

        let activeObserver = center.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.handleDidBecomeActive()
        }

        unregisterHooks = [
            { center.removeObserver(resignObserver) },
            { center.removeObserver(activeObserver) }
        ]
    }

    deinit {
        unregisterHooks.forEach { $0() }
    }

    /// The handler frees its models except the one it is told to keep.
    func registerUnloadHandler(of owner: String? = nil, _ handler: @escaping (_ keeping: String?) async -> Void) {
        unloadHandlers.append((owner, handler))
    }

    /// Frees the models of the others. The pinned one stays, except Whisper, which is too big.
    func makeRoom(for id: String) async {
        let pinned = pinnedModelId.flatMap { ModelCatalog.descriptor(id: $0)?.engine == .whisper ? nil : $0 }
        for handler in unloadHandlers where handler.owner != id { await handler.unload(pinned) }
    }

    func setPinned(_ modelId: String?) {
        guard modelId != pinnedModelId else { return }
        pinnedModelId = modelId
        // The model that was pinned goes back to the normal timers.
        if activeModelId != nil { resetIdleTimer() }
    }

    func beginUse(_ id: String) {
        activeUseCounts[id, default: 0] += 1
        notifyModelInUse(id)
        idleTimer?.cancel()
        idleTimer = nil
        backgroundTimer?.cancel()
        backgroundTimer = nil
    }

    func endUse(_ id: String) async {
        let count = max(0, (activeUseCounts[id] ?? 0) - 1)
        if count == 0 {
            activeUseCounts.removeValue(forKey: id)
        } else {
            activeUseCounts[id] = count
        }

        lastActivity = Date()

        if !isAnyModelInUse {
            if freesAfterUse {
                await unloadAll()
            } else if retention == .immediately, id != QwenModel.id {
                await unloadIdle()
            } else if retention == .never {
                idleTimer?.cancel()
                idleTimer = nil
            } else {
                resetIdleTimer()
            }
            if let pinnedModelId, pinnedModelId != id { onOtherModelReleased?() }
        }
    }

    func notifyModelInUse(_ id: String) {
        activeModelId = id
        lastActivity = Date()
        backgroundTimer?.cancel()
        backgroundTimer = nil
        if !isAnyModelInUse {
            resetIdleTimer()
        }
    }

    func resetIdleTimer() {
        idleTimer?.cancel()
        idleTimer = nil
        guard !isAnyModelInUse, retention != .never, var seconds = retention.idleSeconds else {
            return
        }
        if activeModelId == QwenModel.id { seconds = max(seconds, Self.shortestRetentionOfTheAI) }
        idleTimer = Task { [weak self, seconds] in
            guard let self else { return }
            await self.sleeper(seconds)
            if !Task.isCancelled {
                await self.unloadIdle()
            }
        }
    }

    func handleWillResignActive() {
        backgroundTimer?.cancel()
        backgroundTimer = nil
        guard activeModelId != nil else { return }
        guard !isAnyModelInUse && retention != .never else { return }
        backgroundTimer = Task { [weak self] in
            guard let self else { return }
            await self.sleeper(self.backgroundTimeout)
            if !Task.isCancelled {
                await self.unloadIdle()
            }
        }
    }

    func handleDidBecomeActive() {
        backgroundTimer?.cancel()
        backgroundTimer = nil
        if activeModelId != nil && !isAnyModelInUse {
            resetIdleTimer()
        }
    }

    private func applyRetentionChange() {
        guard activeModelId != nil && !isAnyModelInUse else { return }
        if retention == .immediately {
            Task { [weak self] in
                await self?.unloadIdle()
            }
        } else if retention == .never {
            idleTimer?.cancel()
            idleTimer = nil
        } else {
            resetIdleTimer()
        }
    }

    /// Frees everything except the pinned model.
    func unloadIdle() async {
        await unload(keeping: pinnedModelId)
    }

    /// «Liberar ahora»: it never interrupts the work in progress.
    func free() async {
        if isAnyModelInUse {
            freesAfterUse = true
        } else {
            await unloadAll()
        }
    }

    /// Frees everything.
    func unloadAll() async {
        freesAfterUse = false
        await unload(keeping: nil)
        activeUseCounts.removeAll()
    }

    private func unload(keeping modelId: String?) async {
        idleTimer?.cancel()
        idleTimer = nil
        backgroundTimer?.cancel()
        backgroundTimer = nil

        for handler in unloadHandlers {
            await handler.unload(modelId)
        }

        activeModelId = modelId
        if modelId == nil { lastActivity = nil }
    }
}
