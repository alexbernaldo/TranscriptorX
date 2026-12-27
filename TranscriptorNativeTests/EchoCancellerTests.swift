import AVFoundation
import XCTest
@testable import TranscriptorNative

final class EchoCancellerTests: XCTestCase {
    private var random = SystemRandomNumberGenerator()

    /// Noise that comes and goes as a voice does.
    private func voice(seconds: Int, silentUntil start: Int = 0, pace: Float = 1_900) -> [Float] {
        var last: Float = 0
        return (0..<seconds * 16_000).map { index in
            guard index >= start * 16_000 else { return 0 }
            last = 0.7 * last + Float.random(in: -0.1...0.1, using: &random)
            return last * max(0, sin(Float(index) / pace))
        }
    }

    /// A room: the direct sound after 40 ms, and two walls.
    private func echo(of sound: [Float]) -> [Float] {
        sound.indices.map { index in
            [(640, Float(0.5)), (900, -0.25), (1_800, 0.12)].reduce(0) { $0 + (index >= $1.0 ? sound[index - $1.0] * $1.1 : 0) }
        }
    }

    private func energy(_ samples: ArraySlice<Float>) -> Float { samples.reduce(1e-12) { $0 + $1 * $1 } }

    private func run(_ canceller: EchoCanceller, microphone: [Float], system: [Float]) -> EchoCanceller.Output {
        var all = EchoCanceller.Output()
        func add(_ output: EchoCanceller.Output) {
            all.clean += output.clean
            all.microphone += output.microphone
            all.system += output.system
        }
        for start in stride(from: 0, to: microphone.count, by: 1_600) {
            let end = min(start + 1_600, microphone.count)
            add(canceller.process(microphone: Array(microphone[start..<end]), system: Array(system[start..<end])))
        }
        add(canceller.flush())
        return all
    }

    func testTheEchoGoesAndTheVoiceStays() {
        let system = voice(seconds: 12), own = voice(seconds: 12, silentUntil: 8, pace: 2_700), heard = zip(own, echo(of: system)).map { $0 + $1 }
        let output = run(EchoCanceller(), microphone: heard, system: system)
        XCTAssertEqual(output.clean.count, heard.count)
        XCTAssertEqual(output.microphone, heard, "as it was, and at the same time")
        XCTAssertEqual(output.system, system)
        let alone = 5 * 16_000..<8 * 16_000, both = 9 * 16_000..<12 * 16_000
        XCTAssertLessThan(energy(output.clean[alone]), energy(heard[alone]) / 100, "20 dB less")
        let damage = zip(output.clean[both], own[both]).map { $0 - $1 }
        XCTAssertLessThan(energy(damage[...]), energy(own[both]) / 20, "the voice of the user is whole while both speak")
    }

    func testWithoutEchoNothingIsTouched() {
        let system = voice(seconds: 8), own = voice(seconds: 8, pace: 2_700)
        let output = run(EchoCanceller(), microphone: own, system: system)
        let damage = zip(output.clean, own).map { $0 - $1 }
        XCTAssertLessThan(energy(damage[...]), energy(own[...]) / 30)
        let bypassed = EchoCanceller()
        bypassed.isBypassed = true
        XCTAssertEqual(run(bypassed, microphone: own, system: system).clean, own, "with headphones")
    }

    func testAVeryShortRecordingIsWhole() {
        for count in [100, 3_000, 5_000] {
            let output = run(EchoCanceller(), microphone: [Float](repeating: 0.1, count: count), system: [Float](repeating: 0, count: count))
            XCTAssertEqual(output.clean.count, count)
            XCTAssertEqual(output.system.count, count)
        }
    }

    func testTheMixAndTheTracksLastTheSameWithTheCanceller() {
        var mix = 0, tracks = 0, voices = 0
        let mixer = MeetingAudioMixer(
            echo: EchoCanceller(), onTracks: { microphone, _ in tracks += microphone.count }, onVoices: { microphone, _ in voices += microphone.count },
            output: { mix += $0.count })
        for _ in 0..<50 {
            mixer.appendSystem([Float](repeating: 0.1, count: 1_600))
            mixer.appendMicrophone([Float](repeating: 0.1, count: 1_600))
        }
        mixer.finish()
        XCTAssertEqual([mix, tracks, voices], [80_000, 80_000, 80_000])
    }

    /// If the app closes in the middle, the recording has to be there.
    func testARecordingThatIsNotClosedCanBeRepaired() throws {
        let workspace = try JobWorkspace()
        defer { workspace.remove() }
        let file = workspace.file("abierta.wav"), copy = workspace.file("copia.wav")
        let writer = try MeetingTracks.Writer(url: file, sampleRate: 16_000, channels: 1)
        for _ in 0..<100 { writer.append([[Float](repeating: 0.2, count: 1_600)]) }
        let limit = Date.now + 5
        while (try? Data(contentsOf: file).count) ?? 0 < 200_000, .now < limit { Thread.sleep(forTimeInterval: 0.05) }
        try FileManager.default.copyItem(at: file, to: copy)
        try UnfinishedWAV.repair(copy)
        XCTAssertGreaterThan(try AudioLoader.samples(from: copy).count, 90_000)
        XCTAssertNil(writer.finish())
        XCTAssertEqual(try AudioLoader.samples(from: file).count, 160_000)
    }
}
