import AppKit
import CoreAudio

/// Reacts when macOS Vocal Shortcuts hears the user's phrase.
///
/// The normal route (phrase, Siri Request, shortcut, onetask://listen) is broken in macOS 26.3: the system agent that hears
/// the phrase lacks the entitlement to reach Siri, so the request is always refused. The agent does log each detection,
/// so this follows that one message. The phrase itself is not in the log, so any Vocal Shortcut counts.
/// This app's own microphone stays closed until then.
final class WakePhrase: @unchecked Sendable {
    private static let heard = "Keyword spotter did detect keyword"
    private var onHeard: (() -> Void)?
    private var lifeline: Pipe?     // closes when this app ends, however it ends, which stops the log reader
    private var turn = 0, active = false, aliveTimer: Timer?

    /// Experimental, and off unless switched on in Settings. Until then no log reader runs at all.
    func watch(_ run: @escaping () -> Void) {
        onHeard = run
        guard !active else { return }
        active = true
        turn += 1
        launch(turn)
        if #available(macOS 14.2, *) { keepAlive() }
    }

    /// Ends the log reader and stops looking after Apple's listener.
    func stop() {
        guard active else { return }
        active = false
        turn += 1
        aliveTimer?.invalidate(); aliveTimer = nil
        let life = lifeline
        lifeline = nil
        try? life?.fileHandleForWriting.close()      // the shell's cat ends, and it stops the reader
    }

    private func launch(_ mine: Int) {
        guard active, turn == mine else { return }
        let filter = "process == \"AXVisualSupportAgent\" AND subsystem == \"com.apple.Accessibility\" AND category == \"AVS\" AND eventMessage == \"\(Self.heard)\""
        let p = Process(), out = Pipe(), life = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "/usr/bin/log stream --style compact --predicate \"$1\" & L=$!; cat >/dev/null; kill $L", "sh", filter]
        p.standardInput = life; p.standardOutput = out; p.standardError = FileHandle.nullDevice
        out.fileHandleForReading.readabilityHandler = { [weak self] h in
            let data = h.availableData
            if data.isEmpty {       // the reader ended: start another shortly, unless it was stopped
                h.readabilityHandler = nil
                DispatchQueue.main.async {
                    guard let self, self.lifeline === life else { return }
                    try? life.fileHandleForWriting.close()
                    self.lifeline = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in self?.launch(mine) }
                }
                return
            }
            // The first line repeats the filter, so it contains the message too.
            let lines = String(decoding: data, as: UTF8.self).split(separator: "\n")
            if lines.contains(where: { $0.hasSuffix(Self.heard) }) { DispatchQueue.main.async { self?.onHeard?() } }
        }
        lifeline = life
        do { try p.run() } catch { NSLog("OneTask: cannot watch for the wake phrase: %@", "\(error)") }
    }

    // MARK: Keep Apple's listener alive

    private var deafChecks = 0, patience = 2

    /// When headphones or another audio device disconnect, Apple's agent can lose the microphone and never take it back,
    /// so the phrase silently stops working. Restarting the agent fixes it; launchd starts a new one at once.
    /// The wait doubles after each restart that does not help, so this can never loop quickly.
    @available(macOS 14.2, *)
    private func keepAlive() {
        aliveTimer?.invalidate()
        let t = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            guard let self else { return }
            guard Self.shouldListen, let agent = Self.agent() else { self.deafChecks = 0; return }
            if agent.hasMicrophone { self.deafChecks = 0; self.patience = 2; return }
            self.deafChecks += 1
            guard self.deafChecks >= self.patience else { return }
            self.deafChecks = 0
            self.patience = min(self.patience * 2, 240)
            NSLog("OneTask: the phrase listener lost the microphone, restarting it")
            kill(agent.pid, SIGTERM)
        }
        t.tolerance = 5
        aliveTimer = t
    }

    private static var shouldListen: Bool {
        let domain = "com.apple.universalaccess" as CFString     // the copy in com.apple.Accessibility stays 1 when switched off
        CFPreferencesAppSynchronize(domain)
        guard CFPreferencesGetAppBooleanValue("adaptiveVoiceShortcutsEnabled" as CFString, domain, nil) else { return false }
        let phrases = NSHomeDirectory() + "/Library/Accessibility/AVS/Commands"
        guard let saved = try? FileManager.default.contentsOfDirectory(atPath: phrases), !saved.isEmpty else { return false }
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        return session?["CGSSessionScreenIsLocked"] as? Bool != true
            && NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.systempreferences").isEmpty    // may be recording a phrase
    }

    @available(macOS 14.2, *)
    private static func agent() -> (pid: pid_t, hasMicrophone: Bool)? {
        func address(_ s: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
            .init(mSelector: s, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        }
        func number<T: FixedWidthInteger>(_ o: AudioObjectID, _ s: AudioObjectPropertySelector, _ type: T.Type) -> T {
            var a = address(s), v = T.zero, size = UInt32(MemoryLayout<T>.size)
            AudioObjectGetPropertyData(o, &a, 0, nil, &size, &v)
            return v
        }
        let system = AudioObjectID(kAudioObjectSystemObject)
        var a = address(kAudioHardwarePropertyProcessObjectList), size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &a, 0, nil, &size) == noErr, size > 0 else { return nil }
        var all = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &a, 0, nil, &size, &all) == noErr else { return nil }
        for o in all {
            let pid = number(o, kAudioProcessPropertyPID, pid_t.self)
            var name = [CChar](repeating: 0, count: 256)
            guard pid > 0, proc_name(pid, &name, 256) > 0, String(cString: name) == "AXVisualSupportAgent" else { continue }
            return (pid, number(o, kAudioProcessPropertyIsRunningInput, UInt32.self) != 0)
        }
        return nil
    }
}
