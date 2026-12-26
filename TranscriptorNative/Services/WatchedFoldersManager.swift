import Foundation

/// Watches folders for new audio/video files and enqueues them for transcription.
final class WatchedFoldersManager: ObservableObject {
    static let shared = WatchedFoldersManager()
    @Published private(set) var folders: [URL] = []
    @Published private(set) var autoExport = false

    private let foldersKey = "watchedFolders"
    private let autoExportKey = "watchedFolderAutoExport"
    private var sourceMap: [URL: DispatchSourceFileSystemObject] = [:]
    private var knownFiles: Set<String> = []
    private var tracker = FileStabilityTracker(requiredStableInterval: 2.0)
    private var stabilityTimer: DispatchSourceTimer?
    private let queue = DispatchQueue(label: "tx.watchedfolders")

    private init() {
        if let raw = UserDefaults.standard.stringArray(forKey: foldersKey) {
            folders = raw.map { URL(fileURLWithPath: $0) }
        }
        autoExport = UserDefaults.standard.bool(forKey: autoExportKey)
        folders.forEach(startWatching)
    }

    func add(_ url: URL) {
        guard !folders.contains(url) else { return }
        folders.append(url)
        persist()
        startWatching(url)
    }

    func remove(_ url: URL) {
        folders.removeAll { $0 == url }
        persist()
        queue.async { [weak self] in
            guard let self else { return }
            self.sourceMap[url]?.cancel()
            self.sourceMap[url] = nil
        }
    }

    func setAutoExport(_ on: Bool) {
        autoExport = on
        UserDefaults.standard.set(on, forKey: autoExportKey)
    }

    private func persist() {
        UserDefaults.standard.set(folders.map(\.path), forKey: foldersKey)
    }

    private func startWatching(_ dir: URL) {
        queue.async { [weak self] in
            guard let self else { return }
            guard self.sourceMap[dir] == nil else { return }
            let fd = open(dir.path, O_EVTONLY)
            guard fd >= 0 else { return }
            let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: self.queue)
            src.setEventHandler { [weak self] in self?.scan(dir) }
            src.setCancelHandler { close(fd) }
            src.resume()
            self.sourceMap[dir] = src
            self.seed(dir)
        }
    }

    /// Registers files already present in the folder so only NEW arrivals are enqueued.
    private func seed(_ dir: URL) {
        let contents = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        for file in contents where !FileStabilityTracker.isIgnoredName(file.lastPathComponent) && FileInputService.isSupported(file) {
            knownFiles.insert(file.path)
        }
    }

    private func scan(_ dir: URL) {
        let contents = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        for file in contents where !FileStabilityTracker.isIgnoredName(file.lastPathComponent) && FileInputService.isSupported(file) {
            let path = file.path
            if !knownFiles.contains(path) && !tracker.isPending(path) {
                let attrs = (try? FileManager.default.attributesOfItem(atPath: path)) ?? [:]
                let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
                let modDate = (attrs[.modificationDate] as? Date) ?? Date()
                _ = tracker.observe(path: path, size: size, modified: modDate, now: Date())
            }
        }
        ensureStabilityTimerRunning()
    }

    private func ensureStabilityTimerRunning() {
        guard stabilityTimer == nil, !tracker.pendingPaths.isEmpty else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 1.0, repeating: 1.0)
        timer.setEventHandler { [weak self] in
            self?.checkStability()
        }
        timer.resume()
        stabilityTimer = timer
    }

    private func checkStability() {
        for path in tracker.pendingPaths {
            guard FileManager.default.fileExists(atPath: path) else {
                tracker.forget(path)
                continue
            }

            let attrs = (try? FileManager.default.attributesOfItem(atPath: path)) ?? [:]
            let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
            let modDate = (attrs[.modificationDate] as? Date) ?? Date()
            let ready = tracker.observe(path: path, size: size, modified: modDate, now: Date())

            if ready {
                let url = URL(fileURLWithPath: path)
                if let handle = try? FileHandle(forReadingFrom: url) {
                    try? handle.close()
                    knownFiles.insert(path)
                    DispatchQueue.main.async {
                        JobManager.shared.enqueue(
                            fileURL: url,
                            fileName: url.lastPathComponent,
                            settings: TranscriptionSettings.default
                        )
                    }
                } else {
                    _ = tracker.observe(path: path, size: size, modified: modDate, now: Date())
                }
            }
        }

        if tracker.pendingPaths.isEmpty {
            stabilityTimer?.cancel()
            stabilityTimer = nil
        }
    }
}
