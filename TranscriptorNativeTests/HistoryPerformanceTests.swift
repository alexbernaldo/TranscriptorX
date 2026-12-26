import SwiftUI
import XCTest
@testable import TranscriptorNative

/// Measures the history and the editor: `TX_PERF=<report>`, and `TX_AUDIO=<3 h file>` for the editor.
final class HistoryPerformanceTests: XCTestCase {
    static func document(minutes: Int, index: Int = 0) -> Transcription {
        let vocabulary = ["reunión", "informe", "lunes", "entrega", "equipo", "proyecto", "cliente", "semana", "presupuesto", "decisión"]
        let segments = (0..<minutes * 15).map { number in
            let start = Double(number) * 4
            let words = (0..<12).map { position in
                TranscriptionSegment.WordTimestamp(
                    start: start + Double(position) * 0.3, end: start + Double(position) * 0.3 + 0.28,
                    text: vocabulary[(number * 7 + position * 3 + index) % vocabulary.count],
                    confidence: position % 9 == 0 ? 0.6 : nil)
            }
            return TranscriptionSegment(
                startTime: start, endTime: start + 3.8, text: words.map(\.text).joined(separator: " "),
                speaker: number / 5 % 4, words: words)
        }
        return Transcription(
            title: "Reunión \(index)", text: segments.map(\.text).joined(separator: " "), duration: Double(minutes) * 60,
            createdAt: Date(timeIntervalSinceNow: -Double(index) * 3600), segments: segments)
    }

    private func report(_ line: String) throws {
        guard let path = ProcessInfo.processInfo.environment["TX_PERF"] else { throw XCTSkip("needs TX_PERF") }
        let old = (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
        try (old + line + "\n").write(toFile: path, atomically: true, encoding: .utf8)
    }

    private func milliseconds(_ work: () throws -> Void) rethrows -> Double {
        let start = DispatchTime.now().uptimeNanoseconds
        try work()
        return Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
    }

    func testHistoryOf200Documents() throws {
        try report("== history")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var database: TranscriptionDatabase? = TranscriptionDatabase(storageDirectory: folder)
        var documents = (0..<200).map { Self.document(minutes: 75, index: $0) }
        let size = try JSONEncoder().encode(documents[0]).count
        let saving = milliseconds { documents.forEach { database?.upsert($0) } }
        try report("one document: \(size) bytes compact; saving a new one: \(saving / 200) ms")
        documents[0].isFavorite = true
        try report("saving a favorite: \(milliseconds { database?.upsert(documents[0]) }) ms")
        documents[0].text += " final"
        try report("saving an edit: \(milliseconds { database?.upsert(documents[0]) }) ms")
        database = nil
        database = TranscriptionDatabase(storageDirectory: folder)
        var count = 0
        try report("list: \(milliseconds { count = Self.list(database!).count }) ms, \(count) rows")
        try report("search: \(milliseconds { count = Self.search(database!, "presupuesto") }) ms, \(count) found")
        try report("open one: \(milliseconds { _ = database?.find(id: documents[100].id) }) ms")
    }

    private static func list(_ database: TranscriptionDatabase) -> [HistoryItem] {
        database.items()
    }

    private static func search(_ database: TranscriptionDatabase, _ query: String) -> Int {
        database.search(matching: query).map { LibraryStore.excerpt(text: $0.text, title: $0.item.title, query: query) }.count
    }

    /// Updates a copy of a real history: `TX_HISTORY=<transcriptions.sqlite>`.
    func testUpdatesACopyOfAHistory() throws {
        guard let path = ProcessInfo.processInfo.environment["TX_HISTORY"] else { throw XCTSkip("needs TX_HISTORY") }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.copyItem(at: URL(fileURLWithPath: path), to: folder.appendingPathComponent("transcriptions.sqlite"))
        var database: TranscriptionDatabase!
        let opening = milliseconds { database = TranscriptionDatabase(storageDirectory: folder) }
        let completing = milliseconds { XCTAssertTrue(database.completeOldRows()) }
        let items = database.items()
        let documents = items.compactMap { database.find(id: $0.id) }
        XCTAssertEqual(documents.count, items.count)
        for (item, document) in zip(items, documents) {
            XCTAssertEqual(item.speakerCount, HistoryItem(document).speakerCount)
            XCTAssertEqual(item.hasFavorites, HistoryItem(document).hasFavorites)
            XCTAssertEqual(item.title, document.title)
            // Written again, it is the same document.
            XCTAssertTrue(database.upsert(document))
            XCTAssertEqual(database.find(id: document.id), document)
        }
        try report("== copy of a history: \(items.count) documents, opened in \(opening) ms, completed in \(completing) ms")
    }

    /// Processor use of the document while it plays and while it is scrolled.
    @MainActor
    func testEditorOfThreeHours() async throws {
        guard let audio = ProcessInfo.processInfo.environment["TX_AUDIO"] else { throw XCTSkip("needs TX_AUDIO") }
        try report("== editor")
        var document = Self.document(minutes: 180)
        document.sourceURL = URL(fileURLWithPath: audio)
        defer { ["position", "segment"].forEach { UserDefaults.standard.removeObject(forKey: "restore.\($0).\(document.id.uuidString)") } }
        let editor = DocumentEditor(document: document)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 800), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: DocumentContent(editor: editor).environmentObject(WorkspaceState.shared))
        window.setFrameOrigin(NSPoint(x: 40, y: 40))
        window.orderFrontRegardless()
        defer { window.close(); PlaybackController.shared.unload() }
        try await Task.sleep(for: .seconds(2))
        let playback = PlaybackController.shared
        XCTAssertTrue(playback.hasMedia)
        try report("still: \(try await processorUse(seconds: 4)) % of a core")
        playback.seek(to: 3600)
        playback.play()
        try await Task.sleep(for: .seconds(1))
        let started = playback.currentTime
        try report("playing: \(try await processorUse(seconds: 12)) % of a core")
        XCTAssertGreaterThan(playback.currentTime, started + 8)
        playback.pause()
        try await Task.sleep(for: .seconds(1))
        if let picture = ProcessInfo.processInfo.environment["TX_PICTURE"] {
            editor.select(editor.visible[(editor.playing.id.flatMap(editor.index) ?? 0) + 1].id)
            editor.openFind(replace: false)
            editor.find?.query = "cliente"
            try await Task.sleep(for: .seconds(1))
            try Self.draw(window, to: URL(fileURLWithPath: picture))
            editor.closeFind()
        }

