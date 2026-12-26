import XCTest
@testable import TranscriptorNative

final class FileStabilityTrackerTests: XCTestCase {

    func testReadyOnlyAfterTwoStableSeconds() {
        var tracker = FileStabilityTracker(requiredStableInterval: 2.0)
        let path = "/tmp/test_stable_audio.m4a"
        let modDate = Date(timeIntervalSince1970: 1_700_000_000)
        let t0 = Date(timeIntervalSince1970: 1_700_000_100)
        let t1 = t0.addingTimeInterval(1.0)
        let t2 = t0.addingTimeInterval(2.0)
        let size: Int64 = 1_048_576

        // t = 0: primera observación, no listo
        XCTAssertFalse(tracker.observe(path: path, size: size, modified: modDate, now: t0))
        XCTAssertTrue(tracker.pendingPaths.contains(path))

        // t = 1s: 1 segundo estable (< 2.0s), no listo
        XCTAssertFalse(tracker.observe(path: path, size: size, modified: modDate, now: t1))
        XCTAssertTrue(tracker.pendingPaths.contains(path))

        // t = 2s: 2 segundos estables (>= 2.0s), listo
        XCTAssertTrue(tracker.observe(path: path, size: size, modified: modDate, now: t2))
        XCTAssertFalse(tracker.pendingPaths.contains(path))
    }

    func testGrowingFileResetsTimer() {
        var tracker = FileStabilityTracker(requiredStableInterval: 2.0)
        let path = "/tmp/downloading_file.mp4"
        let mod0 = Date(timeIntervalSince1970: 1_700_000_000)
        let t0 = Date(timeIntervalSince1970: 1_700_000_100)

        // t = 0s: 500 KB
        XCTAssertFalse(tracker.observe(path: path, size: 500_000, modified: mod0, now: t0))

        // t = 1s: tamaño crece a 1 MB -> se reinicia contador
        let mod1 = Date(timeIntervalSince1970: 1_700_000_001)
        let t1 = t0.addingTimeInterval(1.0)
        XCTAssertFalse(tracker.observe(path: path, size: 1_000_000, modified: mod1, now: t1))

        // t = 2s (1s después del cambio de tamaño) -> todavía no listo
        let t2 = t0.addingTimeInterval(2.0)
        XCTAssertFalse(tracker.observe(path: path, size: 1_000_000, modified: mod1, now: t2))

        // t = 3s (2s después del cambio con tamaño idéntico) -> listo
        let t3 = t0.addingTimeInterval(3.0)
        XCTAssertTrue(tracker.observe(path: path, size: 1_000_000, modified: mod1, now: t3))
        XCTAssertFalse(tracker.pendingPaths.contains(path))
    }

    func testZeroByteFileNeverReady() {
        var tracker = FileStabilityTracker(requiredStableInterval: 2.0)
        let path = "/tmp/empty.mp3"
        let mod = Date(timeIntervalSince1970: 1_700_000_000)
        let t0 = Date(timeIntervalSince1970: 1_700_000_100)

        // t = 0s: 0 bytes -> no listo
        XCTAssertFalse(tracker.observe(path: path, size: 0, modified: mod, now: t0))
        XCTAssertTrue(tracker.pendingPaths.contains(path))

        // t = 1s: sigue en 0 bytes -> no listo
        let t1 = t0.addingTimeInterval(1.0)
        XCTAssertFalse(tracker.observe(path: path, size: 0, modified: mod, now: t1))

        // t = 10s: pasan 10 segundos pero tamaño sigue en 0 -> nunca listo
        let t10 = t0.addingTimeInterval(10.0)
        XCTAssertFalse(tracker.observe(path: path, size: 0, modified: mod, now: t10))
        XCTAssertTrue(tracker.pendingPaths.contains(path))
    }

