import AppKit
import AVFoundation
import CoreAudio
import ServiceManagement

/// Microphones on this Mac, by Core Audio's stable UID.
enum AudioDevices {
    struct Input: Identifiable, Hashable {
        let id: AudioDeviceID
        let uid: String
        let name: String
    }

    static func inputs() -> [Input] {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap { id in
            guard inputChannels(id) > 0, let uid = string(id, kAudioDevicePropertyDeviceUID),
                  let name = string(id, kAudioObjectPropertyName) else { return nil }
            return Input(id: id, uid: uid, name: name)
        }
    }

    static func device(uid: String) -> AudioDeviceID? { inputs().first { $0.uid == uid }?.id }

    /// What kind of microphone this is, which sets its place in SilentType's own order.
    enum Kind: Int, Comparable {
        case builtIn = 0, wired, iPhone, virtual, bluetooth
        static func < (a: Kind, b: Kind) -> Bool { a.rawValue < b.rawValue }
        var label: String {
            switch self {
            case .builtIn: return "Built-in"
            case .wired: return "Wired / USB"
            case .iPhone: return "iPhone"
            case .virtual: return "Virtual"
            case .bluetooth: return "Bluetooth headset"
            }
        }
    }

    static func kind(_ input: Input) -> Kind {
        let t = transport(input.id)
        if t == kAudioDeviceTransportTypeBuiltIn { return .builtIn }
        if t == kAudioDeviceTransportTypeBluetooth || t == kAudioDeviceTransportTypeBluetoothLE { return .bluetooth }
        if t == kAudioDeviceTransportTypeVirtual || t == kAudioDeviceTransportTypeAggregate { return .virtual }
        if t == kAudioDeviceTransportTypeContinuityCaptureWired || t == kAudioDeviceTransportTypeContinuityCaptureWireless
            || input.name.localizedCaseInsensitiveContains("iphone") { return .iPhone }
        if t == kAudioDeviceTransportTypeUSB || t == kAudioDeviceTransportTypeFireWire
            || t == kAudioDeviceTransportTypeThunderbolt || t == kAudioDeviceTransportTypePCI { return .wired }
        return .virtual
    }

    /// Connected mics in SilentType's own order. Bluetooth headset mics come last: opening one
    /// switches the headphones into call mode, which makes music sound thin and mono.
    static func ranked() -> [Input] {
        inputs().enumerated().sorted { l, r in
            let a = kind(l.element), b = kind(r.element)
            return a == b ? l.offset < r.offset : a < b
        }.map(\.element)
    }

    /// The full order to show and use: the user's list first, then any other connected mic.
    static func order(priority: [String]) -> [String] {
        var seen = Set<String>()
        return (priority + ranked().map(\.uid)).filter { seen.insert($0).inserted }
    }

    /// The first connected mic in the user's order.
    static func pick(priority: [String]) -> Input? {
        let connected = inputs()
        for uid in order(priority: priority) { if let m = connected.first(where: { $0.uid == uid }) { return m } }
        return nil
    }

    /// True when the mic SilentType will use is a Bluetooth headset.
    static func willUseHeadset(priority: [String]) -> Bool {
        pick(priority: priority).map { kind($0) == .bluetooth } ?? false
    }

    static func defaultInput() -> AudioDeviceID? {
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id) == noErr, id != 0 else { return nil }
        return id
    }

    static func transport(_ id: AudioDeviceID) -> UInt32 {
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyTransportType,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr else { return 0 }
        return value
    }

    private static func inputChannels(_ id: AudioDeviceID) -> Int {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreamConfiguration,
                                                 mScope: kAudioDevicePropertyScopeInput,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, raw) == noErr else { return 0 }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    private static func string(_ id: AudioDeviceID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr, let value else { return nil }
        return value.takeRetainedValue() as String
    }
}

/// Opens SilentType when you log in, through macOS's own Login Items list.
enum LoginItem {
    static func apply(_ on: Bool) {
        // A development build run outside an app bundle would add a second login item.
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        let service = SMAppService.mainApp
        if on, service.status != .enabled { try? service.register() }
        if !on, service.status == .enabled { try? service.unregister() }
    }
}

/// Short start and stop sounds, like a walkie-talkie.
enum Chime {
    static func start() { NSSound(named: "Tink")?.play() }
    static func stop() { NSSound(named: "Pop")?.play() }
    static func fail() { NSSound(named: "Basso")?.play() }
}
