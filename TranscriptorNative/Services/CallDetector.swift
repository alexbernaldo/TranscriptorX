import AppKit
import CoreAudio

/// Tells whether there is a call: an app for meetings, or a browser, is using the microphone.
/// An open app is not a call, and what is said in it is never heard here.
enum CallDetector {
    /// How the app and the processes that hear for it are called. Browsers hear with a process of their own.
    private static let apps: [(prefix: String, name: String)] = [
        ("us.zoom.", "Zoom"), ("com.microsoft.teams", "Microsoft Teams"), ("com.tinyspeck.slackmacgap", "Slack"),
        ("com.apple.FaceTime", "FaceTime"), ("com.apple.avconferenced", "FaceTime"), ("com.hnc.Discord", "Discord"), ("com.discordapp.Discord", "Discord"),
        ("com.cisco.webex", "Webex"), ("Cisco-Systems.Spark", "Webex"), ("com.webex.", "Webex"), ("net.whatsapp.WhatsApp", "WhatsApp"),
        ("ru.keepcoder.Telegram", "Telegram"), ("org.whispersystems.signal", "Signal"), ("com.skype.", "Skype"),
        ("com.google.Chrome", "Google Chrome"), ("com.apple.WebKit.GPU", "Safari"), ("com.apple.Safari", "Safari"), ("company.thebrowser.", "Arc"),
        ("com.microsoft.edgemac", "Microsoft Edge"), ("com.brave.Browser", "Brave"), ("org.mozilla.", "Firefox"), ("app.zen-browser.", "Zen"),
        ("com.operasoftware.Opera", "Opera"), ("com.vivaldi.Vivaldi", "Vivaldi"),
    ]

    /// The first app for calls among the processes that hear the microphone.
    static func app(hearing bundles: [String]) -> String? {
        apps.first { app in bundles.contains { $0.hasPrefix(app.prefix) } }?.name
    }

    /// The processes that hear the microphone now, without this app. Nil in a macOS that does not say it (before 14.2).
    static func bundlesHearing() -> [String]? {
        guard #available(macOS 14.2, *) else { return nil }
        return bundles(running: kAudioProcessPropertyIsRunningInput)
    }

    /// The processes that sound or hear now, without this app.
    static func bundlesWithSound() -> [String] {
        guard #available(macOS 14.2, *) else { return [] }
        return bundles(running: kAudioProcessPropertyIsRunningInput) + bundles(running: kAudioProcessPropertyIsRunningOutput)
    }

    @available(macOS 14.2, *)
    private static func bundles(running property: AudioObjectPropertySelector) -> [String] {
        let own = Bundle.main.bundleIdentifier
        return objects(kAudioHardwarePropertyProcessObjectList, of: AudioObjectID(kAudioObjectSystemObject)).compactMap { process in
            var isRunning: UInt32 = 0
            guard read(property, of: process, into: &isRunning), isRunning != 0,
                  let bundle = bundle(of: process), bundle != own else { return nil }
            return bundle
        }
    }

    @available(macOS 14.2, *)
    private static func bundle(of process: AudioObjectID) -> String? {
        var name: Unmanaged<CFString>?
        guard read(kAudioProcessPropertyBundleID, of: process, into: &name) else { return nil }
        return name?.takeRetainedValue() as String?
    }

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }

    private static func read<Value>(_ selector: AudioObjectPropertySelector, of object: AudioObjectID, into value: inout Value) -> Bool {
        var address = address(selector)
        var size = UInt32(MemoryLayout<Value>.size)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr
    }

    private static func objects(_ selector: AudioObjectPropertySelector, of object: AudioObjectID) -> [AudioObjectID] {
        var address = address(selector)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var objects = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &objects) == noErr else { return [] }
        return objects
    }
}
