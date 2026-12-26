import XCTest
import CoreMedia
@testable import TranscriptorNative

final class MeetingAudioMixerTests: XCTestCase {

    func testMixerPadsMissingSystemWithSilence() {
        // 1 600 de mic a 0.5, nada de sistema -> salida 1 600 a 0.5
        var emitted: [Float] = []
        let mixer = MeetingAudioMixer(sampleRate: 16000, maxSystemBacklog: 8000) { chunk in
            emitted.append(contentsOf: chunk)
        }

        let micSamples = [Float](repeating: 0.5, count: 1600)
        mixer.appendMicrophone(micSamples)

        XCTAssertEqual(emitted.count, 1600)
        for s in emitted {
            XCTAssertEqual(s, 0.5, accuracy: 1e-5)
        }

        // Energy frame should also reflect mic=0.5, system=0.0
        XCTAssertEqual(mixer.energy.count, 1)
        XCTAssertEqual(mixer.energy[0].mic, 0.5, accuracy: 1e-4)
        XCTAssertEqual(mixer.energy[0].system, 0.0, accuracy: 1e-4)
    }

    func testMixerEmitsSystemAloneWhenMicStalls() {
        // 9 000 de sistema sin mic -> emite 1 000 (exceso sobre 8 000)
        var emitted: [Float] = []
        let mixer = MeetingAudioMixer(sampleRate: 16000, maxSystemBacklog: 8000) { chunk in
            emitted.append(contentsOf: chunk)
        }

        let sysSamples = [Float](repeating: 0.3, count: 9000)
        mixer.appendSystem(sysSamples)

        XCTAssertEqual(emitted.count, 1000)
        for s in emitted {
            XCTAssertEqual(s, 0.3, accuracy: 1e-5)
        }
    }

    func testMixedOutputNeverExceedsOne() {
        // mic 0.9 + sys 0.9 -> todos abs(y) < 1.0
        var emitted: [Float] = []
        let mixer = MeetingAudioMixer(sampleRate: 16000, maxSystemBacklog: 8000) { chunk in
            emitted.append(contentsOf: chunk)
        }

        let count = 1600
        let micSamples = [Float](repeating: 0.9, count: count)
        let sysSamples = [Float](repeating: 0.9, count: count)

        mixer.appendSystem(sysSamples)
        mixer.appendMicrophone(micSamples)

        XCTAssertEqual(emitted.count, count)
        for s in emitted {
            XCTAssertLessThan(abs(s), 1.0)
            XCTAssertGreaterThan(s, 0.9)
        }

        // Test negative saturation as well
        emitted.removeAll()
        let negMic = [Float](repeating: -0.9, count: count)
        let negSys = [Float](repeating: -0.9, count: count)
        mixer.appendSystem(negSys)
        mixer.appendMicrophone(negMic)

        XCTAssertEqual(emitted.count, count)
        for s in emitted {
            XCTAssertLessThan(abs(s), 1.0)
            XCTAssertLessThan(s, -0.9)
        }
    }

    func testOutputSampleCountEqualsInputTimeline() {
        // mic 16 000 + sys 16 000 en trozos irregulares -> 16 000 emitidas
        var emitted: [Float] = []
        let mixer = MeetingAudioMixer(sampleRate: 16000, maxSystemBacklog: 8000) { chunk in
            emitted.append(contentsOf: chunk)
        }

        let sysChunks = [1000, 2500, 500, 4000, 2000, 2000, 2000, 2000] // total 16000
        let micChunks = [500, 1500, 2000, 4000, 2000, 2000, 2000, 2000] // total 16000

        for (sysChunk, micChunk) in zip(sysChunks, micChunks) {
            mixer.appendSystem([Float](repeating: 0.2, count: sysChunk))
            mixer.appendMicrophone([Float](repeating: 0.4, count: micChunk))
        }

        XCTAssertEqual(emitted.count, 16000)
    }

