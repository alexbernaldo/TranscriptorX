import CoreAudio
import Foundation
import IOKit

/// The microphones that macOS has now, and when they change.
enum AudioDevices {
    typealias Microphone = SystemAudioRecorder.AudioDevice

    private static let queue = DispatchQueue(label: "transcriptor.audio-devices", qos: .userInitiated)
    /// AirPods that arrive give several notices in a row.
    private static let settleTime: TimeInterval = 0.2

    /// Off the main thread: with an iPhone or Bluetooth, macOS can take seconds to answer.
    static func microphones() async -> [Microphone] {
        await withCheckedContinuation { continuation in queue.async { continuation.resume(returning: readMicrophones()) } }
    }

    /// Tells, in the main thread, when a device comes or goes, or the ones of the system change.
    static func watch(_ change: @escaping @MainActor () -> Void) {
        var pending: DispatchWorkItem?
        let notice: AudioObjectPropertyListenerBlock = { _, _ in
            pending?.cancel()
            let work = DispatchWorkItem { Task { @MainActor in change() } }
            pending = work
            queue.asyncAfter(deadline: .now() + settleTime, execute: work)
        }
        for selector in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultInputDevice, kAudioHardwarePropertyDefaultOutputDevice] {
            var address = address(selector)
            AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, queue, notice)
        }
    }

    /// Nobody else hears what plays, so the microphone does not hear it either.
    static func playsInHeadphones() -> Bool {
        guard let output: AudioDeviceID = value(kAudioHardwarePropertyDefaultOutputDevice, of: AudioObjectID(kAudioObjectSystemObject), or: 0),
              let transport: UInt32 = value(kAudioDevicePropertyTransportType, of: output, or: 0) else { return false }
        if transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE { return true }
        let headphones: UInt32 = 0x6864_706E   // «hdpn», the headphones of the jack
        return value(kAudioDevicePropertyDataSource, of: output, scope: kAudioDevicePropertyScopeOutput, or: UInt32(0)) == headphones
    }

    static func defaultMicrophone() -> AudioDeviceID {
        value(kAudioHardwarePropertyDefaultInputDevice, of: AudioObjectID(kAudioObjectSystemObject), or: 0) ?? 0
    }

    /// Then the microphone of a MacBook is disconnected: it is still in the list, and gives zeros.
    static func isLidClosed() -> Bool {
        let power = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard power != 0 else { return false }
        defer { IOObjectRelease(power) }
        return IORegistryEntryCreateCFProperty(power, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Bool ?? false
    }

    private static func readMicrophones() -> [Microphone] {
        let main = defaultMicrophone(), isLidClosed = isLidClosed()
        return devices().compactMap { device -> Microphone? in
            guard channels(of: device) > 0, value(kAudioDevicePropertyIsHidden, of: device, or: UInt32(0)) ?? 0 == 0,
                  let uid = text(kAudioDevicePropertyDeviceUID, of: device), let name = text(kAudioObjectPropertyName, of: device),
                  // What macOS makes for itself while it cancels the echo.
                  !uid.hasPrefix("CADefaultDevice"), !uid.hasPrefix("VPAUAggregate") else { return nil }
            let transport = value(kAudioDevicePropertyTransportType, of: device, or: UInt32(0)) ?? 0
            return Microphone(
                id: device, uid: uid, name: name, isDefault: device == main,
                isOff: isLidClosed && transport == kAudioDeviceTransportTypeBuiltIn,
                isAtHand: [kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE, kAudioDeviceTransportTypeUSB].contains(transport))
        }
        .sorted { $0.isDefault != $1.isDefault ? $0.isDefault : $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    // MARK: Core Audio

    private static func address(_ selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static func value<Value>(
        _ selector: AudioObjectPropertySelector, of object: AudioObjectID, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal, or empty: Value
    ) -> Value? {
        var address = address(selector, scope: scope), value = empty, size = UInt32(MemoryLayout<Value>.size)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr ? value : nil
    }

    private static func text(_ selector: AudioObjectPropertySelector, of object: AudioObjectID) -> String? {
        let text: Unmanaged<CFString>?? = value(selector, of: object, or: nil)
        return (text ?? nil)?.takeRetainedValue() as String?
    }

    private static func devices() -> [AudioDeviceID] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var address = address(kAudioHardwarePropertyDevices), size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var devices = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &devices) == noErr else { return [] }
        return Array(devices.prefix(Int(size) / MemoryLayout<AudioDeviceID>.size))
    }

    /// The list has one buffer for each stream of the device, so its size is the one that macOS says.
    private static func channels(of device: AudioDeviceID) -> Int {
        var address = address(kAudioDevicePropertyStreamConfiguration, scope: kAudioDevicePropertyScopeInput), size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let memory = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { memory.deallocate() }
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, memory) == noErr else { return 0 }
        return UnsafeMutableAudioBufferListPointer(memory.assumingMemoryBound(to: AudioBufferList.self)).reduce(0) { $0 + Int($1.mNumberChannels) }
    }
}
