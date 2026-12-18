import AppKit
import AudioToolbox
import CoreAudio
import SilentKit

/// Pauses or lowers other audio while you dictate, and puts it back afterwards.
/// Only acts when another app is actually playing, so it never starts music by mistake.
@MainActor
enum MediaControl {
    private static var pausedPlayback = false
    private static var savedVolume: Float32?

    static func begin(_ action: MediaAction) {
        end()
        switch action {
        case .keep: return
        case .pause:
            guard othersPlaying() else { return }
            sendPlayPause()
            pausedPlayback = true
        case .lower:
            guard othersPlaying(), let v = volume() else { return }
            savedVolume = v
            setVolume(v * 0.2)
        }
    }

    static func end() {
        if pausedPlayback {
            pausedPlayback = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { sendPlayPause() }
        }
        if let v = savedVolume {
            savedVolume = nil
            setVolume(v)
        }
    }

    /// True when any process other than SilentType is sending sound to an output.
    static func othersPlaying() -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr, size > 0 else { return false }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &ids) == noErr else { return false }
        let me = ProcessInfo.processInfo.processIdentifier
        for id in ids {
            var pid: pid_t = 0
            var pidSize = UInt32(MemoryLayout<pid_t>.size)
            var pidAddress = AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyPID, mScope: kAudioObjectPropertyScopeGlobal,
                                                        mElement: kAudioObjectPropertyElementMain)
            guard AudioObjectGetPropertyData(id, &pidAddress, 0, nil, &pidSize, &pid) == noErr, pid != me else { continue }
            var running: UInt32 = 0
            var runSize = UInt32(MemoryLayout<UInt32>.size)
            var runAddress = AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyIsRunningOutput, mScope: kAudioObjectPropertyScopeGlobal,
                                                        mElement: kAudioObjectPropertyElementMain)
            if AudioObjectGetPropertyData(id, &runAddress, 0, nil, &runSize, &running) == noErr, running != 0 { return true }
        }
        return false
    }

    /// Presses the keyboard's play/pause key, which every media app understands.
    private static func sendPlayPause() {
        let playKey = 16 // NX_KEYTYPE_PLAY
        for down in [true, false] {
            let flags = NSEvent.ModifierFlags(rawValue: down ? 0xA00 : 0xB00)
            let data1 = (playKey << 16) | ((down ? 0xA : 0xB) << 8)
            NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: flags, timestamp: 0,
                               windowNumber: 0, context: nil, subtype: 8, data1: data1, data2: -1)?
                .cgEvent?.post(tap: .cghidEventTap)
        }
    }

    private static func outputDevice() -> AudioDeviceID? {
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id) == noErr, id != 0 else { return nil }
        return id
    }

    private static var volumeAddress = AudioObjectPropertyAddress(mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                                                                  mScope: kAudioDevicePropertyScopeOutput,
                                                                  mElement: kAudioObjectPropertyElementMain)

    private static func volume() -> Float32? {
        guard let device = outputDevice() else { return nil }
        var v: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        guard AudioObjectGetPropertyData(device, &volumeAddress, 0, nil, &size, &v) == noErr else { return nil }
        return v
    }

    private static func setVolume(_ v: Float32) {
        guard let device = outputDevice() else { return }
        var value = max(0, min(1, v))
        AudioObjectSetPropertyData(device, &volumeAddress, 0, nil, UInt32(MemoryLayout<Float32>.size), &value)
    }
}