    func testEnergyFramesEveryHundredMilliseconds() {
        // 16 000 muestras emitidas -> 10 frames de energía
        let mixer = MeetingAudioMixer(sampleRate: 16000, maxSystemBacklog: 8000) { _ in }

        let chunk = 4000
        for _ in 0..<4 {
            mixer.appendSystem([Float](repeating: 0.4, count: chunk))
            mixer.appendMicrophone([Float](repeating: 0.3, count: chunk))
        }

        XCTAssertEqual(mixer.energy.count, 10)
        for frame in mixer.energy {
            XCTAssertEqual(frame.mic, 0.3, accuracy: 1e-4)
            XCTAssertEqual(frame.system, 0.4, accuracy: 1e-4)
        }
    }

    func testEnergyProfileDataJson() throws {
        // Valida serialización JSON válida con frameSeconds y frames
        let mixer = MeetingAudioMixer(sampleRate: 16000, maxSystemBacklog: 8000) { _ in }

        let mic = [Float](repeating: 0.25, count: 3200)
        let sys = [Float](repeating: 0.75, count: 3200)

        mixer.appendSystem(sys)
        mixer.appendMicrophone(mic)

        let data = try mixer.energyProfileData()
        let profile = try JSONDecoder().decode(EnergyProfile.self, from: data)

        XCTAssertEqual(profile.frameSeconds, 0.1, accuracy: 1e-6)
        XCTAssertEqual(profile.frames.count, 2)
        XCTAssertEqual(profile.frames[0].mic, 0.25, accuracy: 1e-4)
        XCTAssertEqual(profile.frames[0].system, 0.75, accuracy: 1e-4)
    }

    func testResetClearsFifos() {
        // Valida que reset vacíe estado
        var emitted: [Float] = []
        let mixer = MeetingAudioMixer(sampleRate: 16000, maxSystemBacklog: 8000) { chunk in
            emitted.append(contentsOf: chunk)
        }

        // Fill system with some audio
        mixer.appendSystem([Float](repeating: 0.7, count: 4000))
        mixer.appendMicrophone([Float](repeating: 0.1, count: 1600))
        XCTAssertEqual(mixer.energy.count, 1)

        // Reset
        mixer.reset()
        XCTAssertTrue(mixer.energy.isEmpty)

        emitted.removeAll()
        // If system was cleared, appendMicrophone should only mix with padded silence (0.0), not old 0.7
        mixer.appendMicrophone([Float](repeating: 0.5, count: 1600))
        XCTAssertEqual(emitted.count, 1600)
        for s in emitted {
            XCTAssertEqual(s, 0.5, accuracy: 1e-5)
        }
        XCTAssertEqual(mixer.energy.count, 1)
        XCTAssertEqual(mixer.energy[0].system, 0.0, accuracy: 1e-5)
    }

    func testPauseKeepsEnergyProfileAlignedWithAudio() {
        // 1 s antes de la pausa, 1 s después -> 20 frames contiguos, sin audio de sistema viejo
        var emitted: [Float] = []
        let mixer = MeetingAudioMixer(sampleRate: 16000, maxSystemBacklog: 8000) { chunk in
            emitted.append(contentsOf: chunk)
        }

        // Tramo 1: 1 000 ms con 50 ms sin cerrar en el acumulador (16 800 muestras)
        for _ in 0..<4 {
            mixer.appendSystem([Float](repeating: 0.2, count: 4200))
            mixer.appendMicrophone([Float](repeating: 0.3, count: 4200))
        }
        mixer.appendSystem([Float](repeating: 0.9, count: 4000)) // queda pendiente al pausar
        XCTAssertEqual(mixer.energy.count, 10)

        mixer.discardPendingSystemAudio()

        // Tramo 2: 15 200 muestras -> el total emitido (32 000) da 20 frames exactos
        mixer.appendMicrophone([Float](repeating: 0.1, count: 15200))

        XCTAssertEqual(emitted.count, 32000)
        XCTAssertEqual(mixer.energy.count, emitted.count / 1600)
        XCTAssertEqual(mixer.energy[0].mic, 0.3, accuracy: 1e-4)
        XCTAssertEqual(mixer.energy[0].system, 0.2, accuracy: 1e-4)
        XCTAssertEqual(mixer.energy[19].mic, 0.1, accuracy: 1e-4)
        XCTAssertEqual(mixer.energy[19].system, 0.0, accuracy: 1e-4)
    }

