import AVFoundation
import Combine
import XCTest
@testable import TranscriptorNative

final class MicrophoneTests: XCTestCase {
    private typealias Device = SystemAudioRecorder.AudioDevice

    /// A tone in one of the channels, without saying what each channel is: as macOS gives it with the echo cancellation.
    private func sound(channels: Int, voiceIn voice: Int, rate: Double = 48_000, volume: Float = 0.5) throws -> AVAudioPCMBuffer {
        let layout = try XCTUnwrap(AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | UInt32(channels)))
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, interleaved: false, channelLayout: layout)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4_800))
        buffer.frameLength = 4_800
        for channel in 0..<channels {
            for frame in 0..<4_800 { buffer.floatChannelData![channel][frame] = channel == voice ? volume * sin(Float(frame) * 0.05) : 0 }
        }
        return buffer
    }

    private func peak(_ buffer: AVAudioPCMBuffer?) -> Float { buffer?.toFloatArray().map(abs).max() ?? 0 }

    func testTheVoiceIsNotLostInSeveralChannels() throws {
        for (channels, voice) in [(1, 0), (2, 1), (8, 3), (9, 0)] {
            for rate in [48_000.0, 24_000, 16_000] {
                let output = MonoConverter().convert(try sound(channels: channels, voiceIn: voice, rate: rate))
                XCTAssertEqual(output?.format, MicrophoneCapture.format)
                XCTAssertGreaterThan(peak(output), 0.4, "\(channels) channels at \(rate)")
            }
        }
        XCTAssertEqual(peak(MonoConverter().convert(try sound(channels: 9, voiceIn: 0, volume: 0))), 0, "a silence goes on being one")
    }

    func testNothingIsLostBetweenPieces() throws {
        func missing(_ pieces: Int) throws -> Int {
            let converter = MonoConverter()
            return try pieces * 1_600 - (0..<pieces).reduce(0) { total, _ in total + Int(converter.convert(try sound(channels: 1, voiceIn: 0))?.frameLength ?? 0) }
        }
        // The converter keeps some milliseconds at the beginning. In a long recording it has to be the same.
        for pieces in [20, 400] { XCTAssertLessThan(abs(try missing(pieces)), 400, "\(pieces) pieces") }
    }

    func testTheBarsFollowTheVoice() {
        XCTAssertEqual(AudioLevel.value(rms: 0), 0)
        XCTAssertLessThan(AudioLevel.value(rms: 0.001), 0.1, "a quiet room")
        XCTAssertGreaterThan(AudioLevel.value(rms: 0.02), 0.45, "a voice at a normal distance")
        XCTAssertEqual(AudioLevel.value(rms: 0.5), 1, accuracy: 0.01)
        XCTAssertEqual(AudioLevel.rms(of: AudioLevel.value(rms: 0.05)), 0.05, accuracy: 0.001)
    }

    func testTheChosenMicrophoneComesBack() {
        let mac = Device(id: 1, uid: "mac", name: "Mac", isDefault: false), pods = Device(id: 2, uid: "pods", name: "AirPods", isDefault: true)
        XCTAssertEqual(SystemAudioRecorder.microphone(chosen: nil, among: [pods, mac]), pods, "the one of the system")
        XCTAssertEqual(SystemAudioRecorder.microphone(chosen: "mac", among: [pods, mac]), mac)
        XCTAssertEqual(SystemAudioRecorder.microphone(chosen: "usb", among: [pods, mac]), pods, "it is unplugged")
        XCTAssertNil(SystemAudioRecorder.microphone(chosen: "usb", among: []))
    }

    func testTheMicrophoneOfAClosedMacBookIsNotUsed() {
        let mac = Device(id: 1, uid: "mac", name: "Mac", isDefault: true, isOff: true)
        let phone = Device(id: 2, uid: "phone", name: "iPhone", isDefault: false), pods = Device(id: 3, uid: "pods", name: "AirPods", isDefault: false, isAtHand: true)
        XCTAssertEqual(SystemAudioRecorder.microphone(chosen: nil, among: [mac, phone, pods]), pods)
        XCTAssertEqual(SystemAudioRecorder.microphone(chosen: "mac", among: [mac, pods]), pods)
        XCTAssertEqual(SystemAudioRecorder.microphone(chosen: "phone", among: [mac, phone, pods]), phone)
        XCTAssertEqual(SystemAudioRecorder.microphone(chosen: nil, among: [mac, phone]), mac, "an iPhone is not taken without asking")
    }

    func testTheNoticeOfSilenceGoesAwayWithTheSound() {
        var watch = SilenceWatch()
        func hear(_ peak: Float, times: Int) -> [SilenceWatch.Notice] { (0..<times).compactMap { _ in watch.hear(peak: peak, seconds: 0.1) } }
        XCTAssertEqual(hear(0.001, times: 100), [], "a quiet room is not a microphone that is off")
        XCTAssertEqual(hear(0, times: 100), [.retry, .silent])
        XCTAssertEqual(hear(0.001, times: 5), [.sound], "also when the sound comes from another microphone")
        XCTAssertEqual(hear(0, times: 10), [])
        XCTAssertEqual(hear(0.2, times: 1), [])
    }

    @MainActor
    func testTheBarsMoveWithTheSound() {
        let level = CurrentValueSubject<Float, Never>(0), view = LevelBarsView(level: level)
        for value in [0.2, 0.9, 0.4] as [Float] { level.send(value) }
        XCTAssertEqual(view.levels.suffix(3), [0.2, 0.9, 0.4])
        for _ in 0..<7 { level.send(0) }
        XCTAssertEqual(Set(view.levels), [0])
    }

    func testMacOSTellsItsMicrophones() async {
        let microphones = await AudioDevices.microphones()
        XCTAssertEqual(Set(microphones.map(\.uid)).count, microphones.count)
        XCTAssertLessThanOrEqual(microphones.filter(\.isDefault).count, 1)
        XCTAssertFalse(microphones.contains { $0.name.isEmpty })
    }

    @MainActor
    func testThePanelStaysOnTheScreen() {
        let screen = NSRect(x: 0, y: 0, width: 1000, height: 700), size = NSSize(width: 384, height: 52)
        func place(_ x: CGFloat, _ y: CGFloat) -> NSPoint { FloatingRecordingPanelController.inside(screen, NSRect(origin: NSPoint(x: x, y: y), size: size)) }
        XCTAssertEqual(place(300, 200), NSPoint(x: 300, y: 200))
        XCTAssertEqual(place(-50, 900), NSPoint(x: 0, y: 648))
        XCTAssertEqual(place(2000, -10), NSPoint(x: 616, y: 0))
    }
}