    func testIgnoredNames() {
        // Prefijos ignorados (. y ~$)
        XCTAssertTrue(FileStabilityTracker.isIgnoredName(".DS_Store"))
        XCTAssertTrue(FileStabilityTracker.isIgnoredName("._audio.mp3"))
        XCTAssertTrue(FileStabilityTracker.isIgnoredName(".hidden_recording.wav"))
        XCTAssertTrue(FileStabilityTracker.isIgnoredName("~$documento.docx"))

        // Sufijos de archivos temporales o incompletos
        XCTAssertTrue(FileStabilityTracker.isIgnoredName("video.mp4.part"))
        XCTAssertTrue(FileStabilityTracker.isIgnoredName("audio.m4a.partial"))
        XCTAssertTrue(FileStabilityTracker.isIgnoredName("audio.m4a.download"))
        XCTAssertTrue(FileStabilityTracker.isIgnoredName("recording.crdownload"))
        XCTAssertTrue(FileStabilityTracker.isIgnoredName("file.icloud"))
        XCTAssertTrue(FileStabilityTracker.isIgnoredName("cache.tmp"))
        XCTAssertTrue(FileStabilityTracker.isIgnoredName("audio.opdownload"))

        // Insensible a mayúsculas
        XCTAssertTrue(FileStabilityTracker.isIgnoredName("VIDEO.MP4.PART"))
        XCTAssertTrue(FileStabilityTracker.isIgnoredName("RECORDING.TMP"))
        XCTAssertTrue(FileStabilityTracker.isIgnoredName(".DS_STORE"))

        // Archivos legítimos no ignorados
        XCTAssertFalse(FileStabilityTracker.isIgnoredName("audio.mp3"))
        XCTAssertFalse(FileStabilityTracker.isIgnoredName("reunion.m4a"))
        XCTAssertFalse(FileStabilityTracker.isIgnoredName("video.mp4"))
        XCTAssertFalse(FileStabilityTracker.isIgnoredName("podcast.wav"))
    }

    func testForgetRemovesPath() {
        var tracker = FileStabilityTracker(requiredStableInterval: 2.0)
        let path = "/tmp/cancelled.m4a"
        let mod = Date(timeIntervalSince1970: 1_700_000_000)
        let t0 = Date(timeIntervalSince1970: 1_700_000_100)

        _ = tracker.observe(path: path, size: 1024, modified: mod, now: t0)
        XCTAssertTrue(tracker.pendingPaths.contains(path))

        tracker.forget(path)
        XCTAssertFalse(tracker.pendingPaths.contains(path))

        // Al olvidarlo, si vuelve a aparecer en t = 1s, se toma como primer avistamiento
        let t1 = t0.addingTimeInterval(1.0)
        XCTAssertFalse(tracker.observe(path: path, size: 1024, modified: mod, now: t1))

        // En t = 2s (1s después de reaparecer), aún no está listo
        let t2 = t0.addingTimeInterval(2.0)
        XCTAssertFalse(tracker.observe(path: path, size: 1024, modified: mod, now: t2))

        // En t = 3s (2s después de reaparecer), sí está listo
        let t3 = t0.addingTimeInterval(3.0)
        XCTAssertTrue(tracker.observe(path: path, size: 1024, modified: mod, now: t3))
    }