    func testConcurrentMicrophoneAndSystem() {
        let iterations = 100
        let chunkSize = 160
        var totalEmitted = 0
        let lock = NSLock()

        let mixer = MeetingAudioMixer(sampleRate: 16000, maxSystemBacklog: 8000) { chunk in
            lock.lock()
            totalEmitted += chunk.count
            lock.unlock()
        }

        let exp = expectation(description: "concurrent appends")
        exp.expectedFulfillmentCount = 2

        DispatchQueue.global().async {
            for _ in 0..<iterations {
                mixer.appendMicrophone([Float](repeating: 0.1, count: chunkSize))
            }
            exp.fulfill()
        }

        DispatchQueue.global().async {
            for _ in 0..<iterations {
                mixer.appendSystem([Float](repeating: 0.2, count: chunkSize))
            }
            exp.fulfill()
        }

        waitForExpectations(timeout: 5.0)

        lock.lock()
        let count = totalEmitted
        lock.unlock()

        // Total emitted should be at least iterations * chunkSize
        XCTAssertGreaterThanOrEqual(count, iterations * chunkSize)
    }

    func testSystemSamplesAfterPauseAreContiguous() {
        let sampleRate: Double = 16000
        var samplesWritten: Int64 = 0

        // 1. First segment before pause: 1600 samples (100 ms)
        let chunk1Count: Int64 = 1600
        let time0 = MeetingAudioMixer.presentationTime(samplesWritten: samplesWritten, sampleRate: sampleRate)
        XCTAssertEqual(time0, CMTime.zero)
        XCTAssertEqual(CMTimeGetSeconds(time0), 0.0, accuracy: 1e-6)

        samplesWritten += chunk1Count
        let time1End = MeetingAudioMixer.presentationTime(samplesWritten: samplesWritten, sampleRate: sampleRate)
        XCTAssertEqual(CMTimeGetSeconds(time1End), 0.1, accuracy: 1e-6)

        // 2. Pause occurs: audio capture ignores incoming samples while isPaused == true.
        // E.g., 32,000 samples (2.0 seconds) arrive during pause and are discarded (samplesWritten does not advance).
        let discardedSamplesDuringPause: Int64 = 32000
        _ = discardedSamplesDuringPause // Discarded: samplesWritten remains 1600

        // 3. Resume occurs: next chunk arrives (800 samples)
        let chunk2Count: Int64 = 800
        let time2Start = MeetingAudioMixer.presentationTime(samplesWritten: samplesWritten, sampleRate: sampleRate)

        // Verify: timestamp immediately continues with 0 gap/silence
        XCTAssertEqual(time2Start, time1End)
        XCTAssertEqual(CMTimeGetSeconds(time2Start), 0.1, accuracy: 1e-6)

        let delta = CMTimeSubtract(time2Start, time0)
        XCTAssertEqual(delta, CMTime(value: chunk1Count, timescale: CMTimeScale(sampleRate)))

        samplesWritten += chunk2Count
        let time2End = MeetingAudioMixer.presentationTime(samplesWritten: samplesWritten, sampleRate: sampleRate)
        XCTAssertEqual(CMTimeGetSeconds(time2End), 0.15, accuracy: 1e-6)

        // Verify total duration equals strictly active samples
        let totalTime = CMTimeSubtract(time2End, time0)
        XCTAssertEqual(totalTime, CMTime(value: chunk1Count + chunk2Count, timescale: CMTimeScale(sampleRate)))

        // Also verify SystemAudioRecorder.presentationTime matches
        let recorderTime = SystemAudioRecorder.presentationTime(samplesWritten: chunk1Count, sampleRate: sampleRate)
        XCTAssertEqual(recorderTime, time2Start)
    }