        guard let scroll = Self.scrollView(in: window.contentView) else { return XCTFail("no scroll view") }
        var frames: [Double] = []
        for step in 0..<300 {
            frames.append(milliseconds {
                scroll.contentView.scroll(to: NSPoint(x: 0, y: 2000 + Double(step) * 60))
                scroll.reflectScrolledClipView(scroll.contentView)
                window.contentView?.layoutSubtreeIfNeeded()
                window.displayIfNeeded()
            })
            try await Task.sleep(for: .milliseconds(8))
        }
        frames.sort()
        try report("scrolling: median \(frames[150]) ms, 99 % \(frames[297]) ms, worst \(frames[299]) ms per frame")

        // The same document in one paragraph: a turn for each speaker is easier.
        UserDefaults.standard.setVolatileDomain([DocumentFormat.timesKey: false], forName: UserDefaults.argumentDomain)
        defer { UserDefaults.standard.removeVolatileDomain(forName: UserDefaults.argumentDomain) }
        var plain = document
        plain.segments = plain.segments?.map { var segment = $0; segment.speaker = nil; return segment }
        let whole = DocumentEditor(document: plain)
        let opening = milliseconds {
            window.contentView = NSHostingView(rootView: DocumentContent(editor: whole).environmentObject(WorkspaceState.shared))
            window.contentView?.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
        }
        try await Task.sleep(for: .seconds(1))
        playback.seek(to: 3600)
        playback.play()
        try await Task.sleep(for: .seconds(2))
        try report("one paragraph: opened in \(opening) ms; playing \(try await processorUse(seconds: 8)) % of a core")
        playback.pause()
    }

    private func processorUse(seconds: Double) async throws -> Double {
        func used() -> Double {
            var usage = rusage()
            getrusage(RUSAGE_SELF, &usage)
            return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6
        }
        let before = used()
        try await Task.sleep(for: .seconds(seconds))
        return ((used() - before) / seconds * 1000).rounded() / 10
    }

    @MainActor
    private static func draw(_ window: NSWindow, to url: URL) throws {
        let view = try XCTUnwrap(window.contentView)
        let size = view.bounds.size
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height), bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let context = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: bitmap)).cgContext
        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: 1, y: -1)
        view.layer?.render(in: context)
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: url)
    }

    @MainActor
    private static func scrollView(in view: NSView?) -> NSScrollView? {
        guard let view else { return nil }
        if let scroll = view as? NSScrollView { return scroll }
        return view.subviews.lazy.compactMap { scrollView(in: $0) }.first
    }
}
