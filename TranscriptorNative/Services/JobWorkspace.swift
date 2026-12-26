import Foundation

/// Folder for the temporary files of one transcription. Whoever creates it removes it, however the work ends.
struct JobWorkspace {
    private static let prefix = "transcriptor_"
    /// What this version and the earlier ones leave behind when the app closes in the middle of something.
    private static let leftoverPrefixes = [prefix, "AudioEngine-", "demucs-", "url_audio_", "intent_"]
    private static let leftoverAge: TimeInterval = 24 * 3600

    let folder: URL

    init(in directory: URL = FileManager.default.temporaryDirectory) throws {
        folder = directory.appendingPathComponent(Self.prefix + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    func file(_ name: String) -> URL { folder.appendingPathComponent(name) }

    func remove() {
        try? FileManager.default.removeItem(at: folder)
    }

    /// Removes what was left more than a day ago.
    static func removeLeftovers(in directory: URL = FileManager.default.temporaryDirectory, now: Date = Date()) {
        let manager = FileManager.default
        var removed = 0
        let files = (try? manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for file in files where leftoverPrefixes.contains(where: { file.lastPathComponent.hasPrefix($0) }) {
            let date = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            guard let date, now.timeIntervalSince(date) > leftoverAge else { continue }
            do {
                try manager.removeItem(at: file)
                removed += 1
            } catch {
                AppLogger.shared.logError(error, context: "Could not remove \(file.lastPathComponent)", category: .app)
            }
        }
        if removed > 0 { AppLogger.shared.log("Removed \(removed) temporary file(s) of earlier sessions", category: .app) }
    }
}