    func testMeSpeakerIsTheMicDominantSpeaker() {
        // 2 speakers:
        // Speaker 0: 0.0 to 1.0 (10 frames). 8 out of 10 frames have mic dominant (mic > 0.01 && mic > 1.5 * system) -> 80%
        // Speaker 1: 1.0 to 2.0 (10 frames). 1 out of 10 frames has mic dominant -> 10%
        var frames: [MeetingAudioMixer.EnergyFrame] = []
        // Speaker 0 frames (0.0 to 1.0s, 10 frames)
        for i in 0..<10 {
            if i < 8 {
                frames.append(MeetingAudioMixer.EnergyFrame(mic: 0.5, system: 0.05)) // mic dominant
            } else {
                frames.append(MeetingAudioMixer.EnergyFrame(mic: 0.05, system: 0.2)) // system dominant
            }
        }
        // Speaker 1 frames (1.0 to 2.0s, 10 frames)
        for i in 0..<10 {
            if i < 1 {
                frames.append(MeetingAudioMixer.EnergyFrame(mic: 0.5, system: 0.05)) // mic dominant
            } else {
                frames.append(MeetingAudioMixer.EnergyFrame(mic: 0.02, system: 0.4)) // system dominant
            }
        }

        let segments = [
            TranscriptionSegment(startTime: 0.0, endTime: 1.0, text: "Hola, yo hablo por el micro.", speaker: 0),
            TranscriptionSegment(startTime: 1.0, endTime: 2.0, text: "Hola, te escucho por el sistema.", speaker: 1)
        ]

        let me = MeetingSpeakerLabeler.meSpeaker(segments: segments, frames: frames, frameSeconds: 0.1)
        XCTAssertEqual(me, 0)
    }

    func testMeSpeakerNilWhenAmbiguous() {
        // Case 1: Both speakers have high mic dominance but difference is < 0.2
        // Speaker 0: 70% mic dominance (7/10)
        // Speaker 1: 60% mic dominance (6/10)
        var frames1: [MeetingAudioMixer.EnergyFrame] = []
        for i in 0..<10 {
            frames1.append(MeetingAudioMixer.EnergyFrame(mic: i < 7 ? 0.5 : 0.05, system: i < 7 ? 0.05 : 0.2))
        }
        for i in 0..<10 {
            frames1.append(MeetingAudioMixer.EnergyFrame(mic: i < 6 ? 0.5 : 0.05, system: i < 6 ? 0.05 : 0.2))
        }
        let segments1 = [
            TranscriptionSegment(startTime: 0.0, endTime: 1.0, text: "Habla 0", speaker: 0),
            TranscriptionSegment(startTime: 1.0, endTime: 2.0, text: "Habla 1", speaker: 1)
        ]
        XCTAssertNil(MeetingSpeakerLabeler.meSpeaker(segments: segments1, frames: frames1, frameSeconds: 0.1))

        // Case 2: Speaker with highest mic dominance has < 0.6 ratio
        // Speaker 0: 50% mic dominance (5/10)
        // Speaker 1: 10% mic dominance (1/10)
        var frames2: [MeetingAudioMixer.EnergyFrame] = []
        for i in 0..<10 {
            frames2.append(MeetingAudioMixer.EnergyFrame(mic: i < 5 ? 0.5 : 0.05, system: i < 5 ? 0.05 : 0.2))
        }
        for i in 0..<10 {
            frames2.append(MeetingAudioMixer.EnergyFrame(mic: i < 1 ? 0.5 : 0.05, system: i < 1 ? 0.05 : 0.2))
        }
        let segments2 = [
            TranscriptionSegment(startTime: 0.0, endTime: 1.0, text: "Habla 0", speaker: 0),
            TranscriptionSegment(startTime: 1.0, endTime: 2.0, text: "Habla 1", speaker: 1)
        ]
        XCTAssertNil(MeetingSpeakerLabeler.meSpeaker(segments: segments2, frames: frames2, frameSeconds: 0.1))
    }

