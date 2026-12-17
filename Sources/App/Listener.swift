import AVFoundation
import Speech

/// Hold-to-talk. The microphone is open only between start() and stop(), and speech is recognised on this Mac
/// by Apple's macOS 26 transcriber. (The older SFSpeechRecognizer misheard numbers and names in testing.)
/// Not tied to the main actor, because audio callbacks arrive on their own thread.
final class Listener: @unchecked Sendable {
    enum Problem: Error { case asking, denied, unavailable(String) }

    private let engine = AVAudioEngine()
    private var tapped = false
    private var closeInput: (() -> Void)?
    private var latest = ""
    private var finish: ((String) -> Void)?
    private var turn = 0
    private var ready: (locale: Locale, format: AVAudioFormat)?
    var onText: ((String) -> Void)?      // called on the main thread as words arrive

    /// Picks the closest English and downloads its speech files if the Mac lacks them. Call once at launch.
    func prepare() {
        guard #available(macOS 26.0, *), SpeechTranscriber.isAvailable else { return }
        Task {
            var wanted = [Locale(identifier: "en_IN"), Locale(identifier: "en_US")]
            if Locale.current.language.languageCode == .english { wanted.insert(.current, at: 0) }   // the interpreter only knows English
            for l in wanted {
                guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: l) else { continue }
                let t = Self.transcriber(locale)
                try? await AssetInventory.assetInstallationRequest(supporting: [t])?.downloadAndInstall()
                guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [t]) else { continue }
                await MainActor.run { self.ready = (locale, format) }
                return
            }
        }
    }

    @available(macOS 26.0, *)
    private static func transcriber(_ l: Locale) -> SpeechTranscriber {
        SpeechTranscriber(locale: l, transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults], attributeOptions: [])
    }

    func permissionProblem() -> Problem? {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return nil
        case .notDetermined: AVCaptureDevice.requestAccess(for: .audio) { _ in }; return .asking
        default: return .denied
        }
    }

    /// Starts recognising and returns where to send audio. Sound sent before the recogniser is up waits its turn, so no words are lost.
    private func begin(from source: AVAudioFormat, hints: [String]) throws -> (AVAudioPCMBuffer) -> Void {
        cancel()
        guard #available(macOS 26.0, *) else { throw Problem.unavailable("Talking needs macOS 26 or later") }
        guard let ready else { throw Problem.unavailable("Speech is still getting ready. Try again soon.") }
        guard let converter = AVAudioConverter(from: source, to: ready.format) else { throw Problem.unavailable("This microphone isn't supported") }
        converter.primeMethod = .none
        latest = ""
        let mine = turn
        let transcriber = Self.transcriber(ready.locale), analyzer = SpeechAnalyzer(modules: [transcriber])
        let (stream, input) = AsyncStream<AnalyzerInput>.makeStream()
        closeInput = { input.finish() }

        Task {
            let context = AnalysisContext()
            context.contextualStrings = [.general: hints]
            try? await analyzer.setContext(context)
            try? await analyzer.start(inputSequence: stream)
            try? await analyzer.finalizeAndFinishThroughEndOfInput()
        }
        Task {
            var settled = ""
            do {
                for try await r in transcriber.results {
                    let piece = String(r.text.characters)
                    let text = (settled + piece).trimmingCharacters(in: .whitespaces)
                    if r.isFinal { settled += piece }
                    await MainActor.run {
                        guard self.turn == mine, !text.isEmpty else { return }
                        self.latest = text
                        self.onText?(text)
                    }
                }
            } catch {}
            await MainActor.run { if self.turn == mine { self.deliver() } }
        }

        let format = ready.format
        return { buffer in
            let room = AVAudioFrameCount((Double(buffer.frameLength) * format.sampleRate / source.sampleRate).rounded(.up)) + 16
            guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: room) else { return }
            var given = false
            converter.convert(to: out, error: nil) { _, status in
                status.pointee = given ? .noDataNow : .haveData
                defer { given = true }
                return given ? nil : buffer
            }
            if out.frameLength > 0 { input.yield(AnalyzerInput(buffer: out)) }
        }
    }

    func start(hints: [String]) throws {
        let node = engine.inputNode, format = node.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw Problem.unavailable("No microphone found") }
        let send = try begin(from: format, hints: hints)
        node.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in send(buffer) }
        tapped = true
        engine.prepare()
        do { try engine.start() } catch { cancel(); throw Problem.unavailable("The microphone didn't start") }
    }

    /// For testing without a microphone.
    func start(file: URL) throws {
        let f = try AVAudioFile(forReading: file)
        let send = try begin(from: f.processingFormat, hints: [])
        while f.framePosition < f.length, let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: 1024) {
            try f.read(into: b)
            send(b)
        }
    }

    /// Hands over the sentence. Listens a moment longer, as people let go while finishing the last word.
    func stop(_ done: @escaping (String) -> Void) {
        let mine = turn
        finish = done
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self, self.turn == mine else { return }
            self.closeMic()
            self.closeInput?()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in if self?.turn == mine { self?.deliver() } }
    }

    private func deliver() {
        guard let finish else { return }       // ended by itself while the key is still held; stop() will collect it
        let text = latest
        cancel()
        finish(text)
    }

    func cancel() {
        turn += 1
        closeMic()
        closeInput?(); closeInput = nil
        finish = nil
    }

    private func closeMic() {
        guard tapped else { return }
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        tapped = false
    }
}
