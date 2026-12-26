import Foundation

// MARK: - Dictation Retention

public enum DictationRetention: String, CaseIterable, Identifiable, Codable {
    case ephemeral
    case hour
    case day
    case week
    case month

    public var id: String { rawValue }

    public var seconds: TimeInterval? {
        switch self {
        case .ephemeral: return nil
        case .hour: return 3600
        case .day: return 86400
        case .week: return 604800
        case .month: return 2592000
        }
    }

    public var title: String {
        switch self {
        case .ephemeral: return TXL.t("dictation.retention.ephemeral", "No guardar")
        case .hour: return TXL.t("dictation.retention.hour", "1 hora")
        case .day: return TXL.t("dictation.retention.day", "1 día")
        case .week: return TXL.t("dictation.retention.week", "7 días")
        case .month: return TXL.t("dictation.retention.month", "30 días")
        }
    }
}

// MARK: - Dictation Entry

public struct DictationEntry: Codable, Identifiable, Equatable {
    public let id: UUID
    public let date: Date
    public let text: String
    public let rawText: String?
    public let appName: String?
    public let language: String

    public init(
        id: UUID = UUID(),
        date: Date = Date(),
        text: String,
        rawText: String? = nil,
        appName: String? = nil,
        language: String
    ) {
        self.id = id
        self.date = date
        self.text = text
        self.rawText = rawText
        self.appName = appName
        self.language = language
    }

    public var previewTitle: String {
        let singleLine = text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        if singleLine.count > 40 {
            return String(singleLine.prefix(40)) + "…"
        }
        return singleLine.isEmpty ? "…" : singleLine
    }
}

// MARK: - Dictation History Store

@MainActor
public final class DictationHistoryStore: ObservableObject {

    public static let shared = DictationHistoryStore(
        fileURL: TranscriptionStorage.storageDirectory.appendingPathComponent("dictation-history.json")
    )

    public private(set) var fileURL: URL
    private let now: () -> Date

    @Published public private(set) var entries: [DictationEntry] = []

    private var purgeTask: Task<Void, Never>?
    private var defaultsObserver: NSObjectProtocol?

    public var retention: DictationRetention {
        DictationPreferences.retention
    }

    public init(fileURL: URL, now: @escaping () -> Date = Date.init) {
        self.fileURL = fileURL
        self.now = now
        loadFromDisk()
    }

    deinit {
        purgeTask?.cancel()
        if let defaultsObserver {
            NotificationCenter.default.removeObserver(defaultsObserver)
        }
    }

    public func add(_ entry: DictationEntry) {
        guard retention != .ephemeral else { return }

        entries.insert(entry, at: 0)
        if entries.count > 1000 {
            entries = Array(entries.prefix(1000))
        }
        saveToDisk()
    }

    public func remove(id: UUID) {
        entries.removeAll { $0.id == id }
        saveToDisk()
    }

    public func clear() {
        entries = []
        try? FileManager.default.removeItem(at: fileURL)
    }

    public func purge() {
        if retention == .ephemeral {
            clear()
        } else if let sec = retention.seconds {
            let cutoff = now().addingTimeInterval(-sec)
            let before = entries.count
            entries.removeAll { $0.date < cutoff }
            let removed = before - entries.count
            if removed > 0 {
                AppLogger.shared.log("Permanently deleted \(removed) expired dictation(s)", level: .info, category: .dictation)
                saveToDisk()
            }
        }
    }

    public func startPurgeTimer() {
        purge()

        if defaultsObserver == nil {
            defaultsObserver = NotificationCenter.default.addObserver(
                forName: UserDefaults.didChangeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.purge()
                }
            }
        }

        purgeTask?.cancel()
        purgeTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 900_000_000_000)
                guard !Task.isCancelled, let self else { break }
                self.purge()
            }
        }
    }

    private func loadFromDisk() {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        do {
            let data = try Data(contentsOf: fileURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            entries = try decoder.decode([DictationEntry].self, from: data)
        } catch {
            AppLogger.shared.log("Failed to load dictation history: \(error.localizedDescription)", level: .error, category: .dictation)
        }
    }

    private func saveToDisk() {
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted]
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(entries)
            let parentDir = fileURL.deletingLastPathComponent()
            if !FileManager.default.fileExists(atPath: parentDir.path) {
                try FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)
            }
            try data.write(to: fileURL, options: .atomic)
        } catch {
            AppLogger.shared.log("Failed to save dictation history: \(error.localizedDescription)", level: .error, category: .dictation)
        }
    }
}