    func testMultipleFilesTrackedIndependently() {
        var tracker = FileStabilityTracker(requiredStableInterval: 2.0)
        let fileA = "/tmp/a.mp3"
        let fileB = "/tmp/b.mp3"
        let mod = Date(timeIntervalSince1970: 1_700_000_000)
        let t0 = Date(timeIntervalSince1970: 1_700_000_100)

        // fileA llega en t0
        XCTAssertFalse(tracker.observe(path: fileA, size: 1000, modified: mod, now: t0))

        // fileB llega en t0 + 1s
        let t1 = t0.addingTimeInterval(1.0)
        XCTAssertFalse(tracker.observe(path: fileB, size: 2000, modified: mod, now: t1))

        // t0 + 2s: fileA ya tiene 2s estables -> listo; fileB solo lleva 1s -> no listo
        let t2 = t0.addingTimeInterval(2.0)
        XCTAssertTrue(tracker.observe(path: fileA, size: 1000, modified: mod, now: t2))
        XCTAssertFalse(tracker.observe(path: fileB, size: 2000, modified: mod, now: t2))
        XCTAssertFalse(tracker.pendingPaths.contains(fileA))
        XCTAssertTrue(tracker.pendingPaths.contains(fileB))

        // t0 + 3s: fileB ya tiene 2s estables -> listo
        let t3 = t0.addingTimeInterval(3.0)
        XCTAssertTrue(tracker.observe(path: fileB, size: 2000, modified: mod, now: t3))
        XCTAssertFalse(tracker.pendingPaths.contains(fileB))
    }

    func testModifiedDateChangeResetsTimerEvenWithSameSize() {
        var tracker = FileStabilityTracker(requiredStableInterval: 2.0)
        let path = "/tmp/metadata_touched.m4a"
        let t0 = Date(timeIntervalSince1970: 1_700_000_100)
        let mod0 = Date(timeIntervalSince1970: 1_700_000_000)

        XCTAssertFalse(tracker.observe(path: path, size: 5000, modified: mod0, now: t0))

        // En t1 la fecha de modificación cambia (aunque el tamaño no) -> reinicia el temporizador
        let t1 = t0.addingTimeInterval(1.0)
        let mod1 = Date(timeIntervalSince1970: 1_700_000_050)
        XCTAssertFalse(tracker.observe(path: path, size: 5000, modified: mod1, now: t1))

        // En t2 (1s tras el cambio de fecha) -> todavía no listo
        let t2 = t0.addingTimeInterval(2.0)
        XCTAssertFalse(tracker.observe(path: path, size: 5000, modified: mod1, now: t2))

        // En t3 (2s tras el cambio) -> listo
        let t3 = t0.addingTimeInterval(3.0)
        XCTAssertTrue(tracker.observe(path: path, size: 5000, modified: mod1, now: t3))
    }

    func testNegativeSizeTreatedAsNeverReady() {
        var tracker = FileStabilityTracker(requiredStableInterval: 2.0)
        let path = "/tmp/invalid_size.wav"
        let mod = Date(timeIntervalSince1970: 1_700_000_000)
        let t0 = Date(timeIntervalSince1970: 1_700_000_100)

        XCTAssertFalse(tracker.observe(path: path, size: -1, modified: mod, now: t0))
        let t5 = t0.addingTimeInterval(5.0)
        XCTAssertFalse(tracker.observe(path: path, size: -1, modified: mod, now: t5))
    }

    func testIsPendingReflectsTrackingLifecycle() {
        var tracker = FileStabilityTracker(requiredStableInterval: 2.0)
        let path = "/tmp/lifecycle_check.m4a"
        let mod = Date(timeIntervalSince1970: 1_700_000_000)
        let t0 = Date(timeIntervalSince1970: 1_700_000_100)

        // Inicialmente no está pendiente
        XCTAssertFalse(tracker.isPending(path))

        // Al observarlo, pasa a estar pendiente
        _ = tracker.observe(path: path, size: 2048, modified: mod, now: t0)
        XCTAssertTrue(tracker.isPending(path))

        // Si se olvida, deja de estar pendiente
        tracker.forget(path)
        XCTAssertFalse(tracker.isPending(path))

        // Se vuelve a observar
        _ = tracker.observe(path: path, size: 2048, modified: mod, now: t0)
        XCTAssertTrue(tracker.isPending(path))

        // Al estabilizarse tras 2s, observe() devuelve true y se elimina de pendientes
        let t2 = t0.addingTimeInterval(2.0)
        XCTAssertTrue(tracker.observe(path: path, size: 2048, modified: mod, now: t2))
        XCTAssertFalse(tracker.isPending(path))
    }
}
