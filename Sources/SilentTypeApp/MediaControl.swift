import AppKit
import AudioToolbox
import CoreAudio
import SilentKit

/// Pauses or lowers other audio while you dictate, and puts it back afterwards.
///
/// Pausing never presses the play/pause key: that key *toggles*, so when nothing was playing
/// it started music instead. SilentType only sends an explicit "pause" to a player it can see
/// is playing (system Now Playing, then Music or Spotify if they're open), and later sends
/// "play" to exactly what it paused.
@MainActor
enum MediaControl {
    private static var paused: [Player] = []
    /// Paused players about to start again, a moment after dictation ends.
    private static var waiting: [Player] = []
    private static var resumeWork: DispatchWorkItem?
    private static var savedVolume: Float32?
    /// Bumped on every begin/end so a slow check can't pause after dictation already ended.
    private static var generation = 0

    /// `nowPlaying` holds the app that was playing, so only that app is started again.
    enum Player: Equatable { case nowPlaying(String), app(String) }

    static func begin(_ action: MediaAction) {
        end()
        // Dictating again straight away: what was about to start again stays paused.
        resumeWork?.cancel()
        let held = waiting
        waiting = []
        if action == .pause, !held.isEmpty { paused = held; return }
        resume(held)
        switch action {
        case .keep: return
        case .pause:
            let gen = generation
            Task { @MainActor in
                var found: [Player] = []
                if let now = await NowPlaying.state(), now.playing, NowPlaying.send(.pause) {
                    found.append(.nowPlaying(now.app))
                } else {
                    found = ScriptablePlayers.pausePlaying().map { .app($0) }
                }
                if gen == generation { paused = found } else { resume(found) }
            }
        case .lower:
            guard othersPlaying(), let v = volume() else { return }
            savedVolume = v
            setVolume(v * 0.2)
        }
    }

    static func end() {
        generation += 1
        let toResume = paused
        paused = []
        if !toResume.isEmpty {
            waiting = toResume
            let work = DispatchWorkItem { MainActor.assumeIsolated { waiting = []; resume(toResume) } }
            resumeWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: work)
        }
        if let v = savedVolume {
            savedVolume = nil
            setVolume(v)
        }
    }

    private static func resume(_ players: [Player]) {
        for p in players {
            switch p {
            case .nowPlaying(let app):
                Task {
                    // Only if it's still the current player and still paused. Otherwise "play"
                    // could start something you never had on.
                    if let now = await NowPlaying.state(), !now.playing, now.app == app { _ = NowPlaying.send(.play) }
                }
            case .app(let name): ScriptablePlayers.play(name)
            }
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

/// The system's Now Playing state: any app or browser tab that shows in Control Center.
///
/// Since macOS 15.4 the MediaRemote framework tells ordinary apps that nothing is playing, so the
/// question goes through macOS's own `osascript`, which still gets the real answer (about 0.1 s).
/// Sending pause and play still works from here. If macOS doesn't answer, SilentType assumes
/// nothing is playing and leaves media alone.
enum NowPlaying {
    enum Command: Int32 { case play = 0, pause = 1 }
    private typealias Send = @convention(c) (Int32, CFDictionary?) -> Bool

    private static let handle = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW)
    private static let sendFn: Send? = handle.flatMap { dlsym($0, "MRMediaRemoteSendCommand") }
        .map { unsafeBitCast($0, to: Send.self) }

    struct State: Decodable, Equatable {
        var playing: Bool
        /// Bundle id of the player, such as com.spotify.client.
        var app: String
    }

    private static let script = """
    $.NSBundle.bundleWithPath('/System/Library/PrivateFrameworks/MediaRemote.framework/').load;
    const now = $.NSClassFromString('MRNowPlayingRequest');
    JSON.stringify({ playing: !!now.localIsPlaying, app: ObjC.unwrap(now.localNowPlayingPlayerPath.client.bundleIdentifier) || '' })
    """

    /// What is playing now, or nil when nothing has played or macOS doesn't say within a second.
    static func state() async -> State? {
        await withCheckedContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async {
                let p = Process(), out = Pipe()
                p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                p.arguments = ["-l", "JavaScript", "-e", script]
                p.standardOutput = out
                p.standardError = FileHandle.nullDevice
                guard (try? p.run()) != nil else { done.resume(returning: nil); return }
                let late = DispatchWorkItem { p.terminate() }
                DispatchQueue.global().asyncAfter(deadline: .now() + 1, execute: late)
                let data = out.fileHandleForReading.readDataToEndOfFile()
                late.cancel()
                done.resume(returning: decode(data))
            }
        }
    }

    static func decode(_ data: Data) -> State? {
        guard let s = try? JSONDecoder().decode(State.self, from: data), !s.app.isEmpty else { return nil }
        return s
    }

    static func send(_ command: Command) -> Bool {
        guard let sendFn else { return false }
        return sendFn(command.rawValue, nil)
    }
}

/// Music and Spotify, asked directly. Only apps that are already open are asked, so nothing
/// is launched; macOS asks once before SilentType may control each one.
private enum ScriptablePlayers {
    static let names = ["Music": "com.apple.Music", "Spotify": "com.spotify.client"]

    static func pausePlaying() -> [String] {
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        var paused: [String] = []
        for (name, id) in names where running.contains(id) {
            let src = "tell application id \"\(id)\"\nif player state is playing then\npause\nreturn true\nend if\nend tell\nreturn false"
            var error: NSDictionary?
            if NSAppleScript(source: src)?.executeAndReturnError(&error).booleanValue == true { paused.append(name) }
        }
        return paused
    }

    static func play(_ name: String) {
        guard let id = names[name],
              NSWorkspace.shared.runningApplications.contains(where: { $0.bundleIdentifier == id }) else { return }
        var error: NSDictionary?
        NSAppleScript(source: "tell application id \"\(id)\" to play")?.executeAndReturnError(&error)
    }
}

/// Development aid: pauses what's playing for two seconds with the same code a dictation uses, and
/// prints what macOS says at each step (`SILENTTYPE_MEDIA_CHECK=1`).
enum MediaCheck {
    @MainActor static func run() async {
        func say(_ step: String) async { print(step, await NowPlaying.state().map { "\($0.app) playing=\($0.playing)" } ?? "nothing") }
        await say("before:")
        MediaControl.begin(.pause)
        try? await Task.sleep(for: .seconds(1))
        await say("while dictating:")
        try? await Task.sleep(for: .seconds(1))
        MediaControl.end()
        try? await Task.sleep(for: .seconds(1.5))
        await say("after:")
        exit(0)
    }
}
