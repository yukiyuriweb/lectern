import AVFoundation

/// The voice to read a language with.
enum VoiceChoice: Equatable {
    /// A macOS voice by identifier, or the system voice for the language.
    case system(String?)
    /// An AivisSpeech style id.
    case aivis(Int)

    static let aivisPrefix = "aivis:"

    /// The choice stored in Settings for a language. AivisSpeech voices are Japanese only.
    static func current(language: String) -> VoiceChoice {
        let key = language == "ja" ? Setting.japaneseVoice : language == "en" ? Setting.englishVoice : nil
        let value = key.flatMap { UserDefaults.standard.string(forKey: $0) } ?? ""
        if value.hasPrefix(aivisPrefix) {
            if language == "ja", let id = Int(value.dropFirst(aivisPrefix.count)) { return .aivis(id) }
            return .system(nil)
        }
        return .system(value.isEmpty ? nil : value)
    }
}

/// Speaks one sentence at a time and reports when it has finished.
protocol SpeechOutput: AnyObject {
    /// Called with the token of the sentence that finished.
    var onFinish: ((Int) -> Void)? { get set }
    var onError: ((Error) -> Void)? { get set }
    /// Speaks `text`, replacing anything being spoken. `upcoming` are the sentences likely to follow,
    /// which an output may prepare in advance.
    func speak(_ text: String, token: Int, language: String, voice: VoiceChoice, speed: Double,
               delay: TimeInterval, upcoming: [String])
    func pause()
    /// Continues a paused sentence. Returns false if there is none to continue.
    func resume() -> Bool
    func stop()
}

// MARK: - macOS voices

final class SystemSpeechOutput: NSObject, SpeechOutput, AVSpeechSynthesizerDelegate {
    var onFinish: ((Int) -> Void)?
    var onError: ((Error) -> Void)?
    private let synthesizer = AVSpeechSynthesizer()
    private var current: (utterance: AVSpeechUtterance, token: Int)?

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func speak(_ text: String, token: Int, language: String, voice: VoiceChoice, speed: Double,
               delay: TimeInterval, upcoming: [String]) {
        stop()
        let utterance = AVSpeechUtterance(string: text)
        if case .system(let id) = voice {
            utterance.voice = Voices.voice(identifier: id, language: language)
        } else {
            utterance.voice = Voices.voice(identifier: nil, language: language)
        }
        utterance.rate = SpeechRate.rate(for: speed)
        utterance.preUtteranceDelay = delay
        current = (utterance, token)
        synthesizer.speak(utterance)
    }

    func pause() {
        synthesizer.pauseSpeaking(at: .immediate)
    }

    func resume() -> Bool {
        guard current != nil, synthesizer.isPaused else { return false }
        synthesizer.continueSpeaking()
        return true
    }

    func stop() {
        current = nil
        if synthesizer.isSpeaking || synthesizer.isPaused {
            synthesizer.stopSpeaking(at: .immediate)
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        nonisolated(unsafe) let finished = utterance
        Task { @MainActor in
            // Utterances that were stopped or replaced don't count.
            guard let current = self.current, current.utterance === finished else { return }
            self.current = nil
            self.onFinish?(current.token)
        }
    }
}

// MARK: - AivisSpeech

/// Synthesizes each sentence with the AivisSpeech Engine and plays the WAV it returns. The next
/// sentences are synthesized while this one plays, so there is no gap between them.
final class AivisSpeechOutput: NSObject, SpeechOutput, AVAudioPlayerDelegate {
    enum OutputError: LocalizedError {
        case playback

        var errorDescription: String? { String(localized: "The audio couldn't be played.") }
    }

    var onFinish: ((Int) -> Void)?
    var onError: ((Error) -> Void)?
    private var token: Int?
    private var audio: AVAudioPlayer?
    private var paused = false
    private var task: Task<Void, Never>?
    private var cache: [String: Data] = [:]
    private var cacheOrder: [String] = []
    private var inFlight: [String: Task<Data, Error>] = [:]

    func speak(_ text: String, token: Int, language: String, voice: VoiceChoice, speed: Double,
               delay: TimeInterval, upcoming: [String]) {
        halt()
        guard case .aivis(let style) = voice else {
            cancelSynthesis(keeping: [])
            return
        }
        self.token = token
        // The engine's speed range is 0.5–2.0.
        let speed = min(2, max(0.5, speed))
        // Sentences skipped past would otherwise keep the engine busy before this one.
        cancelSynthesis(keeping: Set(([text] + upcoming).map { Self.key($0, style: style, speed: speed) }))
        task = Task {
            do {
                try await AivisEngine.shared.ensureRunning()
                let data = try await audio(for: text, style: style, speed: speed)
                for next in upcoming { prepare(next, style: style, speed: speed) }
                if delay > 0 { try await Task.sleep(for: .seconds(delay)) }
                guard self.token == token, !Task.isCancelled else { return }
                let player = try AVAudioPlayer(data: data)
                player.delegate = self
                audio = player
                if !paused, !player.play() { throw OutputError.playback }
            } catch is CancellationError {
            } catch {
                guard self.token == token else { return }
                self.token = nil
                onError?(error)
            }
        }
    }

    func pause() {
        paused = true
        audio?.pause()
    }

    func resume() -> Bool {
        guard token != nil else { return false }
        paused = false
        if let audio, !audio.play() { return false }
        return true
    }

    func stop() {
        halt()
        cancelSynthesis(keeping: [])
    }

    /// Stops the sentence being spoken, but not the synthesis of the ones prepared after it.
    private func halt() {
        task?.cancel()
        task = nil
        audio?.stop()
        audio = nil
        token = nil
        paused = false
    }

    private func cancelSynthesis(keeping keys: Set<String>) {
        for (key, running) in inFlight where !keys.contains(key) {
            running.cancel()
            inFlight[key] = nil
        }
    }

    private static func key(_ text: String, style: Int, speed: Double) -> String {
        "\(style)|\(speed)|\(text)"
    }

    /// Starts synthesizing a sentence that is likely to be needed soon.
    func prepare(_ text: String, style: Int, speed: Double) {
        Task { _ = try? await audio(for: text, style: style, speed: speed) }
    }

    private func audio(for text: String, style: Int, speed: Double) async throws -> Data {
        let key = Self.key(text, style: style, speed: speed)
        if let data = cache[key] { return data }
        if let running = inFlight[key] { return try await running.value }
        let running = Task.detached { try await AivisEngine.synthesize(text, style: style, speed: speed) }
        inFlight[key] = running
        defer { if inFlight[key] == running { inFlight[key] = nil } }
        let data = try await running.value
        cache[key] = data
        cacheOrder.append(key)
        if cacheOrder.count > 8 { cache[cacheOrder.removeFirst()] = nil }
        return data
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        nonisolated(unsafe) let finished = player
        Task { @MainActor in
            guard finished === self.audio, let token = self.token else { return }
            self.audio = nil
            self.token = nil
            self.onFinish?(token)
        }
    }
}