    func testMeSpeakerSingleSpeakerCases() {
        // Single speaker with ratio >= 0.6 -> returns speaker
        var framesHigh: [MeetingAudioMixer.EnergyFrame] = []
        for i in 0..<10 {
            framesHigh.append(MeetingAudioMixer.EnergyFrame(mic: i < 8 ? 0.5 : 0.05, system: i < 8 ? 0.05 : 0.2))
        }
        let segmentsHigh = [TranscriptionSegment(startTime: 0.0, endTime: 1.0, text: "Solo yo", speaker: 2)]
        XCTAssertEqual(MeetingSpeakerLabeler.meSpeaker(segments: segmentsHigh, frames: framesHigh, frameSeconds: 0.1), 2)

        // Single speaker with ratio < 0.6 -> returns nil
        var framesLow: [MeetingAudioMixer.EnergyFrame] = []
        for i in 0..<10 {
            framesLow.append(MeetingAudioMixer.EnergyFrame(mic: i < 4 ? 0.5 : 0.05, system: i < 4 ? 0.05 : 0.2))
        }
        let segmentsLow = [TranscriptionSegment(startTime: 0.0, endTime: 1.0, text: "Solo yo bajo", speaker: 2)]
        XCTAssertNil(MeetingSpeakerLabeler.meSpeaker(segments: segmentsLow, frames: framesLow, frameSeconds: 0.1))

        // Empty segments or empty frames or nil speaker -> nil
        XCTAssertNil(MeetingSpeakerLabeler.meSpeaker(segments: [], frames: framesHigh, frameSeconds: 0.1))
        XCTAssertNil(MeetingSpeakerLabeler.meSpeaker(segments: segmentsHigh, frames: [], frameSeconds: 0.1))
        let segmentsNoSpeaker = [TranscriptionSegment(startTime: 0.0, endTime: 1.0, text: "Sin hablante")]
        XCTAssertNil(MeetingSpeakerLabeler.meSpeaker(segments: segmentsNoSpeaker, frames: framesHigh, frameSeconds: 0.1))
    }

    func testEnergyFileDecodesAndAssignsMeSpeaker() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let energyURL = tempDir.appendingPathComponent("test_recording.energy.json")

        var frames: [MeetingAudioMixer.EnergyFrame] = []
        for i in 0..<10 {
            frames.append(MeetingAudioMixer.EnergyFrame(mic: i < 8 ? 0.5 : 0.05, system: i < 8 ? 0.05 : 0.2))
        }
        for i in 0..<10 {
            frames.append(MeetingAudioMixer.EnergyFrame(mic: i < 1 ? 0.5 : 0.05, system: i < 1 ? 0.05 : 0.2))
        }

        let profile = MeetingAudioMixer.EnergyProfile(frameSeconds: 0.1, frames: frames)
        let data = try JSONEncoder().encode(profile)
        try data.write(to: energyURL)

        XCTAssertTrue(FileManager.default.fileExists(atPath: energyURL.path))

        // Decode and test labeler
        let decodedProfile = try JSONDecoder().decode(MeetingAudioMixer.EnergyProfile.self, from: data)
        let segments = [
            TranscriptionSegment(startTime: 0.0, endTime: 1.0, text: "Yo hablo", speaker: 0),
            TranscriptionSegment(startTime: 1.0, endTime: 2.0, text: "Otro habla", speaker: 1)
        ]
        let me = MeetingSpeakerLabeler.meSpeaker(segments: segments, frames: decodedProfile.frames, frameSeconds: decodedProfile.frameSeconds)
        XCTAssertEqual(me, 0)
        let localizedMe = TXL.t("speakers.me", "Yo")
        XCTAssertTrue(["Yo", "Me"].contains(localizedMe))
    }

    @MainActor
    func testRecordingControllerMeetingProperties() {
        let controller = RecordingController.shared
        let originalSource = controller.recorder.selectedSource
        defer { controller.recorder.selectedSource = originalSource }

        controller.recorder.selectedSource = .meeting
        XCTAssertTrue(controller.usesMicrophone)
        XCTAssertEqual(controller.sourceTitle, TXL.t("record.source.meeting", "Reunión"))

        controller.recorder.selectedSource = .microphone
        XCTAssertTrue(controller.usesMicrophone)
        XCTAssertEqual(controller.sourceTitle, TXL.t("record.source.mic", "Micrófono"))

        controller.recorder.selectedSource = .system
        XCTAssertFalse(controller.usesMicrophone)
        XCTAssertEqual(controller.sourceTitle, TXL.t("record.source.system", "Audio del sistema"))
    }
}
